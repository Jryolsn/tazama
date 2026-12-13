# AND-06: VPN-vakten kör dumpsys, fil-I/O och sleep på huvudtråden vid varje fönsterbyte

> Skapad: 2026-12-10
> Status: **DONE** (PR #46)
> Allvarlighet: **medium**
> Område: TV-app native
> Källa: kodgranskning 2026-12-10, se `README.md` i den här mappen
> Granskad commit: a752fe7

## ▶ BÖRJA HÄR

1. `../PROJECT.md`, `../../AGENT.md`, `../../STATUS.md`
2. `android/app/src/main/java/com/leanbitlab/ltvL/VpnGuard.java:194-296` (`blocks`, `isProtected`, `covers`, `vpnUidRanges`, `readVpnUidRanges`)
3. `android/app/src/main/java/com/leanbitlab/ltvL/ArcAccessibilityService.java:253-303` (`onAccessibilityEvent`, `checkVpn`) och `:86-92` (`recheck`)

**Nästa steg:** Gör `vpnUidRanges` asynkron med cache som uppdateras från `ConnectivityManager`-callbacken i `VpnGuard.start`.

## Problem

`VpnGuard.blocks(pkg)` → `isProtected` → `covers` → `vpnUidRanges` anropas synkront från:

- `ArcAccessibilityService.onAccessibilityEvent` → `checkVpn` (huvudtråden, vid varje `TYPE_WINDOW_STATE_CHANGED` för en VPN-vaktad app),
- `recheck` var 30:e sekund medan en vaktad app är i förgrunden,
- `MainActivity.launchApp` (metodkanalen, huvudtråden).

När DUMP-behörigheten är beviljad och VPN är uppe gör `readVpnUidRanges` `Debug.dumpService("connectivity", ...)` (ofta hundratals kB), `fsync`, läser filen och kör regex rad för rad. Om VPN-raden inte hittas görs upp till 4 försök med `SystemClock.sleep(80/160/240 ms)` (rad 243-245) – ca 0,5 s extra sömn plus 4 dumpar på huvudtråden. Resultatet `null` cachas inte, så nästa händelse gör om allt. Cachen är bara 3 s (`UIDS_MAX_AGE_MS`), dvs. i praktiken en ny dump vid varje appbyte.

På "boreal" ger detta märkbar fördröjning när en vaktad app öppnas och risk för ANR i tillgänglighetstjänsten (som delar process med launchern). Metoden är dessutom `synchronized` statisk, så två trådar som frågar samtidigt köar.

## Berörda filer

- `android/app/src/main/java/com/leanbitlab/ltvL/VpnGuard.java:208-296` — dump och parsning
- `android/app/src/main/java/com/leanbitlab/ltvL/ArcAccessibilityService.java:86-92, 274, 284-303` — anrop från huvudtråden
- `android/app/src/main/java/com/leanbitlab/ltvL/MainActivity.java:510` — anrop från metodkanalen

## Så reproducerar du

1. `adb shell pm grant com.jryolsn.tazama android.permission.DUMP`, slå på en VPN och markera en app som VPN-vaktad.
2. Öppna och lämna appen flera gånger; mät med `adb logcat | grep -E "Skipped|ArcVpn"` och Perfetto: huvudtråden blockeras i `readVpnUidRanges`.

## Åtgärd steg för steg

1. Flytta läsningen till `VpnGuard.io` (finns redan, rad 63): `refreshUidRangesAsync()` som kör `readVpnUidRanges` och sparar `vpnUidRanges`/`vpnUidsAt`.
2. Trigga uppdateringen från nätverks-callbacken i `start()` (när en VPN-nätverk tillkommer, försvinner eller får nya capabilities) samt vid behov när cachen är äldre än t.ex. 60 s.
3. `covers()` på huvudtråden läser bara cachen: `null` om okänd (befintligt fail-open-beteende), annars sant/falskt. Ta bort `SystemClock.sleep` från huvudtrådsvägen; behåll eventuella omförsök i bakgrundsjobbet.
4. Cacha även misslyckat resultat en kort stund (t.ex. 10 s) så att det inte görs om vid varje händelse.
5. Ta bort `synchronized` från huvudtrådens läsväg.

## Acceptanskriterier

- [ ] Ingen `dumpService`, fil-I/O eller `sleep` körs på huvudtråden.
- [ ] VPN-vakten blockerar fortfarande en vaktad app som inte täcks av VPN:en (efter att cachen fyllts).
- [ ] Öppning av en vaktad app tar inte märkbart längre tid med DUMP beviljad än utan.

## Så testar vi

- [ ] Manuellt på test-TV:n med VPN-app som har delad tunnel (en app utanför): vakten blockerar den, inte de andra.
- [ ] Perfetto/systrace: inga långa block i `ArcAccessibilityService.onAccessibilityEvent`.
