# LNK-01: Kodparkoppling skickar TV-nyckeln i klartext till alla Tazama Link-enheter på nätet

> Skapad: 2026-12-10
> Status: **DONE** (PR #36)
> Allvarlighet: **critical**
> Område: Tazama Link
> Källa: kodgranskning 2026-12-10, se `README.md` i den här mappen
> Granskad commit: a752fe7

## ▶ BÖRJA HÄR

1. `../PROJECT.md`, `../../AGENT.md`, `../../STATUS.md`
2. `android/app/src/main/java/com/leanbitlab/ltvL/PhoneCameraActivity.java:337-350` (parkopplingsloopen) och `:409-418` (vad TV:n skickar i läge 2)
3. `camera-app/app/src/main/java/com/jryolsn/tazama/camera/CameraService.java:296-321` (telefonens handskakning)
4. `camera-app/app/src/main/java/com/jryolsn/tazama/camera/PairingStore.java:123-135` (väntande kod)
5. `camera-app/PROTOCOL.md` (Handshake, mode 2)

**Nästa steg:** Ändra `PhoneCameraActivity.session()` så att `tvKey` aldrig skrivs på socketen, och bestäm under Åtgärd vilken parkopplingsväg som ersätter läge 2 (rekommendation: ECDH + försöksgräns, eller bara QR).

## Problem

Medan parkopplingsskärmen visas (första gången, eller efter OK = "pair another phone") försöker TV:n
varannan runda med `MODE_PAIR_CODE` mot **varje** värd som annonserar `_tazamacam._tcp`, oavsett id:

```java
for (Phone p : new ArrayList<>(found.values())) {            // alla upptäckta, inte bara parkopplade
    int r = session(p, codeTurn ? MODE_PAIR_CODE : MODE_AUTH);
...
} else {
    o.write(mac(pairCode.getBytes(StandardCharsets.UTF_8), nonce, tvId));
    o.write(tvKey);                                           // 32 byte huvudnyckel i klartext
}
```

Konsekvenser:

1. Vilken enhet som helst på LAN:et som annonserar `_tazamacam._tcp` (en `avahi-publish`-rad räcker) får
   TV:ns `tvKey` i klartext utan att någon skrivit in någon kod. Även andra hushållsmedlemmars telefoner
   med Tazama Link får nyckeln. Med `tvKey` kan angriparen (a) autentisera sig som TV:n mot **alla**
   telefoner som parkopplats med den TV:n och se deras kamera/skärm, och (b) väcka TV:n via
   `LinkWakeService` (phoneId är publikt, se LNK-02).
2. En passiv avlyssnare på Wi-Fi (WPA2-PSK: alla som kan lösenordet kan dekryptera andras trafik) ser
   nyckeln i klartext vid varje kodparkoppling.
3. HMAC:en i läge 2 är nycklad med en 6-siffrig kod. Den kan knäckas offline (10^6 HMAC = bråkdel av en
   sekund) från en enda observerad handskakning. Angriparen kan sedan själv parkoppla sig som "TV" mot
   telefonen under de 3 minuter koden väntar (`PairingStore.CODE_VALID_MS`), och kan då dessutom skriva
   över den riktiga TV:ns nyckel genom att använda samma `tvId` (`PairingStore.save`).
4. Telefonen begränsar inte antalet felaktiga kodförsök (`CameraService.java:305-315`); koden ligger kvar
   efter misslyckade försök, så online-gissning under 3 minuter är möjlig (varje försök = ny TCP-anslutning,
   resultatbyten avslöjar träff).

## Berörda filer

- `android/app/src/main/java/com/leanbitlab/ltvL/PhoneCameraActivity.java:337-350` — parkopplingsloop mot alla upptäckta värdar
- `android/app/src/main/java/com/leanbitlab/ltvL/PhoneCameraActivity.java:409-418` — skickar `tvKey` i klartext
- `camera-app/app/src/main/java/com/jryolsn/tazama/camera/CameraService.java:305-315` — tar emot nyckel, ingen försöksgräns
- `camera-app/app/src/main/java/com/jryolsn/tazama/camera/PairingStore.java:89-97,123-135` — sparar/skriver över nyckel, väntande kod
- `camera-app/PROTOCOL.md` — dokumenterar läge 2 med nyckel i klartext

## Så reproducerar du

1. På en dator i samma Wi-Fi: `avahi-publish -s "Tazama Camera X" _tazamacam._tcp 47800 id=deadbeef` och
   en liten TCP-server på 47800 som skickar `TZC1` + 16 slumpbyte + `writeUTF("deadbeef")` + `writeUTF("x")`
   och sedan loggar allt den får.
2. Öppna Phone camera på TV:n (oparkopplad, eller tryck OK för att parkoppla en till telefon).
3. Inom några sekunder får servern läge 2: `tvId`, `tvName`, 32 byte MAC och därefter 32 byte `tvKey`.

## Åtgärd steg för steg

1. **Omedelbart (TV):** sluta skicka `tvKey` på nätet. Ta bort `o.write(tvKey)` i läge 2.
2. **Ersätt nyckelöverföringen** med ett ECDH-utbyte (P-256 via `KeyPairGenerator.getInstance("EC")` +
   `KeyAgreement.getInstance("ECDH")`, finns på API 30 utan nya beroenden): båda sidor skickar en efemär
   publik nyckel, den delade hemligheten körs genom HKDF/HMAC till en per-telefon-nyckel (se LNK-03).
   Koden används bara för att bekräfta transkriptet: `HMAC(code, "TZ-pair" || pkPhone || pkTv || nonce || tvId || phoneId)`.
   Notera i PROTOCOL.md att en aktiv MITM under 3-minutersfönstret fortfarande kan knäcka en 6-siffrig kod
   offline; vill man stänga det helt krävs en PAKE (SPAKE2) eller enbart QR-parkoppling.
3. **TV:** kör läge 2 bara mot telefoner som signalerar att de väntar på en kod, t.ex. TXT-attributet
   `pair=1` som `CameraService.registerNsd` sätter medan `store.pendingCode() != null` (registrera om tjänsten
   när koden sätts/rensas). Övriga upptäckta värdar ska bara få läge 1.
4. **Telefon:** räkna misslyckade läge-2-försök i `PairingStore`; efter 3 fel, `clearPendingCode()` och visa
   "Fel kod, försök igen" i appen.
5. **Telefon:** vägra att `save()` skriva över en befintlig nyckel för samma `tvId` via kodläget utan att
   användaren bekräftar (eller kräv QR för att byta nyckel).
6. Uppdatera `camera-app/PROTOCOL.md` med ny version (t.ex. `TZC2`) och bakåtkompatibilitet: gamla TV-byggen
   som skickar läge 2 ska nekas.
7. Byt `tvKey` en gång efter releasen (nyckeln måste anses röjd): ny `tv_key` + kräva ny parkoppling, se LNK-03.

## Acceptanskriterier

- [ ] Ingen nyckel (TV- eller per-telefon-) skickas någonsin i klartext på socketen.
- [ ] TV:n försöker kodparkoppling bara mot telefoner med väntande kod.
- [ ] Telefonen rensar koden efter 3 felaktiga försök.
- [ ] PROTOCOL.md beskriver det nya utbytet och dess kvarvarande begränsningar.

## Så testar vi

- [ ] Reproduktionen ovan: den falska servern får ingen nyckel och ingen läge-2-handskakning.
- [ ] Kodparkoppling med en riktig telefon fungerar fortfarande (TV:n visar bilden efter inmatad kod).
- [ ] Ett skript som gör 4 felaktiga läge-2-försök: det 4:e nekas även med rätt kod, telefonen visar att koden måste anges igen.
- [ ] QR-parkoppling oförändrad.

## Utfall

2026-12-12, PR #36: TV-nyckeln roteras en gång vid första start med protokoll v2 (`tv_id` behålls). Alla telefoner måste parkopplas på nytt.
