# LNK-02: Ensidig autentisering och samma HMAC i båda riktningar gör det möjligt att se telefonens kamera och mata TV:n med falsk bild

> Skapad: 2026-12-10
> Status: **DONE** (PR #36)
> Allvarlighet: **high**
> Område: Tazama Link
> Källa: kodgranskning 2026-12-10, se `README.md` i den här mappen
> Granskad commit: a752fe7

## ▶ BÖRJA HÄR

1. `../PROJECT.md`, `../../AGENT.md`, `../../STATUS.md`
2. `camera-app/app/src/main/java/com/jryolsn/tazama/camera/TvWaker.java:286-306` (telefonen signerar vilken nonce som helst)
3. `camera-app/app/src/main/java/com/jryolsn/tazama/camera/CameraService.java:296-304` och `Protocol.java:37-47`
4. `android/app/src/main/java/com/leanbitlab/ltvL/PhoneCameraActivity.java:392-422` (TV:n litar på resultatbyten)
5. `android/app/src/main/java/com/leanbitlab/ltvL/LinkWakeService.java:146-178`

**Nästa steg:** Inför domänseparation i HMAC-indata (olika etiketter för kamera- och väckningshandskakning) och ett bevis från telefonen till TV:n; skriv ner det nya formatet i PROTOCOL.md innan koden ändras.

## Problem

Alla tre handskakningar använder exakt samma konstruktion `HMAC-SHA256(tvKey, nonce || tvId)`:

- Kamera (TV bevisar för telefonen): `CameraService.java:302-304`.
- Väckning (telefonen bevisar för TV:n): `TvWaker.java:299`, kontrolleras i `LinkWakeService.java:165`.

Och båda sidor räknar ut den åt vem som helst som skickar en nonce:

1. **Telefonen som signeringsorakel.** `TvWaker.send()` läser 4 byte "magic" utan att kontrollera dem och
   16 byte nonce från den som svarar på TV:ns senaste adress eller på mDNS-namnet `TazamaTV-<tvId>` (publikt,
   TV:n annonserar det). Den svarar med `HMAC(tvKey, nonce || tvId)`. En angripare på LAN:et som (a) öppnar
   en anslutning till telefonens port 47800 och får telefonens nonce N, (b) annonserar `TazamaTV-<tvId>`
   (eller tar över TV:ns gamla IP) och skickar N när användaren trycker "Show camera on TV"/"Cast screen",
   får exakt den MAC som telefonen kräver i läge 1 och kan strömma telefonens kamera eller skärm till sig.
2. **TV:n som signeringsorakel.** `PhoneCameraActivity.session()` skickar `HMAC(tvKey, nonce || tvId)` till
   varje kandidat: i parkopplingsläge alla upptäckta `_tazamacam._tcp`-värdar (`:341-344`), annars alla med
   ett parkopplat id i TXT-posten (`:361`), som är publikt. Samma MAC accepteras av `LinkWakeService`, så en
   falsk telefon kan reläa TV:ns egen MAC tillbaka till väckningsporten.
3. **TV:n autentiserar aldrig telefonen.** Efter TV:ns MAC läser den bara en resultatbyte (`:419`) och
   litar på den. En falsk telefon som svarar 0 får (a) visa godtycklig video på TV:n i helskärm (t.ex. en
   falsk kamerabild), och (b) få sitt egenvalda `phoneId` tillagt i TV:ns `phones`-mängd via
   `savePhone()` (`:421-422`), som sedan används som behörighetskontroll i `LinkWakeService.java:164`.
   TV:n kontrollerar inte heller att handskakningens `phoneId` är samma som kandidatens id från mDNS.
4. Videoströmmen och styrkommandona är okrypterade och saknar integritetsskydd efter handskakningen, så en
   aktiv angripare kan kapa TCP-sessionen efter en lyckad autentisering (noteras, mindre prioriterat).

Angreppen kräver en aktiv angripare på samma nät, därav high och inte critical; tillsammans med LNK-01
räcker det dock att någon öppnar parkopplingsskärmen.

## Berörda filer

- `camera-app/app/src/main/java/com/jryolsn/tazama/camera/Protocol.java:37-47` — gemensam `mac()` utan etikett
- `camera-app/app/src/main/java/com/jryolsn/tazama/camera/TvWaker.java:286-306` — signerar okontrollerad nonce, kollar inte magic
- `camera-app/app/src/main/java/com/jryolsn/tazama/camera/CameraService.java:288-321` — handskakning, inget bevis tillbaka till TV
- `android/app/src/main/java/com/leanbitlab/ltvL/PhoneCameraActivity.java:239-245,392-422` — TV-sidans mac och tillit till resultatbyten
- `android/app/src/main/java/com/leanbitlab/ltvL/LinkWakeService.java:146-178,198-204` — väckningskontroll
- `camera-app/PROTOCOL.md` — Handshake och Wake

## Så reproducerar du

1. Falsk telefon: annonsera `_tazamacam._tcp` med TXT `id=<ett parkopplat phoneId>` (syns i mDNS från den
   riktiga telefonen), svara med `TZC1`, nonce, id, namn; läs TV:ns svar och skicka sedan byte 0 följt av
   `FORMAT` + `VIDEO`-paket från en valfri H.264-fil. Öppna Phone camera på TV:n när den riktiga telefonen är
   avstängd: TV:n visar den falska bilden.
2. Orakel: se steg 1 under Problem. Behöver verifieras med två datorer + telefon; logiken följer direkt av koden.

## Åtgärd steg för steg

1. **Domänseparation:** ändra MAC-indata till en etikett + riktning, t.ex.
   `HMAC(key, "TZC2/tv-auth" || nonceP || nonceT || tvId || phoneId)` för TV->telefon,
   `HMAC(key, "TZC2/phone-auth" || ...)` för telefon->TV och `"TZW2/wake" || nonce || tvId || phoneId` för väckning.
   Lägg funktionen på ett ställe per app (`Protocol.mac` resp. en ny hjälpklass på TV-sidan, som både
   `PhoneCameraActivity` och `LinkWakeService` använder i stället för sina kopior).
2. **Ömsesidig autentisering i kamerahandskakningen:** TV:n skickar egen nonce `nonceT` tillsammans med mode;
   telefonen svarar med `result` + `HMAC(key, "TZC2/phone-auth" || nonceT || nonceP || phoneId || tvId)`.
   TV:n avbryter om beviset saknas/är fel och sparar inget (`savePhone` först efter verifierat bevis).
3. **TV:** jämför handskakningens `phoneId` med `phone.id` för kandidaten (`session()`), avbryt vid skillnad
   (utom i rena parkopplingsfallet).
4. **TvWaker:** kontrollera `magic == "TZW1/TZW2"`; nonce ska vara exakt 16 byte (redan så).
5. **Valfritt (rekommenderas):** härled en sessionsnyckel ur båda nonces och kryptera/autentisera ramarna
   (AES-GCM per meddelande) så att sessionen inte kan kapas eller avlyssnas. Om det skjuts upp: notera det i PROTOCOL.md.
6. Höj protokollversionen (magic `TZC2`/`TZW2`) och låt båda appar avvisa v1, eftersom TV och telefon
   uppdateras från samma release.

## Acceptanskriterier

- [ ] En MAC som en part räknar ut i en roll accepteras aldrig i en annan roll (etiketter skiljer).
- [ ] TV:n visar ingen video och sparar inget `phoneId` förrän telefonen bevisat nyckelinnehav.
- [ ] `TvWaker` avbryter om magic är fel.
- [ ] PROTOCOL.md beskriver v2 fullständigt.

## Så testar vi

- [ ] JVM-enhetstest (i camera-app, ren Java) för MAC-funktionerna: samma indata i olika roller ger olika värden.
- [ ] Den falska telefonen från reproduktionen: TV:n visar "kan inte nå", ingen bild, `phones` oförändrad.
- [ ] Manuellt på test-TV:n: parkoppling via QR, Show camera, Cast screen och väckning fungerar som förut.
