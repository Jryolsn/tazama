# CORE-07: Småfel i kärnan – otestade DB-migreringar v6-v10, SQLite på huvudisolaten och Arc-rester

> Skapad: 2026-12-10
> Status: **DONE** (punkt 1–3 i PR #52, punkt 4 i PR #33)
> Allvarlighet: **low**
> Område: Flutter-kärna
> Källa: kodgranskning 2026-12-10, se `README.md` i den här mappen
> Granskad commit: a752fe7

## ▶ BÖRJA HÄR

1. `../PROJECT.md`, `../../AGENT.md`, `../../STATUS.md`
2. `lib/database.dart:99-150` (`schemaVersion`, `onUpgrade`), `:316-320` (`connect`)
3. `drift_schemas/` (bara `moor_schema_v1..v5.json`), `test/database_migration_test.dart:38,84,129,174` (alla `skip:`)

**Nästa steg:** kör `dart run drift_dev schema dump lib/database.dart drift_schemas/` för v10 och generera testhjälpare med `dart run drift_dev schema generate drift_schemas/ test/generated_migrations/` (kräver Flutter-verktyg).

## Problem

Samlade lågprioriterade fynd:

1. **Migreringarna v6-v10 är otestade.** `schemaVersion` är 10 men `drift_schemas/` och `test/generated_migrations/` slutar på v5, och alla fyra migreringstester är `skip:` ("Legacy v5 migration verifier test"). Ändringar i `_mergeTvAndNonTvCategories`/`_stripFavoritesFromAllApps` eller nästa schemaändring kan därför inte verifieras automatiskt.
2. **Uppgradering från v1 kraschar troligen.** Steg 1->2 kör `migrator.alterTable(TableMigration(apps, ...))` (rad 109), som bygger om `apps` med *dagens* kolumner – inklusive `last_launched_at`. Steg 8 kör sedan `addColumn(apps, apps.lastLaunchedAt)` (rad 137) utan `try` -> "duplicate column name". Bara nåbart med en gammal FLauncher-databas (nytt `applicationId` gör det osannolikt), därför låg prioritet. Behöver verifieras med ett migreringstest.
3. **SQLite på huvudisolaten.** `connect()` (rad 316-320) använder `NativeDatabase(file)` i stället för `NativeDatabase.createInBackground(file)`. Alla frågor (inkl. migrering vid första start och omordning av kategorier med många `UPDATE`) körs synkront på UI-isolaten och kan ge hack på den svaga CPU:n.
4. **Arc-rester och ej översatta strängar.**
   - `update_service.dart:158,201` User-Agent `ArcLauncher-Updater`, `:33-34` exempel `arclauncher-1.0.5.apk` (åtgärdas i CORE-04).
   - Kommentarer som säger "Arc": `app_lock_service.dart:2,45`, `quick_panel.dart:2-6,80,397`, `flauncher.dart:59`, `flauncher_app.dart:105`, `launcher_state.dart:55`, `vpn_guard_service.dart:2`.
   - `relockOptions` (`app_lock_service.dart:21-27`) och `secretName` har hårdkodad engelska, och `quick_panel.dart:254,259` ("Lock apps now", "Stay unlocked: ...") går förbi `AppLocalizations`.
   - Metodkanalens namn `me.efesser.flauncher/method` (FLauncher-arv) – behåll (byte kräver native-ändring), men dokumentera.

## Berörda filer

- `lib/database.dart:99-150, 316-320`
- `drift_schemas/`, `test/database_migration_test.dart`, `test/generated_migrations/`
- `lib/providers/app_lock_service.dart:1-50`, `lib/quick_panel.dart:1-10, 248-262`

## Så reproducerar du

1. Punkt 2: skriv migreringstest `schemaAt(1)` -> `migrateAndValidate(db, 10)`; förväntat fel "duplicate column name: last_launched_at".
2. Punkt 4: byt systemspråk till svenska och öppna snabbpanelens lås-sektion – texterna är engelska.

## Åtgärd steg för steg

1. Dumpa schema v6-v10 (behöver checka ut äldre commits för v6-v9, eller åtminstone v10) och generera om testhjälparna; ersätt de skippade testerna med `v5 -> v10` och `v9 -> v10`.
2. Gör steg 8 tålig: lägg `addColumn(apps, apps.lastLaunchedAt)` i `if (from >= 2)` eller `try/catch` som steg 6-7, och motsvarande för andra kolumner som `alterTable` i steg 1 redan skapar.
3. Byt till `NativeDatabase.createInBackground(file, logStatements: ...)`; kontrollera att `beforeOpen` (PRAGMA) fortfarande körs.
4. Flytta relock-etiketterna och snabbpanelens lås-texter till ARB-filerna; uppdatera kommentarer "Arc" -> "Tazama".

## Acceptanskriterier

- [ ] Det finns minst ett icke-skippat migreringstest som når v10.
- [ ] Databasen öppnas i bakgrundsisolat.
- [ ] Inga synliga engelska strängar i lås-delen när språket är svenska.

## Så testar vi

- [ ] `flutter test test/database_migration_test.dart test/database_test.dart`.
- [ ] Manuellt på TV: uppgradera från nuvarande release med befintliga kategorier; ordning och dolda appar ska vara kvar.

## Utfall

2026-12-13, PR #52: punkt 1–3 klara.

2026-12-13, PR #33: punkt 4, kommentarer som syftade på appen som "Arc" säger nu "Tazama". Avsiktliga hänvisningar till Arc (porterad design, about-dialogen, kanalnamn) är kvar. Att flytta lås-texterna till ARB hoppades över: appen är bara på engelska och övriga inställningssidor har också texterna direkt i koden, så det blir en egen ticket om appen ska översättas.
