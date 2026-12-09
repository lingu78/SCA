import BackgroundTasks
import CloudKit
import CryptoKit
import SwiftUI
import UIKit

/// All kommunikation med CloudKit.
///
/// Modell: varje användare har en egen zon (`SCAPosts`) i sin privata databas
/// med sina inlägg. Hela zonen delas med vännerna via en zon-delning (CKShare).
/// Vänners zoner syns i den delade databasen efter att inbjudan accepterats.
@MainActor
final class CloudStore: ObservableObject {
    static let shared = CloudStore()

    @Published private(set) var accountStatus: CKAccountStatus = .couldNotDetermine
    @Published private(set) var posts: [FeedPost] = []
    @Published private(set) var isRefreshing = false
    @Published private(set) var friendZoneCount = 0
    @Published var errorMessage: String?
    @Published private(set) var log: [LogLine] = []
    /// När nästa egna inlägg eller gillning går ut och ska raderas ur iCloud.
    @Published private(set) var nextCleanup: Date?

    /// När nästa inlägg i flödet går ut och ska försvinna från skärmen.
    var nextExpiry: Date? { posts.map(\.expiresAt).min() }

    /// Inlägg som raderats under den här körningen. En hämtning som startade
    /// före raderingen ska inte kunna lägga tillbaka dem.
    private var deletedPostIDs: Set<CKRecord.ID> = []
    private var lastRefresh: Date?

    struct LogLine: Identifiable {
        let id = UUID()
        let date = Date()
        let text: String
    }

    let container: CKContainer
    private var privateDB: CKDatabase { container.privateCloudDatabase }
    private var sharedDB: CKDatabase { container.sharedCloudDatabase }
    private let ownZoneID = CKRecordZone.ID(zoneName: AppConfig.postsZoneName, ownerName: CKCurrentUserDefaultName)
    private let sharingDelegate = SharingDelegate()

    @AppStorage("displayName") private var displayName = ""
    @AppStorage("ownZoneCreated") private var ownZoneCreated = false

    private init() {
        container = CKContainer(identifier: AppConfig.cloudKitContainer)
        note("Container: \(container.containerIdentifier ?? "?")")
    }

    // MARK: - Konto

    func refreshAccountStatus() async {
        if DemoMode.isOn {
            accountStatus = .available
            if posts.isEmpty { posts = DemoMode.posts() }
            return
        }
        do {
            accountStatus = try await container.accountStatus()
            note("iCloud-status: \(accountStatus.swedishDescription)")
        } catch {
            report(error, "Kunde inte läsa iCloud-status")
        }
    }

    // MARK: - Egen zon och delning

    private func ensureOwnZone() async throws {
        if ownZoneCreated { return }
        let zone = CKRecordZone(zoneID: ownZoneID)
        let (saved, _) = try await privateDB.modifyRecordZones(saving: [zone], deleting: [])
        _ = try saved[ownZoneID]?.get()
        ownZoneCreated = true
        note("Skapade egen zon \(ownZoneID.zoneName)")
    }

    /// Hämtar zonens delning, eller skapar den om den inte finns.
    private func fetchOrCreateShare() async throws -> CKShare {
        try await ensureOwnZone()
        let shareID = CKRecord.ID(recordName: CKRecordNameZoneWideShare, zoneID: ownZoneID)
        do {
            if let existing = try await privateDB.record(for: shareID) as? CKShare {
                note("Hittade befintlig delning med \(existing.participants.count) deltagare")
                return existing
            }
        } catch let error as CKError where error.code == .unknownItem {
            // Ingen delning än. Skapa en nedan.
        }

        let share = CKShare(recordZoneID: ownZoneID)
        let name = displayName.isEmpty ? "Min" : "\(displayName)s"
        share[CKShare.SystemFieldKey.title] = "\(name) dagliga bilder"
        // Bara inbjudna personer kommer åt zonen, inte vem som helst med länken.
        share.publicPermission = .none
        let (saved, _) = try await privateDB.modifyRecords(saving: [share], deleting: [])
        guard let result = saved[share.recordID], let savedShare = try result.get() as? CKShare else {
            throw CKError(.internalError)
        }
        note("Skapade ny delning")
        return savedShare
    }

    /// Visar Apples inbjudningsvy, där du bjuder in vänner via Meddelanden m.m.
    func presentInviteSheet() async {
        do {
            let share = try await fetchOrCreateShare()
            let controller = UICloudSharingController(share: share, container: container)
            controller.availablePermissions = [.allowPrivate, .allowReadOnly]
            controller.delegate = sharingDelegate
            sharingDelegate.title = share[CKShare.SystemFieldKey.title] as? String
            sharingDelegate.onEvent = { [weak self] text in self?.note(text) }
            UIApplication.shared.topViewController?.present(controller, animated: true)
        } catch {
            report(error, "Kunde inte öppna inbjudan")
        }
    }

    /// Anropas när en vän trycker på din inbjudningslänk.
    func accept(_ metadata: CKShare.Metadata) async {
        let owner = metadata.share.owner.userIdentity.nameComponents
        note("Tar emot inbjudan från \(owner?.formatted() ?? "okänd")")
        do {
            let acceptingContainer = CKContainer(identifier: metadata.containerIdentifier)
            _ = try await acceptingContainer.accept(metadata)
            note("Inbjudan accepterad")
            // En delning gäller bara åt ett håll: vännen ser inte dina bilder
            // och poäng förrän du bjuder in tillbaka. Startsidan föreslår det.
            if metadata.participantRole != .owner {
                let name = owner?.givenName ?? owner?.formatted() ?? ""
                UserDefaults.standard.set(name.isEmpty ? "din vän" : name, forKey: AppConfig.inviteBackKey)
            }
            await refreshFeed()
        } catch {
            report(error, "Kunde inte acceptera inbjudan")
        }
    }

    // MARK: - Ladda upp

    /// Laddar upp ett inlägg. `back` och `front` ska redan vara rensade från metadata.
    func upload(back: Data, front: Data, caption: String, takenAt: Date) async throws {
        try await ensureOwnZone()

        let key = PostCrypto.newKey()
        let tempDir = FileManager.default.temporaryDirectory
        let backURL = tempDir.appendingPathComponent(UUID().uuidString)
        let frontURL = tempDir.appendingPathComponent(UUID().uuidString)
        defer {
            try? FileManager.default.removeItem(at: backURL)
            try? FileManager.default.removeItem(at: frontURL)
        }
        try PostCrypto.seal(back, key: key).write(to: backURL)
        try PostCrypto.seal(front, key: key).write(to: frontURL)

        let recordID = CKRecord.ID(recordName: UUID().uuidString, zoneID: ownZoneID)
        let record = CKRecord(recordType: PostField.recordType, recordID: recordID)
        record[PostField.day] = Self.dayString(takenAt)
        record[PostField.takenAt] = takenAt
        record[PostField.cryptoVersion] = PostCrypto.version
        record[PostField.backImage] = CKAsset(fileURL: backURL)
        record[PostField.frontImage] = CKAsset(fileURL: frontURL)
        record.encryptedValues[PostField.imageKey] = PostCrypto.keyData(key)
        record.encryptedValues[PostField.authorName] = displayName.isEmpty ? "Okänd" : displayName
        let trimmed = caption.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            record.encryptedValues[PostField.caption] = trimmed
        }

        let (saved, _) = try await privateDB.modifyRecords(saving: [record], deleting: [])
        _ = try saved[recordID]?.get()
        note("Laddade upp inlägg (\(back.count / 1024) + \(front.count / 1024) KB)")
        await refreshFeed()
    }

    // MARK: - Hämta flödet

    /// Körs när appen kommer tillbaka till skärmen. Tar bort det som gått ut
    /// och hämtar om flödet, så att bilder som vänner raderat försvinner.
    /// Högst var femte minut, eftersom hämtningen laddar ner alla bilder.
    /// Första hämtningen görs av flödet självt.
    func refreshFeedIfReady() async {
        guard accountStatus == .available, !displayName.isEmpty else { return }
        pruneExpired()
        if let lastRefresh, Date().timeIntervalSince(lastRefresh) < 5 * 60 { return }
        await refreshFeed()
    }

    func refreshFeed() async {
        guard !isRefreshing, !DemoMode.isOn else { return }
        isRefreshing = true

        var collected: [FeedPost] = []
        var likes: [String: [FeedPost.Like]] = [:]
        var knownPosts: [String: Date] = [:]
        var allZonesFetched = true
        var own: ZoneContents?
        func add(_ zone: ZoneContents) {
            collected += zone.posts
            for (postID, like) in zone.likes { likes[postID, default: []].append(like) }
            knownPosts.merge(zone.postTimes) { first, _ in first }
        }
        do {
            try await ensureOwnZone()
            let contents = try await fetchZone(in: privateDB, zoneID: ownZoneID, isMine: true)
            add(contents)
            own = contents
        } catch {
            allZonesFetched = false
            report(error, "Kunde inte hämta egna inlägg")
        }

        do {
            let zones = try await sharedDB.allRecordZones()
            friendZoneCount = zones.count
            note("Delade zoner från vänner: \(zones.count)")
            for zone in zones {
                do {
                    add(try await fetchZone(in: sharedDB, zoneID: zone.zoneID, isMine: false))
                } catch {
                    allZonesFetched = false
                    report(error, "Kunde inte hämta zon från \(zone.zoneID.ownerName)")
                }
            }
        } catch {
            allZonesFetched = false
            report(error, "Kunde inte lista vänners zoner")
        }

        let now = Date()
        for index in collected.indices {
            collected[index].likes = likes[collected[index].id.recordName] ?? []
        }
        posts = collected
            .filter { !deletedPostIDs.contains($0.id) && !$0.isExpired(at: now) }
            .sorted { $0.takenAt > $1.takenAt }
        isRefreshing = false
        lastRefresh = now

        // Radera det egna som gått ut. Körs efter att flödet visats, så att
        // dra-för-att-uppdatera inte väntar på det.
        guard let own else { return }
        let plan = ExpiryCleanup.plan(
            ownPosts: own.ownPosts,
            ownLikes: own.ownLikes,
            knownPosts: knownPosts,
            knownPostsComplete: allZonesFetched,
            now: now
        )
        nextCleanup = plan.nextExpiry
        Task { await performCleanup(plan) }
    }

    // MARK: - Gilla

    /// Gillar eller tar bort gillningen. Uppdaterar flödet direkt och backar
    /// om CloudKit säger nej.
    func toggleLike(_ post: FeedPost) async {
        guard let index = posts.firstIndex(where: { $0.id == post.id }) else { return }
        let wasLiked = posts[index].likedByMe
        let me = FeedPost.Like(name: displayName.isEmpty ? "Du" : displayName, isMine: true)
        if wasLiked {
            posts[index].likes.removeAll { $0.isMine }
        } else {
            posts[index].likes.append(me)
        }
        if DemoMode.isOn { return }

        let postID = post.id.recordName
        let recordID = CKRecord.ID(recordName: LikeField.recordName(forPost: postID), zoneID: ownZoneID)
        do {
            try await ensureOwnZone()
            if wasLiked {
                _ = try await privateDB.modifyRecords(saving: [], deleting: [recordID])
            } else {
                let record = CKRecord(recordType: LikeField.recordType, recordID: recordID)
                record[LikeField.postID] = postID
                record[LikeField.createdAt] = Date()
                record.encryptedValues[LikeField.likerName] = me.name
                let (saved, _) = try await privateDB.modifyRecords(saving: [record], deleting: [], savePolicy: .allKeys)
                _ = try saved[recordID]?.get()
            }
        } catch {
            if let again = posts.firstIndex(where: { $0.id == post.id }) {
                if wasLiked { posts[again].likes.append(me) } else { posts[again].likes.removeAll { $0.isMine } }
            }
            report(error, "Kunde inte spara gillningen")
        }
    }

    private struct ZoneContents {
        /// Inlägg som fortfarande syns, med dekrypterade bilder.
        var posts: [FeedPost] = []
        /// Tagningstiden för alla inlägg i zonen, även utgångna, per recordName.
        var postTimes: [String: Date] = [:]
        var likes: [(postID: String, like: FeedPost.Like)] = []
        /// Bara i den egna zonen: underlag för att radera det som gått ut.
        var ownPosts: [ExpiryCleanup.OwnPost] = []
        var ownLikes: [ExpiryCleanup.OwnLike] = []
    }

    private func fetchZone(in database: CKDatabase, zoneID: CKRecordZone.ID, isMine: Bool) async throws -> ZoneContents {
        var result = ZoneContents()
        let now = Date()
        for record in try await allRecords(in: database, zoneID: zoneID) {
            switch record.recordType {
            case PostField.recordType:
                let takenAt = Self.takenAt(of: record)
                result.postTimes[record.recordID.recordName] = takenAt
                if isMine {
                    result.ownPosts.append(.init(id: record.recordID, takenAt: takenAt))
                }
                if PostLifetime.isExpired(takenAt, now: now) {
                    // Gått ut men inte raderat än (ägarens app har inte kört).
                    // Dekrypteras aldrig, och de nedladdade filerna tas bort direkt.
                    Self.removeFiles(Self.downloadedFiles(of: record))
                } else {
                    result.posts.append(Self.decode(record, takenAt: takenAt, isMine: isMine))
                }
            case LikeField.recordType:
                guard let postID = record[LikeField.postID] as? String else { continue }
                let name = record.encryptedValues[LikeField.likerName] as? String ?? "Okänd"
                result.likes.append((postID, FeedPost.Like(name: name, isMine: isMine)))
                if isMine {
                    result.ownLikes.append(Self.ownLike(record, postID: postID, now: now))
                }
            default:
                continue
            }
        }
        return result
    }

    /// Hämtar alla poster i en zon med zonändrings-API:t. Det kräver inga
    /// sökindex i CloudKit-schemat, till skillnad från CKQuery. Med
    /// `desiredKeys` hämtas bara de fälten, och inga bilder laddas ner.
    private func allRecords(
        in database: CKDatabase,
        zoneID: CKRecordZone.ID,
        desiredKeys: [CKRecord.FieldKey]? = nil
    ) async throws -> [CKRecord] {
        var records: [CKRecord] = []
        var token: CKServerChangeToken?
        var moreComing = true
        while moreComing {
            let changes = try await database.recordZoneChanges(inZoneWith: zoneID, since: token, desiredKeys: desiredKeys)
            for (_, modification) in changes.modificationResultsByID {
                if case .success(let mod) = modification { records.append(mod.record) }
            }
            token = changes.changeToken
            moreComing = changes.moreComing
        }
        return records
    }

    private static func takenAt(of record: CKRecord) -> Date {
        record[PostField.takenAt] as? Date ?? record.creationDate ?? .distantPast
    }

    private static func ownLike(_ record: CKRecord, postID: String, now: Date) -> ExpiryCleanup.OwnLike {
        let createdAt = record[LikeField.createdAt] as? Date ?? record.creationDate ?? now
        return ExpiryCleanup.OwnLike(id: record.recordID, postID: postID, createdAt: createdAt)
    }

    private static func decode(_ record: CKRecord, takenAt: Date, isMine: Bool) -> FeedPost {
        let author = record.encryptedValues[PostField.authorName] as? String
        let caption = record.encryptedValues[PostField.caption] as? String

        var back: UIImage?
        var front: UIImage?
        var check = FeedPost.EncryptionCheck.ok
        do {
            guard let keyData = record.encryptedValues[PostField.imageKey] as? Data else {
                throw DecodeError("Nyckeln i encryptedValues kunde inte läsas")
            }
            let key = try PostCrypto.key(from: keyData)
            back = try decryptImage(record[PostField.backImage] as? CKAsset, key: key, label: "bakre")
            front = try decryptImage(record[PostField.frontImage] as? CKAsset, key: key, label: "främre")
        } catch {
            check = .failed(error.localizedDescription)
        }
        if author == nil, case .ok = check {
            check = .failed("Namnet i encryptedValues kunde inte läsas")
        }

        return FeedPost(
            id: record.recordID,
            isMine: isMine,
            authorName: author ?? "Okänd",
            caption: caption,
            takenAt: takenAt,
            uploadedAt: record.creationDate,
            backImage: back,
            frontImage: front,
            encryption: check,
            downloadedFiles: downloadedFiles(of: record)
        )
    }

    /// Filerna som CloudKit laddat ner till telefonen för inläggets bilder.
    /// De är krypterade med inläggets nyckel.
    private static func downloadedFiles(of record: CKRecord) -> [URL] {
        [PostField.backImage, PostField.frontImage].compactMap { (record[$0] as? CKAsset)?.fileURL }
    }

    private static func removeFiles(_ urls: [URL]) {
        for url in urls { try? FileManager.default.removeItem(at: url) }
    }

    private static func decryptImage(_ asset: CKAsset?, key: SymmetricKey, label: String) throws -> UIImage {
        guard let url = asset?.fileURL else { throw DecodeError("Den \(label) bilden saknas") }
        let sealed = try Data(contentsOf: url)
        let plain = try PostCrypto.open(sealed, key: key)
        guard let image = UIImage(data: plain) else { throw DecodeError("Den \(label) bilden är trasig") }
        return image
    }

    struct DecodeError: LocalizedError {
        let errorDescription: String?
        init(_ text: String) { errorDescription = text }
    }

    // MARK: - Radera

    /// Raderar ett eget inlägg för alla: posten med båda bilderna och din
    /// egen gillning av det. Vännernas gillningar ligger i deras zoner och
    /// raderas av deras appar. De syns inte under tiden, eftersom inlägget
    /// de pekar på är borta.
    func delete(_ post: FeedPost) async {
        guard post.isMine, let index = posts.firstIndex(where: { $0.id == post.id }) else { return }
        deletedPostIDs.insert(post.id)
        let removed = withAnimation(.spring(duration: 0.4)) { posts.remove(at: index) }
        guard !DemoMode.isOn else { return }
        do {
            try await deleteOwnRecords([post.id, likeID(forPost: post.id.recordName)])
            Self.removeFiles(removed.downloadedFiles)
            note("Raderade inlägget från \(post.takenAt.formatted(date: .abbreviated, time: .shortened))")
        } catch {
            deletedPostIDs.remove(post.id)
            withAnimation(.spring(duration: 0.4)) {
                posts.append(removed)
                posts.sort { $0.takenAt > $1.takenAt }
            }
            report(error, "Kunde inte radera bilden")
        }
    }

    /// Tar bort inlägg som hunnit bli 24 timmar gamla medan appen varit
    /// öppen. Dina egna, och dina gillningar av dem som gått ut, raderas
    /// också ur iCloud.
    func pruneExpired(now: Date = .now) {
        let expired = posts.filter { $0.isExpired(at: now) }
        guard !expired.isEmpty else { return }
        let ids = Set(expired.map(\.id))
        withAnimation(.easeOut(duration: 0.4)) { posts.removeAll { ids.contains($0.id) } }
        for post in expired { Self.removeFiles(post.downloadedFiles) }
        note("\(expired.count) inlägg blev 24 timmar gamla och försvann ur flödet")
        guard !DemoMode.isOn else { return }
        let plan = ExpiryCleanup(
            postIDs: expired.filter(\.isMine).map(\.id),
            likeIDs: expired.filter(\.likedByMe).map { likeID(forPost: $0.id.recordName) }
        )
        Task { await performCleanup(plan) }
    }

    /// Raderar utgångna egna inlägg och gillningar ur iCloud. Går det inte
    /// görs ett nytt försök nästa gång flödet hämtas.
    private func performCleanup(_ plan: ExpiryCleanup) async {
        guard !plan.isEmpty, !DemoMode.isOn else { return }
        do {
            try await deleteOwnRecords(plan.postIDs + plan.likeIDs)
            note("Raderade \(plan.postIDs.count) inlägg och \(plan.likeIDs.count) gillningar som gått ut")
        } catch {
            note("FEL: Kunde inte radera det som gått ut. \(Self.describe(error))")
        }
    }

    /// Raderar poster i den egna zonen. En post som redan är borta räknas
    /// som raderad.
    private func deleteOwnRecords(_ ids: [CKRecord.ID]) async throws {
        // CloudKit tar högst 400 poster per anrop.
        for start in stride(from: 0, to: ids.count, by: 300) {
            let chunk = Array(ids[start..<min(start + 300, ids.count)])
            do {
                let (_, results) = try await privateDB.modifyRecords(saving: [], deleting: chunk, atomically: false)
                for (_, result) in results {
                    if case .failure(let error) = result, !Self.isAlreadyGone(error) { throw error }
                }
            } catch let error as CKError where error.code == .partialFailure {
                let failures = (error.partialErrorsByItemID ?? [:]).values.filter { !Self.isAlreadyGone($0) }
                if let first = failures.first { throw first }
            }
        }
    }

    private static func isAlreadyGone(_ error: Error) -> Bool {
        (error as? CKError)?.code == .unknownItem
    }

    private func likeID(forPost postID: String) -> CKRecord.ID {
        CKRecord.ID(recordName: LikeField.recordName(forPost: postID), zoneID: ownZoneID)
    }

    // MARK: - Radera i bakgrunden

    /// Bakgrundskörningens namn. Samma värde finns i Info.plist under
    /// `BGTaskSchedulerPermittedIdentifiers`.
    nonisolated static let cleanupTaskID = (Bundle.main.bundleIdentifier ?? "se.linusdolk.sca") + ".cleanup"

    /// Ber iOS att väcka appen när nästa egna inlägg går ut, så att det
    /// raderas ur iCloud även om ingen öppnar appen. iOS väljer själv exakt
    /// när, oftast inom några timmar. I simulatorn händer det aldrig.
    func scheduleBackgroundCleanup() {
        // Inget känt att radera: låt en tidigare bokning ligga kvar, om
        // hämtningen den här gången misslyckades.
        guard !DemoMode.isOn, let date = nextCleanup else { return }
        let request = BGAppRefreshTaskRequest(identifier: Self.cleanupTaskID)
        let earliest = max(date, Date().addingTimeInterval(60))
        request.earliestBeginDate = earliest
        do {
            try BGTaskScheduler.shared.submit(request)
            note("Radering i bakgrunden bokad tidigast \(earliest.formatted(date: .abbreviated, time: .shortened))")
        } catch {
            note("Kunde inte boka radering i bakgrunden: \(error.localizedDescription)")
        }
    }

    /// Körs när iOS väcker appen i bakgrunden. Läser bara tider och id:n ur
    /// den egna zonen, utan bilder, och raderar det som gått ut.
    func runBackgroundCleanup() async {
        guard !DemoMode.isOn, ownZoneCreated else { return }
        note("Radering i bakgrunden startar")
        do {
            let now = Date()
            let records = try await allRecords(
                in: privateDB,
                zoneID: ownZoneID,
                desiredKeys: [PostField.takenAt, LikeField.postID, LikeField.createdAt]
            )
            var ownPosts: [ExpiryCleanup.OwnPost] = []
            var ownLikes: [ExpiryCleanup.OwnLike] = []
            for record in records {
                switch record.recordType {
                case PostField.recordType:
                    ownPosts.append(.init(id: record.recordID, takenAt: Self.takenAt(of: record)))
                case LikeField.recordType:
                    guard let postID = record[LikeField.postID] as? String else { continue }
                    ownLikes.append(Self.ownLike(record, postID: postID, now: now))
                default:
                    continue
                }
            }
            var knownPosts: [String: Date] = [:]
            for post in ownPosts { knownPosts[post.id.recordName] = post.takenAt }
            // Vännernas inlägg hämtas inte här, så en gillning av ett av dem
            // raderas först när gillningen själv är 24 timmar gammal.
            let plan = ExpiryCleanup.plan(
                ownPosts: ownPosts,
                ownLikes: ownLikes,
                knownPosts: knownPosts,
                knownPostsComplete: false,
                now: now
            )
            nextCleanup = plan.nextExpiry
            try await deleteOwnRecords(plan.postIDs + plan.likeIDs)
            if !plan.isEmpty {
                note("Raderade \(plan.postIDs.count) inlägg och \(plan.likeIDs.count) gillningar i bakgrunden")
            }
        } catch {
            note("FEL: Radering i bakgrunden misslyckades. \(Self.describe(error))")
        }
        scheduleBackgroundCleanup()
    }

    // MARK: - Schema för Production

    /// Startas appen med argumentet `-SCASeedSchema` laddas ett testinlägg upp
    /// och en delning skapas. Det skapar alla posttyper och fält i CloudKits
    /// Development-miljö, så att schemat sedan kan skickas till Production.
    /// Används från simulatorn: `xcrun simctl launch --console booted <bundle-id> -SCASeedSchema`.
    func seedSchemaIfRequested() async {
        guard ProcessInfo.processInfo.arguments.contains("-SCASeedSchema") else { return }
        print("[SCA] SCHEMA SEED START")
        await refreshAccountStatus()
        guard accountStatus == .available else {
            print("[SCA] SCHEMA SEED FAILED: iCloud \(accountStatus.swedishDescription)")
            return
        }
        if displayName.isEmpty { displayName = "Schematest" }
        let back = ImageSanitizer.testImage(label: "Schema bak", size: CGSize(width: 600, height: 800), hue: 0.1)
        let front = ImageSanitizer.testImage(label: "Schema fram", size: CGSize(width: 300, height: 400), hue: 0.6)
        guard
            let backData = ImageSanitizer.cleanJPEG(from: back, maxDimension: 800, quality: 0.7),
            let frontData = ImageSanitizer.cleanJPEG(from: front, maxDimension: 400, quality: 0.7)
        else {
            print("[SCA] SCHEMA SEED FAILED: testbild")
            return
        }
        do {
            try await upload(back: backData, front: frontData, caption: "Schematest", takenAt: Date())
            if let post = posts.first(where: { $0.isMine && !$0.likedByMe }) {
                await toggleLike(post)
            }
            _ = try await fetchOrCreateShare()
            print("[SCA] SCHEMA SEED DONE")
        } catch {
            print("[SCA] SCHEMA SEED FAILED: \(error)")
        }
    }

    // MARK: - Hjälp

    static func dayString(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }

    func note(_ text: String) {
        log.append(LogLine(text: text))
        if log.count > 200 { log.removeFirst(log.count - 200) }
        print("[SCA] \(text)")
    }

    private func report(_ error: Error, _ context: String) {
        note("FEL: \(context). \(Self.describe(error))")
        errorMessage = "\(context). \(Self.friendlyText(for: error))"
    }

    private static func describe(_ error: Error) -> String {
        if let ckError = error as? CKError {
            return "CKError \(ckError.code.rawValue): \(ckError.localizedDescription)"
        }
        return error.localizedDescription
    }

    /// Kort förklaring på svenska. Den tekniska detaljen finns i diagnostikens logg.
    private static func friendlyText(for error: Error) -> String {
        guard let ckError = error as? CKError else {
            return "Detaljer finns under Diagnostik."
        }
        switch ckError.code {
        case .notAuthenticated:
            return "Du är inte inloggad i iCloud."
        case .networkUnavailable, .networkFailure, .serviceUnavailable, .requestRateLimited, .zoneBusy:
            return "iCloud svarar inte just nu. Försök igen om en stund."
        case .quotaExceeded:
            return "Ditt iCloud-utrymme är fullt."
        case .participantMayNeedVerification:
            return "Du behöver bekräfta ditt konto i iCloud först."
        default:
            return "Detaljer finns under Diagnostik."
        }
    }
}

// MARK: - Inbjudningsvyns delegat

final class SharingDelegate: NSObject, UICloudSharingControllerDelegate {
    var title: String?
    var onEvent: (@MainActor (String) -> Void)?

    func itemTitle(for csc: UICloudSharingController) -> String? {
        title ?? "Dagliga bilder"
    }

    func cloudSharingController(_ csc: UICloudSharingController, failedToSaveShareWithError error: Error) {
        let text = "Delningen kunde inte sparas: \(error.localizedDescription)"
        Task { @MainActor in self.onEvent?(text) }
    }

    func cloudSharingControllerDidSaveShare(_ csc: UICloudSharingController) {
        Task { @MainActor in self.onEvent?("Delningen sparad") }
    }

    func cloudSharingControllerDidStopSharing(_ csc: UICloudSharingController) {
        Task { @MainActor in self.onEvent?("Delningen avslutad") }
    }
}

// MARK: - Småhjälpare

extension CKAccountStatus {
    var swedishDescription: String {
        switch self {
        case .available: return "inloggad"
        case .noAccount: return "inget iCloud-konto"
        case .restricted: return "begränsat"
        case .temporarilyUnavailable: return "tillfälligt otillgängligt"
        case .couldNotDetermine: return "okänt"
        @unknown default: return "okänt"
        }
    }
}

extension UIApplication {
    var topViewController: UIViewController? {
        let keyWindow = connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            .first(where: \.isKeyWindow)
        var top = keyWindow?.rootViewController
        while let presented = top?.presentedViewController {
            top = presented
        }
        return top
    }
}
