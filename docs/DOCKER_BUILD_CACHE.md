# Raskere Docker-bygg

Webbygget bruker fortsatt Flutter 3.50.3 og eksisterende produksjonsinnstillinger.
Pakkeinstallasjonen var allerede skilt fra appkoden. Nå mellomlagres også Pub-
og npm-nedlastinger med BuildKit, og webkompileringen bruker --no-pub for å
unngå ny pakkeresolving. flutter pub get bruker eksisterende lockfil strengt.

Dockerfile-spesifikk ignore-fil begrenser webbyggkonteksten til mobile/ og
utelater lokale buildfiler, native mapper og hemmeligheter. Backend utelater
lokale data, node_modules og env-filer fra byggkonteksten. Ingen volum eller
kjøretidsinnstilling endres.

Oppdater på serveren:

```bash
cd ~/Matbod_app
git pull --ff-only origin feature/matbod-review
sudo docker compose up -d --build matbod matbod-web
```

La et pågående bygg fullføre før du henter endringen. Første bygg fyller ny
cache; senere bygg kan gjenbruke den. Ikke bruk --no-cache eller slett builder-
cache rutinemessig. Ved bare endringer i .env brukes docker compose up -d
uten --build. Ved kun serverkode: docker compose up -d --build matbod.

Endringen er kontrollert statisk for lagrekkefølge, montert Pub-cache i begge
Flutter-steg og uendrede runtimekommandoer. Docker/Flutter-build er ikke kjørt
i utviklingsmiljøet. Faktisk tidsgevinst må måles på serveren.
