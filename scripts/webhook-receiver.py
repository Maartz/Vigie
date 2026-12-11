#!/usr/bin/env python3
"""Prints each webhook Vigie sends, to try alerts without a Slack or Discord account.

    python3 scripts/webhook-receiver.py           # answers 200 on http://127.0.0.1:9999
    python3 scripts/webhook-receiver.py --fail    # answers 500, to watch the retries
    python3 scripts/webhook-receiver.py --port 9998

Set a monitor's webhook to http://127.0.0.1:9999/hook, then point the monitor at a dead
URL. Vigie picks the format from the host, so this receiver gets Slack's {"text": …};
the tests cover Discord's {"content": …}.
"""

import argparse
import json
from datetime import datetime
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

parser = argparse.ArgumentParser(description="Print the webhooks Vigie sends.")
parser.add_argument("--port", type=int, default=9999)
parser.add_argument("--fail", action="store_true", help="answer 500 to every request, so Vigie retries")
args = parser.parse_args()


class Receiver(BaseHTTPRequestHandler):
    def do_POST(self):
        body = self.rfile.read(int(self.headers.get("Content-Length") or 0))
        try:
            shown = json.dumps(json.loads(body), ensure_ascii=False)
        except ValueError:
            shown = body.decode(errors="replace")
        status = 500 if args.fail else 200
        print(f"{datetime.now():%H:%M:%S}  POST {self.path}  →  {status}  {shown}", flush=True)
        self.send_response(status)
        self.send_header("Content-Length", "0")
        self.end_headers()

    def log_message(self, *_):
        pass  # the line above already says what came in


print(f"Waiting for webhooks on http://127.0.0.1:{args.port}/" + (" (answering 500)" if args.fail else ""), flush=True)
ThreadingHTTPServer(("127.0.0.1", args.port), Receiver).serve_forever()
