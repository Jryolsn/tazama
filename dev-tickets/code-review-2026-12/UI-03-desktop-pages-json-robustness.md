# UI-03: desktop_pages tål inte trasig JSON och "spökwidgetar" låser en sida

> Skapad: 2026-12-10
> Status: **DONE** (PR #38)
> Allvarlighet: **medium**
> Område: Flutter-UI
> Källa: kodgranskning 2026-12-10, se `README.md` i den här mappen
> Granskad commit: a752fe7

## ▶ BÖRJA HÄR

1. `../PROJECT.md`, `../../AGENT.md`, `../../STATUS.md`
2. `lib/desktop/desktop_service.dart:64-80` (`DesktopItem.fromJson`), `:214-230` (`_load`), `:131-159` (`layoutDesktopPage`, `_placed`)
3. `lib/desktop/desktop_service.dart:261-358` (`addItemAt`, `sizesThatFit`, `resizeItem`, `moveItemBy`)

**Nästa steg:** skriv ett enhetstest som laddar en `desktop_pages`-sträng med ett trasigt element och visa att alla sidor försvinner i dag.

## Problem

**1. Ett fel raderar hela skrivbordet.** `_load` avkodar allt i ett enda `try`:

```dart
_pages = (jsonDecode(raw) as List)
    .map((page) => _placed((page as List).map(DesktopItem.fromJson)...))
    .toList();
} catch (_) { _pages = []; }
```

`fromJson` är tolerant mot okänd typ, men inte mot fel typ i fält: `ref: json['ref'] as String?` kastar om `ref` är ett tal, och `page as List` kastar om en sida inte är en lista. Ett enda sådant element ger `_pages = [[]]`, och nästa ändring (`_set`) skriver över den sparade strängen, så resten av sidorna är borta för gott. Ingen säkerhetskopia, ingen logg. Hur det kan hända i praktiken: framtida format (t.ex. nya widgettyper i `dev-tickets/desktop-widget-types` som sparar `ref` som objekt), nedgradering av appen, `tools/tv/`-migrering/återställning av prefs.

**2. Widgetar som inte får plats blir osynliga och låser sidan.** `layoutDesktopPage` hoppar över widgetar som inte får plats (överlapp, dubbla id:n, fler stora widgetar än rutnätet rymmer). `_placed` behåller dem ändå i listan utan position. Sedan:

- `addItemAt` kräver `cells.length == pages[pageIndex].length + 1` (rad 274), vilket aldrig blir sant → varje tom ruta svarar som om sidan vore full, och fallbacken lägger widgeten på en ny sida.
- `desktopPageFits` är alltid falsk → `sizesThatFit` returnerar `[]`, `resizeItem` och `moveItemBy` returnerar utan att göra något (rad 310, 352). Flytta/storleksändra fungerar inte för någon widget på sidan.
- Spökwidgeten syns inte och kan inte tas bort i redigeringsläget (den får ingen `_Target`), men räknas i "Delete page and its N widgets" och i Settings > Home screen.

Dubbla id:n ger samma låsning (`result[item.id]` skrivs bara en gång).

## Berörda filer

- `lib/desktop/desktop_service.dart:64-80` — `fromJson`
- `lib/desktop/desktop_service.dart:214-230` — `_load`
- `lib/desktop/desktop_service.dart:133-159` — layout och `_placed`
- `lib/desktop/desktop_service.dart:261-358` — operationer som kräver att alla får plats
- `lib/desktop/desktop.dart:476-478` — räknar spökwidgetar vid "Delete page"

## Så reproducerar du

1. Debugbygget: `adb shell run-as com.jryolsn.tazama.debug` och redigera `shared_prefs/FlutterSharedPreferences.xml`, eller skriv ett test.
2. Sätt `desktop_pages` till två sidor där ett element har `"ref": 5` → starta: allt borta, en tom sida.
3. Sätt en sida till två 4x2-widgetar → bara den första syns, OK på tomma rutor finns inte, "Move"/"Size" på den synliga widgeten gör inget.

## Åtgärd steg för steg

1. `fromJson`: läs `ref` som `json['ref'] is String ? json['ref'] as String : null`, `x`/`y`/`w`/`h` med `is num`-kontroll; fånga fel per element och returnera `null`.
2. `_load`: parsa per sida; en sida som inte är `List` hoppas över (inte hela listan). Om toppnivån inte går att avkoda: spara den råa strängen under t.ex. `desktop_pages_backup` innan något skrivs över, och logga med `debugPrint`.
3. Efter laddning: ta bort dubbla id:n (behåll första, ge övriga nytt `_newId()`), och flytta widgetar som `layoutDesktopPage` inte kan placera till en ny sida direkt efter (eller kasta dem om du hellre vill, men då medvetet). Spara resultatet en gång.
4. Gör samma normalisering i `_set` så att invarianten "varje widget på en sida har en cell" alltid gäller; då kan `addItemAt`/`moveItemBy` behålla sina kontroller.
5. Behåll `homePage`-klampningen.

## Acceptanskriterier

- [ ] Ett trasigt element påverkar bara det elementet; övriga sidor och widgetar laddas.
- [ ] Vid helt oläsbar JSON finns originalet kvar i en backupnyckel.
- [ ] Efter laddning har varje `DesktopItem` en cell; inga osynliga widgetar.
- [ ] Inga dubbla id:n efter laddning.

## Så testar vi

- [ ] Enhetstester för `DesktopService` med `SharedPreferences.setMockInitialValues`: (a) `ref` som tal, (b) en sida som är en sträng, (c) två 4x2 på samma sida, (d) dubbla id:n, (e) ogiltig toppnivå → backup finns.
- [ ] Manuellt på test-TV:n: redigera prefs enligt reproduktionen och kontrollera att skrivbordet laddas och går att redigera.
