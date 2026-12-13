# BLD-08: Arc/FLauncher-rester: pubspec, kanalnamn, tester, licensrubriker

> Skapad: 2026-12-10
> Status: **DONE** (PR #49)
> Allvarlighet: **low**
> Område: Build/CI
> Källa: kodgranskning 2026-12-10, se `README.md` i den här mappen
> Granskad commit: a752fe7

## ▶ BÖRJA HÄR

1. `../PROJECT.md`, `../../AGENT.md`, `../../STATUS.md`
2. `pubspec.yaml:1-4`, `lib/flauncher_channel.dart:24`, `lib/quick_panel.dart:35`, `android/app/src/main/res/xml/arc_accessibility.xml`, `android/app/src/main/res/xml/screensaver.xml:3`

**Nästa steg:** Bestäm vilka rester som är avsiktliga (se AGENT.md: namespace `com.omeda.arc` ska stå kvar) och skriv listan i `PROJECT.md`.

## Problem

Verifierade rester (ingen användarsynlig text visar "Arc" förutom credit-texten, vilket är avsiktligt):

- `pubspec.yaml:1,2,4`: `name: flauncher`, `description: Flutter-based Android TV launcher.`, `version: 1.2.1+4128`. CI skriver över version via `--build-name/--build-number`, men lokala bygg och `package_info` på lokala bygg visar 1.2.1+4128 (kod 4128 är lägre än CI:s 5000+, så ett lokalt release-bygge går inte att installera över ett CI-bygge). `name: flauncher` styr alla `package:flauncher/...`-importer och `build.yaml:14`; byte är stor omskrivning, låt vara.
- Kanalnamn: `me.efesser.flauncher/method` (`lib/flauncher_channel.dart:24`, `lib/flauncher.dart:62`, `lib/providers/app_lock_service.dart:30`) och `arc/quick_panel` (`lib/quick_panel.dart:35`). Funktionellt ofarliga men bör vara en konstant på ett ställe (nu tre kopior av strängen) så att en framtida byte inte missar en.
- `android/app/src/main/res/xml/arc_accessibility.xml` (filnamn, kommentar "Arc: dim layer...", sträng `arc_accessibility_description`) och `screensaver.xml:3` hänvisar till `com.omeda.arc.MainActivity`. Kontrollera att beskrivningssträngen (visas i Android Inställningar > Tillgänglighet) inte säger "Arc"; `grep -rn arc_accessibility_description android/app/src/main/res/values*` (strängfilen hittades inte under `res/values/strings.xml`; sökväg behöver verifieras).
- `tools/tv/lib.sh:17-20` heter variablerna `ARC`, `ARC_REPO`, `ARC_HOME` (men värdena är Tazama).
- Tester: `test/database_migration_test.dart`, `test/flauncher_channel_test.dart` använder `me.efesser.flauncher` som testdata (ofarligt).
- Licensrubriker "FLauncher Copyright Étienne Fesser" i gradle-filer och tester: GPL kräver att de ligger kvar. Ändra inte.
- README, `NOTICE` och aboutdialogen (`app_en.arb:99`) krediterar Arc/LTvLauncher/FLauncher korrekt; behåll.

Inga omeda-/arclauncher-URL:er finns i användarsynliga strängar eller Dart-kod; bara i `tools/tv/README.md:28` (se BLD-07) och i README som upstream-länk (rätt).

## Berörda filer

- `pubspec.yaml:1-4`
- `lib/flauncher_channel.dart:24`, `lib/flauncher.dart:62`, `lib/providers/app_lock_service.dart:30`, `lib/quick_panel.dart:35`
- `android/app/src/main/res/xml/arc_accessibility.xml`, `screensaver.xml:3`
- `tools/tv/lib.sh:17-20`

## Så reproducerar du

1. `grep -rniE "omeda|arclauncher|flauncher" --include=*.dart --include=*.xml --include=*.gradle --include=*.yaml .`

## Åtgärd steg för steg

1. Sätt `version: 1.3.0+5000` och `description: Android TV launcher (Tazama)` i pubspec; `name` oförändrat.
2. Samla kanalnamnen i `lib/channels.dart` (const) och byt strängarna; behåll värdena (Java-sidan matchar dem).
3. Byt filnamn `arc_accessibility.xml` till `tazama_accessibility.xml` och uppdatera `@xml/`-referensen i manifestet och `arc_accessibility_description` i strängfilen, om texten säger Arc.
4. Döp om `ARC*`-variabler i `tools/tv/*`.
5. Lägg listan "avsiktliga upstream-rester" i `PROJECT.md`.

## Acceptanskriterier

- [ ] Ingen användarsynlig sträng nämner Arc/FLauncher utom credits.
- [ ] Kanalnamn definieras på ett ställe.
- [ ] Lokalt release-bygge kan installeras över CI-bygge (kod >= 5000).

## Så testar vi

- [ ] `flutter analyze` och `flutter test` efter ändringen.
- [ ] På TV: tillgänglighetstjänsten fortfarande aktiv efter uppdatering (tjänstnamnet i `enabled_accessibility_services` måste vara oförändrat; döp därför INTE om klassen, bara resursfilen).
