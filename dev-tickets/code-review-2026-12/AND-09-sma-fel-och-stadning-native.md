# AND-09: Småfel och städning i native-koden (tillgänglighetstjänst, metodkanal, dialog)

> Skapad: 2026-12-10
> Status: **DONE** (PR #49)
> Allvarlighet: **low**
> Område: TV-app native
> Källa: kodgranskning 2026-12-10, se `README.md` i den här mappen
> Granskad commit: a752fe7

## ▶ BÖRJA HÄR

1. `../PROJECT.md`, `../../AGENT.md`, `../../STATUS.md`
2. `android/app/src/main/java/com/leanbitlab/ltvL/ArcAccessibilityService.java:117-202, 236-250, 420-425`
3. `android/app/src/main/java/com/leanbitlab/ltvL/MainActivity.java:268`
4. `android/app/src/main/java/com/leanbitlab/ltvL/TextPrompt.java:21-68`

**Nästa steg:** Börja med punkt 1 (onUnbind), den är enklast att verifiera.

## Problem

1. **`ArcAccessibilityService.onUnbind` (rad 236-250) städar inte allt:** `noticeView` tas inte bort, och `handler` har kvar `homeLongPress`, `backLongPress`, `checkStockHome`, `hideNotice` och `QuickPanelActivity.warmUp`-callbacken (rad 233, 15 s). Stängs tjänsten av medan Home/Back hålls in eller inom 15 s efter start körs `QuickPanelActivity.show`/`openArcHome`/`warmUp` ändå, och notisfönstret kan bli kvar. Lägg till `handler.removeCallbacksAndMessages(null)` och `removeNotice()`.
2. **`removeDim` (rad 420-425)** anropar `removeView` utan `try/catch`, till skillnad från `removeNotice`/`hideVpnToast`. Kan kasta `IllegalArgumentException` om fönstret redan är borta (t.ex. efter systemomstart av tjänsten).
3. **`displayNotice` (rad 132)** avkodar `icon`-byte från Flutter med `BitmapFactory.decodeByteArray` utan `inSampleSize`, men visar den i 30 dp. En stor ikon (t.ex. HA-bild) ger onödig minnesåtgång. Avkoda med `BitmapFactory.Options.inJustDecodeBounds` + `inSampleSize`.
4. **`MainActivity` rad 268:** okänd metod ger `throw new IllegalArgumentException` i stället för `result.notImplemented()`. Fångas av Flutter som generiskt fel men ger missvisande logg; använd `result.notImplemented()` som `QuickPanelActivity` gör.
5. **`TextPrompt.show`:** dialogen stängs inte om aktiviteten förstörs (konfigurationsändring/`finish`) → "WindowLeaked" i loggen, och `result` besvaras via `OnDismissListener` först när fönstret rivs. Kontrollera `activity.isFinishing()` före `show()` och stäng dialogen i `MainActivity.onDestroy` (spara referens).
6. **`QuickPanelActivity` kanal "openHomeAssistantSettings"** (rad 101-104) anropas aldrig från `lib/quick_panel.dart` (bara `openLauncherSettings` och `openMediaPanelSettings`). Antingen död kod eller saknad knapp – bekräfta och ta bort/koppla in.
7. **`ArcAccessibilityService.onKeyEvent` (rad 434)** läser `prefs(this).getLong(KEY_QUICK_KEY, ...)` för varje tangenthändelse i hela systemet. Billigt (cachat i minnet) men kan ersättas med en `OnSharedPreferenceChangeListener` och ett fält.

## Berörda filer

- `android/app/src/main/java/com/leanbitlab/ltvL/ArcAccessibilityService.java:117-202, 233, 236-250, 420-425, 434`
- `android/app/src/main/java/com/leanbitlab/ltvL/MainActivity.java:268`
- `android/app/src/main/java/com/leanbitlab/ltvL/TextPrompt.java:21-68`
- `android/app/src/main/java/com/leanbitlab/ltvL/QuickPanelActivity.java:101-104`

## Så reproducerar du

1. Punkt 1: håll Home på fjärrkontrollen och stäng samtidigt av tjänsten via `adb shell settings put secure enabled_accessibility_services ""` – HA-panelen öppnas ändå efter 600 ms (behöver verifieras på TV).
2. Punkt 5: öppna en textprompt (t.ex. byt namn på en genväg) och kör `adb shell am force-stop`-fri omstart av aktiviteten (byt språk i systeminställningar) – "WindowLeaked" i logcat.

## Åtgärd steg för steg

1. Genomför punkterna 1-7 ovan, en commit per punkt.

## Acceptanskriterier

- [ ] Efter `onUnbind` finns inga väntande callbacks eller överliggande fönster kvar.
- [ ] `removeDim` kastar aldrig.
- [ ] Okänd metod ger `notImplemented`.
- [ ] Ingen "WindowLeaked" från `TextPrompt`.

## Så testar vi

- [ ] Manuellt på test-TV:n: slå av/på tillgänglighetstjänsten flera gånger med dimning och notiser aktiva; kontrollera med `adb shell dumpsys window windows | grep -i tazama` att inga fönster blir kvar.
