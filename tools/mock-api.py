#!/usr/bin/env python3
"""A fake OpenRouter API for testing the plugin without an account.

    python3 tools/mock-api.py [port]          # default 8788

Point the plugin at it: in settings.json, "pluginSettings": { "openrouter": { "apiBase": "http://HOST:8788" } }.
The key picks the answer: "mgmt" everything, "low" everything with $3.20 left, "plain" balance only
(403 on spending), "none" 403 on both, anything else 401.
"""
import json, sys
from datetime import datetime
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

MODELS = [("anthropic/claude-sonnet-5.6", 4.10), ("google/gemini-3-flash-preview", 2.35), ("openai/gpt-4o", "1.12"), ("x/other", 0.85)]


class H(BaseHTTPRequestHandler):
    def reply(self, code, body):
        out = json.dumps(body).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(out)))
        self.end_headers()
        self.wfile.write(out)

    def key(self): return self.headers.get("Authorization", "").removeprefix("Bearer ")

    def do_GET(self):
        if self.path != "/api/v1/credits": return self.reply(404, {})
        if self.key() == "none": return self.reply(403, {"error": {"code": 403, "message": "Only management keys can perform this operation"}})
        if self.key() not in ("mgmt", "low", "plain"): return self.reply(401, {"error": {"code": 401, "message": "User not found."}})
        self.reply(200, {"data": {"total_credits": 50, "total_usage": 46.8 if self.key() == "low" else 37.66}})

    def do_POST(self):
        q = json.loads(self.rfile.read(int(self.headers.get("Content-Length", 0))))
        if self.path != "/api/v1/analytics/query": return self.reply(404, {})
        if self.key() not in ("mgmt", "low"): return self.reply(403, {"error": {"code": 403, "message": "Only management keys can perform this operation"}})
        start, end = (datetime.fromisoformat(q["time_range"][k].replace("Z", "+00:00")) for k in ("start", "end"))
        if start >= end or q["metrics"] != ["total_usage"]: return self.reply(400, {"error": {"code": 400}})
        if q.get("dimensions") == ["model"]:
            rows = [{"model": m, "total_usage": v} for m, v in MODELS][:q["limit"]]
        else:
            rows = [{"total_usage": 0.37 if (end - start).total_seconds() < 86400 else 8.42}]
        self.reply(200, {"data": {"data": rows, "metadata": {"query_time_ms": 1, "row_count": len(rows), "truncated": False}}})


if __name__ == "__main__":
    ThreadingHTTPServer(("", int(sys.argv[1]) if len(sys.argv) > 1 else 8788), H).serve_forever()
