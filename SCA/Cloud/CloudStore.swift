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
        note("Tar emot inbjudan från \(metadata.share.owner.userIdentity.nameComponents?.formatted() ?? "okänd")")
        do {
            let acceptingContainer = CKContainer(identifier: metadata.containerIdentifier)
            _ = try await acceptingContainer.accept(metadata)
            note("Inbjudan accepterad")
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

    func refreshFeed() async {
        guard !isRefreshing, !DemoMode.isOn else { return }
        isRefreshing = true
        defer { isRefreshing = false }

        var collected: [FeedPost] = []
        var likes: [String: [FeedPost.Like]] = [:]
        func add(_ zone: ZoneContents) {
            collected += zone.posts
            for (postID, like) in zone.likes { likes[postID, default: []].append(like) }
        }
        do {
            try await ensureOwnZone()
            add(try await fetchZone(in: privateDB, zoneID: ownZoneID, isMine: true))
        } catch {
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
                    report(error, "Kunde inte hämta zon från \(zone.zoneID.ownerName)")
                }
            }
        } catch {
            report(error, "Kunde inte lista vänners zoner")
        }

        for index in collected.indices {
            collected[index].likes = likes[collected[index].id.recordName] ?? []
        }
        posts = collected.sorted { $0.takenAt > $1.takenAt }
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

    /// Hämtar alla poster i en zon med zonändrings-API:t. Det kräver inga
    /// sökindex i CloudKit-schemat, till skillnad från CKQuery.
    private struct ZoneContents {
        var posts: [FeedPost] = []
        var likes: [(postID: String, like: FeedPost.Like)] = []
    }

    private func fetchZone(in database: CKDatabase, zoneID: CKRecordZone.ID, isMine: Bool) async throws -> ZoneContents {
        var result = ZoneContents()
        var token: CKServerChangeToken?
        var moreComing = true
        while moreComing {
            let changes = try await database.recordZoneChanges(inZoneWith: zoneID, since: token)
            for (_, modification) in changes.modificationResultsByID {
                guard case .success(let mod) = modification else { continue }
                let record = mod.record
                switch record.recordType {
                case PostField.recordType:
                    result.posts.append(Self.decode(record, isMine: isMine))
                case LikeField.recordType:
                    guard let postID = record[LikeField.postID] as? String else { continue }
                    let name = record.encryptedValues[LikeField.likerName] as? String ?? "Okänd"
                    result.likes.append((postID, FeedPost.Like(name: name, isMine: isMine)))
                default:
                    continue
                }
            }
            token = changes.changeToken
            moreComing = changes.moreComing
        }
        return result
    }

    private static func decode(_ record: CKRecord, isMine: Bool) -> FeedPost {
        let takenAt = record[PostField.takenAt] as? Date ?? record.creationDate ?? .distantPast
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
            backImage: back,
            frontImage: front,
            encryption: check
        )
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
        let detail: String
        if let ckError = error as? CKError {
            detail = "CKError \(ckError.code.rawValue): \(ckError.localizedDescription)"
        } else {
            detail = error.localizedDescription
        }
        note("FEL: \(context). \(detail)")
        errorMessage = "\(context). \(Self.friendlyText(for: error))"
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
