import SwiftUI

@main
struct FaxelApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var model = AppModel()
    @StateObject private var player = AudioPlayer()
    @StateObject private var video = VideoPlayerModel()
    @StateObject private var browser = BrowserModel()
    @AppStorage("theme") private var theme = "system"
    @AppStorage("language") private var language = "system"
    @AppStorage("faxelAccentHex") private var accentHex = Color.defaultAccentHex
    @Environment(\.scenePhase) private var scenePhase

    init() {
        StartGuard.begin()
        // « Faxel » était le nom de départ pour tout le monde : chacun retrouve le sien, ou aucun.
        if !UserDefaults.standard.bool(forKey: "ownNameOnly") {
            UserDefaults.standard.set(true, forKey: "ownNameOnly")
            if UserDefaults.standard.string(forKey: "faxelProfileName") == "Faxel" { UserDefaults.standard.removeObject(forKey: "faxelProfileName") }
        }
        let storedAccent = UserDefaults.standard.string(forKey: "faxelAccentHex")
        let legacyPurpleAccents: Set<String> = ["8B5CF6", "5E5CE6", "AF52DE"]
        // Ancien bleu profond par défaut (et anciens violets) : remplacés par le bleu ciel.
        if storedAccent == nil || storedAccent.map({ legacyPurpleAccents.contains($0.uppercased()) || $0.uppercased() == "1D4ED8" }) == true {
            UserDefaults.standard.set(Color.defaultAccentHex, forKey: "faxelAccentHex")
        }
        SelfTest.runIfRequested()
    }

    private var scheme: ColorScheme? {
        switch theme {
        case "light": return .light
        case "dark": return .dark
        default: return nil
        }
    }

    var body: some Scene {
        WindowGroup {
            let _ = Lang.apply(language)
            KidsGate {
            RootView(video: video, browser: browser, counts: model.jobStore.counts)
                .environmentObject(model)
                .environmentObject(player)
                .environmentObject(video)
                .environmentObject(browser)
                .environmentObject(model.jobStore)
                .tint(Color.hex(accentHex))
                .appFont()
                .preferredColorScheme(scheme)
                .id(language + accentHex)
                .onAppear {
                    // Une icône choisie dans une version précédente peut ne plus exister ici.
                    AppIconOption.repairIfNeeded()
                }
                .onAppear {
                    model.attach(player)
                    model.attach(video)
                    // Fenêtre flottante des sons (image dans l'image), une fois la fenêtre prête.
                    let audio = player
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1) { FloatingPlayer.shared.install(audio) }
                }
                .onChange(of: scenePhase) { phase in
                    model.scenePhaseChanged(phase)
                    if phase == .background {
                        browser.exportCookies()
                        StartGuard.calm()
                    }
                }
                .onChange(of: language) { _ in
                    model.setEngineLanguage()
                }
                .task(id: model.tracksRevision) {
                    // Bibliothèque de reconnaissance : remplie peu à peu, longtemps après l'ouverture, sans rien ralentir.
                    try? await Task.sleep(nanoseconds: 25_000_000_000)
                    guard !Task.isCancelled else { return }
                    let counts = model.jobStore.counts
                    SoundLibrary.shared.isBusy = { [weak video = video] in video?.isPlaying == true || counts.active > 0 }
                    SoundLibrary.shared.refresh(with: model.songs + model.videos)
                }
                .task {
                    // Rappels du Gardien d'expiration : remis d'accord avec la signature, bien après l'ouverture.
                    try? await Task.sleep(nanoseconds: 30_000_000_000)
                    guard !Task.isCancelled else { return }
                    await SignatureGuard.shared.refreshIfWanted()
                }
                .onOpenURL { url in
                    if NearSend.shared.receive(url) {
                        // QR code d'un autre téléphone : l'écran de réception s'ouvre, et demande l'accord.
                    } else if PhoneRecognition.shared.receive(url) {
                        // Titre reconnu par l'iPhone : l'écran de reconnaissance l'affiche (rouvert si Cinevo avait été fermé).
                        if !PhoneRecognition.shared.screenOpen { model.tab = .download }
                    } else {
                        model.handleOpenURL(url)
                    }
                }
                .updatePrompt()
                .modifier(StartNotice())
                .task {
                    try? await Task.sleep(nanoseconds: 20_000_000_000)
                    if !Task.isCancelled { StartGuard.calm() }
                }
            }
        }
    }
}

/// Écran posé sur l'app quand elle quitte l'avant-plan : son contenu n'apparaît
/// pas dans le sélecteur d'applications ni sur une capture faite par une autre app.
struct PrivacyScreen: View {
    var body: some View {
        ZStack {
            Rectangle().fill(.ultraThinMaterial)
            VStack(spacing: 10) {
                Image(systemName: "lock.shield.fill")
                    .font(.ui(size: 46, weight: .semibold))
                Text(AppName.current)
                    .font(.ui(size: 17, weight: .bold))
            }
            .foregroundColor(.brand)
        }
        .ignoresSafeArea()
    }
}

struct RootView: View {
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("appLock") private var appLock = false
    @Environment(\.colorScheme) private var colorScheme
    private var darkDock: Bool { colorScheme == .dark }
    @AppStorage("faxelBottomSpace") private var storedBottomSpace: Double = 60
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var player: AudioPlayer
    /// Passés sans être observés : la vidéo (5 mises à jour par seconde en lecture) et le
    /// navigateur (progression de chargement) ne redessinent plus toute l'app à chaque changement.
    let video: VideoPlayerModel
    let browser: BrowserModel
    @ObservedObject var counts: JobCounts
    @ObservedObject private var selecting = SelectionState.shared
    @State private var readyTabs: Set<AppTab> = []
    @State private var showQueue = false
    @State private var showCompression = false
    @State private var miniPlayerOffset: CGSize = .zero
    @State private var miniPlayerDragOrigin: CGSize = .zero
    @State private var scrubIndex: Int? = nil
    @State private var dragX: CGFloat? = nil
    @AppStorage("faxelMiniCollapsed") private var miniCollapsed = false

    /// Place laissée sous le contenu de chaque écran : un peu d'air au-dessus de la barre flottante,
    /// plus la hauteur du mini-lecteur quand il est affiché en barre.
    private var bottomSpace: CGFloat {
        let barVisible = player.current != nil && !miniCollapsed
        return barVisible ? 134 : 70
    }

    private var activeCount: Int {
        counts.active
    }

    private var failedCount: Int {
        counts.failed
    }

    var body: some View {
        mainTabs
        .safeAreaInset(edge: .bottom, spacing: 0) {
            // Pendant une sélection, la barre d'onglets laisse la place aux actions.
            if !selecting.active { faxelDock.transition(.move(edge: .bottom).combined(with: .opacity)) }
        }
        .animation(.spring(response: 0.3, dampingFraction: 0.85), value: selecting.active)
        .overlay(alignment: .bottom) {
            // Comportement de Music : la barre réagit aux glissements, la bulle se déplace elle-même.
            MiniPlayer { model.showNowPlaying = true }
                .opacity(selecting.active ? 0 : 1)
                .allowsHitTesting(!selecting.active)
                .frame(maxWidth: 360)
                .padding(.horizontal, 8)
                .padding(.bottom, 62)
        }
        .overlay {
            if model.showBrowser {
                BrowserView()
                    .environmentObject(model)
                    .environmentObject(browser)
                    .environmentObject(model.jobStore)
                    .background(Color(.systemBackground).ignoresSafeArea())
                    .transition(.move(edge: .trailing))
                    .zIndex(1)
            }
        }
        .animation(.spring(response: 0.42, dampingFraction: 0.9), value: model.showBrowser)
        .overlay(alignment: .top) {
            if let toast = model.toast, model.videoSession == nil {
                ToastBanner(toast: toast)
                    .padding(.top, 4)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .onTapGesture {
                        withAnimation { model.toast = nil }
                    }
            }
        }
        .seasonWishes(busy: model.videoSession != nil || model.appLocked || model.showBrowser)
        .overlay {
            if model.appLocked {
                LockView()
                    .transition(.opacity)
            }
            // Aperçu masqué dans le sélecteur d'applications quand le verrouillage est actif.
            if appLock && scenePhase != .active && !model.appLocked {
                PrivacyScreen()
                    .transition(.opacity)
            }
        }
        .sheet(isPresented: $model.showNowPlaying) {
            NowPlayingView()
                .environmentObject(player)
                .environmentObject(model)
        }
        .sheet(isPresented: $model.showSearch) {
            SearchView()
                .environmentObject(model)
                .environmentObject(player)
                .environmentObject(video)
                .environmentObject(browser)
                .environmentObject(model.jobStore)
        }
        .sheet(isPresented: $showQueue) {
            DownloadQueueView()
                .environmentObject(model)
                .environmentObject(model.jobStore)
        }
        .sheet(isPresented: $showCompression) {
            CompressionView().environmentObject(model)
        }
        .sheet(item: $model.audioConversionTrack) { track in
            VideoAudioConversionView(track: track)
                .environmentObject(model)
        }
        .fullScreenCover(item: $model.videoSession) { session in
            VideoPlayerView(session: session)
                .environmentObject(model)
                .environmentObject(player)
                .environmentObject(video)
        }
        .coverEditor()
        .watermarkEditor(model)
        .reviewEditor()
        .ringtoneMaker()
        .clipEditor(model)
        .nearSend(model)
        .onChange(of: model.tab) { tab in
            if tab != .library {
                model.lockVault()
                model.libraryOrigin = nil
            }
            if tab != .settings { SettingsNavigator.shared.origin = nil }
        }
        // Historique des nouveautés : « Essayer » ouvre l'écran de la fonction.
        .onReceive(NotificationCenter.default.publisher(for: ChangeDestination.opened)) { note in
            guard let place = (note.object as? String).flatMap(ChangeDestination.init(rawValue:)) else { return }
            withAnimation(.spring(response: 0.42, dampingFraction: 0.9)) {
                model.showBrowser = place == .navigateur
                switch place {
                case .accueil: model.tab = .home
                case .bibliotheque: model.tab = .library
                case .telecharger: model.tab = .download
                case .reglages:
                    SettingsNavigator.shared.home()
                    model.tab = .settings
                case .navigateur: break
                }
            }
        }
    }

    /// L'onglet affiché (le Navigateur s'ouvre par-dessus l'accueil).
    private var shownTab: AppTab { model.tab == .browser ? .home : model.tab }

    /// Un onglet n'est construit que lorsqu'on en a besoin : l'app s'ouvre avec un seul écran à préparer.
    @ViewBuilder
    private func page<Content: View>(_ tab: AppTab, @ViewBuilder content: () -> Content) -> some View {
        if shownTab == tab || readyTabs.contains(tab) {
            content().opacity(shownTab == tab ? 1 : 0).allowsHitTesting(shownTab == tab)
        }
    }

    private var mainTabs: some View {
        ZStack {
            page(.home) { HomeView() }
            page(.library) { LibraryView() }
            page(.download) { DownloadView() }
            page(.settings) { SettingsView() }
        }
        .animation(.easeInOut(duration: 0.18), value: model.tab)
        .onChange(of: model.tab) { tab in readyTabs.insert(tab == .browser ? .home : tab) }
        .task {
            // Les autres se préparent un par un une fois l'app affichée : le premier toucher reste instantané.
            readyTabs.insert(shownTab)
            for tab in [AppTab.home, .library, .download, .settings] where !readyTabs.contains(tab) {
                try? await Task.sleep(nanoseconds: 900_000_000)
                if Task.isCancelled { return }
                readyTabs.insert(tab)
            }
        }
        // L'espace sous le contenu est appliqué écran par écran (.dockClearance()), pas ici.
        .onAppear { storedBottomSpace = Double(bottomSpace) }
        .onChange(of: bottomSpace) { storedBottomSpace = Double($0) }
    }

    /// Un onglet de la barre flottante.
    private struct DockEntry: Identifiable {
        let id: Int
        let icon: String?          // nil = photo de profil
        let label: String
        let selected: Bool
        var badge: Int = 0
        let action: () -> Void
    }

    private var dockEntries: [DockEntry] {
        let idle = !model.showBrowser && !showQueue && !showCompression
        return [
            DockEntry(id: 0, icon: "house.fill", label: L("Accueil"), selected: model.tab == .home && idle) { model.tab = .home },
            DockEntry(id: 1, icon: "play.rectangle.fill", label: L("Bibliothèque"), selected: model.tab == .library && idle) { model.tab = .library },
            DockEntry(id: 2, icon: "storefront.fill", label: L("Télécharger"), selected: model.tab == .download && idle, badge: activeCount) { model.tab = .download },
            DockEntry(id: 3, icon: nil, label: L("Réglages"), selected: model.tab == .settings && idle) {
                // Déjà dans les Réglages : on revient à la première page.
                if model.tab == .settings && idle { SettingsNavigator.shared.home() }
                model.tab = .settings
            },
            DockEntry(id: 4, icon: "globe", label: L("Navigateur"), selected: model.showBrowser && !showQueue && !showCompression) {
                withAnimation(.spring(response: 0.42, dampingFraction: 0.9)) { model.showBrowser = true }
            }
        ]
    }

    private var faxelDock: some View {
        let entries = dockEntries
        let current = entries.firstIndex(where: { $0.selected })
        return GeometryReader { geo in
            let cell = (geo.size.width - 10) / CGFloat(entries.count)
            let capsuleX = dockCapsuleX(cell: cell, count: entries.count, current: current)
            ZStack(alignment: .topLeading) {
                // Pastille de sélection : elle suit le doigt en continu, puis se pose sur l'onglet choisi.
                Capsule()
                    .fill(Color.brand.opacity(darkDock ? 0.26 : 0.16))
                    .overlay(Capsule().stroke(Color.white.opacity(darkDock ? 0.16 : 0.55), lineWidth: 0.6))
                    .frame(width: cell, height: 46)
                    .offset(x: capsuleX, y: 5)
                    .opacity(current == nil && dragX == nil ? 0 : 1)
                // Icônes au repos.
                HStack(spacing: 0) {
                    ForEach(entries) { entry in
                        dockCell(entry, tinted: false).frame(width: cell, height: 46)
                    }
                }
                .padding(.horizontal, 5)
                .padding(.top, 5)
                // Mêmes icônes colorées, visibles seulement sous la pastille (elles se colorent au passage).
                HStack(spacing: 0) {
                    ForEach(entries) { entry in
                        dockCell(entry, tinted: true).frame(width: cell, height: 46)
                    }
                }
                .padding(.horizontal, 5)
                .padding(.top, 5)
                .mask(alignment: .topLeading) {
                    Capsule().frame(width: cell, height: 46).offset(x: capsuleX, y: 5)
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
                // Nombres en cours : tout en haut, sinon l'icône colorée passait par-dessus et les rendait illisibles.
                HStack(spacing: 0) {
                    ForEach(entries) { entry in
                        dockBadge(entry.badge).frame(width: cell, height: 46)
                    }
                }
                .padding(.horizontal, 5)
                .padding(.top, 5)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
            .frame(width: geo.size.width, height: 56, alignment: .topLeading)
            .contentShape(Capsule())
            // Un seul geste pour toute la barre : toucher = choisir, glisser = parcourir les onglets.
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        withAnimation(.interactiveSpring(response: 0.16, dampingFraction: 0.9)) { dragX = value.location.x }
                        let index = dockIndex(x: value.location.x, cell: cell, count: entries.count)
                        if scrubIndex != index {
                            scrubIndex = index
                            UISelectionFeedbackGenerator().selectionChanged()
                        }
                    }
                    .onEnded { value in
                        let index = dockIndex(x: value.location.x, cell: cell, count: entries.count)
                        withAnimation(.spring(response: 0.34, dampingFraction: 0.8)) {
                            dragX = nil
                            scrubIndex = nil
                            entries[index].action()
                        }
                    }
            )
        }
        .frame(height: 56)
        .background(.ultraThinMaterial, in: Capsule())
        .background(Capsule().fill(darkDock ? Color.black.opacity(0.28) : Color.white.opacity(0.55)))
        .overlay(Capsule().stroke(darkDock ? Color.white.opacity(0.16) : Color.black.opacity(0.07), lineWidth: 0.8))
        .shadow(color: .black.opacity(darkDock ? 0.3 : 0.12), radius: 10, y: 4)
        .padding(.horizontal, 30)
        .padding(.top, 4)
        .padding(.bottom, 4)
        .animation(.spring(response: 0.34, dampingFraction: 0.8), value: current)
        .onChange(of: model.tab) { _ in
            // Ferme le clavier quand on change d'onglet (un champ resté actif continuerait à recevoir le texte).
            UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        }
    }

    /// Position de la pastille : sous le doigt pendant un glissement, sinon sur l'onglet actif.
    private func dockCapsuleX(cell: CGFloat, count: Int, current: Int?) -> CGFloat {
        let minX: CGFloat = 5
        let maxX = 5 + cell * CGFloat(count - 1)
        if let dragX {
            return min(max(dragX - cell / 2, minX), maxX)
        }
        return minX + cell * CGFloat(current ?? 0)
    }

    private func dockIndex(x: CGFloat, cell: CGFloat, count: Int) -> Int {
        min(max(Int(((x - 5) / max(cell, 1)).rounded(.down)), 0), count - 1)
    }

    /// Accroché au coin de l'icône, sans la cacher.
    @ViewBuilder
    private func dockBadge(_ count: Int) -> some View {
        if count > 0 {
            Text(count > 99 ? "99+" : "\(count)")
                .font(.uiFixed(size: 10, weight: .bold))
                .monospacedDigit()
                .foregroundStyle(.white)
                .fixedSize()
                .padding(.horizontal, 4)
                .frame(minWidth: 16, minHeight: 16)
                .background(Color.red, in: Capsule())
                .overlay(Capsule().stroke(darkDock ? Color.black.opacity(0.55) : Color.white, lineWidth: 1.2))
                .offset(x: 17, y: -15)
        } else {
            Color.clear
        }
    }

    private func dockCell(_ entry: DockEntry, tinted: Bool) -> some View {
        VStack(spacing: 2) {
            Group {
                if let icon = entry.icon {
                    Image(systemName: icon).font(.system(size: 19, weight: .medium))
                } else {
                    // Lue une fois et réduite : la photo n'est plus décodée à chaque redessin de la barre.
                    ProfilePhoto(size: 22, placeholder: "Logo")
                        .overlay(Circle().stroke(tinted ? Color.brand : Color.primary.opacity(0.35), lineWidth: 1.5))
                }
            }
            .frame(height: 22)
            Text(entry.label)
                .font(.uiFixed(size: 9.5, weight: .semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .foregroundStyle(tinted ? Color.brand : Color.primary.opacity(0.62))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(entry.badge > 0 ? "\(entry.label), \(entry.badge)" : entry.label)
        .accessibilityAddTraits(entry.selected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { entry.action() }
    }
}

private struct DownloadQueueView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var store: JobStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                if store.jobs.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "bell").font(.ui(size: 34)).foregroundStyle(.secondary)
                        Text(L("Aucun téléchargement")).font(.ui(.headline))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.top, 50)
                } else {
                    JobsSection(store: store)
                        .padding(.top, 12)
                }
            }
            .navigationTitle(L("Téléchargements"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("Fermer")) { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

/// Écran de verrouillage (Face ID à l'ouverture).
struct LockView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        ZStack {
            Color(.systemBackground).ignoresSafeArea()
            VStack(spacing: 16) {
                Spacer()
                Image("Logo")
                    .resizable()
                    .scaledToFit()
                    .frame(width: 96, height: 96)
                    .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                Text("Cinevo")
                    .font(.ui(size: 28, weight: .bold))
                Text(L("Cinevo est verrouillée."))
                    .foregroundColor(.secondary)
                Button {
                    model.unlockApp()
                } label: {
                    Label(L("Déverrouiller"), systemImage: "faceid")
                }
                .buttonStyle(PrimaryButtonStyle())
                .padding(.horizontal, 60)
                .padding(.top, 12)
                Spacer()
            }
        }
    }
}
