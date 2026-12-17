# Matbod — arbeidsregler for kodeassistenter

## Tilpass kontrollene til endringen

Arild har bedt om å spare utviklingskvote ved å unngå unødvendige tester og bygg. Denne regelen gjelder hele Matbod-prosjektet.

- Tekst, dokumentasjon og små visuelle endringer: gjennomgå diffen og relevante filer. Ikke kjør automatiske tester eller bygg som standard.
- Avgrensede kodeendringer: kjør bare relevante, målrettede tester eller andre nødvendige kontroller for berørt oppførsel.
- Innlogging, tilgangsstyring, datalagring, husholdningsdeling og annen kritisk logikk: bruk målrettede tester og nødvendig bygg for å verifisere endringen.
- Kjør full testsuite bare ved større endringer, før en utgivelse eller når konkrete feil/risikoer begrunner det.
- Ikke gjenta tester eller bygg som allerede har passert, med mindre nye endringer, feil eller uavklarte forhold gjør det nødvendig.
- Ikke lag tester som bare gjentar implementasjonen eller dekker trivielle, reversible tekst-/layoutendringer.
- Ikke oppgrader pakker, bygg native apper eller start ekstra testomganger uten relevans for oppgaven.
- Rapporter kort hva som ble kontrollert, og vesentlige forhold som ikke ble verifisert. Ikke påstå at tester eller bygg er kjørt når de ikke er det.

Velg den minste kontrollen som gir tilstrekkelig trygghet for den konkrete endringen. Dette fritar ikke fra å undersøke og rette faktiske feil.
