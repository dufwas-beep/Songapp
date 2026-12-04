# Webblistor – förbered låtlistor och quiz på hemsidan

Status: **byggt** – hemsidan på https://jonnyduva.se/potpurri/ och appen (kugghjulet → Webblistor). Appen (Potpurri, iPad) och hemsidan
byggs i olika chattar; den här filen är det gemensamma underlaget.

## Vad användaren vill
- En sida på hemsidan (t.ex. `https://<domän>/potpurri/`) där man ser Potpurris bibliotek
  (titlar, sök, filter på kategorier) och **drar och släpper** låtar till en ny låtlista
  eller ett quiz. På telefon: tryck för att lägga till. Ordning ändras med drag; setgränser
  kan läggas in. Knapp "Skicka till iPaden".
- När Potpurri öppnas på iPaden hämtas nya listor och läggs under Låtlistor (eller Quiz).
- Bara titlar/kategorier går till webben – inga PDF:er, inga andra funktioner.
- Ska ligga på användarens befintliga webbhotell (som redan hostar hemsidan), som en
  fristående mapp som inte påverkar resten av sajten. Servern måste köra PHP.

## Delar och ansvar
1. **Hemsidans chatt:** `potpurri/index.html` (sidan med dra och släpp), `potpurri/api.php`,
   `potpurri/config.php` (hemliga nyckeln – **aldrig i git**, Songapp-repot är publikt) och
   `potpurri/data/` med `.htaccess` (`Require all denied`).
2. **Potpurri-chatten:** under kugghjulet "Webblistor": adress till api.php och hemlig nyckel.
   Appen skickar biblioteket när det ändrats, hämtar inkorgen när appen öppnas och kvitterar.

## API (kontraktet båda sidor följer)
Alla anrop: `https://<domän>/potpurri/api.php?action=…`, JSON (UTF-8), och headern
`X-Potpurri-Key: <hemlig nyckel>`. Fel nyckel → `401`. Webbsidan får nyckeln via sin hemliga
länk `…/potpurri/#key=<nyckel>` (efter `#`, så att den inte hamnar i serverloggar) och skickar
den i headern.

### `POST ?action=library` (appen → servern)
Ersätter hela biblioteket.
```json
{
  "version": 1,
  "updated": "2026-12-04T18:00:00Z",
  "categoryNames": ["Party", "Julåtar", "Midtempo", "Engelska", "Lila"],
  "songs": [
    { "id": "UUID", "title": "Fattig Bonddräng", "kind": "pdf", "categories": [0, 2], "quiz": false, "key": "G" }
  ]
}
```
- `kind`: `pdf` | `image` | `text` | `note`. `categories`: index i `categoryNames`.
- `quiz`: true för quiz/HLS (titeln innehåller "quiz" eller "hls").
- `key`: tonart om den finns, annars utelämnad.

### `GET ?action=library` (webbsidan → servern)
Senaste biblioteket ovan, eller `{"version":1,"songs":[]}` om inget skickats än.

### `POST ?action=list` (webbsidan → servern)
Lägger en färdig lista i inkorgen.
```json
{
  "id": "UUID (skapas av webbsidan)",
  "name": "Julfest 14/12",
  "type": "setlist",
  "created": "2026-12-04T18:05:00Z",
  "items": [
    { "song": "UUID" },
    { "break": true },
    { "song": "UUID" }
  ]
}
```
- `type`: `setlist` (hamnar under Låtlistor) eller `quiz` (blir ett quiz med namnet, och låtarna
  blir quizets låtar).
- `{ "break": true }` = setgräns (bara för `setlist`).

### `GET ?action=inbox` (appen → servern)
`{ "lists": [ …listor som ovan… ] }` – alla som inte kvitterats.

### `POST ?action=ack` (appen → servern)
`{ "ids": ["UUID", …] }` – appen har lagt in listorna; servern tar bort dem ur inkorgen.

## Säkerhet
- En lång slumpad nyckel (minst 32 tecken) i `config.php` på servern och i appens inställningar.
- Datamappen nås inte direkt från webben. Inga personuppgifter – bara låttitlar.
- Max storlek på anrop (t.ex. 2 MB) och enkel kontroll av JSON-formatet i api.php.

## Svar från servern
- Fel nyckel → `401`. Andra fel → `{"ok":false,"fel":"…"}` med 400, 404 eller 413. Max 2 MB per anrop.
- `POST library` → `{"ok":true,"songs":antal}`. `POST ack` → `{"ok":true,"removed":antal}`.
- Quizlistor innehåller inga setgränser.
