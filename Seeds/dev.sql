-- Vigie's demo: Acme Cloud, seven people, fifteen monitors and a month of incidents.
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
    acme constant uuid := 'a0000000-0000-4000-8000-000000000001';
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

    -- People. The hash is vigie-demo's, made by Auth.hashPassword.
    INSERT INTO users (id, email, name, hashed_password, created_at) VALUES
        ('d0000000-0000-4000-8000-000000000001', 'ada@acme.test', 'Ada Moreau', 'pbkdf2-sha256$600000$VumWToImLJbq6qA2v8ptfTk3jKosspX_2ewgaSz2iB4$q-HPfH8HZHGPs49o2QcjRFnQYsJ4qAKYyijg_BEB4mE', t0 - interval '40 days'),
        ('d0000000-0000-4000-8000-000000000002', 'noor@acme.test', 'Noor Haddad', 'pbkdf2-sha256$600000$VumWToImLJbq6qA2v8ptfTk3jKosspX_2ewgaSz2iB4$q-HPfH8HZHGPs49o2QcjRFnQYsJ4qAKYyijg_BEB4mE', t0 - interval '38 days'),
        ('d0000000-0000-4000-8000-000000000003', 'rex@acme.test', 'Rex Alvarez', 'pbkdf2-sha256$600000$VumWToImLJbq6qA2v8ptfTk3jKosspX_2ewgaSz2iB4$q-HPfH8HZHGPs49o2QcjRFnQYsJ4qAKYyijg_BEB4mE', t0 - interval '36 days'),
        ('d0000000-0000-4000-8000-000000000004', 'sam@acme.test', 'Sam Whitfield', 'pbkdf2-sha256$600000$VumWToImLJbq6qA2v8ptfTk3jKosspX_2ewgaSz2iB4$q-HPfH8HZHGPs49o2QcjRFnQYsJ4qAKYyijg_BEB4mE', t0 - interval '30 days'),
        ('d0000000-0000-4000-8000-000000000005', 'lea@acme.test', 'Léa Fontaine', 'pbkdf2-sha256$600000$VumWToImLJbq6qA2v8ptfTk3jKosspX_2ewgaSz2iB4$q-HPfH8HZHGPs49o2QcjRFnQYsJ4qAKYyijg_BEB4mE', t0 - interval '21 days'),
        ('d0000000-0000-4000-8000-000000000006', 'olive@acme.test', 'Olive Brennan', 'pbkdf2-sha256$600000$VumWToImLJbq6qA2v8ptfTk3jKosspX_2ewgaSz2iB4$q-HPfH8HZHGPs49o2QcjRFnQYsJ4qAKYyijg_BEB4mE', t0 - interval '14 days'),
        ('d0000000-0000-4000-8000-000000000007', 'max@partner.test', 'Max Keller', 'pbkdf2-sha256$600000$VumWToImLJbq6qA2v8ptfTk3jKosspX_2ewgaSz2iB4$q-HPfH8HZHGPs49o2QcjRFnQYsJ4qAKYyijg_BEB4mE', t0 - interval '9 days');

    INSERT INTO organizations (id, name, escalation_minutes, created_at)
        VALUES (acme, 'Acme Cloud', 15, t0 - interval '40 days');

    INSERT INTO memberships (organization_id, user_id, role, external, invited_by, created_at) VALUES
        (acme, 'd0000000-0000-4000-8000-000000000001', 'admin', false, NULL, t0 - interval '40 days'),
        (acme, 'd0000000-0000-4000-8000-000000000002', 'admin', false, 'd0000000-0000-4000-8000-000000000001', t0 - interval '38 days'),
        (acme, 'd0000000-0000-4000-8000-000000000003', 'responder', false, 'd0000000-0000-4000-8000-000000000001', t0 - interval '36 days'),
        (acme, 'd0000000-0000-4000-8000-000000000004', 'responder', false, 'd0000000-0000-4000-8000-000000000001', t0 - interval '30 days'),
        (acme, 'd0000000-0000-4000-8000-000000000005', 'responder', false, 'd0000000-0000-4000-8000-000000000001', t0 - interval '21 days'),
        (acme, 'd0000000-0000-4000-8000-000000000006', 'observer', false, 'd0000000-0000-4000-8000-000000000001', t0 - interval '14 days'),
        (acme, 'd0000000-0000-4000-8000-000000000007', 'responder', true, 'd0000000-0000-4000-8000-000000000001', t0 - interval '9 days');

    -- Monitors.
    INSERT INTO monitors (id, organization_id, name, url, kind, period_minutes, ping_token, created_at,
                          last_status, last_failure, last_checked_at, archived_at, on_status_page, public_name) VALUES
        ('e0000000-0000-4000-8000-000000000001', acme, 'Website', 'http://127.0.0.1:8080/health?service=website', 'http', NULL, NULL, t0 - interval '35 days' + interval '1 hours',
         'up', NULL, t0, NULL, NULL, NULL),
        ('e0000000-0000-4000-8000-000000000002', acme, 'API', 'http://127.0.0.1:8080/health?service=api', 'http', NULL, NULL, t0 - interval '35 days' + interval '2 hours',
         'up', NULL, t0, NULL, NULL, NULL),
        ('e0000000-0000-4000-8000-000000000003', acme, 'Checkout', 'http://127.0.0.1:9/checkout', 'http', NULL, NULL, t0 - interval '35 days' + interval '3 hours',
         'down', 'Connection refused', t0, NULL, NULL, NULL),
        ('e0000000-0000-4000-8000-000000000004', acme, 'Payments webhooks', 'http://127.0.0.1:9/payments-webhooks', 'http', NULL, NULL, t0 - interval '35 days' + interval '4 hours',
         'down', 'Connection refused', t0, NULL, NULL, 'Payments'),
        ('e0000000-0000-4000-8000-000000000005', acme, 'Search', 'http://127.0.0.1:8080/health?service=search', 'http', NULL, NULL, t0 - interval '35 days' + interval '5 hours',
         'up', NULL, t0, NULL, NULL, NULL),
        ('e0000000-0000-4000-8000-000000000006', acme, 'CDN edge Paris', 'http://127.0.0.1:8080/health?service=cdn-edge-paris', 'http', NULL, NULL, t0 - interval '35 days' + interval '6 hours',
         'up', NULL, t0, NULL, NULL, 'CDN (Europe)'),
        ('e0000000-0000-4000-8000-000000000007', acme, 'Auth', 'http://127.0.0.1:8080/health?service=auth', 'http', NULL, NULL, t0 - interval '35 days' + interval '7 hours',
         'up', NULL, t0, NULL, NULL, NULL),
        ('e0000000-0000-4000-8000-000000000008', acme, 'Mobile backend', 'http://127.0.0.1:8080/health?service=mobile-backend', 'http', NULL, NULL, t0 - interval '35 days' + interval '8 hours',
         'maintenance', NULL, t0, NULL, NULL, 'Mobile app'),
        ('e0000000-0000-4000-8000-000000000009', acme, 'Image resizer', 'http://127.0.0.1:8080/health?service=image-resizer', 'http', NULL, NULL, t0 - interval '35 days' + interval '9 hours',
         'up', NULL, t0, NULL, NULL, NULL),
        ('e0000000-0000-4000-8000-000000000010', acme, 'Mailer', 'http://127.0.0.1:8080/health?service=mailer', 'http', NULL, NULL, t0 - interval '35 days' + interval '10 hours',
         'up', NULL, t0, NULL, NULL, NULL),
        ('e0000000-0000-4000-8000-000000000011', acme, 'Admin', 'http://127.0.0.1:8080/health?service=admin', 'http', NULL, NULL, t0 - interval '35 days' + interval '11 hours',
         'up', NULL, t0, NULL, false, NULL),
        ('e0000000-0000-4000-8000-000000000012', acme, 'Grafana', 'http://127.0.0.1:8080/health?service=grafana', 'http', NULL, NULL, t0 - interval '35 days' + interval '12 hours',
         'up', NULL, t0, NULL, false, NULL),
        ('e0000000-0000-4000-8000-000000000013', acme, 'Nightly backup', '', 'heartbeat', 1440, 'demo0013nightlybackup', t0 - interval '35 days' + interval '13 hours',
         'up', NULL, t0 - interval '120 minutes', NULL, false, NULL),
        ('e0000000-0000-4000-8000-000000000014', acme, 'Search reindex', '', 'heartbeat', 1440, 'demo0014searchreindex', t0 - interval '35 days' + interval '14 hours',
         'up', NULL, t0 - interval '120 minutes', NULL, false, NULL),
        ('e0000000-0000-4000-8000-000000000015', acme, 'Legacy billing', 'http://127.0.0.1:8080/health?service=legacy-billing', 'http', NULL, NULL, t0 - interval '35 days' + interval '15 hours',
         'up', NULL, t0 - interval '7200 minutes', t0 - interval '7200 minutes', NULL, NULL);

    -- A check a minute for the last day: a daily wave, some noise, a rare spike, and the outages.
    INSERT INTO checks (monitor_id, status, latency_ms, failure, created_at, updated_at)
    SELECT m.id,
           CASE WHEN o.failure IS NULL THEN 'up' ELSE 'down' END,
           CASE WHEN o.failure IS NULL THEN greatest(5, round(m.base
               * (1 + 0.25 * sin(2 * pi() * minute / 1440.0))
               * (0.85 + (abs(hashtext(m.id::text || minute)) % 30) / 100.0)
               * CASE WHEN abs(hashtext(minute || m.id::text)) % 131 = 0 THEN 3 ELSE 1 END)) END,
           o.failure,
           t0 - minute * interval '1 minute', t0 - minute * interval '1 minute'
    FROM (VALUES
        ('e0000000-0000-4000-8000-000000000001'::uuid, 180),
        ('e0000000-0000-4000-8000-000000000002'::uuid, 95),
        ('e0000000-0000-4000-8000-000000000003'::uuid, 240),
        ('e0000000-0000-4000-8000-000000000004'::uuid, 130),
        ('e0000000-0000-4000-8000-000000000005'::uuid, 60),
        ('e0000000-0000-4000-8000-000000000006'::uuid, 25),
        ('e0000000-0000-4000-8000-000000000007'::uuid, 70),
        ('e0000000-0000-4000-8000-000000000008'::uuid, 150),
        ('e0000000-0000-4000-8000-000000000009'::uuid, 310),
        ('e0000000-0000-4000-8000-000000000010'::uuid, 85),
        ('e0000000-0000-4000-8000-000000000011'::uuid, 120),
        ('e0000000-0000-4000-8000-000000000012'::uuid, 200)
    ) AS m(id, base)
    CROSS JOIN generate_series(0, 1439) AS minute
    LEFT JOIN (VALUES
        ('e0000000-0000-4000-8000-000000000003'::uuid, 23, 0, 'Connection refused'),
        ('e0000000-0000-4000-8000-000000000004'::uuid, 6, 0, 'Connection refused'),
        ('e0000000-0000-4000-8000-000000000005'::uuid, 95, 41, 'HTTP 503'),
        ('e0000000-0000-4000-8000-000000000002'::uuid, 840, 837, 'Timeout after 10 s')
    ) AS o(monitor_id, starts, ends, failure) ON o.monitor_id = m.id AND minute BETWEEN o.ends AND o.starts;

    -- The heartbeats pinged two hours ago.
    INSERT INTO checks (monitor_id, status, created_at, updated_at) VALUES
        ('e0000000-0000-4000-8000-000000000013', 'up', t0 - interval '120 minutes', t0 - interval '120 minutes'),
        ('e0000000-0000-4000-8000-000000000014', 'up', t0 - interval '120 minutes', t0 - interval '120 minutes');

    UPDATE monitors SET last_latency_ms = c.latency_ms
    FROM (SELECT DISTINCT ON (monitor_id) monitor_id, latency_ms FROM checks
          WHERE monitor_id IN (SELECT id FROM monitors WHERE organization_id = acme)
          ORDER BY monitor_id, created_at DESC) AS c
    WHERE monitors.id = c.monitor_id;

    -- Maintenance: one under way, one planned.
    INSERT INTO maintenance_windows (monitor_id, starts_at, ends_at, reason, created_by, created_at) VALUES
        ('e0000000-0000-4000-8000-000000000008', t0 - interval '60 minutes', t0 + interval '60 minutes', 'Database upgrade to PostgreSQL 18', 'd0000000-0000-4000-8000-000000000002', t0 - interval '1 day'),
        ('e0000000-0000-4000-8000-000000000001', t0 + interval '3 days', t0 + interval '3 days 1 hour', 'Datacenter move', 'd0000000-0000-4000-8000-000000000001', t0 - interval '2 days');

    -- On call: the phones, the rotation, and two covers.
    UPDATE users SET phone = p.phone, phone_confirmed_at = created_at + interval '1 day'
    FROM (VALUES ('d0000000-0000-4000-8000-000000000003'::uuid, '+33600000001'), ('d0000000-0000-4000-8000-000000000004'::uuid, '+33600000002'), ('d0000000-0000-4000-8000-000000000005'::uuid, '+33600000003'), ('d0000000-0000-4000-8000-000000000007'::uuid, '+33600000004')) AS p(id, phone)
    WHERE users.id = p.id;
    handoff := date_trunc('week', (t0 - interval '30 minutes') AT TIME ZONE 'Europe/Paris') + interval '9 hours';
    IF handoff > (t0 - interval '30 minutes') AT TIME ZONE 'Europe/Paris' THEN
        handoff := handoff - interval '7 days';
    END IF;
    night := date_trunc('hour', t0 AT TIME ZONE 'Europe/Paris') + interval '3 hours';
    IF night + interval '12 hours' <= handoff + interval '7 days' THEN
        night_by := 'd0000000-0000-4000-8000-000000000004'; night_by_email := 'sam@acme.test';
        night_for := 'd0000000-0000-4000-8000-000000000003'; night_for_email := 'rex@acme.test';
    ELSE
        night := handoff + interval '7 days 9 hours';
        night_by := 'd0000000-0000-4000-8000-000000000005'; night_by_email := 'lea@acme.test';
        night_for := 'd0000000-0000-4000-8000-000000000004'; night_for_email := 'sam@acme.test';
    END IF;
    INSERT INTO rotations (id, organization_id, cadence, weekday, minute, time_zone, starts_at, updated_at)
        VALUES ('b0000000-0000-4000-8000-000000000001', acme, 'weekly', 2, 540, 'Europe/Paris', handoff AT TIME ZONE 'Europe/Paris', t0 - interval '50 minutes');
    INSERT INTO rotation_members (rotation_id, user_id, position) VALUES
        ('b0000000-0000-4000-8000-000000000001', 'd0000000-0000-4000-8000-000000000003', 0),
        ('b0000000-0000-4000-8000-000000000001', 'd0000000-0000-4000-8000-000000000004', 1),
        ('b0000000-0000-4000-8000-000000000001', 'd0000000-0000-4000-8000-000000000005', 2),
        ('b0000000-0000-4000-8000-000000000001', 'd0000000-0000-4000-8000-000000000007', 3);
    INSERT INTO on_call_covers (id, organization_id, user_id, starts_at, ends_at, created_by, created_at) VALUES
        ('b0000000-0000-4000-8000-000000000100', acme, night_by, (night) AT TIME ZONE 'Europe/Paris', (night + interval '12 hours') AT TIME ZONE 'Europe/Paris', night_by, t0 - interval '40 minutes'),
        ('b0000000-0000-4000-8000-000000000101', acme, 'd0000000-0000-4000-8000-000000000005', (handoff + interval '11 days 9 hours') AT TIME ZONE 'Europe/Paris', (handoff + interval '13 days 12 hours') AT TIME ZONE 'Europe/Paris', 'd0000000-0000-4000-8000-000000000005', t0 - interval '35 minutes');

    -- Incidents, then their feeds and status page updates.
    INSERT INTO incidents (id, monitor_id, started_at, ended_at, assignee_id, closed_at, closed_by, cause, created_at, updated_at) VALUES
        ('f0000000-0000-4000-8000-000000000001', 'e0000000-0000-4000-8000-000000000003', t0 - interval '23 minutes', NULL, 'd0000000-0000-4000-8000-000000000003', NULL, NULL, NULL, t0 - interval '23 minutes', t0 - interval '23 minutes'),
        ('f0000000-0000-4000-8000-000000000002', 'e0000000-0000-4000-8000-000000000004', t0 - interval '6 minutes', NULL, NULL, NULL, NULL, NULL, t0 - interval '6 minutes', t0 - interval '6 minutes'),
        ('f0000000-0000-4000-8000-000000000003', 'e0000000-0000-4000-8000-000000000005', t0 - interval '95 minutes', t0 - interval '41 minutes', 'd0000000-0000-4000-8000-000000000005', NULL, NULL, NULL, t0 - interval '95 minutes', t0 - interval '95 minutes'),
        ('f0000000-0000-4000-8000-000000000004', 'e0000000-0000-4000-8000-000000000002', t0 - interval '840 minutes', t0 - interval '837 minutes', 'd0000000-0000-4000-8000-000000000003', t0 - interval '800 minutes', 'd0000000-0000-4000-8000-000000000003', 'A deploy set the database pool to 2 connections. Rolled back.', t0 - interval '840 minutes', t0 - interval '840 minutes'),
        ('f0000000-0000-4000-8000-000000000005', 'e0000000-0000-4000-8000-000000000001', t0 - interval '4440 minutes', t0 - interval '4428 minutes', 'd0000000-0000-4000-8000-000000000002', t0 - interval '4390 minutes', 'd0000000-0000-4000-8000-000000000002', 'The CDN purged its whole cache at once, and the origin couldn''t keep up.', t0 - interval '4440 minutes', t0 - interval '4440 minutes'),
        ('f0000000-0000-4000-8000-000000000006', 'e0000000-0000-4000-8000-000000000003', t0 - interval '8820 minutes', t0 - interval '8789 minutes', 'd0000000-0000-4000-8000-000000000003', t0 - interval '8730 minutes', 'd0000000-0000-4000-8000-000000000003', 'Our payment provider had an outage in its EU region.', t0 - interval '8820 minutes', t0 - interval '8820 minutes'),
        ('f0000000-0000-4000-8000-000000000007', 'e0000000-0000-4000-8000-000000000007', t0 - interval '13035 minutes', t0 - interval '13033 minutes', 'd0000000-0000-4000-8000-000000000004', t0 - interval '13015 minutes', 'd0000000-0000-4000-8000-000000000004', 'A certificate rotation restarted every auth pod at once.', t0 - interval '13035 minutes', t0 - interval '13035 minutes'),
        ('f0000000-0000-4000-8000-000000000008', 'e0000000-0000-4000-8000-000000000012', t0 - interval '24780 minutes', t0 - interval '24758 minutes', 'd0000000-0000-4000-8000-000000000002', t0 - interval '24735 minutes', 'd0000000-0000-4000-8000-000000000002', 'Grafana''s disk filled up with old dashboard snapshots.', t0 - interval '24780 minutes', t0 - interval '24780 minutes'),
        ('f0000000-0000-4000-8000-000000000009', 'e0000000-0000-4000-8000-000000000008', t0 - interval '29400 minutes', t0 - interval '29355 minutes', 'd0000000-0000-4000-8000-000000000003', t0 - interval '29280 minutes', 'd0000000-0000-4000-8000-000000000003', 'The API gateway''s certificate expired.', t0 - interval '29400 minutes', t0 - interval '29400 minutes'),
        ('f0000000-0000-4000-8000-000000000010', 'e0000000-0000-4000-8000-000000000010', t0 - interval '36200 minutes', t0 - interval '36193 minutes', 'd0000000-0000-4000-8000-000000000004', t0 - interval '36170 minutes', 'd0000000-0000-4000-8000-000000000004', 'Our SMTP relay rate-limited us after the newsletter went out.', t0 - interval '36200 minutes', t0 - interval '36200 minutes');

    UPDATE incidents SET impact = 'About 30% of card payments from Europe failed for 31 minutes. Customers could retry; no order was charged twice.' WHERE id = 'f0000000-0000-4000-8000-000000000006';
    UPDATE incidents SET impact = 'The mobile app couldn''t connect for 45 minutes. The website kept working.' WHERE id = 'f0000000-0000-4000-8000-000000000009';
    INSERT INTO follow_ups (incident_id, title, owner_id, created_by, created_at, done_at, done_by) VALUES
        ('f0000000-0000-4000-8000-000000000006', 'Fail over to the backup payment provider automatically', 'd0000000-0000-4000-8000-000000000003', 'd0000000-0000-4000-8000-000000000003', t0 - interval '8700 minutes', NULL, NULL),
        ('f0000000-0000-4000-8000-000000000006', 'Subscribe to the provider''s status page in #payments', 'd0000000-0000-4000-8000-000000000007', 'd0000000-0000-4000-8000-000000000003', t0 - interval '8700 minutes', t0 - interval '5 days', 'd0000000-0000-4000-8000-000000000007'),
        ('f0000000-0000-4000-8000-000000000009', 'Renew the gateway''s certificate automatically', 'd0000000-0000-4000-8000-000000000003', 'd0000000-0000-4000-8000-000000000003', t0 - interval '29250 minutes', t0 - interval '18 days', 'd0000000-0000-4000-8000-000000000003'),
        ('f0000000-0000-4000-8000-000000000009', 'Alert 14 days before a certificate expires', 'd0000000-0000-4000-8000-000000000004', 'd0000000-0000-4000-8000-000000000003', t0 - interval '29250 minutes', t0 - interval '17 days', 'd0000000-0000-4000-8000-000000000004'),
        ('f0000000-0000-4000-8000-000000000009', 'Document the manual renewal, in case automation fails', NULL, 'd0000000-0000-4000-8000-000000000002', t0 - interval '29250 minutes', NULL, NULL);

    INSERT INTO incident_entries (incident_id, kind, body, author_id, author_email, author_name, author_role, author_external, created_at) VALUES
        ('f0000000-0000-4000-8000-000000000010', 'opened', 'Mailer stopped answering: Timeout after 10 s.', NULL, 'Vigie', NULL, NULL, false, t0 - interval '2172000 seconds'),
        ('f0000000-0000-4000-8000-000000000010', 'alert_delivered', 'Mail delivered to lea@acme.test', NULL, 'Vigie', NULL, NULL, false, t0 - interval '2171982 seconds'),
        ('f0000000-0000-4000-8000-000000000010', 'alert_delivered', 'Mail delivered to max@partner.test', NULL, 'Vigie', NULL, NULL, false, t0 - interval '2171979 seconds'),
        ('f0000000-0000-4000-8000-000000000010', 'alert_delivered', 'Mail delivered to rex@acme.test', NULL, 'Vigie', NULL, NULL, false, t0 - interval '2171976 seconds'),
        ('f0000000-0000-4000-8000-000000000010', 'alert_delivered', 'Mail delivered to sam@acme.test', NULL, 'Vigie', NULL, NULL, false, t0 - interval '2171973 seconds'),
        ('f0000000-0000-4000-8000-000000000010', 'taken', NULL, 'd0000000-0000-4000-8000-000000000004', 'sam@acme.test', 'Sam Whitfield', 'responder', false, t0 - interval '2171880 seconds'),
        ('f0000000-0000-4000-8000-000000000010', 'recovered', NULL, NULL, 'Vigie', NULL, NULL, false, t0 - interval '2171580 seconds'),
        ('f0000000-0000-4000-8000-000000000010', 'closed', 'Our SMTP relay rate-limited us after the newsletter went out.', 'd0000000-0000-4000-8000-000000000004', 'sam@acme.test', 'Sam Whitfield', 'responder', false, t0 - interval '2170200 seconds'),
        ('f0000000-0000-4000-8000-000000000009', 'opened', 'Mobile backend stopped answering: Certificate rejected.', NULL, 'Vigie', NULL, NULL, false, t0 - interval '1764000 seconds'),
        ('f0000000-0000-4000-8000-000000000009', 'alert_delivered', 'Mail delivered to lea@acme.test', NULL, 'Vigie', NULL, NULL, false, t0 - interval '1763982 seconds'),
        ('f0000000-0000-4000-8000-000000000009', 'alert_delivered', 'Mail delivered to max@partner.test', NULL, 'Vigie', NULL, NULL, false, t0 - interval '1763979 seconds'),
        ('f0000000-0000-4000-8000-000000000009', 'alert_delivered', 'Mail delivered to rex@acme.test', NULL, 'Vigie', NULL, NULL, false, t0 - interval '1763976 seconds'),
        ('f0000000-0000-4000-8000-000000000009', 'alert_delivered', 'Mail delivered to sam@acme.test', NULL, 'Vigie', NULL, NULL, false, t0 - interval '1763973 seconds'),
        ('f0000000-0000-4000-8000-000000000009', 'taken', NULL, 'd0000000-0000-4000-8000-000000000003', 'rex@acme.test', 'Rex Alvarez', 'responder', false, t0 - interval '1763820 seconds'),
        ('f0000000-0000-4000-8000-000000000009', 'published', 'Investigating. The mobile app can''t connect.', 'd0000000-0000-4000-8000-000000000003', 'rex@acme.test', 'Rex Alvarez', 'responder', false, t0 - interval '1763640 seconds'),
        ('f0000000-0000-4000-8000-000000000009', 'note', 'The gateway''s certificate expired at midnight UTC. Its renewal was manual.', 'd0000000-0000-4000-8000-000000000003', 'rex@acme.test', 'Rex Alvarez', 'responder', false, t0 - interval '1762800 seconds'),
        ('f0000000-0000-4000-8000-000000000009', 'published', 'Identified. An expired certificate blocks the app''s connections. We''re renewing it.', 'd0000000-0000-4000-8000-000000000003', 'rex@acme.test', 'Rex Alvarez', 'responder', false, t0 - interval '1762500 seconds'),
        ('f0000000-0000-4000-8000-000000000009', 'recovered', NULL, NULL, 'Vigie', NULL, NULL, false, t0 - interval '1761300 seconds'),
        ('f0000000-0000-4000-8000-000000000009', 'published', 'Resolved. The app connects again.', 'd0000000-0000-4000-8000-000000000003', 'rex@acme.test', 'Rex Alvarez', 'responder', false, t0 - interval '1761180 seconds'),
        ('f0000000-0000-4000-8000-000000000009', 'closed', 'The API gateway''s certificate expired.', 'd0000000-0000-4000-8000-000000000003', 'rex@acme.test', 'Rex Alvarez', 'responder', false, t0 - interval '1756800 seconds'),
        ('f0000000-0000-4000-8000-000000000008', 'opened', 'Grafana stopped answering: Timeout after 10 s.', NULL, 'Vigie', NULL, NULL, false, t0 - interval '1486800 seconds'),
        ('f0000000-0000-4000-8000-000000000008', 'alert_delivered', 'Mail delivered to lea@acme.test', NULL, 'Vigie', NULL, NULL, false, t0 - interval '1486782 seconds'),
        ('f0000000-0000-4000-8000-000000000008', 'alert_delivered', 'Mail delivered to max@partner.test', NULL, 'Vigie', NULL, NULL, false, t0 - interval '1486779 seconds'),
        ('f0000000-0000-4000-8000-000000000008', 'alert_delivered', 'Mail delivered to rex@acme.test', NULL, 'Vigie', NULL, NULL, false, t0 - interval '1486776 seconds'),
        ('f0000000-0000-4000-8000-000000000008', 'alert_delivered', 'Mail delivered to sam@acme.test', NULL, 'Vigie', NULL, NULL, false, t0 - interval '1486773 seconds'),
        ('f0000000-0000-4000-8000-000000000008', 'escalated', 'Nobody took the incident within 15 min. Vigie alerts the admins.', NULL, 'Vigie', NULL, NULL, false, t0 - interval '1485900 seconds'),
        ('f0000000-0000-4000-8000-000000000008', 'taken', NULL, 'd0000000-0000-4000-8000-000000000002', 'noor@acme.test', 'Noor Haddad', 'admin', false, t0 - interval '1485780 seconds'),
        ('f0000000-0000-4000-8000-000000000008', 'note', 'The disk is full. Deleting the snapshots older than 30 days.', 'd0000000-0000-4000-8000-000000000002', 'noor@acme.test', 'Noor Haddad', 'admin', false, t0 - interval '1485660 seconds'),
        ('f0000000-0000-4000-8000-000000000008', 'recovered', NULL, NULL, 'Vigie', NULL, NULL, false, t0 - interval '1485480 seconds'),
        ('f0000000-0000-4000-8000-000000000008', 'closed', 'Grafana''s disk filled up with old dashboard snapshots.', 'd0000000-0000-4000-8000-000000000002', 'noor@acme.test', 'Noor Haddad', 'admin', false, t0 - interval '1484100 seconds'),
        ('f0000000-0000-4000-8000-000000000007', 'opened', 'Auth stopped answering: Connection refused.', NULL, 'Vigie', NULL, NULL, false, t0 - interval '782100 seconds'),
        ('f0000000-0000-4000-8000-000000000007', 'alert_delivered', 'Mail delivered to lea@acme.test', NULL, 'Vigie', NULL, NULL, false, t0 - interval '782082 seconds'),
        ('f0000000-0000-4000-8000-000000000007', 'alert_delivered', 'Mail delivered to max@partner.test', NULL, 'Vigie', NULL, NULL, false, t0 - interval '782079 seconds'),
        ('f0000000-0000-4000-8000-000000000007', 'alert_delivered', 'Mail delivered to rex@acme.test', NULL, 'Vigie', NULL, NULL, false, t0 - interval '782076 seconds'),
        ('f0000000-0000-4000-8000-000000000007', 'alert_delivered', 'Mail delivered to sam@acme.test', NULL, 'Vigie', NULL, NULL, false, t0 - interval '782073 seconds'),
        ('f0000000-0000-4000-8000-000000000007', 'taken', NULL, 'd0000000-0000-4000-8000-000000000004', 'sam@acme.test', 'Sam Whitfield', 'responder', false, t0 - interval '782040 seconds'),
        ('f0000000-0000-4000-8000-000000000007', 'recovered', NULL, NULL, 'Vigie', NULL, NULL, false, t0 - interval '781980 seconds'),
        ('f0000000-0000-4000-8000-000000000007', 'note', 'The rotation now restarts the pods one at a time.', 'd0000000-0000-4000-8000-000000000004', 'sam@acme.test', 'Sam Whitfield', 'responder', false, t0 - interval '781740 seconds'),
        ('f0000000-0000-4000-8000-000000000007', 'closed', 'A certificate rotation restarted every auth pod at once.', 'd0000000-0000-4000-8000-000000000004', 'sam@acme.test', 'Sam Whitfield', 'responder', false, t0 - interval '780900 seconds'),
        ('f0000000-0000-4000-8000-000000000006', 'opened', 'Checkout stopped answering: HTTP 502.', NULL, 'Vigie', NULL, NULL, false, t0 - interval '529200 seconds'),
        ('f0000000-0000-4000-8000-000000000006', 'alert_delivered', 'Mail delivered to lea@acme.test', NULL, 'Vigie', NULL, NULL, false, t0 - interval '529182 seconds'),
        ('f0000000-0000-4000-8000-000000000006', 'alert_delivered', 'Mail delivered to max@partner.test', NULL, 'Vigie', NULL, NULL, false, t0 - interval '529179 seconds'),
        ('f0000000-0000-4000-8000-000000000006', 'alert_delivered', 'Mail delivered to rex@acme.test', NULL, 'Vigie', NULL, NULL, false, t0 - interval '529176 seconds'),
        ('f0000000-0000-4000-8000-000000000006', 'alert_delivered', 'Mail delivered to sam@acme.test', NULL, 'Vigie', NULL, NULL, false, t0 - interval '529173 seconds'),
        ('f0000000-0000-4000-8000-000000000006', 'taken', NULL, 'd0000000-0000-4000-8000-000000000007', 'max@partner.test', 'Max Keller', 'responder', true, t0 - interval '529080 seconds'),
        ('f0000000-0000-4000-8000-000000000006', 'note', 'The payment provider''s API answers 500 for EU cards. Their status page says nothing yet.', 'd0000000-0000-4000-8000-000000000007', 'max@partner.test', 'Max Keller', 'responder', true, t0 - interval '529020 seconds'),
        ('f0000000-0000-4000-8000-000000000006', 'published', 'Investigating. Payments fail for some customers in Europe.', 'd0000000-0000-4000-8000-000000000007', 'max@partner.test', 'Max Keller', 'responder', true, t0 - interval '528900 seconds'),
        ('f0000000-0000-4000-8000-000000000006', 'handed_over', 'Rex Alvarez', 'd0000000-0000-4000-8000-000000000007', 'max@partner.test', 'Max Keller', 'responder', true, t0 - interval '528720 seconds'),
        ('f0000000-0000-4000-8000-000000000006', 'note', 'Rex knows the provider''s support team: over to him.', 'd0000000-0000-4000-8000-000000000007', 'max@partner.test', 'Max Keller', 'responder', true, t0 - interval '528720 seconds'),
        ('f0000000-0000-4000-8000-000000000006', 'alert_delivered', 'Mail delivered to rex@acme.test', NULL, 'Vigie', NULL, NULL, false, t0 - interval '528720 seconds'),
        ('f0000000-0000-4000-8000-000000000006', 'published', 'Identified. Our payment provider has an outage in its EU region. We''re in touch with them.', 'd0000000-0000-4000-8000-000000000003', 'rex@acme.test', 'Rex Alvarez', 'responder', false, t0 - interval '528540 seconds'),
        ('f0000000-0000-4000-8000-000000000006', 'published', 'Monitoring. The provider has rolled out a fix. Payments go through again, and we''re watching.', 'd0000000-0000-4000-8000-000000000003', 'rex@acme.test', 'Rex Alvarez', 'responder', false, t0 - interval '527760 seconds'),
        ('f0000000-0000-4000-8000-000000000006', 'recovered', NULL, NULL, 'Vigie', NULL, NULL, false, t0 - interval '527340 seconds'),
        ('f0000000-0000-4000-8000-000000000006', 'published', 'Resolved. Payments work normally again.', 'd0000000-0000-4000-8000-000000000003', 'rex@acme.test', 'Rex Alvarez', 'responder', false, t0 - interval '527100 seconds'),
        ('f0000000-0000-4000-8000-000000000006', 'closed', 'Our payment provider had an outage in its EU region.', 'd0000000-0000-4000-8000-000000000003', 'rex@acme.test', 'Rex Alvarez', 'responder', false, t0 - interval '523800 seconds'),
        ('f0000000-0000-4000-8000-000000000005', 'opened', 'Website stopped answering: HTTP 503.', NULL, 'Vigie', NULL, NULL, false, t0 - interval '266400 seconds'),
        ('f0000000-0000-4000-8000-000000000005', 'alert_delivered', 'Mail delivered to lea@acme.test', NULL, 'Vigie', NULL, NULL, false, t0 - interval '266382 seconds'),
        ('f0000000-0000-4000-8000-000000000005', 'alert_delivered', 'Mail delivered to max@partner.test', NULL, 'Vigie', NULL, NULL, false, t0 - interval '266379 seconds'),
        ('f0000000-0000-4000-8000-000000000005', 'alert_delivered', 'Mail delivered to rex@acme.test', NULL, 'Vigie', NULL, NULL, false, t0 - interval '266376 seconds'),
        ('f0000000-0000-4000-8000-000000000005', 'alert_delivered', 'Mail delivered to sam@acme.test', NULL, 'Vigie', NULL, NULL, false, t0 - interval '266373 seconds'),
        ('f0000000-0000-4000-8000-000000000005', 'taken', NULL, 'd0000000-0000-4000-8000-000000000002', 'noor@acme.test', 'Noor Haddad', 'admin', false, t0 - interval '266280 seconds'),
        ('f0000000-0000-4000-8000-000000000005', 'published', 'Investigating. The website is slow or unavailable for some visitors.', 'd0000000-0000-4000-8000-000000000002', 'noor@acme.test', 'Noor Haddad', 'admin', false, t0 - interval '266160 seconds'),
        ('f0000000-0000-4000-8000-000000000005', 'note', 'The CDN''s hit rate dropped to zero after a purge. The origin''s CPU is at 100%.', 'd0000000-0000-4000-8000-000000000002', 'noor@acme.test', 'Noor Haddad', 'admin', false, t0 - interval '266040 seconds'),
        ('f0000000-0000-4000-8000-000000000005', 'recovered', NULL, NULL, 'Vigie', NULL, NULL, false, t0 - interval '265680 seconds'),
        ('f0000000-0000-4000-8000-000000000005', 'published', 'Resolved. The website is back to normal.', 'd0000000-0000-4000-8000-000000000002', 'noor@acme.test', 'Noor Haddad', 'admin', false, t0 - interval '265560 seconds'),
        ('f0000000-0000-4000-8000-000000000005', 'closed', 'The CDN purged its whole cache at once, and the origin couldn''t keep up.', 'd0000000-0000-4000-8000-000000000002', 'noor@acme.test', 'Noor Haddad', 'admin', false, t0 - interval '263400 seconds'),
        ('f0000000-0000-4000-8000-000000000004', 'opened', 'API stopped answering: Timeout after 10 s.', NULL, 'Vigie', NULL, NULL, false, t0 - interval '50400 seconds'),
        ('f0000000-0000-4000-8000-000000000004', 'alert_delivered', 'Mail delivered to lea@acme.test', NULL, 'Vigie', NULL, NULL, false, t0 - interval '50382 seconds'),
        ('f0000000-0000-4000-8000-000000000004', 'alert_delivered', 'Mail delivered to max@partner.test', NULL, 'Vigie', NULL, NULL, false, t0 - interval '50379 seconds'),
        ('f0000000-0000-4000-8000-000000000004', 'alert_delivered', 'Mail delivered to rex@acme.test', NULL, 'Vigie', NULL, NULL, false, t0 - interval '50376 seconds'),
        ('f0000000-0000-4000-8000-000000000004', 'alert_delivered', 'Mail delivered to sam@acme.test', NULL, 'Vigie', NULL, NULL, false, t0 - interval '50373 seconds'),
        ('f0000000-0000-4000-8000-000000000004', 'taken', NULL, 'd0000000-0000-4000-8000-000000000003', 'rex@acme.test', 'Rex Alvarez', 'responder', false, t0 - interval '50310 seconds'),
        ('f0000000-0000-4000-8000-000000000004', 'recovered', NULL, NULL, 'Vigie', NULL, NULL, false, t0 - interval '50220 seconds'),
        ('f0000000-0000-4000-8000-000000000004', 'note', 'The pool is back to 20 connections. CI now refuses a deploy that sets it under 10.', 'd0000000-0000-4000-8000-000000000003', 'rex@acme.test', 'Rex Alvarez', 'responder', false, t0 - interval '49680 seconds'),
        ('f0000000-0000-4000-8000-000000000004', 'closed', 'A deploy set the database pool to 2 connections. Rolled back.', 'd0000000-0000-4000-8000-000000000003', 'rex@acme.test', 'Rex Alvarez', 'responder', false, t0 - interval '48000 seconds'),
        ('f0000000-0000-4000-8000-000000000003', 'opened', 'Search stopped answering: HTTP 503.', NULL, 'Vigie', NULL, NULL, false, t0 - interval '5700 seconds'),
        ('f0000000-0000-4000-8000-000000000003', 'alert_delivered', 'Mail delivered to lea@acme.test', NULL, 'Vigie', NULL, NULL, false, t0 - interval '5682 seconds'),
        ('f0000000-0000-4000-8000-000000000003', 'alert_delivered', 'Mail delivered to max@partner.test', NULL, 'Vigie', NULL, NULL, false, t0 - interval '5679 seconds'),
        ('f0000000-0000-4000-8000-000000000003', 'alert_delivered', 'Mail delivered to rex@acme.test', NULL, 'Vigie', NULL, NULL, false, t0 - interval '5676 seconds'),
        ('f0000000-0000-4000-8000-000000000003', 'alert_delivered', 'Mail delivered to sam@acme.test', NULL, 'Vigie', NULL, NULL, false, t0 - interval '5673 seconds'),
        ('f0000000-0000-4000-8000-000000000003', 'taken', NULL, 'd0000000-0000-4000-8000-000000000005', 'lea@acme.test', 'Léa Fontaine', 'responder', false, t0 - interval '5460 seconds'),
        ('f0000000-0000-4000-8000-000000000003', 'note', 'The reindex job locked the main index. Pausing it.', 'd0000000-0000-4000-8000-000000000005', 'lea@acme.test', 'Léa Fontaine', 'responder', false, t0 - interval '5160 seconds'),
        ('f0000000-0000-4000-8000-000000000003', 'recovered', NULL, NULL, 'Vigie', NULL, NULL, false, t0 - interval '2460 seconds'),
        ('f0000000-0000-4000-8000-000000000003', 'note', 'The index is back. The reindex runs again tonight, on a copy this time.', 'd0000000-0000-4000-8000-000000000005', 'lea@acme.test', 'Léa Fontaine', 'responder', false, t0 - interval '2100 seconds'),
        ('f0000000-0000-4000-8000-000000000001', 'opened', 'Checkout stopped answering: Connection refused.', NULL, 'Vigie', NULL, NULL, false, t0 - interval '1380 seconds'),
        ('f0000000-0000-4000-8000-000000000001', 'alert_delivered', 'Mail delivered to rex@acme.test', NULL, 'Vigie', NULL, NULL, false, t0 - interval '1362 seconds'),
        ('f0000000-0000-4000-8000-000000000001', 'alert_delivered', 'Texted Rex Alvarez at +33600000001', NULL, 'Vigie', NULL, NULL, false, t0 - interval '1359 seconds'),
        ('f0000000-0000-4000-8000-000000000001', 'taken', NULL, 'd0000000-0000-4000-8000-000000000003', 'rex@acme.test', 'Rex Alvarez', 'responder', false, t0 - interval '1200 seconds'),
        ('f0000000-0000-4000-8000-000000000001', 'note', 'Checkout returns 502s. The load balancer marks two of three backends unhealthy.', 'd0000000-0000-4000-8000-000000000003', 'rex@acme.test', 'Rex Alvarez', 'responder', false, t0 - interval '1080 seconds'),
        ('f0000000-0000-4000-8000-000000000001', 'published', 'Investigating. Some customers can''t complete their purchase. We''re looking into it.', 'd0000000-0000-4000-8000-000000000003', 'rex@acme.test', 'Rex Alvarez', 'responder', false, t0 - interval '900 seconds'),
        ('f0000000-0000-4000-8000-000000000001', 'note', 'Backends 2 and 3 ran out of memory after the last deploy. Rolling it back.', 'd0000000-0000-4000-8000-000000000004', 'sam@acme.test', 'Sam Whitfield', 'responder', false, t0 - interval '540 seconds'),
        ('f0000000-0000-4000-8000-000000000001', 'published', 'Identified. A faulty deploy took down part of checkout. We''re rolling it back.', 'd0000000-0000-4000-8000-000000000003', 'rex@acme.test', 'Rex Alvarez', 'responder', false, t0 - interval '360 seconds'),
        ('f0000000-0000-4000-8000-000000000002', 'opened', 'Payments webhooks stopped answering: Connection refused.', NULL, 'Vigie', NULL, NULL, false, t0 - interval '360 seconds'),
        ('f0000000-0000-4000-8000-000000000002', 'alert_delivered', 'Mail delivered to rex@acme.test', NULL, 'Vigie', NULL, NULL, false, t0 - interval '342 seconds'),
        ('f0000000-0000-4000-8000-000000000002', 'alert_delivered', 'Texted Rex Alvarez at +33600000001', NULL, 'Vigie', NULL, NULL, false, t0 - interval '339 seconds');

    INSERT INTO status_updates (incident_id, stage, message, author_id, created_at) VALUES
        ('f0000000-0000-4000-8000-000000000001', 'investigating', 'Some customers can''t complete their purchase. We''re looking into it.', 'd0000000-0000-4000-8000-000000000003', t0 - interval '900 seconds'),
        ('f0000000-0000-4000-8000-000000000001', 'identified', 'A faulty deploy took down part of checkout. We''re rolling it back.', 'd0000000-0000-4000-8000-000000000003', t0 - interval '360 seconds'),
        ('f0000000-0000-4000-8000-000000000005', 'investigating', 'The website is slow or unavailable for some visitors.', 'd0000000-0000-4000-8000-000000000002', t0 - interval '266160 seconds'),
        ('f0000000-0000-4000-8000-000000000005', 'resolved', 'The website is back to normal.', 'd0000000-0000-4000-8000-000000000002', t0 - interval '265560 seconds'),
        ('f0000000-0000-4000-8000-000000000006', 'investigating', 'Payments fail for some customers in Europe.', 'd0000000-0000-4000-8000-000000000007', t0 - interval '528900 seconds'),
        ('f0000000-0000-4000-8000-000000000006', 'identified', 'Our payment provider has an outage in its EU region. We''re in touch with them.', 'd0000000-0000-4000-8000-000000000003', t0 - interval '528540 seconds'),
        ('f0000000-0000-4000-8000-000000000006', 'monitoring', 'The provider has rolled out a fix. Payments go through again, and we''re watching.', 'd0000000-0000-4000-8000-000000000003', t0 - interval '527760 seconds'),
        ('f0000000-0000-4000-8000-000000000006', 'resolved', 'Payments work normally again.', 'd0000000-0000-4000-8000-000000000003', t0 - interval '527100 seconds'),
        ('f0000000-0000-4000-8000-000000000009', 'investigating', 'The mobile app can''t connect.', 'd0000000-0000-4000-8000-000000000003', t0 - interval '1763640 seconds'),
        ('f0000000-0000-4000-8000-000000000009', 'identified', 'An expired certificate blocks the app''s connections. We''re renewing it.', 'd0000000-0000-4000-8000-000000000003', t0 - interval '1762500 seconds'),
        ('f0000000-0000-4000-8000-000000000009', 'resolved', 'The app connects again.', 'd0000000-0000-4000-8000-000000000003', t0 - interval '1761180 seconds');

    -- The texts Vigie sent Rex, as /dev/texts shows them, and whom each incident paged.
    INSERT INTO pages (incident_id, user_id, phone, created_at) VALUES
        ('f0000000-0000-4000-8000-000000000001', 'd0000000-0000-4000-8000-000000000003', '+33600000001', t0 - interval '1359 seconds'),
        ('f0000000-0000-4000-8000-000000000002', 'd0000000-0000-4000-8000-000000000003', '+33600000001', t0 - interval '339 seconds');
    INSERT INTO text_messages (direction, phone, body, created_at) VALUES
        ('out', '+33600000001', 'Vigie: Checkout is down (Connection refused). Reply 1 to take it. http://127.0.0.1:8080/incidents/f0000000-0000-4000-8000-000000000001', t0 - interval '1359 seconds'),
        ('out', '+33600000001', 'Vigie: Payments webhooks is down (Connection refused). Reply 1 to take it. http://127.0.0.1:8080/incidents/f0000000-0000-4000-8000-000000000002', t0 - interval '339 seconds');

    -- The audit log's first lines.
    INSERT INTO audit_events (organization_id, actor_id, actor_email, action, subject_type, subject_id, details, reason, created_at) VALUES
        (acme, 'd0000000-0000-4000-8000-000000000001', 'ada@acme.test', 'organization.created', 'organization', acme::text, '{"name":"Acme Cloud"}', NULL, t0 - interval '40 days'),
        (acme, 'd0000000-0000-4000-8000-000000000001', 'ada@acme.test', 'monitor.created', 'monitor', 'e0000000-0000-4000-8000-000000000001', '{}', NULL, t0 - interval '35 days' + interval '1 hours'),
        (acme, 'd0000000-0000-4000-8000-000000000001', 'ada@acme.test', 'monitor.created', 'monitor', 'e0000000-0000-4000-8000-000000000002', '{}', NULL, t0 - interval '35 days' + interval '2 hours'),
        (acme, 'd0000000-0000-4000-8000-000000000001', 'ada@acme.test', 'monitor.created', 'monitor', 'e0000000-0000-4000-8000-000000000003', '{}', NULL, t0 - interval '35 days' + interval '3 hours'),
        (acme, 'd0000000-0000-4000-8000-000000000001', 'ada@acme.test', 'monitor.created', 'monitor', 'e0000000-0000-4000-8000-000000000004', '{}', NULL, t0 - interval '35 days' + interval '4 hours'),
        (acme, 'd0000000-0000-4000-8000-000000000001', 'ada@acme.test', 'monitor.created', 'monitor', 'e0000000-0000-4000-8000-000000000005', '{}', NULL, t0 - interval '35 days' + interval '5 hours'),
        (acme, 'd0000000-0000-4000-8000-000000000001', 'ada@acme.test', 'monitor.created', 'monitor', 'e0000000-0000-4000-8000-000000000006', '{}', NULL, t0 - interval '35 days' + interval '6 hours'),
        (acme, 'd0000000-0000-4000-8000-000000000001', 'ada@acme.test', 'monitor.created', 'monitor', 'e0000000-0000-4000-8000-000000000007', '{}', NULL, t0 - interval '35 days' + interval '7 hours'),
        (acme, 'd0000000-0000-4000-8000-000000000001', 'ada@acme.test', 'monitor.created', 'monitor', 'e0000000-0000-4000-8000-000000000008', '{}', NULL, t0 - interval '35 days' + interval '8 hours'),
        (acme, 'd0000000-0000-4000-8000-000000000001', 'ada@acme.test', 'monitor.created', 'monitor', 'e0000000-0000-4000-8000-000000000009', '{}', NULL, t0 - interval '35 days' + interval '9 hours'),
        (acme, 'd0000000-0000-4000-8000-000000000001', 'ada@acme.test', 'monitor.created', 'monitor', 'e0000000-0000-4000-8000-000000000010', '{}', NULL, t0 - interval '35 days' + interval '10 hours'),
        (acme, 'd0000000-0000-4000-8000-000000000001', 'ada@acme.test', 'monitor.created', 'monitor', 'e0000000-0000-4000-8000-000000000011', '{}', NULL, t0 - interval '35 days' + interval '11 hours'),
        (acme, 'd0000000-0000-4000-8000-000000000001', 'ada@acme.test', 'monitor.created', 'monitor', 'e0000000-0000-4000-8000-000000000012', '{}', NULL, t0 - interval '35 days' + interval '12 hours'),
        (acme, 'd0000000-0000-4000-8000-000000000001', 'ada@acme.test', 'monitor.created', 'monitor', 'e0000000-0000-4000-8000-000000000013', '{}', NULL, t0 - interval '35 days' + interval '13 hours'),
        (acme, 'd0000000-0000-4000-8000-000000000001', 'ada@acme.test', 'monitor.created', 'monitor', 'e0000000-0000-4000-8000-000000000014', '{}', NULL, t0 - interval '35 days' + interval '14 hours'),
        (acme, 'd0000000-0000-4000-8000-000000000001', 'ada@acme.test', 'monitor.created', 'monitor', 'e0000000-0000-4000-8000-000000000015', '{}', NULL, t0 - interval '35 days' + interval '15 hours'),
        (acme, 'd0000000-0000-4000-8000-000000000001', 'ada@acme.test', 'monitor.archived', 'monitor', 'e0000000-0000-4000-8000-000000000015', '{"name":"Legacy billing"}', 'Replaced by Payments webhooks', t0 - interval '7200 minutes'),
        (acme, 'd0000000-0000-4000-8000-000000000002', 'noor@acme.test', 'maintenance.scheduled', 'monitor', 'e0000000-0000-4000-8000-000000000008',
         '{"monitor":"Mobile backend","window":"' || to_char((t0 - interval '60 minutes') AT TIME ZONE 'UTC', 'YYYY-MM-DD HH24:MI') || ' → '
             || to_char((t0 + interval '60 minutes') AT TIME ZONE 'UTC', 'HH24:MI') || ' UTC"}', NULL, t0 - interval '1 day'),
        (acme, 'd0000000-0000-4000-8000-000000000001', 'ada@acme.test', 'on_call.rotation_saved', 'rotation', 'b0000000-0000-4000-8000-000000000001',
         '{"handoff":"Mondays at 09:00, Europe/Paris","members":"rex@acme.test, sam@acme.test, lea@acme.test, max@partner.test"}', NULL, t0 - interval '50 minutes'),
        (acme, night_by, night_by_email, 'on_call.cover_added', 'cover', 'b0000000-0000-4000-8000-000000000100',
         json_build_object('covers', night_by_email, 'for', night_for_email, 'from', to_char(night, 'YYYY-MM-DD HH24:MI'),
             'to', to_char(night + interval '12 hours', 'YYYY-MM-DD HH24:MI') || ', Europe/Paris')::text, NULL, t0 - interval '40 minutes'),
        (acme, 'd0000000-0000-4000-8000-000000000005', 'lea@acme.test', 'on_call.cover_added', 'cover', 'b0000000-0000-4000-8000-000000000101',
         json_build_object('covers', 'lea@acme.test', 'for', 'sam@acme.test', 'from', to_char(handoff + interval '11 days 9 hours', 'YYYY-MM-DD HH24:MI'),
             'to', to_char(handoff + interval '13 days 12 hours', 'YYYY-MM-DD HH24:MI') || ', Europe/Paris')::text, NULL, t0 - interval '35 minutes');
END
$seed$;
