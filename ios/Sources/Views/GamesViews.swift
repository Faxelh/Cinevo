import SwiftUI
import UIKit

// Jeux de Music, repris dans Cinevo : Duel de morceaux et Blind test sur vos sons.

/// Met le lecteur principal en pause pendant un jeu, puis le relance à la fermeture s'il jouait.
private struct PausesPlayer: ViewModifier {
    @EnvironmentObject var player: AudioPlayer
    @State private var wasPlaying = false

    func body(content: Content) -> some View {
        content
            .onAppear {
                wasPlaying = player.isPlaying
                if wasPlaying { player.pause() }
            }
            .onDisappear {
                if wasPlaying { player.resume() }
            }
    }
}

private extension View {
    func pausesPlayer() -> some View { modifier(PausesPlayer()) }
}

// MARK: - Duel

struct DuelView: View {
    @EnvironmentObject var library: AppModel
    @EnvironmentObject var player: AudioPlayer
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var store = DuelStore.shared
    @StateObject private var snippet = SnippetPlayer()
    @State private var pair: [Track] = []
    @State private var chosen: String?
    @State private var showRanking = false

    private var pool: [Track] { library.songs.filter { GameSongs.playable($0) } }

    var body: some View {
        NavigationStack {
            Group {
                if pool.count < 2 {
                    EmptyState(icon: "bolt.horizontal.circle", title: L("Pas assez de morceaux"),
                               subtitle: L("Ajoutez au moins deux morceaux pour lancer un duel."))
                } else {
                    VStack(spacing: 18) {
                        Text(L("Lequel préférez-vous ?"))
                            .font(.ui(size: 24, weight: .bold))
                            .padding(.top, 6)
                        Text(L("Touchez le morceau que vous préférez. Votre classement se construit à chaque duel."))
                            .font(.ui(size: 13))
                            .foregroundColor(.secondary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 24)
                        ForEach(pair) { song in card(song) }
                        HStack(spacing: 12) {
                            Button {
                                snippet.stop()
                                next()
                            } label: {
                                Label(L("Passer"), systemImage: "forward.fill")
                            }
                            .buttonStyle(.bordered)
                            Text(L("{count} duel(s)", ["count": "\(store.total)"]))
                                .font(.ui(size: 13, weight: .semibold))
                                .foregroundColor(.secondary)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding()
                }
            }
            .navigationTitle(L("Duel de morceaux"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L("Fermer")) { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        snippet.stop()
                        showRanking = true
                    } label: {
                        Label(L("Classement"), systemImage: "list.number")
                    }
                    .disabled(store.total == 0)
                }
            }
            .sheet(isPresented: $showRanking) {
                DuelRankingView()
                    .environmentObject(library)
                    .environmentObject(player)
            }
        }
        .pausesPlayer()
        .onAppear { if pair.isEmpty { next() } }
        .onDisappear { snippet.stop() }
    }

    private func card(_ song: Track) -> some View {
        let isChosen = chosen == song.id
        return HStack(spacing: 14) {
            TrackArtwork(track: song, width: 84, height: 84, radius: 14)
            VStack(alignment: .leading, spacing: 4) {
                Text(song.title)
                    .font(.ui(size: 17, weight: .semibold))
                    .lineLimit(2)
                Text(song.displayArtist)
                    .font(.ui(size: 14))
                    .foregroundColor(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            Button {
                if snippet.playingID == song.id { snippet.stop() } else { snippet.play(song, seconds: 10) }
            } label: {
                Image(systemName: snippet.playingID == song.id ? "stop.circle.fill" : "play.circle.fill")
                    .font(.ui(size: 34))
            }
            .buttonStyle(.plain)
            .foregroundColor(.accentColor)
        }
        .padding(14)
        .frame(maxWidth: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(Color(.secondarySystemBackground))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .stroke(Color.accentColor, lineWidth: isChosen ? 3 : 0)
        )
        .scaleEffect(isChosen ? 1.03 : 1)
        .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .onTapGesture { choose(song) }
        .animation(.spring(response: 0.3, dampingFraction: 0.7), value: isChosen)
    }

    private func choose(_ song: Track) {
        guard chosen == nil, let other = pair.first(where: { $0.id != song.id }) else { return }
        chosen = song.id
        snippet.stop()
        store.record(winner: song, loser: other)
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { next() }
    }

    private func next() {
        withAnimation(.easeInOut(duration: 0.25)) {
            chosen = nil
            pair = store.nextPair(from: pool) ?? []
        }
    }
}

struct DuelRankingView: View {
    @EnvironmentObject var library: AppModel
    @EnvironmentObject var player: AudioPlayer
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var store = DuelStore.shared
    @State private var confirmReset = false

    var body: some View {
        let ranked = store.ranking(in: library.songs)
        NavigationStack {
            List {
                if ranked.isEmpty {
                    Text(L("Faites quelques duels pour voir votre classement."))
                        .foregroundColor(.secondary)
                } else {
                    Section {
                        Button {
                            player.play(Array(ranked.prefix(30)), start: 0, shuffled: false)
                            dismiss()
                        } label: {
                            Label(L("Écouter le classement"), systemImage: "play.fill")
                        }
                    }
                    Section(L("Votre top")) {
                        ForEach(Array(ranked.prefix(30).enumerated()), id: \.element.id) { offset, song in
                            HStack(spacing: 12) {
                                Text("\(offset + 1)")
                                    .font(.ui(size: 16, weight: .bold))
                                    .foregroundColor(offset < 3 ? .accentColor : .secondary)
                                    .frame(width: 26)
                                TrackArtwork(track: song, width: 44, height: 44, radius: 8)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(song.title).font(.ui(size: 15, weight: .medium)).lineLimit(1)
                                    Text(song.displayArtist).font(.ui(size: 12)).foregroundColor(.secondary).lineLimit(1)
                                }
                                Spacer()
                                Text("\(Int(store.rating(song.id).rounded()))")
                                    .font(.system(size: 13, weight: .semibold).monospacedDigit())
                                    .foregroundColor(.secondary)
                            }
                        }
                    }
                    Section {
                        Button(role: .destructive) { confirmReset = true } label: {
                            Label(L("Réinitialiser le classement"), systemImage: "arrow.counterclockwise")
                        }
                    }
                }
            }
            .navigationTitle(L("Classement"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(L("Fermer")) { dismiss() } }
            }
            .confirmationDialog(L("Effacer tout le classement ?"), isPresented: $confirmReset, titleVisibility: .visible) {
                Button(L("Réinitialiser"), role: .destructive) { store.reset() }
                Button(L("Annuler"), role: .cancel) {}
            }
        }
    }
}

// MARK: - Blind test

struct BlindTestView: View {
    @EnvironmentObject var library: AppModel
    @Environment(\.dismiss) private var dismiss
    @StateObject private var snippet = SnippetPlayer()

    private enum Phase { case intro, question, finished }
    private enum Level: Int, CaseIterable, Identifiable {
        case easy = 12, normal = 8, hard = 4
        var id: Int { rawValue }
        var title: String {
            switch self {
            case .easy: return L("Facile")
            case .normal: return L("Normal")
            case .hard: return L("Difficile")
            }
        }
        var multiplier: Int { self == .easy ? 1 : (self == .normal ? 2 : 3) }
    }

    @State private var phase: Phase = .intro
    @State private var level: Level = .normal
    @State private var questions: [QuizQuestion] = []
    @State private var index = 0
    @State private var answer: Track?
    @State private var score = 0
    @State private var streak = 0
    @State private var bestStreak = 0
    @State private var missed: [Track] = []
    @State private var pulse = false

    private var pool: [Track] { library.songs.filter { GameSongs.playable($0) } }
    private let total = 10

    var body: some View {
        NavigationStack {
            Group {
                switch phase {
                case .intro: intro
                case .question: question
                case .finished: finished
                }
            }
            .navigationTitle(L("Devinez le titre"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L("Fermer")) {
                        snippet.stop()
                        dismiss()
                    }
                }
            }
        }
        .pausesPlayer()
        .onDisappear { snippet.stop() }
    }

    private var intro: some View {
        VStack(spacing: 18) {
            Image(systemName: "ear.fill")
                .font(.ui(size: 54))
                .foregroundColor(.accentColor)
                .padding(.top, 30)
            Text(L("Blind test sur votre bibliothèque"))
                .font(.ui(size: 24, weight: .bold))
                .multilineTextAlignment(.center)
            Text(L("Dix extraits au hasard dans vos morceaux. Retrouvez le bon titre parmi quatre."))
                .font(.ui(size: 14))
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 24)
            Picker("", selection: $level) {
                ForEach(Level.allCases) { item in
                    Text(L("{level} · {seconds} s", ["level": item.title, "seconds": "\(item.rawValue)"])).tag(item)
                }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal)
            if pool.count < 4 {
                Text(L("Il faut au moins quatre morceaux pour jouer."))
                    .font(.ui(size: 13))
                    .foregroundColor(.orange)
            }
            Button {
                start()
            } label: {
                Label(L("Commencer"), systemImage: "play.fill")
                    .font(.ui(size: 17, weight: .semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
            }
            .buttonStyle(.borderedProminent)
            .padding(.horizontal)
            .disabled(pool.count < 4)
            Spacer()
        }
    }

    private var question: some View {
        let current = questions[min(index, questions.count - 1)]
        return VStack(spacing: 16) {
            HStack {
                Text(L("Question {n} sur {total}", ["n": "\(index + 1)", "total": "\(questions.count)"]))
                    .font(.ui(size: 14, weight: .semibold))
                Spacer()
                Label("\(score)", systemImage: "star.fill")
                    .font(.ui(size: 14, weight: .bold))
                    .foregroundColor(.yellow)
                if streak > 1 {
                    Label("\(streak)", systemImage: "flame.fill")
                        .font(.ui(size: 14, weight: .bold))
                        .foregroundColor(.orange)
                }
            }
            ProgressView(value: Double(index), total: Double(questions.count))
            ZStack {
                if let answer = answer {
                    VStack(spacing: 8) {
                        TrackArtwork(track: current.song, width: 130, height: 130, radius: 18)
                        Text(current.song.title).font(.ui(size: 17, weight: .bold)).lineLimit(2).multilineTextAlignment(.center)
                        Text(current.song.displayArtist).font(.ui(size: 14)).foregroundColor(.secondary)
                        Text(answer.id == current.song.id ? L("Bonne réponse !") : L("Raté…"))
                            .font(.ui(size: 15, weight: .bold))
                            .foregroundColor(answer.id == current.song.id ? .green : .red)
                    }
                } else {
                    VStack(spacing: 10) {
                        Image(systemName: "waveform")
                            .font(.ui(size: 64))
                            .foregroundColor(.accentColor)
                            .scaleEffect(pulse ? 1.12 : 0.92)
                            .animation(.easeInOut(duration: 0.6).repeatForever(autoreverses: true), value: pulse)
                        Button {
                            snippet.play(current.song, seconds: Double(level.rawValue), fraction: current.fraction)
                        } label: {
                            Label(L("Réécouter"), systemImage: "arrow.counterclockwise")
                        }
                        .buttonStyle(.bordered)
                    }
                }
            }
            .frame(height: 210)
            ForEach(current.options) { option in
                Button {
                    choose(option, in: current)
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(option.title).font(.ui(size: 15, weight: .semibold)).lineLimit(1)
                            Text(option.displayArtist).font(.ui(size: 12)).foregroundColor(.secondary).lineLimit(1)
                        }
                        Spacer()
                        if answer != nil {
                            if option.id == current.song.id {
                                Image(systemName: "checkmark.circle.fill").foregroundColor(.green)
                            } else if option.id == answer?.id {
                                Image(systemName: "xmark.circle.fill").foregroundColor(.red)
                            }
                        }
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity)
                    .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color(.secondarySystemBackground)))
                }
                .buttonStyle(.plain)
                .disabled(answer != nil)
            }
            if answer != nil {
                Button {
                    advance()
                } label: {
                    Text(index + 1 >= questions.count ? L("Voir le résultat") : L("Suivant"))
                        .font(.ui(size: 16, weight: .semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 4)
                }
                .buttonStyle(.borderedProminent)
            }
            Spacer(minLength: 0)
        }
        .padding()
        .onAppear { pulse = true }
    }

    private var finished: some View {
        ScrollView {
            VStack(spacing: 14) {
                Image(systemName: "trophy.fill")
                    .font(.ui(size: 52))
                    .foregroundColor(.yellow)
                    .padding(.top, 20)
                Text(L("{score} sur {total}", ["score": "\(correctCount)", "total": "\(questions.count)"]))
                    .font(.ui(size: 34, weight: .bold))
                Text(verdict)
                    .font(.ui(size: 15))
                    .foregroundColor(.secondary)
                HStack(spacing: 24) {
                    VStack {
                        Text("\(score)").font(.ui(size: 22, weight: .bold))
                        Text(L("points")).font(.ui(size: 12)).foregroundColor(.secondary)
                    }
                    VStack {
                        Text("\(bestStreak)").font(.ui(size: 22, weight: .bold))
                        Text(L("meilleure série")).font(.ui(size: 12)).foregroundColor(.secondary)
                    }
                }
                if !missed.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(L("À réécouter"))
                            .font(.ui(size: 17, weight: .bold))
                        ForEach(missed) { song in
                            HStack(spacing: 10) {
                                TrackArtwork(track: song, width: 40, height: 40, radius: 8)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(song.title).font(.ui(size: 14, weight: .medium)).lineLimit(1)
                                    Text(song.displayArtist).font(.ui(size: 12)).foregroundColor(.secondary).lineLimit(1)
                                }
                                Spacer()
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 8)
                }
                Button {
                    start()
                } label: {
                    Label(L("Rejouer"), systemImage: "arrow.clockwise")
                        .font(.ui(size: 16, weight: .semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 4)
                }
                .buttonStyle(.borderedProminent)
                .padding(.top, 10)
            }
            .padding()
        }
    }

    private var correctCount: Int { questions.count - missed.count }

    private var verdict: String {
        let ratio = Double(correctCount) / Double(max(1, questions.count))
        if ratio >= 0.9 { return L("Oreille d'or : vous connaissez votre musique par cœur.") }
        if ratio >= 0.6 { return L("Belle oreille ! Encore un effort pour le sans-faute.") }
        if ratio >= 0.3 { return L("Pas mal. Réécoutez les titres ratés et retentez.") }
        return L("Votre bibliothèque garde encore des mystères.")
    }

    private func start() {
        snippet.stop()
        questions = BlindTest.questions(from: pool, count: total)
        guard !questions.isEmpty else { return }
        index = 0
        score = 0
        streak = 0
        bestStreak = 0
        missed = []
        answer = nil
        phase = .question
        playCurrent()
    }

    private func playCurrent() {
        guard index < questions.count else { return }
        let current = questions[index]
        snippet.play(current.song, seconds: Double(level.rawValue), fraction: current.fraction)
    }

    private func choose(_ option: Track, in question: QuizQuestion) {
        guard answer == nil else { return }
        answer = option
        snippet.stop()
        if option.id == question.song.id {
            streak += 1
            bestStreak = max(bestStreak, streak)
            score += 100 * level.multiplier + min(streak, 5) * 10
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        } else {
            streak = 0
            missed.append(question.song)
            UINotificationFeedbackGenerator().notificationOccurred(.error)
        }
    }

    private func advance() {
        answer = nil
        if index + 1 >= questions.count {
            phase = .finished
        } else {
            index += 1
            playCurrent()
        }
    }
}

