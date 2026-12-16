# Vigie

Vigie watches websites and cron jobs. When one goes down, it opens an incident, alerts
the people on call, and gives them a war room to fix it together and keep customers
informed.

It's a working app, built with [Roost](https://github.com/roost-framework/swift-roost)
to show what the Swift framework handles in real conditions: live pages, background jobs,
email, presence, an API, and a test suite that covers them.

![The monitors list during an outage: two monitors down, one of them not taken yet](docs/screenshots/monitors.png)

## What it does

- **Checks.** Vigie checks an HTTP monitor every minute and records why a check failed,
  such as a timeout, a refused connection, an HTTP 503 or a rejected certificate. A
  heartbeat monitor waits for your cron job to ping it, and goes down when a ping is late.
- **The list.** What's down comes first, in the order it needs someone. A search reads
  names and addresses; the counts at the top show one state alone; monitors filter by
  kind and sort by name, speed or age. The URL keeps all of it. Archived monitors leave
  the list for a page of their own, with who archived each one and why.
- **Incidents.** A failed check opens an incident and emails the responders, or calls a
  webhook. A responder or an admin takes it, and can hand it to a teammate, who gets an
  email. If nobody takes it within the organization's delay, Vigie alerts the admins.
- **The war room.** Each incident has a page with its timeline, the downtime clock, who
  has it, when Vigie will alert the admins, and internal notes. Responders publish
  updates to the status page from the same page, and everyone sees who else has it open.
- **A public status page.** It shows what's down now and the incidents of the last two
  weeks, and emails its subscribers each update. Each monitor is either shown, under the
  name customers know, or kept internal.
- **Maintenance windows.** During a window, a failure opens no incident, alerts nobody and
  doesn't count against uptime.
- **Organizations.** Each member is an admin, a responder or an observer, and can be an
  external member, such as a contractor. Admins invite people and change roles. Everyone
  appears by name, and resets a forgotten password by email. The organization's page has
  tabs: members, escalation, API tokens and the audit log.
- **Post-mortems.** A closed incident gets a post-mortem with its impact, cause, timeline
  and follow-up actions, each with an owner and ticked once done. It prints, and exports
  to Markdown.
- **Records.** The app keeps an audit log that searches by person, kind of change and
  days, and exports what it shows to CSV. It sends monthly uptime reports by email, and
  serves README badges.
- **A REST API**, with read or write tokens.

## Try it

You need Swift 6.3 on macOS 15 or later, [roost-cli](https://github.com/roost-framework/roost-cli)
and a container runtime for the development database.

```sh
roost db setup    # starts PostgreSQL, creates and migrates the database, loads the demo
roost server      # http://127.0.0.1:8080
```

Log in as `ada@acme.test` (an admin) or `rex@acme.test` (a responder). Every demo account
uses the password `vigie-demo`. The texts Vigie sends, to made-up numbers, show at
`/dev/texts`.

The demo is [`Seeds/dev.sql`](Seeds/dev.sql), written by
[`scripts/demo_seed.py`](scripts/demo_seed.py). It creates the Acme Cloud organization,
with seven people, fifteen monitors and a month of incidents, timed back from the moment
you load it. It contains:

- Checkout down for 23 minutes, taken by Rex, with notes and two status page updates;
- Payments webhooks down for 6 minutes, with nobody on it: Vigie texted Rex, who is on
  call, and in 9 minutes it alerts every responder and admin;
- an on-call rotation, Mondays at 09:00 in Paris: Rex this week, then Sam, Léa and Max.
  Sam covers Rex tonight, and Léa covers Sam next weekend;
- Search recovered but not closed;
- Mobile backend in maintenance;
- closed incidents with their causes and post-mortems, two of them with their impact and
  follow-ups;
- four internal tools kept off the status page, and three services renamed there.

Vigie keeps checking the demo monitors. They check Vigie's own `/health`, so they stay up
while the server runs on port 8080. Checkout and Payments webhooks check a closed port,
so they stay down. `roost db reset` reloads the demo with fresh times.

Alert emails go to the SMTP server in `ROOST_SMTP_URL`. [mise.toml](mise.toml) points it
to [Mailpit](https://mailpit.axllent.org) on port 1025, if you run one.

## The war room

![An incident's war room: the timeline on the left, the console on the right](docs/screenshots/war-room.png)

On the right, the console shows how long the site has been down, why, what customers see
on the status page, and who has the incident. While nobody has it, a timer shows when Vigie
will alert the admins. Everything on the page updates live, for every reader.

<p>
  <img src="docs/screenshots/war-room-dark.png" alt="The war room in dark mode" width="68%">
  <img src="docs/screenshots/phone.png" alt="The war room on a phone, with Take the incident docked at the bottom" width="28%">
</p>

The status page is what customers see:

![The public status page during the outage](docs/screenshots/status-page.png)

## How it's built

| Where | What |
|-------|------|
| `Sources/Vigie/Contexts` | The domain, one folder per area: `Monitoring` (checks, uptime, certificates, latency, reports), `Incidents` (the war room, escalation, post-mortems, the now rail), `OnCall` (the rotation, covers, pages and replies, the timeline, the channel), `Organizations`, `Accounts`, `StatusPages` (with maintenance), `Audit`. Each folder has one façade, its `…Context` type, which pages, the API and jobs call; a big one spreads over files named after it (`OrganizationsContext+Members.swift`). The rest of the folder is its inner workings, often pure and tested without a database. Monitoring has two: `MonitorsContext` for what members do, `UptimeContext` for what the checker records. `Support` holds what the areas share. |
| `Sources/Vigie/Live`, `Views` | The live pages (`LivePage`) and their ESW templates (`*.live.hesw`). A page re-renders when a PubSub broadcast reaches it, and the browser receives only the difference. |
| `Sources/Vigie/Channels` | Who has a war room open, through a channel and Roost's presence. |
| `Sources/Vigie/Jobs` | Checks, alerts, webhooks, certificates, escalation and monthly reports, on Roost's PostgreSQL job queue, with cron schedules and delays. |
| `Sources/Vigie/API` | The REST API, with its token authentication and JSON errors. |
| `Sources/Vigie/Migrations` | The schema, written with Spectro's migration DSL. |
| `Public` | The CSS, written by hand, and a few JS hooks: clocks, presence, the latency chart. |
| `Tests/VigieTests` | About 180 tests, written with Swift Testing and RoostTest, including end-to-end ones. |

Run the tests against the development database server:

```sh
ROOST_ENV=test swift test --no-parallel
```

`--no-parallel` keeps the suite under PostgreSQL's default connection limit
([FRICTIONS.md](FRICTIONS.md), #77).

### HTTP latency charts

The monitor page and its preview load latency when the live connection opens.
PostgreSQL 14 or later groups the last 24 hours into at most 288 five-minute
peaks. A bucket with a failed check breaks the line. The header uses all
responses for its peak and upper median, including answers in a bucket with
a failure. Heartbeats skip the query. The API still returns individual checks.

Background loading needs ESW and Roost checkouts that support `assignAsync`.
From the Vigie directory, start the server with both local paths set.

```sh
ROOST_FRAMEWORK_PATH="$PWD/../swift-roost" ROOST_ESW_PATH="$PWD/../ESW" roost server
```

With ESW 1.16 and Roost 4.2 the connected handler awaits the same aggregate.
An injected transaction repository also stays inside its handler. Background
reads use a fresh repository and check active membership again in SQL.

## What building it taught

[FRICTIONS.md](FRICTIONS.md) logs every place where Roost got in the way while Vigie was
built, about eighty in all. Each entry says what happened, how Vigie worked around it,
and what Phoenix or Ecto do instead. Many have since been fixed in Roost.
[docs/frictions-tri.md](docs/frictions-tri.md) sorts the ones still open into bugs,
small additions and larger projects.
