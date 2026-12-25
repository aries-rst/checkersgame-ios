import Foundation

/// Checkers rules, the same as in the Android game (Engine.kt).
/// Board index = row * n + column, row 0 is the top one; the playable squares have an odd row + column.
/// Pieces: 1 white man, 2 white king, -1 black man, -2 black king. White starts at the bottom and moves up.
enum Variant: String, Codable, CaseIterable {
    case russian, giveaway, international, english
    var n: Int { self == .international ? 10 : 8 }
    var rows: Int { self == .international ? 4 : 3 }
    var flying: Bool { self != .english }
    var manBack: Bool { self != .english }
    /// A man that reaches the last row during a capture goes on as a king.
    var promoteMid: Bool { self == .russian || self == .giveaway }
    /// A man that reaches the last row during a capture is crowned and the move ends.
    var endOnPromote: Bool { self == .english }
    var maxCapture: Bool { self == .international }
    var first: Int { self == .english ? -1 : 1 }
    var giveaway: Bool { self == .giveaway }
    /// Moves of kings only without a capture that make a draw (both sides counted).
    var kingDraw: Int { switch self { case .international: return 50; case .english: return 80; default: return 30 } }
    var kingVal: Int { self == .english ? 160 : 300 }
}

struct Move: Codable, Equatable {
    var path: [Int]
    var caps: [Int]
    var from: Int { path[0] }
    var to: Int { path[path.count - 1] }
    func same(_ o: Move) -> Bool { from == o.from && to == o.to && caps.sorted() == o.caps.sorted() }
}

struct Pos: Equatable {
    var v: Variant
    var b: [Int]
    var turn: Int
    var quiet: Int
    static func == (l: Pos, r: Pos) -> Bool { l.turn == r.turn && l.b == r.b }
}

/// winner: 1 / -1, or 0 for a draw; reason: a text key.
struct GameResult: Equatable { var winner: Int; var reason: String }

enum Engine {
    private static let dirs = [(-1, -1), (-1, 1), (1, -1), (1, 1)]

    static func initial(_ v: Variant) -> Pos {
        let n = v.n
        var b = [Int](repeating: 0, count: n * n)
        for r in 0..<n { for c in 0..<n where (r + c) % 2 == 1 { if r < v.rows { b[r * n + c] = -1 } else if r >= n - v.rows { b[r * n + c] = 1 } } }
        return Pos(v: v, b: b, turn: v.first, quiet: 0)
    }

    private static func capture(_ b: [Int], _ v: Variant, _ side: Int, _ cur: Int, _ king: Bool, _ path: [Int], _ caps: [Int], _ out: inout [Move]) {
        let n = v.n, r0 = cur / n, c0 = cur % n
        func on(_ r: Int, _ c: Int) -> Bool { r >= 0 && r < n && c >= 0 && c < n }
        for (dr, dc) in dirs {
            if !king && !v.manBack && dr != -side { continue }
            var r = r0 + dr, c = c0 + dc
            if king && v.flying { while on(r, c) && b[r * n + c] == 0 { r += dr; c += dc } }
            guard on(r, c) else { continue }
            let x = r * n + c
            if b[x] * side >= 0 || caps.contains(x) { continue }  // a piece already taken stays on the board and blocks the way
            var lands: [Int] = []
            var lr = r + dr, lc = c + dc
            while on(lr, lc) && b[lr * n + lc] == 0 {
                lands.append(lr * n + lc)
                if !(king && v.flying) { break }
                lr += dr; lc += dc
            }
            var ends: [Move] = [], cont = false
            let last = side == 1 ? 0 : n - 1
            for l in lands {
                var k2 = king, stop = false
                if !king && l / n == last { if v.promoteMid { k2 = true } else if v.endOnPromote { stop = true } }
                var sub: [Move] = []
                if !stop { capture(b, v, side, l, k2, path + [l], caps + [x], &sub) }
                if sub.isEmpty { ends.append(Move(path: path + [l], caps: caps + [x])) } else { cont = true; out += sub }
            }
            if !cont { out += ends }
        }
    }

    static func moves(_ p: Pos) -> [Move] {
        let v = p.v, n = v.n, side = p.turn
        var b = p.b
        var caps: [Move] = []
        for sq in 0..<(n * n) where b[sq] * side > 0 {
            let pc = b[sq]
            b[sq] = 0
            capture(b, v, side, sq, abs(pc) == 2, [sq], [], &caps)
            b[sq] = pc
        }
        if !caps.isEmpty {
            if v.maxCapture { let m = caps.map { $0.caps.count }.max()!; caps = caps.filter { $0.caps.count == m } }
            var out: [Move] = []
            for m in caps where !out.contains(where: { $0.path == m.path && $0.caps.sorted() == m.caps.sorted() }) { out.append(m) }
            return out
        }
        var quiet: [Move] = []
        for sq in 0..<(n * n) where b[sq] * side > 0 {
            let king = abs(b[sq]) == 2
            for (dr, dc) in dirs where king || dr == -side {
                var r = sq / n + dr, c = sq % n + dc
                while r >= 0 && r < n && c >= 0 && c < n && b[r * n + c] == 0 {
                    quiet.append(Move(path: [sq, r * n + c], caps: []))
                    if !(king && v.flying) { break }
                    r += dr; c += dc
                }
            }
        }
        return quiet
    }

    static func apply(_ p: Pos, _ m: Move) -> Pos {
        let v = p.v, n = v.n
        var b = p.b
        let pc = b[m.from]
        b[m.from] = 0
        for x in m.caps { b[x] = 0 }
        var np = pc
        if abs(pc) == 1 {
            let last = p.turn == 1 ? 0 : n - 1
            if v.promoteMid ? m.path.dropFirst().contains(where: { $0 / n == last }) : m.to / n == last { np = 2 * p.turn }
        }
        b[m.to] = np
        return Pos(v: v, b: b, turn: -p.turn, quiet: m.caps.isEmpty && abs(pc) == 2 ? p.quiet + 1 : 0)
    }

    static func count(_ p: Pos, _ side: Int) -> (men: Int, kings: Int) { (p.b.filter { $0 == side }.count, p.b.filter { $0 == 2 * side }.count) }

    static func result(_ history: [Pos]) -> GameResult? {
        guard let p = history.last else { return nil }
        if moves(p).isEmpty { return GameResult(winner: p.v.giveaway ? p.turn : -p.turn, reason: "noMoves") }
        if p.quiet >= p.v.kingDraw { return GameResult(winner: 0, reason: "drawKings") }
        if history.filter({ $0 == p }).count >= 3 { return GameResult(winner: 0, reason: "drawRep") }
        return nil
    }

    /// level: 0 easy, 1 medium, 2 hard, 3 master. Runs for up to 2.5 seconds: call it in the background.
    static func botMove(_ history: [Pos], _ level: Int) -> Move? {
        guard let p = history.last else { return nil }
        let ms = moves(p)
        if ms.count <= 1 { return ms.first }
        if level == 0 && Int.random(in: 0..<100) < 35 { return ms.randomElement() }
        let brain = Master.of(p.v)
        switch level {
        case 0: return brain.best(history, seconds: 1, depth: 2, noise: 60)
        case 1: return brain.best(history, seconds: 1, depth: p.v.n == 10 ? 3 : 4, noise: 12)
        case 2: return brain.best(history, seconds: 1.2, depth: p.v.n == 10 ? 6 : 7, noise: 0)
        default: return brain.best(history, seconds: 2.5, depth: 60, noise: 0)
        }
    }

    /// Daily puzzle position: one character per dark square from the top left: . w W b B (Russian rules, White to move).
    static func fromPuzzle(_ s: String) -> Pos {
        var b = [Int](repeating: 0, count: 64)
        let chars = Array(s)
        var i = 0
        for sq in 0..<64 where (sq / 8 + sq % 8) % 2 == 1 {
            if i < chars.count { b[sq] = ["w": 1, "W": 2, "b": -1, "B": -2][String(chars[i])] ?? 0 }
            i += 1
        }
        return Pos(v: .russian, b: b, turn: 1, quiet: 0)
    }
}
