# Matbod web preview

This Compose service builds the Flutter app for the browser and serves it through Nginx.
The existing `matbod` service remains the API and database-backed backend.

## Local/server deployment

From the repository root:

```sh
docker compose up -d --build matbod matbod-web
```

The browser app is published on `127.0.0.1:8091`. In the Cloudflare Tunnel, route
`matbod.tempo100.eu` to `http://localhost:8091` so the browser receives HTTPS.

The web build uses `https://matbod.tempo100.eu/api` as its API address. Nginx forwards
`/api/*` to the private Compose service `matbod:8080`, so browser requests are
same-origin and do not need CORS configuration.

The camera scanner needs browser camera permission and HTTPS. Barcode scanning can also
be tested with a USB/Bluetooth scanner or manual entry.
