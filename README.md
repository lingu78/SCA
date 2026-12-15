# Smile Camera Action (SCA)

Privat BeReal-liknande iOS-app för en liten vängrupp. Ett oretuscherat foto med fram- och bakkamera om dagen, lagrat i vännernas egna iCloud-konton via CloudKit. Ingen egen server, inga tredjeparts-SDK:er.

Den här grenen innehåller **fas 1: prototypen**. Den är klar när en väns bild syns på din telefon och märks med det gröna låset *"Krypterade fält lästa från väns zon"*.

## Vad prototypen gör

| Del | Hur |
|---|---|
| Dubbelkamera | `AVCaptureMultiCamSession`, bakre och främre kamera tas i samma ögonblick. I simulatorn finns en knapp för testbild i stället. |
| Metadata | Bilden ritas om och kodas om som JPEG utan EXIF, GPS och TIFF. Granskningsvyn visar om något känsligt finns kvar. |
| Lagring | En egen zon `SCAPosts` i din privata CloudKit-databas. Varje inlägg är en post av typen `Post`. |
| Delning | Hela zonen delas via en zon-delning (`CKShare`). Bara inbjudna personer kommer åt den, med läsrätt. |
| Kryptering | Varje inlägg får en slumpad AES-256-nyckel (CryptoKit). Bilderna krypteras med den och laddas upp som `CKAsset`. Nyckeln, namnet och bildtexten sparas i `encryptedValues`, som CloudKit krypterar end-to-end. |
| Flöde | Dina egna inlägg plus alla inlägg i zoner som vänner delat med dig. Dra nedåt för att uppdatera. |
| Action! | 2–4 gånger om dagen, på slumpade tider mellan 07 och 21, får alla en notis samtidigt: *Action!* Varje telefon räknar fram samma tider ur datumet och en gemensam nyckel, så ingen server behövs. Varje Action! är en ny bild. |
| Poäng | 100 p om bilden tas inom en minut efter Action!, sedan 10 p mindre i minuten ner till 10 p. Bara första bilden per Action! räknas. *Dagens topplista* på startsidan summerar dagens poäng. Varje telefon räknar ut allas poäng själv ur bildernas tider. Bilden räknas som tagen högst 2 minuter före uppladdningen, och den tiden sätter iCloud (`creationDate`), så att ställa om klockan hjälper inte. Inga nya fält i CloudKit. Reglerna kontrolleras med `scripts/test-scoring.sh`. |
| 24 timmar | Ett inlägg syns i 24 timmar från att bilden togs. Sedan döljs det i allas appar, och ägarens app raderar posten med bilderna ur iCloud. Se *Radering* nedan. |
| Radera | Tryck på **…** på din egen bild > *Radera bild*. Den raderas ur iCloud direkt och försvinner hos vännerna nästa gång deras flöde hämtas. |
| Vänners bilder | När en vän delar en bild får du en notis: *Maja delade en bild*. Har du inte delat någon bild idag står det *Ta din egen bild för att se den*. iCloud skickar en tyst push och appen lägger upp notisen själv. Se *Notiser om vänners bilder* nedan. |
| Diagnostik | Kugghjulet visar appens version och byggnummer, iOS-version, iCloud-status, antal vänzoner, krypteringstestet och en logg som går att dela. |
| Språk | Svenska, norska (bokmål) och engelska, efter telefonens språk. Se *Språk* nedan. |

Inte med än (kommer i fas 2–3): grupper, lokal cache med SwiftData.

## Det här behöver du

- En Mac med **Xcode 16 eller nyare** (projektet använder Xcodes nya mappformat).
- Ett **betalt Apple Developer-konto** (99 USD/år). Gratiskonton får inte använda iCloud/CloudKit.
- En **iPhone med iOS 17** eller senare. Dubbelkameran fungerar inte i simulatorn.
- **Två olika Apple-ID** för att testa delningen: din telefon plus antingen en väns telefon eller simulatorn inloggad med ett annat Apple-ID.
- Båda Apple-ID:na behöver tvåfaktorsautentisering och iCloud-nyckelring påslagen, annars fungerar inte `encryptedValues`.

## Steg 1: Hämta koden

```sh
git clone https://github.com/lingu78/SCA.git
cd SCA
git checkout claude/project-thread-9g8g9x
open SCA.xcodeproj
```

## Steg 2: Bundle-ID och team

Öppna `Config/Shared.xcconfig` och ändra:

- `SCA_BUNDLE_ID` till ett eget unikt ID, till exempel `se.dittnamn.sca`. (Förvalt: `se.linusdolk.sca`.)
- `DEVELOPMENT_TEAM` till ditt Team ID. Du hittar det på [developer.apple.com/account](https://developer.apple.com/account) under *Membership details*. Du kan också lämna det tomt och välja team i steg 3.

CloudKit-containern heter automatiskt `iCloud.` + bundle-ID, till exempel `iCloud.se.linusdolk.sca`.

## Steg 3: Signering och iCloud i Xcode

1. Klicka på projektet **SCA** i vänsterspalten, välj targeten **SCA** och fliken **Signing & Capabilities**.
2. Kryssa i **Automatically manage signing** och välj ditt **Team**.
3. Under **iCloud** ska **CloudKit** vara ikryssat. Under *Containers*:
   - Om `iCloud.<ditt bundle-ID>` finns i listan och är ikryssad: klart.
   - Om den är röd eller saknas: tryck **+**, skriv exakt `iCloud.<ditt bundle-ID>` och tryck OK. Kryssa i den och kryssa ur alla andra.
   - Om rutan **iCloud** inte syns alls: tryck **+ Capability**, välj **iCloud**, kryssa i **CloudKit** och lägg till containern enligt ovan.
4. Vänta tills Xcode visar att provisioning-profilen är klar (inga röda varningar).

Om containern skapats men Xcode ändå klagar, tryck på uppdateringsknappen under *Containers* eller starta om Xcode.

## Steg 4: Kör på din iPhone

1. Anslut iPhone med kabel. Slå på **Utvecklarläge** i iPhone: *Inställningar > Integritet och säkerhet > Utvecklarläge* (kräver omstart).
2. Välj din iPhone som mål uppe i Xcode och tryck **Kör** (⌘R).
3. Första gången kan iPhone säga att utvecklaren inte är betrodd. Gå till *Inställningar > Allmänt > VPN och enhetshantering* och lita på ditt utvecklarcertifikat.
4. Skriv ditt namn i appen. Tillåt kameran.

## Steg 5: Testa med en vän (målet för fas 1)

Den andra personen behöver appen installerad med **samma bygge och bundle-ID**. Före TestFlight finns tre sätt:

- **Simulatorn:** logga in med ett annat Apple-ID i simulatorns Inställningar och kör appen där. Använd *"Skapa testbild i stället"* för fotot. Snabbast att testa själv.
- **Väns telefon via kabel:** vännen kopplar in sin iPhone i din Mac, så kör du appen på den från Xcode (telefonen registreras automatiskt på ditt konto).
- **TestFlight (intern):** kräver en app-post i App Store Connect. Det tar vi i fas 4.

Själva testet:

1. **Du:** ta en bild och tryck *Dela med vännerna*. Tryck sedan på ikonen med personen och plustecknet uppe till höger och bjud in vännen via Meddelanden (eller kopiera länken). Ange vännens Apple-ID-mejl eller telefonnummer.
2. **Vännen:** öppna länken på telefonen (eller i simulatorn, klistra in länken i Safari). Appen öppnas, accepterar inbjudan och frågar direkt om vännen vill dela tillbaka. Din bild syns i vännens flöde.
3. **Vännen:** tryck *Dela med …* i frågan (eller *Bjud in … tillbaka* på startsidan) och skicka inbjudan till dig. Tills dess syns vännen i din topplista under *Väntar på att dela med dig*.
4. **Du:** öppna länken från vännen. Dra nedåt i flödet. Vännens bild ska synas med det gröna låset **"Krypterade fält lästa från väns zon"**. Då är fas 1 klar.

Om låset är orange står felet bredvid. Öppna diagnostiken och dela loggen med mig.

## Steg 6: Kontrollera krypteringen i CloudKit Console

1. Gå till [icloud.developer.apple.com](https://icloud.developer.apple.com) > **CloudKit Database** och välj din container och miljön **Development**.
2. **Schema > Record Types > Post**: fälten `imageKey`, `authorName` och `caption` ska ha en typ som börjar med **Encrypted**. `backImage` och `frontImage` är *Asset*.
3. **Records**: välj *Private Database*, zonen `SCAPosts`, och sök fram en `Post`. De krypterade fälten går inte att läsa. Laddar du ner en asset är det bara slumpmässiga byte, inte en bild.

## TestFlight

TestFlight är hur du och vännerna installerar appen utan kabel. Byggen i TestFlight använder CloudKits **Production**-miljö, inte Development.

### En gång

1. **Skapa schemat i Development.** Antingen kör du appen från Xcode och lägger upp ett inlägg, eller så loggar du in med ditt Apple-ID i simulatorn och kör `xcrun simctl launch --console booted se.linusdolk.sca -SCASeedSchema` efter att appen installerats där. Det laddar upp ett testinlägg och skapar posttyperna `Post` och `Like` med alla fält.
2. **Skicka schemat till Production:** i [CloudKit Console](https://icloud.developer.apple.com), välj containern, **Schema** > **Deploy Schema Changes…** > **Deploy**. Gör om det varje gång vi lägger till fält eller posttyper.
3. **Skapa appen i [App Store Connect](https://appstoreconnect.apple.com):** *Appar* > **+** > *Ny app*.
   - Plattform: iOS.
   - Namn: det namn som ska synas i App Store, till exempel *Smile Camera Action*. Namnet måste vara ledigt i hela App Store; byt om det är upptaget.
   - Primärt språk: svenska.
   - Bundle-ID: välj samma som i `Config/Shared.xcconfig`. Det dyker upp i listan efter att Xcode har signerat appen en gång.
   - SKU: valfri intern kod, till exempel `sca`.

### Varje nytt bygge

**Enklast, utan iPhone:** kör `scripts/testflight.sh upload` i Terminal. Skriptet arkiverar, signerar med Apple Distribution, räknar upp byggnumret och laddar upp till App Store Connect. Utan `upload` skapar det bara `build/export/SCA.ipa`. Det fungerar även om ingen iPhone är registrerad på kontot, vilket Xcodes vanliga Archive kräver.

**Via Xcode (kräver en registrerad iPhone):**

1. Välj **Any iOS Device (arm64)** som mål uppe i Xcode.
2. **Product > Archive**. När arkivet är klart öppnas Organizer.
3. **Distribute App** > **TestFlight & App Store** > **Distribute**. Låt Xcode hantera signering och byggnummer, så räknas byggnumret upp automatiskt.
4. Efter 5–30 minuter får du ett mejl om att bygget är bearbetat och syns under *TestFlight* i App Store Connect.

### Testare

- **Du själv (intern testare):** *TestFlight* > *Intern testning* > skapa en grupp och lägg till dig. Installera appen **TestFlight** på iPhone och acceptera inbjudan. Interna testare måste vara användare i ditt App Store Connect-team, så det passar bara dig.
- **Vännerna (externa testare):** *TestFlight* > *Extern testning* > skapa en grupp, till exempel *Vänner*. Fyll i *Testinformation* (kort beskrivning, kontaktmejl). Lägg till bygget i gruppen. Första bygget går till Apples betagranskning, som brukar ta under ett dygn. Bjud sedan in vännerna med mejl eller slå på en **offentlig länk** som du skickar i gruppchatten.
- **Varje nytt bygge måste läggas till i gruppen Vänner.** Interna testare får alla byggen direkt, men externa testare, även de som gått med via den offentliga länken, ser bara byggen som lagts till i deras grupp: *TestFlight* > *Vänner* > *Byggen* > **+**. Nya byggen av samma version brukar godkännas av Apple inom någon timme. Annars sitter vännerna kvar på ett gammalt bygge utan att märka det.
- **Vilket bygge har jag?** I appen: kugghjulet > *Diagnostik* > *Version*, till exempel `0.1 (202612091326)`. I TestFlight-appen står byggnumret inom parentes.
- Byggen i TestFlight slutar fungera efter **90 dagar**. Ladda upp ett nytt bygge innan dess.

### Exportdeklarationen

`Info.plist` har `ITSAppUsesNonExemptEncryption = NO`, så App Store Connect inte frågar om kryptering vid varje bygge. Appen använder bara kryptering som finns inbyggd i iOS (CryptoKit och CloudKit), vilket enligt Apples vägledning räknas som undantagen. Läs igenom Apples [frågor om exportregler](https://developer.apple.com/documentation/security/complying-with-encryption-export-regulations) och ändra till `YES` om du bedömer annorlunda.

## App Store

Allt i App Store Connect utom själva inskickningen sköts från repot, med App Store Connect-API:t i GitHub Actions. Hemligheterna `ASC_KEY_ID`, `ASC_ISSUER_ID` och `ASC_KEY_P8_BASE64` ligger i repots inställningar.

| Vad | Var |
|---|---|
| Namn, underrubrik, beskrivning, nyckelord, reklamtext, URL:er (sv, no, en-US) | `fastlane/metadata/` |
| Kategori (Foto och video, Sociala nätverk), copyright | `fastlane/metadata/*.txt` |
| Skärmbilder 6,9 tum (1320x2868), fem per språk | `fastlane/screenshots/` |
| App-preview 886x1920, 19 s, per språk | `fastlane/previews/` |
| Headerbild för produktsidan och sökresultat (5244x2950) | `fastlane/creative/` |
| Anteckningar till granskaren | `fastlane/review_notes.txt` |
| Pris (gratis), åldersgräns, innehållsrättigheter | `fastlane/asc_setup.rb` |
| Support- och integritetssidor | `site/`, publiceras på https://lingu78.github.io/SCA/ |

- **Workflow App Store** körs när något under `fastlane/` ändras på main. Den laddar upp texter och bilder och kopplar det senaste bygget till versionen. Den skickar aldrig in för granskning.
- **Workflow TestFlight** körs när `SCA.xcodeproj` ändras på main, eller för hand. Den bygger med `scripts/testflight.sh` och laddar upp.
- **Nya bilder:** kör appen i demoläget på en iPhone med 6,9-tumsskärm (t.ex. iPhone 18 Pro Max) och spara råa bilder som `<sv|nb|en>-<1-hem|2-action|3-topplista|5-last>.png`. Kör sedan `python3 scripts/store_images.py <mapp>`. Texterna i bilderna står överst i skriptet.
- **Integritetsetiketten** (*Data samlas inte in*) finns inte i API:t och fylls i en gång på webben: *App-integritet* > *Kom igång* > *Nej, vi samlar inte in data*.

## Felsökning

| Symptom | Trolig orsak |
|---|---|
| Appen kraschar direkt med "SCACloudKitContainer saknas" | `Config/Shared.xcconfig` är inte kopplad. Kontrollera att targeten SCA använder den under *Build Settings > Based on configuration file*. |
| `CKError 10` (permissionFailure) eller "container not found" | Containern är inte skapad eller inte ikryssad i Signing & Capabilities. |
| `CKError 9` (notAuthenticated) | Inte inloggad i iCloud, eller iCloud Drive avslaget. |
| Fel om kryptering när du laddar upp | Apple-ID:t saknar tvåfaktor eller iCloud-nyckelring. |
| "Din iCloud-lagring är full" när en bild delas (`CKError 25`, quotaExceeded; i äldre byggen "Error uploading asset: Quota exceeded") | Den som delar har fullt i sin iCloud, ofta gratisnivån på 5 GB. Bilder och gillningar sparas i användarens egen privata databas och räknas mot den egna lagringen, aldrig mot vännernas. Frigör utrymme under *Inställningar > [ditt namn] > iCloud*. Appen själv tar bara några MB, eftersom bilderna raderas efter 24 timmar. Känns igen i `SCA/Cloud/CloudErrors.swift`. |
| Inbjudningslänken öppnar App Store eller en webbsida | Appen är inte installerad hos mottagaren, eller ett annat bundle-ID. Länkar från ett utvecklarbygge fungerar bara med utvecklarbyggen. |
| En vän ser en gammal design, eller inga poäng och ingen Action! | Vännen har ett gammalt bygge. Jämför *Version* i diagnostiken med senaste bygget, och lägg till det i gruppen *Vänner* i App Store Connect. |
| En vän står som *Väntar* i din topplista | Vännen har tackat ja till din inbjudan men inte bjudit in dig. En inbjudan gäller bara åt ett håll: din låter vännen se dina bilder och poäng, vännens låter dig se vännens. Vännens app föreslår att bjuda in tillbaka; tryck *Fråga* i topplistan för att skicka en påminnelse. |
| Ingen notis när en vän delar en bild | Appen har tvångsstängts i appväxlaren, *Appaktiviteter i bakgrunden* är avstängt, eller strömsparläge. Kugghjulet visar *Push från iCloud* och *Senaste push*. Står det *Fungerar inte* saknar bygget push-rättigheten (`aps-environment`). |
| Orange lås: "Nyckeln i encryptedValues kunde inte läsas" | **Den viktiga risken.** `encryptedValues` fungerar inte i delade zoner för det här kontot. Då bygger vi CryptoKit-reserven med en gemensam gruppnyckel i stället. |

## Val som gjordes i prototypen

- **Bildkryptering:** en `CKAsset` kan inte ligga i `encryptedValues`, och en post får vara högst 1 MB utan assets. Därför krypteras bilderna med en egen nyckel per inlägg, och bara nyckeln ligger i `encryptedValues`. Det ger end-to-end-kryptering av bilderna oavsett om Avancerat dataskydd är på, och testar ändå den viktiga risken.
- **Hämtning:** flödet hämtas med zonändringar (`recordZoneChanges`) i stället för `CKQuery`, så inga sökindex behöver sättas upp i CloudKit-schemat.
- **Namn:** du skriver ditt namn i appen. Det sparas krypterat i varje inlägg i stället för att läsas från iCloud-kontot.
- **Bildstorlek:** bakre bild max 2048 px, främre max 1024 px, JPEG-kvalitet 0,75. Ungefär 400–700 KB per inlägg.
- **Swift 5-läge** för att slippa Swift 6:s strikta samtidighetskontroller i prototypen.

## Radering

Bilderna lever i 24 timmar räknat från när de togs (`PostLifetime` i `SCA/Cloud/PostLifetime.swift`). Det finns ingen server som kan radera åt oss, och vänner har bara läsrätt till din zon, så det är alltid ägarens app som raderar:

- **Döljs direkt:** varje app räknar själv ut när ett inlägg gått ut och tar bort det från skärmen på minuten, även om ägarens app inte kört. Utgångna inlägg dekrypteras aldrig, och CloudKits nedladdade (krypterade) bildfiler för dem tas bort från telefonen.
- **Raderas ur iCloud** av ägarens app när den öppnas, när tiden går ut medan den är öppen, och i bakgrunden: appen ber iOS att väcka den när nästa egna bild går ut (`BGAppRefreshTask`, bakgrundsläget *fetch*). iOS bestämmer själv exakt när, ofta inom några timmar, och inte alls om *Appaktiviteter i bakgrunden* är avstängt. Bakgrundskörningen läser bara tider och id:n, inga bilder. Diagnostiken visar *Nästa radering*.
- **Gillningar** ligger i den som gillar egna zon, så varje app raderar sina egna: när inlägget gått ut eller raderats, och senast 24 timmar efter att gillningen gjordes. Tills dess syns de inte, eftersom inlägget de hör till är borta.
- **Radera själv:** **…** på din egen bild. Posten och din egen gillning av den raderas direkt. Vännerna ser att den försvunnit nästa gång deras flöde hämtas (dra nedåt, eller när appen öppnas igen efter minst fem minuter).

Inga nya fält i CloudKit-schemat behövs för det här.

## Notiser om vänners bilder

Det finns ingen egen server som kan skicka pushar. I stället säger iCloud till, och appen lägger upp notisen själv (`SCA/Notifications/FriendPostNotifier.swift`):

1. Appen prenumererar på ändringar av inlägg i den delade databasen, där vännernas zoner syns (`CKDatabaseSubscription`). Prenumerationen sparas i ditt iCloud-konto varje gång appen startar.
2. När en vän lägger upp eller raderar en bild skickar CloudKit en **tyst push**, som väcker appen i bakgrunden utan att visa något.
3. Appen hämtar det som ändrats sedan förra gången, bara tid och namn och inga bilder, och lägger upp en vanlig notis: *Maja delade en bild*. Namnet är krypterat i iCloud och kan därför inte stå i en push från CloudKit, men appen kan läsa det.
4. En notis per vän: en ny bild från samma vän ersätter den förra notisen. Bilder du redan sett i flödet, och bilder som fanns innan funktionen kom till telefonen, ger ingen notis. Är appen öppen hämtas flödet i stället, och när appen öppnas tas notiserna bort.

**Begränsningar:** iOS levererar tysta pushar när det passar, oftast inom några sekunder, men inte alls om appen har tvångsstängts i appväxlaren eller om *Appaktiviteter i bakgrunden* är avstängt (det är det också i strömsparläge). Då syns bilderna först när appen öppnas. Notisen går att stänga av under kugghjulet > *Notis när en vän delar*, utan att Action! stängs av.

Kräver push-rättigheten `aps-environment` i appen. `scripts/testflight.sh` lägger till den och kontrollerar att den finns med i exporten. Inga ändringar i CloudKit-schemat. Texterna i notisen finns i `FriendPostText` (`SCA/Notifications/FriendPostAlerts.swift`), på engelska som `String(localized:)` med kommentarer till översättaren. Svenska och norska ligger i `SCA/Localizable.xcstrings` (se *Språk*).

## Språk

Appen finns på svenska, norska (bokmål) och engelska och följer telefonens språk. Har telefonen ett annat språk blir det engelska.

- **Källspråket i koden är engelska.** Skriv nya texter på engelska direkt i SwiftUI (`Text("Take a photo")`), eller med `String(localized: "...")` för text som byggs i kod. En `String`-variabel som visas med `Text(variabel)` översätts inte, så den måste skapas med `String(localized:)`. Egna vyer som tar emot en rubrik ska ta `LocalizedStringKey`, inte `String`.
- **Översättningarna** ligger i `SCA/Localizable.xcstrings` (svenska `sv`, norska `nb`). Varje ny text behöver båda. Kamerans behörighetstext ligger i `SCA/InfoPlist.xcstrings`.
- **Kontrollera** med `scripts/check-localization.sh` på en Mac. Xcode plockar då ut alla texter ur koden (samma som *Product > Export Localizations*), lägger in nya texter i katalogen och skriptet listar de som saknar svensk eller norsk översättning.
- **Testa ett språk** i simulatorn genom att starta appen med `-AppleLanguages "(nb)"` (eller `en`, `sv`), gärna i demoläget.
- **Notiserna** får telefonens språk när de läggs upp. Action! läggs upp i förväg, så byts språket läggs de om nästa gång appen öppnas. Notisen när en vän delar en bild skapas när bilden kommer och får språket som gäller då.
- Diagnostikens logg är kvar på svenska. Den är till för felsökning.

## Struktur

```
Config/             Bundle-ID, Info.plist och entitlements
SCA/App/            App-start och mottagning av inbjudningar
SCA/Camera/         Dubbelkamera och förhandsvisning
SCA/Cloud/          CloudKit, delning och kryptering
SCA/Imaging/        Borttagning av metadata
SCA/Notifications/  Action!-tider och notiser, även när vänner delar bilder
SCA/Views/          Skärmar
SCA/*.xcstrings     Översättningar till svenska och norska
```
