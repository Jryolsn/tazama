# AND-08: VPN-skärmen startar en låst app utan att fråga efter PIN

> Skapad: 2026-12-10
> Status: **DONE** (PR #34, ej testad på TV)
> Allvarlighet: **medium**
> Område: TV-app native
> Källa: kodgranskning 2026-12-10, se `README.md` i den här mappen
> Granskad commit: a752fe7

## ▶ BÖRJA HÄR

1. `../PROJECT.md`, `../../AGENT.md`, `../../STATUS.md`
2. `android/app/src/main/java/com/leanbitlab/ltvL/MainActivity.java:508-531` (`launchApp`)
3. `android/app/src/main/java/com/leanbitlab/ltvL/VpnGateActivity.java:145-174` (`proceed`, `openAnyway`, `launch`, `openApp`)

**Nästa steg:** Låt `VpnGateActivity.launch()` gå via samma lås-kontroll som `MainActivity.launchApp` i stället för att starta appen direkt.

## Problem

`MainActivity.launchApp` kontrollerar VPN-vakten **först** och returnerar då VPN-skärmen med `EXTRA_LAUNCH=true` (rad 510-514). PIN-kontrollen på rad 516-522 nås aldrig. När VPN:en kommer upp (eller användaren väljer "Open anyway") startar `VpnGateActivity.openApp` appen direkt med `getLeanbackLaunchIntentForPackage` (rad 168-174) – utan PIN-kontroll.

För en app som är både låst och VPN-vaktad:
- Med tillgänglighetstjänsten på visas appen (och dess ljud) en kort stund innan tjänsten hinner lägga PIN-skärmen över – precis det som kommentaren i `launchApp` ("never flashes up before the lock screen") ska förhindra.
- Med tillgänglighetstjänsten av (t.ex. efter en uppdatering, då Android ibland stänger av den) startar appen helt utan PIN, trots att Tazamas egen start annars kräver PIN.

## Berörda filer

- `android/app/src/main/java/com/leanbitlab/ltvL/MainActivity.java:508-531`
- `android/app/src/main/java/com/leanbitlab/ltvL/VpnGateActivity.java:145-174`
- `android/app/src/main/java/com/leanbitlab/ltvL/ArcAccessibilityService.java:274` — "the PIN is asked for once the VPN is up"

## Så reproducerar du

1. Sätt PIN, lås app X och markera X som VPN-vaktad. VPN av.
2. Starta X från Tazama: VPN-skärmen visas. Slå på VPN:en.
3. X startar utan PIN (tjänsten av) eller blinkar till med ljud innan PIN-skärmen (tjänsten på).

## Åtgärd steg för steg

1. Bryt ut lås-kontrollen ur `MainActivity.launchApp` till en statisk hjälpare, t.ex. `AppLockStore.gateIntent(Context, String pkg)` som returnerar en `PinGateActivity`-intent (med `EXTRA_MODE=MODE_GATE`, `EXTRA_PACKAGE`, `EXTRA_LAUNCH=true`, `FLAG_ACTIVITY_NEW_TASK`) om appen är låst, olåst-status saknas och PIN finns, annars `null`.
2. Använd den i `MainActivity.launchApp` och i `VpnGateActivity.openApp(packageName)` när `EXTRA_LAUNCH` gäller (inte för knappen "Open <VPN-app>", som öppnar VPN-appen).
3. Behåll ordningen VPN → PIN (PIN-skärmen visas efter VPN-skärmen).

## Acceptanskriterier

- [ ] En låst + VPN-vaktad app visar alltid PIN-skärmen innan appen syns, både när VPN:en kommer upp och vid "Open anyway".
- [ ] Med tillgänglighetstjänsten av kräver start från Tazama fortfarande PIN.
- [ ] "Open <VPN-app>" fungerar som förut.

## Så testar vi

- [ ] Manuellt på test-TV:n enligt "Så reproducerar du", med tillgänglighetstjänsten både på och av, i block- och warn-läge.
