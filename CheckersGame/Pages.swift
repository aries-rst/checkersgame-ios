import SwiftUI
import MultipeerConnectivity

/// A sheet in the colours of the theme with a title and a "Close" button.
struct Page<Content: View>: View {
    let title: String
    @ViewBuilder let content: () -> Content
    @ObservedObject private var theme = Theme.shared
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            ZStack {
                theme.ui.bg.ignoresSafeArea()
                ScrollView { VStack(spacing: 16) { content() }.padding(18).frame(maxWidth: 600).frame(maxWidth: .infinity) }
            }
            .foregroundStyle(theme.ui.text)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(k("close")) { dismiss() } } }
        }
        .tint(theme.ui.accent)
    }
}

struct RulesView: View {
    @State var variant: Variant
    @ObservedObject private var lang = AppLang.shared
    @ObservedObject private var theme = Theme.shared
    var body: some View {
        Page(title: k("rulesBtn")) {
            VariantPicker(selected: variant) { variant = $0 }
            Text(variantName(variant)).font(.title3.bold()).foregroundStyle(theme.ui.accent).frame(maxWidth: .infinity, alignment: .leading)
            Text(k("rules_" + variant.rawValue)).lineSpacing(5).frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

struct SavesView: View {
    let open: (Saved) -> Void
    @ObservedObject private var lang = AppLang.shared
    @ObservedObject private var theme = Theme.shared
    @State private var list = Store.saves
    @State private var doomed: Saved? = nil
    var body: some View {
        let ui = theme.ui
        Page(title: k("saves")) {
            if list.isEmpty { Text(k("noSaves")).foregroundStyle(ui.muted).padding(.top, 40) }
            ForEach(list) { s in
                HStack(spacing: 10) {
                    Button { open(s) } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(variantName(s.variant)).font(.headline).foregroundStyle(ui.text)
                            Text(s.mode == .bot ? k("vsBot") + " · " + levelName(s.level) : k("hotseat")).font(.subheadline).foregroundStyle(ui.muted)
                            Text(s.savedAt.formatted(date: .abbreviated, time: .shortened) + " · \((s.moves.count + 1) / 2)").font(.caption).foregroundStyle(ui.muted)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    Button { doomed = s } label: { Image(systemName: "trash").foregroundStyle(ui.danger).frame(width: 44, height: 44) }.accessibilityLabel(k("confirmDel"))
                }
                .padding(12)
                .background(RoundedRectangle(cornerRadius: 14).fill(ui.bg2))
            }
        }
        .alert(k("confirmDel"), isPresented: Binding(get: { doomed != nil }, set: { if !$0 { doomed = nil } })) {
            Button(k("yes"), role: .destructive) { list.removeAll { $0.id == doomed?.id }; Store.saves = list }
            Button(k("cancel"), role: .cancel) {}
        }
    }
}

struct StatsView: View {
    @ObservedObject private var lang = AppLang.shared
    @ObservedObject private var theme = Theme.shared
    @State private var all = Store.results
    @State private var ask = false
    var body: some View {
        let ui = theme.ui
        Page(title: k("stats")) {
            Text(k("results")).font(.subheadline).foregroundStyle(ui.muted)
            ForEach(Variant.allCases, id: \.self) { v in
                VStack(alignment: .leading, spacing: 8) {
                    Text(variantName(v)).font(.headline).foregroundStyle(ui.accent)
                    ForEach(0..<4, id: \.self) { l in
                        let r = all["\(v.rawValue).\(l)"] ?? [0, 0, 0]
                        HStack {
                            Text(levelName(l))
                            Spacer()
                            Text("\(r[0]) : \(r[1])").bold().monospacedDigit().environment(\.layoutDirection, .leftToRight)
                            Text(k("draws") + " \(r[2])").font(.caption).foregroundStyle(ui.muted).frame(minWidth: 84, alignment: .trailing)
                        }
                    }
                }
                .padding(14)
                .background(RoundedRectangle(cornerRadius: 14).fill(ui.bg2))
            }
            Label(k("daily") + " · " + k("streak", ["n": Store.daily.streak]), systemImage: "flame.fill")
            Button(k("resetStats")) { ask = true }.foregroundStyle(ui.danger).padding(8)
        }
        .alert(k("confirmReset"), isPresented: $ask) {
            Button(k("yes"), role: .destructive) { Store.results = [:]; all = [:] }
            Button(k("cancel"), role: .cancel) {}
        }
    }
}

struct SettingsView: View {
    @ObservedObject var store: StoreManager
    @ObservedObject private var lang = AppLang.shared
    @ObservedObject private var theme = Theme.shared
    @ObservedObject private var sfx = Sfx.shared
    @ObservedObject private var ads = AdsState.shared
    @State private var showPremium = false
    var body: some View {
        let ui = theme.ui
        Page(title: k("settings")) {
            card {
                HStack { Text(k("lang")); Spacer(); Picker("", selection: $lang.code) { ForEach(AppLang.all, id: \.code) { Text($0.name).tag($0.code) } } }
                Toggle(k("sound"), isOn: $sfx.enabled)
                Toggle(k("showMoves"), isOn: $theme.showMoves)
                Toggle(k("coords"), isOn: $theme.coords)
            }
            card {
                Text(k("theme"))
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 92), spacing: 10)], spacing: 12) {
                    ForEach(Theme.ids, id: \.self) { id in
                        Button { theme.id = id } label: {
                            VStack(spacing: 5) {
                                MiniBoard(id: id).overlay(RoundedRectangle(cornerRadius: 6).stroke(id == theme.id ? ui.accent : .clear, lineWidth: 3))
                                Text(k("th_" + id)).font(.caption).foregroundStyle(ui.text).lineLimit(1).minimumScaleFactor(0.7)
                            }
                        }
                        .accessibilityAddTraits(id == theme.id ? .isSelected : [])
                    }
                }
            }
            card {
                Button { showPremium = true } label: { HStack { Label(k("premTitle"), systemImage: "crown.fill"); Spacer(); Text(store.isPremium ? "✓" : store.priceText) } }
                if !store.isPremium { Button(k("premRestore")) { Task { await store.restorePurchases() } } }
            }
            card {
                Link(k("privacy"), destination: SiteLinks.privacy)
                Link(k("terms"), destination: SiteLinks.terms)
                if ads.privacyOptions && !store.isPremium { Button(k("adPrivacy")) { Ads.showPrivacyOptions() } }
                Link(k("otherGames"), destination: SiteLinks.site)
            }
        }
        .sheet(isPresented: $showPremium) { PremiumView(store: store).environment(\.layoutDirection, lang.direction).preferredColorScheme(.dark) }
    }
    private func card<C: View>(@ViewBuilder _ c: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 14) { c() }.frame(maxWidth: .infinity, alignment: .leading).padding(16).background(RoundedRectangle(cornerRadius: 14).fill(theme.ui.bg2))
    }
}

/// A 4×4 piece of the board in the colours of a theme.
struct MiniBoard: View {
    let id: String
    var body: some View {
        let p = Theme.board(id)
        Canvas { ctx, s in
            let w = s.width, f = w * 0.08, c = (w - 2 * f) / 4
            ctx.fill(Path(CGRect(x: 0, y: 0, width: w, height: w)), with: .color(p.pattern ? p.frame2 : p.frame))
            for r in 0..<4 { for q in 0..<4 { ctx.fill(Path(CGRect(x: f + CGFloat(q) * c, y: f + CGFloat(r) * c, width: c + 0.5, height: c + 0.5)), with: .color((r + q) % 2 == 1 ? p.dark : p.light)) } }
            BoardView.piece(&ctx, CGPoint(x: f + 1.5 * c, y: f + 2.5 * c), c * 0.4, 1, 1)
            BoardView.piece(&ctx, CGPoint(x: f + 2.5 * c, y: f + 1.5 * c), c * 0.4, -2, 1)
        }
        .aspectRatio(1, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .environment(\.layoutDirection, .leftToRight)
    }
}

struct PremiumView: View {
    @ObservedObject var store: StoreManager
    @ObservedObject private var lang = AppLang.shared
    @ObservedObject private var theme = Theme.shared
    var body: some View {
        let ui = theme.ui
        Page(title: "Checkers Club Premium") {
            Image(systemName: "crown.fill").font(.system(size: 50)).foregroundStyle(ui.accent).padding(.top, 16)
            Text(k("premBody")).lineSpacing(5).frame(maxWidth: .infinity, alignment: .leading)
            if store.isPremium {
                Label(k("premActive"), systemImage: "checkmark.seal.fill").foregroundStyle(ui.accent)
            } else {
                Button { Task { await store.purchasePremium() } } label: {
                    Text(k("premBuy", ["p": store.priceText])).font(.headline).foregroundStyle(ui.onAccent).frame(maxWidth: .infinity).padding(.vertical, 15).background(RoundedRectangle(cornerRadius: 14).fill(ui.accent))
                }
                Button(k("premRestore")) { Task { await store.restorePurchases() } }.font(.footnote)
            }
            if let e = store.purchaseErrorMessage { Text(e).font(.caption).foregroundStyle(ui.danger) }
            LegalLinks(color: ui.muted)
        }
    }
}

/// Play nearby over Wi-Fi and Bluetooth. Creating a game is part of Premium, joining is free.
struct LobbyView: View {
    @ObservedObject var store: StoreManager
    let variant: Variant
    @ObservedObject private var lang = AppLang.shared
    @ObservedObject private var theme = Theme.shared
    @StateObject private var net = MultiplayerManager(serviceType: "ar-checkers2")
    @State private var game: Game? = nil
    @State private var play = false
    @State private var showPremium = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let ui = theme.ui
        NavigationStack {
            ZStack {
                ui.bg.ignoresSafeArea()
                ScrollView {
                    VStack(spacing: 18) {
                        Image(systemName: "antenna.radiowaves.left.and.right").font(.system(size: 42)).foregroundStyle(ui.accent).padding(.top, 18)
                        Text(status).multilineTextAlignment(.center).foregroundStyle(ui.muted)
                        if net.role == .none {
                            Button { if store.isPremium { net.startHosting(info: ["v": variant.rawValue]) } else { showPremium = true } } label: { Wide(icon: "plus.circle.fill", text: k("netCreate") + " · " + variantName(variant), badge: store.isPremium ? nil : "Premium") }
                            Button { net.startBrowsing() } label: { Wide(icon: "magnifyingglass", text: k("netFind")) }
                            Text(k("netRadios")).font(.footnote).foregroundStyle(ui.muted).multilineTextAlignment(.center)
                        }
                        if net.role == .guest {
                            ForEach(net.availablePeers, id: \.self) { p in
                                Button { net.invite(p) } label: { Wide(icon: "iphone", text: p.displayName + (net.discoveredGames[p]?["v"].flatMap(Variant.init(rawValue:)).map { " · " + variantName($0) } ?? ""), badge: k("netJoin")) }
                            }
                        }
                        if net.role != .none {
                            ProgressView().tint(ui.accent)
                            Button(k("cancel")) { net.stop() }.foregroundStyle(ui.muted)
                        }
                        if let e = net.errorMessage { Text(e).font(.caption).foregroundStyle(ui.danger) }
                    }
                    .padding(18)
                    .frame(maxWidth: 600)
                    .frame(maxWidth: .infinity)
                }
            }
            .foregroundStyle(ui.text)
            .navigationTitle(k("netTitle"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(k("close")) { net.stop(); dismiss() } } }
            .navigationDestination(isPresented: $play) { if let g = game { GameScreen(game: g, store: store) } }
            .onChange(of: net.state) { s in
                if case .connected = s, !play { game = Game(net: net, variant: variant, host: net.role == .host); play = true }
            }
            .onChange(of: play) { if !$0 { net.stop(); game = nil } }
            .sheet(isPresented: $showPremium) { PremiumView(store: store).environment(\.layoutDirection, lang.direction).preferredColorScheme(.dark) }
        }
        .tint(ui.accent)
        .onDisappear { if !showPremium { net.stop() } }
    }

    private var status: String {
        switch net.state {
        case .idle: return k("netIntro")
        case .hosting: return k("netWaiting")
        case .browsing: return net.availablePeers.isEmpty ? k("netSearching") + "\n" + k("netNone") : k("netSearching")
        case .connecting, .connected: return k("netConnecting")
        }
    }
}
