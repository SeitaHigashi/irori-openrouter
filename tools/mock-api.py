#!/usr/bin/env python3
"""A fake OpenRouter API for testing the plugin without an account.

    python3 tools/mock-api.py [port]          # default 8788

Point the plugin at it: in settings.json, "pluginSettings": { "openrouter": { "apiBase": "http://HOST:8788" } }.
The key picks the answer: "mgmt" everything, "low" everything with $3.20 left, "plain" balance only
(403 on spending, workspaces and keys), "none" 403 on credits and spending, anything else 401.
"""
import json, re, sys
from datetime import datetime, timedelta, timezone
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, urlparse

MODELS = [("anthropic/claude-sonnet-5.6", 4.10), ("google/gemini-3-flash-preview", 2.35), ("openai/gpt-4o", "1.12"), ("x/other", 0.85)]

# usage: daily / weekly / monthly / lifetime credits in USD
WORKSPACES = [
    {
        "id": "550e8400-e29b-41d4-a716-446655440001", "name": "OpenCode", "slug": "open-code",
        "budget": ("weekly", 5.0), "nil_budget": False,
        "usage": {"daily": 0.43, "weekly": 2.10, "monthly": 12.6, "lifetime": 34.2},
        "keys": [
            {"name": "seita-nixos-baremetal", "limit": None, "limit_reset": None, "limit_remaining": None,
             "usage": 0.116, "usage_daily": 0, "usage_weekly": 0.116, "usage_monthly": 0},
            {"name": "seita-thinkpad", "limit": None, "limit_reset": None, "limit_remaining": None,
             "usage": 2.234, "usage_daily": 0.429, "usage_weekly": 1.981, "usage_monthly": 0.429},
        ],
    },
    {
        "id": "550e8400-e29b-41d4-a716-446655440002", "name": "Kiki", "slug": "kiki",
        "budget": ("daily", 0.5), "nil_budget": False,
        "usage": {"daily": 0.01, "weekly": 0.12, "monthly": 0.3, "lifetime": 0.45},
        "keys": [
            {"name": "Benzaiten", "limit": 2, "limit_reset": None, "limit_remaining": 1.99,
             "usage": 0.01, "usage_daily": 0, "usage_weekly": 0, "usage_monthly": 0},
            {"name": "Ebisu", "limit": None, "limit_reset": None, "limit_remaining": None,
             "usage": 0.44, "usage_daily": 0.005, "usage_weekly": 0.118, "usage_monthly": 0.005},
        ],
    },
    {
        "id": "550e8400-e29b-41d4-a716-446655440003", "name": "Irori", "slug": "irori",
        "budget": ("daily", 1.0), "nil_budget": False,
        "usage": {"daily": 0.01, "weekly": 1.68, "monthly": 0.01, "lifetime": 2.6},
        "keys": [
            {"name": "seita-thinkpad", "limit": 1, "limit_reset": "daily", "limit_remaining": 0.9927,
             "usage": 2.6, "usage_daily": 0.0073, "usage_weekly": 1.68, "usage_monthly": 0.0073},
        ],
    },
    {
        "id": "550e8400-e29b-41d4-a716-446655440004", "name": "HermesAgent", "slug": "hermes-agent",
        "budget": ("weekly", 5.0), "nil_budget": False,
        "usage": {"daily": 0, "weekly": 0.56, "monthly": 0.56, "lifetime": 0.56},
        "keys": [
            {"name": "HermesAgent", "limit": None, "limit_reset": None, "limit_remaining": None,
             "usage": 0.56, "usage_daily": 0, "usage_weekly": 0.56, "usage_monthly": 0},
        ],
    },
    {
        "id": "550e8400-e29b-41d4-a716-446655440005", "name": "Default Workspace", "slug": "default",
        "budget": ("weekly", 5.0), "nil_budget": False,
        "usage": {"daily": 0, "weekly": 0.001, "monthly": 0.0014, "lifetime": 0.0014},
        "keys": [
            {"name": "Free", "limit": 1, "limit_reset": None, "limit_remaining": 1,
             "usage": 0, "usage_daily": 0, "usage_weekly": 0, "usage_monthly": 0},
            {"name": "Default key", "limit": 100, "limit_reset": None, "limit_remaining": 100,
             "usage": 0, "usage_daily": 0, "usage_weekly": 0, "usage_monthly": 0},
            {"name": "Realtime Playground", "limit": None, "limit_reset": None, "limit_remaining": None,
             "usage": 0, "usage_daily": 0, "usage_weekly": 0, "usage_monthly": 0},
        ],
    },
]


def usage_window(start, end):
    now = datetime.now(timezone.utc)
    day = now.replace(hour=0, minute=0, second=0, microsecond=0)
    week = day - timedelta(days=day.weekday())
    month = day.replace(day=1)
    if abs((start - day).total_seconds()) < 2: return "daily"
    if abs((start - week).total_seconds()) < 2: return "weekly"
    if abs((start - month).total_seconds()) < 2: return "monthly"
    return "lifetime"


def metric_row(metrics, usage):
    out = {}
    for m in metrics:
        if m == "total_usage" or m == "credits_usage": out[m] = usage
        elif m == "byok_usage" or m == "byok_fees": out[m] = 0
        else: out[m] = 0
    return out


class H(BaseHTTPRequestHandler):
    def reply(self, code, body):
        out = json.dumps(body).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(out)))
        self.end_headers()
        self.wfile.write(out)

    def key(self): return self.headers.get("Authorization", "").removeprefix("Bearer ")

    def auth_mgmt(self):
        k = self.key()
        if k not in ("mgmt", "low", "plain", "none"):
            self.reply(401, {"error": {"code": 401, "message": "User not found."}})
            return False
        if k in ("plain", "none"):
            self.reply(403, {"error": {"code": 403, "message": "Only management keys can perform this operation"}})
            return False
        return True

    def do_GET(self):
        u = urlparse(self.path)
        path, qs = u.path, parse_qs(u.query)
        if path == "/api/v1/credits":
            if self.key() == "none":
                self.reply(403, {"error": {"code": 403, "message": "Only management keys can perform this operation"}})
                return
            if self.key() not in ("mgmt", "low", "plain"):
                self.reply(401, {"error": {"code": 401, "message": "User not found."}})
                return
            self.reply(200, {"data": {"total_credits": 50, "total_usage": 46.8 if self.key() == "low" else 37.66}})
            return
        if path == "/api/v1/workspaces":
            if not self.auth_mgmt(): return
            data = []
            for w in WORKSPACES:
                data.append({"id": w["id"], "name": w["name"], "slug": w["slug"], "description": None,
                             "include_byok_in_budgets": False, "created_at": "2026-12-01T00:00:00Z",
                             "updated_at": "2026-12-31T00:00:00Z", "created_by": "user_mock"})
            self.reply(200, {"data": data, "total_count": len(data)})
            return
        m = re.fullmatch(r"/api/v1/workspaces/([^/]+)/budgets", path)
        if m:
            if not self.auth_mgmt(): return
            w = next((w for w in WORKSPACES if w["id"] == m.group(1)), None)
            if not w:
                self.reply(404, {"error": {"code": 404, "message": "Resource not found"}})
                return
            data = [] if w["nil_budget"] else [{
                "id": "b-" + w["id"], "workspace_id": w["id"], "limit_usd": w["budget"][1],
                "reset_interval": w["budget"][0], "created_at": "2026-12-01T00:00:00Z",
                "updated_at": "2026-12-01T00:00:00Z"
            }]
            self.reply(200, {"data": data, "include_byok_in_budgets": False})
            return
        if path == "/api/v1/keys":
            if not self.auth_mgmt(): return
            wid = (qs.get("workspace_id") or [""])[0]
            w = next((w for w in WORKSPACES if w["id"] == wid), None)
            if not w:
                self.reply(200, {"data": []})
                return
            data = []
            for k in w["keys"]:
                data.append({
                    "name": k["name"], "label": "sk-or-v1-...mock", "limit": k["limit"],
                    "limit_reset": k["limit_reset"], "limit_remaining": k["limit_remaining"],
                    "include_byok_in_limit": False, "usage": k["usage"], "usage_daily": k["usage_daily"],
                    "usage_weekly": k["usage_weekly"], "usage_monthly": k["usage_monthly"],
                    "byok_usage": 0, "byok_usage_daily": 0, "byok_usage_weekly": 0, "byok_usage_monthly": 0,
                    "disabled": False, "expires_at": None, "workspace_id": w["id"], "hash": "h-" + k["name"],
                    "created_at": "2026-12-01T00:00:00Z", "updated_at": "2026-12-01T00:00:00Z",
                    "last_used_at": None, "creator_user_id": None, "external_user": None, "tags": []
                })
            self.reply(200, {"data": data})
            return
        self.reply(404, {})

    def do_POST(self):
        q = json.loads(self.rfile.read(int(self.headers.get("Content-Length", 0))))
        if self.path != "/api/v1/analytics/query":
            self.reply(404, {})
            return
        if self.key() not in ("mgmt", "low"):
            self.reply(403, {"error": {"code": 403, "message": "Only management keys can perform this operation"}})
            return
        start, end = (datetime.fromisoformat(q["time_range"][k].replace("Z", "+00:00")) for k in ("start", "end"))
        metrics = q.get("metrics") or []
        if start >= end or not metrics or "total_usage" not in metrics:
            self.reply(400, {"error": {"code": 400}})
            return
        dims = q.get("dimensions") or []
        if dims == ["model"]:
            rows = [dict({"model": m}, **metric_row(metrics, v)) for m, v in MODELS][:q.get("limit", 100)]
        elif dims == ["workspace"]:
            win = usage_window(start, end)
            rows = [dict({"workspace": w["name"]}, **metric_row(metrics, w["usage"][win])) for w in WORKSPACES]
        elif q.get("filters"):
            f = next((f for f in q["filters"] if f.get("field") == "workspace"), None)
            w = next((w for w in WORKSPACES if f and w["id"] == f.get("value")), None)
            rows = [] if not w else [metric_row(metrics, w["usage"][usage_window(start, end)])]
        else:
            usage = 0.37 if (end - start).total_seconds() < 86400 else 8.42
            rows = [metric_row(metrics, usage)]
        self.reply(200, {"data": {"data": rows, "metadata": {"query_time_ms": 1, "row_count": len(rows), "truncated": False}}})


if __name__ == "__main__":
    ThreadingHTTPServer(("", int(sys.argv[1]) if len(sys.argv) > 1 else 8788), H).serve_forever()
