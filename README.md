# Matbod

Matbod holder oversikt over matvarer og andre ting du lagrer, med delte boder, strekkodeskanning, datovarsler og handlelister. Du kan for eksempel ha én bod for tørrvarer, én for vaskemidler og én for verktøy. Strekkode og utløpsdato er valgfrie ved manuell registrering.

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

Matbod kjører i en egen container. Standardporten på verten er 8080. Hvis den er opptatt, sett for eksempel `MATBOD_HOST_PORT=8090` i `.env` og bruk port 8090 i appen. `MATBOD_BIND_IP` kan avgrense publiseringen til en bestemt lokal IP-adresse. Bruk `http://<serverens-lokale-IP>:8080` i appen, for eksempel `http://192.168.1.50:8080`. Fra Android-emulatoren kan du bruke `http://10.0.2.2:8080` for en server på vertsmaskinen. Kontroller forbindelsen ved å åpne samme adresse med `/health` bakerst.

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

## Profil og husstand

Under **Husstand → Profil** kan brukere endre Matbod-passord eller slette kontoen. Etter et passordbytte logges andre enheter ut. Brukere med kun sosial innlogging håndterer passordet hos innloggingsleverandøren.

Åpne tannhjulet ved en bod for å forlate den. Eieren kan se medlemmer, generere en invitasjonskode og fjerne medlemmer. Når eieren forlater en delt bod eller sletter kontoen, overtar den som ble med først av de gjenværende. Hvis et medlem forlater boden og blir invitert inn igjen, starter medlemskapet på nytt. Eksisterende boder bruker medlemskapsrekkefølgen som ligger i SQLite ved oppgradering. En bod uten andre medlemmer slettes med innholdet. Konto, økter og innloggingstilknytninger slettes fra den aktive SQLite-databasen. Avtal oppbevaring og sletting av eventuelle sikkerhetskopier separat.

## Google- og Facebook-innlogging

E-post og passord fungerer med lokalnettsadressen. Sosial innlogging åpner standardnettleseren og bruker en HTTPS-adresse som når API-et på hjemmeserveren. Legg API-et bak en HTTPS-reverse proxy med et sertifikat telefonen stoler på. Unngå å eksponere port 8080 direkte på internett. Gi proxyen tilgang til API-et og bruk for eksempel `https://matbod.ditt-domene.no` i appen.

1. Kopier `.env.example` til `.env` på hjemmeserveren. Sett `MATBOD_PUBLIC_URL` til den samme HTTPS-adressen.
2. **Google.** Opprett en OAuth-klient av typen **Web application** i Google Cloud. Registrer `https://matbod.ditt-domene.no/oauth/google/callback` som autorisert omdirigeringsadresse. Legg klient-ID og hemmelighet inn i `.env`. Hvis OAuth-appen står i testmodus, legg inn begge Google-kontoene som testbrukere.
3. **Facebook.** Opprett en Meta-app med Facebook Login, og registrer `https://matbod.ditt-domene.no/oauth/facebook/callback` som gyldig OAuth-omdirigeringsadresse. Sett app-ID, apphemmelighet og Graph API-versjonen fra appoppsettet, for eksempel i formatet `vNN.N`. I utviklingsmodus må testkontoene ha tilgang til Meta-appen.
4. Start serveren på nytt med `docker compose up -d --build`. Åpne appen og fyll inn HTTPS-adressen. Innloggingsknapper vises for konfigurerte leverandører. Har du allerede en konto fra prototypen, logg inn først og bruk **Koble til Google/Facebook** i profilen for å beholde kontoen og bodtilgangen.

Appen åpner en eventuell offentlig personvernerklæring som er satt i `MATBOD_PRIVACY_URL`. API-et leverer en side for sletting på `/delete-account`. Når HTTPS-serveren er offentlig tilgjengelig, kan denne adressen legges inn i Play Console. Ved bruk av en annen offentlig sletteside kan `MATBOD_DELETION_URL` overstyre lenken i appen. Hvis eksterne testere skal logge inn, trenger de tilgang til Matbod-serveren.

- [Google OAuth](https://developers.google.com/identity/protocols/oauth2/web-server)
- [Facebook Login og Graph API](https://developers.facebook.com/docs/graph-api/get-started/)
- [Google Plays krav til kontosletting](https://support.google.com/googleplay/android-developer/answer/13327111)

## Varenavn fra strekkode

Ved innlegging bruker Matbod først varenavnet som allerede er lagret i boden. For nye strekkoder kan serveren foreslå navn fra [Open Food Facts](https://world.openfoodfacts.org/), med norske navn først når de finnes. Forslaget kan redigeres. Hvis en strekkode mangler katalogtreff, kan du beholde koden og fylle inn varenavnet selv. Eksternt oppslag sender bare strekkoden og Matbods User-Agent. Utløpsdato legges inn ved behov.

## Varebilder og bildemoderering

Matbod kan vise et lite katalogbilde fra Open Food Facts. Brukere kan foreslå et eget bilde når varen mangler bilde. Matbod lagrer opplastinger i den eksisterende SQLite-databasen som JPEG på maks 256 × 256 piksler og 64 KiB. Godkjente bilder deles etter strekkode. Bilder uten strekkode deles bare innen samme bod.

Appen henter godkjente Matbod-bilder som JPEG og mellomlagrer opptil 128 miniatyrer på enheten i opptil sju dager. Det utgjør maksimalt ca. 8 MiB for bildefilene. Operativsystemet eller nettleseren kan frigjøre plassen tidligere. Innloggingsøkten avgrenser hvilke mellomlagrede bilder appen kan gjenbruke. Katalogbilder hentes direkte fra Open Food Facts og bruker plattformens vanlige bildemellomlager.

Opprett og logg inn på din egen Matbod-konto før du gir den tilgang til **Husstand → Bildemoderering**. Kjør på serveren etter at den nye containeren er startet, og bruk e-postadressen til kontoen din:

```sh
sudo docker compose exec matbod node image-admin.mjs grant 'din-epost@example.no'
```

Last inn appen på nytt etter at tilgangen er gitt. I panelet kan du godkjenne nye forslag og fjerne bilder. To ulike kontoer som rapporterer samme bilde, skjuler det automatisk. Bruk `revoke` i kommandoen over for å trekke tilbake moderatortilgangen.

### Valgfri Ollama-kontroll

Køen ligger i SQLite, og Ollama starter neste bilde så snart det er ledig. Innsenderen kan se den komprimerte, private kopien mens jobben venter. Godkjenn manuelt i panelet for å hoppe over en kontroll som venter, eller be om å avbryte en som pågår. Bilder som passerer, og bilder modellen er usikker på, vises i panelet til manuell godkjenning. En tydelig avvisning sletter selve bildet. Hvis modellen feiler to ganger, går bildet til manuell vurdering.

Ollama kontrollerer upassende bildeinnhold. Den får selve bildet og vurderer synlige barn, nakenhet, seksuelt innhold og grafisk vold. Om bildet viser riktig vare vurderes ved manuell godkjenning. Open Food Facts-oppslag skjer separat via strekkoden.

Den valgfrie Docker-tjenesten kjører lokalt, uten offentlig port. På en liten server kan du prøve en lett synsmodell. Docker-tjenesten har som standard maks 2 GiB RAM og 1,5 CPU-kjerner. Det er et tak for containeren, ikke et mål på hvor mye modellen trenger. Du kan endre grensene i `.env` eller bruke en lokal Ollama-instans på en annen maskin.

For å bruke Docker-tjenesten, legg til i `.env`:

```dotenv
MATBOD_IMAGE_AI_URL=http://ollama:11434
MATBOD_IMAGE_AI_MODEL=moondream
```

Start Ollama, last ned modellen og bygg Matbod med den nye konfigurasjonen:

```sh
sudo docker compose --profile image-ai up -d ollama
sudo docker compose --profile image-ai exec ollama ollama pull moondream
sudo docker compose up -d --build matbod matbod-web
```

Hvis du bruker en eksisterende lokal Ollama-instans, oppgi adressen containeren kan nå og navnet på den installerte synsmodellen. La URL og modellnavn være tomme for manuell moderering.

Se etter `Ollama-bildekontroll` i `sudo docker compose logs matbod`. Loggen viser tiden for forespørselen, inkludert eventuell innlasting av modellen. På Linux viser den også samlet CPU-bruk for verten i gjennomsnitt under forespørselen og høyeste registrerte ettsekundsintervall når kontrollen varer lenge nok. Dette inkluderer andre jobber på samme vert. Kjør `sudo docker stats` før og under en kontroll for å sammenligne CPU og minne for Ollama og de andre kjørende containerne hver for seg.

Ved direkte kjøring av serveren eller servertestene må ImageMagick 7 med kommandoen `magick` være installert. Docker-imaget inkluderer det.

## Administrasjon av brukere

Gi en eksisterende Matbod-konto full administratortilgang fra serveren:

```sh
sudo docker compose exec matbod node image-admin.mjs grant 'din-epost@example.no' app
```

Last inn appen på nytt og åpne **Husstand → Administrasjon**. Der kan du søke opp brukere, avslutte alle økter, sperre eller gjenåpne kontoer og nullstille Matbod-passord. Sperring lar konto og boddata ligge i databasen. Administratorkontoer kan ikke sperres eller nullstilles fra panelet. Bruk `revoke` med rollen `app` for å fjerne tilgangen fra serveren.

Ved passordresetting gir du den genererte engangskoden privat til kontoeieren. Koden varer i én time og kan brukes under **Bruk tilbakestillingskode** på innloggingssiden. Kontoer uten Matbod-passord bruker passordgjenoppretting hos innloggingsleverandøren.

## Invitasjoner på e-post

E-post er valgfritt. Legg inn innstillingene fra e-postleverandøren i `.env` på serveren. Bruk en avsender som SMTP-kontoen har lov til å sende fra.

```dotenv
MATBOD_PUBLIC_URL=https://matbod.tempo100.eu
MATBOD_SMTP_HOST=smtp.example.no
MATBOD_SMTP_PORT=587
MATBOD_SMTP_USER=matbod@example.no
MATBOD_SMTP_PASSWORD=passord-fra-epostleverandoren
MATBOD_SMTP_FROM=matbod@example.no
```

Start den oppdaterte containeren. Bodens eier får da valget **Send invitasjon på e-post** eller **Vis invitasjonskode**. E-postlenken varer i sju dager og må brukes med e-postadressen den ble sendt til. Mottakeren kan bli med i nettversjonen med en gang. Ved senere innlogging i den installerte appen vises boden på samme konto.

For å åpne invitasjonslenker direkte i en installert app må utgivelsen være signert og domeneassosiasjonen satt opp. For Android setter du `MATBOD_ANDROID_CERT_FINGERPRINTS` til SHA-256-fingeravtrykket fra Play-appsigneringen eller sertifikatet som signerer APK-en du distribuerer. Skill flere avtrykk med komma. For iOS setter du `MATBOD_IOS_APP_ID` til `TEAMID.no.arildb.matbod` og aktiverer Associated Domains i Apple-profilen. Serveren publiserer dokumentene under `/.well-known/`. Valgfrie `MATBOD_ANDROID_DOWNLOAD_URL` og `MATBOD_IOS_DOWNLOAD_URL` viser lenker til distribusjonskanalene på innloggingssiden som åpnes fra invitasjonen.

- [Android App Links](https://developer.android.com/training/app-links/troubleshoot)
- [Apple Associated Domains](https://developer.apple.com/documentation/xcode/supporting-associated-domains)

## Personvernside i Docker

Matbod kan vise personvernerklæringen på `/privacy` uten innlogging. Sett inn faktiske verdier i `.env` og start containeren på nytt fra den eksisterende prosjektmappen:

```dotenv
MATBOD_PRIVACY_CONTROLLER="Fornavn Etternavn"
MATBOD_PRIVACY_EMAIL=kontakt@example.no
MATBOD_PRIVACY_URL=https://matbod.tempo100.eu/privacy
```

Ved bruk av en offentlig proxy kan du oppgi leverandør i `MATBOD_PRIVACY_WEB_PROVIDER` (for eksempel `Cloudflare`). Hvis databasen sikkerhetskopieres, bruk `MATBOD_PRIVACY_BACKUP_RETENTION` til å beskrive faktisk oppbevaring og sletting av kopiene.

```sh
sudo docker compose up -d --build
curl -fsS http://localhost:8080/privacy
```

Den offentlige URL-en må gi HTTP 200 over HTTPS uten innlogging før du bruker den i Play Console. Hvis du har Cloudflare Tunnel på hjemmeserveren, kan du publisere `matbod.tempo100.eu` med stifilter `^/privacy/?$` mot `http://127.0.0.1:8080` når tunnelprosessen kjører på verten. En tunnel i en separat container må bruke en adresse som når Matbod-serveren fra containeren. Sett `MATBOD_PRIVACY_WEB_PROVIDER=Cloudflare` hvis du bruker den løsningen. Hvis du bruker en separat offentlig personvernside, sett `MATBOD_PRIVACY_URL` til adressen til den siden. Det er nok at URL-en er konfigurert på serveren for at Matbod-appen skal vise personvernlenken.

`MATBOD_PUBLIC_URL` brukes ved ekstern tilgang til API-et og sosial innlogging. Den variabelen behøves bare hvis du har publisert hele det nødvendige API-et, også for slettesiden på nett. Du kan konfigurere en egen `MATBOD_DELETION_URL` når den nettadressen er tilgjengelig.

## Demokonto for Google Play

Bruk en separat Compose-instans til gjennomgang, med egen SQLite-database og syntetiske varer. Vent til den offentlige HTTPS-adressen er satt opp og testet over mobilnett før du sender appen til gjennomgang.

Kjør dette fra prosjektmappen på hjemmeserveren:

```bash
sudo env MATBOD_BIND_IP=127.0.0.1 MATBOD_HOST_PORT=8090 MATBOD_REVIEW_INSTANCE=true \
  docker compose -p matbod-review up -d --build
curl -fsS http://127.0.0.1:8090/health

sudo -v
read -r -s -p 'Nytt passord for Google Play: ' matbod_review_password
printf '\n'
printf '%s\n' "$matbod_review_password" | \
  sudo docker compose -p matbod-review exec -T matbod node /app/review-account.mjs google-review@example.com
unset matbod_review_password
```

Compose-prosjektet `matbod-review` bruker et eget datavolum. Kontoen er eier av **Matbod Demo** og kan prøve medlemsstyring uten tilgang til private boder. Oppsettet kan kjøres igjen med samme passord. For å bytte passord, logg inn på testkontoen og bruk **Husstand → Profil → Endre passord**.

Koble en offentlig HTTPS-adresse, for eksempel `https://matbod-review.tempo100.eu`, til `http://127.0.0.1:8090` i en reverse proxy eller tunnel som kjører på verten. Test innloggingen fra Android med Wi-Fi slått av. Under **Appinnhold → Apptilgang** i Play Console, legg inn testbruker og passord i feltene Google viser. Bruk deretter denne instruksjonen med den verifiserte adressen:

> Open Matbod and enter https://matbod-review.tempo100.eu in the Server address field. Sign in with the email and password provided. Open Matbod Demo to review pantry inventory and shared shopping lists. To test stock removal without a physical scanner, choose Ta ut → Ekstern strekkodeskanner → Skriv inn strekkode and enter 11111111. Profile and household management are available under Husstand. To test account deletion or changing the password, register a separate disposable account on the same server so that these review credentials remain usable.

[Google Plays krav til innlogging under gjennomgang](https://support.google.com/googleplay/android-developer/answer/15748846)
