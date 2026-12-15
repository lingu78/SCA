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
    /// Vännerna: de som delar med dig och de du bjudit in.
    @Published private(set) var friends: [FriendLink] = []
    /// Du har nyss tackat ja till en väns inbjudan men inte delat tillbaka.
    /// Startsidan frågar då direkt om du vill dela med vännen.
    @Published var shareBackPrompt: FriendLink?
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
    /// Ingen ny hämtning före den här tiden. iCloud ber ibland appen vänta
    /// (`retryAfterSeconds`), och att fråga igen direkt förlänger bara väntan.
    private var retryAt: Date?
    /// Hämtningen som pågår. Den som vill hämta under tiden väntar på den.
    private var refreshTask: Task<Void, Never>?
    /// Deltagarna i din delning, nil tills de gått att läsa.
    private var shareParticipants: [FriendLinks.Participant]?
    /// Vännernas zoner i den delade databasen, nil tills de gått att lista.
    private var friendZones: [CKRecordZone.ID]?
    /// Vännernas namn i iCloud, per zonägare. Används när vännen inte har
    /// någon bild i flödet att ta namnet från.
    private var ownerNames: [String: String] = [:]
    /// Vännen som inbjudningsvyn öppnades för, för att bjuda in tillbaka.
    private var invitingBack: String?

    struct LogLine: Identifiable {
        let id = UUID()
        let date = Date()
        let text: String
    }

    let container: CKContainer
    private var privateDB: CKDatabase { container.privateCloudDatabase }
    private var sharedDB: CKDatabase { container.sharedCloudDatabase }
    private var publicDB: CKDatabase { container.publicCloudDatabase }
    /// Ditt eget iCloud-id, när det gått att läsa.
    private var myUserID: String?
    /// Vänner som delar tillbaka just nu, så att det inte görs två gånger samtidigt.
    private var sharingBack: Set<String> = []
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
            if friends.isEmpty {
                friends = DemoMode.friends()
                if let name = DemoMode.shareBackName {
                    shareBackPrompt = FriendLink(id: "_demo_\(name)", name: name, sharesWithMe: true, myInvite: .none)
                }
            }
            return
        }
        do {
            accountStatus = try await container.accountStatus()
            note("iCloud-status: \(accountStatus.displayText)")
        } catch {
            report(error, String(localized: "Couldn't read iCloud status"))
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
                return await updateShareLook(existing)
            }
        } catch let error as CKError where error.code == .unknownItem {
            // Ingen delning än. Skapa en nedan.
        }

        let share = CKShare(recordZoneID: ownZoneID)
        // Titeln syns i inbjudan: "Dagliga bilder från Linus", på telefonens språk.
        share[CKShare.SystemFieldKey.title] = ShareLook.title(for: displayName)
        if let icon = ShareLook.iconPNG {
            share[CKShare.SystemFieldKey.thumbnailImageData] = icon
        }
        // Bara inbjudna personer kommer åt zonen, inte vem som helst med länken.
        share.publicPermission = .none
        let (saved, _) = try await privateDB.modifyRecords(saving: [share], deleting: [])
        guard let result = saved[share.recordID], let savedShare = try result.get() as? CKShare else {
            throw CKError(.internalError)
        }
        note("Skapade ny delning")
        return savedShare
    }

    /// Ger en befintlig delning rätt titel och appikonen som bild, så att nya
    /// inbjudningar ser rätt ut. Går det inte används delningen som den är.
    private func updateShareLook(_ share: CKShare) async -> CKShare {
        let title = ShareLook.title(for: displayName)
        let icon = ShareLook.iconPNG
        let titleIsOld = (share[CKShare.SystemFieldKey.title] as? String) != title
        let iconIsMissing = icon != nil && (share[CKShare.SystemFieldKey.thumbnailImageData] as? Data) == nil
        guard titleIsOld || iconIsMissing else { return share }

        share[CKShare.SystemFieldKey.title] = title
        if let icon {
            share[CKShare.SystemFieldKey.thumbnailImageData] = icon
        }
        do {
            let (saved, _) = try await privateDB.modifyRecords(
                saving: [share], deleting: [], savePolicy: .changedKeys
            )
            if let savedShare = try saved[share.recordID]?.get() as? CKShare {
                note("Uppdaterade delningens titel och bild")
                return savedShare
            }
        } catch {
            note("Kunde inte uppdatera delningens titel och bild: \(error.localizedDescription)")
        }
        return share
    }

    /// Visar Apples inbjudningsvy, där du bjuder in vänner via Meddelanden m.m.
    /// - Parameter friend: vännen du bjuder in tillbaka, om det är det du gör.
    func presentInviteSheet(for friend: FriendLink? = nil) async {
        guard !DemoMode.isOn else { return }
        do {
            let share = try await fetchOrCreateShare()
            let controller = UICloudSharingController(share: share, container: container)
            controller.availablePermissions = [.allowPrivate, .allowReadOnly]
            controller.delegate = sharingDelegate
            invitingBack = friend?.id
            sharingDelegate.title = share[CKShare.SystemFieldKey.title] as? String
            sharingDelegate.thumbnail = ShareLook.iconPNG
            sharingDelegate.onEvent = { [weak self] text in self?.note(text) }
            sharingDelegate.onSaved = { [weak self] in
                guard let self else { return }
                if let id = self.invitingBack {
                    InvitedBack.record(id)
                    self.note("Bjöd in en vän tillbaka")
                }
                Task { await self.refreshFriends() }
            }
            UIApplication.shared.topViewController?.present(controller, animated: true)
        } catch {
            report(error, String(localized: "Couldn't open the invitation"))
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
            // En hämtning som startade innan inbjudan accepterades, t.ex. när
            // appen startades av länken, ser inte vännens zon. Hämta igen.
            await refreshFeed(fresh: true)
            // En delning gäller bara åt ett håll: vännen ser inte dina bilder
            // och poäng förrän du bjuder in tillbaka. Fråga direkt.
            if metadata.participantRole != .owner {
                let ownerID = metadata.ownerIdentity.userRecordID?.recordName
                    ?? metadata.share.owner.userIdentity.userRecordID?.recordName
                if let friend = friends.first(where: { $0.id == ownerID }) {
                    if friend.shouldInviteBack { shareBackPrompt = friend }
                } else {
                    let name = Self.shortName(owner) ?? String(localized: "your friend")
                    shareBackPrompt = FriendLink(id: ownerID ?? "owner", name: name, sharesWithMe: true, myInvite: .none)
                }
            }
        } catch {
            report(error, String(localized: "Couldn't accept the invitation"))
        }
    }

    // MARK: - Dela tillbaka utan länk

    /// Delar dina bilder med en vän som delar med dig, utan att gå via
    /// Meddelanden: vännen läggs till direkt i din delning och vännens app
    /// tackar ja av sig själv. Går det inte öppnas Apples inbjudningsvy.
    func shareBack(with friend: FriendLink) async {
        guard !DemoMode.isOn else { return }
        if await shareBackDirectly(with: friend) {
            await refreshFriends()
        } else {
            await presentInviteSheet(for: friend)
        }
    }

    /// Delar automatiskt med vänner du redan bjudit in via Meddelanden men
    /// som inte tackat ja, t.ex. för att länken aldrig öppnades.
    private func shareBackAutomatically() async {
        let friends = ShareBack.automatic(friends: friends, alreadyShared: SharedBack.all())
        guard !friends.isEmpty else { return }
        var any = false
        for friend in friends where await shareBackDirectly(with: friend) { any = true }
        if any { await refreshFriends() }
    }

    /// Lägger till vännen i din delning och lägger adressen där vännens app hittar den.
    private func shareBackDirectly(with friend: FriendLink) async -> Bool {
        guard !friend.id.hasPrefix("invite-"), !sharingBack.contains(friend.id) else { return false }
        sharingBack.insert(friend.id)
        defer { sharingBack.remove(friend.id) }
        do {
            var share = try await fetchOrCreateShare()
            let friendRecordID = CKRecord.ID(recordName: friend.id)
            let isParticipant = share.participants.contains { $0.userIdentity.userRecordID?.recordName == friend.id }
            if !isParticipant {
                let found = try await container.shareParticipants(forUserRecordIDs: [friendRecordID])
                guard let participant = try found[friendRecordID]?.get() else { throw CKError(.unknownItem) }
                participant.permission = .readOnly
                share.addParticipant(participant)
                let (saved, _) = try await privateDB.modifyRecords(saving: [share], deleting: [])
                guard let savedShare = try saved[share.recordID]?.get() as? CKShare else { throw CKError(.internalError) }
                share = savedShare
                note("La till \(friend.name) i din delning")
            }
            guard let url = share.url else { throw CKError(.internalError) }
            let me = try await currentUserID()
            let recordID = CKRecord.ID(recordName: ShareBack.recordName(from: me, to: friend.id))
            let record = CKRecord(recordType: ShareBack.recordType, recordID: recordID)
            record[ShareBack.urlField] = url.absoluteString
            _ = try await publicDB.modifyRecords(saving: [record], deleting: [], savePolicy: .allKeys)
            SharedBack.record(friend.id)
            InvitedBack.record(friend.id)
            note("Delade tillbaka med \(friend.name) utan länk")
            return true
        } catch {
            note("FEL: Kunde inte dela tillbaka med \(friend.name) direkt. \(Self.describe(error))")
            return false
        }
    }

    /// Tackar ja till delningar från vänner som tackat ja till din inbjudan
    /// och sedan delat tillbaka direkt. Returnerar true om någon accepterades.
    private func acceptSharesBack(knownOwners: Set<String>) async -> Bool {
        guard let participants = shareParticipants else { return false }
        let candidates = ShareBack.candidates(participants: participants, zoneOwners: knownOwners)
        guard !candidates.isEmpty, let me = try? await currentUserID() else { return false }
        var accepted = false
        for friendID in candidates {
            let recordID = CKRecord.ID(recordName: ShareBack.recordName(from: friendID, to: me))
            do {
                let record = try await publicDB.record(for: recordID)
                // Bara en post som vännen själv skapat, med vännens egen delning.
                guard record.creatorUserRecordID?.recordName == friendID,
                      let text = record[ShareBack.urlField] as? String,
                      let url = URL(string: text) else { continue }
                let metadata = try await container.shareMetadata(for: url)
                guard metadata.share.owner.userIdentity.userRecordID?.recordName == friendID else { continue }
                if metadata.participantStatus != .accepted {
                    _ = try await container.accept(metadata)
                }
                note("Tackade ja till delningen från en vän som delat tillbaka")
                accepted = true
            } catch let error as CKError where error.code == .unknownItem {
                continue
            } catch {
                note("FEL: Kunde inte ta emot en väns delning. \(Self.describe(error))")
            }
        }
        return accepted
    }

    private func currentUserID() async throws -> String {
        if let myUserID { return myUserID }
        let id = try await container.userRecordID().recordName
        myUserID = id
        return id
    }

    // MARK: - Vänner

    /// Läser vilka du delar med och vilka som delar med dig, och slår ihop
    /// det till `friends`. Det som inte går att läsa nu behåller sitt gamla värde.
    func refreshFriends() async {
        guard !DemoMode.isOn else { return }
        await loadShareParticipants()
        await combineFriends()
    }

    /// Läser vilka som är med i din delning.
    private func loadShareParticipants() async {
        let shareID = CKRecord.ID(recordName: CKRecordNameZoneWideShare, zoneID: ownZoneID)
        do {
            if let share = try await privateDB.record(for: shareID) as? CKShare {
                shareParticipants = share.participants
                    .filter { $0.role != .owner && $0.acceptanceStatus != .removed }
                    .map {
                        FriendLinks.Participant(
                            userID: $0.userIdentity.userRecordID?.recordName,
                            name: Self.shortName($0.userIdentity.nameComponents),
                            accepted: $0.acceptanceStatus == .accepted
                        )
                    }
            } else {
                shareParticipants = []
            }
        } catch let error as CKError where error.code == .unknownItem || error.code == .zoneNotFound {
            shareParticipants = []
        } catch {
            note("Kunde inte läsa vilka du delar med: \(error.localizedDescription)")
        }
    }

    private func combineFriends() async {
        // Namnet från vännens senaste bild, annars från vännens iCloud-konto.
        var postNames: [String: String] = [:]
        for post in posts where !post.isMine && postNames[post.authorID] == nil {
            postNames[post.authorID] = post.authorName
        }
        for zoneID in friendZones ?? [] where postNames[zoneID.ownerName] == nil && ownerNames[zoneID.ownerName] == nil {
            let id = CKRecord.ID(recordName: CKRecordNameZoneWideShare, zoneID: zoneID)
            if let share = try? await sharedDB.record(for: id) as? CKShare,
               let name = Self.shortName(share.owner.userIdentity.nameComponents) {
                ownerNames[zoneID.ownerName] = name
            }
        }

        guard let participants = shareParticipants, let zones = friendZones else { return }
        friends = FriendLinks.combine(
            participants: participants,
            zones: zones.map { FriendLinks.Zone(ownerID: $0.ownerName, name: postNames[$0.ownerName] ?? ownerNames[$0.ownerName]) },
            invitedBack: InvitedBack.recent(),
            fallbackName: String(localized: "Friend", comment: "Name for a friend whose name is unknown")
        )
        let mutual = friends.filter { $0.sharesWithMe && $0.myInvite != .none }.count
        let waiting = friends.filter(\.isWaiting).count
        let inviteBack = friends.filter(\.shouldInviteBack).count
        note("Vänner: \(mutual) delar åt båda hållen, \(waiting) väntar på att dela med dig, \(inviteBack) att bjuda in tillbaka")
    }

    /// Förnamnet, eller det kortaste namnet iCloud har.
    private static func shortName(_ components: PersonNameComponents?) -> String? {
        guard let components else { return nil }
        if let given = components.givenName?.trimmingCharacters(in: .whitespaces), !given.isEmpty { return given }
        let formatted = PersonNameComponentsFormatter.localizedString(from: components, style: .short)
        return formatted.isEmpty ? nil : formatted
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
        record.encryptedValues[PostField.authorName] = displayName.isEmpty ? Self.storedUnknownName : displayName
        let trimmed = caption.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            record.encryptedValues[PostField.caption] = trimmed
        }

        let (saved, _) = try await privateDB.modifyRecords(saving: [record], deleting: [])
        let savedRecord = try saved[recordID]?.get()
        note("Laddade upp inlägg (\(back.count / 1024) + \(front.count / 1024) KB)")

        // Visa bilden direkt, även om hämtningen nedan misslyckas. Nästa
        // hämtning använder samma bilder i stället för att ladda ner dem.
        let post = FeedPost(
            id: recordID,
            isMine: true,
            authorName: displayName.isEmpty ? Self.unknownName : displayName,
            caption: trimmed.isEmpty ? nil : trimmed,
            takenAt: takenAt,
            uploadedAt: savedRecord?.creationDate,
            backImage: UIImage(data: back),
            frontImage: UIImage(data: front),
            encryption: .ok
        )
        posts.removeAll { $0.id == recordID }
        posts.append(post)
        posts.sort { $0.takenAt > $1.takenAt }
        await refreshFeed()
    }

    // MARK: - Hämta flödet

    /// Körs när appen kommer tillbaka till skärmen och när flödet visas. Tar
    /// bort det som gått ut och hämtar om flödet, så att bilder som vänner
    /// raderat försvinner. Högst var femte minut; dra nedåt för att hämta
    /// direkt.
    func refreshFeedIfReady() async {
        guard accountStatus == .available, !displayName.isEmpty else { return }
        pruneExpired()
        if let lastRefresh, Date().timeIntervalSince(lastRefresh) < 5 * 60 { return }
        await refreshFeed()
    }

    /// En vän har delat eller raderat en bild (push från iCloud). Nästa gång
    /// appen eller flödet visas hämtas flödet direkt, utan femminutersregeln.
    func markFeedStale() {
        lastRefresh = nil
    }

    /// Hämtar om flödet. Hämtningen körs i en egen uppgift som anroparen bara
    /// väntar på, så att den inte avbryts när en vy försvinner, t.ex. när
    /// kameran stängs eller dra-för-att-uppdatera släpps. Ett sådant avbrott
    /// (CKError 20, operationCancelled) tömde förut hela flödet.
    /// - Parameter fresh: hämta igen även om en hämtning redan pågår, eftersom
    ///   den startade före något som ändrat vad som finns att hämta.
    func refreshFeed(fresh: Bool = false) async {
        guard !DemoMode.isOn else { return }
        if let refreshTask {
            await refreshTask.value
            guard fresh, self.refreshTask == nil else {
                if fresh, let next = self.refreshTask { await next.value }
                return
            }
        }
        let task = Task {
            await performRefresh()
            refreshTask = nil
        }
        refreshTask = task
        await task.value
    }

    private func performRefresh() async {
        if let retryAt, retryAt > Date() {
            note("Hämtar inte flödet förrän \(retryAt.formatted(date: .omitted, time: .standard)), som iCloud bad om")
            return
        }
        isRefreshing = true

        // Det som visas nu. Bilder som redan är nedladdade hämtas inte igen,
        // och det som inte går att hämta den här gången visas som förut.
        let previous = Dictionary(posts.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

        var collected: [FeedPost] = []
        var likes: [String: [FeedPost.Like]] = [:]
        var knownPosts: [String: Date] = [:]
        var outcome = FeedMerge.Outcome<CKRecord.ID, CKRecordZone.ID>()
        var own: ZoneContents?
        func add(_ zone: ZoneContents) {
            collected += zone.posts
            for (postID, like) in zone.likes { likes[postID, default: []].append(like) }
            knownPosts.merge(zone.postTimes) { first, _ in first }
            outcome.failedRecords.formUnion(zone.failedRecords)
        }
        do {
            try await ensureOwnZone()
            let contents = try await fetchZone(in: privateDB, zoneID: ownZoneID, isMine: true, previous: previous)
            add(contents)
            own = contents
        } catch {
            outcome.ownFailed = true
            report(error, String(localized: "Couldn't fetch your posts"))
        }

        do {
            var zones = try await sharedDB.allRecordZones()
            await loadShareParticipants()
            if await acceptSharesBack(knownOwners: Set(zones.map(\.zoneID.ownerName))) {
                zones = try await sharedDB.allRecordZones()
            }
            friendZoneCount = zones.count
            friendZones = zones.map(\.zoneID)
            note("Delade zoner från vänner: \(zones.count)")
            for zone in zones {
                do {
                    add(try await fetchZone(in: sharedDB, zoneID: zone.zoneID, isMine: false, previous: previous))
                } catch {
                    outcome.failedZones.insert(zone.zoneID)
                    report(error, String(localized: "Couldn't fetch the zone from \(zone.zoneID.ownerName)"))
                }
            }
        } catch {
            outcome.friendListFailed = true
            report(error, String(localized: "Couldn't list your friends' zones"))
        }

        for index in collected.indices {
            var postLikes = likes[collected[index].id.recordName] ?? []
            // Gillningar ligger i den som gillar egna zon. Gick någon zon inte
            // att hämta visas de senast kända gillningarna, inte färre.
            if !outcome.isComplete, let old = previous[collected[index].id] {
                let missing = old.likes.filter { !postLikes.contains($0) }
                postLikes.append(contentsOf: missing)
            }
            collected[index].likes = postLikes
        }
        outcome.fetched = Set(collected.map(\.id))
        let kept = previous.values.filter {
            FeedMerge.keeps(id: $0.id, zone: $0.id.zoneID, isMine: $0.isMine, after: outcome)
        }
        if !kept.isEmpty {
            note("Visar \(kept.count) inlägg från förra hämtningen, eftersom de inte gick att hämta nu")
        }
        // Egna bilder som laddades upp medan hämtningen pågick.
        let addedMeanwhile = posts.filter { previous[$0.id] == nil && !outcome.fetched.contains($0.id) }

        let now = Date()
        posts = (collected + kept + addedMeanwhile)
            .filter { !deletedPostIDs.contains($0.id) && !$0.isExpired(at: now) }
            .sorted { $0.takenAt > $1.takenAt }
        await combineFriends()
        isRefreshing = false
        Task { await shareBackAutomatically() }
        // Misslyckades något görs ett nytt försök nästa gång appen eller
        // flödet visas, i stället för först om fem minuter.
        if outcome.isComplete { lastRefresh = now }

        // Radera det egna som gått ut. Körs efter att flödet visats, så att
        // dra-för-att-uppdatera inte väntar på det.
        guard let own else { return }
        let plan = ExpiryCleanup.plan(
            ownPosts: own.ownPosts,
            ownLikes: own.ownLikes,
            knownPosts: knownPosts,
            knownPostsComplete: outcome.isComplete,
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
        let me = FeedPost.Like(name: displayName.isEmpty ? Self.storedUnknownName : displayName, isMine: true)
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
            report(error, String(localized: "Couldn't save the like"))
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
        /// Poster som inte gick att hämta den här gången.
        var failedRecords: Set<CKRecord.ID> = []
    }

    /// Fälten som behövs för att lägga upp flödet, utan bilderna.
    private static let listKeys: [CKRecord.FieldKey] = [
        PostField.takenAt, LikeField.postID, LikeField.createdAt, LikeField.likerName,
    ]

    /// Hämtar en zon i två steg: först alla poster utan bilder, sedan hela
    /// posten med bilderna, men bara för inlägg som syns och inte redan finns
    /// i flödet. Förut laddades alla bilder ner vid varje hämtning, även för
    /// inlägg som gått ut, vilket gjorde hämtningen tung och lätt att avbryta.
    private func fetchZone(
        in database: CKDatabase,
        zoneID: CKRecordZone.ID,
        isMine: Bool,
        previous: [CKRecord.ID: FeedPost]
    ) async throws -> ZoneContents {
        var result = ZoneContents()
        let now = Date()
        let listing = try await allRecords(in: database, zoneID: zoneID, desiredKeys: Self.listKeys)
        result.failedRecords = listing.failed
        var needImages: [CKRecord.ID: Date] = [:]
        for record in listing.records {
            switch record.recordType {
            case PostField.recordType:
                let takenAt = Self.takenAt(of: record)
                result.postTimes[record.recordID.recordName] = takenAt
                if isMine {
                    result.ownPosts.append(.init(id: record.recordID, takenAt: takenAt))
                }
                // Gått ut men inte raderat än (ägarens app har inte kört):
                // bilderna laddas aldrig ner.
                if PostLifetime.isExpired(takenAt, now: now) { continue }
                if let shown = previous[record.recordID], shown.hasImages {
                    result.posts.append(shown)
                } else {
                    needImages[record.recordID] = takenAt
                }
            case LikeField.recordType:
                guard let postID = record[LikeField.postID] as? String else { continue }
                let name = Self.shownName(record.encryptedValues[LikeField.likerName] as? String)
                result.likes.append((postID, FeedPost.Like(name: name, isMine: isMine)))
                if isMine {
                    result.ownLikes.append(Self.ownLike(record, postID: postID, now: now))
                }
            default:
                continue
            }
        }

        // Hela posten med bilderna, för inlägg som inte redan visas.
        let ids = Array(needImages.keys)
        for start in stride(from: 0, to: ids.count, by: 50) {
            let chunk = Array(ids[start..<min(start + 50, ids.count)])
            for (id, fetched) in try await database.records(for: chunk) {
                switch fetched {
                case .success(let record):
                    let takenAt = needImages[id] ?? Self.takenAt(of: record)
                    result.posts.append(Self.decode(record, takenAt: takenAt, isMine: isMine))
                case .failure(let error):
                    result.failedRecords.insert(id)
                    note("FEL: Bilderna till ett inlägg kunde inte hämtas. \(Self.describe(error))")
                }
            }
        }
        return result
    }

    /// Hämtar alla poster i en zon med zonändrings-API:t. Det kräver inga
    /// sökindex i CloudKit-schemat, till skillnad från CKQuery. Med
    /// `desiredKeys` hämtas bara de fälten, och inga bilder laddas ner.
    /// Poster som inte gick att hämta returneras i `failed`, så att de inte
    /// tolkas som raderade.
    private func allRecords(
        in database: CKDatabase,
        zoneID: CKRecordZone.ID,
        desiredKeys: [CKRecord.FieldKey]? = nil
    ) async throws -> (records: [CKRecord], failed: Set<CKRecord.ID>) {
        var records: [CKRecord] = []
        var failed: Set<CKRecord.ID> = []
        var firstError: Error?
        var token: CKServerChangeToken?
        var moreComing = true
        while moreComing {
            let changes = try await database.recordZoneChanges(inZoneWith: zoneID, since: token, desiredKeys: desiredKeys)
            for (id, modification) in changes.modificationResultsByID {
                switch modification {
                case .success(let mod):
                    records.append(mod.record)
                case .failure(let error):
                    failed.insert(id)
                    if firstError == nil { firstError = error }
                }
            }
            token = changes.changeToken
            moreComing = changes.moreComing
        }
        if let firstError {
            note("FEL: \(failed.count) poster i zonen från \(zoneID.ownerName) gick inte att hämta. \(Self.describe(firstError))")
        }
        return (records, failed)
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
                throw DecodeError(String(localized: "The key in encryptedValues couldn't be read"))
            }
            let key = try PostCrypto.key(from: keyData)
            back = try decryptImage(record[PostField.backImage] as? CKAsset, key: key, isFront: false)
            front = try decryptImage(record[PostField.frontImage] as? CKAsset, key: key, isFront: true)
        } catch {
            check = .failed(error.localizedDescription)
        }
        if author == nil, case .ok = check {
            check = .failed(String(localized: "The name in encryptedValues couldn't be read"))
        }

        return FeedPost(
            id: record.recordID,
            isMine: isMine,
            authorName: shownName(author),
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

    private static func decryptImage(_ asset: CKAsset?, key: SymmetricKey, isFront: Bool) throws -> UIImage {
        guard let url = asset?.fileURL else {
            throw DecodeError(isFront
                ? String(localized: "The front photo is missing")
                : String(localized: "The back photo is missing"))
        }
        let sealed = try Data(contentsOf: url)
        let plain = try PostCrypto.open(sealed, key: key)
        guard let image = UIImage(data: plain) else {
            throw DecodeError(isFront
                ? String(localized: "The front photo is damaged")
                : String(localized: "The back photo is damaged"))
        }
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
            report(error, String(localized: "Couldn't delete the photo"))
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
            ).records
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
            print("[SCA] SCHEMA SEED FAILED: iCloud \(accountStatus.displayText)")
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

    /// Det som sparas i iCloud som namn när inget namn har angetts. Samma på
    /// alla språk, och samma som tidigare byggen sparade, så att varje telefon
    /// känner igen det och visar sitt eget ord (`unknownName`).
    static let storedUnknownName = "Okänd"

    /// Namnet som visas när det inte går att läsa, eller inte har angetts.
    static var unknownName: String {
        String(localized: "Unknown", comment: "Name shown when a person's name is unknown")
    }

    /// Ett namn ur iCloud som det ska visas.
    static func shownName(_ stored: String?) -> String {
        guard let stored, !stored.isEmpty, stored != storedUnknownName else { return unknownName }
        return stored
    }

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
        // Ett avbrott är inget användaren behöver se. Det som visades ligger kvar.
        if (error as? CKError)?.code == .operationCancelled || error is CancellationError { return }
        errorMessage = "\(context). \(Self.friendlyText(for: error))"
        // iCloud ber appen vänta: nästa hämtning görs först därefter. När
        // lagringen är full gäller väntan bara att spara, inte att hämta.
        if let seconds = (error as? CKError)?.retryAfterSeconds, seconds > 0, !CloudErrors.isQuotaExceeded(error) {
            let until = Date().addingTimeInterval(seconds)
            if retryAt.map({ until > $0 }) ?? true { retryAt = until }
            note("iCloud bad appen vänta \(Int(seconds.rounded(.up))) s innan nästa hämtning")
        }
    }

    private static func describe(_ error: Error) -> String {
        if let ckError = error as? CKError {
            return "CKError \(ckError.code.rawValue): \(ckError.localizedDescription)"
        }
        return error.localizedDescription
    }

    /// Kort förklaring på användarens språk. Den tekniska detaljen finns i diagnostikens logg.
    private static func friendlyText(for error: Error) -> String {
        // Före resten, eftersom felet kan ligga inuti ett annat.
        if CloudErrors.isQuotaExceeded(error) {
            return CloudErrors.storageFullText
        }
        guard let ckError = error as? CKError else {
            return String(localized: "Details are in Diagnostics.")
        }
        switch ckError.code {
        case .notAuthenticated:
            return String(localized: "You're not signed in to iCloud.")
        case .networkUnavailable, .networkFailure, .serviceUnavailable, .requestRateLimited, .zoneBusy:
            return String(localized: "iCloud isn't responding right now. Try again in a moment.")
        case .participantMayNeedVerification:
            return String(localized: "You need to verify your iCloud account first.")
        default:
            return String(localized: "Details are in Diagnostics.")
        }
    }
}

// MARK: - Inbjudningsvyns delegat

final class SharingDelegate: NSObject, UICloudSharingControllerDelegate {
    var title: String?
    var thumbnail: Data?
    var onEvent: (@MainActor (String) -> Void)?
    var onSaved: (@MainActor () -> Void)?

    func itemTitle(for csc: UICloudSharingController) -> String? {
        title ?? String(localized: "Daily photos")
    }

    /// Utan bild visar iOS en vanlig dokumentikon i delningsvyn.
    func itemThumbnailData(for csc: UICloudSharingController) -> Data? {
        thumbnail
    }

    func cloudSharingController(_ csc: UICloudSharingController, failedToSaveShareWithError error: Error) {
        let text = "Delningen kunde inte sparas: \(error.localizedDescription)"
        Task { @MainActor in self.onEvent?(text) }
    }

    func cloudSharingControllerDidSaveShare(_ csc: UICloudSharingController) {
        Task { @MainActor in
            self.onEvent?("Delningen sparad")
            self.onSaved?()
        }
    }

    func cloudSharingControllerDidStopSharing(_ csc: UICloudSharingController) {
        Task { @MainActor in self.onEvent?("Delningen avslutad") }
    }
}

// MARK: - Småhjälpare

extension CKAccountStatus {
    /// Kort status på användarens språk, för diagnostiken och loggen.
    var displayText: String {
        switch self {
        case .available: return String(localized: "signed in", comment: "iCloud account status")
        case .noAccount: return String(localized: "no iCloud account", comment: "iCloud account status")
        case .restricted: return String(localized: "restricted", comment: "iCloud account status")
        case .temporarilyUnavailable: return String(localized: "temporarily unavailable", comment: "iCloud account status")
        case .couldNotDetermine: return String(localized: "unknown", comment: "Status that can't be determined")
        @unknown default: return String(localized: "unknown", comment: "Status that can't be determined")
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
