# HA-08: Panelen hämtar hela /api/states var 4:e sekund utan skydd mot överlappande svar

> Skapad: 2026-12-10
> Status: **DONE** (PR #46)
> Allvarlighet: **medium**
> Område: Home Assistant/mediapanel
> Källa: kodgranskning 2026-12-10, se `README.md` i den här mappen
> Granskad commit: a752fe7

## ▶ BÖRJA HÄR

1. `../PROJECT.md`, `../../AGENT.md`, `../../STATUS.md`
2. `lib/home_assistant/panel.dart:84-125` (`initState`, `_refresh`, `_activate`)
3. `lib/home_assistant/home_assistant_service.dart:289-302` (`fetchStates`)

**Nästa steg:** Lägg en "pågår redan"-flagga i `_HomeAssistantSectionState._refresh()`.

## Problem

`HomeAssistantSection` kör `Timer.periodic(4 s, _refresh)` (`panel.dart:88`), och varje `_refresh` hämtar **alla** entiteter via `GET /api/states` och avkodar JSON på UI-isolatet (`home_assistant_service.dart:293-298`). I en normal installation är svaret hundratals kB till några MB (stora attribut från t.ex. väder, kalendrar, media_player). På boreal ger det ryck i fokusanimationen var 4:e sekund medan panelen är öppen, och HA belastas i onödan. Panelen visar bara de få entiteter som valts i `panelEntities`.

Dessutom:

1. **Ingen skydd mot överlapp.** Timeouten är 8 s men intervallet 4 s. När HA är långsamt eller nätet hackar ligger två till tre förfrågningar ute samtidigt, och det som kommer sist vinner, även om det är det äldsta svaret. `_activate` (`:122-124`) och `_dim` (`:131`) anropar också `_refresh()` parallellt med timern, så ett gammalt svar kan skriva över det nya tillståndet direkt efter att användaren tänt en lampa (lampan "blinkar tillbaka" i UI).
2. **Misslyckad åtgärd syns inte.** `_activate`/`_dim` gör ingenting när `callService` returnerar `false` (HA nere, 401, entiteten borttagen); användaren trycker OK och inget händer.
3. **Borttagen entitet försvinner tyst.** `if (entity == null) continue;` (`panel.dart:188`). Har användaren byt namn på/tagit bort alla valda entiteter i HA blir panelen tom utan förklaring.

Samma mönster (hela `/api/states`) finns i skrivbordet (`lib/desktop/desktop.dart:99`, `desktop_widgets.dart:65`) men det är utanför detta område.

## Berörda filer

- `lib/home_assistant/panel.dart:84-133` — pollning, åtgärder
- `lib/home_assistant/panel.dart:186-189` — saknade entiteter
- `lib/home_assistant/home_assistant_service.dart:289-302` — `fetchStates`

## Så reproducerar du

1. Öppna mediapanelen på boreal med en HA-instans med många entiteter; titta på `flutter run --profile`/DevTools: en lång `jsonDecode` var 4:e s.
2. Simulera långsamt nät (t.ex. `tc` på routern eller HA bakom en långsam proxy): tänd en lampa, se att plattan växlar fram och tillbaka.
3. Byt namn på en vald entitet i HA: plattan försvinner utan meddelande.

## Åtgärd steg för steg

1. I `_refresh()`: `if (_inFlight) return; _inFlight = true; try { ... } finally { _inFlight = false; }`. Vid åtgärder: sätt en flagga `_dirty` så att en ny hämtning görs direkt när den pågående är klar, i stället för en parallell.
2. Hämta bara valda entiteter: antingen `GET /api/states/<entity_id>` per vald entitet (få anrop, små svar) i en ny `fetchStatesOf(List<String> ids)`, eller (bättre på sikt) en långlivad websocket med `subscribe_entities` filtrerad på `entity_ids`, som återanvänder lyssnarens anslutningslogik. Behåll `fetchStates()` för inställningssidan.
3. Om stora svar ändå behövs: avkoda med `compute()`/`Isolate.run` i stället för på UI-isolatet.
4. Visa fel när `callService` misslyckas: en kort rad/snackbar "Couldn't reach Home Assistant" (D-pad-vänlig, ingen fokusstöld).
5. För valda entiteter som saknas i svaret: visa en inaktiv rad "<entity_id> finns inte längre i Home Assistant" så användaren kan ta bort den i inställningarna.

## Acceptanskriterier

- [ ] Högst en `fetchStates`-förfrågan pågår åt gången per panel.
- [ ] Ett äldre svar skriver aldrig över ett nyare.
- [ ] Misslyckad åtgärd ger synlig återkoppling.
- [ ] Saknad entitet visas som en förklarande rad, inte tyst borttagen.

## Så testar vi

- [ ] Widgettest med fejkad `HomeAssistantService` vars `fetchStates` returnerar `Completer`-styrda svar i omvänd ordning: verifiera att det senast begärda vinner och att inga parallella anrop görs.
- [ ] Manuellt på TV: öppna panelen, tänd/släck en lampa flera gånger snabbt; inga tillbakablinkningar. Stäng av HA och tryck OK på en lampa: felrad syns.
