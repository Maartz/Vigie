#!/usr/bin/env python3
"""Checks Vigie's REST API against a running server, end to end.

    python3 scripts/api-check.py --token vig_…                 # read and write checks
    python3 scripts/api-check.py --token vig_… --read-token vig_…  # and a read token's 403
    python3 scripts/api-check.py --token vig_… --rate-limit    # and the 60-a-minute limit
    VIGIE_TOKEN=vig_… python3 scripts/api-check.py --url http://127.0.0.1:8080/api/v1

Create the tokens on the Organization page. With a write token, the script plans a
maintenance window 30 days ahead on the first monitor, then cancels it: the monitors
don't change, and the audit log shows both, via the token's label. --rate-limit uses up
the token's minute, so it runs last.
"""

import argparse
import json
import os
import sys
import time
import urllib.error
import urllib.request
import uuid
from datetime import datetime, timedelta, timezone

parser = argparse.ArgumentParser(description="Check Vigie's REST API.")
parser.add_argument("--url", default=os.environ.get("VIGIE_URL", "http://127.0.0.1:8080/api/v1"),
                    help="the API's base, as the Organization page shows it (default: %(default)s)")
parser.add_argument("--token", default=os.environ.get("VIGIE_TOKEN"), help="a token, read and write for every check")
parser.add_argument("--read-token", "--read_token", default=os.environ.get("VIGIE_READ_TOKEN"), help="a read token, to check it can't write")
parser.add_argument("--rate-limit", action="store_true", help="send requests until the 429")
args = parser.parse_args()
if not args.token:
    parser.error("give a token: --token vig_… or VIGIE_TOKEN")
if args.read_token and args.read_token == args.token:
    parser.error("--read-token is the same token as --token: create a read token on the Organization page")
base = args.url.rstrip("/")

passed, failed = 0, 0


def request(method, path, token=None, body=None):
    """(status, headers, parsed JSON or None). Never raises for an HTTP status."""
    headers = {"Accept": "application/json"}
    data = None
    if token:
        headers["Authorization"] = f"Bearer {token}"
    if body is not None:
        data = json.dumps(body).encode()
        headers["Content-Type"] = "application/json"
    req = urllib.request.Request(base + path, data=data, method=method, headers=headers)
    try:
        with urllib.request.urlopen(req, timeout=10) as resp:
            status, hdrs, raw = resp.status, resp.headers, resp.read()
    except urllib.error.HTTPError as error:
        status, hdrs, raw = error.code, error.headers, error.read()
    except urllib.error.URLError as error:
        sys.exit(f"Can't reach {base}: {error.reason}. Is the server running, and is --url right?")
    try:
        parsed = json.loads(raw) if raw else None
    except ValueError:
        parsed = None
    return status, hdrs, parsed


def check(label, ok, detail=""):
    global passed, failed
    if ok:
        passed += 1
        print(f"  ✓ {label}")
    else:
        failed += 1
        print(f"  ✗ {label}" + (f": {detail}" if detail else ""))
    return ok


def error_of(parsed):
    return parsed.get("error", "") if isinstance(parsed, dict) else ""


def expect(label, status, parsed, code, error_has=None):
    ok = status == code and (error_has is None or error_has in error_of(parsed))
    return check(label, ok, f"got {status} {json.dumps(parsed)[:200]}")


print(f"Vigie API at {base}\n")

print("Tokens")
status, _, parsed = request("GET", "/monitors")
expect("no token: 401", status, parsed, 401, "Send a token")
status, _, parsed = request("GET", "/monitors", token="vig_not-a-real-token")
expect("a wrong token: 401", status, parsed, 401, "doesn't work")

print("\nMonitors")
status, headers, parsed = request("GET", "/monitors", token=args.token)
if status == 429:
    # A --rate-limit run just before used up the token's minute.
    wait = int(headers.get("Retry-After") or 60)
    print(f"      the token's minute is used up: waiting {wait} s")
    time.sleep(wait + 1)
    status, headers, parsed = request("GET", "/monitors", token=args.token)
monitors = parsed.get("monitors", []) if isinstance(parsed, dict) else []
if not expect("GET /monitors: 200", status, parsed, 200):
    sys.exit("\nThe token doesn't read the monitors: stopping here.")
check("rate limit headers: 60 a minute", headers.get("X-RateLimit-Limit") == "60",
      f"X-RateLimit-Limit is {headers.get('X-RateLimit-Limit')!r}")
for monitor in monitors:
    print(f"      {monitor['status']:<11} {monitor['name']} ({monitor['kind']})")
if not monitors:
    print("      no monitor: create one to check the rest")
page = parsed.get("page") if isinstance(parsed, dict) else None
check("the list says its page: number, per_page, total, pages",
      isinstance(page, dict) and {"number", "per_page", "total", "pages"} <= page.keys(), f"page: {page!r}")
if isinstance(page, dict):
    print(f"      page {page.get('number')} of {page.get('pages')}, {page.get('total')} monitor(s), {page.get('per_page')} a page")
status, _, parsed = request("GET", "/monitors?per_page=1", token=args.token)
expect("?per_page=1: 200, one monitor at most", status, parsed, 200)
check("?per_page=1 lists one monitor at most", isinstance(parsed, dict) and len(parsed.get("monitors", [])) <= 1,
      f"got {len(parsed.get('monitors', [])) if isinstance(parsed, dict) else parsed}")
status, _, parsed = request("GET", "/monitors?per_page=0", token=args.token)
expect("?per_page=0: 422", status, parsed, 422)
monitor = monitors[0] if monitors else None
if monitor:
    status, _, parsed = request("GET", f"/monitors/{monitor['id']}", token=args.token)
    expect(f"GET /monitors/{{id}}: 200, {monitor['name']}", status, parsed, 200)
    if isinstance(parsed, dict):
        check("its detail has uptime_24h, open_incident_id and maintenance",
              {"monitor", "uptime_24h", "open_incident_id", "maintenance"} <= parsed.keys(), f"keys: {sorted(parsed)}")
        print(f"      uptime 24 h: {parsed.get('uptime_24h')}")
        body = parsed.get("monitor") or {}
        check("its monitor has failure, null unless it's down",
              "failure" in body and (body["failure"] is None or body.get("status") == "down"),
              f"status {body.get('status')}, failure {body.get('failure')!r}")
        if body.get("failure"):
            print(f"      failing with: {body['failure']}")
status, _, parsed = request("GET", f"/monitors/{uuid.uuid4()}", token=args.token)
expect("a monitor that isn't the organization's: 404", status, parsed, 404, "No monitor here")

print("\nIncidents")
status, _, parsed = request("GET", "/incidents", token=args.token)
expect("GET /incidents: 200 (the open ones)", status, parsed, 200)
status, _, parsed = request("GET", "/incidents?state=all", token=args.token)
incidents = parsed.get("incidents", []) if isinstance(parsed, dict) else []
expect(f"GET /incidents?state=all: 200, {len(incidents)} incident(s)", status, parsed, 200)
status, _, parsed = request("GET", "/incidents?state=nope", token=args.token)
expect("?state=nope: 422", status, parsed, 422)
if incidents:
    status, _, parsed = request("GET", f"/incidents/{incidents[0]['id']}", token=args.token)
    expect("GET /incidents/{id}: 200, with its updates", status, parsed, 200)
status, _, parsed = request("GET", f"/incidents/{uuid.uuid4()}", token=args.token)
expect("an incident that isn't the organization's: 404", status, parsed, 404, "No incident here")

print("\nOther paths")
status, _, parsed = request("GET", "/nope", token=args.token)
expect("an unknown path: 404 in JSON", status, parsed, 404, "No such endpoint")

print("\nMaintenance")
if not monitor:
    print("      skipped: no monitor")
else:
    path = f"/monitors/{monitor['id']}/maintenance"
    status, _, parsed = request("POST", path, token=args.token, body={"minutes": 7, "reason": "API check"})
    if status == 403:
        expect("the token only reads: 403", status, parsed, 403, "only reads")
        print("      give a read and write token to check the writes")
    else:
        expect("7 minutes, a duration Vigie doesn't offer: 422", status, parsed, 422)
        starts = (datetime.now(timezone.utc) + timedelta(days=30)).replace(microsecond=0)
        body = {"minutes": 15, "reason": "API check", "starts_at": starts.strftime("%Y-%m-%dT%H:%M:%SZ")}
        status, _, parsed = request("POST", path, token=args.token, body=body)
        if expect("a window planned in 30 days: 201", status, parsed, 201) and isinstance(parsed, dict):
            window = parsed["id"]
            check("its state is planned", parsed.get("state") == "planned", f"state is {parsed.get('state')!r}")
            _, _, detail = request("GET", f"/monitors/{monitor['id']}", token=args.token)
            listed = [w["id"] for w in (detail or {}).get("maintenance", [])]
            check("the monitor lists it", window in listed, f"maintenance: {listed}")
            status, _, parsed = request("DELETE", f"/maintenance/{window}", token=args.token)
            expect("DELETE /maintenance/{id}: 204, cancelled", status, parsed, 204)
            status, _, parsed = request("DELETE", f"/maintenance/{window}", token=args.token)
            check("cancelling it again is refused", status in (404, 422), f"got {status} {json.dumps(parsed)[:200]}")
    if args.read_token:
        starts = (datetime.now(timezone.utc) + timedelta(days=30)).replace(microsecond=0)
        body = {"minutes": 15, "reason": "API check", "starts_at": starts.strftime("%Y-%m-%dT%H:%M:%SZ")}
        status, _, parsed = request("POST", path, token=args.read_token, body=body)
        expect("the read token can't write: 403", status, parsed, 403, "only reads")
        if status == 201 and isinstance(parsed, dict):
            request("DELETE", f"/maintenance/{parsed['id']}", token=args.token)
            print("      it wrote a window: cancelled with --token")
        status, _, parsed = request("GET", "/monitors", token=args.read_token)
        expect("the read token reads: 200", status, parsed, 200)

if args.rate_limit:
    print("\nRate limit")
    _, headers, _ = request("GET", "/monitors", token=args.token)
    left = int(headers.get("X-RateLimit-Remaining") or 60)
    codes = [request("GET", "/monitors", token=args.token) for _ in range(left + 1)]
    status, headers, parsed = codes[-1]
    check(f"{left} more requests answer 200", all(c[0] == 200 for c in codes[:-1]),
          f"codes: {sorted({c[0] for c in codes[:-1]})}")
    expect("the next one: 429", status, parsed, 429)
    check("with Retry-After", headers.get("Retry-After") is not None, "no Retry-After header")
    print(f"      the token reads again in {headers.get('Retry-After')} s")

print(f"\n{passed} passed, {failed} failed")
sys.exit(1 if failed else 0)
