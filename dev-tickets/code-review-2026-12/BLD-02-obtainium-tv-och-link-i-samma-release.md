# BLD-02: TV- och Link-APK i samma release: Obtainium kan välja fel fil

> Skapad: 2026-12-10
> Status: **DONE** (PR #52)
> Allvarlighet: **medium**
> Område: Build/CI
> Källa: kodgranskning 2026-12-10, se `README.md` i den här mappen
> Granskad commit: a752fe7

## ▶ BÖRJA HÄR

1. `../PROJECT.md`, `../../AGENT.md`, `../../STATUS.md`
2. `.github/workflows/build-apk.yml:99-101,130-133,145-157`, `tools/tv/newest_apk.py:11-16`

**Nästa steg:** Dokumentera Obtainium-filter (regex) per enhet i `README.md` och `tools/tv/README.md`, och lägg ABI/appnamn i en av filnamnen som inte kan förväxlas.

## Problem

Varje dev/main-release innehåller två APK:er med olika paket:
- `tazama-<ver>-armeabi-v7a.apk` (TV-launchern)
- `tazama-camera-<ver>-arm64-v8a.apk` (Tazama Link, telefon)

Arbetsflödets kommentar (rad 9-11) förlitar sig på att Obtainium väljer rätt APK utifrån ABI i filnamnet. Det håller för TV (32-bitars userland, kan inte köra arm64-filen), men inte åt andra hållet: en 64-bitars telefon kan installera `armeabi-v7a`-APK:n, och Obtainiums standardval bland flera APK:er är inte garanterat arm64. Resultat: telefonen kan få TV-launchern installerad i stället för Link (signerad med samma nyckel, så Android klagar inte). Även `tools/tv/newest_apk.py:14-16` faller tillbaka på första APK:n i releasen om ingen `armeabi-v7a` finns, vilket kan bli Link-APK:n.

Release-titel och taggen är gemensamma, så Obtainiums versionsjämförelse för de två apparna är kopplad: en release där bara en APK byggdes (feature-branch-logiken i `plan` hindrar det för dev/main, men inte vid manuell omkörning) lämnar den andra appen utan fil.

## Berörda filer

- `.github/workflows/build-apk.yml:101,132` — filnamn
- `tools/tv/newest_apk.py:11-16` — fallback till första APK
- `README.md`, `tools/tv/README.md` — saknar Obtainium-filterrecept

## Så reproducerar du

1. Lägg `https://github.com/Jryolsn/tazama` i Obtainium på en 64-bitars telefon utan filter.
2. Se vilken APK som föreslås (behöver verifieras på telefonen; beteendet beror på Obtainium-version).

## Åtgärd steg för steg

1. Gör filnamnen entydiga: `tazama-tv-<ver>-armeabi-v7a.apk` och `tazama-link-<ver>.apk` (utan ABI-ord, eftersom Link inte har några native libs; ABI-orden gör att den ser ut som arm64-bygge).
2. Dokumentera Obtainium-inställning "Filter APKs by regular expression": TV `^tazama-tv-.*\.apk$`, telefon `^tazama-link-.*\.apk$`. Dokumentera att test-TV:n ska ha "Include prereleases" på, huvud-TV:n av.
3. `newest_apk.py`: ta bort fallbacken till `apks[0]` (misslyckas hellre med tydligt fel) och matcha `tazama-tv-`.
4. Uppdatera kommentaren överst i workflow och `camera-app/README.md`/`PROTOCOL.md` där filnamnet nämns (`grep -rn "arm64-v8a" .`), samt `PhoneCameraActivity.java:696,795-796` som bygger nedladdningslänk och filter-text för Link (kontrollera att länken följer nya namnet).

## Acceptanskriterier

- [ ] Ingen APK i en release kan matchas av båda filtren.
- [ ] Länken i `PhoneCameraActivity` pekar på existerande asset.
- [ ] `tools/tv/setup-tv.sh` hämtar TV-APK:n, aldrig Link.

## Så testar vi

- [ ] Kör workflow på en feature-gren via `workflow_dispatch`, kontrollera artefaktnamn.
- [ ] Obtainium på telefon och TV med regex: rätt APK föreslås på båda.
