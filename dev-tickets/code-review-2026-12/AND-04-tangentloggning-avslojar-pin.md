# AND-04: Alla fjärrkontrollstryck loggas i release, så PIN/mönster kan läsas ur logcat

> Skapad: 2026-12-10
> Status: **DONE** (PR #47)
> Allvarlighet: **medium**
> Område: TV-app native
> Källa: kodgranskning 2026-12-10, se `README.md` i den här mappen
> Granskad commit: a752fe7

## ▶ BÖRJA HÄR

1. `../PROJECT.md`, `../../AGENT.md`, `../../STATUS.md`
2. `android/app/src/main/java/com/leanbitlab/ltvL/ArcAccessibilityService.java:430-431`
3. `android/app/src/main/java/com/leanbitlab/ltvL/MainActivity.java:874-944` och `:949-979` (Log.d med intent-URI:er och content-URI:er)

**Nästa steg:** Ta bort `Log.d("ArcKeys", ...)` på rad 431 i `ArcAccessibilityService`.

## Problem

`ArcAccessibilityService.onKeyEvent` loggar varje tangenttryck i hela systemet, även i release:

```java
Log.d("ArcKeys", "key " + event.getKeyCode() + " action " + event.getAction() + " repeat " + event.getRepeatCount());
```

Tjänsten har `flagRequestFilterKeyEvents` och ser därför även trycken i `PinActivity`/`PinGateActivity`. Fjärrkontrollmönstret (U/D/L/R/OK) och PIN-siffror via sifferknappar kan därmed återskapas ur `adb logcat` (t.ex. av den som har adb-åtkomst till TV:n, vilket projektet själv använder för DUMP-behörigheten). Det är också onödig belastning på den svaga enheten: en loggrad per tangenthändelse inklusive repeat.

`MainActivity.launchWatchNextItem`/`loadContentUriImage`/`getWatchNextItems` loggar dessutom kompletta intent-URI:er, contentId och content-URI:er på `Log.d`-nivå (ca 15 anrop), och `ArcAccessibilityService` loggar varje hemskärmsbyte (`ArcHome`, rad 556, 566). Projektets R8-konfiguration tar inte bort `Log.d`.

## Berörda filer

- `android/app/src/main/java/com/leanbitlab/ltvL/ArcAccessibilityService.java:431, 556, 566`
- `android/app/src/main/java/com/leanbitlab/ltvL/MainActivity.java:870-979` — utförlig felsökningsloggning

## Så reproducerar du

1. `adb logcat -s ArcKeys` på test-TV:n.
2. Öppna en låst app och ange mönstret med fjärrkontrollen.
3. Sekvensen av keycodes 19/20/21/22/23 syns i loggen.

## Åtgärd steg för steg

1. Ta bort raden `Log.d("ArcKeys", ...)` eller lägg den bakom `if (BuildConfig.DEBUG)`.
2. Lägg `ArcHome`-loggningen och `MainActivity`-loggningen av URI:er bakom `BuildConfig.DEBUG` (eller ta bort dem; behåll `Log.w`/`Log.e` utan fullständiga URI:er).
3. Valfritt: lägg i `android/app/proguard-rules.pro` `-assumenosideeffects class android.util.Log { public static int d(...); public static int v(...); }` så att debugloggning försvinner i release.

## Acceptanskriterier

- [ ] Inga tangenthändelser loggas i release-bygget.
- [ ] Watch Next-URI:er och contentId loggas inte i release.

## Så testar vi

- [ ] Installera release-APK på test-TV:n, kör `adb logcat | grep -E "ArcKeys|ArcHome|launchWatchNextItem"` och ange PIN/mönster samt öppna ett Watch Next-kort: inga rader.
