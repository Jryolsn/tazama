# AND-03: "Håll Back för att stänga" i webbgenvägar fungerar inte när tillgänglighetstjänsten är på

> Skapad: 2026-12-10
> Status: **DONE** (PR #34, ej testad på TV)
> Allvarlighet: **medium**
> Område: TV-app native
> Källa: kodgranskning 2026-12-10, se `README.md` i den här mappen
> Granskad commit: a752fe7

## ▶ BÖRJA HÄR

1. `../PROJECT.md`, `../../AGENT.md`, `../../STATUS.md`
2. `android/app/src/main/java/com/leanbitlab/ltvL/ArcAccessibilityService.java:429-469` (`onKeyEvent`, `onBackKey`)
3. `android/app/src/main/java/com/leanbitlab/ltvL/WebShortcutActivity.java:220-238` (Back-hantering) och `:139` (hinttexten)

**Nästa steg:** Bestäm om långt Back i webbgenvägen ska stänga genvägen eller öppna snabbpanelen, och justera antingen tjänsten eller hinten.

## Problem

`ArcAccessibilityService.onBackKey` (rad 458-469) konsumerar **alla** Back-händelser i hela systemet (`return true`). Vid kort tryck skickas `performGlobalAction(GLOBAL_ACTION_BACK)` vid släpp; vid långt tryck (600 ms) öppnas snabbpanelen. Appen i förgrunden får därför aldrig Back-DOWN med `repeatCount > 0`.

`WebShortcutActivity.dispatchKeyEvent` (rad 224-237) bygger på just de upprepade DOWN-händelserna för "håll Back för att stänga", och hinten på rad 139 säger "hold Back to close". Med tjänsten påslagen (krävs för app-lås och dimning, alltså normalfallet) öppnas i stället snabbpanelen ovanpå webbvyn, och det går inte att stänga genvägen med ett långt tryck. Samma sak gäller alla tredjepartsappar som använder långt Back.

## Berörda filer

- `android/app/src/main/java/com/leanbitlab/ltvL/ArcAccessibilityService.java:451-469` — långt Back → snabbpanel
- `android/app/src/main/java/com/leanbitlab/ltvL/WebShortcutActivity.java:46-47, 220-238, 139` — lokalt långt Back och hint

## Så reproducerar du

1. Slå på Tazamas tillgänglighetstjänst.
2. Öppna en webbgenväg, navigera till en undersida.
3. Håll Back i 1 s: snabbpanelen öppnas, genvägen stängs inte.

## Åtgärd steg för steg

1. Enklast: i `onBackKey`, om `foreground`-paketet är Tazama och aktiva fönstrets klass är `WebShortcutActivity`, returnera `false` (låt händelsen gå igenom orörd). Spara senaste klassnamnet från `onAccessibilityEvent` (rad 258) i ett fält, t.ex. `foregroundClass`, eftersom Tazamas egna klasser i dag filtreras bort före `foreground` sätts (rad 266).
2. Alternativt: behåll panelen på långt Back överallt, ta bort lokal långt-Back-logik i `WebShortcutActivity` och ändra hinten till t.ex. "Back goes back, Home closes"; lägg till en "Stäng"-knapp i snabbpanelen när förgrunden är en webbgenväg.
3. Oavsett val: se till att hinttexten stämmer med beteendet.

## Acceptanskriterier

- [ ] Med tillgänglighetstjänsten på gör långt Back i en webbgenväg det som hinten säger.
- [ ] Kort Back går fortfarande bakåt i webbhistoriken.
- [ ] Långt Back i övriga appar öppnar snabbpanelen som förut.

## Så testar vi

- [ ] Manuellt på test-TV:n med fjärrkontrollen, med och utan tillgänglighetstjänsten aktiverad.
