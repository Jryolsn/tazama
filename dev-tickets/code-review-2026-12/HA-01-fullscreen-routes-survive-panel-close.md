# HA-01: Helskärmskamera och dashboard ligger kvar när mediapanelen stängs

> Skapad: 2026-12-10
> Status: **DONE** (PR #44, kontrollera på TV)
> Allvarlighet: **high**
> Område: Home Assistant/mediapanel
> Källa: kodgranskning 2026-12-10, se `README.md` i den här mappen
> Granskad commit: a752fe7

## ▶ BÖRJA HÄR

1. `../PROJECT.md`, `../../AGENT.md`, `../../STATUS.md`
2. `lib/quick_panel.dart:66-90` (`hidden`/`shown`) och `lib/quick_panel.dart:136-143` (`_mode`-switchen)
3. `lib/home_assistant/panel.dart:84-98` (auto-öppning av dashboard) och `lib/home_assistant/panel.dart:136-147` (`_showCamera`)
4. `lib/media_panel/stream_view.dart:100-110` (`openFullscreen`)

**Nästa steg:** Lägg en global `GlobalKey<NavigatorState>` på `MaterialApp` i `_QuickPanelApp` och kör `popUntil((r) => r.isFirst)` när kanalen får `hidden`.

## Problem

Snabbpanelens motor är alltid laddad (statisk `FlutterEngine` i `QuickPanelActivity`). När panelen stängs skickar native `hidden`, och Dart sätter bara `_mode.value = null` (`quick_panel.dart:67-70`). Det byter ut `home`-innehållet mot `SizedBox.shrink()`, men **rutter som pushats ovanpå** ligger kvar i `Navigator`:

- helskärmskamera från HA-kort (`panel.dart:136`, `HaCameraView(live: true, sound: true)`),
- helskärmsström från RTSP-kort (`media_panel.dart:121-127`),
- dashboard-WebView (`panel.dart:96`).

Följder:

1. Nästa gång panelen öppnas (Hold Home *eller* Hold Back) ligger den gamla helskärmsvyn överst i stället för panelen.
2. `VideoPlayerController` (ExoPlayer + RTSP/HLS-anslutning) och WebView lever kvar i minnet medan panelen är stängd. `video_player` pausar troligen vid `AppLifecycleState.paused` och återupptar uppspelning **med ljud** vid nästa `resumed` (behöver verifieras på TV).
3. Med "Hold Home opens the dashboard" (`panel.dart:89-93`) pushar varje ny `HomeAssistantSection.initState` en **ny** dashboard-rutt. `MaterialPageRoute` håller underliggande rutter i trädet (offstage), så den nya `_MediaSheet` byggs under den gamla dashboarden och pushar en till. Varje Hold Home lägger alltså en WebView till i stacken (tiotals MB per WebView på en enhet med 1,4 GB RAM).
4. Medan en helskärmsrutt eller dashboard är öppen ligger `HomeAssistantSection` kvar offstage: den pollar `/api/states` var 4:e s (`panel.dart:88`) och alla HA-kameratiles fortsätter strömma (`liveAllCameras` är `true` som standard), dvs. samma kamera avkodas två gånger när den visas i helskärm. RTSP-kortet stoppar sin lilla ström (`media_panel.dart:123-125`), HA-kameratilen gör det inte.

```dart
if (call.method == 'hidden') {
  _mode.value = null;   // pushade rutter ligger kvar
  return null;
}
```

## Berörda filer

- `lib/quick_panel.dart:66-90` — hanterar `hidden`/`shown`, rensar inte navigatorn
- `lib/quick_panel.dart:120-145` — `MaterialApp` utan `navigatorKey`
- `lib/home_assistant/panel.dart:84-98` — pushar dashboard i `initState`
- `lib/home_assistant/panel.dart:136-147` — HA-kamera i helskärm, tile spelar vidare
- `lib/media_panel/media_panel.dart:121-127` — RTSP-helskärm (gör rätt: pausar lilla strömmen)
- `lib/media_panel/stream_view.dart:100-110` — `openFullscreen`

## Så reproducerar du

1. Lägg till ett HA-kort med en kamera i mediapanelen.
2. Hold Home, öppna kameran i helskärm med OK.
3. Tryck Home (panelen stängs via `onUserLeaveHint`).
4. Hold Back (snabbpanelen): helskärmskameran visas i stället för snabbpanelen.
5. Variant: slå på "Hold Home opens the dashboard", Hold Home, tryck Home, upprepa 5 gånger; `adb shell dumpsys meminfo com.jryolsn.tazama` visar växande minne, och Back måste tryckas flera gånger för att komma ut.

## Åtgärd steg för steg

1. I `lib/quick_panel.dart`: skapa `final _navigatorKey = GlobalKey<NavigatorState>();` på toppnivå och sätt `navigatorKey: _navigatorKey` på `MaterialApp` i `_QuickPanelApp`.
2. I `hidden`-grenen: `_navigatorKey.currentState?.popUntil((r) => r.isFirst);` före `_mode.value = null`.
3. I `shown`-grenen: gör samma `popUntil` först (skydd om `hidden` aldrig kom, t.ex. när en annan panel tog över, se `QuickPanelActivity.onDestroy`).
4. I `HomeAssistantSection.initState` (`panel.dart:89`): pusha bara dashboarden om ingen dashboard-rutt redan är överst (efter steg 2-3 räcker det i praktiken, men lägg ett `bool _dashboardOpen` som skydd).
5. HA-kameratile: gör som `_StreamCard` – håll en `_fullscreen`-flagga i `HomeAssistantSection` (eller `_CameraTile`) och skicka `live: false` till tilen medan helskärm visas, så bara en ström avkodas.
6. Överväg att pausa pollningen i `HomeAssistantSection` när rutten inte är aktuell (`ModalRoute.of(context)?.isCurrent == false`) – t.ex. kontrollera i `_refresh` och hoppa över.

## Acceptanskriterier

- [ ] Efter att panelen stängts från helskärmskamera/dashboard öppnas snabbpanelen och mediapanelen alltid i grundläget.
- [ ] Inga `VideoPlayerController` eller WebView finns kvar när panelen är stängd.
- [ ] Hold Home med dashboard-läge ger alltid exakt en dashboard-rutt; ett Back tar tillbaka till kontrollerna.
- [ ] När en HA-kamera visas i helskärm spelar dess tile inte samtidigt.

## Så testar vi

- [ ] Widget-test: pumpa `_QuickPanelApp`-motsvarighet, pusha en rutt, simulera `hidden` via `TestDefaultBinaryMessengerBinding` på kanalen `arc/quick_panel`, verifiera att bara första rutten finns kvar.
- [ ] Manuellt på test-TV: stegen under "Så reproducerar du", och `dumpsys meminfo` före/efter 10 x Hold Home.
