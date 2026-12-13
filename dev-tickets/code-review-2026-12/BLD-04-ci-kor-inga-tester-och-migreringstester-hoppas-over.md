# BLD-04: CI kör varken analys eller tester; migreringstester skippade

> Skapad: 2026-12-10
> Status: **DONE** (PR #52)
> Allvarlighet: **medium**
> Område: Build/CI
> Källa: kodgranskning 2026-12-10, se `README.md` i den här mappen
> Granskad commit: a752fe7

## ▶ BÖRJA HÄR

1. `../PROJECT.md`, `../../AGENT.md`, `../../STATUS.md`
2. `.github/workflows/build-apk.yml:74-98`, `test/database_migration_test.dart:38,84,129,174`, `test/flauncher_channel_test.dart:29`

**Nästa steg:** Lägg ett `check`-jobb (analyze + test) som bygget beror på, efter att den kända failande `focus_aware_app_bar_test` är fixad eller markerad.

## Problem

- Workflow kör bara `flutter pub get` och `flutter build apk` (rad 93-97). Varken `flutter analyze` eller `flutter test` körs, så varje push till dev/main publiceras som release utan någon testgrind, och en TV-uppdatering via Obtainium är den enda "testen".
- Fyra migreringstester är `skip:` ("Legacy v5 migration verifier test (current DB schema is v10)"): `test/database_migration_test.dart:38,84,129,174`. `schemaVersion` är 10 (`lib/database.dart:100`), `drift_schemas/` och `test/generated_migrations/` slutar på v5. Migreringarna v5→v10 (där användardata som kategorier, appar och desktop-sidor ligger) saknar alltså verifiering helt, och att databasen bryts vid uppdatering är en av de allvarligaste felen för en launcher (CORE-07 tar själva migreringarna).
- `test/flauncher_channel_test.dart` använder kanalnamnet `me.efesser.flauncher/method`, vilket fortfarande stämmer med koden (`lib/flauncher_channel.dart:24`), men testet täcker få av metoderna i den nuvarande kanalen.
- Känt: `focus_aware_app_bar_test` felar redan. Ett rött test som ingen bryr sig om gör att nya fel inte syns.

## Berörda filer

- `.github/workflows/build-apk.yml` — saknar test-jobb
- `test/database_migration_test.dart` — 4 skippade tester
- `drift_schemas/`, `test/generated_migrations/` — end at v5
- `test/widgets/focus_aware_app_bar_test.dart` — felande

## Så reproducerar du

1. `grep -rn "skip:" test`.
2. Läs workflow: inget `flutter test`-steg.

## Åtgärd steg för steg

1. Fixa eller tillfälligt `skip`-markera `focus_aware_app_bar_test` med ärendereferens så att sviten är grön.
2. Generera scheman v6-v10: `dart run drift_dev schema dump lib/database.dart drift_schemas/` (kommandot kan skilja, se drift-versionen i pubspec.lock) och `dart run drift_dev schema generate drift_schemas/ test/generated_migrations/`. Skriv om de fyra testerna till v5→v10 plus nyaste, ta bort `skip`.
3. Nytt jobb i workflow, före `tv`: checkout, setup-java, flutter-action, `flutter pub get`, `flutter analyze --no-fatal-infos`, `flutter test`. Låt `tv` och `link` `needs: [plan, check]` bara för dev/main (feature-grenar får köra parallellt).
4. Cacha pub (`flutter-action` har `cache: true`).

## Acceptanskriterier

- [ ] `flutter test` grönt lokalt och i CI.
- [ ] Inga `skip:` utan öppet ärende.
- [ ] Release publiceras inte om testjobbet faller.

## Så testar vi

- [ ] Bryt ett test avsiktligt på en gren, se att CI blir rött och ingen release skapas.
