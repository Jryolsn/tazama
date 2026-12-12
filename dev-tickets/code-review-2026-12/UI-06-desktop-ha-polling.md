# UI-06: Skrivbordet hämtar alla Home Assistant-tillstånd var 5:e sekund, överlappande och utan backoff

> Skapad: 2026-12-10
> Status: **DONE** (PR #46)
> Allvarlighet: **medium**
> Område: Flutter-UI
> Källa: kodgranskning 2026-12-10, se `README.md` i den här mappen
> Granskad commit: a752fe7

## ▶ BÖRJA HÄR

1. `../PROJECT.md`, `../../AGENT.md`, `../../STATUS.md`
2. `lib/desktop/desktop.dart:69-75` (`AppLifecycleListener`, `Timer.periodic`), `:94-101` (`_pollHomeAssistant`)
3. `lib/home_assistant/home_assistant_service.dart:289-300` (`fetchStates`, endast för att förstå kostnaden – ändra helst inte där i denna ticket)

**Nästa steg:** lägg till en `bool _polling`-spärr i `_pollHomeAssistant` så att högst en begäran är i gång.

## Problem

```dart
_haTimer = Timer.periodic(const Duration(seconds: 5), (_) => _pollHomeAssistant());
...
final states = await ha.fetchStates();   // GET /api/states, timeout 8 s
if (states != null && mounted) _haStates.value = {for (final e in states) e.entityId: e};
```

- **Överlapp:** intervallet (5 s) är kortare än timeouten (8 s). När HA är långsam eller nere startas en ny begäran innan den förra gett upp – flera samtidiga `http.get` (ny anslutning varje gång, ingen delad `Client`).
- **Ingen backoff:** är HA nere görs försök var 5:e sekund i all evighet så länge en HA-widget finns på sidan.
- **Allt på UI-isolaten:** `/api/states` returnerar *alla* entiteter (ofta flera hundra kB JSON); `jsonDecode` + `HaEntity.fromJson` körs på huvudisolaten var 5:e sekund. På boreal ger det ryck i D-pad-navigeringen (behöver verifieras på TV).
- **Onödiga ombyggnader:** `_haStates.value` får alltid en ny `Map`, så alla `ValueListenableBuilder` för HA-widgetar byggs om var 5:e sekund även när inget ändrats.
- `_live` följer bara app-livscykeln; pollningen fortsätter medan inställningspanelen eller andra dialoger täcker skrivbordet.

## Berörda filer

- `lib/desktop/desktop.dart:56-101` — timer, livscykel, pollning
- `lib/desktop/desktop_widgets.dart:178-225` — `_HaEntity` som lyssnar på `haStates`

## Så reproducerar du

1. Lägg en HA-widget på hemsidan, stäng av HA-servern (eller blockera nätet).
2. Logga i `_pollHomeAssistant` (start/slut) och se överlappande anrop och ingen paus.
3. Med fungerande HA och många entiteter: `--profile`, titta på UI-tråden var 5:e sekund.

## Åtgärd steg för steg

1. Lägg till `bool _polling = false;` – returnera direkt om en pollning pågår; sätt tillbaka i `finally`.
2. Backoff: räkna misslyckade försök (`states == null`) och hoppa över ticks (t.ex. 5 s → 15 s → 30 s → 60 s), nollställ vid lyckat svar och vid `resumed`.
3. Hämta bara de entiteter som visas: samla `ref` för HA-widgetarna på aktuell sida och använd `GET /api/states/<entity_id>` per entitet (få widgetar) eller en ny `fetchStatesFor(ids)` i servicen. Alternativt flytta avkodningen till `compute()`.
4. Jämför nya värden mot gamla (`state` + `lastChanged`/attribut) och sätt bara `_haStates.value` när något ändrats.
5. Pausa när `ModalRoute.of(context)?.isCurrent == false` (dialog/inställningar öppna), eller acceptera detta men dokumentera det.
6. Långsiktigt: om HA-websocket redan finns i `lib/home_assistant/`, prenumerera på `state_changed` i stället för att polla (egen ticket).

## Acceptanskriterier

- [ ] Högst en `/api/states`-begäran från skrivbordet åt gången.
- [ ] När HA är nere glesas försöken ut till minst 60 s.
- [ ] HA-widgetar byggs inte om när inget tillstånd ändrats.

## Så testar vi

- [ ] Enhetstest/widgettest med falsk `HomeAssistantService` vars `fetchStates` tar 10 s: verifiera att bara ett anrop pågår efter 20 s fake-tid (`fakeAsync`).
- [ ] Test: `fetchStates` returnerar null upprepat → intervallet växer.
- [ ] Manuellt på TV: HA-widget, stäng av HA, kontrollera i HA-/nätverkslogg att pollningen glesas ut.
