# Running Vigie on your own server

Vigie runs as three containers: PostgreSQL, a one-off container that applies the
migrations, and Vigie itself. A fourth, Caddy, serves it over HTTPS if you have no
proxy of your own. Everything is in [`compose.yaml`](../compose.yaml).

## The server

Any Linux server with Docker and Docker Compose v2 works: a DigitalOcean droplet (its
"Docker" image has both), a Hetzner or Scaleway server, a machine at home.

- **Memory:** Vigie uses about 55 MB once started. A server with 1 GB runs Vigie and
  PostgreSQL. Compiling the image needs about 4 GB: on a smaller server, build it
  elsewhere, or add swap for the build.
- **Network:** Vigie checks your sites from this server. Put it somewhere other than
  what it watches, or an outage takes both down together and nobody hears of it.
- **Ports:** 80 and 443 for Caddy, or the port of your choice behind your own proxy.

## Installing

1. Point your domain's DNS (an `A` record, and `AAAA` for IPv6) to the server.
2. Get the code and the configuration template:

   ```sh
   git clone https://github.com/Maartz/Vigie.git && cd Vigie
   cp example.env .env
   ```

3. Fill in `.env`. Every line is explained there; these are required:

   | Variable | What |
   |----------|------|
   | `ROOST_URL` | The address people open, like `https://vigie.example.com`. Links in mails and texts use it, and so does the Twilio webhook. |
   | `VIGIE_DOMAIN` | Its host, `vigie.example.com`, for Caddy's certificate. |
   | `ROOST_SECRET_KEY_BASE` | `openssl rand -base64 48`. It seals sessions and Twilio tokens. |
   | `DB_PASSWORD` | `openssl rand -hex 24`. Only Vigie talks to the database. |
   | `ROOST_SMTP_URL` | Your mail provider: `smtps://user:password@host:465`, or `smtp://…:587` for STARTTLS. Without it, no mail leaves the server. |
   | `VIGIE_MAIL_FROM` | The address mails come from, one your provider accepts. |

4. Start everything:

   ```sh
   docker compose -f compose.yaml -f compose.build.yaml --profile https up -d --build
   ```

   The first build compiles Swift and takes several minutes. Once a published image
   exists, `docker compose --profile https up -d` pulls it instead.

5. Open your domain and create your account. The first account of an instance creates
   its organization and administers it. After it, registration closes: people join
   from an invitation, sent from the organization's Members tab. Set
   `VIGIE_OPEN_REGISTRATION=true` to let anyone create an account and an organization.

Behind a proxy you already run (Traefik, nginx), leave out `--profile https`: Vigie
answers on port 8080, or `VIGIE_PORT`. The proxy must pass WebSocket upgrades: Vigie's
pages update live over one.

## Backups

Everything Vigie knows is in PostgreSQL, in the `db` volume. Dump it regularly, and
keep the dumps off the server:

```sh
docker compose exec -T db pg_dump -U vigie -Fc vigie > vigie-$(date +%F).dump
```

To restore a dump into an empty database, with Vigie stopped:

```sh
docker compose stop vigie
docker compose exec -T db pg_restore -U vigie -d vigie --clean --if-exists < vigie-2027-01-04.dump
docker compose start vigie
```

Keep `.env` with the backups, somewhere safe: without the same `ROOST_SECRET_KEY_BASE`,
the Twilio tokens in a dump don't open, and admins must enter them again.

## Updating

Back up first: a migration doesn't undo itself. Then:

```sh
git pull
docker compose -f compose.yaml -f compose.build.yaml --profile https up -d --build
```

The `migrate` container applies the new migrations before Vigie starts again. If one
fails, Vigie stays stopped on the old version's data: `docker compose logs migrate`
says why.

## Texts, with Twilio

Vigie texts whoever is on call, and the codes that confirm phone numbers. Each
organization uses its own Twilio account, and pays Twilio for its texts.

1. Create a Twilio account, and buy a number that can send texts in your people's
   countries.
2. In Vigie, as an admin: Organization, On-call tab, Texts, **Connect Twilio**. Paste the
   Account SID and the auth token from the Twilio console's home page, and the number.
   Vigie asks Twilio whether they work before it keeps them. The token is stored
   encrypted and never shown again.
3. Copy the URL the window shows, and paste it in Twilio, on the number's page, under
   "A message comes in" (a webhook, HTTP POST). That's how a reply 1 reaches Vigie.
4. Each person on call adds their number on their account page, and confirms it with
   the code Vigie texts.

Without Twilio, pages go by mail only, and the incident's feed says so.

## Knowing when Vigie itself is down

Vigie can't tell you it stopped. Two ways to hear of it from outside:

- **A heartbeat.** Create a check at [Healthchecks.io](https://healthchecks.io) (free,
  and you can host it yourself), Better Stack or Cronitor, expecting a ping every
  minute. Put its URL in `VIGIE_HEARTBEAT_URL`. Vigie calls it after each minute's
  checks went out; if the calls stop, that service warns you.
- **`/health/checks`.** It answers 200 while the checks run, and 503 once they stalled
  for 3 minutes, or when the database doesn't answer. Watch it from a monitor that runs
  elsewhere, a second Vigie included.

`/health` only says the server and its database answer: it's for proxies and load
balancers.

## Logs

```sh
docker compose logs -f vigie
```

Vigie never logs a Twilio token, a webhook's path or a mail's body.

## Trying the demo

To look around before using it for real, load the demo organization into a fresh
install, before creating any account:

```sh
docker compose exec -T db psql -U vigie -d vigie < Seeds/dev.sql
```

Every demo account uses the password `vigie-demo`, so don't keep it on a server others
can reach. To start over, `docker compose down --volumes` removes the database.
