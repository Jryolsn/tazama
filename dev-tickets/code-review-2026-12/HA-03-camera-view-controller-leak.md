# HA-03: HaCameraView läcker VideoPlayerController när live slås av och på snabbt

> Skapad: 2026-12-10
> Status: **DONE** (PR #44)
> Allvarlighet: **high**
> Område: Home Assistant/mediapanel
> Källa: kodgranskning 2026-12-10, se `README.md` i den här mappen
> Granskad commit: a752fe7

## ▶ BÖRJA HÄR

1. `../PROJECT.md`, `../../AGENT.md`, `../../STATUS.md`
2. `lib/home_assistant/camera_view.dart:35-96`
3. `lib/home_assistant/panel.dart:286-302` (`_CameraTileState._onFocus`, som växlar `live`)

**Nästa steg:** Inför en generationsräknare (`int _generation`) i `_HaCameraViewState` och låt `_play` kasta controllern om generationen ändrats.

## Problem

`_startStream()` är asynkron (RTSP/HLS `initialize()` tar ofta 1-3 s) men har inget skydd mot att en ny start påbörjas innan den förra är klar. `_play` kontrollerar bara `!mounted || !widget.live`:

```dart
if (!mounted || !widget.live) {
  await controller.dispose();
  return true;
}
setState(() => _video = controller);   // skriver över ev. tidigare controller utan dispose
```

Med "Live as soon as the panel opens" avstängt styrs `live` av fokus (`panel.dart:291-302`): fokus på tile → efter 300 ms `live = true` → start #1. Flytta fokus bort (`_stopStream`: `_video` är fortfarande `null`, inget att stänga) och tillbaka → start #2. När båda blir klara är `widget.live` sant för båda, så #1 sätts som `_video` och skrivs sedan över av #2. Controller #1 disposas aldrig: en ExoPlayer med hårdvaruavkodare och en öppen RTSP-anslutning spelar tyst vidare i den alltid laddade snabbpanelmotorn tills processen dör. Hårdvaruavkodarna på Chromecast är få; efter några läckor kan nya strömmar misslyckas helt.

Samma sak i `_stopStream` + snabb `didUpdateWidget`, och `fetchHlsUrl` (en websocket per anrop) kan också hinna starta två gånger.

Dessutom: `Uri.parse(rtsp)` på rad 57 ligger utanför `try` i `_play`. Ett lösenord med t.ex. `%` eller `#` ger `FormatException` som bubblar ut ur den o-awaitade `_startStream`, spinnern snurrar för evigt och fallback till HLS görs aldrig (se även HA-04).

## Berörda filer

- `lib/home_assistant/camera_view.dart:54-89` — `_startStream`, `_play`, `_stopStream`
- `lib/home_assistant/panel.dart:291-302` — fokusstyrd `live`

## Så reproducerar du

1. HA-inställningar > Cameras: stäng av "Live as soon as the panel opens", sätt en RTSP-adress på en kamera.
2. Öppna mediapanelen, flytta fokus till kameran, vänta ~0,5 s, Upp, Ner (inom 1-2 s), upprepa 5 gånger.
3. `adb shell dumpsys media.codec` / `dumpsys media.player` eller `adb logcat | grep -i ExoPlayer`: fler aktiva avkodare/spelare än kameror på skärmen, även efter att panelen stängts.

## Åtgärd steg för steg

1. Lägg till `int _generation = 0;` i `_HaCameraViewState`.
2. I `_startStream`: `final gen = ++_generation;` först. Skicka `gen` till `_play` och kontrollera `gen == _generation && mounted && widget.live` efter varje `await` (efter `fetchHlsUrl` också).
3. I `_play`: om kontrollen misslyckas → `await controller.dispose(); return true;`. Innan `setState(() => _video = controller)`: om `_video != null`, disposa den gamla.
4. I `_stopStream`: `_generation++` så att pågående starter kastas när de blir klara.
5. Flytta `Uri.parse` in i `try` (eller använd `Uri.tryParse` och hoppa till HLS vid `null`).
6. Kör `_startStream()` med `unawaited(...)` och fånga fel inne i funktionen så att inget hamnar som ohanterat async-fel.

## Acceptanskriterier

- [ ] Hur snabbt `live` än växlar finns högst en `VideoPlayerController` per `HaCameraView`.
- [ ] Alla controllers som skapas blir disposade (verifierat med en räknare i test).
- [ ] En ogiltig RTSP-adress ger fallback till HLS eller felikon, inte evig spinner.

## Så testar vi

- [ ] Widget-test med en fejk-`VideoPlayerPlatform` (`video_player_platform_interface`) där `create`/`init` fördröjs; växla `live` true/false/true under fördröjningen och verifiera att `dispose` anropats för alla utom en.
- [ ] Manuellt på test-TV enligt "Så reproducerar du".
