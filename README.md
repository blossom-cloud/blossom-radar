# Blossom Radar

Compare Hetzner and DigitalOcean server prices and availability by region.
See current provider signals and up to 30 days of history before picking a
server or a fallback.

[Open Radar](https://radar.blossom88.com/) ·
[Blossom Tools](https://blossom88.com/tools/blossom-radar/) ·
[API and MCP](https://radar.blossom88.com/developers)

<p>
  <a href="https://blossom88.com/"><img src="https://blossom88.com/_docs/assets/images/logos/blossom.webp" alt="" width="24" height="24"> <strong>Blossom</strong></a><br>
  Deploy apps in your own cloud. Blossom handles the servers.
</p>

## Run locally

You need Ruby 4.0, PostgreSQL, and an API token for at least one provider.
Copy `.env.example` to `.env`. Set the corresponding provider token and
choose a local source key, such as `local-hetzner` for `HETZNER_SOURCE_KEY`.
Set `DATABASE_URL` or use the local PostgreSQL defaults.

    bin/setup --skip-server
    bin/rails radar:collect
    bin/dev

Open <http://127.0.0.1:3048>. Run `bin/collect` in a separate terminal to keep
collecting observations. Use `bin/rails test` to run the test suite.

[Deploy Radar](docs/deployment.md) · [MIT license](LICENSE).
Bundled Inter fonts use the [SIL Open Font License](public/fonts/LICENSE.txt).
