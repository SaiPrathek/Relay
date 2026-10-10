"""Loopback server that rates screen lines with Laya, for Relay to call.

    .venv/bin/python serve.py            # listens on 127.0.0.1:47519

POST /rate  {"lines": ["..."], "focus": "Flight RA 218"}
  → {"ratings": [{"choice": "action", "p": {"normal": .., "important": .., "action": ..},
                  "about_focus": 0.93}], "ms": 41.2}
GET /health → 200 once the model is loaded.

Only loopback connections are accepted; nothing leaves the Mac.
"""
import json
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

from laya import Router

from bench import QUESTION

PORT = 47519
router = Router()
router.predict("warm up", QUESTION)


def rate(line, focus):
    questions = dict(QUESTION)
    if focus:
        questions["about_focus"] = {
            "type": "noul",
            "instructions": f"Is this line about the item the user follows: {focus}?",
        }
    answers = router.predict(line, questions)["answers"]
    imp = answers["importance"]
    out = {"choice": imp["choice"], "p": imp.get("scores") or imp.get("probabilities")}
    if focus:
        out["about_focus"] = answers["about_focus"]["noul"]
    return out


class Handler(BaseHTTPRequestHandler):
    def _send(self, code, body=None):
        data = json.dumps(body).encode() if body is not None else b""
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def do_GET(self):
        self._send(200, {"ok": True}) if self.path == "/health" else self._send(404)

    def do_POST(self):
        if self.path != "/rate":
            return self._send(404)
        try:
            req = json.loads(self.rfile.read(int(self.headers.get("Content-Length", 0))))
            t0 = time.perf_counter()
            ratings = [rate(l, req.get("focus", "")) for l in req["lines"]]
            self._send(200, {"ratings": ratings, "ms": (time.perf_counter() - t0) * 1000})
        except (KeyError, ValueError, TypeError) as e:
            self._send(400, {"error": str(e)})

    def log_message(self, *args):
        pass


if __name__ == "__main__":
    ThreadingHTTPServer(("127.0.0.1", PORT), Handler).serve_forever()
