# CORE-02: AppsService kraschar eller tappar ordning när kategorier saknas, skapas eller start misslyckas

> Skapad: 2026-12-10
> Status: **DONE** (PR #38)
> Allvarlighet: **medium**
> Område: Flutter-kärna
> Källa: kodgranskning 2026-12-10, se `README.md` i den här mappen
> Granskad commit: a752fe7

## ▶ BÖRJA HÄR

1. `../PROJECT.md`, `../../AGENT.md`, `../../STATUS.md`
2. `lib/providers/apps_service.dart:386-395` (`_findTargetCategoryForNewApp`), `:897-947` (`addCategory`), `:104-216` (`_init`), `:243-272` (`_initDefaultCategories`)

**Nästa steg:** gör `_findTargetCategoryForNewApp` null-säker (`firstOrNull`) och lägg till ett test med noll kategorier + `PACKAGE_ADDED`.

## Problem

Flera kantfall i `AppsService` som ger ohanterade undantag eller fel ordning:

1. **Inga kategorier -> `StateError`.** `_findTargetCategoryForNewApp` (rad 386) slutar i `orElse: () => _categoriesById.values.first`, som kastar `Bad state: No element` när användaren tagit bort alla kategorier (`deleteSection` tillåter det). Det händer i paketlyssnaren (rad 151) när en app installeras och i `addWebShortcut` (rad 560). I lyssnaren blir det ett ohanterat async-fel: DB är uppdaterad men `_applications` har appen och `notifyListeners()` körs aldrig, så UI:t blir inaktuellt. I `addWebShortcut` är genvägen sparad men anroparen får ett undantag.
2. **`addCategory` sväljer alla fel** (`catch (ex) { }`, rad 944) och returnerar `-1`. Anropare gör `_categoriesById[categoryId]!` (rad 255, 729) och kraschar då med null-check i stället för att visa det riktiga felet.
3. **Ordningen i minnet stämmer inte med DB efter `addCategory`.** Ny kategori får `order: 0` i DB och de andra numreras om 1..N (rad 912-913), men i minnet läggs den sist i `_launcherSections` (rad 937) och först i `_categoriesById`. Spacers numreras inte om, så kategorier och spacers kan få samma `order`. Vid första start (`_initDefaultCategories`) blir alltså ordningen "All Apps, Favorites" i första sessionen men "Favorites, All Apps" efter omstart.
4. **Start som misslyckas ger evig "Loading".** `_init` har ingen felhantering: om `getApplications()` kastar (t.ex. `applications!` på null, rad 31 i `flauncher_channel.dart`) eller DB-öppningen misslyckas sätts `_initialized` aldrig, och `FLauncher` visar spinnern för alltid utan nytt försök.
5. **Paketlyssnaren är inte serialiserad.** Callbacken är `async` och flera event (t.ex. `PACKAGES_AVAILABLE` + `PACKAGE_ADDED`) eller ett samtidigt `_refreshState` (från webbgenvägar) kan interfoliera vid varje `await`, och `_refreshState` byter ut `_categoriesById` medan eventet muterar de gamla objekten.
6. **Avinstallation lämnar skräp:** `PACKAGE_REMOVED` (rad 187) tar inte bort `custom_banner_<pkg>` i SharedPreferences eller bannerfilen på disk.

## Berörda filer

- `lib/providers/apps_service.dart:104-216` — `_init` och paketlyssnaren
- `lib/providers/apps_service.dart:243-272` — `_initDefaultCategories`
- `lib/providers/apps_service.dart:386-395` — `_findTargetCategoryForNewApp`
- `lib/providers/apps_service.dart:552-566` — `addWebShortcut`
- `lib/providers/apps_service.dart:897-947` — `addCategory`
- `lib/flauncher_channel.dart:29-32` — `getApplications` med `!`

## Så reproducerar du

1. Settings > kategorier: ta bort alla kategorier.
2. Installera valfri app med `adb install`.
3. Se `flutter logs`: `Bad state: No element` från lyssnaren; appen dyker inte upp förrän omstart.

(3: rensa appdata, starta, notera kategoriordningen, starta om Tazama, ordningen har bytts.)

## Åtgärd steg för steg

1. `_findTargetCategoryForNewApp`: returnera `firstWhereOrNull(name == 'All Apps') ?? firstWhereOrNull(name != 'Favorites') ?? _categoriesById.values.firstOrNull`. Anropare hanterar redan `null`.
2. `addCategory`: ta bort `catch (ex) { }` (eller logga och kasta vidare). Sortera in den nya kategorin först i `_launcherSections` (index 0) och numrera om **alla** sektioner (kategorier + spacers) i samma ordning som i DB; använd gärna `persistSectionsOrder()` efter insättningen i stället för egen omnumrering.
3. `_init`: lägg `try/catch` runt `_refreshState`; vid fel logga, vänta några sekunder och försök igen (max ett par gånger), och sätt ett `initError`-flagga så `FLauncher._emptyState` kan visa ett meddelande i stället för en evig spinner.
4. Serialisera paketevent: lägg dem i en kö (`Future<void> _eventChain = Future.value(); _eventChain = _eventChain.then((_) => _handle(event))`) och låt `_refreshState` gå via samma kedja.
5. `PACKAGE_REMOVED`: anropa `removeCustomAppBanner(packageName)` (utan extra `notifyListeners`, eller acceptera det) så prefs-nyckel och fil städas.
6. `FLauncherChannel.getApplications`: returnera `applications ?? []` i stället för `!`.

## Acceptanskriterier

- [ ] Installera en app eller lägg till en webbgenväg utan kategorier ger inget undantag.
- [ ] Kategoriordningen är densamma före och efter omstart direkt efter `addCategory` och efter första start.
- [ ] Ett fel i `getApplications` ger ett synligt fel/nytt försök, inte en evig spinner.
- [ ] Avinstallerad app lämnar ingen `custom_banner_*`-nyckel kvar.

## Så testar vi

- [ ] Enhetstest: noll kategorier + `PACKAGE_ADDED` -> inget undantag, appen finns i `applications`.
- [ ] Enhetstest: `addCategory` två gånger, jämför `launcherSections`-ordning med `getCategories()` från DB.
- [ ] Enhetstest: mockad kanal där `getApplications` kastar -> `initialized` blir sann efter retry eller `initError` sätts.
- [ ] På test-TV:n: första start efter rensad data, kontrollera kategorilistan före och efter omstart.
