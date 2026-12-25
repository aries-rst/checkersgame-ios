import SwiftUI

enum Mode: String, Codable { case bot, human, puzzle, net }

struct Saved: Codable, Identifiable {
    var id: Double
    var mode: Mode
    var variant: Variant
    var level: Int
    var human: Int
    var rot: Int
    var moves: [Move]
    var savedAt = Date()
}

/// Settings of the next game, saves, results and the daily streak, kept on the phone.
enum Store {
    private static let d = UserDefaults.standard
    private static func get<T: Decodable>(_ key: String) -> T? { d.data(forKey: key).flatMap { try? JSONDecoder().decode(T.self, from: $0) } }
    private static func set<T: Encodable>(_ key: String, _ v: T?) { d.set(v.flatMap { try? JSONEncoder().encode($0) }, forKey: key) }

    struct Options: Codable { var variant = Variant.russian; var mode = Mode.bot; var level = 1; var color = 1 }
    static var options: Options { get { get("options.v2") ?? Options() } set { set("options.v2", newValue) } }
    static var auto: Saved? { get { get("auto.v2") } set { set("auto.v2", newValue) } }
    static var saves: [Saved] { get { get("saves.v2") ?? [] } set { set("saves.v2", newValue) } }

    /// "variant.level" -> wins, losses, draws
    static var results: [String: [Int]] {
        get {
            if let r: [String: [Int]] = get("results.v2") { return r }
            struct Old: Codable { var played: Int; var won: Int }  // version 1.1 had one easy bot
            if let o: Old = get("checkers.gameStats.v1"), o.played > 0 { return ["russian.0": [o.won, o.played - o.won, 0]] }
            return [:]
        }
        set { set("results.v2", newValue) }
    }
    static func record(_ v: Variant, _ level: Int, _ r: Int) {
        var all = results, a = all["\(v.rawValue).\(level)"] ?? [0, 0, 0]
        a[r > 0 ? 0 : r < 0 ? 1 : 2] += 1
        all["\(v.rawValue).\(level)"] = a
        results = all
    }

    struct Daily: Codable { var last = 0; var streak = 0 }
    static var daily: Daily { get { get("daily.v2") ?? Daily() } set { set("daily.v2", newValue) } }
}

struct Dialog: Identifiable {
    struct Item: Identifiable { let id = UUID(); let label: String; var primary = false; var run: () -> Void = {} }
    let id = UUID()
    var icon: String? = nil
    var title: String? = nil
    var body: String? = nil
    var sub: String? = nil
    var share: String? = nil
    var buttons: [Item]
}

/// Messages between two phones; the host decides the rules and who plays which side.
struct NetMsg: Codable {
    var kind: String          // start, move, resign
    var variant: Variant? = nil
    var side: Int? = nil      // the side of the one who receives the message
    var move: Move? = nil
    var ply: Int? = nil
}

final class Game: ObservableObject {
    let mode: Mode
    let level: Int
    @Published private(set) var variant: Variant
    @Published private(set) var human: Int
    @Published private(set) var states: [Pos]
    @Published private(set) var moves: [Move] = []
    @Published private(set) var future: [Move] = []
    @Published private(set) var over: GameResult? = nil
    @Published private(set) var sel: Int? = nil
    @Published private(set) var prefix: [Int] = []
    @Published private(set) var hint: Move? = nil
    @Published private(set) var thinking = false
    @Published private(set) var flight: Flight? = nil
    @Published var rot = 0
    @Published var dialog: Dialog? = nil
    @Published var toast: String? = nil
    @Published var leave = false
    @Published private(set) var note: String? = nil      // daily puzzle: right, wrong, solved
    @Published private(set) var ready = true             // nearby play: the rules have come from the host
    private(set) var id = Date().timeIntervalSince1970
    private var gen = 0
    private var freeUndo = 1
    private var started = false
    // daily puzzle
    private var line: [Move] = []
    private var step = 0
    private var done = false
    private var shown = false
    let date: Int
    // nearby play
    let net: MultiplayerManager?

    var pos: Pos { states[states.count - 1] }

    init(_ o: Store.Options) {
        mode = o.mode; level = o.level; variant = o.variant; net = nil; date = 0
        human = o.mode == .human ? 1 : o.color == 0 ? (Bool.random() ? 1 : -1) : o.color
        states = [Engine.initial(o.variant)]
        if o.mode == .bot && human == -1 { rot = 2 }
    }

    init(_ s: Saved) {
        mode = s.mode; level = s.level; variant = s.variant; human = s.human; net = nil; date = 0
        states = [Engine.initial(s.variant)]
        rot = s.rot; id = s.id
        for m in s.moves {
            guard let l = Engine.moves(pos).first(where: { $0.same(m) }) else { break }
            states.append(Engine.apply(pos, l)); moves.append(l)
        }
        over = Engine.result(states)
    }

    /// The puzzle of the day.
    init(puzzle: Puzzle) {
        mode = .puzzle; level = 3; variant = .russian; human = 1; net = nil; date = Puzzle.today()
        states = [Engine.fromPuzzle(puzzle.p)]
        line = puzzle.line
    }

    init(net: MultiplayerManager, variant: Variant, host: Bool) {
        mode = .net; level = 0; self.variant = variant; self.net = net; date = 0
        human = 1
        states = [Engine.initial(variant)]
        ready = host
    }

    /// Called when the screen appears.
    func begin() {
        guard !started else { return }
        started = true
        if mode == .net { openNet() }
        maybeBot()
    }

    private func after(_ sec: Double, _ run: @escaping (Game) -> Void) {
        let g = gen
        DispatchQueue.main.asyncAfter(deadline: .now() + sec) { [weak self] in
            guard let self = self, self.gen == g else { return }
            run(self)
        }
    }
    func say(_ text: String) {
        toast = text
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) { [weak self] in if self?.toast == text { self?.toast = nil } }
    }
    func stop() { autosave(); gen += 1; flight = nil; thinking = false }
    private func rewarded(_ then: @escaping () -> Void) { Task { @MainActor in Ads.rewardedHint(then) } }
    private func between(_ then: @escaping () -> Void) { Task { @MainActor in Ads.afterGame(then: then) } }
    private var free: Bool { UserDefaults.standard.bool(forKey: "isPremium") }

    private func fresh(_ first: Pos) {
        gen += 1
        flight = nil; thinking = false; over = nil; sel = nil; prefix = []; hint = nil; future = []; moves = []; dialog = nil
        states = [first]
    }

    func restart() {
        if mode == .puzzle { retry(); return }
        fresh(Engine.initial(variant))
        id = Date().timeIntervalSince1970; freeUndo = 1
        Store.auto = nil
        maybeBot()
    }

    // MARK: The player

    var canMove: Bool {
        if over != nil || flight != nil || thinking || !ready { return false }
        switch mode {
        case .bot, .net: return pos.turn == human
        case .puzzle: return pos.turn == 1 && !done && !shown
        case .human: return true
        }
    }
    var legal: [Move] { over == nil ? Engine.moves(pos) : [] }

    func tap(_ sq: Int) {
        guard canMove else { if mode == .bot && thinking { say(k("locked")) }; return }
        let all = Engine.moves(pos), here = all.contains { $0.from == sq }
        hint = nil
        if sel == nil || (prefix.count == 1 && here && sq != sel) {
            if here { sel = sq; prefix = [sq]; Sfx.shared.play("tick") }
            else if pos.b[sq] * pos.turn > 0, let f = all.first, !f.caps.isEmpty { say(k("mustCapture")); Sfx.shared.play("err") }
            return
        }
        if sq == sel && prefix.count == 1 { sel = nil; prefix = []; return }
        let cands = all.filter { $0.from == sel && $0.path.starts(with: prefix) && $0.path.count > prefix.count }
        let fin = cands.filter { $0.to == sq }
        if let f = fin.first, Set(fin.map { $0.caps.sorted() }).count == 1 { play(f, by: true); return }
        let next = cands.filter { $0.path[prefix.count] == sq }
        if !next.isEmpty {
            prefix.append(sq)
            let whole = next.filter { $0.path.count == prefix.count }
            if let m = whole.first, whole.count == next.count { play(m, by: true) }
            return
        }
        sel = nil; prefix = []
    }

    /// A move of the player on this phone.
    private func play(_ m: Move, by player: Bool) {
        sel = nil; prefix = []
        if mode == .puzzle { puzzleMove(m); return }
        future = []
        run(m) { g in
            if g.mode == .net { g.net?.send(NetMsg(kind: "move", move: m, ply: g.moves.count)) }
            g.maybeBot()
        }
    }

    /// Shows the move, then makes it.
    private func run(_ m: Move, _ then: @escaping (Game) -> Void) {
        hint = nil
        let f = Flight(piece: pos.b[m.from], move: m)
        flight = f
        for i in 1..<m.path.count { after(Double(i) * f.step) { _ in Sfx.shared.play(m.caps.isEmpty ? "move" : "tick") } }
        after(f.total + 0.01) { g in
            g.states.append(Engine.apply(g.pos, m))
            g.moves.append(m)
            g.flight = nil
            if !m.caps.isEmpty { Sfx.shared.play("move") }
            g.checkOver()
            if g.over == nil { g.autosave() }
            then(g)
        }
    }

    private func maybeBot() {
        guard mode == .bot, over == nil, pos.turn != human, !thinking, flight == nil else { return }
        thinking = true
        let h = states, g = gen, lv = level, t0 = Date()
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let m = Engine.botMove(h, lv)
            DispatchQueue.main.async {
                guard let self = self, self.gen == g else { return }
                self.after(max(0, 0.45 + t0.timeIntervalSinceNow)) { g in
                    g.thinking = false
                    if let m = m { g.run(m) { _ in } }
                }
            }
        }
    }

    // MARK: End of the game

    private func checkOver() {
        guard mode != .puzzle, let r = Engine.result(states) else { return }
        finish(r)
    }

    private func finish(_ r: GameResult) {
        over = r
        let own = mode == .bot || mode == .net
        if mode == .bot { Store.record(variant, level, r.winner == 0 ? 0 : r.winner == human ? 1 : -1) }
        if mode != .net { Store.auto = nil }
        Sfx.shared.play(r.winner == 0 ? "tick" : !own || r.winner == human ? "win" : "lose")
        after(0.7) { $0.showOver() }
    }

    func colorName(_ side: Int) -> String { k(side == 1 ? "white" : "black") }
    var resultText: String {
        guard let r = over else { return "" }
        if r.winner == 0 { return k("draw") }
        return mode == .bot || mode == .net ? k(r.winner == human ? "win" : "lose") : k("wins", ["p": colorName(r.winner)])
    }

    func showOver() {
        guard let r = over else { return }
        var items: [Dialog.Item] = []
        let host = net?.role == .host
        if mode == .net {
            if host { items.append(.init(label: k("rematch"), primary: true) { [weak self] in self?.nextNet() }) }
            items.append(.init(label: k("menu")) { [weak self] in self?.leave = true })
        } else {
            items.append(.init(label: k("rematch"), primary: true) { [weak self] in self?.between { self?.restart() } })
            items.append(.init(label: k("menu")) { [weak self] in self?.between { self?.leave = true } })
        }
        items.append(.init(label: k("ok")))
        let why = ["drawRep": k("drawRep"), "drawKings": k("drawKings"), "resign": k("netOppDropped")][r.reason]
        dialog = Dialog(icon: r.winner == 0 ? "🤝" : (mode == .bot || mode == .net) && r.winner != human ? "😔" : "🏆", title: resultText, body: why,
                        sub: mode == .net && !host ? k("netWaitHost") : nil, buttons: items)
    }

    var canResign: Bool { (mode == .bot || mode == .net) && over == nil && ready && flight == nil }
    func resign() {
        guard canResign else { return }
        dialog = Dialog(body: k("resignQ"), buttons: [
            .init(label: k("yes"), primary: true) { [weak self] in
                guard let self = self, self.canResign else { return }
                self.gen += 1; self.thinking = false
                self.net?.send(NetMsg(kind: "resign"))
                self.finish(GameResult(winner: -self.human, reason: "resign0"))
            },
            .init(label: k("cancel"))
        ])
    }

    // MARK: Undo, redo, hint

    private var idle: Bool { flight == nil && !thinking }
    var canUndo: Bool { (mode == .bot || mode == .human) && !moves.isEmpty && idle }
    var canRedo: Bool { (mode == .bot || mode == .human) && !future.isEmpty && idle }

    func undo() {
        guard canUndo else { return }
        if mode == .bot && freeUndo <= 0 && !free { rewarded { [weak self] in self?.back() } } else { back() }
    }
    private func back() {
        guard canUndo else { return }
        func pop() { future.append(moves.removeLast()); states.removeLast() }
        pop()
        if mode == .bot && pos.turn != human && !moves.isEmpty { pop() }
        if mode == .bot { freeUndo -= 1 }
        over = nil; sel = nil; prefix = []; hint = nil; dialog = nil
        Sfx.shared.play("tick")
        maybeBot()
    }
    func redo() {
        guard canRedo else { return }
        sel = nil; prefix = []
        run(future.removeLast()) { g in
            if g.mode == .bot && g.pos.turn != g.human && !g.future.isEmpty && g.over == nil { g.run(g.future.removeLast()) { _ in } } else { g.maybeBot() }
        }
    }

    var canHint: Bool { mode != .net && canMove }
    func askHint() {
        guard canHint else { return }
        rewarded { [weak self] in
            guard let self = self, self.canHint else { return }
            self.sel = nil; self.prefix = []
            if self.mode == .puzzle { self.hint = self.step < self.line.count ? self.line[self.step] : nil; return }
            self.thinking = true
            let h = self.states, g = self.gen
            DispatchQueue.global(qos: .userInitiated).async {
                let m = Engine.botMove(h, 3)
                DispatchQueue.main.async {
                    guard self.gen == g else { return }
                    self.thinking = false
                    self.hint = m
                }
            }
        }
    }

    func turnBoard() { rot = (rot + 1) % 4; Sfx.shared.play("tick") }

    // MARK: Saves

    private var snapshot: Saved { Saved(id: id, mode: mode, variant: variant, level: level, human: human, rot: rot, moves: moves) }
    func autosave() { if (mode == .bot || mode == .human) && over == nil && !moves.isEmpty && !Shots.active { Store.auto = snapshot } }
    var canSave: Bool { (mode == .bot || mode == .human) && over == nil && idle }
    func save() {
        guard canSave else { return }
        var l = Store.saves
        let had = l.count
        l.removeAll { $0.id == id }
        if l.count == had && had >= 10 { say(k("saveFull")); return }
        l.insert(snapshot, at: 0)
        Store.saves = l
        Sfx.shared.play("tick"); say("💾 " + k("saved"))
    }

    // MARK: Daily puzzle

    private func puzzleMove(_ m: Move) {
        guard step < line.count else { return }
        let want = line[step]
        guard m.same(want) else { note = k("pzWrong"); Sfx.shared.play("err"); return }
        run(want) { g in
            g.step += 1
            guard g.step < g.line.count else { g.solved(); return }
            g.note = k("pzGood")
            g.after(0.4) { g in
                g.run(g.line[g.step]) { g in g.step += 1; if g.step >= g.line.count { g.solved() } }
            }
        }
    }

    private func solved() {
        done = true
        note = k("solved")
        guard !shown else { return }
        var d = Store.daily
        if d.last != date { d.streak = d.last == Puzzle.yesterday() ? d.streak + 1 : 1; d.last = date; Store.daily = d }
        Sfx.shared.play("win")
        dialog = Dialog(icon: "🧩", title: k("solved"), body: k("streak", ["n": d.streak]), share: k("shareText", ["n": d.streak]) + "\n" + UpdateCheck.page.absoluteString, buttons: [
            .init(label: k("menu"), primary: true) { [weak self] in self?.between { self?.leave = true } },
            .init(label: k("ok"))
        ])
    }

    func retry() {
        fresh(states[0])
        step = 0; done = false; shown = false; note = nil
    }

    func showSolution() {
        guard flight == nil else { return }
        retry()
        shown = true; note = k("pzShow")
        func next(_ g: Game) { if g.step < g.line.count { g.after(0.55) { g in g.run(g.line[g.step]) { g in g.step += 1; next(g) } } } }
        next(self)
    }

    // MARK: Nearby play

    private func openNet() {
        guard let net = net else { return }
        net.onReceive = { [weak self] data in if let m = try? JSONDecoder().decode(NetMsg.self, from: data) { self?.receive(m) } }
        net.onStateChange = { [weak self] on in if !on { self?.lost() } }
        if net.role == .host { net.send(NetMsg(kind: "start", variant: variant, side: -human)) }
    }
    private func lost() {
        guard over == nil else { return }
        gen += 1; flight = nil
        ready = false
        dialog = Dialog(icon: "👋", body: k("netLeft"), buttons: [.init(label: k("menu"), primary: true) { [weak self] in self?.leave = true }])
    }
    private func nextNet() {
        human = -human
        rot = human == 1 ? 0 : 2
        fresh(Engine.initial(variant))
        net?.send(NetMsg(kind: "start", variant: variant, side: -human))
        say(k("netYouPlay", ["c": colorName(human)]))
    }
    private func receive(_ m: NetMsg) {
        switch m.kind {
        case "start":
            guard let v = m.variant, let s = m.side else { return }
            variant = v; human = s; rot = s == 1 ? 0 : 2; ready = true
            fresh(Engine.initial(v))
            say(k("netYouPlay", ["c": colorName(s)]))
        case "move":
            // the previous move may still be on its way over the board
            guard let mv = m.move, over == nil else { return }
            if flight != nil { after(0.15) { $0.receive(m) }; return }
            guard pos.turn != human, let l = Engine.moves(pos).first(where: { $0.same(mv) }) else { return }
            run(l) { _ in }
        case "resign":
            guard over == nil else { return }
            finish(GameResult(winner: human, reason: "resign"))
        default: break
        }
    }

    // MARK: Texts and the board

    var status: String {
        if mode == .puzzle { return note ?? k("pzTask") }
        if over != nil { return resultText }
        if !ready { return k("netConnecting") }
        if thinking && mode == .bot && pos.turn != human { return k("botThinks") }
        if mode == .net && pos.turn != human { return k("oppTurn") }
        var s = mode == .human ? k(pos.turn == 1 ? "whiteMove" : "blackMove") : pos.turn == human ? k("yourMove") : k("botThinks")
        if canMove, let f = legal.first, !f.caps.isEmpty { s += " · " + k("mustCapture") }
        return s
    }

    func shot(_ showMoves: Bool) -> BoardShot {
        var s = BoardShot(n: variant.n, b: pos.b, rot: rot)
        if let f = flight { s.flight = f; return s }
        s.last = moves.last?.path ?? []
        s.hint = hint.map { [$0.from, $0.to] } ?? []
        s.sel = sel; s.prefix = prefix
        guard showMoves, canMove else { return s }
        let l = legal
        if sel != nil {
            for m in l where m.from == sel && m.path.starts(with: prefix) && m.path.count > prefix.count { s.ends.append(m.to); s.vias.append(m.path[prefix.count]) }
        }
        if let f = l.first, !f.caps.isEmpty { s.must = Set(l.map { $0.from }) }
        return s
    }

    #if DEBUG
    /// A game in progress for the pictures.
    func demo() {
        started = true
        var seed: UInt64 = variant == .international ? 77 : 20
        for _ in 0..<(variant == .international ? 26 : 19) {
            guard Engine.result(states) == nil else { break }
            let ms = Engine.moves(pos)
            seed = (seed &* 1103515245 &+ 12345) % 2147483648
            let m = ms.count > 1 ? Master.of(variant).best(states, seconds: 3, depth: 4, noise: 0) ?? ms[Int(seed >> 8) % ms.count] : ms[0]
            states.append(Engine.apply(pos, m)); moves.append(m)
        }
        if pos.turn != human && mode == .bot { states.removeLast(); moves.removeLast() }
        if let m = legal.last { sel = m.from; prefix = [m.from] }
    }
    #endif
}

/// Daily puzzles, the same list and order as in the Android game.
struct Puzzle: Decodable {
    let p: String
    let line: [Move]
    private enum Key: String, CodingKey { case p, l }
    private enum Part: Decodable {
        case sq(Int), cut
        init(from d: Decoder) throws { let c = try d.singleValueContainer(); if let i = try? c.decode(Int.self) { self = .sq(i) } else { self = .cut } }
    }
    /// A move is written as [square, square…, "x", taken square…].
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: Key.self)
        p = try c.decode(String.self, forKey: .p)
        line = try c.decode([[Part]].self, forKey: .l).map { row in
            var path: [Int] = [], caps: [Int] = [], after = false
            for x in row { switch x { case .cut: after = true; case .sq(let i): if after { caps.append(i) } else { path.append(i) } } }
            return Move(path: path, caps: caps)
        }
    }

    private static func num(_ d: Date) -> Int { let c = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: d); return c.year! * 10000 + c.month! * 100 + c.day! }
    static func today() -> Int { num(Date()) }
    static func yesterday() -> Int { num(Calendar(identifier: .gregorian).date(byAdding: .day, value: -1, to: Date())!) }
    static func ofToday() -> Puzzle? {
        guard let u = Bundle.main.url(forResource: "puzzles", withExtension: "json"), let data = try? Data(contentsOf: u),
              let all = try? JSONDecoder().decode([Puzzle].self, from: data), !all.isEmpty else { return nil }
        let cal = Calendar(identifier: .gregorian), start = cal.date(from: DateComponents(year: 2026, month: 1, day: 1))!
        let days = cal.dateComponents([.day], from: start, to: cal.startOfDay(for: Date())).day ?? 0
        return all[((days % all.count) + all.count) % all.count]
    }
}
