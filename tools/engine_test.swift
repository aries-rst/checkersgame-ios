import Foundation
// Checks the bot against the rules engine and measures it: swiftc -O Engine.swift Master.swift MasterWeights.swift main.swift
var seed: UInt64 = 7
func rnd(_ n: Int) -> Int { seed ^= seed << 13; seed ^= seed >> 7; seed ^= seed << 17; return Int(seed % UInt64(n)) }
for v in Variant.allCases {
    var nodes = 0, depth = 0, count = 0, longest = 0.0, win = [0, 0, 0]
    for g in 0..<4 {
        var h = [Engine.initial(v)]
        for _ in 0..<6 { h.append(Engine.apply(h.last!, Engine.moves(h.last!)[rnd(Engine.moves(h.last!).count)])) }
        while Engine.result(h) == nil && h.count < 160 {
            let p = h.last!, strong = (p.turn == 1) == (g % 2 == 0), t = Date()
            let m = strong ? Master.of(v).best(h, seconds: 0.5, depth: 60, noise: 0)! : Engine.botMove(h, 1)!
            if strong { nodes += Master.of(v).nodes; depth += Master.of(v).depthDone; count += 1; longest = max(longest, -t.timeIntervalSinceNow) }
            h.append(Engine.apply(p, m))
        }
        let r = Engine.result(h)?.winner ?? 0
        win[r == 0 ? 1 : (r == 1) == (g % 2 == 0) ? 0 : 2] += 1
    }
    print(v.rawValue, "depth", depth / max(1, count), "nodes per move", nodes / max(1, count), "longest", longest, "master won/draw/lost", win)
}
