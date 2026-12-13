# HA-09: HA-token kopieras i klartext till WebView-lagringen, raderas aldrig och följer med i backup

> Skapad: 2026-12-10
> Status: **DONE** (PR #47)
> Allvarlighet: **medium**
> Område: Home Assistant/mediapanel
> Källa: kodgranskning 2026-12-10, se `README.md` i den här mappen
> Granskad commit: a752fe7

## ▶ BÖRJA HÄR

1. `../PROJECT.md`, `../../AGENT.md`, `../../STATUS.md`
2. `lib/home_assistant/dashboard.dart:22-44` (injektion av `hassTokens`)
3. `lib/home_assistant/home_assistant_service.dart:220-236` (`setToken`, `disconnect`)
4. `android/app/src/main/AndroidManifest.xml:75-78` (`allowBackup`, `fullBackupContent`)

**Nästa steg:** Bekräfta med `adb shell run-as com.jryolsn.tazama ls app_webview/Default/Local\ Storage/leveldb` (debug-bygge) att tokenen ligger där efter att dashboarden öppnats.

## Problem

Token och RTSP-adresser lagras korrekt krypterat (`FlutterSecureStorage` med `encryptedSharedPreferences: true`, `home_assistant_service.dart:43-46`, `media_panel_service.dart:44-46`; ingen hårdkodad nyckel, Keystore-hanterad). Men:

1. **Klartextkopia i WebView.** `HomeAssistantDashboard` skriver den långlivade tokenen till `localStorage.hassTokens` på HA-ursprunget (`dashboard.dart:26-38`) med `expires` år 2100. Chromium lagrar `localStorage` okrypterat i `app_webview/Default/Local Storage/leveldb/`. Den långlivade tokenen (ofta en admin-token, giltig i 10 år) ligger alltså i klartext på disk.
2. **Överlever "Disconnect" och tokenbyte.** `disconnect()` och `setToken()` raderar bara säker lagring. Ingenting rensar WebView-lagringen (`clearLocalStorage` används ingenstans i `lib/`). Användaren tror att TV:n är bortkopplad, men dashboard-sessionen och tokenen ligger kvar.
3. **Backup.** Manifestet har `android:allowBackup="true"` och `android:fullBackupContent="true"`. Auto Backup tar med `app_webview` (skapad via `getDir`) och därmed tokenen i klartext till Google-kontots backup. Samtidigt tas `FlutterSecureStorage`-filen med men inte Keystore-nyckeln; efter återställning på en ny enhet går den inte att dekryptera (känt problem med EncryptedSharedPreferences). `_loadSecrets()` fångar felet tyst (`:152-164`), så HA ser bara "inte konfigurerat" ut. Om även `write` kastar efter återställning går det inte att spara en ny token (behöver verifieras på TV).

## Berörda filer

- `lib/home_assistant/dashboard.dart:22-44` — tokeninjektion
- `lib/home_assistant/home_assistant_service.dart:152-164, 220-236` — läsning/radering av hemligheter
- `android/app/src/main/AndroidManifest.xml:75-78` — backupinställningar

## Så reproducerar du

1. Debug-bygge: koppla HA, öppna dashboarden en gång.
2. `adb shell run-as com.jryolsn.tazama sh -c 'grep -rl access_token app_webview'` -> träff.
3. Välj Disconnect i HA-inställningarna, kör samma kommando igen -> fortfarande träff.

## Åtgärd steg för steg

1. Lägg till en metod i native (`MainActivity`/`QuickPanelActivity`-kanalen) eller använd `webview_flutter`: `WebViewController().clearLocalStorage()` + `WebViewCookieManager().clearCookies()`; anropa den från `disconnect()` och när `setToken()`/`setUrl()` ändrar värdet. Observera att dashboarden körs i snabbpanelens motor men inställningarna i huvudmotorn; WebView-lagringen är gemensam per process, så det räcker att rensa från huvudmotorn.
2. Överväg att begränsa livstiden: sätt `expires` till t.ex. nu + 1 h i `hassTokens` och skriv om den vid varje öppning (det görs redan), så att en kvarlämnad kopia åtminstone inte ser giltig ut för frontend. Tokenen i sig är dock fortfarande giltig; punkt 1 är huvudåtgärden.
3. Lägg till `res/xml/backup_rules.xml` (och `data_extraction_rules.xml` för Android 12+) som exkluderar `sharedpref/FlutterSecureStorage.xml` och domänen `root` `app_webview/`, och peka `android:fullBackupContent`/`android:dataExtractionRules` på dem. Alternativt `allowBackup="false"` om backup inte är en uttalad funktion.
4. I `_loadSecrets()`: om läsningen kastar, logga med `debugPrint` och sätt `_error` så att inställningssidan kan visa "Sparad token kunde inte läsas, ange den igen".

## Acceptanskriterier

- [ ] Efter Disconnect finns ingen `access_token` kvar under `app_webview`.
- [ ] Backup innehåller varken säker lagring eller WebView-data.
- [ ] Oläsbar säker lagring ger ett synligt meddelande i inställningarna, inte tyst "inte konfigurerat".

## Så testar vi

- [ ] Manuellt med debug-bygge: stegen under "Så reproducerar du" ger ingen träff efter Disconnect.
- [ ] `adb shell bmgr backupnow com.jryolsn.tazama` + inspektera backup (eller `adb backup` på äldre enhet) att exkluderingen gäller.
- [ ] Enhetstest: fejka `FlutterSecureStorage.read` som kastar; verifiera att `error` sätts.
