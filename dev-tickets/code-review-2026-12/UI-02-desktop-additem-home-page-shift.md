# UI-02: Ny sida från "Add widget" flyttar hemsidan till fel sida

> Skapad: 2026-12-10
> Status: **DONE** (PR #38)
> Allvarlighet: **medium**
> Område: Flutter-UI
> Källa: kodgranskning 2026-12-10, se `README.md` i den här mappen
> Granskad commit: a752fe7

## ▶ BÖRJA HÄR

1. `../PROJECT.md`, `../../AGENT.md`, `../../STATUS.md`
2. `lib/desktop/desktop_service.dart:244-257` (`addItem`), jämför med `insertPage` på rad 360-368
3. `lib/desktop/desktop.dart:537-558` (`_add`)

**Nästa steg:** låt `addItem` skicka `homePage:` till `_set` när en sida infogas, på samma sätt som `insertPage`.

## Problem

`DesktopService.addItem` lägger till en ny tom sida direkt efter den aktuella när widgeten inte får plats:

```dart
if (!desktopPageFits([...pages[target], item])) {
  target++;
  pages.insert(target, []);
}
pages[target].add(item);
await _set(pages);            // homePage justeras inte
```

Hemsidan lagras som ett index (`desktop_home_page`). `insertPage` flyttar indexet (`at <= home ? home + 1 : home`), men `addItem` gör det inte. Om hemsidan ligger efter den fulla sidan pekar `desktop_home_page` efteråt på sidan före den riktiga hemsidan, och om hemsidan låg precis efter blir den nya sidan med bara den tillagda widgeten "hemsida". Home-knappen och starten visar då fel sida, och huset i sidprickarna hamnar fel.

Vägen nås i normal användning: redigeringsläge > "Add widget" i verktygsraden (`_add()` utan `at`) på en full sida, och även fallbacken i `_add` när `addItemAt` misslyckas.

## Berörda filer

- `lib/desktop/desktop_service.dart:246-257` — `addItem`
- `lib/desktop/desktop_service.dart:232-238` — `_set(pages, {homePage})`
- `lib/desktop/desktop.dart:539-558` — anropare

## Så reproducerar du

1. Skapa två sidor: sida 1 och sida 2. Gör sida 2 till hemsida (verktyget "Set as home").
2. Fyll sida 1 helt (t.ex. en 4x2-widget).
3. På sida 1: "Add widget" i verktygsraden > Clock.
4. En ny sida skapas mellan 1 och 2. Tryck Done och sedan Home: den nya sidan visas i stället för den gamla hemsidan.

## Åtgärd steg för steg

1. I `addItem`: spara `final home = homePage;` innan listan ändras.
2. När en sida infogas på index `target`, anropa `_set(pages, homePage: target <= home ? home + 1 : home)`; annars `_set(pages)` som i dag.
3. Gå igenom övriga metoder som ändrar sidantalet (`moveItemBy` gör det inte, `removePage` och `insertPage` gör det redan rätt) så att regeln är densamma överallt. Överväg en privat hjälpare `_insertPageAt(pages, index)` som returnerar justerat hemindex.

## Acceptanskriterier

- [ ] Efter att "Add widget" skapat en ny sida före hemsidan visar Home samma sida som innan.
- [ ] Hus-ikonen i `_PageDots` sitter kvar på samma innehåll.

## Så testar vi

- [ ] Enhetstest i `test/` för `DesktopService` med `SharedPreferences.setMockInitialValues`: två sidor, hem = 1, fyll sida 0, `addItem(0, ...)`, förvänta `homePage == 2`.
- [ ] Enhetstest: hem = 0, samma steg, förvänta `homePage == 0`.
- [ ] Manuellt på test-TV:n enligt reproduktionen ovan.
