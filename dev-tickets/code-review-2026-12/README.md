# Code review 2026-12-10 — ticket index

Full read-only review of every app in the repo (TV launcher Flutter + Java, Tazama Link, build/CI) at commit `a752fe7` (`dev`).
One file per problem (or tight group). Each ticket is self-contained: start at its `## ▶ BÖRJA HÄR` section.
Tickets are written in Swedish per `../PROJECT.md`. Line references point at `a752fe7`; re-check them before editing.

## How to use

- Pick a ticket, branch from `dev`, implement, open a PR that names the ticket ID (e.g. `fix(link): ... (LNK-01)`).
- When done, set the ticket's `Status:` to **DONE** with the PR number and tick it in the table below.
- Tickets in the same area that touch the same file are best done in one session (see *Suggested batches*).

## Counts

| Severity | Count |
| --- | --- |
| critical | 1 |
| high | 11 |
| medium | 28 |
| low | 10 |
| **total** | **50** |

## Critical

| Done | ID | Title | Area |
| --- | --- | --- | --- |
| [ ] | [LNK-01](LNK-01-tv-nyckel-i-klartext-vid-kodparkoppling.md) | Kodparkoppling skickar TV-nyckeln i klartext till alla Tazama Link-enheter på nätet | Tazama Link |

## High

| Done | ID | Title | Area |
| --- | --- | --- | --- |
| [ ] | [AND-01](AND-01-watch-next-intent-omdirigering.md) | Watch Next-länkar startas osanerade med Tazamas identitet (intent-omdirigering) | TV-app native |
| [ ] | [AND-02](AND-02-webbgenvag-rensar-alla-inloggningar.md) | En webbgenväg utan "behåll data" loggar ut alla andra webbgenvägar | TV-app native |
| [ ] | [BLD-01](BLD-01-signeringsnyckel-i-repot-med-kant-losenord.md) | Signeringsnyckeln ligger i repot med lösenordet `android` | Build/CI |
| [ ] | [CORE-01](CORE-01-hidden-app-reappears-unhide-lost.md) | Dold app dyker upp igen efter uppdatering, och "visa" fungerar inte förrän omstart | Flutter-kärna |
| [ ] | [CORE-03](CORE-03-bakgrund-byggs-om-och-video-startar-om.md) | Bakgrunden byggs om i onödan – videobakgrund startar om varje minut och vid varje inställningsändring | Flutter-kärna |
| [ ] | [HA-01](HA-01-fullscreen-routes-survive-panel-close.md) | Helskärmskamera och dashboard ligger kvar när mediapanelen stängs | Home Assistant/mediapanel |
| [ ] | [HA-02](HA-02-snapshot-image-cache-bloat.md) | Kamerabilder fyller bildcachen (unik URL per uppdatering, full upplösning) | Home Assistant/mediapanel |
| [ ] | [HA-03](HA-03-camera-view-controller-leak.md) | HaCameraView läcker VideoPlayerController när live slås av och på snabbt | Home Assistant/mediapanel |
| [ ] | [HA-05](HA-05-panel-open-waits-on-test-and-runs-hidden.md) | Mediapanelen väntar på anslutningstest innan den visas, och kan starta dold efter Back | Home Assistant/mediapanel |
| [ ] | [LNK-02](LNK-02-ensidig-autentisering-och-hmac-orakel.md) | Ensidig autentisering och samma HMAC i båda riktningar gör det möjligt att se telefonens kamera och mata TV:n med falsk bild | Tazama Link |
| [ ] | [UI-01](UI-01-media-picker-fullres-decode.md) | TvMediaPicker avkodar foton i full upplösning och kör setState efter dispose | Flutter-UI |

## Medium

| Done | ID | Title | Area |
| --- | --- | --- | --- |
| [ ] | [AND-03](AND-03-hall-back-i-webbgenvag-oppnar-snabbpanel.md) | "Håll Back för att stänga" i webbgenvägar fungerar inte när tillgänglighetstjänsten är på | TV-app native |
| [ ] | [AND-04](AND-04-tangentloggning-avslojar-pin.md) | Alla fjärrkontrollstryck loggas i release, så PIN/mönster kan läsas ur logcat | TV-app native |
| [ ] | [AND-05](AND-05-metodkanal-blockerar-huvudtraden.md) | Metodkanalen gör tung I/O och bildkodning på huvudtråden (ANR-risk) | TV-app native |
| [ ] | [AND-06](AND-06-vpnvakt-dumpsys-pa-huvudtraden.md) | VPN-vakten kör dumpsys, fil-I/O och sleep på huvudtråden vid varje fönsterbyte | TV-app native |
| [ ] | [AND-07](AND-07-pin-skydd-backup-och-forsoksgrans.md) | App-låsets PIN är svagt skyddad: säkerhetskopieras, snabb hash och försöksgräns som nollställs | TV-app native |
| [ ] | [AND-08](AND-08-vpn-skarmen-startar-last-app-utan-pin.md) | VPN-skärmen startar en låst app utan att fråga efter PIN | TV-app native |
| [ ] | [BLD-02](BLD-02-obtainium-tv-och-link-i-samma-release.md) | TV- och Link-APK i samma release: Obtainium kan välja fel fil | Build/CI |
| [ ] | [BLD-03](BLD-03-versionskod-och-releasekorning-kapplopning.md) | versionCode via run_number och släpp-race mellan dev och main | Build/CI |
| [ ] | [BLD-04](BLD-04-ci-kor-inga-tester-och-migreringstester-hoppas-over.md) | CI kör varken analys eller tester; migreringstester skippade | Build/CI |
| [ ] | [BLD-05](BLD-05-oppinnade-actions-och-for-breda-token-rattigheter.md) | Ospikade GitHub Actions och contents: write för alla jobb | Build/CI |
| [ ] | [CORE-02](CORE-02-apps-service-category-edge-cases.md) | AppsService kraschar eller tappar ordning när kategorier saknas, skapas eller start misslyckas | Flutter-kärna |
| [ ] | [CORE-04](CORE-04-sjalvuppdateraren-kan-installera-fel-apk.md) | Självuppdateraren kan välja fel APK (Tazama Link) och saknar timeout, storleks- och integritetskontroll | Flutter-kärna |
| [ ] | [CORE-05](CORE-05-bildspel-utan-timeout-och-overlappande-hamtningar.md) | Unsplash/Reddit-bildspel saknar timeout, kan köra överlappande hämtningar och laddar originalbilder i RAM | Flutter-kärna |
| [ ] | [CORE-06](CORE-06-watch-next-postercache-vaxer-och-fel-provas-aldrig-om.md) | Watch Next – postercachen växer utan gräns och misslyckade affischer prövas aldrig igen | Flutter-kärna |
| [ ] | [HA-04](HA-04-stream-errors-frozen-live.md) | Tappad kameraström visar fryst bild med "LIVE", ingen återanslutning; specialtecken i lösenord bryter | Home Assistant/mediapanel |
| [ ] | [HA-06](HA-06-notice-listener-auth-and-config-changes.md) | Notislyssnaren försöker om ogiltig token för evigt och märker inte ändrad adress/token | Home Assistant/mediapanel |
| [ ] | [HA-07](HA-07-spurious-notices-from-unavailable.md) | Falska sensornotiser när en sensor går från "unavailable" till "on" (HA-omstart, integration laddas om) | Home Assistant/mediapanel |
| [ ] | [HA-08](HA-08-states-polling-heavy-and-racy.md) | Panelen hämtar hela /api/states var 4:e sekund utan skydd mot överlappande svar | Home Assistant/mediapanel |
| [ ] | [HA-09](HA-09-token-in-webview-storage-and-backup.md) | HA-token kopieras i klartext till WebView-lagringen, raderas aldrig och följer med i backup | Home Assistant/mediapanel |
| [ ] | [LNK-03](LNK-03-overtagen-anslutning-laecker-kodare.md) | När en ny TV-anslutning tar över stoppas inte den gamla källan – kodare, ytor och drain-trådar läcker | Tazama Link |
| [ ] | [LNK-04](LNK-04-ingen-keepalive-omanslutning-var-8-sekund.md) | Ingen keepalive – TV:n återansluter var 8:e sekund när telefonen är pausad, och telefonen märker inte en försvunnen TV | Tazama Link |
| [ ] | [LNK-05](LNK-05-obegransade-tradar-fore-autentisering.md) | En tråd per inkommande anslutning före autentisering – vem som helst på nätet kan tömma minnet i launchern och i Tazama Link | Tazama Link |
| [ ] | [UI-02](UI-02-desktop-additem-home-page-shift.md) | Ny sida från "Add widget" flyttar hemsidan till fel sida | Flutter-UI |
| [ ] | [UI-03](UI-03-desktop-pages-json-robustness.md) | desktop_pages tål inte trasig JSON och "spökwidgetar" låser en sida | Flutter-UI |
| [ ] | [UI-04](UI-04-blur-snapshot-fullres-and-stale.md) | Taskbarens blur-snapshot avkodar bakgrunden i full upplösning och kan fastna på gammal bakgrund | Flutter-UI |
| [ ] | [UI-05](UI-05-desktop-live-backdrop-blur.md) | Skrivbordets "Blur"-stil kör levande BackdropFilter per widget varje frame | Flutter-UI |
| [ ] | [UI-06](UI-06-desktop-ha-polling.md) | Skrivbordet hämtar alla Home Assistant-tillstånd var 5:e sekund, överlappande och utan backoff | Flutter-UI |
| [ ] | [UI-07](UI-07-clock-not-minute-aligned.md) | Klockan i statusraden och på skrivbordet kan ligga upp till en minut efter | Flutter-UI |

## Low

| Done | ID | Title | Area |
| --- | --- | --- | --- |
| [ ] | [AND-09](AND-09-sma-fel-och-stadning-native.md) | Småfel och städning i native-koden (tillgänglighetstjänst, metodkanal, dialog) | TV-app native |
| [ ] | [BLD-06](BLD-06-bygg-konfiguration-abi-minify-och-sdk-nivaer.md) | Byggkonfiguration: onödiga ABI:er, osignerat fallback, död kod, SDK-nivåer | Build/CI |
| [ ] | [BLD-07](BLD-07-adb-skript-saknar-verifiering-och-har-personuppgifter.md) | adb-skripten: ingen kontrollsumma, fel APK-fallback, IP-adresser i kommentarer | Build/CI |
| [ ] | [BLD-08](BLD-08-arc-och-flauncher-rester-i-repot.md) | Arc/FLauncher-rester: pubspec, kanalnamn, tester, licensrubriker | Build/CI |
| [ ] | [CORE-07](CORE-07-databas-migreringar-och-arc-rester.md) | Småfel i kärnan – otestade DB-migreringar v6-v10, SQLite på huvudisolaten och Arc-rester | Flutter-kärna |
| [ ] | [HA-10](HA-10-url-and-error-handling-nits.md) | Småfel i URL-hantering och felvisning för Home Assistant | Home Assistant/mediapanel |
| [ ] | [LNK-06](LNK-06-servrarnas-livscykel-kantfall.md) | Livscykel-kantfall i Link-servrarna – läckt port/NSD-registrering, ingen omstart efter nätfel, fel socket stängs | Tazama Link |
| [ ] | [LNK-07](LNK-07-protocol-md-avviker-fran-koden.md) | PROTOCOL.md avviker från koden och en gammal scrcpy-kommentar ligger kvar i manifestet | Tazama Link |
| [ ] | [UI-08](UI-08-async-mounted-robustness.md) | Saknade mounted-kontroller och try/finally i asynkrona UI-flöden (skrivbord, AppCard, taskbar) | Flutter-UI |
| [ ] | [UI-09](UI-09-ui-dead-code-arc-leftovers.md) | Död kod och Arc-rester i UI (AppCard-highlight, CachedBlurLayer, fasta inställningar) | Flutter-UI |

## Overlaps and dependencies

- **BLD-04** (CI runs no tests) and **CORE-07** (untested DB migrations v6–v10) overlap: CORE-07 owns the migration fixes and schema dumps, BLD-04 owns adding `flutter analyze`/`flutter test` to CI.
- **AND-07** (PIN in backup) and **HA-09** (HA token in WebView storage and backup) both want `allowBackup` off or backup rules; do the manifest change once.
- **HA-08** (panel polls `/api/states`) and **UI-06** (desktop polls `/api/states`) should share one cached, non-overlapping states fetch in `HomeAssistantService`.
- **CORE-03** (wallpaper rebuilt too often) makes **UI-04** and **UI-05** (blur cost) worse; fix CORE-03 first.
- **LNK-01**, **LNK-02** and **LNK-05** all change the Link handshake; do them together and bump the protocol version in `camera-app/PROTOCOL.md` (LNK-07).
- **BLD-02** (TV and Link APK in the same release) affects the asset name filter in `PhoneCameraActivity.java` and **CORE-04** (self-updater picks the wrong APK).

## Suggested batches

1. Link security: LNK-01, LNK-02, LNK-05, LNK-07.
2. Web shortcuts and launch path: AND-01, AND-02, AND-03, AND-08.
3. Media panel and cameras: HA-01, HA-02, HA-03, HA-04, HA-05.
4. Main-thread work on the weak device: AND-05, AND-06, HA-08, UI-06.
5. Wallpaper and blur cost: CORE-03, UI-01, UI-04, UI-05.
6. Signing and releases: BLD-01, BLD-02, BLD-03, BLD-05, CORE-04.
7. Launcher data: CORE-01, CORE-02, UI-02, UI-03, CORE-07, BLD-04.
8. The rest (medium/low) one area at a time.
