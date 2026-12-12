# AND-07: App-låsets PIN är svagt skyddad: säkerhetskopieras, snabb hash och försöksgräns som nollställs

> Skapad: 2026-12-10
> Status: **DONE** (PR #47, kontrollera PIN-tid och gammal PIN på TV)
> Allvarlighet: **medium**
> Område: TV-app native
> Källa: kodgranskning 2026-12-10, se `README.md` i den här mappen
> Granskad commit: a752fe7

## ▶ BÖRJA HÄR

1. `../PROJECT.md`, `../../AGENT.md`, `../../STATUS.md`
2. `android/app/src/main/AndroidManifest.xml:73-80` (`allowBackup`, `fullBackupContent`)
3. `android/app/src/main/java/com/leanbitlab/ltvL/AppLockStore.java:85-111, 140-147`
4. `android/app/src/main/java/com/leanbitlab/ltvL/PinActivity.java:50-53, 311-316, 384-394`

**Nästa steg:** Lägg till `android:dataExtractionRules`/`fullBackupContent`-regler som utesluter `arc_app_lock.xml` (och säkra lagringen), eller sätt `allowBackup="false"`.

## Problem

1. **Backup:** manifestet har `android:allowBackup="true"` och `android:fullBackupContent="true"` utan regler. Då följer `shared_prefs/arc_app_lock.xml` (salt + hash + låst-lista + typ) med i Googles molnbackup och vid enhetsöverföring. Med 4 siffror (10 000 kombinationer) och en enda SHA-256-runda (`AppLockStore.hash`, rad 140-147) knäcks PIN:en på millisekunder av den som får tag i backupen. Mönster (4-8 tryck av 5 tecken) ger högst ~490 000 kombinationer – lika snabbt. Samma backup innehåller `FlutterSharedPreferences` och appdatabasen. Projektet använder `flutter_secure_storage` för HA-token; dess krypterade prefs utan tillhörande Keystore-nyckel kan ge läsfel efter återställning (behöver verifieras på TV).
2. **Försöksgräns i minnet:** `failedTries` och `blockedUntil` i `PinActivity` (rad 52-53) är `static` och nollställs när processen dör. Spärren är fast 30 s efter var 5:e fel utan upptrappning, så hela PIN-rymden kan prövas på ca 17 h vid fjärrkontrollen (behöver verifieras: hur lätt barn/gäster kan döda processen, t.ex. via snabbinställningar/lågt minne).
3. Under spärren visar `press()` (rad 313-315) meddelandet men räknar ner först vid nästa tryck; ingen nedräkning visas automatiskt (kosmetiskt).

## Berörda filer

- `android/app/src/main/AndroidManifest.xml:73-80` — backup-inställningar
- `android/app/src/main/java/com/leanbitlab/ltvL/AppLockStore.java:85-111, 140-147` — lagring och hash
- `android/app/src/main/java/com/leanbitlab/ltvL/PinActivity.java:50-53, 311-316, 384-394` — försöksgräns

## Så reproducerar du

1. Sätt en PIN. `adb shell bmgr backupnow com.jryolsn.tazama` (med molnbackup aktiv) och kontrollera i backup-transporten att `arc_app_lock.xml` ingår (behöver verifieras på TV).
2. Ange fel PIN 5 gånger, döda processen (`adb shell am kill com.jryolsn.tazama` eller låg-minne), öppna låst app igen: nya 5 försök direkt.

## Åtgärd steg för steg

1. Skapa `res/xml/backup_rules.xml` (Android ≤ 11) och `res/xml/data_extraction_rules.xml` (Android 12+) som utesluter `sharedpref` `arc_app_lock.xml`, `FlutterSecureStorage.xml` (eller den fil `flutter_secure_storage` använder) och `arc_vpn_guard.xml`. Peka på dem med `android:fullBackupContent="@xml/backup_rules"` och `android:dataExtractionRules="@xml/data_extraction_rules"`. Alternativt `allowBackup="false"` om backup inte behövs alls.
2. Byt hash till PBKDF2 (`SecretKeyFactory.getInstance("PBKDF2WithHmacSHA256")`, t.ex. 50 000 iterationer – mät på "boreal", mål < 300 ms) och spara en versionsnyckel (`pin_hash_v`). I `checkPin`: om gammal version och rätt PIN, räkna om och spara ny hash (migrering utan att användaren märker något).
3. Spara `failedTries` och `blockedUntil` i `arc_app_lock`-prefs (som väggklocka, `System.currentTimeMillis()`, eftersom `elapsedRealtime` nollställs vid omstart). Trappa upp spärren: 30 s, 1 min, 5 min, 15 min.
4. Visa nedräkning med `handler.postDelayed` medan spärren gäller.

## Acceptanskriterier

- [ ] App-låsets prefs ingår inte i backup/enhetsöverföring.
- [ ] PIN lagras med långsam KDF; befintliga PIN fungerar efter uppdatering.
- [ ] Försöksgränsen överlever processdöd och trappas upp.

## Så testar vi

- [ ] Enhetstest i JVM (Robolectric om det finns, annars ren Java-test av hash/migrering) för `AppLockStore.checkPin` med gammal och ny hash.
- [ ] Manuellt på test-TV:n: fel PIN 5 ggr, döda processen, försök igen → fortfarande spärrad.
- [ ] Mät tid för `checkPin` på "boreal".
