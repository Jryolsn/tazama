# AND-02: En webbgenväg utan "behåll data" loggar ut alla andra webbgenvägar

> Skapad: 2026-12-10
> Status: **DONE** (PR #34, ej testad på TV)
> Allvarlighet: **high**
> Område: TV-app native
> Källa: kodgranskning 2026-12-10, se `README.md` i den här mappen
> Granskad commit: a752fe7

## ▶ BÖRJA HÄR

1. `../PROJECT.md`, `../../AGENT.md`, `../../STATUS.md`
2. `android/app/src/main/java/com/leanbitlab/ltvL/WebShortcutActivity.java:76-100` (`onCreate`), `:393-400` (`clearSiteData`), `:442-461` (`onDestroy`), `:412-421` (`onNewIntent`)
3. `android/app/src/main/java/com/leanbitlab/ltvL/MainActivity.java:157-164` (`openWebShortcut`)

**Nästa steg:** Bestäm datamodell: separat WebView-datakatalog per genväg (rekommenderas) eller per "behåll data"/"privat".

## Problem

Alla webbgenvägar delar samma WebView-profil (`WebView.setDataDirectorySuffix("webshortcuts")`, rad 81). `keepData` är däremot en inställning **per genväg** (`call.argument("keepData")` i `MainActivity:161`). När en genväg utan `keepData` öppnas eller stängs körs:

```java
CookieManager.getInstance().removeAllCookies(null);
WebStorage.getInstance().deleteAllData();
db.clearHttpAuthUsernamePassword();
```

Dessa anrop är globala för hela profilen. Om användaren har t.ex. en inloggad genväg med "behåll data" (SVT Play, Twitch) och öppnar en annan genväg utan, raderas inloggning, localStorage och IndexedDB för **alla** genvägar. `webView.clearCache(true)` i `onDestroy` (rad 449) rensar dessutom HTTP-cachen även för `keepData`-genvägar, vilket gör nästa start långsam på den svaga enheten.

Närliggande: `onNewIntent` (rad 412-421) läser bara `EXTRA_URL`; `keepData`, `vpnGuarded`, `desktop`, namn och paket från den nya intenten ignoreras, så om aktiviteten (singleTask) återanvänds gäller förra genvägens inställningar (t.ex. ingen VPN-lyssnare för en VPN-vaktad genväg).

## Berörda filer

- `android/app/src/main/java/com/leanbitlab/ltvL/WebShortcutActivity.java:79-100` — profil och rensning vid start
- `android/app/src/main/java/com/leanbitlab/ltvL/WebShortcutActivity.java:393-400` — global rensning
- `android/app/src/main/java/com/leanbitlab/ltvL/WebShortcutActivity.java:412-421` — `onNewIntent`
- `android/app/src/main/java/com/leanbitlab/ltvL/WebShortcutActivity.java:442-461` — rensning vid stängning

## Så reproducerar du

1. Skapa genväg A med "behåll data" på och logga in på sajten.
2. Skapa genväg B utan "behåll data", öppna och stäng den.
3. Öppna A igen: utloggad.

## Åtgärd steg för steg

1. Enklast och robust: kör privata genvägar (utan `keepData`) i en egen profil. WebView tillåter bara en datakatalog per process, så lägg till en andra aktivitet `WebShortcutPrivateActivity extends WebShortcutActivity` i manifestet med `android:process=":webprivate"` och `setDataDirectorySuffix("webprivate")`. Låt `MainActivity.openWebShortcutUnlocked` välja klass utifrån `EXTRA_KEEP_DATA`. Rensning med `removeAllCookies`/`deleteAllData` påverkar då bara den privata profilen.
2. Alternativ om en enda process ska behållas: ersätt globala anrop med per-origin-rensning (`WebStorage.getInstance().deleteOrigin(origin)` och borttagning av cookies för genvägens domän via `CookieManager.setCookie(url, name + "=; Max-Age=0")`). Kräver att man sparar vilka origins genvägen besökt; mer felbenäget.
3. Flytta `webView.clearCache(true)` in i `else`-grenen (bara för privata genvägar).
4. `onNewIntent`: om den nya intentens `EXTRA_KEEP_DATA`/`EXTRA_VPN_GUARDED`/`EXTRA_DESKTOP`/`EXTRA_PACKAGE` skiljer sig från nuvarande, gör `finish()` och starta om aktiviteten med den nya intenten (`startActivity(intent)`) i stället för att bara byta URL. Uppdatera i alla fall `setTitle` och VPN-lyssnaren.

## Acceptanskriterier

- [ ] Att öppna/stänga en genväg utan "behåll data" påverkar inte cookies/localStorage för genvägar med "behåll data".
- [ ] En genväg utan "behåll data" startar alltid utan kvarvarande data.
- [ ] HTTP-cachen för "behåll data"-genvägar överlever stängning.
- [ ] En återanvänd aktivitet får den nya genvägens inställningar.

## Så testar vi

- [ ] Manuellt på test-TV:n: stegen under "Så reproducerar du" ska ge inloggad A.
- [ ] Öppna B, logga in, stäng, öppna B igen: utloggad.
- [ ] Kontrollera med `adb shell ps -A | grep tazama` att processerna avslutas när genvägen stängs och att minnet inte ökar märkbart.
