import SwiftUI
import UIKit
import UserNotifications

/// Gardien d'expiration : jusqu'à quand la signature de l'app est valable, et deux rappels avant la fin.
/// Rien au démarrage : la date est lue hors du fil de l'écran, à l'ouverture de la page Mises à jour,
/// ou bien après l'ouverture de l'app quand les rappels sont demandés.
@MainActor
final class SignatureGuard: NSObject, ObservableObject {
    static let shared = SignatureGuard()

    static let shownKey = "expiryGuard"
    static let remindersKey = "expiryReminders"
    /// Date de fin pour laquelle on a dit « déjà actualisée » : plus de rappel pour celle-là.
    private static let renewedKey = "expiryRenewed"
    private static let ids = ["cinevo.expiry.48", "cinevo.expiry.24"]

    @Published private(set) var reading: SignatureDate.Reading?
    /// Notifications refusées dans les Réglages de l'iPhone.
    @Published private(set) var refused = false
    @Published private(set) var renewed = false

    private var center: UNUserNotificationCenter { .current() }
    private var shown: Bool { UserDefaults.standard.object(forKey: Self.shownKey) as? Bool ?? true }
    private var wanted: Bool { shown && UserDefaults.standard.bool(forKey: Self.remindersKey) }

    /// Lit la date et remet les rappels d'accord avec elle (elle change quand l'app est réinstallée).
    func refresh() async {
        guard shown else {
            reading = nil
            cancel()
            return
        }
        let found = await Task.detached(priority: .utility) { () -> SignatureDate.Reading in
            guard let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision") else { return .missing }
            guard let data = try? Data(contentsOf: url) else { return .unreadable }
            return SignatureDate.read(data)
        }.value
        reading = found
        if case .until(let end) = found {
            renewed = UserDefaults.standard.double(forKey: Self.renewedKey) == end.timeIntervalSince1970
        } else {
            renewed = false
        }
        await plan()
    }

    /// Longtemps après l'ouverture, et seulement si les rappels sont demandés.
    func refreshIfWanted() async {
        if wanted { await refresh() }
    }

    /// Demande l'accord de l'iPhone. Faux si l'utilisateur refuse.
    func turnOnReminders() async -> Bool {
        let ok = (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
        refused = !ok
        if ok { await refresh() }
        return ok
    }

    func markRenewed() {
        guard case .until(let end) = reading else { return }
        UserDefaults.standard.set(end.timeIntervalSince1970, forKey: Self.renewedKey)
        renewed = true
        cancel()
    }

    private func cancel() {
        center.removePendingNotificationRequests(withIdentifiers: Self.ids)
    }

    private func plan() async {
        cancel()
        guard wanted, !renewed, case .until(let end) = reading else { return }
        let status = await center.notificationSettings().authorizationStatus
        refused = status == .denied
        guard status != .denied, status != .notDetermined, wanted else { return }
        // Cinevo déjà ouvert à ce moment-là : le rappel s'affiche quand même.
        center.delegate = self
        for reminder in SignatureDate.reminders(until: end, now: Date()) {
            let content = UNMutableNotificationContent()
            content.title = L(reminder.hours == 48 ? "La signature de {app} finit dans 48 heures" : "La signature de {app} finit dans 24 heures",
                              ["app": AppName.current])
            content.body = L("Actualisez l'app dans SideStore avant le {date}.", ["date": Self.text(end)])
            content.sound = .default
            let parts = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute, .second], from: reminder.date)
            let trigger = UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)
            try? await center.add(UNNotificationRequest(identifier: "cinevo.expiry.\(reminder.hours)", content: content, trigger: trigger))
        }
    }

    static func text(_ date: Date) -> String {
        let format = DateFormatter()
        format.locale = Lang.locale
        format.dateStyle = .full
        format.timeStyle = .short
        return format.string(from: date)
    }

    /// « 5 jours et 3 heures » : le système accorde les mots dans chaque langue.
    static func remaining(until end: Date, now: Date) -> String {
        var calendar = Calendar.current
        calendar.locale = Lang.locale
        let format = DateComponentsFormatter()
        format.calendar = calendar
        format.unitsStyle = .full
        format.maximumUnitCount = 2
        format.allowedUnits = end.timeIntervalSince(now) < 3600 ? [.minute] : [.day, .hour]
        return format.string(from: now, to: end) ?? "\(SignatureDate.daysLeft(until: end, now: now))"
    }
}

extension SignatureGuard: UNUserNotificationCenterDelegate {
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                            withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound])
    }
}

/// Réglages › Mises à jour : le temps qu'il reste, et les rappels.
struct SignatureGuardSection: View {
    @ObservedObject private var keeper = SignatureGuard.shared
    @AppStorage(SignatureGuard.shownKey) private var shown = true
    @AppStorage(SignatureGuard.remindersKey) private var reminders = false
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        Section {
            Toggle(L("Gardien d'expiration"), isOn: $shown).tint(.brand)
            if shown {
                state
                Toggle(L("Me prévenir 48 h et 24 h avant"), isOn: $reminders).tint(.brand)
                if keeper.refused {
                    Label(L("Les notifications de l'app sont coupées dans les Réglages de l'iPhone."), systemImage: "bell.slash")
                        .foregroundColor(.orange)
                    Button(L("Ouvrir les Réglages de l'iPhone")) {
                        if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                    }
                }
            }
        } footer: {
            if shown {
                Text(L("La date vient du fichier de signature installé avec l'app. SideStore peut actualiser l'app sans changer ce fichier : dans ce cas, la date affichée ici est l'ancienne, et la bonne est dans SideStore."))
            }
        }
        .task { await keeper.refresh() }
        .onChange(of: scenePhase) { phase in
            // Retour de SideStore ou des Réglages de l'iPhone.
            if phase == .active { Task { await keeper.refresh() } }
        }
        .onChange(of: shown) { _ in Task { await keeper.refresh() } }
        .onChange(of: reminders) { on in
            Task {
                if on {
                    if await !keeper.turnOnReminders() { reminders = false }
                } else {
                    await keeper.refresh()
                }
            }
        }
    }

    @ViewBuilder private var state: some View {
        switch keeper.reading {
        case .until(let end):
            let now = Date()
            HStack {
                Text(L("Signature valable jusqu'au"))
                Spacer()
                Text(SignatureGuard.text(end)).foregroundColor(.secondary).multilineTextAlignment(.trailing)
            }
            if end <= now {
                Label(L("Cette date est passée et l'app s'ouvre encore : elle a sans doute été actualisée depuis. La nouvelle date est dans SideStore."), systemImage: "info.circle")
                    .foregroundColor(.secondary)
            } else {
                HStack {
                    Text(L("Temps restant"))
                    Spacer()
                    Text(SignatureGuard.remaining(until: end, now: now))
                        .foregroundColor(color(end.timeIntervalSince(now)))
                        .multilineTextAlignment(.trailing)
                }
                if reminders {
                    if keeper.renewed {
                        Label(L("Pas de rappel pour cette date : vous avez déjà actualisé l'app."), systemImage: "checkmark.circle")
                            .foregroundColor(.secondary)
                    } else {
                        Button(L("Déjà actualisée dans SideStore")) { keeper.markRenewed() }
                    }
                }
            }
        case .missing:
            Label(L("Aucun fichier de signature dans cette app : la date de fin est inconnue."), systemImage: "questionmark.circle")
                .foregroundColor(.secondary)
        case .unreadable:
            Label(L("La date de fin est illisible dans le fichier de signature. Regardez dans SideStore."), systemImage: "exclamationmark.triangle")
                .foregroundColor(.orange)
        case nil:
            ProgressView()
        }
    }

    private func color(_ left: TimeInterval) -> Color {
        left < 24 * 3600 ? .red : left < 48 * 3600 ? .orange : .secondary
    }
}
