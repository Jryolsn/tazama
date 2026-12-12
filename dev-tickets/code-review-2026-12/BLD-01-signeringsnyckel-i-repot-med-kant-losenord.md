# BLD-01: Signeringsnyckeln ligger i repot med lösenordet `android`

> Skapad: 2026-12-10
> Status: **WAITING** (kod klar i PR #37; repo-ägaren kör `tools/signing/create-release-key.sh` en gång)
> Allvarlighet: **high**
> Område: Build/CI
> Källa: kodgranskning 2026-12-10, se `README.md` i den här mappen
> Granskad commit: a752fe7

## ▶ BÖRJA HÄR

1. `../PROJECT.md`, `../../AGENT.md`, `../../STATUS.md`
2. `android/app/build.gradle:96-103`, `camera-app/app/build.gradle:18-24`, `.github/workflows/build-apk.yml:1-8`

**Nästa steg:** Bestäm nyckelrotation (alternativ B nedan) och skriv in beslutet i `PROJECT.md` innan något ändras i workflow.

## Problem

Både TV-appen och Tazama Link signeras med `android/app/sideload.keystore`, incheckad i git (trots `*.keystore` i `.gitignore`, filen är tvångsinlagd) med `storePassword 'android'`, `keyPassword 'android'`, alias `sideload` (`android/app/build.gradle:96-103`, `camera-app/app/build.gradle:19-24`). Vem som helst som kan klona repot kan alltså bygga en APK med samma paketnamn (`com.jryolsn.tazama`) och samma signatur. Android accepterar den som uppdatering över den riktiga appen. Tazama är launcher, har tillgänglighetstjänst, overlay, PIN-lås och Home Assistant-token, så en skadlig "uppdatering" som landar via adb, en delad APK-fil eller ett felklickat Obtainium-flöde ger full åtkomst utan att något varnar. Repot är publikt (GPL), så nyckeln är i praktiken publik.

Fallback i gradle: om varken `local.properties`, `upload-keystore.jks` eller `SIDELOAD_SIGNING=true` finns blir `signingConfigs.release` tom och release-bygget osignerat utan tydligt fel (se BLD-06).

## Berörda filer

- `android/app/sideload.keystore` — nyckeln
- `android/app/build.gradle:84-104` — signingConfigs.release
- `camera-app/app/build.gradle:17-31` — samma nyckel för Link
- `.github/workflows/build-apk.yml:92-97` — `SIDELOAD_SIGNING: "true"`

## Så reproducerar du

1. `keytool -list -keystore android/app/sideload.keystore -storepass android` visar aliaset `sideload`.
2. Bygg valfri APK med `applicationId com.jryolsn.tazama`, signera med nyckeln och `adb install -r`: installeras över den riktiga appen med data kvar.

## Åtgärd steg för steg

Byta nyckel rakt av går INTE: Android vägrar uppdatera över en APK med annan signatur och Obtainium kan inte avinstallera, så TV:erna skulle behöva avinstalleras (data och PIN förloras). Praktisk väg som behåller Obtainium-uppdateringar:

A. (minimum, noll risk) Behåll nyckeln men skriv ner hotmodellen i `PROJECT.md`: skyddet är enbart att angriparen måste få APK:n till TV:n. Ta bort falsk trygghet: kommentarer som säger "non-secret" är redan korrekta.

B. (rekommenderad) Rotera med APK Signature Scheme v3 lineage (Android 9+, TV:erna kör Android 14):
   1. Skapa ny nyckel lokalt: `keytool -genkeypair -v -keystore tazama-release.jks -alias tazama -keyalg RSA -keysize 4096 -validity 10000`. Lägg den som base64 i GitHub Secrets (`TAZAMA_KEYSTORE_B64`, `TAZAMA_KEYSTORE_PASS`, `TAZAMA_KEY_PASS`). Checka aldrig in den.
   2. Skapa lineage: `apksigner rotate --out tazama.lineage --old-signer --ks android/app/sideload.keystore --ks-pass pass:android --new-signer --ks tazama-release.jks`. Lineage-filen innehåller bara publika data och kan checkas in.
   3. I CI: bygg som idag (osignerad eller sideload-signerad) och kör sedan `apksigner sign --lineage tazama.lineage --next-signer ...` med gamla nyckeln som `--ks` och nya som `--next-signer`. APK:n är då giltig för båda; installerade TV:er (gamla nyckeln) uppdateras som vanligt, och rotationen blir bindande på enheten.
   4. Efter att alla TV:er (huvud + test) och telefonen fått en lineage-signerad version: släpp gamla nyckeln ur nästa version så att nya nyckeln bara finns i secrets. Gamla nyckeln kan inte längre signera uppdateringar på de enheterna.
   5. Länka Link (`camera-app`) på samma sätt.
C. Fallback: om rotation inte vill fungera på boreal, acceptera A och dokumentera att nyckeln är offentlig.

Håll fast vid: samma `applicationId` och att `versionCode` fortsätter öka (BLD-03). Rotationen bör testas på test-TV:n först (dev-bygge), inte huvud-TV:n.

## Acceptanskriterier

- [ ] Beslut A eller B nedtecknat i `dev-tickets/PROJECT.md`.
- [ ] (B) Release-APK:er verifieras med `apksigner verify --print-certs -v` och visar lineage.
- [ ] Test-TV uppdateras via Obtainium från sideload-signerad till lineage-signerad utan avinstallation.
- [ ] Ingen privat nyckel eller lösenord i git.

## Så testar vi

- [ ] Manuellt: installera senaste dev-bygge på test-TV, släpp rotationsbygge, låt Obtainium uppdatera, kontrollera att inställningar och PIN finns kvar.
- [ ] CI-steg som kör `apksigner verify` och failar om certifikat saknas.
