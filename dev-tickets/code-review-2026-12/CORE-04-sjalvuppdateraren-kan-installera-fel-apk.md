# CORE-04: Självuppdateraren kan välja fel APK (Tazama Link) och saknar timeout, storleks- och integritetskontroll

> Skapad: 2026-12-10
> Status: **DONE** (PR #52)
> Allvarlighet: **medium**
> Område: Flutter-kärna
> Källa: kodgranskning 2026-12-10, se `README.md` i den här mappen
> Granskad commit: a752fe7

## ▶ BÖRJA HÄR

1. `../PROJECT.md`, `../../AGENT.md`, `../../STATUS.md`
2. `lib/providers/update_service.dart:33-72` (`isAbiSplitApk`, `pickReleaseApk`), `:148-182` (`downloadApk`), `:192-252` (`_fetchLatestStableRelease`)
3. `.github/workflows/build-apk.yml:95-160` (vilka APK:er som laddas upp), `lib/widgets/settings/settings_panel_page.dart:131-230` (anroparen)

**Nästa steg:** lägg till ett test i `test/providers/update_service_test.dart` med assets `tazama-1.2.0-armeabi-v7a.apk` och `tazama-camera-1.2.0-arm64-v8a.apk` i omvänd ordning och kontrollera att TV-APK:n väljs (misslyckas idag).

## Problem

Uppdateraren är avstängd i CI-byggen (`kEnableSelfUpdater` är `false` utan `--dart-define=ENABLE_SELF_UPDATER=true`, `lib/build_flags.dart:1`), så felet är latent – men den som slår på flaggan får följande:

1. **Fel APK väljs.** Release-flödet laddar upp `tazama-<v>-armeabi-v7a.apk` och `tazama-camera-<v>-arm64-v8a.apk` (`build-apk.yml:101,132`). Båda är ABI-splittar, så `pickReleaseApk` hittar ingen universal-APK och tar *första* splitten i GitHubs asset-ordning. Den ordningen är uppladdningsordning, och `gh release create` laddar upp parallellt – den kan bli telefonappen Tazama Link (annat paket, arm64). På en armeabi-v7a-TV (boreal) ger det "App not installed", eller i värsta fall installeras telefonappen på TV:n. Ingen hänsyn tas till enhetens ABI eller paketnamn.
2. **Ingen timeout.** Varken API-anropet (rad 198) eller nedladdningen (rad 156-177) har `connectionTimeout`/`.timeout`. På ett hängande nät står progressdialogen kvar för evigt; användaren kan bara trycka Back.
3. **Ingen kontroll av innehållet.** Ingen jämförelse med assetens `size` eller en publicerad SHA-256, inget `Content-Length`-check. Ett avbrutet `response.pipe` lämnar en halv fil i `updates/`, och en senare installation av samma namn kan använda den. Android kontrollerar signaturen vid uppdatering av samma paket, vilket skyddar mot främmande kod, men inte mot fallet i punkt 1 (annat paket).
4. **Filnamnet kommer från servern:** `File("${updatesDirectory.path}/$fileName")` med `apkName` direkt från JSON. GitHub tillåter inte `/` i assetnamn, men namnet bör ändå saneras.
5. **Gamla APK:er tas aldrig bort** ur `files/updates/` – varje uppdatering lägger ~20-40 MB på en enhet med lite lagring.
6. User-Agent är fortfarande `ArcLauncher-Updater` (rad 158, 201) och doc-kommentarerna nämner `arclauncher-1.0.5.apk` (rad 33-34).

## Berörda filer

- `lib/providers/update_service.dart:33-72` — val av asset
- `lib/providers/update_service.dart:148-182` — nedladdning
- `lib/providers/update_service.dart:192-252` — release-API
- `.github/workflows/build-apk.yml:95-160` — vilka filer som publiceras

## Så reproducerar du

1. Bygg med `--dart-define=ENABLE_SELF_UPDATER=true` och en lägre `version` än senaste release.
2. Inställningar -> Allmänt -> Sök efter uppdatering, ladda ner.
3. Beroende på asset-ordning öppnas installeraren med Tazama Link-APK:n (kontrollera `files/updates/` via `adb shell run-as com.jryolsn.tazama ls files/updates`).

## Åtgärd steg för steg

1. I `pickReleaseApk`: ta emot önskad ABI (från ny kanalmetod som returnerar `Build.SUPPORTED_ABIS`, eller hårdkoda `armeabi-v7a` som fallback) och ett obligatoriskt prefix. Välj bara assets som matchar `^tazama-\d[^/]*\.apk$` (utesluter `tazama-camera-`), helst universal, annars exakt rätt ABI. Returnera `null` om inget matchar – välj aldrig "första bästa".
2. Läs assetens `size` och spara i `UpdateResult`. Efter nedladdning: jämför fil-längd med `size`; vid avvikelse radera filen och kasta.
3. Skriv till `<namn>.part`, `rename` först när allt är klart; radera `.part` i `catch`.
4. Sätt `httpClient.connectionTimeout = Duration(seconds: 15)` och lägg `.timeout(...)` på `request.close()` och API-svaret; för nedladdningen en inaktivitetstimeout på strömmen (`response.timeout(Duration(seconds: 30))`).
5. Sanera filnamn: `p.basename(apkName)` och kräv `.apk`.
6. Rensa `updates/` på alla filer utom den nya innan nedladdning.
7. Byt User-Agent till `Tazama-Updater` och uppdatera kommentarerna.
8. Valfritt (bättre): publicera `SHA256SUMS` i release-flödet och verifiera hashen före `installApk`.

## Acceptanskriterier

- [ ] `pickReleaseApk` väljer aldrig `tazama-camera-*.apk` eller en APK för fel ABI, oavsett ordning.
- [ ] Avbruten/hängande nedladdning ger felmeddelande inom rimlig tid och lämnar ingen fil kvar.
- [ ] `files/updates/` innehåller högst en APK efter en lyckad nedladdning.

## Så testar vi

- [ ] Enhetstester för `pickReleaseApk` med båda asset-ordningarna, med bara arm64-split, och med universal + splittar.
- [ ] Manuellt på TV med flaggan påslagen: kör uppdatering, dra ur nätverket mitt i nedladdningen, kontrollera felmeddelande och tom `updates/`.
