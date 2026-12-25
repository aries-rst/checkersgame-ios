import SwiftUI

extension Color {
    init(_ hex: UInt32) {
        self.init(.sRGB, red: Double((hex >> 16) & 255) / 255, green: Double((hex >> 8) & 255) / 255, blue: Double(hex & 255) / 255, opacity: Double(hex >> 24) / 255)
    }
}

struct UiPal { var bg, bg2, panel, text, muted, accent, danger, onAccent: Color }
struct BoardPal { var light, dark, frame, frame2: Color; var pattern = false; var grain = 0.06; var coord = Color(0x73000000) }

/// The nine board themes of the Android game.
final class Theme: ObservableObject {
    static let shared = Theme()
    static let ids = ["walnut", "maple", "wenge", "cherry", "tournament", "suzani", "bukhara", "samarkand", "ebony"]
    private let d = UserDefaults.standard
    @Published var id: String { didSet { if !Shots.active { d.set(id, forKey: "theme") } } }
    @Published var coords: Bool { didSet { d.set(coords, forKey: "coords") } }
    @Published var showMoves: Bool { didSet { d.set(showMoves, forKey: "showMoves") } }
    private init() {
        id = d.string(forKey: "theme") ?? "walnut"
        coords = d.object(forKey: "coords") as? Bool ?? true
        showMoves = d.object(forKey: "showMoves") as? Bool ?? true
    }
    var ui: UiPal { Theme.ui(id) }
    var board: BoardPal { Theme.board(id) }

    static func ui(_ t: String) -> UiPal {
        func p(_ a: UInt32, _ b: UInt32, _ c: UInt32, _ d: UInt32, _ e: UInt32, _ f: UInt32, _ g: UInt32) -> UiPal {
            UiPal(bg: Color(a), bg2: Color(b), panel: Color(c), text: Color(d), muted: Color(e), accent: Color(f), danger: Color(g), onAccent: Color(0xFF1D140A))
        }
        switch t {
        case "tournament": return p(0xFF0F2A1C, 0xFF174029, 0xFF133522, 0xFFF1EFE6, 0xFFB6C9BB, 0xFFE0B04F, 0xFFFF7A66)
        case "suzani": return p(0xFF3A1018, 0xFF521A24, 0xFF461520, 0xFFFBEEE0, 0xFFE0BFB0, 0xFFE8B24A, 0xFFFF8A6A)
        case "bukhara": return p(0xFF0B2A2E, 0xFF123D42, 0xFF0F3438, 0xFFF4EAD2, 0xFFB9C9C4, 0xFFE0B04F, 0xFFD0644A)
        case "samarkand": return p(0xFF0A1F3A, 0xFF13305A, 0xFF0F2848, 0xFFF2ECDC, 0xFFA9BDD6, 0xFFE3B04B, 0xFFE0644A)
        case "ebony": return p(0xFF0E0C0B, 0xFF1E1A16, 0xFF171410, 0xFFF3EAD6, 0xFFB9AB8A, 0xFFC9A34A, 0xFFE06A5A)
        default: return p(0xFF2A1A10, 0xFF3A2516, 0xFF33200F, 0xFFFBEFD9, 0xFFD8C2A0, 0xFFE8A94B, 0xFFD0644A)
        }
    }

    static func board(_ t: String) -> BoardPal {
        func p(_ a: UInt32, _ b: UInt32, _ c: UInt32, _ d: UInt32) -> BoardPal { BoardPal(light: Color(a), dark: Color(b), frame: Color(c), frame2: Color(d)) }
        var r: BoardPal
        switch t {
        case "maple": return p(0xFFF5E2BD, 0xFFC08746, 0xFF7A4A22, 0xFF94602F)
        case "wenge": return p(0xFFCFA77C, 0xFF3D2A1D, 0xFF24170E, 0xFF3A2617)
        case "cherry": return p(0xFFEFC9A4, 0xFF8E3B26, 0xFF4F1D12, 0xFF6E2A1A)
        case "tournament": r = p(0xFFEEEED2, 0xFF6F8F4E, 0xFF3B4A2A, 0xFF4F6338); r.grain = 0.02; return r
        case "suzani": r = p(0xFFF4E3C3, 0xFF9B2D2D, 0xFF1F3D6B, 0xFFC9962B)
        case "bukhara": r = p(0xFFEFE6D2, 0xFF1F6F78, 0xFFC9962B, 0xFF1A4A52)
        case "samarkand": r = p(0xFFF1E4C8, 0xFF2C4F8A, 0xFF0F2A52, 0xFFD9B45A)
        case "ebony": r = p(0xFFD9C3A0, 0xFF1E1A17, 0xFF0F0C0A, 0xFF2A221C); r.coord = Color(0x99C9A34A); return r
        default: return p(0xFFE9CB9B, 0xFF8A5A2E, 0xFF4A2C17, 0xFF6B4224)
        }
        r.pattern = true; r.grain = 0.03
        return r
    }
}

/// A piece on its way: it visits the squares of the path one after another, then the taken pieces fade out.
struct Flight: Equatable {
    var piece: Int
    var move: Move
    var start = Date()
    var step: Double
    var fade: Double { move.caps.isEmpty ? 0 : 0.16 }
    var total: Double { Double(move.path.count - 1) * step + fade }

    init(piece: Int, move: Move) { self.piece = piece; self.move = move; step = UIAccessibility.isReduceMotionEnabled ? 0.02 : 0.2 }

    /// Fractional row and column at this moment and how visible the taken pieces still are.
    func at(_ now: Date, _ n: Int) -> (r: Double, c: Double, caps: Double) {
        let t = now.timeIntervalSince(start), legs = move.path.count - 1
        if t >= Double(legs) * step { return (Double(move.to / n), Double(move.to % n), fade > 0 ? max(0, 1 - (t - Double(legs) * step) / fade) : 1) }
        let i = max(0, min(legs - 1, Int(t / step))), f = max(0, min(1, t / step - Double(i))), e = f * f * (3 - 2 * f)
        let a = move.path[i], b = move.path[i + 1]
        return (Double(a / n) + Double(b / n - a / n) * e, Double(a % n) + Double(b % n - a % n) * e, 1)
    }
}

/// What the board shows; rot: clockwise quarter turns.
struct BoardShot: Equatable {
    var n: Int
    var b: [Int]
    var rot = 0
    var last: [Int] = []
    var hint: [Int] = []
    var sel: Int? = nil
    var prefix: [Int] = []
    var ends: [Int] = []      // where the chosen piece may finish
    var vias: [Int] = []      // the next square of a longer capture
    var must: Set<Int> = []   // pieces that have to capture
    var flight: Flight? = nil
}

struct BoardView: View {
    var shot: BoardShot
    var tap: (Int) -> Void = { _ in }
    @ObservedObject private var theme = Theme.shared

    private static let edge = 0.045
    private static func square(_ n: Int, _ r: Int, _ c: Int, _ rot: Int) -> Int {
        switch rot {
        case 1: return (n - 1 - c) * n + r
        case 2: return (n - 1 - r) * n + (n - 1 - c)
        case 3: return c * n + (n - 1 - r)
        default: return r * n + c
        }
    }
    private static func shown(_ n: Int, _ r: Double, _ c: Double, _ rot: Int) -> (r: Double, c: Double) {
        let m = Double(n - 1)
        switch rot {
        case 1: return (c, m - r)
        case 2: return (m - r, m - c)
        case 3: return (m - c, r)
        default: return (r, c)
        }
    }

    var body: some View {
        GeometryReader { geo in
            let w = min(geo.size.width, geo.size.height), n = shot.n
            let f = w * BoardView.edge, cell = (w - 2 * f) / CGFloat(n)
            let s = shot, pal = theme.board, coords = theme.coords
            ZStack {
                Canvas { ctx, _ in BoardView.ground(&ctx, w, n, s.rot, pal, coords) }
                TimelineView(.animation(paused: s.flight == nil)) { time in
                    Canvas { ctx, _ in BoardView.pieces(&ctx, w, s, time.date) }
                }
            }
            .frame(width: w, height: w)
            .contentShape(Rectangle())
            .gesture(SpatialTapGesture().onEnded { g in
                let c = Int(floor((g.location.x - f) / cell)), r = Int(floor((g.location.y - f) / cell))
                if r >= 0 && r < n && c >= 0 && c < n { tap(BoardView.square(n, r, c, s.rot)) }
            })
            .position(x: geo.size.width / 2, y: geo.size.height / 2)
        }
        .aspectRatio(1, contentMode: .fit)
        .environment(\.layoutDirection, .leftToRight)
        .accessibilityLabel(k("title"))
    }

    private static func ground(_ ctx: inout GraphicsContext, _ w: CGFloat, _ n: Int, _ rot: Int, _ pal: BoardPal, _ coords: Bool) {
        let f = w * edge, cell = (w - 2 * f) / CGFloat(n)
        let whole = CGRect(x: 0, y: 0, width: w, height: w), rounded = RoundedRectangle(cornerRadius: w * 0.025).path(in: whole)
        ctx.fill(rounded, with: .color(pal.frame))
        var c2 = ctx
        c2.clip(to: rounded)
        if pal.pattern {
            var lines = Path(), x = -w
            while x < w { lines.move(to: CGPoint(x: x, y: 0)); lines.addLine(to: CGPoint(x: x + w, y: w)); x += f * 1.5 }
            c2.stroke(lines, with: .color(pal.frame2), lineWidth: f * 0.32)
            var q = f * 0.5, dots = Path()
            while q < w {
                for o in [CGPoint(x: q, y: f * 0.5), CGPoint(x: q, y: w - f * 0.5), CGPoint(x: f * 0.5, y: q), CGPoint(x: w - f * 0.5, y: q)] {
                    dots.addEllipse(in: CGRect(x: o.x - f * 0.13, y: o.y - f * 0.13, width: f * 0.26, height: f * 0.26))
                }
                q += f * 1.5
            }
            c2.fill(dots, with: .color(pal.light))
        } else {
            var lines = Path()
            for i in 0..<18 { let y = w * (CGFloat(i) + 0.5) / 18; lines.move(to: CGPoint(x: 0, y: y)); lines.addLine(to: CGPoint(x: w, y: y + w * 0.01)) }
            c2.stroke(lines, with: .color(.white.opacity(0.05)), lineWidth: w * 0.004)
        }
        ctx.stroke(Path(CGRect(x: f * 0.62, y: f * 0.62, width: w - f * 1.24, height: w - f * 1.24)), with: .color(pal.frame2), lineWidth: f * 0.16)
        var grain = Path()
        for r in 0..<n { for c in 0..<n {
            let x = f + CGFloat(c) * cell, y = f + CGFloat(r) * cell
            ctx.fill(Path(CGRect(x: x, y: y, width: cell + 0.6, height: cell + 0.6)), with: .color((r + c + rot) % 2 == 1 ? pal.dark : pal.light))
            for q in 0..<3 {
                let h = ((r * 31 + c * 17 + q * 7) * 37) % 100, yy = y + cell * (0.12 + 0.76 * CGFloat(h) / 100)
                grain.move(to: CGPoint(x: x, y: yy)); grain.addLine(to: CGPoint(x: x + cell, y: yy + cell * 0.05))
            }
        } }
        ctx.stroke(grain, with: .color(.black.opacity(pal.grain)), lineWidth: cell * 0.025)
        guard coords else { return }
        func letter(_ sq: Int) -> String { String(UnicodeScalar(UInt8(97 + sq % n))) }
        func number(_ sq: Int) -> String { "\(n - sq / n)" }
        let font = Font.system(size: cell * 0.2, weight: .medium)
        for i in 0..<n {
            let a = square(n, n - 1, i, rot), b = square(n, i, 0, rot)
            ctx.draw(Text(rot % 2 == 0 ? letter(a) : number(a)).font(font).foregroundColor(pal.coord), at: CGPoint(x: f + CGFloat(i) * cell + cell * 0.95, y: f + CGFloat(n) * cell - cell * 0.02), anchor: .bottomTrailing)
            ctx.draw(Text(rot % 2 == 0 ? number(b) : letter(b)).font(font).foregroundColor(pal.coord), at: CGPoint(x: f + cell * 0.05, y: f + CGFloat(i) * cell + cell * 0.02), anchor: .topLeading)
        }
    }

    private static func pieces(_ ctx: inout GraphicsContext, _ w: CGFloat, _ s: BoardShot, _ now: Date) {
        let n = s.n, f = w * edge, cell = (w - 2 * f) / CGFloat(n)
        func corner(_ sq: Int) -> CGPoint { let p = shown(n, Double(sq / n), Double(sq % n), s.rot); return CGPoint(x: f + CGFloat(p.c) * cell, y: f + CGFloat(p.r) * cell) }
        func box(_ sq: Int, _ inset: CGFloat = 0) -> Path { let o = corner(sq); return Path(CGRect(x: o.x + inset, y: o.y + inset, width: cell - 2 * inset, height: cell - 2 * inset)) }
        func center(_ sq: Int) -> CGPoint { let o = corner(sq); return CGPoint(x: o.x + cell / 2, y: o.y + cell / 2) }
        func dot(_ sq: Int, _ r: CGFloat) -> Path { let o = center(sq); return Path(ellipseIn: CGRect(x: o.x - r, y: o.y - r, width: 2 * r, height: 2 * r)) }
        for sq in s.last { ctx.fill(box(sq), with: .color(Color(0x47FFD666))) }
        for sq in s.hint { ctx.fill(box(sq), with: .color(Color(0x5560D060))); ctx.stroke(box(sq, cell * 0.04), with: .color(Color(0xFF7EE08A)), lineWidth: cell * 0.07) }
        for sq in s.prefix.dropFirst() { ctx.stroke(box(sq, cell * 0.04), with: .color(Color(0xCCFFE68C)), lineWidth: cell * 0.07) }
        for sq in s.ends { ctx.fill(dot(sq, cell * 0.15), with: .color(Color(0xC8FFE68C))) }
        for sq in s.vias where !s.ends.contains(sq) { ctx.fill(dot(sq, cell * 0.1), with: .color(Color(0x73FFE68C))) }
        let fl = s.flight.map { ($0, $0.at(now, n)) }
        for sq in 0..<(n * n) where s.b[sq] != 0 {
            if let (a, at) = fl {
                if sq == a.move.from { continue }
                piece(&ctx, center(sq), cell * 0.42, s.b[sq], a.move.caps.contains(sq) ? at.caps : 1)
            } else { piece(&ctx, center(sq), cell * 0.42, s.b[sq], 1, sel: sq == s.sel, must: s.must.contains(sq)) }
        }
        if let (a, at) = fl {
            let p = shown(n, at.r, at.c, s.rot)
            piece(&ctx, CGPoint(x: f + (CGFloat(p.c) + 0.5) * cell, y: f + (CGFloat(p.r) + 0.5) * cell), cell * 0.445, a.piece, 1, lifted: true)
        }
    }

    /// A wooden checker: drop shadow, round body, turned rings and a gold crown for kings.
    static func piece(_ context: inout GraphicsContext, _ o: CGPoint, _ r: CGFloat, _ p: Int, _ alpha: Double, sel: Bool = false, must: Bool = false, lifted: Bool = false) {
        guard alpha > 0.01 else { return }
        var ctx = context
        ctx.opacity = alpha
        func ring(_ q: CGFloat, _ dy: CGFloat = 0, _ dx: CGFloat = 0) -> Path { Path(ellipseIn: CGRect(x: o.x - q + dx, y: o.y - q + dy, width: 2 * q, height: 2 * q)) }
        let white = p > 0
        ctx.fill(ring(r, r * (lifted ? 0.24 : 0.12), r * 0.06), with: .color(.black.opacity(0.35)))
        let cols = white ? [Color(0xFFFFFDF6), Color(0xFFEFE2C6), Color(0xFFCDB68C)] : [Color(0xFF6B6B6B), Color(0xFF2A2A2A), Color(0xFF0C0C0C)]
        ctx.fill(ring(r), with: .radialGradient(Gradient(colors: cols), center: CGPoint(x: o.x - r * 0.3, y: o.y - r * 0.35), startRadius: 0, endRadius: r * 1.5))
        ctx.stroke(ring(r * 0.97), with: .color(white ? Color(0x40000000) : Color(0x30FFFFFF)), lineWidth: r * 0.05)
        ctx.stroke(ring(r * 0.66), with: .color(white ? Color(0x33000000) : Color(0x26FFFFFF)), lineWidth: r * 0.06)
        if abs(p) == 2 {
            let q = r * 1.1 / 24, z = CGPoint(x: o.x - 12 * q, y: o.y - 12.5 * q)
            var crown = Path()
            crown.addLines([(3, 18), (21, 18), (19.5, 9), (15, 13), (12, 6), (9, 13), (4.5, 9)].map { CGPoint(x: z.x + CGFloat($0.0) * q, y: z.y + CGFloat($0.1) * q) })
            crown.closeSubpath()
            ctx.fill(crown, with: .color(Color(0xFFD4A24C)))
            ctx.stroke(crown, with: .color(Color(0xFF7A5414)), lineWidth: q * 1.1)
        }
        if sel { ctx.stroke(ring(r * 1.06), with: .color(Color(0xFFFFD76A)), lineWidth: r * 0.14) }
        if must { ctx.stroke(ring(r * 1.05), with: .color(Color(0xD9FF7850)), lineWidth: r * 0.12) }
    }
}

/// One checker as a picture (logo, player lines).
struct PieceView: View {
    let p: Int
    var body: some View {
        Canvas { ctx, s in BoardView.piece(&ctx, CGPoint(x: s.width / 2, y: s.height / 2), s.width * 0.42, p, 1) }
    }
}
