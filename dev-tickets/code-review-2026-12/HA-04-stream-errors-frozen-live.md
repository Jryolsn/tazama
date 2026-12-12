# HA-04: Tappad kameraström visar fryst bild med "LIVE", ingen återanslutning; specialtecken i lösenord bryter

> Skapad: 2026-12-10
> Status: **DONE** (PR #44)
> Allvarlighet: **medium**
> Område: Home Assistant/mediapanel
> Källa: kodgranskning 2026-12-10, se `README.md` i den här mappen
> Granskad commit: a752fe7

## ▶ BÖRJA HÄR

1. `../PROJECT.md`, `../../AGENT.md`, `../../STATUS.md`
2. `lib/media_panel/stream_view.dart:26-91`
3. `lib/home_assistant/camera_view.dart:47-52`, `:98-129`
4. `lib/media_panel/media_panel_service.dart:107-110`, `lib/home_assistant/home_assistant_service.dart:139-150`

**Nästa steg:** Lägg en `controller.addListener` i `StreamView._start` som reagerar på `value.hasError`.

## Problem

1. **Fel efter start upptäcks inte.** Både `StreamView` och `HaCameraView` tittar bara på `value.isInitialized`. När kameran startar om, Wi-Fi byter eller RTSP-sessionen dör sätter ExoPlayer `value.hasError`, men UI:t visar sista bildrutan med röd "LIVE"-etikett för evigt. I `HaCameraView` slutar dessutom snapshot-timern uppdatera (`camera_view.dart:50` hoppar över när `isInitialized` är sant), så användaren ser en gammal bild som ser levande ut. Det är vilseledande för en säkerhetskamera.
2. **Ingen återförsök.** `StreamView` sätter `_failed = true` en gång och försöker aldrig igen (`stream_view.dart:43-46`). En kamera som är offline när panelen öppnas förblir svart tills panelen öppnas igen. På skrivbordet (desktop-widgeten använder `StreamView`) kan det vara timmar.
3. **`Uri.parse` utanför `try`.** `stream_view.dart:38` anropar `Uri.parse(url)` före `try`. RTSP-adresser skrivs in för hand med lösenordet i klartext; ett lösenord med `%` (inte följt av två hex-tecken), `#`, `?`, `/` eller `@` ger `FormatException` eller fel host. Felet blir ett ohanterat async-fel och spinnern snurrar för evigt. `normalizeStreamUrl` och `setRtspUrl` validerar eller procentkodar inte.

## Berörda filer

- `lib/media_panel/stream_view.dart:36-56` — `_start` utan felavlyssning eller återförsök
- `lib/media_panel/stream_view.dart:70-97` — `build`, "LIVE" visas så fort `isInitialized`
- `lib/home_assistant/camera_view.dart:47-52`, `:111-128` — samma i HA-vyn
- `lib/media_panel/media_panel_service.dart:107-110` — `normalizeStreamUrl`
- `lib/home_assistant/home_assistant_service.dart:139-150` — `setRtspUrl`

## Så reproducerar du

1. Lägg till ett RTSP-kort, öppna mediapanelen så att bilden spelar.
2. Dra ur kamerans ström (eller blockera i routern). Bilden fryser, "LIVE" ligger kvar.
3. Sätt tillbaka kameran: strömmen kommer inte tillbaka förrän panelen öppnas igen.
4. Lägg till en kamera med adressen `rtsp://user:ab%zz@192.168.1.20/stream`: spinnern snurrar för evigt.

## Åtgärd steg för steg

1. I `StreamView._start`/`HaCameraView._play`: efter `play()`, lägg `controller.addListener(_onValue)`. I `_onValue`: om `value.hasError` (eller `isPlaying` falskt och position stilla i > 10 s, valfritt) → disposa controllern, sätt `_video = null`, visa felikon och schemalägg nytt försök med backoff (5 s, 10 s, 30 s, max 60 s) med en `Timer` som avbryts i `dispose`.
2. Dölj "LIVE" om `value.hasError`.
3. I `HaCameraView`: låt snapshot-timern uppdatera igen när strömmen har fel (villkoret på rad 50 ska ta hänsyn till `hasError`).
4. Flytta `Uri.parse` in i `try`, eller bättre: validera vid inmatning. Lägg en gemensam hjälpfunktion (t.ex. i `media_panel_service.dart`) som delar upp `scheme://user:pass@rest`, procentkodar `user` och `pass` med `Uri.encodeComponent`, och returnerar `null` vid ogiltig adress. Använd den i `normalizeStreamUrl` och `setRtspUrl`; visa felmeddelande i inmatningsdialogen om den returnerar `null`.
5. Behåll: ljud bara i helskärm, `mixWithOthers`.

## Acceptanskriterier

- [ ] En ström som tappas visar inom ~10 s felikon (ingen "LIVE") och återansluter själv när kameran är tillbaka.
- [ ] Lösenord med `% # ? @ /` fungerar eller avvisas med tydligt meddelande vid inmatning.
- [ ] Inga ohanterade async-fel från `StreamView`/`HaCameraView`.

## Så testar vi

- [ ] Enhetstest för den nya URL-hjälpfunktionen (lösenord med specialtecken, utan schema, med port, IPv6-host).
- [ ] Widget-test med fejk-`VideoPlayerPlatform` som skickar ett felevent efter start: verifiera att felikonen visas och att `create` anropas igen efter backoff.
- [ ] Manuellt på test-TV: dra ur kameran och koppla in igen.
