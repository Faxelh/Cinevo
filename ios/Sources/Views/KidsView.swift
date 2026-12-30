import AVKit
import SwiftUI

/// L'app entière quand l'Espace enfant est ouvert : la grille des vidéos choisies, rien d'autre.
struct KidsView: View {
    @ObservedObject private var kids = KidsSpace.shared
    @State private var playing: KidsSpace.Item?
    @State private var asking = false

    private var over: Bool { kids.remaining == 0 }

    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.16, green: 0.45, blue: 0.95), Color(red: 0.45, green: 0.25, blue: 0.85)], startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()
            if over {
                VStack(spacing: 14) {
                    Image(systemName: "moon.stars.fill").font(.system(size: 64))
                    Text(L("C'est fini pour aujourd'hui !")).font(.system(size: 26, weight: .bold, design: .rounded)).multilineTextAlignment(.center)
                }
                .foregroundColor(.white)
                .padding(30)
            } else if let item = playing {
                KidsPlayer(item: item) { playing = nil }
            } else {
                grid
            }
            if playing == nil || over {
                VStack {
                    HStack {
                        if let left = kids.remaining, !over {
                            Label("\(Int((left / 60).rounded(.up))) min", systemImage: "clock.fill")
                                .font(.system(size: 16, weight: .bold, design: .rounded)).foregroundColor(.white)
                        }
                        Spacer()
                        Button { asking = true } label: {
                            Image(systemName: "lock.fill").font(.system(size: 18, weight: .bold)).foregroundColor(.white)
                                .frame(width: 46, height: 46).background(Circle().fill(.white.opacity(0.2)))
                        }
                        .accessibilityLabel(L("Quitter l'Espace enfant"))
                    }
                    .padding(.horizontal, 20)
                    Spacer()
                }
            }
        }
        .onChange(of: over) { if $0 { playing = nil } }
        .sheet(isPresented: $asking) { KidsExit() }
        .statusBarHidden()
        .onAppear { Orientation.allow(.allButUpsideDown) }
        .onDisappear { Orientation.allow(.portrait) }
    }

    private var grid: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 16)], spacing: 18) {
                ForEach(kids.items) { item in
                    Button { playing = item } label: {
                        VStack(spacing: 8) {
                            Artwork(url: item.thumbnail, seed: item.path, width: nil, height: 100, radius: 18)
                            Text(item.title).font(.system(size: 15, weight: .bold, design: .rounded)).foregroundColor(.white)
                                .lineLimit(2).multilineTextAlignment(.center)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 70)
            .padding(.bottom, 40)
        }
    }
}

/// Lecteur tout simple : pas de menu, pas de partage.
private struct KidsPlayer: View {
    let item: KidsSpace.Item
    let close: () -> Void
    @State private var player = AVPlayer()
    @State private var last = Date()
    private let clock = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.black.ignoresSafeArea()
            VideoPlayer(player: player).ignoresSafeArea()
            Button(action: close) {
                Image(systemName: "house.fill").font(.system(size: 22, weight: .bold)).foregroundColor(.white)
                    .frame(width: 56, height: 56).background(Circle().fill(.black.opacity(0.5)))
            }
            .padding(16)
            .accessibilityLabel(L("Retour aux vidéos"))
        }
        .onAppear {
            try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
            try? AVAudioSession.sharedInstance().setActive(true)
            player.allowsExternalPlayback = false
            player.replaceCurrentItem(with: AVPlayerItem(url: item.url))
            player.play()
            last = Date()
            ScreenAwake.set("kids", true)
        }
        .onReceive(clock) { now in
            let gap = now.timeIntervalSince(last)
            last = now
            guard player.rate > 0 else { return }
            if KidsSpace.shared.watched(gap) { close() }
        }
        .onDisappear {
            player.pause()
            player.replaceCurrentItem(with: nil)
            ScreenAwake.set("kids", false)
        }
    }
}

private struct KidsExit: View {
    @Environment(\.dismiss) private var dismiss
    @State private var code = ""
    @State private var wrong = false
    @State private var blocked = KidsSpace.shared.blockedFor
    private let clock = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    SecureField(L("Code des parents"), text: $code).keyboardType(.numberPad).disabled(blocked > 0)
                    Button(L("Quitter l'Espace enfant")) {
                        if KidsSpace.shared.leave(code) { dismiss() } else {
                            code = ""
                            wrong = true
                            blocked = KidsSpace.shared.blockedFor
                        }
                    }
                    .disabled(!KidsRules.validCode(code) || blocked > 0)
                    if blocked > 0 {
                        Text(L("Trop d'essais. Attendez {n} s.", ["n": "\(blocked)"])).foregroundColor(.orange)
                    } else if wrong {
                        Text(L("Ce n'est pas le bon code.")).foregroundColor(.orange)
                    }
                }
                Section {
                    Button(L("Code oublié ? Utiliser le code de l'iPhone")) { KidsSpace.shared.leaveWithDevice { if $0 { dismiss() } } }
                }
            }
            .navigationTitle(L("Espace enfant"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(L("Annuler")) { dismiss() } } }
        }
        .onReceive(clock) { _ in blocked = KidsSpace.shared.blockedFor }
    }
}

/// Réglages › Espace enfant.
struct KidsSettings: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var player: AudioPlayer
    @ObservedObject private var kids = KidsSpace.shared
    @State private var code = ""
    @State private var again = ""
    @State private var choosing = false

    private var newCode: Bool { !kids.hasCode || !code.isEmpty }
    private var ready: Bool { !kids.items.isEmpty && (!newCode || (KidsRules.validCode(code) && code == again)) }

    var body: some View {
        SettingsForm(page: .kids) {
            Section {
                Button { choosing = true } label: {
                    HStack {
                        Text(L("Vidéos autorisées")).foregroundColor(.primary)
                        Spacer()
                        Text("\(kids.items.count)").foregroundColor(.secondary)
                    }
                }
                Picker(L("Durée"), selection: $kids.limit) {
                    ForEach([15, 30, 45, 60, 90, 120], id: \.self) { Text("\($0) min").tag($0) }
                    Text(L("Sans limite")).tag(0)
                }
            } footer: {
                Text(L("Seul le temps passé à regarder compte."))
            }
            Section {
                SecureField(kids.hasCode ? L("Nouveau code (facultatif)") : L("Code des parents (4 à 8 chiffres)"), text: $code).keyboardType(.numberPad)
                if newCode { SecureField(L("Répétez le code"), text: $again).keyboardType(.numberPad) }
            }
            Section {
                Button(L("Ouvrir l'Espace enfant")) {
                    if !code.isEmpty { kids.setCode(code) }
                    code = ""
                    again = ""
                    player.pause()
                    kids.start()
                }
                .disabled(!ready)
            } footer: {
                Text(L("L'enfant ne voit que ces vidéos, même si l'app est fermée puis rouverte. Pour l'empêcher aussi de quitter Cinevo, utilisez l'Accès guidé de l'iPhone (Réglages › Accessibilité)."))
            }
        }
        .sheet(isPresented: $choosing) { KidsChooser(videos: model.videos.filter { $0.exists && !$0.isFolder }) }
    }
}

private struct KidsChooser: View {
    let videos: [Track]
    @ObservedObject private var kids = KidsSpace.shared
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""

    var body: some View {
        let chosen = Set(kids.items.map(\.path))
        NavigationStack {
            List(videos.filter { Find(search).hits($0.title) }) { track in
                Button {
                    if chosen.contains(track.path) { kids.items.removeAll { $0.path == track.path } } else {
                        kids.items.append(.init(path: track.path, title: track.title, thumbnail: track.thumbnail))
                    }
                } label: {
                    HStack(spacing: 12) {
                        Artwork(url: track.thumbnail, seed: track.path, width: 72, height: 44)
                        Text(track.title).foregroundColor(.primary).lineLimit(2)
                        Spacer()
                        Image(systemName: chosen.contains(track.path) ? "checkmark.circle.fill" : "circle")
                            .foregroundColor(chosen.contains(track.path) ? .brand : .secondary)
                    }
                }
            }
            .searchable(text: $search)
            .navigationTitle(L("Vidéos autorisées"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button(L("OK")) { dismiss() } } }
        }
    }
}

/// L'app normale, ou l'Espace enfant à sa place (rien de l'app n'est alors dessous).
struct KidsGate<Content: View>: View {
    @ObservedObject private var kids = KidsSpace.shared
    @ViewBuilder let content: () -> Content

    var body: some View {
        if kids.active { KidsView() } else { content() }
    }
}
