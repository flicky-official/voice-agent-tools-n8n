"""Mock job store. Python stdlib only, in-memory, fake data only.

GET  /health
GET  /people[?email=]            POST /people
GET  /jobs[?idempotency_key=]    POST /jobs   (idempotent on idempotency_key)
POST /reset                      (test helper: clears everything)
"""
import json
import os
import threading
from datetime import datetime, timezone
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, urlparse

PEOPLE, JOBS = [], []
COLLECTIONS = {"/people": ("person", PEOPLE), "/jobs": ("job", JOBS)}
LOCK = threading.Lock()


class Handler(BaseHTTPRequestHandler):
    def log_message(self, fmt, *args):
        pass  # keep container logs quiet

    def _send(self, code, body):
        data = json.dumps(body).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def do_GET(self):
        url = urlparse(self.path)
        query = parse_qs(url.query, keep_blank_values=True)
        if url.path == "/health":
            return self._send(200, {"ok": True, "people": len(PEOPLE), "jobs": len(JOBS)})
        if url.path not in COLLECTIONS:
            return self._send(404, {"error": "not found"})
        with LOCK:
            rows = list(COLLECTIONS[url.path][1])
        if url.path == "/people" and "email" in query:
            wanted = query["email"][0].lower()
            rows = [r for r in rows if wanted and r.get("email", "").lower() == wanted]
        if url.path == "/jobs" and "idempotency_key" in query:
            key = query["idempotency_key"][0]
            rows = [r for r in rows if key and r.get("idempotency_key") == key]
        self._send(200, {"data": rows})

    def do_POST(self):
        path = urlparse(self.path).path
        if path == "/log":
            # Structured log sink: one JSON line per call on stdout (see `make logs`).
            try:
                length = int(self.headers.get("Content-Length", 0))
                print("LOG " + json.dumps(json.loads(self.rfile.read(length) or b"{}")), flush=True)
            except ValueError:
                return self._send(400, {"error": "bad json"})
            return self._send(200, {"ok": True})
        if path == "/reset":
            with LOCK:
                PEOPLE.clear()
                JOBS.clear()
            return self._send(200, {"ok": True})
        if path not in COLLECTIONS:
            return self._send(404, {"error": "not found"})
        try:
            length = int(self.headers.get("Content-Length", 0))
            record = json.loads(self.rfile.read(length) or b"{}")
            if not isinstance(record, dict):
                raise ValueError("body must be an object")
            if path == "/people" and not record.get("email"):
                raise ValueError("email required")
        except ValueError as exc:
            return self._send(400, {"error": str(exc)})
        prefix, rows = COLLECTIONS[path]
        with LOCK:
            key = record.get("idempotency_key")
            if path == "/jobs" and key:
                for existing in rows:
                    if existing.get("idempotency_key") == key:
                        return self._send(200, {**existing, "_replayed": True})
            record["id"] = f"{prefix}_{len(rows) + 1}"
            record["createdAt"] = datetime.now(timezone.utc).isoformat()
            rows.append(record)
        self._send(201, record)


if __name__ == "__main__":
    port = int(os.environ.get("PORT", "3000"))
    ThreadingHTTPServer(("0.0.0.0", port), Handler).serve_forever()
