# BLD-06: Byggkonfiguration: onödiga ABI:er, osignerat fallback, död kod, SDK-nivåer

> Skapad: 2026-12-10
> Status: **DONE** (PR #52, delvis)
> Allvarlighet: **low**
> Område: Build/CI
> Källa: kodgranskning 2026-12-10, se `README.md` i den här mappen
> Granskad commit: a752fe7

## ▶ BÖRJA HÄR

1. `../PROJECT.md`, `../../AGENT.md`, `../../STATUS.md`
2. `android/app/build.gradle:42-45,66-72,84-104,111-134`, `android/app/proguard-rules.pro`, `camera-app/app/build.gradle:7-31`

**Nästa steg:** Lägg `--target-platform android-arm` i CI-bygget och ersätt den tysta osignerade fallbacken med ett tydligt fel.

## Problem

1. CI bygger release för arm64-v8a, armeabi-v7a och universal-APK (`splits.abi`, rad 120-133; `universalApk true`), men publicerar bara `*armeabi-v7a*` (workflow rad 101). Två tredjedelar av bygget (R8, dart AOT per ABI) kastas bort: längre CI-tid. Lägg `--target-platform android-arm` i `flutter build apk` och sätt `universalApk false` för CI. Obs: en framtida 64-bitars TV (sabrina 4K kör arm64 med 32-bitars userland? behöver verifieras på 4K-TV:n) kräver att arm64-APK:n publiceras; dokumentera valet.
2. Signering: ingen gren i `signingConfigs.release` (rad 84-104) matchar när `SIDELOAD_SIGNING` saknas och inga lokala nycklar finns; `signingConfig signingConfigs.release` pekar då på en tom config och bygget ger en osignerad APK eller ett kryptiskt fel. Lägg `else { throw new GradleException(...) }` eller fall tillbaka till debug-signering med tydlig logg lokalt.
3. Död kod: `secretProperties` (rad 42-45) läser `FLAUNCHER_*`-miljövariabler som aldrig används; upstream-rest. `org.jetbrains.kotlin.android` 1.9.22 är deklarerad i `settings.gradle` men ingen modul använder Kotlin. `proguard-rules.pro` har `-keep class io.flutter.** { *; }` (breda, motverkar krympning något, men Flutter-standard) och en avslutande `#` på `-dontwarn ...SplitCompatApplication#` som kan vara skrivfel (kontrollera att regeln parsas; R8 varnar annars).
4. Minify: TV-appen kör `minifyEnabled true` + `shrinkResources true`; Link har `minifyEnabled false` (liten app, men gms-scannern drar in mycket). Det finns inga keep-regler för våra egna Java-klasser som nås via reflektion eller manifest (manifestklasser behålls automatiskt). Risk: R8-fel visar sig bara i release på TV. Verifiera ett release-bygge på test-TV efter varje större beroendeuppdatering (`behöver verifieras på TV`).
5. SDK: `compileSdk 36`, `targetSdk 35` (hårdkodat), `minSdk` = `flutter.minSdkVersion` (följer Flutter, i dag 24), Link `minSdk 30`/`targetSdk 35`. `flutter_icons.min_sdk_android: 21` i pubspec är inkonsekvent. Målenheterna är Android 14, så targetSdk 35 är OK, men Android 15+ kräver edge-to-edge/foreground-service-typer; kontrollera `FOREGROUND_SERVICE_*`-rättigheterna för Link (FGS camera/mediaProjection finns) vid höjning till 36.
6. `android/gradle.properties`: `org.gradle.jvmargs=-Xmx3072m` kan ge OOM på runner med 7 GB vid parallell + R8; `android.nonFinalResIds=false`/`nonTransitiveRClass=false` är legacy.

## Berörda filer

- `android/app/build.gradle:42-45,84-104,120-133`
- `android/settings.gradle` — oanvänd Kotlin-plugin
- `android/app/proguard-rules.pro:7`
- `camera-app/app/build.gradle:7-31`
- `.github/workflows/build-apk.yml:93-101`

## Så reproducerar du

1. Kör CI-bygget och se tre APK:er i `build/app/outputs/flutter-apk/`, varav en publiceras.
2. Bygg lokalt utan `SIDELOAD_SIGNING`: osignerad release.

## Åtgärd steg för steg

1. Lägg `--target-platform android-arm` i workflow rad 94-97 och verifiera att `cp`-raden fortfarande hittar `*armeabi-v7a*`.
2. Ta bort `secretProperties`-blocket och Kotlin-pluginen; bygg om.
3. Lägg else-gren som kastar fel i `signingConfigs.release`.
4. Kontrollera `proguard-rules.pro:7` (ta bort efterställd `#`).
5. Sätt `minifyEnabled true` + `shrinkResources true` även för Link och testa pairing/stream på telefon, eller dokumentera varför inte.

## Acceptanskriterier

- [ ] CI bygger bara det som publiceras; APK-storleken oförändrad eller mindre.
- [ ] Release utan signering ger ett tydligt gradle-fel.
- [ ] Inga oanvända gradle-block kvar.

## Så testar vi

- [ ] `flutter build apk --release --flavor github --target-platform android-arm` lokalt med `SIDELOAD_SIGNING=true`; installera på TV, starta, öppna snabbpanel och Home Assistant.

## Utfall

2026-12-13, PR #52: CI bygger fortfarande arm64 och universal-APK, eftersom en snävare ABI-lista krockar med Flutter-pluginets `abiFilters`. Tazama Link minifieras fortfarande inte. `test/flauncher_test.dart` är skippad tills den skrivs om för taskbar-hemmet (se `STATUS.md`).
