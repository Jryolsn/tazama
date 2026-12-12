# HA-07: Falska sensornotiser när en sensor går från "unavailable" till "on" (HA-omstart, integration laddas om)

> Skapad: 2026-12-10
> Status: **DONE** (PR #47)
> Allvarlighet: **medium**
> Område: Home Assistant/mediapanel
> Källa: kodgranskning 2026-12-10, se `README.md` i den här mappen
> Granskad commit: a752fe7

## ▶ BÖRJA HÄR

1. `../PROJECT.md`, `../../AGENT.md`, `../../STATUS.md`
2. `lib/home_assistant/notices.dart:199-206` (`subscribe_trigger`)
3. `lib/home_assistant/notices.dart:244-255` (sensorgrenen i `_onEvent`)

**Nästa steg:** Lägg till `not_from` i triggern på `notices.dart:204`.

## Problem

Prenumerationen är:

```dart
'trigger': {'platform': 'state', 'entity_id': settings.sensors, 'to': 'on'},
```

En HA-state-trigger med bara `to: 'on'` utlöses av **varje** övergång till `on`, även `unavailable -> on` och `unknown -> on`. Det händer typiskt när:

- HA startar om: lyssnaren återansluter efter backoff (`notices.dart:170-171`), och om prenumerationen hinner upp innan alla integrationer laddat får man en notis per sensor som redan är `on` (t.ex. en dörr som står öppen, närvarosensor i rummet).
- en Zigbee-/Z-Wave-enhet tappar kontakten en stund, eller användaren laddar om en integration.

Användaren får då "Opened"/"Motion detected" fast inget hänt. För en säkerhetsnotis på TV:n undergräver det förtroendet. Cooldown (`_lastShown`) skyddar inte, eftersom den första notisen alltid visas. (Hur ofta det inträffar vid HA-omstart beror på timing; behöver verifieras på TV.)

`_onEvent` kontrollerar inte heller `from_state` själv.

## Berörda filer

- `lib/home_assistant/notices.dart:199-206` — triggerdefinitionen
- `lib/home_assistant/notices.dart:244-255` — hantering av triggerhändelser

## Så reproducerar du

1. Välj en dörrsensor som notis-sensor, låt dörren stå öppen (`on`).
2. Starta om HA (Inställningar > System > Starta om).
3. När HA är uppe igen och TV:n återanslutit: kontrollera om notisen "Opened" visas. Alternativt: ladda om sensorns integration.

## Åtgärd steg för steg

1. Ändra triggern till `{'platform': 'state', 'entity_id': settings.sensors, 'from': 'off', 'to': 'on'}`, eller om andra tillstånd ska räknas, `'not_from': ['unavailable', 'unknown']` (stöds sedan HA 2021.x, `not_from`/`not_to`).
2. Försvar även i klienten: i `_onEvent`, läs `trigger['from_state']?['state']` och returnera om det är `unavailable`, `unknown` eller saknas.
3. Behåll cooldown-logiken oförändrad.

## Acceptanskriterier

- [ ] Övergången `unavailable -> on` ger ingen notis.
- [ ] `off -> on` ger fortfarande notis, med cooldown som tidigare.

## Så testar vi

- [ ] Enhetstest: bryt ut "ska denna trigger visas?" till en ren funktion och testa `from_state` = `off`, `unavailable`, `unknown`, `null`.
- [ ] Manuellt på TV: starta om HA med en sensor i läge `on`; ingen notis ska visas. Öppna dörren efteråt: notis visas.
