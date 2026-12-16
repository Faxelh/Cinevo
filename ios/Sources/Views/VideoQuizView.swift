import SwiftUI
import UIKit

/// Quiz sur la vidéo en cours, à partir de ses sous-titres.
struct VideoQuizView: View {
    let load: () -> [SubtitleCue]
    let title: String
    let replay: (Double) -> Void

    @AppStorage("videoQuizBest") private var best = 0
    @AppStorage("videoQuizPlayed") private var played = 0
    @State private var questions: [VideoQuizQuestion] = []
    @State private var loaded = false
    @State private var index = 0
    @State private var picked: Int?
    @State private var score = 0
    @State private var streak = 0
    @State private var bestStreak = 0

    var body: some View {
        Group {
            if !loaded {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if questions.isEmpty {
                EmptyState(icon: "captions.bubble", title: L("Pas assez de sous-titres"),
                           subtitle: L("Le quiz se construit avec les sous-titres de la vidéo. Ajoutez un fichier de sous-titres ou générez-les avec les sous-titres IA."))
            } else if index >= questions.count {
                results
            } else {
                question(questions[index])
            }
        }
        .navigationTitle(L("Quiz de la vidéo"))
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            guard !loaded else { return }
            DispatchQueue.global(qos: .userInitiated).async {
                let made = VideoQuiz.make(from: load())
                DispatchQueue.main.async {
                    questions = made
                    loaded = true
                }
            }
        }
    }

    private func prompt(_ kind: VideoQuizQuestion.Kind) -> String {
        switch kind {
        case .blank: return L("Complétez la réplique")
        case .next: return L("Quelle réplique vient juste après ?")
        case .moment: return L("À quel moment entend-on cette réplique ?")
        }
    }

    private func question(_ q: VideoQuizQuestion) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Text(L("Question {n} sur {total}", ["n": "\(index + 1)", "total": "\(questions.count)"]))
                        .font(.ui(size: 13, weight: .semibold))
                        .foregroundColor(.secondary)
                    Spacer()
                    if streak >= 2 {
                        Label("\(streak)", systemImage: "flame.fill")
                            .font(.ui(size: 13, weight: .bold))
                            .foregroundColor(.orange)
                    }
                    Text(L("Score : {score}", ["score": "\(score)"]))
                        .font(.ui(size: 13, weight: .bold))
                }
                ProgressView(value: Double(index), total: Double(questions.count))
                    .tint(Color.brand)
                Text(prompt(q.kind))
                    .font(.ui(size: 20, weight: .bold))
                Text("« \(q.context) »")
                    .font(.ui(size: 17, weight: .medium))
                    .italic()
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color(.secondarySystemBackground)))
                ForEach(Array(q.options.enumerated()), id: \.offset) { offset, option in
                    Button { choose(offset, in: q) } label: {
                        HStack {
                            Text(option)
                                .font(.ui(size: 15, weight: .semibold))
                                .multilineTextAlignment(.leading)
                            Spacer(minLength: 8)
                            if let picked = picked, offset == q.answer {
                                Image(systemName: "checkmark.circle.fill").foregroundColor(.green)
                                    .accessibilityHidden(picked < 0)
                            } else if picked == offset {
                                Image(systemName: "xmark.circle.fill").foregroundColor(.red)
                            }
                        }
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(fill(offset, q)))
                    }
                    .buttonStyle(.plain)
                    .disabled(picked != nil)
                }
                if picked != nil {
                    HStack(spacing: 12) {
                        Button {
                            replay(q.time)
                        } label: {
                            Label(L("Revoir le passage"), systemImage: "play.circle")
                        }
                        .buttonStyle(.bordered)
                        Spacer()
                        Button {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                picked = nil
                                index += 1
                            }
                            if index >= questions.count { finish() }
                        } label: {
                            Text(index + 1 < questions.count ? L("Suivante") : L("Voir le résultat"))
                        }
                        .buttonStyle(.borderedProminent)
                    }
                }
            }
            .padding()
        }
    }

    private func fill(_ offset: Int, _ q: VideoQuizQuestion) -> Color {
        guard let picked = picked else { return Color(.tertiarySystemFill) }
        if offset == q.answer { return Color.green.opacity(0.22) }
        if offset == picked { return Color.red.opacity(0.2) }
        return Color(.tertiarySystemFill)
    }

    private func choose(_ offset: Int, in q: VideoQuizQuestion) {
        guard picked == nil else { return }
        picked = offset
        if offset == q.answer {
            streak += 1
            bestStreak = max(bestStreak, streak)
            // Bonus de série : plus vous enchaînez, plus ça rapporte.
            score += 10 + min(streak - 1, 5) * 2
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        } else {
            streak = 0
            UINotificationFeedbackGenerator().notificationOccurred(.error)
        }
    }

    private func finish() {
        played += 1
        best = max(best, score)
    }

    private var results: some View {
        let good = questions.isEmpty ? 0 : score
        return VStack(spacing: 14) {
            Image(systemName: good >= best ? "trophy.fill" : "star.circle.fill")
                .font(.system(size: 64))
                .foregroundColor(.orange)
            Text(L("Score : {score}", ["score": "\(score)"]))
                .font(.ui(size: 28, weight: .bold))
            Text(L("Meilleure série : {n}", ["n": "\(bestStreak)"]))
                .foregroundColor(.secondary)
            Text(L("Record : {n}", ["n": "\(best)"]))
                .foregroundColor(.secondary)
            if !title.isEmpty {
                Text(title).font(.ui(size: 13)).foregroundColor(.secondary).lineLimit(2).multilineTextAlignment(.center)
            }
            Button {
                questions = VideoQuiz.make(from: load())
                index = 0
                score = 0
                streak = 0
                bestStreak = 0
                picked = nil
            } label: {
                Label(L("Rejouer"), systemImage: "arrow.clockwise")
            }
            .buttonStyle(.borderedProminent)
            .padding(.top, 8)
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
