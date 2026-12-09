// Kontroller av poängreglerna i SCA/Game/ActionScore.swift.
// Körs med scripts/test-scoring.sh på en Mac (behöver ingen simulator).
import Foundation

var failures = 0
var checks = 0

func check(_ condition: Bool, _ message: @autoclosure () -> String, line: Int = #line) {
    checks += 1
    if !condition {
        failures += 1
        print("FEL rad \(line): \(message())")
    }
}

func equal<T: Equatable>(_ actual: T, _ expected: T, _ label: String = "", line: Int = #line) {
    check(actual == expected, "\(label) gav \(actual), väntade \(expected)", line: line)
}

var calendar = Calendar(identifier: .gregorian)
calendar.timeZone = TimeZone(identifier: "Europe/Stockholm")!

func time(_ hour: Int, _ minute: Int, _ second: Int = 0, day: Int = 9) -> Date {
    calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute, second: second))!
}

// MARK: Poängkurvan

equal(ActionScore.points(delay: 0), 100, "0 s")
equal(ActionScore.points(delay: 30), 100, "30 s")
equal(ActionScore.points(delay: 60), 100, "60 s")
equal(ActionScore.points(delay: 65.9), 100, "65,9 s")
equal(ActionScore.points(delay: 66), 99, "66 s")
equal(ActionScore.points(delay: 120), 90, "2 min")
equal(ActionScore.points(delay: 130), 89, "2:10")
equal(ActionScore.points(delay: 300), 60, "5 min")
equal(ActionScore.points(delay: 599), 11, "9:59")
equal(ActionScore.points(delay: 600), 10, "10 min")
equal(ActionScore.points(delay: 3 * 3600), 10, "3 h")
equal(ActionScore.points(delay: -5), 0, "före Action!")
equal(ActionScore.decayEnd, 600, "golvet nås")

// Poängen sjunker aldrig uppåt.
var previous = Int.max
for second in 0...900 {
    let points = ActionScore.points(delay: TimeInterval(second))
    check(points <= previous, "poängen steg vid \(second) s")
    previous = points
}

// MARK: Klockfusk

let action = time(13, 47)
equal(ActionScore.scoredTime(takenAt: action, uploadedAt: nil), action, "utan uppladdningstid")
equal(ActionScore.scoredTime(takenAt: action.addingTimeInterval(40), uploadedAt: action.addingTimeInterval(70)),
      action.addingTimeInterval(40), "ärlig bild med bildtext")
equal(ActionScore.scoredTime(takenAt: action.addingTimeInterval(5), uploadedAt: action.addingTimeInterval(20 * 60)),
      action.addingTimeInterval(18 * 60), "klockan ställd bakåt")
equal(ActionScore.scoredTime(takenAt: action.addingTimeInterval(90), uploadedAt: action.addingTimeInterval(80)),
      action.addingTimeInterval(90), "telefonens klocka lite före iCloud")

// MARK: Vilken Action! en bild svarar på

let actions = [time(9, 12), time(13, 47), time(18, 30)]
check(ActionScore.result(at: time(8, 0), actions: actions) == nil, "bild före första Action! ska inte ge poäng")
equal(ActionScore.result(at: time(9, 12, 41), actions: actions)?.points, 100, "0:41 efter")
equal(ActionScore.result(at: time(13, 46), actions: actions)?.action, time(9, 12), "strax före andra Action!")
equal(ActionScore.result(at: time(13, 46), actions: actions)?.points, 10, "4 h sen")
equal(ActionScore.result(at: time(13, 49, 10), actions: actions)?.points, 89, "2:10 efter andra")
equal(ActionScore.result(at: time(9, 15), actions: actions)?.isOnTime, true, "3 min är i tid")
equal(ActionScore.result(at: time(9, 18), actions: actions)?.isOnTime, false, "6 min är sent")

// MARK: Bara första bilden per person och Action! räknas

func play(_ id: String, _ player: String, _ taken: Date, uploaded: Date? = nil, me: Bool = false, name: String? = nil) -> ActionScore.Play {
    ActionScore.Play(id: id, player: player, name: name ?? player, isMe: me, takenAt: taken,
                     uploadedAt: uploaded ?? taken.addingTimeInterval(20))
}

let plays = [
    play("a1", "maja", time(9, 12, 50)),                       // 100
    play("a2", "maja", time(9, 20)),                           // extra, räknas inte
    play("b1", "me", time(9, 14, 10), me: true, name: "Linus"), // 89
    play("c1", "sara", time(7, 30)),                           // före första Action!
    play("c2", "sara", time(13, 47, 30)),                      // 100
    play("d1", "elias", time(13, 47, 5), uploaded: time(14, 10)), // fusk: räknas från 14:08 -> 10
    play("m2", "maja", time(13, 48, 0)),                       // 100
    play("y1", "maja", time(13, 0, day: 8)),                   // igår
]
let counted = ActionScore.countedResults(of: plays) { _ in actions }
equal(counted["a1"]?.points, 100, "Maja första")
check(counted["a2"] == nil, "Majas extrabild ska inte räknas")
equal(counted["b1"]?.points, 89, "Linus")
check(counted["c1"] == nil, "bild före första Action! ska inte räknas")
equal(counted["c2"]?.points, 100, "Sara")
equal(counted["d1"]?.points, 10, "Elias klockfusk")
equal(counted["m2"]?.points, 100, "Maja andra")

// Ordningen på bilderna spelar ingen roll.
let reversedCounted = ActionScore.countedResults(of: plays.reversed()) { _ in actions }
equal(Set(reversedCounted.keys), Set(counted.keys), "samma bilder räknas i omvänd ordning")

// En raderad bild ger plats åt nästa.
let afterDelete = ActionScore.countedResults(of: plays.filter { $0.id != "a1" }) { _ in actions }
equal(afterDelete["a2"]?.points, 30, "Majas extrabild räknas när den första raderats (8 min)")

// MARK: Dagens topplista

let now = time(15, 0)
let board = DailyScoreboard(plays: plays, counted: counted, todaysActions: actions, me: ("me", "Linus"), now: now, calendar: calendar)
equal(board.actions, [time(9, 12), time(13, 47)], "bara Action! som gått")
equal(board.entries.map(\.id), ["maja", "sara", "me", "elias"], "ordning")
equal(board.entries.map(\.points), [200, 100, 89, 10], "poäng")
equal(board.entries.map { $0.rank ?? 0 }, [1, 2, 3, 4], "placeringar")
equal(board.me?.name, "Linus", "ditt namn")
equal(board.me?.answered, 1, "du svarade på en")
equal(board.entries.first?.fastest, 50, "Majas snabbaste")

// Du är med även utan bilder, och lika poäng ger samma placering.
let tie = [play("x", "maja", time(9, 12, 30)), play("y", "sara", time(9, 12, 10))]
let tieBoard = DailyScoreboard(
    plays: tie,
    counted: ActionScore.countedResults(of: tie) { _ in actions },
    todaysActions: actions, me: ("me", "Linus"), now: now, calendar: calendar
)
equal(tieBoard.entries.map(\.id), ["sara", "maja", "me"], "snabbast först vid lika poäng")
equal(tieBoard.entries.map(\.rank), [1, 1, nil], "delad etta")
equal(tieBoard.me?.points, 0, "du utan bild")

// Före dagens första Action!
let morning = DailyScoreboard(plays: [play("z", "sara", time(6, 50))], counted: [:], todaysActions: actions,
                              me: ("me", "Linus"), now: time(7, 0), calendar: calendar)
equal(morning.actions.count, 0, "inga Action! än")
equal(morning.entries.count, 2, "Sara och du")
check(morning.entries.allSatisfy { $0.rank == nil }, "ingen har placering utan poäng")

// Namnbyte under dagen: senaste namnet gäller.
let renamed = [play("r1", "maja", time(9, 13), name: "Maja"), play("r2", "maja", time(13, 48), name: "Maja B")]
let renamedBoard = DailyScoreboard(plays: renamed, counted: ActionScore.countedResults(of: renamed) { _ in actions },
                                   todaysActions: actions, me: ("me", "Linus"), now: now, calendar: calendar)
equal(renamedBoard.entries.first?.name, "Maja B", "senaste namnet")

// MARK: Text

equal(ActionScore.delayText(41), "0:41")
equal(ActionScore.delayText(130), "2:10")
equal(ActionScore.delayText(599), "9:59")
equal(ActionScore.delayText(600), "10 min")
equal(ActionScore.delayText(3600), "1 h")
equal(ActionScore.delayText(3900), "1 h 5 min")

// MARK: Alla telefoner får samma Action!-tider

let key = Data(base64Encoded: "Z0qacX3630To9v3ObEfXf6LRVnwGCqCdeN/WrKqbGNY=")!
var schedule = PhotoSignalSchedule(groupKey: key)
schedule.calendar = calendar
for day in 1...31 {
    let times = schedule.signals(on: time(12, 0, day: day))
    check((2...4).contains(times.count), "dag \(day): \(times.count) Action!")
    check(times.allSatisfy { $0 >= time(7, 0, day: day) && $0 < time(21, 0, day: day) }, "dag \(day): utanför 07–21")
    check(zip(times, times.dropFirst()).allSatisfy { $1.timeIntervalSince($0) >= 30 * 60 }, "dag \(day): för tätt")
}

// MARK: Flödet töms inte när en hämtning misslyckas

typealias Fetch = FeedMerge.Outcome<String, String>
func keeps(_ id: String, _ zone: String, mine: Bool = false, _ outcome: Fetch) -> Bool {
    FeedMerge.keeps(id: id, zone: zone, isMine: mine, after: outcome)
}
var allOK = Fetch()
allOK.fetched = ["a", "m"]
check(allOK.isComplete, "allt hämtat")
check(!keeps("a", "me", mine: true, allOK), "hämtat eget inlägg ersätts av det nya")
check(!keeps("gone", "me", mine: true, allOK), "raderat eget inlägg försvinner")
check(!keeps("gone", "maja", allOK), "raderat vän-inlägg försvinner")

var ownDown = Fetch()
ownDown.ownFailed = true
check(!ownDown.isComplete, "egna zonen svarade inte")
check(keeps("a", "me", mine: true, ownDown), "egna visas kvar när egna zonen inte svarar")
check(!keeps("m", "maja", ownDown), "Majas zon hämtades, så det som saknas är raderat")

var listDown = Fetch()
listDown.friendListFailed = true
check(keeps("m", "maja", listDown), "vännerna visas kvar när listan över zoner inte svarar")
check(!keeps("a", "me", mine: true, listDown), "egna hämtades")

var bothDown = Fetch()
bothDown.ownFailed = true
bothDown.friendListFailed = true
check(keeps("a", "me", mine: true, bothDown) && keeps("m", "maja", bothDown), "inget svar alls: allt visas kvar")

var zoneDown = Fetch()
zoneDown.failedZones = ["maja"]
check(keeps("m", "maja", zoneDown), "Majas zon svarar inte: hennes inlägg visas kvar")
check(!keeps("e", "elias", zoneDown), "Elias zon hämtades")

var recordDown = Fetch()
recordDown.failedRecords = ["e"]
check(!recordDown.isComplete, "en post saknas")
check(keeps("e", "elias", recordDown), "en post som inte gick att hämta visas kvar")
check(!keeps("e2", "elias", recordDown), "andra poster i samma zon räknas som hämtade")

// MARK: Notis när en vän delar en bild

let armedAt = time(8, 0)
let alertNow = time(14, 0)
func friendPost(_ id: String, _ friend: String, _ name: String? = nil, taken: Date, uploaded: Date? = nil) -> FriendPostAlerts.Post {
    FriendPostAlerts.Post(id: id, friend: friend, name: name, takenAt: taken, uploadedAt: uploaded ?? taken.addingTimeInterval(20))
}
func alertIDs(_ posts: [FriendPostAlerts.Post], seen: Set<String> = []) -> [String] {
    FriendPostAlerts.alerts(for: posts, seen: seen, armedAt: armedAt, now: alertNow).map(\.id)
}

let majaNew = friendPost("m1", "maja", "Maja", taken: time(13, 47, 40))
equal(alertIDs([majaNew]), ["m1"], "ny bild från Maja")
equal(alertIDs([majaNew], seen: ["m1"]), [], "redan sedd i flödet")
equal(alertIDs([friendPost("m0", "maja", taken: time(7, 30))]), [], "uppladdad innan notiserna slogs på")
equal(alertIDs([friendPost("m0", "maja", taken: time(7, 59, 50), uploaded: time(8, 0, 10))]), ["m0"],
      "tagen före men uppladdad efter att notiserna slogs på")
equal(alertIDs([friendPost("old", "maja", taken: time(13, 0, day: 8), uploaded: time(9, 0))]), [],
      "uppladdad efter att notiserna slogs på, men har hunnit gå ut")
equal(alertIDs([friendPost("m2", "maja", taken: time(15, 0, day: 8), uploaded: time(9, 0))]), ["m2"],
      "uppladdad sent men syns fortfarande")
equal(alertIDs([friendPost("m0", "maja", taken: time(9, 13)), majaNew, friendPost("m3", "maja", taken: time(11, 2))]), ["m1"],
      "flera bilder från samma vän: en notis, om den senaste")
equal(alertIDs([friendPost("e1", "elias", taken: time(13, 49)), majaNew, friendPost("s1", "sara", taken: time(13, 48, 5))]),
      ["m1", "s1", "e1"], "en notis per vän, äldst först")
equal(alertIDs([]), [], "inget nytt")

// Samma låsregel som flödet: en väns bild från idag syns först när du delat idag.
check(FriendPostAlerts.isLocked(takenAt: time(13, 47), lastOwnPost: nil, now: alertNow, calendar: calendar),
      "aldrig delat: låst")
check(FriendPostAlerts.isLocked(takenAt: time(13, 47), lastOwnPost: time(21, 30, day: 8), now: alertNow, calendar: calendar),
      "delade igår: låst")
check(!FriendPostAlerts.isLocked(takenAt: time(13, 47), lastOwnPost: time(9, 13), now: alertNow, calendar: calendar),
      "delade i morse: inte låst")
check(!FriendPostAlerts.isLocked(takenAt: time(23, 50, day: 8), lastOwnPost: nil, now: time(0, 5), calendar: calendar),
      "vännens bild från igår är aldrig låst")

equal(FriendPostAlerts.usableName("  Maja "), "Maja", "namn trimmas")
equal(FriendPostAlerts.usableName("Okänd"), nil, "Okänd räknas inte som namn")
equal(FriendPostAlerts.usableName(" "), nil, "tomt namn")
equal(FriendPostAlerts.usableName(nil), nil, "inget namn")
equal(FriendPostAlerts.displayName(of: majaNew, known: ["maja": "Maja B"]), "Maja", "namnet i inlägget går först")
equal(FriendPostAlerts.displayName(of: friendPost("x", "maja", nil, taken: time(13, 0)), known: ["maja": "Maja B"]), "Maja B",
      "senast kända namnet om inlägget saknar namn")
equal(FriendPostAlerts.displayName(of: friendPost("x", "elias", "Okänd", taken: time(13, 0)), known: ["maja": "Maja"]), nil,
      "inget namn alls")

let seenBefore: [String: Date] = ["a": time(13, 0), "b": time(13, 0, day: 7), "c": time(15, 0, day: 7)]
equal(FriendPostAlerts.pruned(seenBefore, now: alertNow).keys.sorted(), ["a", "c"], "sedda glöms efter 48 timmar")

equal(FriendPostText.title(name: "Maja"), "Maja delade en bild")
equal(FriendPostText.title(name: nil), "En vän delade en bild")
equal(FriendPostText.body(locked: true), "Ta din egen bild för att se den.")
equal(FriendPostText.body(locked: false), "Tryck för att se den.")

// Inbjudans titel: svensk genitiv.
check(ShareLook.title(for: "Linus") == "Linus dagliga bilder", "Linus får inget extra s")
check(ShareLook.title(for: "Klas") == "Klas dagliga bilder", "Klas får inget extra s")
check(ShareLook.title(for: "Max") == "Max dagliga bilder", "namn på x får inget s")
check(ShareLook.title(for: "Fritz") == "Fritz dagliga bilder", "namn på z får inget s")
check(ShareLook.title(for: "Anna") == "Annas dagliga bilder", "Anna får s")
check(ShareLook.title(for: "  Elias ") == "Elias dagliga bilder", "mellanslag runt namnet tas bort")
check(ShareLook.title(for: "") == "Dagliga bilder", "utan namn")

print(failures == 0 ? "OK: \(checks) kontroller" : "\(failures) av \(checks) kontroller misslyckades")
exit(failures == 0 ? 0 : 1)
