import CloudKit
import Combine
import UIKit
import UserNotifications

/// Notis när en vän delar en bild.
///
/// Det finns ingen egen server som kan skicka pushar. I stället prenumererar
/// appen på ändringar i den delade databasen, där vännernas zoner syns, och
/// CloudKit skickar en tyst push när en vän lägger upp eller raderar en bild.
/// Appen väcks i bakgrunden, hämtar det som ändrats (bara tid och namn, inga
/// bilder) och lägger upp en vanlig notis på telefonen. Namnet är krypterat i
/// iCloud, så det kan inte stå i en push från CloudKit, men appen kan läsa det.
///
/// iOS levererar tysta pushar när det passar, oftast inom några sekunder. De
/// kommer inte fram om appen har tvångsstängts i appväxlaren, eller om
/// *Uppdatera appar i bakgrunden* är avstängt, vilket det också är i
/// strömsparläge. Då syns bilderna först när appen öppnas.
@MainActor
final class FriendPostNotifier: ObservableObject {
    static let shared = FriendPostNotifier()

    /// Prenumerationens namn i iCloud. Alltid samma, så att en ny sparning
    /// ersätter den förra i stället för att lägga till en till.
    nonisolated static let subscriptionID = "sca-friend-posts"
    /// Början på notisernas id. Resten är vännens id, så att en ny bild från
    /// samma vän ersätter den förra notisen.
    nonisolated static let identifierPrefix = "sca.friendpost."
    /// Inställningen "Notis när en vän delar" under kugghjulet. På från början.
    nonisolated static let enabledKey = "notifyFriendPosts"

    enum PushState: Equatable {
        case waiting
        case registered
        case failed(String)
    }

    @Published private(set) var pushState: PushState = .waiting
    /// Prenumerationen är sparad i iCloud sedan appen startade.
    @Published private(set) var subscribed = false
    @Published private(set) var lastPush: Date? = nil {
        didSet { defaults.set(lastPush, forKey: Key.lastPush) }
    }
    /// Senaste notisen, t.ex. "Maja 13:48".
    @Published private(set) var lastAlert: String? = nil {
        didSet { defaults.set(lastAlert, forKey: Key.lastAlert) }
    }

    private let defaults = UserDefaults.standard
    private var cancellables: Set<AnyCancellable> = []
    private var isSubscribing = false
    private var isChecking = false
    private var checkAgain = false

    private var store: CloudStore { CloudStore.shared }
    private var sharedDB: CKDatabase { store.container.sharedCloudDatabase }

    private enum Key {
        static let armedAt = "friendPosts.armedAt"
        static let databaseToken = "friendPosts.databaseToken"
        static let zoneTokens = "friendPosts.zoneTokens"
        static let seen = "friendPosts.seen"
        static let names = "friendPosts.names"
        static let lastOwnPost = "friendPosts.lastOwnPost"
        static let lastPush = "friendPosts.lastPush"
        static let lastAlert = "friendPosts.lastAlert"
    }

    private init() {
        lastPush = defaults.object(forKey: Key.lastPush) as? Date
        lastAlert = defaults.string(forKey: Key.lastAlert)
    }

    // MARK: - Start

    /// Anropas när appen startar, även när iOS startar den i bakgrunden för
    /// att ta emot en push.
    func activate(_ application: UIApplication) {
        guard !DemoMode.isOn else { return }
        // Bilder som laddats upp innan notiserna fanns i den här telefonen
        // ger ingen notis, så att första hämtningen inte ger en för varje bild.
        if defaults.object(forKey: Key.armedAt) == nil {
            defaults.set(Date(), forKey: Key.armedAt)
        }
        // CloudKit skickar sina pushar hit. Kräver inget lov av användaren.
        application.registerForRemoteNotifications()

        // Bilder som syns i flödet ska inte ge någon notis efteråt.
        store.$posts
            .sink { [weak self] posts in self?.feedChanged(posts) }
            .store(in: &cancellables)
        // Prenumerera så fort iCloud-kontot är klart.
        store.$accountStatus
            .filter { $0 == .available }
            .sink { [weak self] _ in Task { await self?.ensureSubscription() } }
            .store(in: &cancellables)
        // Nytt iCloud-konto: det kontot behöver en egen prenumeration.
        NotificationCenter.default.publisher(for: .CKAccountChanged)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.subscribed = false
                Task { await self?.ensureSubscription() }
            }
            .store(in: &cancellables)
    }

    /// Sparar prenumerationen i iCloud, en gång varje gång appen startar.
    /// Prenumerationen ligger kvar i iCloud, men kan ha försvunnit om appen
    /// installerats om eller telefonen bytt iCloud-konto.
    func ensureSubscription() async {
        guard !DemoMode.isOn, !subscribed, !isSubscribing else { return }
        isSubscribing = true
        defer { isSubscribing = false }
        do {
            do {
                // Bara inlägg, inte gillningar. Färre pushar, och iOS ransonerar tysta pushar.
                try await saveSubscription(recordType: PostField.recordType)
            } catch let error as CKError where error.code == .invalidArguments || error.code == .serverRejectedRequest {
                store.note("Prenumeration på bara inlägg gick inte (CKError \(error.code.rawValue)). Prenumererar på alla ändringar.")
                try await saveSubscription(recordType: nil)
            }
            subscribed = true
            store.note("Prenumererar på vänners nya bilder")
        } catch {
            store.note("FEL: Kunde inte prenumerera på vänners nya bilder. \(Self.describe(error))")
        }
    }

    private func saveSubscription(recordType: CKRecord.RecordType?) async throws {
        let subscription = CKDatabaseSubscription(subscriptionID: Self.subscriptionID)
        subscription.recordType = recordType
        let info = CKSubscription.NotificationInfo()
        // Tyst push: väcker appen utan att visa något. Appen lägger själv upp notisen.
        info.shouldSendContentAvailable = true
        subscription.notificationInfo = info
        _ = try await sharedDB.save(subscription)
    }

    // MARK: - Push

    func didRegisterForPush() {
        pushState = .registered
        store.note("Push från iCloud är påslaget")
    }

    func didFailToRegisterForPush(_ error: Error) {
        pushState = .failed(error.localizedDescription)
        store.note("FEL: Push från iCloud gick inte att slå på. \(error.localizedDescription)")
    }

    /// En push har kommit. Returnerar till iOS om något nytt hämtades.
    func handlePush(subscriptionID: String?) async -> UIBackgroundFetchResult {
        store.note("Push från iCloud (\(subscriptionID ?? "okänd prenumeration"))")
        guard !DemoMode.isOn, subscriptionID == Self.subscriptionID else { return .noData }
        lastPush = Date()
        return await checkForNewPosts()
    }

    // MARK: - Hämta det nya

    /// Hämtar det som ändrats i vännernas zoner sedan förra gången, och lägger
    /// upp en notis för varje vän som delat en ny bild. En hämtning i taget:
    /// kommer en push under tiden görs en hämtning till efteråt.
    @discardableResult
    func checkForNewPosts() async -> UIBackgroundFetchResult {
        guard !DemoMode.isOn else { return .noData }
        if isChecking {
            checkAgain = true
            return .noData
        }
        isChecking = true
        defer { isChecking = false }
        var result = UIBackgroundFetchResult.noData
        repeat {
            checkAgain = false
            switch await fetchChanges() {
            case .newData: result = .newData
            case .failed where result == .noData: result = .failed
            default: break
            }
        } while checkAgain
        return result
    }

    private func fetchChanges() async -> UIBackgroundFetchResult {
        var posts: [FriendPostAlerts.Post] = []
        let changes: DatabaseChanges
        do {
            changes = try await changedZones()
        } catch {
            store.note("FEL: Kunde inte se vad vännerna ändrat. \(Self.describe(error))")
            return .failed
        }
        for zoneID in changes.deleted { forgetZone(zoneID) }
        var allZonesRead = true
        for zoneID in changes.modified {
            do {
                posts += try await newPosts(in: zoneID)
            } catch let error as CKError where error.code == .zoneNotFound || error.code == .userDeletedZone {
                forgetZone(zoneID)
            } catch {
                allZonesRead = false
                store.note("FEL: Kunde inte läsa nya bilder från \(zoneID.ownerName). \(Self.describe(error))")
            }
        }
        // Gick någon zon inte att läsa sparas inte databasens markör, så att
        // samma zoner listas igen nästa gång och ingen bild missas.
        if allZonesRead { saveDatabaseToken(changes.token) }

        let now = Date()
        let armedAt = defaults.object(forKey: Key.armedAt) as? Date ?? now
        let alerts = FriendPostAlerts.alerts(for: posts, seen: Set(loadSeen().keys), armedAt: armedAt, now: now)
        markSeen(posts.map { (id: $0.id, takenAt: $0.takenAt) })
        rememberNames(posts.map { (friend: $0.friend, name: $0.name) })

        let changed = !changes.modified.isEmpty || !changes.deleted.isEmpty
        if changed { store.markFeedStale() }
        if UIApplication.shared.applicationState == .active {
            // Appen syns: visa bilderna i flödet i stället för en notis.
            if changed { await store.refreshFeedIfReady() }
        } else if !alerts.isEmpty {
            await post(alerts, now: now)
        }
        return changed ? .newData : .noData
    }

    private struct DatabaseChanges {
        var modified: [CKRecordZone.ID] = []
        var deleted: [CKRecordZone.ID] = []
        var token: CKServerChangeToken?
    }

    /// Vännernas zoner som ändrats sedan förra gången.
    private func changedZones() async throws -> DatabaseChanges {
        var result = DatabaseChanges()
        var token = defaults.data(forKey: Key.databaseToken).flatMap(Self.token(from:))
        var restarted = false
        var moreComing = true
        while moreComing {
            do {
                let changes = try await sharedDB.databaseChanges(since: token)
                for zoneID in changes.modifications.map(\.zoneID) where !result.modified.contains(zoneID) {
                    result.modified.append(zoneID)
                }
                result.deleted += changes.deletions.map(\.zoneID)
                token = changes.changeToken
                moreComing = changes.moreComing
            } catch let error as CKError where error.code == .changeTokenExpired && !restarted {
                // Markören är för gammal. Lista alla zoner från början.
                restarted = true
                token = nil
                result = DatabaseChanges()
            }
        }
        result.token = token
        return result
    }

    /// Fälten som behövs för notisen. Bilderna laddas inte ner.
    private static let alertKeys: [CKRecord.FieldKey] = [PostField.takenAt, PostField.authorName]

    /// Inlägg som lagts till i en väns zon sedan förra gången.
    private func newPosts(in zoneID: CKRecordZone.ID) async throws -> [FriendPostAlerts.Post] {
        var tokens = defaults.dictionary(forKey: Key.zoneTokens) as? [String: Data] ?? [:]
        let key = Self.key(for: zoneID)
        var token = tokens[key].flatMap(Self.token(from:))
        var posts: [FriendPostAlerts.Post] = []
        var restarted = false
        var moreComing = true
        while moreComing {
            do {
                let changes = try await sharedDB.recordZoneChanges(inZoneWith: zoneID, since: token, desiredKeys: Self.alertKeys)
                for case .success(let modification) in changes.modificationResultsByID.values {
                    let record = modification.record
                    guard record.recordType == PostField.recordType else { continue }
                    posts.append(FriendPostAlerts.Post(
                        id: record.recordID.recordName,
                        friend: zoneID.ownerName,
                        name: record.encryptedValues[PostField.authorName] as? String,
                        takenAt: record[PostField.takenAt] as? Date ?? record.creationDate ?? .distantPast,
                        uploadedAt: record.creationDate
                    ))
                }
                token = changes.changeToken
                moreComing = changes.moreComing
            } catch let error as CKError where error.code == .changeTokenExpired && !restarted {
                restarted = true
                token = nil
                posts = []
            }
        }
        tokens[key] = token.flatMap(Self.data(from:))
        defaults.set(tokens, forKey: Key.zoneTokens)
        return posts
    }

    // MARK: - Notisen

    private func post(_ alerts: [FriendPostAlerts.Post], now: Date) async {
        guard defaults.object(forKey: Self.enabledKey) as? Bool ?? true else { return }
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        guard [.authorized, .provisional, .ephemeral].contains(settings.authorizationStatus) else {
            store.note("Nya bilder från \(alerts.count) vänner, men notiser är avstängda")
            return
        }
        let known = defaults.dictionary(forKey: Key.names) as? [String: String] ?? [:]
        let lastOwnPost = defaults.object(forKey: Key.lastOwnPost) as? Date
        for alert in alerts {
            let name = FriendPostAlerts.displayName(of: alert, known: known)
            let locked = FriendPostAlerts.isLocked(takenAt: alert.takenAt, lastOwnPost: lastOwnPost, now: now)
            let content = UNMutableNotificationContent()
            content.title = FriendPostText.title(name: name)
            content.body = FriendPostText.body(locked: locked)
            content.sound = .default
            content.threadIdentifier = "sca.friendposts"
            let request = UNNotificationRequest(identifier: Self.identifierPrefix + alert.friend, content: content, trigger: nil)
            do {
                try await center.add(request)
                lastAlert = "\(name ?? "?") \(now.formatted(date: .omitted, time: .shortened))"
                store.note("Notis: \(content.title)")
            } catch {
                store.note("FEL: Notisen om en ny bild kunde inte visas. \(error.localizedDescription)")
            }
        }
    }

    /// Tar bort vännotiser som redan visats. Anropas när appen öppnas, eftersom
    /// bilderna då syns i flödet.
    func clearDelivered() async {
        guard !DemoMode.isOn else { return }
        let center = UNUserNotificationCenter.current()
        let ids = await center.deliveredNotifications()
            .map(\.request.identifier)
            .filter { $0.hasPrefix(Self.identifierPrefix) }
        if !ids.isEmpty { center.removeDeliveredNotifications(withIdentifiers: ids) }
    }

    // MARK: - Minne mellan körningar

    /// Flödet har ändrats. Vännernas inlägg där har användaren sett, eller ser
    /// låsta, så de ska inte ge någon notis.
    private func feedChanged(_ posts: [FeedPost]) {
        guard !posts.isEmpty else { return }
        let friends = posts.filter { !$0.isMine }
        markSeen(friends.map { (id: $0.id.recordName, takenAt: $0.takenAt) })
        // Ett okänt namn visas på telefonens språk och ska inte bli vännens namn.
        rememberNames(friends.map { (friend: $0.authorID, name: $0.authorName == CloudStore.unknownName ? nil : $0.authorName as String?) })
        // Avgör om notisen ska säga att bilden är låst.
        defaults.set(posts.filter(\.isMine).map(\.takenAt).max(), forKey: Key.lastOwnPost)
    }

    private func loadSeen() -> [String: Date] {
        defaults.dictionary(forKey: Key.seen) as? [String: Date] ?? [:]
    }

    private func markSeen(_ items: [(id: String, takenAt: Date)]) {
        let seen = loadSeen()
        var updated = seen
        for item in items { updated[item.id] = item.takenAt }
        updated = FriendPostAlerts.pruned(updated, now: Date())
        if updated != seen { defaults.set(updated, forKey: Key.seen) }
    }

    private func rememberNames(_ items: [(friend: String, name: String?)]) {
        let known = defaults.dictionary(forKey: Key.names) as? [String: String] ?? [:]
        var updated = known
        for item in items {
            if let name = FriendPostAlerts.usableName(item.name) { updated[item.friend] = name }
        }
        if updated != known { defaults.set(updated, forKey: Key.names) }
    }

    private func forgetZone(_ zoneID: CKRecordZone.ID) {
        var tokens = defaults.dictionary(forKey: Key.zoneTokens) as? [String: Data] ?? [:]
        guard tokens.removeValue(forKey: Self.key(for: zoneID)) != nil else { return }
        defaults.set(tokens, forKey: Key.zoneTokens)
    }

    private func saveDatabaseToken(_ token: CKServerChangeToken?) {
        defaults.set(token.flatMap(Self.data(from:)), forKey: Key.databaseToken)
    }

    nonisolated private static func key(for zoneID: CKRecordZone.ID) -> String {
        "\(zoneID.ownerName)/\(zoneID.zoneName)"
    }

    nonisolated private static func data(from token: CKServerChangeToken) -> Data? {
        try? NSKeyedArchiver.archivedData(withRootObject: token, requiringSecureCoding: true)
    }

    nonisolated private static func token(from data: Data) -> CKServerChangeToken? {
        try? NSKeyedUnarchiver.unarchivedObject(ofClass: CKServerChangeToken.self, from: data)
    }

    nonisolated private static func describe(_ error: Error) -> String {
        if let ckError = error as? CKError {
            return "CKError \(ckError.code.rawValue): \(ckError.localizedDescription)"
        }
        return error.localizedDescription
    }
}
