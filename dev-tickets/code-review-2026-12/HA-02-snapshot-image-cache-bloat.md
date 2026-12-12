# HA-02: Kamerabilder fyller bildcachen (unik URL per uppdatering, full upplösning)

> Skapad: 2026-12-10
> Status: **DONE** (PR #44, kontrollera på TV)
> Allvarlighet: **high**
> Område: Home Assistant/mediapanel
> Källa: kodgranskning 2026-12-10, se `README.md` i den här mappen
> Granskad commit: a752fe7

## ▶ BÖRJA HÄR

1. `../PROJECT.md`, `../../AGENT.md`, `../../STATUS.md`
2. `lib/home_assistant/camera_view.dart:47-52` (snapshot-timer) och `:103-110` (`Image.network`)
3. `lib/home_assistant/home_assistant_service.dart:434-435` (`cameraSnapshotUri`)

**Nästa steg:** Mät först: logga `PaintingBinding.instance.imageCache.currentSizeBytes` i snabbpanelmotorn efter 2 min med panelen öppen och två kameror.

## Problem

`HaCameraView` uppdaterar ögonblicksbilden med en ny URL varje tick (`?t=$bust`, var 2:a s i live-läge, annars `cameraRefreshSeconds`). `NetworkImage` nycklas på URL, så **varje bild blir en ny post i `ImageCache`**. Bilden avkodas i kamerans fulla upplösning (inga `cacheWidth`/`cacheHeight`), t.ex. 2560x1440 ≈ 14,7 MB per bild som RGBA.

Standardcachen tillåter 100 MB och 1000 poster, så den fylls snabbt till taket och stannar där. Snabbpanelens motor är alltid laddad och cachen töms aldrig när panelen stängs. På boreal (1,4 GB RAM, två Flutter-motorer) kan det bidra till att lågminnesdödaren tar launchern eller appen som spelas. Avkodning av fullstora JPEG var 2:a s per kamera kostar också CPU på den svaga processorn.

```dart
Image.network(
  ha.cameraSnapshotUri(widget.entityId, _snapshot).toString(), // ny URL varje tick
  headers: ha.authHeaders,
  fit: BoxFit.cover,
  gaplessPlayback: true,
```

Samma mönster gäller om snapshot-vyn används i fler motorer (se korsnotis om desktop).

## Berörda filer

- `lib/home_assistant/camera_view.dart:47-52` — timer som byter URL
- `lib/home_assistant/camera_view.dart:103-110` — `Image.network` utan storleksbegränsning
- `lib/home_assistant/home_assistant_service.dart:434-435` — `cameraSnapshotUri`
- `lib/quick_panel.dart:54-64` — motorns start, där en cachegräns kan sättas

## Så reproducerar du

1. Två HA-kameror i panelen, "Live as soon as the panel opens" av (så snapshots används), refresh 1 s.
2. Ha panelen öppen i 2 minuter.
3. `adb shell dumpsys meminfo com.jryolsn.tazama` före och efter; stäng panelen och kontrollera att minnet inte går ner.

## Åtgärd steg för steg

1. I `_HaCameraViewState.build`: wrappa providern i `ResizeImage` (eller använd `Image.network(..., cacheWidth: ...)`) med bredd från `LayoutBuilder` × `devicePixelRatio`, så avkodningen sker i tile-storlek.
2. Undvik att gamla bilder ligger kvar: håll den föregående `NetworkImage` i state och anropa `previous.evict()` när den nya har laddats (lyssna med `ImageStreamListener`), eller skriv en liten `ImageProvider` som hämtar bytes via `http` och visar med `Image.memory` + `gaplessPlayback`, utan cache.
3. I `quickPanelMain()` (`lib/quick_panel.dart`): sätt `PaintingBinding.instance.imageCache.maximumSizeBytes = 24 << 20;` (eller liknande) eftersom motorn alltid är laddad, och töm cachen i `hidden` (`imageCache.clear()`).
4. Läs `cameraRefreshSeconds` i `didUpdateWidget` också, och starta om timern när `live` ändras (idag sätts perioden bara i `initState`, `camera_view.dart:49`).

## Acceptanskriterier

- [ ] `imageCache.currentSizeBytes` i snabbpanelmotorn håller sig under vald gräns med flera kameror öppna i 5 min.
- [ ] Minnet sjunker när panelen stängs.
- [ ] Ingen synlig flimmer mellan bilder (`gaplessPlayback` behålls).

## Så testar vi

- [ ] Widget-test med fejkad `HttpOverrides`/`ImageProvider` som räknar poster i `imageCache` efter 20 ticks (`tester.pump(Duration(seconds: 2))`) – förvänta högst 2 poster.
- [ ] Manuellt på test-TV: `dumpsys meminfo` enligt ovan.
