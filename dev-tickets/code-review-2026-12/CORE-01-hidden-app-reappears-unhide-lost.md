# CORE-01: Dold app dyker upp igen efter uppdatering, och "visa" fungerar inte förrän omstart

> Skapad: 2026-12-10
> Status: **DONE** (PR #38)
> Allvarlighet: **high**
> Område: Flutter-kärna
> Källa: kodgranskning 2026-12-10, se `README.md` i den här mappen
> Granskad commit: a752fe7

## ▶ BÖRJA HÄR

1. `../PROJECT.md`, `../../AGENT.md`, `../../STATUS.md`
2. `lib/providers/apps_service.dart:126-185` (paketeventen), `:343` (`_refreshState`), `:1088-1124` (`hideApplication`/`showApplication`)

**Nästa steg:** skriv ett enhetstest i `test/providers/apps_service_test.dart` som döljer en app och sedan skickar ett `PACKAGE_CHANGED`-event för samma paket; testet ska misslyckas idag.

## Problem

Två symmetriska fel i hur `AppsService` håller dolda appar i minnet:

**A. Dold app återuppstår vid `PACKAGE_CHANGED`/`PACKAGE_ADDED`/`PACKAGES_AVAILABLE`.**
`hideApplication` (rad 1088) tar bort appen ur `category.applications` men behåller `categoryOrders`. När appen sedan uppdateras (Play Store, eller bara en komponent som ändras ger `PACKAGE_CHANGED`) körs:

```dart
newApp.hidden = existingApp.hidden;            // true
newApp.categoryOrders = Map.from(existingApp.categoryOrders);
for (int categoryId in newApp.categoryOrders.keys) {
  int index = category.applications.indexOf(existingApp);   // -1, den är ju dold
  if (index != -1) { ... } else { category.applications.add(newApp); }  // rad 144 / 175
```

Den dolda appen läggs alltså tillbaka i kategorin och syns i taskbaren tills nästa omstart.

**B. "Visa app" för en app som var dold vid start gör ingenting förrän omstart.**
`_refreshState` fyller bara `categoryOrders` för appar som inte är dolda (`if (appsCategories.isNotEmpty && !application.hidden)`, rad 343). `showApplication` (rad 1106) itererar `application.categoryOrders`, som är tom för en app som var dold när launchern startade, så appen hamnar inte i någon kategori. Raderna i `apps_categories` finns kvar i databasen, så appen dyker upp först efter omstart av launchern.

Dessutom: vid `PACKAGE_CHANGED` kopieras inte `lastLaunchedAt` till `newApp`, så en app i en "Last used"-kategori hoppar till slutet efter varje uppdatering (tills omstart), och `sortCategory` körs inte, så en alfabetisk kategori blir osorterad.

## Berörda filer

- `lib/providers/apps_service.dart:126-185` — paketevent, kopierar state från `existingApp`
- `lib/providers/apps_service.dart:338-356` — `_refreshState` hoppar över dolda appars kategorier
- `lib/providers/apps_service.dart:1088-1124` — `hideApplication` / `showApplication`
- `lib/widgets/application_info_panel.dart:184-186`, `lib/widgets/settings/app_details_page.dart:95-97` — anropare

## Så reproducerar du

A:
1. Dölj en app (app-menyn > Hide) som finns i taskbar-kategorin.
2. Uppdatera appen (installera om samma APK med `adb install -r`, eller låt Play uppdatera den).
3. Appen syns igen i kategorin trots att den är markerad som dold.

B:
1. Dölj en app, starta om Tazama (eller TV:n).
2. Settings > Applications > appen > visa den igen.
3. Appen syns inte i någon kategori förrän Tazama startas om.

## Åtgärd steg för steg

1. Inför en privat hjälpare `void _replaceApp(App existing, App fresh)` som används av både `PACKAGE_ADDED/CHANGED` och `PACKAGES_AVAILABLE` (ta bort dubbelkoden rad 133-151 och 164-180):
   - kopiera `hidden`, `categoryOrders`, `lastLaunchedAt` (och `action`/`sideloaded` kommer från systemet).
   - om `fresh.hidden` är true: lägg **inte** till i någon kategori, ersätt bara i `_applications`.
   - annars: ersätt på samma index om den finns, annars `add`, och kör `sortCategory(category)` efteråt.
2. I `_refreshState`: fyll `application.categoryOrders` för **alla** appar (även dolda) men lägg bara till icke-dolda i `category.applications`. Då vet `showApplication` var appen ska tillbaka.
3. I `showApplication`: använd `applicationFound` (instansen i `_applications`), inte argumentet, och hoppa över kategorier där appen redan finns (undvik dubbletter vid dubbelklick).
4. Om `categoryOrders` ändå är tom vid `showApplication` (t.ex. äldre data): läs raderna från `_database.getAppsCategories()` för paketet, eller lägg appen i `_findTargetCategoryForNewApp()` (se CORE-02 för null-säker variant).

## Acceptanskriterier

- [ ] En dold app förblir dold efter `PACKAGE_CHANGED`, `PACKAGE_ADDED` (reinstall -r) och `PACKAGES_AVAILABLE`.
- [ ] En app som var dold vid start visas direkt i sina gamla kategorier när den görs synlig, utan omstart.
- [ ] `lastLaunchedAt` och sortering bevaras efter en uppdatering av appen.
- [ ] Ingen app förekommer två gånger i samma kategori.

## Så testar vi

- [ ] Enhetstest med `FLauncherDatabase.inMemory()` och en mockad `FLauncherChannel` som fångar lyssnaren från `addAppsChangedListener` och matar in event: dölj -> `PACKAGE_CHANGED` -> appen inte i kategorin.
- [ ] Enhetstest: starta service med en app som är `hidden=true` i DB och har en `apps_categories`-rad -> `showApplication` -> appen finns i kategorin.
- [ ] På test-TV:n: dölj en app, `adb install -r` samma APK, kontrollera taskbaren med fjärrkontrollen.
