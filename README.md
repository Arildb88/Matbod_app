# Matbod

Android-prototype for en delt matbod med strekkodeskanning, utløpsdatoer og handlelister. Flutter-prosjektet har også et iOS-mål.

## Start serveren

Start fra mappen til repoet. Kjør på en maskin begge telefonene kan nå, for eksempel en PC eller hjemmeserver på samme lokale nett.

Med Docker:

```sh
docker compose up -d --build
```

Med Node.js 24 eller nyere:

```sh
node server/server.mjs
```

Serveren lytter på port 8080. Bruk `http://<serverens-lokale-IP>:8080` i appen, for eksempel `http://192.168.1.50:8080`. Fra Android-emulatoren kan du bruke `http://10.0.2.2:8080` for en server på vertsmaskinen. Kontroller forbindelsen ved å åpne samme adresse med `/health` bakerst.

SQLite-data ligger i Docker-volumet `matbod-data`, eller i `server/data` ved direkte oppstart. `PORT`, `HOST` og `MATBOD_DATABASE` kan brukes ved direkte oppstart. Bruk lokal HTTP på et betrodd testnett. For offentlig tilgang krever appen HTTPS. Prototypen oppretter kontoer uten e-postbekreftelse eller tilbakestilling av passord.

## Installer eller bygg appen

En ferdig Android-APK kan installeres direkte på en Android-telefon med arm64, som Samsung Galaxy A36 5G. Velg samme serveradresse på begge telefonene.

For å bygge selv, bruk Flutter 3.50+ og Android SDK. Kjør fra `mobile`.

```sh
flutter pub get
flutter run
flutter build apk --release --target-platform android-arm64
```

APK-en havner i `mobile/build/app/outputs/flutter-apk/app-release.apk` og bruker en testnøkkel. En eventuell Play Store-versjon krever egen signering. Du kan forhåndsutfylle serveren med `--dart-define=MATBOD_API_URL=https://matbod.example.no`.

På iPhone kreves macOS, Xcode og en valgt signeringskonto for `Runner`. iOS-prosjektet har kamera- og lokalnettstillatelser klargjort.

## Prøv med to kontoer

1. Opprett konto på første telefon. Velg **Opprett bod**. Åpne **Husstand**, og trykk på personikonet ved boden for å kopiere en engangskode.
2. Opprett en egen konto på den andre telefonen. Bruk samme serveradresse, velg **Bli med i en bod** og lim inn koden. Koden gjelder i 24 timer.
3. På **Bod**, velg **Legg inn** og skann en vare. Første gang registrerer du navnet. Legg den samme strekkoden inn to ganger med ulike datoer og sett minimum til 2. Antall og dato gjelder partiet du legger inn.
4. Velg **Ta ut** og skann samme vare med den andre telefonen. Appen trekker én enhet fra partiet med tidligst dato. Ved lik dato går eldste registrering først. Partier uten dato trekkes sist. Med kamera trykker du **Skann neste** for hvert nye uttak. Med ekstern skanner kan du skanne fortløpende.
5. Åpne **Lister → Handleliste**. Når beholdningen er 1 og minimum er 2, dukker det opp en linje for 1 stk. Begge kan krysse av. Linjen forsvinner når varen er lagt tilbake på lager og minimum nås. Juster minimum ved å åpne varen i boden.
6. Velg **Ny liste** for for eksempel «Helgehandel». Begge kan legge til, krysse av og fjerne manuelle varer. Appen henter delte endringer omtrent hvert fjerde sekund. Dra ned for å oppdatere med én gang.

### Ekstern strekkodeskanner

Koble skanneren til telefonen i Bluetooth HID- eller USB HID-modus. Velg **Ekstern strekkodeskanner** under **Legg inn** eller **Ta ut**. Skanneren kan sende Enter eller Tab for å fullføre koden. Vanlige EAN/UPC/GTIN-koder med gyldig kontrollsiffer gjenkjennes også uten slutttegn etter en kort pause. Dersom skanneren bruker en annen tilkoblingsmodus, sett den til tastaturmodus. Du kan også velge **Skriv inn strekkode**.

## Tester

```sh
node --test server/server.test.mjs
cd mobile
flutter analyze
flutter test
```

Inspirasjon fra [FoodShiner](https://www.foodshiner.app/en/) og [Listonic](https://help.listonic.com/sharing). Matbod lagrer egne delte lister og husker varenavn per bod.
