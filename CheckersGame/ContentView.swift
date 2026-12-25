import SwiftUI

/// Buttons and cards in the colours of the chosen theme.
struct Wide: View {
    let icon: String
    let text: String
    var badge: String? = nil
    var primary = false
    @ObservedObject private var theme = Theme.shared
    var body: some View {
        let ui = theme.ui
        HStack(spacing: 10) {
            Image(systemName: icon).frame(width: 26)
            Text(text).fontWeight(.semibold).multilineTextAlignment(.leading)
            Spacer(minLength: 4)
            if let b = badge { Text(b).font(.subheadline.bold()).foregroundStyle(primary ? ui.onAccent : ui.accent) }
            if !primary { Image(systemName: "chevron.forward").font(.caption).opacity(0.6) }
        }
        .foregroundStyle(primary ? ui.onAccent : ui.text)
        .padding(.vertical, 14)
        .padding(.horizontal, 16)
        .background(RoundedRectangle(cornerRadius: 14).fill(primary ? ui.accent : ui.bg2)
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(ui.accent.opacity(primary ? 0 : 0.35), lineWidth: 1)))
    }
}

struct Chips: View {
    let title: String
    let items: [(String, Bool, () -> Void)]
    @ObservedObject private var theme = Theme.shared
    var body: some View {
        let ui = theme.ui
        VStack(alignment: .leading, spacing: 8) {
            Text(title.uppercased()).font(.caption.bold()).foregroundStyle(ui.muted)
            HStack(spacing: 8) {
                ForEach(Array(items.enumerated()), id: \.offset) { _, i in
                    Button { i.2(); Sfx.shared.play("tick") } label: {
                        Text(i.0).font(.system(size: 14, weight: .semibold)).multilineTextAlignment(.center).lineLimit(2).minimumScaleFactor(0.7)
                            .foregroundStyle(ui.text)
                            .padding(.horizontal, 4)
                            .frame(maxWidth: .infinity, minHeight: 46)
                            .background(RoundedRectangle(cornerRadius: 12).fill(i.1 ? ui.accent.opacity(0.24) : ui.bg2)
                                .overlay(RoundedRectangle(cornerRadius: 12).stroke(i.1 ? ui.accent : .clear, lineWidth: 1.5)))
                    }
                    .accessibilityAddTraits(i.1 ? .isSelected : [])
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

func levelName(_ l: Int) -> String { k(["easy", "medium", "hard", "master"][max(0, min(3, l))]) }
func variantName(_ v: Variant) -> String { k("v_" + v.rawValue) }

/// Two by two: the four rule sets.
struct VariantPicker: View {
    let selected: Variant
    let pick: (Variant) -> Void
    @ObservedObject private var theme = Theme.shared
    var body: some View {
        let ui = theme.ui
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible())], spacing: 10) {
            ForEach(Variant.allCases, id: \.self) { v in
                Button { pick(v); Sfx.shared.play("tick") } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(v.n == 10 ? "10×10" : "8×8").font(.caption.bold()).foregroundStyle(ui.accent)
                        Text(variantName(v)).font(.system(size: 16, weight: .bold)).foregroundStyle(ui.text).lineLimit(2).minimumScaleFactor(0.75)
                        Text(k("s_" + v.rawValue)).font(.caption).foregroundStyle(ui.muted).lineLimit(3)
                    }
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, minHeight: 84, alignment: .topLeading)
                    .padding(12)
                    .background(RoundedRectangle(cornerRadius: 14).fill(v == selected ? ui.accent.opacity(0.22) : ui.bg2)
                        .overlay(RoundedRectangle(cornerRadius: 14).stroke(ui.accent.opacity(v == selected ? 1 : 0.3), lineWidth: v == selected ? 2 : 1)))
                }
                .accessibilityAddTraits(v == selected ? .isSelected : [])
            }
        }
    }
}

struct ContentView: View {
    @StateObject private var store = StoreManager()
    @ObservedObject private var lang = AppLang.shared
    @ObservedObject private var theme = Theme.shared
    @ObservedObject private var update = UpdateCheck.shared
    @ObservedObject private var ads = AdsState.shared
    @Environment(\.openURL) private var openURL
    @State private var options = Store.options
    @State private var game: Game? = nil
    @State private var showGame = false
    @State private var auto = Store.auto
    @State private var daily = Store.daily
    @State private var sheet: Sheet? = nil

    enum Sheet: String, Identifiable { case saves, stats, settings, rules, premium, lobby; var id: String { rawValue } }

    var body: some View {
        let ui = theme.ui
        NavigationStack {
            ZStack {
                ui.bg.ignoresSafeArea()
                ScrollView {
                    VStack(spacing: 18) {
                        languageMenu
                        header
                        if update.available { Button { openURL(UpdateCheck.page) } label: { Wide(icon: "arrow.down.circle.fill", text: k("newVersion"), primary: true) } }
                        if let a = auto {
                            Button { start(Game(a)) } label: { Wide(icon: "play.fill", text: k("continue") + " · " + variantName(a.variant), primary: true) }
                        }
                        VariantPicker(selected: options.variant) { options.variant = $0 }
                        Chips(title: k("opponent"), items: [(k("vsBot"), options.mode == .bot, { options.mode = .bot }), (k("hotseat"), options.mode == .human, { options.mode = .human })])
                        if options.mode == .bot {
                            Chips(title: k("level"), items: (0..<4).map { l in (levelName(l), options.level == l, { options.level = l }) })
                            Chips(title: k("color"), items: [(k("white"), options.color == 1, { options.color = 1 }), (k("black"), options.color == -1, { options.color = -1 }), (k("random"), options.color == 0, { options.color = 0 })])
                        }
                        Button { Store.options = options; Store.auto = nil; start(Game(options)) } label: { Wide(icon: "circle.grid.cross.fill", text: k("start"), primary: true) }
                        VStack(spacing: 10) {
                            Button { openDaily() } label: { Wide(icon: "puzzlepiece.fill", text: k("daily"), badge: dailyBadge) }
                            Button { sheet = .lobby } label: { Wide(icon: "antenna.radiowaves.left.and.right", text: k("netBtn")) }
                            Button { sheet = .premium } label: { Wide(icon: "crown.fill", text: k("premTitle"), badge: store.isPremium ? "✓" : store.priceText) }
                        }
                        HStack(spacing: 10) {
                            small("folder.fill", k("savesShort"), .saves)
                            small("chart.bar.fill", k("stats"), .stats)
                            small("book.fill", k("rulesBtn"), .rules)
                            small("gearshape.fill", k("settings"), .settings)
                        }
                        Link(destination: SiteLinks.site) {
                            HStack {
                                Image(systemName: "globe").foregroundStyle(ui.accent)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(k("otherGames")).font(.subheadline.weight(.semibold)).foregroundStyle(ui.text)
                                    Text(verbatim: "arestilabs.com").font(.caption).foregroundStyle(ui.muted)
                                }
                                Spacer()
                                Image(systemName: "arrow.up.right.square").font(.caption).foregroundStyle(ui.accent)
                            }
                            .padding(12)
                            .background(RoundedRectangle(cornerRadius: 12).fill(ui.bg2.opacity(0.7)))
                        }
                        LegalLinks(color: ui.muted)
                        if ads.privacyOptions && !store.isPremium {
                            Button(k("adPrivacy")) { Ads.showPrivacyOptions() }.font(.footnote).foregroundStyle(ui.muted)
                        }
                    }
                    .padding(18)
                    .frame(maxWidth: 600)
                    .frame(maxWidth: .infinity)
                }
            }
            .safeAreaInset(edge: .bottom) { if !store.isPremium { BannerAdView().frame(maxWidth: .infinity) } }
            .navigationDestination(isPresented: $showGame) { if let g = game { GameScreen(game: g, store: store) } }
            .onChange(of: showGame) { if !$0 { auto = Store.auto; daily = Store.daily } }
            .sheet(item: $sheet) { s in
                Group {
                    switch s {
                    case .saves: SavesView { sv in sheet = nil; DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { start(Game(sv)) } }
                    case .stats: StatsView()
                    case .settings: SettingsView(store: store)
                    case .rules: RulesView(variant: options.variant)
                    case .premium: PremiumView(store: store)
                    case .lobby: LobbyView(store: store, variant: options.variant)
                    }
                }
                .environment(\.layoutDirection, lang.direction)
                .preferredColorScheme(.dark)
            }
        }
        .environment(\.layoutDirection, lang.direction)
        .tint(ui.accent)
        .preferredColorScheme(.dark)
        .onAppear {
            Ads.start()
            update.check()
            #if DEBUG
            openShot()
            #endif
        }
    }

    private func start(_ g: Game) { game = g; showGame = true }

    private var dailyBadge: String? {
        if daily.last == Puzzle.today() { return "✓ 🔥\(daily.streak)" }
        return daily.last == Puzzle.yesterday() && daily.streak > 0 ? "🔥\(daily.streak)" : nil
    }
    private func openDaily() { if let p = Puzzle.ofToday() { start(Game(puzzle: p)) } }

    private var languageMenu: some View {
        HStack {
            Spacer()
            Menu {
                ForEach(AppLang.all, id: \.code) { l in
                    Button { lang.code = l.code } label: { if l.code == lang.code { Label(l.name, systemImage: "checkmark") } else { Text(l.name) } }
                }
            } label: {
                HStack(spacing: 4) { Image(systemName: "globe"); Text(lang.name).fontWeight(.semibold) }
                    .font(.caption)
                    .foregroundStyle(theme.ui.text)
                    .padding(.vertical, 7)
                    .padding(.horizontal, 12)
                    .background(Capsule().fill(theme.ui.bg2).overlay(Capsule().stroke(theme.ui.accent.opacity(0.5), lineWidth: 1)))
            }
        }
    }

    private var header: some View {
        VStack(spacing: 4) {
            HStack(spacing: -10) { PieceView(p: -1).frame(width: 58, height: 58); PieceView(p: 2).frame(width: 58, height: 58) }.environment(\.layoutDirection, .leftToRight)
            Text(verbatim: "CHECKERS CLUB").font(.system(size: 27, weight: .heavy, design: .serif)).tracking(2).foregroundStyle(theme.ui.text)
            Text(k("subtitle")).font(.footnote).foregroundStyle(theme.ui.accent).multilineTextAlignment(.center)
        }
    }

    private func small(_ icon: String, _ text: String, _ s: Sheet) -> some View {
        Button { sheet = s } label: {
            VStack(spacing: 5) {
                Image(systemName: icon).font(.title3)
                Text(text).font(.caption2.bold()).lineLimit(2).multilineTextAlignment(.center).minimumScaleFactor(0.7)
            }
            .foregroundStyle(theme.ui.text)
            .padding(.horizontal, 3)
            .frame(maxWidth: .infinity, minHeight: 66)
            .background(RoundedRectangle(cornerRadius: 12).fill(theme.ui.bg2))
        }
    }

    #if DEBUG
    /// Opens a screen for the pictures made by the GitHub build ("-shot russian_en_suzani"); not in the App Store build.
    private func openShot() {
        guard let name = Shots.name else { return }
        if name == "switch" {  // the language changes while the screen is open
            lang.code = "ru"
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { lang.code = Shots.lang }
            return
        }
        lang.code = Shots.lang
        theme.id = Shots.theme
        options.level = 3
        if let v = Variant(rawValue: name) { options.variant = v; options.mode = .bot; options.color = 1; let g = Game(options); g.demo(); start(g); return }
        if name == "daily" { openDaily(); return }
        if name == "human" { options.mode = .human; let g = Game(options); g.demo(); start(g); return }
        sheet = Sheet(rawValue: name)
    }
    #endif
}

#Preview { ContentView() }
