# Deploy Blossom Radar

Build the image from the repository’s Dockerfile. Run the `web` and
`collector` processes from the [Procfile](../Procfile) against the same
PostgreSQL database. Expose only `web` on port 3000 and use `/up` for readiness.
Terminate HTTPS at a reverse proxy that forwards the original request scheme.

Set `DATABASE_URL` and `SECRET_KEY_BASE` at runtime. Configure the token and
source key for each provider you want to collect, using [.env.example](../.env.example)
for the variable names. Set `RADAR_COLLECTION_INTERVAL_SECONDS` to choose the
collection interval.

Run `bin/rails db:prepare` before starting the services. A new database seeds
one public source per configured provider. When adding a provider to an
existing database, run `bin/rails db:seed` to create its source. Set up database
backups to preserve observation history.

To deploy on [Blossom](https://blossom88.com/), use the [app plan](../app_plan.yml)
and link PostgreSQL as `DATABASE_URL`. Configure `bin/rails db:prepare` as the
[release command](../deploy_hooks.yml).
