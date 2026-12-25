import Foundation

/// The computer opponent: a fast search over dark squares only (numbered 0… from the top left) with a table of known
/// positions and weights learned from games against itself (MasterWeights). The same algorithm as in the Android game (Master.kt).
final class Master {
    private static var made: [Variant: Master] = [:]
    private static let lock = NSLock()
    static func of(_ v: Variant) -> Master {
        lock.lock(); defer { lock.unlock() }
        if let m = made[v] { return m }
        let m = Master(v); made[v] = m
        return m
    }

    private static let PLY = 96, MOVES = 160, TT = 1 << 18, WIN = 100_000, INF = 1_000_000

    private typealias Ints = UnsafeMutablePointer<Int32>
    private static func ints(_ n: Int) -> Ints { let p = Ints.allocate(capacity: n); p.initialize(repeating: 0, count: n); return p }
    private static func longs(_ n: Int) -> UnsafeMutablePointer<UInt64> { let p = UnsafeMutablePointer<UInt64>.allocate(capacity: n); p.initialize(repeating: 0, count: n); return p }

    private let v: Variant
    private let n: Int, cells: Int
    private let flying: Bool, manBack: Bool, promoteMid: Bool, endOnPromote: Bool, maxCapture: Bool, giveaway: Bool, kingDraw: Int
    private let nb: Ints        // direction * cells + square -> the next dark square or -1
    private let row: Ints
    private let b: Ints
    private var side: Int32 = 1
    private var quiet = 0
    private var hash: UInt64 = 0
    private let zob: UnsafeMutablePointer<UInt64>
    private var zobSide: UInt64 = 0
    private let w: Ints

    // generated moves: from | to << 8 | promoted << 16, and the captured squares as bits
    private let mv: Ints, order: Ints, cnt: Ints, capPc: Ints, killer: Ints, hist: Ints, tmpTo: Ints, tmpK: Ints
    private let mc: UnsafeMutablePointer<UInt64>
    private let keys: UnsafeMutablePointer<UInt64>
    private var keyN = 0
    private let ttKey: UnsafeMutablePointer<UInt64>
    private let ttMove: Ints
    private let ttInfo: UnsafeMutablePointer<UInt32>  // score + 2^20 | depth << 21 | kind << 29

    private(set) var nodes = 0
    private(set) var depthDone = 0
    private var deadline: UInt64 = 0
    private var stop = false

    private init(_ v: Variant) {
        typealias M = Master
        self.v = v
        n = v.n; cells = n * n / 2
        flying = v.flying; manBack = v.manBack; promoteMid = v.promoteMid; endOnPromote = v.endOnPromote
        maxCapture = v.maxCapture; giveaway = v.giveaway; kingDraw = v.kingDraw
        nb = M.ints(4 * cells); row = M.ints(cells); b = M.ints(cells)
        zob = M.longs(5 * cells)
        let we = MasterWeights.of(v)
        w = M.ints(we.count)
        for (i, x) in we.enumerated() { w[i] = Int32(x) }
        mv = M.ints(M.PLY * M.MOVES); order = M.ints(M.PLY * M.MOVES); cnt = M.ints(M.PLY); capPc = M.ints(M.PLY * 24)
        killer = M.ints(M.PLY * 2); hist = M.ints(2 * cells * cells); tmpTo = M.ints(320); tmpK = M.ints(320)
        mc = M.longs(M.PLY * M.MOVES); keys = M.longs(600 + M.PLY)
        ttKey = M.longs(M.TT); ttMove = M.ints(M.TT)
        ttInfo = UnsafeMutablePointer<UInt32>.allocate(capacity: M.TT); ttInfo.initialize(repeating: 0, count: M.TT)
        for s in 0..<cells {
            let r = s / (n / 2), c = (s % (n / 2)) * 2 + (r % 2 == 0 ? 1 : 0)
            row[s] = Int32(r)
            for d in 0..<4 {
                let r2 = r + (d < 2 ? -1 : 1), c2 = c + (d % 2 == 0 ? -1 : 1)
                nb[d * cells + s] = r2 >= 0 && r2 < n && c2 >= 0 && c2 < n ? Int32(r2 * (n / 2) + c2 / 2) : -1
            }
        }
        var x: UInt64 = 0x9E3779B97F4A7C15
        func next() -> UInt64 { x ^= x << 13; x ^= x >> 7; x ^= x << 17; return x }
        for i in 0..<(5 * cells) { zob[i] = next() }
        zobSide = next()
    }

    private func full(_ s: Int) -> Int { let r = s / (n / 2); return r * n + (s % (n / 2)) * 2 + (r % 2 == 0 ? 1 : 0) }

    private func load(_ p: Pos) {
        hash = 0
        for s in 0..<cells {
            b[s] = Int32(p.b[full(s)])
            if b[s] != 0 { hash ^= zob[(Int(b[s]) + 2) * cells + s] }
        }
        side = Int32(p.turn); quiet = p.quiet
        if side < 0 { hash ^= zobSide }
    }

    // MARK: Moves

    @inline(__always) private func add(_ ply: Int, _ from: Int, _ to: Int, _ promo: Bool, _ caps: UInt64) {
        let base = ply * Master.MOVES, k = Int(cnt[ply])
        let m = Int32(from | to << 8 | (promo ? 1 << 16 : 0))
        if caps != 0 { for i in base..<(base + k) where mv[i] == m && mc[i] == caps { return } }
        if k >= Master.MOVES { return }
        mv[base + k] = m; mc[base + k] = caps; cnt[ply] = Int32(k + 1)
    }

    /// Captures from `cur`; true if there was at least one.
    private func capture(_ ply: Int, _ from: Int, _ cur: Int, _ wasMan: Bool, _ king: Bool, _ caps: UInt64, _ lvl: Int) -> Bool {
        let prow: Int32 = side == 1 ? 0 : Int32(n - 1)
        var any = false
        let far = king && flying
        for d in 0..<4 {
            if !king && !manBack && (d < 2 ? 1 : -1) != side { continue }
            let go = nb + d * cells
            var x = Int(go[cur])
            if far { while x >= 0 && b[x] == 0 { x = Int(go[x]) } }
            if x < 0 || b[x] * side >= 0 || (caps >> UInt64(x)) & 1 != 0 { continue }
            var l = Int(go[x])
            if l < 0 || b[l] != 0 { continue }
            any = true
            let nc = caps | (1 << UInt64(x))
            let t0 = lvl * 10
            var tn = 0, cont = false
            while l >= 0 && b[l] == 0 {
                var k2 = king, end = false
                if !king && row[l] == prow { if promoteMid { k2 = true } else if endOnPromote { end = true } }
                if !end && lvl < 30 && capture(ply, from, l, wasMan, k2, nc, lvl + 1) { cont = true }
                else { tmpTo[t0 + tn] = Int32(l); tmpK[t0 + tn] = k2 ? 1 : 0; tn += 1 }
                if !far { break }
                l = Int(go[l])
            }
            if !cont { for i in 0..<tn { let to = Int(tmpTo[t0 + i]); add(ply, from, to, wasMan && (tmpK[t0 + i] != 0 || row[to] == prow), nc) } }
        }
        return any
    }

    /// Fills the list of this ply; true if the moves are captures.
    private func gen(_ ply: Int) -> Bool {
        cnt[ply] = 0
        for s in 0..<cells {
            let pc = b[s]
            if pc * side <= 0 { continue }
            b[s] = 0
            _ = capture(ply, s, s, abs(pc) == 1, abs(pc) == 2, 0, 0)
            b[s] = pc
        }
        let base = ply * Master.MOVES
        if cnt[ply] > 0 {
            if maxCapture {
                var mx = 0
                for i in base..<(base + Int(cnt[ply])) { mx = max(mx, mc[i].nonzeroBitCount) }
                var k = base
                for i in base..<(base + Int(cnt[ply])) where mc[i].nonzeroBitCount == mx { mv[k] = mv[i]; mc[k] = mc[i]; k += 1 }
                cnt[ply] = Int32(k - base)
            }
            return true
        }
        let prow: Int32 = side == 1 ? 0 : Int32(n - 1)
        for s in 0..<cells {
            let pc = b[s]
            if pc * side <= 0 { continue }
            let king = abs(pc) == 2
            for d in 0..<4 {
                if !king && (d < 2 ? 1 : -1) != side { continue }
                let go = nb + d * cells
                var x = Int(go[s])
                while x >= 0 && b[x] == 0 {
                    add(ply, s, x, !king && row[x] == prow, 0)
                    if !(king && flying) { break }
                    x = Int(go[x])
                }
            }
        }
        return false
    }

    private func make(_ ply: Int, _ m: Int32, _ caps: UInt64) {
        let from = Int(m & 255), to = Int((m >> 8) & 255), pc = b[from]
        b[from] = 0
        hash ^= zob[(Int(pc) + 2) * cells + from]
        var c = caps, i = ply * 24
        while c != 0 {
            let x = c.trailingZeroBitCount
            c &= c - 1
            capPc[i] = b[x]; i += 1
            hash ^= zob[(Int(b[x]) + 2) * cells + x]
            b[x] = 0
        }
        let np = m >> 16 != 0 ? 2 * side : pc
        b[to] = np
        hash ^= zob[(Int(np) + 2) * cells + to] ^ zobSide
        quiet = caps == 0 && abs(pc) == 2 ? quiet + 1 : 0
        side = -side
    }

    private func unmake(_ ply: Int, _ m: Int32, _ caps: UInt64, _ oldHash: UInt64, _ oldQuiet: Int) {
        side = -side
        let from = Int(m & 255), to = Int((m >> 8) & 255), np = b[to]
        b[to] = 0
        b[from] = m >> 16 != 0 ? side : np
        var c = caps, i = ply * 24
        while c != 0 {
            let x = c.trailingZeroBitCount
            c &= c - 1
            b[x] = capPc[i]; i += 1
        }
        hash = oldHash; quiet = oldQuiet
    }

    // MARK: Evaluation

    /// Piece values by square, supported and blocked men, kings, the move; between the opening and the ending weights.
    private func evaluate() -> Int {
        let k = 2 * cells + 6
        var a: Int32 = 0, e: Int32 = 0, t = 0, kw = 0, kb = 0
        @inline(__always) func f(_ i: Int, _ x: Int32) { a += x * w[i]; e += x * w[k + i] }
        for s in 0..<cells {
            let pc = b[s]
            if pc == 0 { continue }
            t += 1
            let sg: Int32 = pc > 0 ? 1 : -1
            let at = pc > 0 ? s : cells - 1 - s
            if pc == 1 || pc == -1 {
                f(at, sg)
                let up = sg == 1
                let b1 = Int(nb[(up ? 2 : 1) * cells + s]), b2 = Int(nb[(up ? 3 : 0) * cells + s])
                let l = b1 < 0 || b[b1] * sg > 0, r = b2 < 0 || b[b2] * sg > 0
                if l && r { f(2 * cells, sg) } else if l || r { f(2 * cells + 1, sg) }
                let f1 = Int(nb[(up ? 0 : 3) * cells + s]), f2 = Int(nb[(up ? 1 : 2) * cells + s])
                if (f1 < 0 || b[f1] != 0) && (f2 < 0 || b[f2] != 0) { f(2 * cells + 2, sg) }
            } else {
                f(cells + at, sg)
                if sg == 1 { kw += 1 } else { kb += 1 }
            }
        }
        if kw > 0 { f(2 * cells + 3, 1) }
        if kb > 0 { f(2 * cells + 3, -1) }
        if kw > 0 && kb == 0 { f(2 * cells + 4, 1) }
        if kb > 0 && kw == 0 { f(2 * cells + 4, -1) }
        f(2 * cells + 5, side)
        let all = v.rows * n
        let s = (Int(a) * t + Int(e) * (all - t)) / all
        return side > 0 ? s : -s
    }

    // MARK: Search

    private func search(_ depthIn: Int, _ alphaIn: Int, _ beta: Int, _ ply: Int) -> Int {
        typealias M = Master
        nodes += 1
        if nodes & 1023 == 0 && DispatchTime.now().uptimeNanoseconds > deadline { stop = true }
        if stop { return 0 }
        if quiet >= kingDraw { return 0 }
        var i = keyN - 2
        let low = max(0, keyN - 60)
        while i >= low { if keys[i] == hash { return 0 }; i -= 1 }
        if ply >= M.PLY - 1 { return evaluate() }
        var alpha = alphaIn, depth = depthIn
        let slot = Int((hash ^ (hash >> 32)) & UInt64(M.TT - 1))
        var ttm: Int32 = 0
        if ttKey[slot] == hash {
            let inf = ttInfo[slot]
            ttm = ttMove[slot]
            if Int((inf >> 21) & 255) >= depth && depth > 0 {
                var s = Int(inf & 0x1FFFFF) - (1 << 20)
                if s > M.WIN - 200 { s -= ply } else if s < -M.WIN + 200 { s += ply }
                switch inf >> 29 {
                case 1: return s
                case 2: if s >= beta { return s }
                case 3: if s <= alpha { return s }
                default: break
                }
            }
        }
        let forced = gen(ply)
        let c = Int(cnt[ply])
        if c == 0 { return giveaway ? M.WIN - ply : -(M.WIN - ply) }
        if depth <= 0 { if !forced { return evaluate() }; depth = 0 }
        else if forced && c == 1 { depth += 1 }  // a forced reply costs nothing
        let base = ply * M.MOVES
        let h = hist + (side > 0 ? 0 : cells * cells)
        for i in base..<(base + c) {
            let m = mv[i]
            if m == ttm { order[i] = 1 << 30 }
            else if mc[i] != 0 { order[i] = (1 << 24) + Int32(mc[i].nonzeroBitCount) }
            else if m >> 16 != 0 { order[i] = 1 << 25 }
            else if m == killer[ply * 2] { order[i] = (1 << 23) + 1 }
            else if m == killer[ply * 2 + 1] { order[i] = 1 << 23 }
            else { order[i] = h[Int(m & 255) * cells + Int((m >> 8) & 255)] }
        }
        let oh = hash, oq = quiet, a0 = alpha
        var best = -M.INF, bm: Int32 = 0
        for k in 0..<c {
            var bi = base + k
            var j = bi + 1
            while j < base + c { if order[j] > order[bi] { bi = j }; j += 1 }
            let m = mv[bi], cp = mc[bi]
            mv[bi] = mv[base + k]; mc[bi] = mc[base + k]; order[bi] = order[base + k]
            mv[base + k] = m; mc[base + k] = cp
            keys[keyN] = oh; keyN += 1
            make(ply, m, cp)
            var s: Int
            if k == 0 { s = -search(depth - 1, -beta, -alpha, ply + 1) }
            else {
                let r = depth >= 3 && k >= 3 && cp == 0 && m >> 16 == 0 ? (k >= 8 && depth >= 6 ? 2 : 1) : 0
                s = -search(depth - 1 - r, -alpha - 1, -alpha, ply + 1)
                if s > alpha && r > 0 { s = -search(depth - 1, -alpha - 1, -alpha, ply + 1) }
                if s > alpha && s < beta { s = -search(depth - 1, -beta, -alpha, ply + 1) }
            }
            unmake(ply, m, cp, oh, oq)
            keyN -= 1
            if stop { return 0 }
            if s > best { best = s; bm = m }
            if s > alpha { alpha = s }
            if alpha >= beta {
                if cp == 0 {
                    if killer[ply * 2] != m { killer[ply * 2 + 1] = killer[ply * 2]; killer[ply * 2] = m }
                    let q = Int(m & 255) * cells + Int((m >> 8) & 255)
                    h[q] = min(h[q] + Int32(depth * depth), 1 << 22)
                }
                break
            }
        }
        var st = best
        if st > M.WIN - 200 { st += ply } else if st < -M.WIN + 200 { st -= ply }
        ttKey[slot] = oh; ttMove[slot] = bm
        ttInfo[slot] = UInt32(st + (1 << 20)) | UInt32(min(depth, 255)) << 21 | UInt32(best >= beta ? 2 : best <= a0 ? 3 : 1) << 29
        return best
    }

    private let busy = NSLock()

    /// The best move in the last position of the game; the earlier ones are needed for draws by repetition.
    /// `noise`: any move that is not worse than the best one by more than this may be chosen (weaker levels).
    func best(_ history: [Pos], seconds: Double, depth maxDepth: Int, noise: Int) -> Move? {
        typealias M = Master
        busy.lock(); defer { busy.unlock() }
        guard let p = history.last else { return nil }
        let legal = Engine.moves(p)
        depthDone = 0
        if legal.count <= 1 { return legal.first }
        keyN = 0
        for q in history.dropLast().suffix(80) { load(q); keys[keyN] = hash; keyN += 1 }
        load(p)
        for i in 0..<(2 * cells * cells) { hist[i] >>= 3 }
        for i in 0..<(M.PLY * 2) { killer[i] = 0 }
        nodes = 0; stop = false
        let t0 = DispatchTime.now().uptimeNanoseconds
        deadline = t0 + UInt64(seconds * 1e9)
        _ = gen(0)
        var root = (0..<Int(cnt[0])).map { (m: mv[$0], c: mc[$0], s: 0) }
        let oh = hash, oq = quiet
        for d in 1...maxDepth {
            var alpha = -M.INF, bi = 0
            for k in 0..<root.count {
                keys[keyN] = oh; keyN += 1
                make(0, root[k].m, root[k].c)
                var s: Int
                if k == 0 || noise > 0 { s = -search(d - 1, -M.INF, noise > 0 ? M.INF : -alpha, 1) }
                else {
                    s = -search(d - 1, -alpha - 1, -alpha, 1)
                    if s > alpha && !stop { s = -search(d - 1, -M.INF, -alpha, 1) }
                }
                unmake(0, root[k].m, root[k].c, oh, oq)
                keyN -= 1
                if stop { break }
                root[k].s = s
                if s > alpha { alpha = s; bi = k }
            }
            // an unfinished depth still counts if it has already found something better than the old best move
            if stop && bi == 0 { break }
            let top = root.remove(at: bi)
            root.insert(top, at: 0)
            if stop { break }
            depthDone = d
            if abs(alpha) > M.WIN - 200 || DispatchTime.now().uptimeNanoseconds - t0 > UInt64(seconds * 5e8) { break }
        }
        var pick = root[0]
        if noise > 0 && !stop { let top = pick.s; pick = root.filter { $0.s >= top - noise }.randomElement() ?? pick }
        let caps = (0..<cells).filter { (pick.c >> UInt64($0)) & 1 != 0 }.map(full).sorted()
        let from = full(Int(pick.m & 255)), to = full(Int((pick.m >> 8) & 255))
        return legal.first { $0.from == from && $0.to == to && $0.caps.sorted() == caps } ?? legal[0]
    }
}
