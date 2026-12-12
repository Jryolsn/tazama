# LNK-03: När en ny TV-anslutning tar över stoppas inte den gamla källan – kodare, ytor och drain-trådar läcker

> Skapad: 2026-12-10
> Status: **DONE** (PR #48, ej testad på enheter)
> Allvarlighet: **medium**
> Område: Tazama Link
> Källa: kodgranskning 2026-12-10, se `README.md` i den här mappen
> Granskad commit: a752fe7

## ▶ BÖRJA HÄR

1. `../PROJECT.md`, `../../AGENT.md`, `../../STATUS.md`
2. `camera-app/app/src/main/java/com/jryolsn/tazama/camera/CameraService.java:324-328` (ny anslutning ersätter `current`) och `:354-372` (finally-städning)
3. `camera-app/app/src/main/java/com/jryolsn/tazama/camera/CameraService.java:374-406` (`stopSources`, `applySource`)
4. `camera-app/app/src/main/java/com/jryolsn/tazama/camera/CameraStreamer.java:82-94`, `:171-173`
5. `camera-app/app/src/main/java/com/jryolsn/tazama/camera/ScreenStreamer.java:63-74`, `:96-124`

**Nästa steg:** I `CameraService.handle()`, där `old.close()` anropas, posta `stopSources(old)` på `cameraHandler` innan den nya anslutningen kan skicka `T_START`.

## Problem

Båda streamrarna är bundna till en `Sink` (= `Connection`) och `stop(s)` gör ingenting om `s` inte är den aktiva sinken:

```java
void stop(Sink s) {
    if (sink != s) return; // a newer connection already took over
```

När en andra TV autentiserar sig medan en första streamar (två parkopplade TV-apparater, eller samma TV som
återansluter innan telefonen sett FIN från den gamla sockeln efter ett Wi‑Fi-avbrott) händer detta:

1. `handle()` sätter `current = c` (ny) och anropar `old.close()` (`CameraService.java:325-327`).
2. Den gamla läsartrådens `finally` ser `current != c` och hoppar över `stopSources(gone)` (`:359-366`).
3. Nya TV:n skickar `T_START` → `applySource()` → `stopSources(ny)` → `streamer.stop(ny)` / `screen.stop(ny)`
   returnerar direkt eftersom `sink` fortfarande är den gamla anslutningen.
4. `streamer.start(ny)` / `screen.start(ny)` anropar `open()`, som **inte** stänger det som redan är öppet:
   - `CameraStreamer.open()` (`:171`) skapar ny `MediaCodec`, ny input-yta och ny drain-tråd; den gamla
     `encoder`, `encoderSurface` och `drainThread` skrivs över utan `stop()/release()`. Den gamla drain-tråden
     fortsätter snurra (delad flagga `draining`) tills nästa `close()`, men den gamla kodaren släpps aldrig.
   - `ScreenStreamer.open()` (`:96-124`) gör samma sak; dessutom registreras `DisplayListener` en gång till
     (`:65`) och den gamla `surface` släpps aldrig (VirtualDisplay pekas bara om med `setSurface`).

Hårdvarukodare är en begränsad resurs på telefoner. Efter några övertaganden kan `createEncoderByType`/`configure`
misslyckas ("Could not start the video encoder") tills appen tvingas stängas. Kameraenheten öppnas också en
gång till av samma app medan den gamla fortfarande är öppen (den gamla avhyses av kameratjänsten; generation-
kontrollen döljer felet men det ger onödiga `onDisconnected`/omstarter).

## Berörda filer

- `camera-app/app/src/main/java/com/jryolsn/tazama/camera/CameraService.java:324-372` — övertagande och städning
- `camera-app/app/src/main/java/com/jryolsn/tazama/camera/CameraStreamer.java:82-94,171,461-494` — start/stop/close
- `camera-app/app/src/main/java/com/jryolsn/tazama/camera/ScreenStreamer.java:63-84,96-130,176-198` — start/stop/open/close

## Så reproducerar du

1. Parkoppla telefonen med två TV-apparater (eller TV + en andra Tazama-instans).
2. Öppna Phone camera på TV 1 så att kameran streamar (eller casta skärmen).
3. Öppna Phone camera på TV 2 → TV 2 tar över.
4. Upprepa växlingen 5–10 gånger. Kontrollera med `adb shell dumpsys media.codec` (eller `dumpsys media.player`)
   att antalet aktiva AVC-kodare växer, och att trådar `TazamaCameraEncoder`/`TazamaScreenEncoder` blir fler
   (`adb shell ps -T -p <pid>`). Behöver verifieras på riktig telefon.

## Åtgärd steg för steg

1. `CameraService.handle()`: när `old != null`, posta på `cameraHandler` en städning som stoppar källorna för `old`
   (`stopSources(old)`) **innan** `current = c` blir synligt för `applySource`, t.ex.:
   ```java
   Connection old = current;
   current = c;
   if (old != null) {
       old.close();
       cameraHandler.post(() -> stopSources(old));
   }
   ```
   Eftersom `cameraHandler` är seriell körs detta före `T_START`-posten från den nya anslutningen.
2. Gör streamrarna defensiva: i `CameraStreamer.start()` och `ScreenStreamer.start()`, anropa `close()` (och i
   `ScreenStreamer` även `displays.unregisterDisplayListener(listener)`) innan `open()` om något redan är öppet.
   Alternativt lägg till `stopAny()` som stoppar oavsett sink, och använd den i `applySource()`.
3. Behåll `if (sink != s) return;` i `stop(s)` – den skyddar mot att en sen städning från en gammal anslutning
   stoppar en ny.
4. Låt `wantStream` vara per anslutning eller nollställ den vid övertagande så att en ny TV inte ärver
   den gamla TV:ns startläge innan den själv skickat `T_START`.

## Acceptanskriterier

- [ ] Efter 10 övertaganden finns högst en aktiv kodare och en drain-tråd per källa.
- [ ] `ScreenStreamer` har som mest en registrerad `DisplayListener`.
- [ ] Kameran/casten startar normalt på den TV som tog över.

## Så testar vi

- [ ] Manuellt: stegen under "Så reproducerar du", kontrollera `dumpsys media.codec` och trådlistan före/efter.
- [ ] Manuellt: samma sak under skärmcast (Cast-knappen i Tazama Link).
