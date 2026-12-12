# AND-01: Watch Next-länkar startas osanerade med Tazamas identitet (intent-omdirigering)

> Skapad: 2026-12-10
> Status: **DONE** (PR #34, ej testad på TV)
> Allvarlighet: **high**
> Område: TV-app native
> Källa: kodgranskning 2026-12-10, se `README.md` i den här mappen
> Granskad commit: a752fe7

## ▶ BÖRJA HÄR

1. `../PROJECT.md`, `../../AGENT.md`, `../../STATUS.md`
2. `android/app/src/main/java/com/leanbitlab/ltvL/MainActivity.java:874-944` (`launchWatchNextItem`), `:764-872` (`getWatchNextItems`), `:508-531` (`launchApp`, jämför)
3. `android/app/src/main/res/xml/provider_paths.xml`, `AndroidManifest.xml` (FileProvider)

**Nästa steg:** Skriv en `sanitizeWatchNextIntent(Intent, String pkg)` i `MainActivity` och anropa den precis före `tryStartActivity` på rad ~912.

## Problem

`COLUMN_INTENT_URI` i `TvContract.WatchNextPrograms` skrivs av godtyckliga installerade appar. `launchWatchNextItem` gör `Intent.parseUri(action, Intent.URI_INTENT_SCHEME)` och startar resultatet direkt med Tazamas egen identitet:

```java
intent = Intent.parseUri(action, Intent.URI_INTENT_SCHEME);
...
if (packageName != null) intent.setPackage(packageName);
intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
return tryStartActivity(intent);
```

Ingenting rensas: `component`, `selector`, `launchFlags` (t.ex. `FLAG_GRANT_READ_URI_PERMISSION`/`FLAG_GRANT_PERSISTABLE_URI_PERMISSION`), `ClipData` och extras följer med. Konsekvenser:

1. **URI-grant läcka:** en app kan lägga en rad med `intent:#Intent;component=<egen app>/...;launchFlags=0x41;S.x=...;end` och data `content://com.jryolsn.tazama.fileprovider/files/...`. När användaren väljer raden startar Tazama intenten och systemet ger angriparen läsrätt till Tazamas FileProvider, som exponerar hela `filesDir` och `cacheDir` (`provider_paths.xml`: `path="."`).
2. **Icke-exporterade komponenter:** en explicit `component=com.jryolsn.tazama/com.omeda.arc.WebShortcutActivity` (eller `VpnGateActivity` med nästlad `EXTRA_LAUNCH_INTENT`) kan startas eftersom anroparen är Tazama själv. Huruvida `setPackage(packageName)` stoppar en explicit komponent i ett annat paket **behöver verifieras på TV** (Android ignorerar normalt paketet när komponent är satt). `selector` kringgår dessutom `setPackage`.
3. **App-lås och VPN-vakt kringgås vid start:** `launchApp` (rad 508-531) kontrollerar `VpnGuard.blocks` och `AppLockStore.isLocked` innan appen startas. `launchWatchNextItem` gör inte det, så en låst/VPN-vaktad app startar och hinner visa bild och ljud innan `ArcAccessibilityService` hinner lägga PIN-/VPN-skärmen över (och inte alls om tillgänglighetstjänsten är av).

`packageName` kommer från providern (TvProvider sätter `package_name` till skrivande app), så attacken kräver en installerad app med Watch Next-rader, men den behöver inga särskilda behörigheter.

## Berörda filer

- `android/app/src/main/java/com/leanbitlab/ltvL/MainActivity.java:874-944` — startar intenten
- `android/app/src/main/java/com/leanbitlab/ltvL/MainActivity.java:508-531` — `launchApp` med lås-/VPN-kontroller som saknas här
- `android/app/src/main/res/xml/provider_paths.xml:3-4` — för brett exponerade kataloger
- `lib/providers/watch_next_service.dart:459-473` — anropar kanalen

## Så reproducerar du

1. Skriv en liten testapp som infogar en `WatchNextProgram` med `intent_uri` = `intent:#Intent;component=com.jryolsn.tazama/com.omeda.arc.WebShortcutActivity;S.url=https://example.org;end`.
2. Öppna Watch Next-raden i Tazama och välj kortet.
3. Förväntat: inget händer / bara testappen öppnas. Faktiskt (enligt koden): Tazamas interna webbvy öppnas med valfri URL. Motsvarande test med `launchFlags=0x1` och en FileProvider-URI visar grant-läckan.

## Åtgärd steg för steg

1. Lägg till `private Intent sanitizeWatchNextIntent(Intent in, String pkg)`: 
   - `in.setSelector(null)`; `in.setClipData(null)`;
   - ta bort `FLAG_GRANT_READ_URI_PERMISSION | FLAG_GRANT_WRITE_URI_PERMISSION | FLAG_GRANT_PERSISTABLE_URI_PERMISSION | FLAG_GRANT_PREFIX_URI_PERMISSION` med `in.removeFlags(...)`;
   - om `in.getComponent() != null` och dess paket != `pkg`: returnera `null` (eller nollställ komponenten och låt `setPackage(pkg)` styra);
   - om `pkg == null` eller `pkg.equals(getPackageName())`: returnera `null`;
   - om data-URI har schema `content` och authority hör till Tazama (`getPackageName() + ".fileprovider"`): returnera `null`.
2. Anropa den för alla grenar som bygger en intent (`intent://`, `:`-grenen och `content://`/`http`-grenen). Vid `null`: falla tillbaka till paketstart (rad 920-) i stället för att avbryta.
3. Innan något startas: kör samma kontroller som `launchApp` — om `VpnGuard.blocks(this, pkg)` eller låst och olåst app med PIN, delegera till `launchApp(pkg)` (som visar VPN-/PIN-skärmen) i stället för att starta djuplänken direkt.
4. Begränsa `provider_paths.xml` till den underkatalog som APK-uppdateringen faktiskt använder (se `lib/providers/update_service.dart:168`), t.ex. `<files-path name="updates" path="updates/"/>`, och ta bort `cache-path` om den inte används. Uppdatera `installApk` om sökvägen ändras.

## Acceptanskriterier

- [ ] En Watch Next-intent med komponent i annat paket än raden, med selector eller med grant-flaggor startas inte som den är.
- [ ] Ingen Watch Next-rad kan starta en Tazama-komponent.
- [ ] Låst app via Watch Next visar PIN-skärmen före appen; VPN-vaktad app visar VPN-skärmen.
- [ ] FileProvider exponerar bara uppdateringskatalogen; APK-uppdatering fungerar fortfarande.

## Så testar vi

- [ ] Manuellt på test-TV:n med testappen ovan (tre varianter: egen Tazama-komponent, grant-flagga + FileProvider-URI, selector).
- [ ] Vanliga Watch Next-kort (YouTube, Netflix m.fl.) öppnar fortfarande rätt avsnitt.
- [ ] Lås en app med Watch Next-rad, välj kortet: PIN först, inget ljud innan.
- [ ] Kör en app-uppdatering via inställningar och kontrollera att installationen startar.
