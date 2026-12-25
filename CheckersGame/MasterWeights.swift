/// Piece values by square (men, then kings), then: man backed twice, once, blocked, any king, only king, the move; opening then ending.
enum MasterWeights {
    static func of(_ v: Variant) -> [Int] { [Int](repeating: 0, count: 2 * (v.n * v.n + 6)) }
}
