"""Writes Seeds/dev.sql, Vigie's demo: an organization, as plain SQL, timed from now().

Roost's seeds are SQL, and an app can't add a command that would go through its contexts
(FRICTIONS #81), so the demo's data lives here. Edit it, then run:

    python3 scripts/demo_seed.py

DemoSeedTests loads the result into the test database and opens each page.
"""
import pathlib
import sys

out = sys.argv[1] if len(sys.argv) > 1 else str(pathlib.Path(__file__).resolve().parent.parent / "Seeds" / "dev.sql")
# The hash of vigie-demo, every demo account's password, made once by Auth.hashPassword.
password_hash = "pbkdf2-sha256$600000$VumWToImLJbq6qA2v8ptfTk3jKosspX_2ewgaSz2iB4$q-HPfH8HZHGPs49o2QcjRFnQYsJ4qAKYyijg_BEB4mE"

ACME = "a0000000-0000-4000-8000-000000000001"
ROTATION_ID = "b0000000-0000-4000-8000-000000000001"
def cid(n): return f"b0000000-0000-4000-8000-{n + 100:012d}"
def uid(n): return f"d0000000-0000-4000-8000-{n:012d}"
def mid(n): return f"e0000000-0000-4000-8000-{n:012d}"
def iid(n): return f"f0000000-0000-4000-8000-{n:012d}"

# key, email, role, external, joined (days ago)
PEOPLE = [
    ("ada", "ada@acme.test", "admin", False, 40),
    ("noor", "noor@acme.test", "admin", False, 38),
    ("rex", "rex@acme.test", "responder", False, 36),
    ("sam", "sam@acme.test", "responder", False, 30),
    ("lea", "lea@acme.test", "responder", False, 21),
    ("olive", "olive@acme.test", "observer", False, 14),
    ("max", "max@partner.test", "responder", True, 9),
]
NAME = {
    "ada": "Ada Moreau", "noor": "Noor Haddad", "rex": "Rex Alvarez", "sam": "Sam Whitfield",
    "lea": "Léa Fontaine", "olive": "Olive Brennan", "max": "Max Keller",
}
USER = {key: uid(i + 1) for i, (key, *_rest) in enumerate(PEOPLE)}
ROLE = {key: role for key, _e, role, _x, _d in PEOPLE}
EXTERNAL = {key: ext for key, _e, _r, ext, _d in PEOPLE}
# The first alert goes to the responders, as UptimeContext sends it: by email.
ALERTED = sorted(email for _k, email, role, _x, _d in PEOPLE if role == "responder")
EMAIL = {key: email for key, email, *_ in PEOPLE}

# On call: Mondays at 09:00 in Paris, in this order. Only a confirmed phone puts someone in
# the rotation; the numbers are made up, and texts only go to /dev/texts.
ROTATION = ["rex", "sam", "lea", "max"]
PHONE = {"rex": "+33600000001", "sam": "+33600000002", "lea": "+33600000003", "max": "+33600000004"}
# Covers, in Paris time: who, for whom, from, to, created (minutes ago). `handoff` is the
# last Monday 09:00. The first is tonight's: Sam takes Rex's night, or, loaded on a Monday
# morning when Rex's turn ends first, Léa takes Sam's first night (`night_by`, `night_for`).
COVERS = [
    ("night_by", "night_for", "night", "night + interval '12 hours'", 40),
    ("lea", "sam", "handoff + interval '11 days 9 hours'", "handoff + interval '13 days 12 hours'", 35),
]
def person_sql(key):
    """A person's id in SQL: a literal, or the seed's variable for tonight's cover."""
    return key if key.startswith("night_") else f"'{USER[key]}'"


def email_sql(key):
    return f"{key}_email" if key.startswith("night_") else f"'{EMAIL[key]}'"


# The incidents that opened after the rotation was set up: Vigie mailed and texted the
# person on call, Rex, instead of mailing every responder.
PAGED = {1, 2}

# n, name, kind, base latency (ms), state: up, down, maintenance, heartbeat, archived
MONITORS = [
    (1, "Website", "http", 180, "up"),
    (2, "API", "http", 95, "up"),
    (3, "Checkout", "http", 240, "down"),
    (4, "Payments webhooks", "http", 130, "down"),
    (5, "Search", "http", 60, "up"),
    (6, "CDN edge Paris", "http", 25, "up"),
    (7, "Auth", "http", 70, "up"),
    (8, "Mobile backend", "http", 150, "maintenance"),
    (9, "Image resizer", "http", 310, "up"),
    (10, "Mailer", "http", 85, "up"),
    (11, "Admin", "http", 120, "up"),
    (12, "Grafana", "http", 200, "up"),
    (13, "Nightly backup", "heartbeat", 0, "heartbeat"),
    (14, "Search reindex", "heartbeat", 0, "heartbeat"),
    (15, "Legacy billing", "http", 140, "archived"),
]
MON = {name: mid(n) for n, name, *_ in MONITORS}
# The team's tools stay off the status page; some services go by another name there.
INTERNAL = {"Admin", "Grafana", "Nightly backup", "Search reindex"}
PUBLIC_NAME = {"Payments webhooks": "Payments", "CDN edge Paris": "CDN (Europe)", "Mobile backend": "Mobile app"}

# The last day's outages, in minutes ago: they're what the checks show.
OUTAGES = [  # monitor, from, until, failure
    ("Checkout", 23, 0, "Connection refused"),
    ("Payments webhooks", 6, 0, "Connection refused"),
    ("Search", 95, 41, "HTTP 503"),
    ("API", 840, 837, "Timeout after 10 s"),
]

# n, monitor, started (minutes ago), lasted (minutes, None: still down), assignee,
# closed (minutes after start) and by whom, cause, feed: (minutes after start, kind, author, body)
INCIDENTS = [
    (1, "Checkout", 23, None, "rex", None, None, None, [
        (0, "opened", None, "Checkout stopped answering: Connection refused."),
        (3, "taken", "rex", None),
        (5, "note", "rex", "Checkout returns 502s. The load balancer marks two of three backends unhealthy."),
        (8, "published", "rex", "Investigating. Some customers can't complete their purchase. We're looking into it."),
        (14, "note", "sam", "Backends 2 and 3 ran out of memory after the last deploy. Rolling it back."),
        (17, "published", "rex", "Identified. A faulty deploy took down part of checkout. We're rolling it back."),
    ]),
    (2, "Payments webhooks", 6, None, None, None, None, None, [
        (0, "opened", None, "Payments webhooks stopped answering: Connection refused."),
    ]),
    (3, "Search", 95, 54, "lea", None, None, None, [
        (0, "opened", None, "Search stopped answering: HTTP 503."),
        (4, "taken", "lea", None),
        (9, "note", "lea", "The reindex job locked the main index. Pausing it."),
        (54, "recovered", None, None),
        (60, "note", "lea", "The index is back. The reindex runs again tonight, on a copy this time."),
    ]),
    (4, "API", 840, 3, "rex", 40, "rex", "A deploy set the database pool to 2 connections. Rolled back.", [
        (0, "opened", None, "API stopped answering: Timeout after 10 s."),
        (1.5, "taken", "rex", None),
        (3, "recovered", None, None),
        (12, "note", "rex", "The pool is back to 20 connections. CI now refuses a deploy that sets it under 10."),
    ]),
    (5, "Website", 4440, 12, "noor", 50, "noor", "The CDN purged its whole cache at once, and the origin couldn't keep up.", [
        (0, "opened", None, "Website stopped answering: HTTP 503."),
        (2, "taken", "noor", None),
        (4, "published", "noor", "Investigating. The website is slow or unavailable for some visitors."),
        (6, "note", "noor", "The CDN's hit rate dropped to zero after a purge. The origin's CPU is at 100%."),
        (12, "recovered", None, None),
        (14, "published", "noor", "Resolved. The website is back to normal."),
    ]),
    (6, "Checkout", 8820, 31, "rex", 90, "rex", "Our payment provider had an outage in its EU region.", [
        (0, "opened", None, "Checkout stopped answering: HTTP 502."),
        (2, "taken", "max", None),
        (3, "note", "max", "The payment provider's API answers 500 for EU cards. Their status page says nothing yet."),
        (5, "published", "max", "Investigating. Payments fail for some customers in Europe."),
        (8, "handed_over", "max", "Rex Alvarez"),
        (8, "note", "max", "Rex knows the provider's support team: over to him."),
        (8, "alert_delivered", None, "Mail delivered to rex@acme.test"),
        (11, "published", "rex", "Identified. Our payment provider has an outage in its EU region. We're in touch with them."),
        (24, "published", "rex", "Monitoring. The provider has rolled out a fix. Payments go through again, and we're watching."),
        (31, "recovered", None, None),
        (35, "published", "rex", "Resolved. Payments work normally again."),
    ]),
    (7, "Auth", 13035, 2, "sam", 20, "sam", "A certificate rotation restarted every auth pod at once.", [
        (0, "opened", None, "Auth stopped answering: Connection refused."),
        (1, "taken", "sam", None),
        (2, "recovered", None, None),
        (6, "note", "sam", "The rotation now restarts the pods one at a time."),
    ]),
    (8, "Grafana", 24780, 22, "noor", 45, "noor", "Grafana's disk filled up with old dashboard snapshots.", [
        (0, "opened", None, "Grafana stopped answering: Timeout after 10 s."),
        (15, "escalated", None, "Nobody took the incident within 15 min. Vigie alerts the admins."),
        (17, "taken", "noor", None),
        (19, "note", "noor", "The disk is full. Deleting the snapshots older than 30 days."),
        (22, "recovered", None, None),
    ]),
    (9, "Mobile backend", 29400, 45, "rex", 120, "rex", "The API gateway's certificate expired.", [
        (0, "opened", None, "Mobile backend stopped answering: Certificate rejected."),
        (3, "taken", "rex", None),
        (6, "published", "rex", "Investigating. The mobile app can't connect."),
        (20, "note", "rex", "The gateway's certificate expired at midnight UTC. Its renewal was manual."),
        (25, "published", "rex", "Identified. An expired certificate blocks the app's connections. We're renewing it."),
        (45, "recovered", None, None),
        (47, "published", "rex", "Resolved. The app connects again."),
    ]),
    (10, "Mailer", 36200, 7, "sam", 30, "sam", "Our SMTP relay rate-limited us after the newsletter went out.", [
        (0, "opened", None, "Mailer stopped answering: Timeout after 10 s."),
        (2, "taken", "sam", None),
        (7, "recovered", None, None),
    ]),
]


def q(text):
    return "NULL" if text is None else "'" + text.replace("'", "''") + "'"


def ago(minutes):
    return f"t0 - interval '{minutes} minutes'"


def slug(name):
    return name.lower().replace(" ", "-")


lines = []
add = lines.append

add("""-- Vigie's demo: Acme Cloud, seven people, fifteen monitors and a month of incidents.
-- `roost db setup` runs it in development, and `swift run Vigie db seed` runs it again.
-- It does nothing when the demo is already there. Every time is counted back from now.
--
-- Everyone's password is vigie-demo. Log in as ada@acme.test (an admin) or as
-- rex@acme.test (a responder).
--
-- The monitors check Vigie's own /health, so they stay up while the server runs on port
-- 8080. Checkout and Payments webhooks check a closed port, so they stay down.
-- Written by scripts/demo_seed.py: edit the script, then run it again.

DO $seed$
DECLARE
    acme constant uuid := '""" + ACME + """';
    t0 constant timestamptz := now();
    -- In Paris time: the rotation's last handoff half an hour ago or before, Monday 09:00,
    -- when Rex's turn started (half an hour back, so that he was on call when the open
    -- incidents started); and tonight's cover.
    handoff timestamp;
    night timestamp;
    night_by uuid;
    night_for uuid;
    night_by_email text;
    night_for_email text;
BEGIN
    IF EXISTS (SELECT 1 FROM organizations WHERE id = acme) THEN
        RAISE NOTICE 'The demo is already there.';
        RETURN;
    END IF;
""")

add("    -- People. The hash is vigie-demo's, made by Auth.hashPassword.")
add("    INSERT INTO users (id, email, name, hashed_password, created_at) VALUES")
add(",\n".join(
    f"        ('{USER[key]}', {q(email)}, {q(NAME[key])}, {q(password_hash)}, t0 - interval '{days} days')"
    for key, email, _r, _x, days in PEOPLE
) + ";")
add("")
add("    INSERT INTO organizations (id, name, escalation_minutes, created_at)")
add("        VALUES (acme, 'Acme Cloud', 15, t0 - interval '40 days');")
add("")
add("    INSERT INTO memberships (organization_id, user_id, role, external, invited_by, created_at) VALUES")
add(",\n".join(
    f"        (acme, '{USER[key]}', '{role}', {str(ext).lower()}, "
    + ("NULL" if key == "ada" else f"'{USER['ada']}'")
    + f", t0 - interval '{days} days')"
    for key, _e, role, ext, days in PEOPLE
) + ";")
add("")

add("    -- Monitors.")
add("    INSERT INTO monitors (id, organization_id, name, url, kind, period_minutes, ping_token, created_at,")
add("                          last_status, last_failure, last_checked_at, archived_at, on_status_page, public_name) VALUES")
rows = []
for n, name, kind, _base, state in MONITORS:
    if kind == "heartbeat":
        url, period, token = "''", "1440", q(f"demo{n:04d}{slug(name).replace('-', '')}")
        checked = ago(120)
    else:
        url = q(f"http://127.0.0.1:9/{slug(name)}" if state == "down" else f"http://127.0.0.1:8080/health?service={slug(name)}")
        period, token, checked = "NULL", "NULL", "t0"
    # During a window the monitor shows maintenance, whatever its checks say.
    status = {"down": "'down'", "maintenance": "'maintenance'"}.get(state, "'up'")
    failure = q("Connection refused") if state == "down" else "NULL"
    archived = "NULL"
    if state == "archived":
        archived, checked = ago(5 * 1440), ago(5 * 1440)
    shown = "false" if name in INTERNAL else "NULL"
    public = q(PUBLIC_NAME[name]) if name in PUBLIC_NAME else "NULL"
    rows.append(f"        ('{mid(n)}', acme, {q(name)}, {url}, '{kind}', {period}, {token}, t0 - interval '35 days' + interval '{n} hours',\n"
                f"         {status}, {failure}, {checked}, {archived}, {shown}, {public})")
add(",\n".join(rows) + ";")
add("")

add("    -- A check a minute for the last day: a daily wave, some noise, a rare spike, and the outages.")
add("    INSERT INTO checks (monitor_id, status, latency_ms, failure, created_at, updated_at)")
add("    SELECT m.id,")
add("           CASE WHEN o.failure IS NULL THEN 'up' ELSE 'down' END,")
add("           CASE WHEN o.failure IS NULL THEN greatest(5, round(m.base")
add("               * (1 + 0.25 * sin(2 * pi() * minute / 1440.0))")
add("               * (0.85 + (abs(hashtext(m.id::text || minute)) % 30) / 100.0)")
add("               * CASE WHEN abs(hashtext(minute || m.id::text)) % 131 = 0 THEN 3 ELSE 1 END)) END,")
add("           o.failure,")
add("           t0 - minute * interval '1 minute', t0 - minute * interval '1 minute'")
add("    FROM (VALUES")
add(",\n".join(f"        ('{mid(n)}'::uuid, {base})" for n, _name, kind, base, state in MONITORS if kind == "http" and state != "archived"))
add("    ) AS m(id, base)")
add("    CROSS JOIN generate_series(0, 1439) AS minute")
add("    LEFT JOIN (VALUES")
add(",\n".join(f"        ('{MON[name]}'::uuid, {start}, {until}, {q(failure)})" for name, start, until, failure in OUTAGES))
add("    ) AS o(monitor_id, starts, ends, failure) ON o.monitor_id = m.id AND minute BETWEEN o.ends AND o.starts;")
add("")
add("    -- The heartbeats pinged two hours ago.")
add("    INSERT INTO checks (monitor_id, status, created_at, updated_at) VALUES")
add(",\n".join(f"        ('{mid(n)}', 'up', {ago(120)}, {ago(120)})" for n, _name, kind, *_ in MONITORS if kind == "heartbeat") + ";")
add("")
add("    UPDATE monitors SET last_latency_ms = c.latency_ms")
add("    FROM (SELECT DISTINCT ON (monitor_id) monitor_id, latency_ms FROM checks")
add("          WHERE monitor_id IN (SELECT id FROM monitors WHERE organization_id = acme)")
add("          ORDER BY monitor_id, created_at DESC) AS c")
add("    WHERE monitors.id = c.monitor_id;")
add("")

add("    -- Maintenance: one under way, one planned.")
add("    INSERT INTO maintenance_windows (monitor_id, starts_at, ends_at, reason, created_by, created_at) VALUES")
add(f"        ('{MON['Mobile backend']}', {ago(60)}, t0 + interval '60 minutes', 'Database upgrade to PostgreSQL 18', '{USER['noor']}', t0 - interval '1 day'),")
add(f"        ('{MON['Website']}', t0 + interval '3 days', t0 + interval '3 days 1 hour', 'Datacenter move', '{USER['ada']}', t0 - interval '2 days');")
add("")

add("    -- On call: the phones, the rotation, and two covers.")
add("    UPDATE users SET phone = p.phone, phone_confirmed_at = created_at + interval '1 day'")
add("    FROM (VALUES " + ", ".join(f"('{USER[key]}'::uuid, '{phone}')" for key, phone in PHONE.items()) + ") AS p(id, phone)")
add("    WHERE users.id = p.id;")
add("    handoff := date_trunc('week', (t0 - interval '30 minutes') AT TIME ZONE 'Europe/Paris') + interval '9 hours';")
add("    IF handoff > (t0 - interval '30 minutes') AT TIME ZONE 'Europe/Paris' THEN")
add("        handoff := handoff - interval '7 days';")
add("    END IF;")
add("    night := date_trunc('hour', t0 AT TIME ZONE 'Europe/Paris') + interval '3 hours';")
add("    IF night + interval '12 hours' <= handoff + interval '7 days' THEN")
add(f"        night_by := '{USER['sam']}'; night_by_email := '{EMAIL['sam']}';")
add(f"        night_for := '{USER['rex']}'; night_for_email := '{EMAIL['rex']}';")
add("    ELSE")
add("        night := handoff + interval '7 days 9 hours';")
add(f"        night_by := '{USER['lea']}'; night_by_email := '{EMAIL['lea']}';")
add(f"        night_for := '{USER['sam']}'; night_for_email := '{EMAIL['sam']}';")
add("    END IF;")
add("    INSERT INTO rotations (id, organization_id, cadence, weekday, minute, time_zone, starts_at, updated_at)")
add(f"        VALUES ('{ROTATION_ID}', acme, 'weekly', 2, 540, 'Europe/Paris', handoff AT TIME ZONE 'Europe/Paris', {ago(50)});")
add("    INSERT INTO rotation_members (rotation_id, user_id, position) VALUES")
add(",\n".join(f"        ('{ROTATION_ID}', '{USER[key]}', {i})" for i, key in enumerate(ROTATION)) + ";")
add("    INSERT INTO on_call_covers (id, organization_id, user_id, starts_at, ends_at, created_by, created_at) VALUES")
add(",\n".join(
    f"        ('{cid(i)}', acme, {person_sql(who)}, ({start}) AT TIME ZONE 'Europe/Paris', ({end}) AT TIME ZONE 'Europe/Paris', {person_sql(who)}, {ago(created)})"
    for i, (who, _for, start, end, created) in enumerate(COVERS)
) + ";")
add("")

add("    -- Incidents, then their feeds and status page updates.")
add("    INSERT INTO incidents (id, monitor_id, started_at, ended_at, assignee_id, closed_at, closed_by, cause, created_at, updated_at) VALUES")
rows = []
for n, monitor, start, lasted, assignee, closed, closer, cause, _feed in INCIDENTS:
    ended = "NULL" if lasted is None else ago(start - lasted)
    rows.append(
        f"        ('{iid(n)}', '{MON[monitor]}', {ago(start)}, {ended}, "
        + ("NULL" if assignee is None else f"'{USER[assignee]}'") + ", "
        + ("NULL" if closed is None else ago(start - closed)) + ", "
        + ("NULL" if closer is None else f"'{USER[closer]}'") + f", {q(cause)}, {ago(start)}, {ago(start)})"
    )
add(",\n".join(rows) + ";")
add("")

# Two post-mortems written after the fact: what customers went through, and what's left to do.
IMPACT = {
    6: "About 30% of card payments from Europe failed for 31 minutes. Customers could retry; no order was charged twice.",
    9: "The mobile app couldn't connect for 45 minutes. The website kept working.",
}
FOLLOW_UPS = [
    # incident, title, owner, created by, done (days ago) or None
    (6, "Fail over to the backup payment provider automatically", "rex", "rex", None),
    (6, "Subscribe to the provider's status page in #payments", "max", "rex", 5),
    (9, "Renew the gateway's certificate automatically", "rex", "rex", 18),
    (9, "Alert 14 days before a certificate expires", "sam", "rex", 17),
    (9, "Document the manual renewal, in case automation fails", None, "noor", None),
]
for n, text in IMPACT.items():
    add(f"    UPDATE incidents SET impact = {q(text)} WHERE id = '{iid(n)}';")
add("    INSERT INTO follow_ups (incident_id, title, owner_id, created_by, created_at, done_at, done_by) VALUES")
add(",\n".join(
    f"        ('{iid(n)}', {q(title)}, " + ("NULL" if owner is None else f"'{USER[owner]}'") + f", '{USER[by]}', "
    + next(f"{ago(start - closed - 30)}" for m, _mon, start, _l, _a, closed, *_ in INCIDENTS if m == n) + ", "
    + ("NULL, NULL" if done is None else f"t0 - interval '{done} days', '{USER[owner]}'") + ")"
    for n, title, owner, by, done in FOLLOW_UPS
) + ";")
add("")

# The feed, in the order it was written: the table numbers its entries.
entries = []
for n, monitor, start, lasted, assignee, closed, closer, cause, feed in INCIDENTS:
    items = list(feed)
    if n in PAGED:
        # The person on call gets a mail and a text.
        items.append((0.3, "alert_delivered", None, f"Mail delivered to {EMAIL['rex']}"))
        items.append((0.35, "alert_delivered", None, f"Texted {NAME['rex']} at {PHONE['rex']}"))
    else:
        # Before the rotation, Vigie mailed each responder a few seconds after the incident opened.
        for index, email in enumerate(ALERTED):
            items.append((0.3 + index * 0.05, "alert_delivered", None, f"Mail delivered to {email}"))
    if closed is not None:
        items.append((closed, "closed", closer, cause))
    for at, kind, author, body in items:
        entries.append((start - at, n, kind, author, body))
entries.sort(key=lambda e: -e[0])
add("    INSERT INTO incident_entries (incident_id, kind, body, author_id, author_email, author_name, author_role, author_external, created_at) VALUES")
rows = []
for minutes, n, kind, author, body in entries:
    if author is None:
        who = "NULL, 'Vigie', NULL, NULL, false"
    else:
        email = next(e for k, e, *_ in PEOPLE if k == author)
        who = f"'{USER[author]}', {q(email)}, {q(NAME[author])}, '{ROLE[author]}', {str(EXTERNAL[author]).lower()}"
    rows.append(f"        ('{iid(n)}', '{kind}', {q(body)}, {who}, t0 - interval '{round(minutes * 60)} seconds')")
add(",\n".join(rows) + ";")
add("")

add("    INSERT INTO status_updates (incident_id, stage, message, author_id, created_at) VALUES")
rows = []
for n, monitor, start, *_rest, feed in INCIDENTS:
    for at, kind, author, body in feed:
        if kind != "published":
            continue
        stage, message = body.split(". ", 1)
        rows.append(f"        ('{iid(n)}', '{stage.lower()}', {q(message)}, '{USER[author]}', t0 - interval '{round((start - at) * 60)} seconds')")
add(",\n".join(rows) + ";")
add("")

add("    -- The texts Vigie sent Rex, as /dev/texts shows them, and whom each incident paged.")
add("    INSERT INTO pages (incident_id, user_id, phone, created_at) VALUES")
add(",\n".join(
    f"        ('{iid(n)}', '{USER['rex']}', '{PHONE['rex']}', t0 - interval '{round((start - 0.35) * 60)} seconds')"
    for n, _m, start, *_ in INCIDENTS if n in PAGED
) + ";")
add("    INSERT INTO text_messages (direction, phone, body, created_at) VALUES")
add(",\n".join(
    f"        ('out', '{PHONE['rex']}', "
    + q(f"Vigie: {monitor} is down (Connection refused). Reply 1 to take it. http://127.0.0.1:8080/incidents/{iid(n)}")
    + f", t0 - interval '{round((start - 0.35) * 60)} seconds')"
    for n, monitor, start, *_ in INCIDENTS if n in PAGED
) + ";")
add("")

add("    -- The audit log's first lines.")
add("    INSERT INTO audit_events (organization_id, actor_id, actor_email, action, subject_type, subject_id, details, reason, created_at) VALUES")
rows = [f"        (acme, '{USER['ada']}', 'ada@acme.test', 'organization.created', 'organization', acme::text, '{{\"name\":\"Acme Cloud\"}}', NULL, t0 - interval '40 days')"]
for n, name, *_ in MONITORS:
    rows.append(f"        (acme, '{USER['ada']}', 'ada@acme.test', 'monitor.created', 'monitor', '{mid(n)}', '{{}}', NULL, t0 - interval '35 days' + interval '{n} hours')")
rows.append(f"        (acme, '{USER['ada']}', 'ada@acme.test', 'monitor.archived', 'monitor', '{MON['Legacy billing']}', '{{\"name\":\"Legacy billing\"}}', 'Replaced by Payments webhooks', {ago(5 * 1440)})")
rows.append(
    f"        (acme, '{USER['noor']}', 'noor@acme.test', 'maintenance.scheduled', 'monitor', '{MON['Mobile backend']}',\n"
    f"         '{{\"monitor\":\"Mobile backend\",\"window\":\"' || to_char(({ago(60)}) AT TIME ZONE 'UTC', 'YYYY-MM-DD HH24:MI') || ' → '\n"
    f"             || to_char((t0 + interval '60 minutes') AT TIME ZONE 'UTC', 'HH24:MI') || ' UTC\"}}', NULL, t0 - interval '1 day')")
rows.append(
    f"        (acme, '{USER['ada']}', 'ada@acme.test', 'on_call.rotation_saved', 'rotation', '{ROTATION_ID}',\n"
    f"         '{{\"handoff\":\"Mondays at 09:00, Europe/Paris\",\"members\":\"{', '.join(EMAIL[k] for k in ROTATION)}\"}}', NULL, {ago(50)})")
for i, (who, whom, start, end, created) in enumerate(COVERS):
    rows.append(
        f"        (acme, {person_sql(who)}, {email_sql(who)}, 'on_call.cover_added', 'cover', '{cid(i)}',\n"
        f"         json_build_object('covers', {email_sql(who)}, 'for', {email_sql(whom)}, 'from', to_char({start}, 'YYYY-MM-DD HH24:MI'),\n"
        f"             'to', to_char({end}, 'YYYY-MM-DD HH24:MI') || ', Europe/Paris')::text, NULL, {ago(created)})")
add(",\n".join(rows) + ";")
add("END")
add("$seed$;")

open(out, "w").write("\n".join(lines) + "\n")
print(f"wrote {out}: {len(entries)} feed entries")
