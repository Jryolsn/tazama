# HA-05: Mediapanelen väntar på anslutningstest innan den visas, och kan starta dold efter Back

> Skapad: 2026-12-10
> Status: **DONE** (PR #44, kontrollera på TV)
> Allvarlighet: **high**
> Område: Home Assistant/mediapanel
> Källa: kodgranskning 2026-12-10, se `README.md` i den här mappen
> Granskad commit: a752fe7

## ▶ BÖRJA HÄR

1. `../PROJECT.md`, `../../AGENT.md`, `../../STATUS.md`
2. `lib/quick_panel.dart:66-87` (method-handlern för `shown`/`hidden`)
3. `lib/home_assistant/home_assistant_service.dart:172-185` (`reload` -> `_load` -> `testConnection`) och `:255-287`

**Nästa steg:** Läs `shown`-grenen för `mode == 'ha'` i `quick_panel.dart:72-77` och se att `_mode.value` sätts först efter `await Future.wait([homeAssistant.reload(), ...])`.

## Problem

När användaren håller Home skickar native `shown` med `'ha'`. Dart gör:

```dart
if (mode == 'ha') {
  await Future.wait([homeAssistant.reload(), mediaPanel.reload()]);
  _mode.value = mode;
  _shown.value++;
```

`homeAssistant.reload()` kör `_load()`, som anropar `testConnection()` (HTTP `GET /api/config`, timeout 8 s, plus DNS-uppslag för t.ex. `homeassistant.local`). Två följder:

1. **Fördröjd/tom panel.** Aktiviteten är redan synlig men innehållet är `SizedBox.shrink()` tills testet är klart. När HA är nere eller nätet har bytts syns en tom/genomskinlig panel i upp till ~8 s (längre om DNS hänger). Även när HA svarar läggs en hel rundresa till på varje öppning, fast panelen själv ändå hämtar `/api/states` direkt.
2. **Kapplöpning med `hidden`.** Trycker användaren Back medan testet pågår kommer `hidden` (`_mode.value = null`) *före* att `await` är klar. Därefter sätts `_mode.value = 'ha'` ändå, i en panel som är stängd. Då byggs `HomeAssistantSection` (poll var 4:e s, `panel.dart:88`) och kameraplattor med live-ström (`liveAllCameras` är `true` som standard) i den alltid laddade motorn, osynligt, tills panelen öppnas och stängs igen. Det kostar CPU/nät/minne på boreal och kan i värsta fall spela kameraljud (behöver verifieras på TV; `HaCameraView` i plattorna är troligen utan ljud).

## Berörda filer

- `lib/quick_panel.dart:66-87` — `shown`/`hidden`-hanteraren
- `lib/home_assistant/home_assistant_service.dart:172-185` — `reload()`/`_load()` kör alltid `testConnection()`
- `lib/home_assistant/panel.dart:84-95` — pollning startar så fort sektionen byggs

## Så reproducerar du

1. Konfigurera HA, stäng sedan av HA-servern (eller ange en adress som inte svarar).
2. Håll Home: panelen är tom i flera sekunder.
3. Håll Home igen och tryck direkt Back (inom ~2 s). Vänta 10 s. Kontrollera med `adb shell top` / HA-loggar att `/api/states` fortsätter anropas var 4:e s trots att panelen är stängd.

## Åtgärd steg för steg

1. I `quick_panel.dart`, `shown`/`'ha'`: sätt `_mode.value = mode` och `_shown.value++` **direkt**, och kör omladdningen efteråt (utan att blockera): `unawaited(Future.wait([...]))`. `HomeAssistantService` är en `ChangeNotifier`, så UI:t uppdateras när den är klar.
2. Inför en generationsräknare (t.ex. `int _openGen`) som ökas vid varje `shown` och `hidden`. Efter varje `await` i `shown`-grenarna (både `'ha'` och `'quick'`): `if (gen != _openGen) return;` så att en sen omladdning aldrig sätter `_mode` efter `hidden`.
3. Dela upp `reload()` så att panelen bara läser om inställningar och hemligheter (`refreshConfig()`) och inte väntar på `testConnection()`. Kör `testConnection()` i bakgrunden, eller låt `HomeAssistantSection._refresh()` sätta felstatus (den visar redan "Home Assistant is not answering").
4. Samma generationskontroll i `'quick'`-grenen (`prefs.reload`, `_loadCurrentApp` m.m.) för att undvika samma kapplöpning där.

## Acceptanskriterier

- [ ] Panelen ritas inom en bildruta efter `shown` även när HA inte svarar (laddningsindikator eller "not answering" visas).
- [ ] `hidden` under pågående omladdning lämnar `_mode.value == null`; ingen pollning eller kameraström startar efteråt.
- [ ] Inga dubbla `GET /api/config` per öppning.

## Så testar vi

- [ ] Enhetstest: fejka `MethodChannel`-anrop `shown('ha')` följt av `hidden` innan en fejkad `reload()` (med `Completer`) är klar; verifiera att `_mode.value` är `null` efteråt (kräver att hanteraren bryts ut till en testbar funktion).
- [ ] Manuellt på TV: HA avstängt, håll Home -> panelen syns direkt med felrad. Håll Home + Back snabbt -> inga fler anrop i HA:s logg.
