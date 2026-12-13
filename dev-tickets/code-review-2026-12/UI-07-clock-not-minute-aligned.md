# UI-07: Klockan i statusraden och på skrivbordet kan ligga upp till en minut efter

> Skapad: 2026-12-10
> Status: **DONE** (PR #50, kontrollera på TV)
> Allvarlighet: **medium**
> Område: Flutter-UI
> Källa: kodgranskning 2026-12-10, se `README.md` i den här mappen
> Granskad commit: a752fe7

## ▶ BÖRJA HÄR

1. `../PROJECT.md`, `../../AGENT.md`, `../../STATUS.md`
2. `lib/widgets/date_time_widget.dart:50-80` (`initState`, `didUpdateWidget`), `:100-105` (`_refreshTime`)
3. Anrop: `lib/widgets/focus_aware_app_bar.dart:178-195`, `lib/desktop/desktop_widgets.dart:118-135`

**Nästa steg:** ersätt `Timer.periodic` med en engångs-`Timer` som siktar på nästa minut- (eller sekund-)gräns och schemalägger om sig själv.

## Problem

```dart
_now = DateTime.now();
_timer = Timer.periodic(widget.updateInterval ?? _defaultInterval(), (_) => _refreshTime());
```

Statusradens klocka (`focus_aware_app_bar.dart:190-193`) har `updateInterval: Duration(minutes: 1)`. Timern startar när widgeten skapas, inte på minutgränsen. Skapas den 12:00:50 visar den "12:00" till 12:01:50 – upp till 59 s fel varje minut, permanent. Skrivbordsklockan (10 s) kan ligga upp till 10 s efter.

Dessutom:
- Efter att TV:n varit i viloläge (CPU suspenderad) visas gammal tid tills nästa tick.
- `didUpdateWidget` startar inte om timern om `updateInterval` ändras.
- `DateFormat(..., Platform.localeName)` använder systemets locale, inte appens valda språk (kontrollera om det är avsiktligt).

## Berörda filer

- `lib/widgets/date_time_widget.dart:45-106`
- `lib/widgets/focus_aware_app_bar.dart:178-195`
- `lib/desktop/desktop_widgets.dart:118-135`

## Så reproducerar du

1. Starta om Tazama ca 50 s efter en hel minut (t.ex. 12:00:50).
2. Jämför statusradens klocka med en annan klocka 12:01:10 – den visar fortfarande 12:00.

## Åtgärd steg för steg

1. I `_DateTimeWidgetState`: byt `late Timer _timer` mot `Timer? _timer` och en metod `_schedule()` som räknar ut tid till nästa gräns: för minutformat `60 - now.second` sekunder (minus millisekunder), för sekundformat till nästa hel sekund. Vid tick: `setState(_now = DateTime.now())` och `_schedule()` igen.
2. Behåll `updateInterval` som övre gräns om den anges (desktop 10 s), men justera första tick till gränsen.
3. Lägg till en `AppLifecycleListener` (eller `WidgetsBindingObserver`) som vid `resumed` uppdaterar `_now` direkt och schemalägger om.
4. I `didUpdateWidget`: om `updateInterval` eller format ändrats, avbryt och schemalägg om.
5. `dispose`: `_timer?.cancel()`.

## Acceptanskriterier

- [ ] Klockan byter minut inom ~1 s efter verklig minutgräns, oavsett när widgeten skapades.
- [ ] Efter viloläge visas rätt tid direkt när appen återupptas.

## Så testar vi

- [ ] Widgettest med `fakeAsync` + `withClock` (paketet `clock`) eller injicerbar `now`: skapa widgeten på xx:xx:50, avancera 11 s, förvänta nytt minutvärde.
- [ ] Manuellt på TV: jämför statusradens klocka mot telefonens vid minutbyte.
