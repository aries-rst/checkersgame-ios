import SwiftUI

struct GameScreen: View {
    @ObservedObject var game: Game
    @ObservedObject var store: StoreManager
    @ObservedObject private var lang = AppLang.shared
    @ObservedObject private var theme = Theme.shared
    @ObservedObject private var sfx = Sfx.shared
    @Environment(\.dismiss) private var dismiss
    @State private var showRules = false

    var body: some View {
        let ui = theme.ui, low = game.rot == 2 ? -1 : 1
        ZStack {
            ui.bg.ignoresSafeArea()
            VStack(spacing: 10) {
                Spacer(minLength: 0)
                if game.mode != .puzzle { player(-low) }
                BoardView(shot: game.shot(theme.showMoves)) { game.tap($0) }
                    .frame(maxWidth: 700)
                if game.mode != .puzzle { player(low) }
                Text(game.status).font(.headline).foregroundStyle(ui.accent).multilineTextAlignment(.center).lineLimit(3).frame(minHeight: 26)
                Spacer(minLength: 0)
                tools
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            if let t = game.toast {
                VStack { Spacer(); Text(t).font(.subheadline.bold()).multilineTextAlignment(.center).foregroundStyle(ui.onAccent).padding(.horizontal, 16).padding(.vertical, 10).background(Capsule().fill(ui.accent)).padding(.bottom, 92) }
                    .padding(.horizontal, 20)
                    .allowsHitTesting(false)
            }
            if let d = game.dialog { dialog(d) }
        }
        .safeAreaInset(edge: .bottom) { if !store.isPremium { BannerAdView().frame(maxWidth: .infinity) } }
        .navigationTitle(game.mode == .puzzle ? k("daily") : variantName(game.variant) + (game.mode == .bot ? " · " + levelName(game.level) : ""))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button { sfx.enabled.toggle() } label: { Image(systemName: sfx.enabled ? "speaker.wave.2.fill" : "speaker.slash.fill") }.accessibilityLabel(k("sound"))
                Menu {
                    if game.mode == .bot || game.mode == .human { Button { game.restart() } label: { Label(k("newGame"), systemImage: "plus") } }
                    if game.canResign { Button(role: .destructive) { game.resign() } label: { Label(k("resign"), systemImage: "flag") } }
                    if game.over != nil { Button { game.showOver() } label: { Label(game.resultText, systemImage: "flag.checkered") } }
                    Button { showRules = true } label: { Label(k("rulesBtn"), systemImage: "book") }
                } label: { Image(systemName: "ellipsis.circle") }
                .accessibilityLabel(k("menu"))
            }
        }
        .sheet(isPresented: $showRules) { RulesView(variant: game.variant).environment(\.layoutDirection, lang.direction).preferredColorScheme(.dark) }
        .onAppear { game.begin() }
        .onDisappear { if !showRules { game.stop() } }
        .onChange(of: game.leave) { if $0 { dismiss() } }
    }

    private func player(_ side: Int) -> some View {
        let ui = theme.ui, c = Engine.count(game.pos, side), on = game.over == nil && game.pos.turn == side
        let who: String
        switch game.mode {
        case .bot: who = side == game.human ? k("you") : k("bot") + " · " + levelName(game.level)
        case .net: who = side == game.human ? k("you") : k("opp")
        default: who = ""
        }
        return HStack(spacing: 8) {
            PieceView(p: side).frame(width: 24, height: 24)
            Text(game.colorName(side) + (who.isEmpty ? "" : " · " + who)).font(.subheadline.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7)
            Spacer()
            if game.thinking && on { ProgressView().controlSize(.small).tint(ui.accent) }
            Text("● \(c.men)").font(.subheadline.monospacedDigit())
            if c.kings > 0 { Label("\(c.kings)", systemImage: "crown.fill").font(.subheadline.monospacedDigit()).foregroundStyle(ui.accent) }
        }
        .foregroundStyle(ui.text)
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(RoundedRectangle(cornerRadius: 10).fill(ui.bg2).overlay(RoundedRectangle(cornerRadius: 10).stroke(on ? ui.accent : .clear, lineWidth: 2)))
    }

    private func tool(_ icon: String, _ text: String, _ enabled: Bool, _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            VStack(spacing: 4) {
                Image(systemName: icon).font(.system(size: 18, weight: .semibold))
                Text(text).font(.system(size: 11, weight: .medium)).lineLimit(1).minimumScaleFactor(0.6)
            }
            .foregroundStyle(theme.ui.text)
            .padding(.horizontal, 3)
            .frame(maxWidth: .infinity, minHeight: 52)
            .background(RoundedRectangle(cornerRadius: 12).fill(theme.ui.bg2))
            .opacity(enabled ? 1 : 0.4)
        }
        .disabled(!enabled)
    }

    private var tools: some View {
        HStack(spacing: 6) {
            if game.mode == .puzzle {
                tool("eye", k("pzShow"), game.flight == nil) { game.showSolution() }
                tool("arrow.counterclockwise", k("retry"), game.flight == nil) { game.retry() }
            } else if game.mode != .net {
                tool("arrow.uturn.backward", k("undo"), game.canUndo) { game.undo() }
                tool("arrow.uturn.forward", k("redo"), game.canRedo) { game.redo() }
            }
            if game.mode != .net { tool("lightbulb", k("hint"), game.canHint) { game.askHint() } }
            tool("rotate.right", k("flip"), true) { game.turnBoard() }
            if game.mode == .bot || game.mode == .human { tool("square.and.arrow.down", k("save"), game.canSave) { game.save() } }
        }
    }

    private func dialog(_ d: Dialog) -> some View {
        let ui = theme.ui
        return ZStack {
            Color.black.opacity(0.55).ignoresSafeArea()
            VStack(spacing: 13) {
                if let x = d.icon { Text(x).font(.system(size: 44)) }
                if let x = d.title { Text(x).font(.title2.bold()).foregroundStyle(ui.accent) }
                if let x = d.body { Text(x) }
                if let x = d.sub { Text(x).font(.subheadline).foregroundStyle(ui.muted) }
                if let s = d.share {
                    ShareLink(item: s) { Label(k("share"), systemImage: "square.and.arrow.up").font(.headline).frame(maxWidth: .infinity).padding(.vertical, 13).background(RoundedRectangle(cornerRadius: 14).fill(ui.bg2)) }
                }
                ForEach(d.buttons) { b in
                    Button { game.dialog = nil; b.run() } label: {
                        Text(b.label).font(.headline).foregroundStyle(b.primary ? ui.onAccent : ui.text).frame(maxWidth: .infinity).padding(.vertical, 13)
                            .background(RoundedRectangle(cornerRadius: 14).fill(b.primary ? ui.accent : ui.bg2))
                    }
                }
            }
            .foregroundStyle(ui.text)
            .multilineTextAlignment(.center)
            .padding(22)
            .background(RoundedRectangle(cornerRadius: 22).fill(ui.panel).overlay(RoundedRectangle(cornerRadius: 22).stroke(ui.accent.opacity(0.5), lineWidth: 1)))
            .frame(maxWidth: 380)
            .padding(24)
        }
    }
}
