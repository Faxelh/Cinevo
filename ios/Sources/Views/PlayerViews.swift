import SwiftUI

/// Mini-lecteur posé au-dessus de la barre d'onglets, avec le comportement de Music :
/// barre : glisser à gauche/droite change de morceau, vers le haut ouvre le lecteur,
/// vers le bas la range en bulle ; bulle : anneau de progression, se déplace où l'on veut
/// (position gardée), toucher ouvre le lecteur, appui long rouvre la barre.
struct MiniPlayer: View {
    @EnvironmentObject var player: AudioPlayer
    @ObservedObject private var library = MediaLibrary.shared
    let open: () -> Void
    @AppStorage("faxelMiniCollapsed") private var collapsed = false
    @AppStorage("faxelBubbleX") private var bubbleX: Double = 0
    @AppStorage("faxelBubbleY") private var bubbleY: Double = 0
    @State private var bubbleDrag: CGSize = .zero
    @State private var dragX: CGFloat = 0
    @State private var dragY: CGFloat = 0

    var body: some View {
        if let track = player.current {
            Group {
                if collapsed { bubble(track) } else { bar(track) }
            }
            .animation(.spring(response: 0.32, dampingFraction: 0.82), value: collapsed)
        }
    }

    private func bubble(_ track: Track) -> some View {
        ZStack(alignment: .bottomTrailing) {
            ZStack {
                TrackArtwork(track: track, width: 54, height: 54, radius: 27)
                    .clipShape(Circle())
                MiniBubbleRing(clock: player.clock)
                    .frame(width: 60, height: 60)
            }
            .frame(width: 62, height: 62)
            .overlay(Circle().stroke(.white.opacity(0.22), lineWidth: 1).padding(4))
            .contentShape(Circle())
            .onTapGesture(perform: open)
            .onLongPressGesture {
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                withAnimation(.spring(response: 0.4, dampingFraction: 0.8)) { collapsed = false }
            }
            Button {
                player.toggle()
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
            } label: {
                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                    .font(.ui(size: 11, weight: .bold))
                    .foregroundColor(.white)
                    .frame(width: 26, height: 26)
                    .background(Color.brand, in: Circle())
                    .overlay(Circle().stroke(Color.black.opacity(0.25), lineWidth: 1))
            }
            .buttonStyle(.plain)
            .offset(x: 4, y: 4)
            .accessibilityLabel(player.isPlaying ? L("Pause") : L("Lecture"))
            // Fermer la bulle : arrête la lecture et vide la file (comme sur Android).
            Button {
                UIImpactFeedbackGenerator(style: .rigid).impactOccurred()
                withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { player.stop() }
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .heavy))
                    .foregroundColor(.white)
                    .frame(width: 20, height: 20)
                    .background(Color.black.opacity(0.7), in: Circle())
                    .overlay(Circle().stroke(Color.white.opacity(0.35), lineWidth: 1))
            }
            .buttonStyle(.plain)
            .frame(width: 66, height: 66, alignment: .topLeading)
            .offset(x: -2, y: -2)
            .accessibilityLabel(L("Fermer"))
        }
        .frame(width: 66, height: 66)
        .shadow(color: .black.opacity(0.35), radius: 10, y: 4)
        .frame(maxWidth: .infinity, alignment: .trailing)
        .padding(.trailing, 8)
        .offset(x: bubbleX + bubbleDrag.width, y: bubbleY + bubbleDrag.height)
        .gesture(
            DragGesture()
                .onChanged { value in bubbleDrag = value.translation }
                .onEnded { value in
                    // Reste toujours à l'écran (au-dessus de la barre d'onglets).
                    let screen = UIScreen.main.bounds
                    bubbleX = min(0, max(-Double(screen.width) + 100, bubbleX + value.translation.width))
                    bubbleY = min(0, max(-Double(screen.height) + 260, bubbleY + value.translation.height))
                    bubbleDrag = .zero
                }
        )
        .transition(.scale.combined(with: .opacity))
    }

    private func bar(_ track: Track) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                TrackArtwork(track: track, width: 42, height: 42, radius: 7)
                VStack(alignment: .leading, spacing: 2) {
                    Text(library.title(track)).font(.ui(size: 15, weight: .semibold)).lineLimit(1)
                    Text(library.artist(track)).font(.ui(size: 12)).foregroundColor(.secondary).lineLimit(1)
                }
                .offset(x: dragX * 0.4)
                .opacity(1 - Double(min(abs(dragX), 120) / 200))
                Spacer(minLength: 2)
                Button { player.toggle() } label: {
                    Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                        .font(.ui(size: 20)).foregroundColor(.primary).frame(width: 40, height: 44)
                }.buttonStyle(.plain)
                Button { player.next() } label: {
                    Image(systemName: "forward.fill").font(.ui(size: 18)).foregroundColor(.primary).frame(width: 36, height: 44)
                }.buttonStyle(.plain)
                Button { withAnimation(.spring(response: 0.3)) { collapsed = true } } label: {
                    Image(systemName: "minus.circle.fill").font(.ui(size: 19)).foregroundColor(.secondary).frame(width: 30, height: 44)
                }.buttonStyle(.plain).accessibilityLabel(L("Réduire le mini-lecteur"))
            }
            .padding(.horizontal, 10).padding(.vertical, 6)
            ClockProgressLine(clock: player.clock)
        }
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(.regularMaterial)
            .shadow(color: .black.opacity(0.15), radius: 10, y: 3))
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .padding(.horizontal, 8)
        .padding(.bottom, 6)
        .offset(y: max(0, dragY))
        .contentShape(Rectangle())
        .onTapGesture(perform: open)
        .gesture(
            DragGesture(minimumDistance: 20)
                .onChanged { value in
                    if abs(value.translation.width) > abs(value.translation.height) {
                        dragX = value.translation.width
                    } else {
                        dragY = value.translation.height
                    }
                }
                .onEnded { value in
                    if value.translation.width < -80 {
                        player.next()
                    } else if value.translation.width > 80 {
                        player.previous()
                    } else if value.translation.height < -40 {
                        open()
                    } else if value.translation.height > 40 {
                        withAnimation(.spring(response: 0.4, dampingFraction: 0.8)) { collapsed = true }
                    }
                    withAnimation(.spring()) {
                        dragX = 0
                        dragY = 0
                    }
                }
        )
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }
}

/// Anneau de progression autour de la bulle.
struct MiniBubbleRing: View {
    @ObservedObject var clock: PlaybackClock

    var body: some View {
        let progress = clock.duration > 0 ? min(1, max(0, clock.currentTime / clock.duration)) : 0
        ZStack {
            Circle().stroke(Color.white.opacity(0.25), lineWidth: 3)
            Circle()
                .trim(from: 0, to: progress)
                .stroke(Color.brand, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
    }
}

/// Lecteur plein écran : fond animé tiré de la pochette, pochette qui bat au rythme
/// des basses (plusieurs styles), visualiseur, commandes, volume, « À suivre ».
struct NowPlayingView: View {
    @EnvironmentObject var player: AudioPlayer
    @EnvironmentObject var model: AppModel
    @ObservedObject private var library = MediaLibrary.shared
    @Environment(\.dismiss) private var dismiss
    @AppStorage("faxelCoverStyle") private var coverStyle = "cassette"
    @AppStorage("faxelVisualizer") private var visualizer = "bars"
    @AppStorage("faxelBackground") private var backgroundStyle = "artwork"
    /// Changement automatique de pochette et de fond à chaque morceau.
    @AppStorage("faxelStyleAuto") private var styleAuto = false
    @State private var showQueue = false
    @State private var showLyrics = false
    @State private var showEqualizer = false
    @State private var showCar = false
    @State private var picking: Track?

    @AppStorage("faxelHideCover") private var hideCover = false
    @State private var styleNotice: String?
    @State private var noticeWork: DispatchWorkItem?
    @AppStorage("faxelAutoCover") private var coverEvery = 0
    @AppStorage("faxelAutoVisualizer") private var visualizerEvery = 0
    @AppStorage("faxelAutoBackground") private var backgroundEvery = 0

    /// Cacher la pochette pour voir le fond (ta photo, par exemple).
    private var hideCoverButton: some View {
        let fill: Color = hideCover ? Color.brand.opacity(0.85) : Color.white.opacity(0.14)
        let label: String = hideCover ? L("Montrer la pochette") : L("Cacher la pochette")
        return Button {
            withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) { hideCover.toggle() }
        } label: {
            Image(systemName: hideCover ? "eye.slash.fill" : "eye.fill")
                .font(.ui(size: 12, weight: .bold))
                .frame(width: 32, height: 28)
                .background(Capsule().fill(fill))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    /// Petits boutons : pochette, visualiseur et fond suivants, et changement automatique.
    private var styleButtons: some View {
        let auto = coverEvery != 0 || visualizerEvery != 0 || backgroundEvery != 0
        return HStack(spacing: 8) {
            styleChip(icon: "square.stack.fill", title: L("Pochette"), active: false) {
                coverStyle = PlayerStyles.next(after: coverStyle, in: PlayerStyles.covers)
            }
            styleChip(icon: "waveform", title: L("Visuel"), active: false) {
                visualizer = PlayerStyles.next(after: visualizer, in: PlayerStyles.visualizers)
            }
            styleChip(icon: "paintpalette.fill", title: L("Fond"), active: false) {
                backgroundStyle = PlayerStyles.next(after: backgroundStyle, in: PlayerStyles.backgrounds.filter { $0.id != "photo" })
            }
            hideCoverButton
            Menu {
                Section(L("Changer tout seul")) {
                    ForEach(PlayerStyles.intervals, id: \.value) { option in
                        Button {
                            coverEvery = option.value
                            visualizerEvery = option.value
                            backgroundEvery = option.value
                        } label: {
                            if coverEvery == option.value && visualizerEvery == option.value && backgroundEvery == option.value {
                                Label(L(option.name), systemImage: "checkmark")
                            } else {
                                Text(L(option.name))
                            }
                        }
                    }
                }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "wand.and.stars").font(.ui(size: 11, weight: .bold))
                    Text(auto ? L("Auto") : L("Manuel")).font(.ui(size: 12, weight: .semibold))
                }
                .padding(.horizontal, 10)
                .frame(height: 28)
                .background(Capsule().fill(auto ? Color.brand.opacity(0.85) : Color.white.opacity(0.14)))
            }
        }
    }

    private func notice(_ text: String) {
        noticeWork?.cancel()
        withAnimation(.easeOut(duration: 0.2)) { styleNotice = text }
        let work = DispatchWorkItem { withAnimation(.easeIn(duration: 0.3)) { styleNotice = nil } }
        noticeWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6, execute: work)
    }

    private func styleChip(icon: String, title: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button {
            UISelectionFeedbackGenerator().selectionChanged()
            withAnimation(.spring(response: 0.45, dampingFraction: 0.8)) { action() }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: icon).font(.ui(size: 11, weight: .bold))
                Text(title).font(.ui(size: 12, weight: .semibold))
            }
            .padding(.horizontal, 10)
            .frame(height: 28)
            .background(Capsule().fill(active ? Color.brand.opacity(0.85) : Color.white.opacity(0.14)))
        }
        .buttonStyle(.plain)
    }

    var body: some View {
        layout
            .background { backgroundLayer }
            .modifier(styleWatchers)
            // Changement automatique (Réglages › Apparence du lecteur, ou bouton Auto).
            .modifier(PlayerStyleRotation(cover: $coverStyle, visualizer: $visualizer, background: $backgroundStyle,
                                          trackIndex: player.index))
            .onAppear(perform: migrateAutoSetting)
            .preferredColorScheme(.dark)
            .onAppear { player.spectrumWanted = true }
            .onDisappear { player.spectrumWanted = false }
            .modifier(sheets)
    }

    // MARK: Découpage du corps (le compilateur Swift peine sur un seul grand bloc)

    private var layout: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            let cover = min(width - 64, geometry.size.height * 0.36)
            VStack(spacing: 0) {
                if let track = player.current {
                    playingContent(track, cover: cover)
                } else {
                    emptyContent
                }
            }
            .padding(.horizontal, 24)
            .frame(width: width, height: geometry.size.height)
            .foregroundColor(.white)
        }
    }

    @ViewBuilder
    private func playingContent(_ track: Track, cover: CGFloat) -> some View {
        topBar(track)
        Spacer(minLength: 8)
        if showLyrics {
            LiveLyricsView(clock: player.clock, track: track) { player.seek(to: $0) }
                .frame(height: cover + 50)
                .transition(.opacity)
        } else {
            coverArea(track, cover: cover)
            visualizerArea(cover: cover)
            buttonsArea
        }
        Spacer(minLength: 10)
        titleRow(track)
        PlayerScrubber(clock: player.clock) { player.seek(to: $0) }
            .padding(.top, 14)
        transport
            .padding(.top, 6)
        VolumeRow()
            .padding(.top, 10)
        toolsRow(track)
            .padding(.top, 8)
        nextUp
            .padding(.top, 6)
            .padding(.bottom, 10)
    }

    @ViewBuilder
    private var emptyContent: some View {
        Spacer()
        EmptyState(icon: "music.note", title: L("Aucune lecture en cours"))
        Button(L("Fermer")) { dismiss() }
            .buttonStyle(PrimaryButtonStyle())
            .padding(.horizontal, 80)
        Spacer()
    }

    /// Pochette (ou zone vide quand elle est cachée pour laisser voir la photo de fond).
    @ViewBuilder
    private func coverArea(_ track: Track, cover: CGFloat) -> some View {
        Group {
            if hideCover {
                Color.clear
            } else {
                PlayerCoverView(meter: player.meter, track: track, style: coverStyle,
                                playing: player.isPlaying, size: cover)
                    .id(track.path)
                    .transition(.asymmetric(insertion: .scale(scale: 0.85).combined(with: .opacity), removal: .opacity))
            }
        }
        .frame(height: cover + 10)
        .contentShape(Rectangle())
        .gesture(swipeGesture)
        .onTapGesture(count: 2) {
            // Toucher deux fois : cacher ou remontrer la pochette.
            withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) { hideCover.toggle() }
        }
    }

    private var swipeGesture: some Gesture {
        DragGesture(minimumDistance: 30)
            .onEnded { value in
                guard abs(value.translation.width) > abs(value.translation.height) else { return }
                withAnimation(.spring(response: 0.45, dampingFraction: 0.8)) {
                    if value.translation.width < -60 { player.next() }
                    if value.translation.width > 60 { player.previous() }
                }
            }
    }

    private func visualizerArea(cover: CGFloat) -> some View {
        PlayerVisualizerView(meter: player.meter, style: visualizer, playing: player.isPlaying)
            .frame(width: cover, height: visualizer == "none" ? 0 : 50)
            .id(visualizer)
            .transition(.opacity.combined(with: .scale(scale: 0.9)))
            .padding(.top, 12)
    }

    private var buttonsArea: some View {
        styleButtons
            .padding(.top, 10)
            .overlay(alignment: .top) { noticeBadge }
    }

    /// Nom du style qui vient de changer (bouton, Auto ou minuterie).
    @ViewBuilder
    private var noticeBadge: some View {
        if let styleNotice {
            Text(styleNotice)
                .font(.ui(size: 12, weight: .bold))
                .padding(.horizontal, 12)
                .frame(height: 26)
                .background(Capsule().fill(Color.black.opacity(0.6)))
                .offset(y: -32)
                .transition(.opacity.combined(with: .move(edge: .bottom)))
        }
    }

    private var backgroundLayer: some View {
        PlayerBackground(track: player.current, meter: player.meter, style: backgroundStyle)
            .ignoresSafeArea()
            .animation(.easeInOut(duration: 0.6), value: backgroundStyle)
    }

    private var styleWatchers: StyleWatchers {
        StyleWatchers(cover: coverStyle, visualizer: visualizer, background: backgroundStyle, notice: notice)
    }

    private var sheets: PlayerSheets {
        PlayerSheets(showQueue: $showQueue, picking: $picking, showEqualizer: $showEqualizer, showCar: $showCar,
                     player: player, model: model)
    }

    private func migrateAutoSetting() {
        // Ancien bouton Auto (à chaque morceau) : repris dans les nouveaux réglages.
        if styleAuto && coverEvery == 0 && backgroundEvery == 0 {
            coverEvery = -1
            backgroundEvery = -1
            styleAuto = false
        }
    }

    // MARK: Parties

    private func topBar(_ track: Track) -> some View {
        HStack {
            Button {
                dismiss()
            } label: {
                Image(systemName: "chevron.down")
                    .font(.ui(size: 18, weight: .semibold))
                    .frame(width: 40, height: 40)
                    .background(Circle().fill(Color.white.opacity(0.12)))
            }
            .accessibilityLabel(L("Fermer le lecteur musique"))
            Spacer()
            VStack(spacing: 1) {
                Text(L("En cours de lecture").uppercased())
                    .font(.ui(size: 11, weight: .semibold))
                    .opacity(0.7)
                Text(L("{index} sur {count}", ["index": "\(player.index + 1)", "count": "\(player.queue.count)"]))
                    .font(.ui(size: 13, weight: .bold))
            }
            Spacer()
            Menu {
                TrackMenuItems(track: track, picking: $picking)
                CoverMenuItems(track: track)
                Section {
                    Button {
                        showCar = true
                    } label: {
                        Label(L("Mode voiture"), systemImage: "car.fill")
                    }
                    Button {
                        FloatingPlayer.shared.start()
                    } label: {
                        Label(L("Fenêtre flottante"), systemImage: "pip.enter")
                    }
                }
                Section(L("Pochette")) {
                    Picker(L("Pochette"), selection: $coverStyle) {
                        ForEach(PlayerStyles.covers) { Label($0.name, systemImage: $0.icon).tag($0.id) }
                    }
                }
                Section(L("Fond")) {
                    Picker(L("Fond"), selection: $backgroundStyle) {
                        ForEach(PlayerStyles.backgrounds) { Label($0.name, systemImage: $0.icon).tag($0.id) }
                    }
                }
                Section(L("Visualiseur")) {
                    Picker(L("Visualiseur"), selection: $visualizer) {
                        ForEach(PlayerStyles.visualizers) { Label($0.name, systemImage: $0.icon).tag($0.id) }
                    }
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.ui(size: 18, weight: .bold))
                    .frame(width: 40, height: 40)
                    .background(Circle().fill(Color.white.opacity(0.12)))
            }
        }
        .padding(.top, 8)
    }

    private func titleRow(_ track: Track) -> some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(library.title(track))
                    .font(.ui(size: 22, weight: .bold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Text([library.artist(track), library.album(track) ?? ""].filter { !$0.isEmpty }
                        .joined(separator: " — "))
                    .font(.ui(size: 16))
                    .opacity(0.7)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            Button {
                withAnimation(.spring(response: 0.3, dampingFraction: 0.5)) { model.toggleFavorite(track) }
            } label: {
                Image(systemName: model.isFavorite(track) ? "heart.fill" : "heart")
                    .font(.ui(size: 22, weight: .semibold))
                    .foregroundColor(model.isFavorite(track) ? .brand : .white)
                    .frame(width: 44, height: 44)
                    .background(Circle().fill(Color.white.opacity(0.12)))
            }
        }
    }

    private var transport: some View {
        HStack {
            Button {
                player.toggleShuffle()
            } label: {
                Image(systemName: "shuffle")
                    .font(.ui(size: 20, weight: .semibold))
                    .foregroundColor(player.shuffle ? .brand : Color.white.opacity(0.75))
            }
            Spacer()
            Button {
                player.previous()
            } label: {
                Image(systemName: "backward.fill")
                    .font(.ui(size: 30))
            }
            Spacer()
            Button {
                player.toggle()
            } label: {
                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                    .font(.ui(size: 34, weight: .bold))
                    .foregroundColor(.black)
                    .frame(width: 78, height: 78)
                    .background(Circle().fill(Color.white))
                    .shadow(color: .black.opacity(0.35), radius: 14, y: 6)
                    .scaleEffect(player.isPlaying ? 1 : 0.94)
                    .animation(.spring(response: 0.3, dampingFraction: 0.6), value: player.isPlaying)
            }
            Spacer()
            Button {
                player.next()
            } label: {
                Image(systemName: "forward.fill")
                    .font(.ui(size: 30))
            }
            Spacer()
            Button {
                player.cycleRepeat()
            } label: {
                Image(systemName: player.repeatMode == .one ? "repeat.1" : "repeat")
                    .font(.ui(size: 20, weight: .semibold))
                    .foregroundColor(player.repeatMode == .off ? Color.white.opacity(0.75) : .brand)
            }
        }
        .padding(.horizontal, 4)
    }

    private func toolsRow(_ track: Track) -> some View {
        HStack {
            Menu {
                ForEach([0, 15, 30, 45, 60, 90], id: \.self) { minutes in
                    Button {
                        player.setSleepTimer(minutes: minutes)
                    } label: {
                        Text(minutes == 0 ? L("Désactivé") : L("{minutes} min", ["minutes": "\(minutes)"]))
                    }
                }
            } label: {
                toolIcon(player.sleepEnd == nil ? "moon.zzz" : "moon.zzz.fill", active: player.sleepEnd != nil)
            }
            Spacer()
            Menu {
                ForEach(speeds, id: \.self) { value in
                    Button {
                        player.setRate(value)
                    } label: {
                        if value == player.rate {
                            Label(speedText(value), systemImage: "checkmark")
                        } else {
                            Text(speedText(value))
                        }
                    }
                }
            } label: {
                Text(speedText(player.rate))
                    .font(.ui(size: 14, weight: .bold))
                    .foregroundColor(player.rate == 1 ? Color.white.opacity(0.8) : .brand)
                    .frame(width: 44, height: 40)
            }
            Spacer()
            Button {
                withAnimation(.easeInOut(duration: 0.25)) { showLyrics.toggle() }
            } label: {
                toolIcon(showLyrics ? "quote.bubble.fill" : "quote.bubble", active: showLyrics)
            }
            Spacer()
            Button {
                showEqualizer = true
            } label: {
                toolIcon("slider.horizontal.3", active: player.eqEnabled)
            }
            Spacer()
            AirPlayButton(tint: .white)
                .frame(width: 40, height: 40)
            Spacer()
            Button {
                showQueue = true
            } label: {
                toolIcon("list.bullet", active: false)
            }
        }
    }

    private func toolIcon(_ name: String, active: Bool) -> some View {
        Image(systemName: name)
            .font(.ui(size: 19, weight: .medium))
            .foregroundColor(active ? .brand : Color.white.opacity(0.8))
            .frame(width: 40, height: 40)
    }

    /// Petite carte « À suivre » : le morceau suivant, touchez pour y aller.
    @ViewBuilder
    private var nextUp: some View {
        if player.queue.indices.contains(player.index + 1) {
            let next = player.queue[player.index + 1]
            Button {
                player.jump(to: player.index + 1)
            } label: {
                HStack(spacing: 10) {
                    TrackArtwork(track: next, width: 38, height: 38, radius: 7)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(L("À suivre").uppercased())
                            .font(.ui(size: 10, weight: .bold))
                            .opacity(0.6)
                        Text(library.title(next))
                            .font(.ui(size: 14, weight: .semibold))
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "forward.end.fill")
                        .font(.ui(size: 14))
                        .opacity(0.7)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.white.opacity(0.1)))
            }
            .buttonStyle(.plain)
        }
    }

    private var speeds: [Float] { [0.5, 0.75, 1, 1.25, 1.5, 2] }

    private func speedText(_ value: Float) -> String {
        let text = value == Float(Int(value)) ? "\(Int(value))" : String(format: "%g", value)
        return text.replacingOccurrences(of: ".", with: Lang.code == "fr" ? "," : ".") + "×"
    }
}

/// File de lecture (« À suivre ») : s'ouvre sur le morceau en cours ; toucher pour sauter,
/// « Modifier » pour réordonner ou retirer.
struct QueueSheet: View {
    @EnvironmentObject var player: AudioPlayer
    @ObservedObject private var library = MediaLibrary.shared
    @Environment(\.dismiss) private var dismiss
    @State private var editMode: EditMode = .inactive

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                List {
                    ForEach(Array(player.queue.enumerated()), id: \.offset) { offset, track in
                        row(offset, track)
                            .id(offset)
                            .deleteDisabled(offset == player.index)
                    }
                    .onDelete { offsets in
                        player.removeFromQueue(at: offsets)
                    }
                    .onMove { source, destination in
                        player.moveInQueue(from: source, to: destination)
                    }
                }
                .listStyle(.plain)
                .environment(\.editMode, $editMode)
                .onAppear {
                    // On arrive sur le morceau en cours, pas en haut de la liste.
                    DispatchQueue.main.async { proxy.scrollTo(player.index, anchor: .top) }
                }
            }
            .navigationTitle(L("À suivre"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button(editMode.isEditing ? L("Terminé") : L("Modifier")) {
                        withAnimation { editMode = editMode.isEditing ? .inactive : .active }
                    }
                }
                ToolbarItem(placement: .principal) {
                    VStack(spacing: 1) {
                        Text(L("À suivre")).font(.ui(size: 16, weight: .semibold))
                        Text(L("{n} sur {total}", ["n": "\(player.index + 1)", "total": "\(player.queue.count)"]))
                            .font(.ui(size: 11)).foregroundStyle(.secondary)
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("OK")) { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func row(_ offset: Int, _ track: Track) -> some View {
        let current = offset == player.index
        let played = offset < player.index
        return HStack(spacing: 12) {
            TrackArtwork(track: track, width: 44, height: 44, radius: 6)
            VStack(alignment: .leading, spacing: 2) {
                Text(library.title(track))
                    .font(.ui(size: 15, weight: current ? .bold : .regular))
                    .foregroundColor(current ? .brand : .primary)
                    .lineLimit(1)
                Text(library.artist(track))
                    .font(.ui(size: 12))
                    .foregroundColor(.secondary)
                    .lineLimit(1)
            }
            Spacer()
            if current {
                PlayingBars(playing: player.isPlaying)
            }
        }
        .opacity(played ? 0.5 : 1)
        .contentShape(Rectangle())
        .onTapGesture {
            player.jump(to: offset)
        }
    }
}

/// Actions du lecteur plein écran (favori, playlist, partage).
struct TrackMenuItems: View {
    @EnvironmentObject var model: AppModel
    let track: Track
    @Binding var picking: Track?

    var body: some View {
        Button {
            model.toggleFavorite(track)
        } label: {
            if model.isFavorite(track) {
                Label(L("Retirer des favoris"), systemImage: "heart.slash")
            } else {
                Label(L("Favori"), systemImage: "heart")
            }
        }
        Button {
            picking = track
        } label: {
            Label(L("Ajouter à une playlist"), systemImage: "text.badge.plus")
        }
        if track.exists {
            ShareLink(item: track.fileURL) {
                Label(L("Partager"), systemImage: "square.and.arrow.up")
            }
        }
    }
}

/// Fine barre de progression du mini-lecteur.
struct ClockProgressLine: View {
    @ObservedObject var clock: PlaybackClock

    var body: some View {
        GeometryReader { geometry in
            Rectangle()
                .fill(Color.brand)
                .frame(width: geometry.size.width * progress, height: 2)
        }
        .frame(height: 2)
    }

    private var progress: CGFloat {
        guard clock.duration > 0 else { return 0 }
        return CGFloat(min(1, max(0, clock.currentTime / clock.duration)))
    }
}

/// Curseur de position du lecteur plein écran.
struct PlayerScrubber: View {
    @ObservedObject var clock: PlaybackClock
    let seek: (Double) -> Void
    @State private var scrubbing = false
    @State private var scrubValue: Double = 0

    var body: some View {
        VStack(spacing: 4) {
            Slider(value: Binding(
                get: { scrubbing ? scrubValue : clock.currentTime },
                set: { scrubValue = $0 }
            ), in: 0...max(clock.duration, 1), onEditingChanged: { editing in
                if editing {
                    scrubValue = clock.currentTime
                    scrubbing = true
                } else {
                    seek(scrubValue)
                    scrubbing = false
                }
            })
            .tint(.white)
            HStack {
                Text(Fmt.clock(scrubbing ? scrubValue : clock.currentTime))
                Spacer()
                Text("-" + Fmt.clock(max(0, clock.duration - (scrubbing ? scrubValue : clock.currentTime))))
            }
            .font(.system(size: 12, weight: .medium).monospacedDigit())
            .foregroundColor(.white.opacity(0.7))
        }
    }
}

/// Affiche le nom du style quand la pochette, le visuel ou le fond change.
/// Chaque étape est séparée et typée : le compilateur Swift s'y retrouve vite.
private struct StyleWatchers: ViewModifier {
    let cover: String
    let visualizer: String
    let background: String
    let notice: (String) -> Void

    private static func name(_ id: String, in options: [PlayerStyleOption]) -> String {
        for option in options where option.id == id {
            return option.name
        }
        return id
    }

    private func visualizerChanged(_ value: String) {
        let label: String = L("Visuel") + " · " + StyleWatchers.name(value, in: PlayerStyles.visualizers)
        notice(label)
    }

    private func coverChanged(_ value: String) {
        let label: String = L("Pochette") + " · " + StyleWatchers.name(value, in: PlayerStyles.covers)
        notice(label)
    }

    private func backgroundChanged(_ value: String) {
        let label: String = L("Fond") + " · " + StyleWatchers.name(value, in: PlayerStyles.backgrounds)
        notice(label)
    }

    func body(content: Content) -> some View {
        let first = content.onChange(of: visualizer, perform: visualizerChanged)
        let second = first.onChange(of: cover, perform: coverChanged)
        return second.onChange(of: background, perform: backgroundChanged)
    }
}

/// Feuilles du lecteur : file d'attente, playlists, égaliseur, mode voiture, pochette.
private struct PlayerSheets: ViewModifier {
    @Binding var showQueue: Bool
    @Binding var picking: Track?
    @Binding var showEqualizer: Bool
    @Binding var showCar: Bool
    let player: AudioPlayer
    let model: AppModel

    func body(content: Content) -> some View {
        content
            .sheet(isPresented: $showQueue) {
                QueueSheet()
                    .environmentObject(player)
                    .environmentObject(model)
            }
            .sheet(item: $picking) { track in
                PlaylistPicker(track: track)
                    .environmentObject(model)
            }
            .sheet(isPresented: $showEqualizer) {
                EqualizerView()
                    .environmentObject(player)
            }
            .fullScreenCover(isPresented: $showCar) {
                CarModeView()
                    .environmentObject(player)
            }
            .coverEditor()
    }
}
