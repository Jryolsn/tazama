# UI-01: TvMediaPicker avkodar foton i full upplösning och kör setState efter dispose

> Skapad: 2026-12-10
> Status: **DONE** (PR #38)
> Allvarlighet: **high**
> Område: Flutter-UI
> Källa: kodgranskning 2026-12-10, se `README.md` i den här mappen
> Granskad commit: a752fe7

## ▶ BÖRJA HÄR

1. `../PROJECT.md`, `../../AGENT.md`, `../../STATUS.md`
2. `lib/widgets/tv_media_picker.dart:372-381` (GridView), `:447-455` (`Image.file`), `:118-186` (`_checkPermissionAndLoad`, `_requestPermissionAndLoad`, `_loadMedia`)

**Nästa steg:** lägg till `cacheWidth` på `Image.file` i bildrutnätet (rad 447) och en `mounted`-kontroll först i `_loadMedia`.

## Problem

**1. Minne.** Bildväljaren (egen banner, bakgrundsbild) visar MediaStore-bilder i ett `GridView.builder` med 5 kolumner, men varje ruta är:

```dart
Image.file(File(item.path), fit: BoxFit.cover, gaplessPlayback: true, ...)
```

utan `cacheWidth`/`cacheHeight` eller `ResizeImage`. Varje foto avkodas alltså i full upplösning. Ett 12 MP-foto från en telefon (4000x3000) blir ~48 MB okomprimerat i bildcachen; 15 synliga rutor plus cacheExtent ger flera hundra MB. På Chromecast HD (~1,4 GB RAM, delat med GPU) räcker det för att Tazama dödas av lowmemorykiller eller att bilder slutar rita. Rutorna är ungefär 150 dp breda, så ~300 px hade räckt.

**2. setState efter dispose.** `_requestPermissionAndLoad` (rad 125-150) väntar på `requestMediaPermissions()`, `Future.delayed(500 ms)` och `checkMediaPermissions()` och anropar sedan `_loadMedia()`. `_loadMedia` (rad 152) börjar med `setState(...)` utan `mounted`-kontroll. Trycker användaren Back medan systemets behörighetsdialog visas, eller under de 500 ms, är staten borta och `setState() called after dispose()` kastas. Samma sak i `_checkPermissionAndLoad` om dialogen stängs mellan `checkMediaPermissions` och `_loadMedia` (kontrollen på rad 120 sker före await-kedjan i `_loadMedia`).

## Berörda filer

- `lib/widgets/tv_media_picker.dart:447-455` — bildruta utan nedskalning
- `lib/widgets/tv_media_picker.dart:513` — videominiatyr (`Image.memory`, redan liten från MediaStore men saknar också `cacheWidth`)
- `lib/widgets/tv_media_picker.dart:118-186` — laddning och behörighet

## Så reproducerar du

1. Lägg 30+ telefonfoton (12 MP) i TV:ns Pictures (`adb push`).
2. App-meny på en app > Set custom banner > bläddra i bildrutnätet.
3. Följ minnet med `adb shell dumpsys meminfo com.jryolsn.tazama.debug` (Graphics/Native heap). Förvänta stor ökning och ev. krasch. Behöver verifieras på TV.
4. För setState-felet: öppna väljaren utan medgiven mediabehörighet, tryck "ge behörighet" och direkt Back. Se loggen.

## Åtgärd steg för steg

1. I `_buildGrid`/rutan (rad 447): räkna ut rutans bredd i px (`LayoutBuilder` eller fast `(constraints.maxWidth / 5) * devicePixelRatio`) och sätt `cacheWidth: px.round()` på `Image.file`. Använd bara `cacheWidth` (inte båda) så att proportionerna behålls.
2. Gör samma sak för `Image.memory` på rad 513.
3. Överväg att i stället hämta MediaStore-miniatyrer (`ContentResolver.loadThumbnail`) på native-sidan som redan görs för video (`getMediaStoreVideoThumbnail`).
4. Lägg till `if (!mounted) return;` först i `_loadMedia` och efter varje `await` i `_requestPermissionAndLoad`.
5. Förhandsvisningen av den valda bilden (om sådan finns i full storlek) ska fortsatt få full upplösning; bara rutnätet ska skalas.

## Acceptanskriterier

- [ ] Ingen `Image.file`/`Image.memory` i rutnätet avkodas större än rutans pixelstorlek.
- [ ] Att bläddra genom 100 foton ökar inte minnet med mer än ~50 MB.
- [ ] Back under behörighetsfrågan ger inget undantag i loggen.

## Så testar vi

- [ ] Widgettest: pumpa `TvMediaPicker`-rutan och kontrollera att `Image.image` är en `ResizeImage` med satt bredd.
- [ ] Manuellt på test-TV:n med fjärrkontrollen: bläddra snabbt i bildväljaren med många stora foton, mät `dumpsys meminfo` före/efter.
