import QtQuick
import Quickshell
import Quickshell.Io

// Shared by the element, the panel and the AI tool: the OpenRouter account's balance and spending,
// and per workspace the budget limit, current spend and the limits on its API keys.
//   GET  /api/v1/credits                     balance = total_credits - total_usage (USD, whole account)
//   POST /api/v1/analytics/query             total_usage today / this month / per model; management keys only (else 403)
//                                            total_usage / credits_usage per workspace for budget windows
//   GET  /api/v1/workspaces                  workspaces (management key; organization-scoped for all of them)
//   GET  /api/v1/workspaces/{id}/budgets     budgets (daily / weekly / monthly / lifetime, UTC windows)
//   GET  /api/v1/keys?workspace_id=...       API keys of a workspace, with their own limits and usage
// Key: the Secret Service (`secret-tool … service irori-openrouter`), else ~/.config/irori/openrouter-key
// (machines without a keyring). Kept in memory once read; never in settings.json or argv.
// Power: nothing here runs on its own. refresh() is called when the element comes on screen (balance only,
// at most every 5 min), when the panel opens (at most every 60 s) and by the refresh button.
QtObject {
  id: s
  required property var api

  readonly property string apiBase: (api.settings.apiBase || "https://openrouter.ai").replace(/\/$/, "")   // tests: tools/mock-api.py
  readonly property real warnAt: api.settings.warnAt ?? 5   // USD left at or below which it turns red

  property bool hasData: false
  property real purchased: 0
  property real used: 0
  readonly property real balance: purchased - used
  readonly property bool low: hasData && balance <= warnAt
  property double updatedAt: 0
  property double triedAt: 0
  property string error: ""        // "" | "nokey" | "refused" (401) | "management" (403) | "failed"

  property bool hasSpend: false
  property real today: 0
  property real month: 0
  property var models: []          // [{ name, usd }], most expensive first, at most 3
  property double spendTriedAt: 0
  property string spendError: ""   // "" | "management" (403) | "failed"

  // Workspaces: read with the management key only (an ordinary key gets 403 on /workspaces).
  // [{ id, name, includeByok, budgets: [{ interval, limit, spent, remaining }], today,
  //    keys: [{ name, limit, limitReset, limitRemaining, usage, byokUsage, usageDaily/Weekly/Monthly,
  //             includeByok, disabled, expiresAt }] }]
  property bool hasWorkspaces: false
  property var workspaces: []
  property double wsTriedAt: 0
  property string wsError: ""      // "" | "refused" (401) | "management" (403) | "failed"

  property int pending: 0
  readonly property bool busy: pending > 0 || keyLookup.running

  function usd(v) {
    if (v > 0 && v < 0.005) return "<$0.01";
    return (v <= -0.005 ? "-$" : "$") + Math.abs(v).toFixed(2);
  }

  // maxAge (ms): skip what was tried more recently than this. No argument: always fetch.
  // An ordinary key can't read the spending: it is not asked again until refresh is pressed or the key changes.
  function refresh(maxAge, spend) {
    const now = Date.now(), force = maxAge === undefined;
    const b = force || now - triedAt >= maxAge;
    const sp = !!spend && (force || (now - spendTriedAt >= maxAge && spendError !== "management"));
    const ws = !!spend && (force || (now - wsTriedAt >= maxAge && wsError !== "management"));
    if (!b && !sp && !ws) return;
    if (b) triedAt = now;
    if (sp) spendTriedAt = now;
    if (ws) wsTriedAt = now;
    withKey(() => {
      if (b) fetchBalance();
      if (sp) fetchSpend();
      if (ws) fetchWorkspaces();
    });
  }

  // ---- Key ----
  property string key: ""
  property int gen: 0              // goes up with every new key: replies to the old one are dropped
  property var waiting: []
  function withKey(f) {
    if (key) { f(); return; }
    waiting = waiting.concat([f]);
    if (!keyLookup.running) keyLookup.running = true;
  }
  property Process keyLookup: Process {
    property string out: ""
    // Through sh, so a missing secret-tool still ends in onExited (then the key file is read).
    command: ["sh", "-c", "secret-tool lookup service irori-openrouter 2>/dev/null"]
    stdout: StdioCollector { onStreamFinished: s.keyLookup.out = text.trim() }
    onExited: {
      let k = out;
      out = "";
      if (!k) { s.keyFile.reload(); k = (s.keyFile.text() || "").trim(); }
      if (!s.key) s.key = k;   // a key saved meanwhile wins
      const q = s.waiting; s.waiting = [];
      if (!s.key) { s.error = "nokey"; return; }
      for (const f of q) f();
    }
  }
  property FileView keyFile: FileView {
    path: Quickshell.env("HOME") + "/.config/irori/openrouter-key"
    blockAllReads: true   // blockLoading would return the old text right after reload()
    printErrors: false
  }

  // irori Settings saved or forgot the key: read it again.
  function secretChanged() {
    gen++;
    pending = 0;
    key = "";
    hasData = hasSpend = hasWorkspaces = false;
    error = spendError = wsError = "";
    workspaces = [];
    refresh(undefined, true);
  }

  // ---- HTTP ----
  function send(method, path, body, done) {
    const g = gen;
    pending++;
    const x = new XMLHttpRequest();
    x.open(method, apiBase + path);
    x.setRequestHeader("Authorization", "Bearer " + key);
    if (body) x.setRequestHeader("Content-Type", "application/json");
    x.onreadystatechange = () => {
      if (x.readyState !== XMLHttpRequest.DONE || g !== s.gen) return;
      let j = null;
      try { j = JSON.parse(x.responseText); } catch (e) {}
      if (x.status !== 200 && x.status !== 0) console.warn("openrouter: " + path + " " + x.status + " " + String(x.responseText).slice(0, 200));
      done(x.status, j);
      s.pending--;   // last: onBusyChanged reads what done() set
    };
    x.send(body ? JSON.stringify(body) : undefined);
  }

  function fetchBalance() {
    send("GET", "/api/v1/credits", null, (status, j) => {
      const d = j?.data;
      if (status !== 200 || typeof d?.total_credits !== "number" || typeof d?.total_usage !== "number") {
        error = status === 401 ? "refused" : status === 403 ? "management" : "failed";
        if (error !== "failed") key = "";   // read it again next time: it may have been replaced outside irori
        return;
      }
      purchased = d.total_credits;
      used = d.total_usage;
      hasData = true;
      updatedAt = Date.now();
      error = "";
    });
  }

  // Three small queries; the numbers change together once all of them are in.
  function fetchSpend() {
    const now = new Date();
    const day = new Date(now.getFullYear(), now.getMonth(), now.getDate());
    const first = new Date(now.getFullYear(), now.getMonth(), 1);
    const got = {};
    let open = 3, bad = 0;
    const query = (name, start, extra) => {
      const body = Object.assign({ metrics: ["total_usage"], time_range: { start: start.toISOString(), end: now.toISOString() } }, extra);
      send("POST", "/api/v1/analytics/query", body, (status, j) => {
        const rows = j?.data?.data;
        if (status === 200 && Array.isArray(rows)) got[name] = rows;
        else bad = Math.max(bad, status === 403 ? 403 : 1);
        if (--open > 0) return;
        if (bad) {
          spendError = bad === 403 ? "management" : "failed";
          if (bad === 403) hasSpend = false;
          return;
        }
        const v = r => Number(r.total_usage) || 0;   // null when unused; some numbers come as strings
        const sum = rows => rows.reduce((a, r) => a + v(r), 0);
        today = sum(got.today);
        month = sum(got.month);
        models = got.models.map(r => ({ name: String(r.model ?? "").replace(/^.*\//, "") || "Unknown", usd: v(r) })).filter(m => m.usd > 0).slice(0, 3);
        hasSpend = true;
        spendError = "";
      });
    };
    query("today", day, {});
    query("month", first, {});
    query("models", first, { dimensions: ["model"], order_by: { field: "total_usage", direction: "desc" }, limit: 3 });
  }

  // ---- Workspaces (management key) ----
  function fetchWorkspaces() {
    const list = [];
    const page = offset => {
      send("GET", "/api/v1/workspaces?limit=100&offset=" + offset, null, (status, j) => {
        if (status !== 200 || !Array.isArray(j?.data)) { failWorkspaces(status); return; }
        for (const w of j.data) if (w?.id) list.push({
          id: String(w.id),
          name: String(w.name || w.slug || "Workspace"),
          includeByok: w.include_byok_in_budgets === true,
          budgets: [], keys: [], usage: {}, today: 0
        });
        const total = Number(j.total_count) || list.length;
        if (j.data.length > 0 && list.length < total) page(list.length);
        else if (!list.length) { s.workspaces = []; s.hasWorkspaces = true; s.wsError = ""; }
        else loadWorkspaceDetails(list);
      });
    };
    page(0);
  }

  function failWorkspaces(status) {
    s.wsError = status === 403 ? "management" : status === 401 ? "refused" : "failed";
    if (status === 403) s.hasWorkspaces = false;
  }

  // One budgets and one keys call per workspace, then the usage for the windows their budgets need.
  function loadWorkspaceDetails(list) {
    let remaining = list.length * 2, bad = 0;
    const fail = status => { bad = Math.max(bad, status === 403 ? 403 : status === 401 ? 401 : 1); };
    const finish = () => {
      if (remaining > 0) return;
      if (bad) {
        s.wsError = bad === 403 ? "management" : bad === 401 ? "refused" : "failed";
        if (bad === 403) s.hasWorkspaces = false;
        return;
      }
      fetchWorkspaceUsage(list);
    };
    for (const w of list) {
      send("GET", "/api/v1/workspaces/" + encodeURIComponent(w.id) + "/budgets", null, (status, j) => {
        if (status === 200 && Array.isArray(j?.data)) {
          w.budgets = j.data.filter(b => b && typeof b.limit_usd === "number").map(b => ({
            interval: b.reset_interval ?? "lifetime",
            limit: Number(b.limit_usd) || 0
          }));
          if (typeof j.include_byok_in_budgets === "boolean") w.includeByok = j.include_byok_in_budgets;
        } else fail(status);
        if (--remaining === 0) finish();
      });
      loadKeys(w, status => {
        if (status !== 200) fail(status);
        if (--remaining === 0) finish();
      });
    }
  }

  function loadKeys(w, done) {
    const keys = [];
    let offset = 0;
    const page = () => {
      const path = "/api/v1/keys?workspace_id=" + encodeURIComponent(w.id)
        + "&include_disabled=true&include_expired=true&offset=" + offset;
      send("GET", path, null, (status, j) => {
        if (status !== 200 || !Array.isArray(j?.data)) { done(status); return; }
        for (const k of j.data) keys.push({
          name: String(k.name || k.label || "Key"),
          limit: typeof k.limit === "number" ? k.limit : null,
          limitReset: k.limit_reset ?? null,
          limitRemaining: typeof k.limit_remaining === "number" ? k.limit_remaining : null,
          usage: Number(k.usage) || 0,
          byokUsage: Number(k.byok_usage) || 0,
          usageDaily: Number(k.usage_daily) || 0,
          usageWeekly: Number(k.usage_weekly) || 0,
          usageMonthly: Number(k.usage_monthly) || 0,
          includeByok: k.include_byok_in_limit === true,
          disabled: k.disabled === true,
          expiresAt: k.expires_at ?? null
        });
        if (j.data.length >= 100) { offset += 100; page(); return; }
        w.keys = keys;
        done(200);
      });
    };
    page();
  }

  // Budget windows reset in UTC (OpenRouter's rule): daily at 00:00 UTC, weekly Monday 00:00 UTC,
  // monthly on the 1st at 00:00 UTC. Lifetime budgets use the past year (analytics stops at 367 days)
  // and the keys' all-time usage, whichever is larger.
  function fetchWorkspaceUsage(list) {
    const need = { daily: true };
    let lifetime = false;
    for (const w of list) for (const b of w.budgets) {
      if (b.interval === "lifetime") lifetime = true;
      else need[b.interval] = true;
    }
    const now = new Date();
    const day = new Date(Date.UTC(now.getUTCFullYear(), now.getUTCMonth(), now.getUTCDate()));
    const week = new Date(day.getTime() - ((now.getUTCDay() + 6) % 7) * 86400000);
    const month = new Date(Date.UTC(now.getUTCFullYear(), now.getUTCMonth(), 1));
    const starts = { daily: day, weekly: week, monthly: month, lifetime: new Date(now.getTime() - 366 * 86400000) };
    const names = Object.keys(need).filter(k => need[k]);
    if (lifetime) names.push("lifetime");

    // Analytics returns workspace names (not IDs); if two workspaces share a name, ask per workspace instead.
    const idsByName = {};
    for (const w of list) (idsByName[w.name] = idsByName[w.name] || []).push(w.id);
    const duplicate = Object.values(idsByName).some(v => v.length > 1);

    let remaining = names.length * (duplicate ? list.length : 1), bad = 0;
    const fail = status => { bad = Math.max(bad, status === 403 ? 403 : status === 401 ? 401 : 1); };
    const finish = () => {
      if (remaining > 0) return;
      if (bad) {
        s.wsError = bad === 403 ? "management" : bad === 401 ? "refused" : "failed";
        if (bad === 403) s.hasWorkspaces = false;
        return;
      }
      finalizeWorkspaces(list);
    };
    for (const interval of names) {
      const time_range = { start: starts[interval].toISOString(), end: now.toISOString() };
      const metrics = ["total_usage", "credits_usage"];
      if (!duplicate) {
        send("POST", "/api/v1/analytics/query", { metrics, dimensions: ["workspace"], time_range }, (status, j) => {
          if (status === 200 && Array.isArray(j?.data?.data)) {
            const byName = {};
            for (const r of j.data.data) {
              const n = String(r.workspace ?? "");
              const t = Number(r.total_usage) || 0, c = Number(r.credits_usage) || 0;
              byName[n] = byName[n] ? { total: byName[n].total + t, credits: byName[n].credits + c } : { total: t, credits: c };
            }
            for (const w of list) w.usage[interval] = byName[w.name] ?? { total: 0, credits: 0 };
          } else fail(status);
          if (--remaining === 0) finish();
        });
      } else {
        for (const w of list) {
          const body = { metrics, filters: [{ field: "workspace", operator: "eq", value: w.id }], time_range };
          send("POST", "/api/v1/analytics/query", body, (status, j) => {
            if (status === 200 && Array.isArray(j?.data?.data)) {
              let total = 0, credits = 0;
              for (const r of j.data.data) { total += Number(r.total_usage) || 0; credits += Number(r.credits_usage) || 0; }
              w.usage[interval] = { total, credits };
            } else fail(status);
            if (--remaining === 0) finish();
          });
        }
      }
    }
  }

  function finalizeWorkspaces(list) {
    for (const w of list) {
      const u = w.usage || {};
      w.today = u.daily?.total ?? 0;
      for (const b of w.budgets) {
        const win = u[b.interval] ?? {};
        let spent = w.includeByok ? (win.total || 0) : (win.credits || 0);
        if (b.interval === "lifetime") {
          let viaKeys = 0;
          for (const k of w.keys) viaKeys += k.usage + (w.includeByok ? k.byokUsage : 0);
          spent = Math.max(spent, viaKeys);
        }
        b.spent = spent;
        b.remaining = b.limit - spent;
      }
    }
    s.workspaces = list;
    s.hasWorkspaces = true;
    s.wsError = "";
  }

  // Most constrained budget of a workspace (the one closest to its limit, or over it), or null.
  function workspaceBudget(w) {
    let best = null, bestFrac = -1;
    for (const b of w?.budgets ?? []) {
      const frac = b.limit > 0 ? b.spent / b.limit : (b.spent > 0 ? 2 : 1);
      if (frac > bestFrac) { best = b; bestFrac = frac; }
    }
    return best;
  }

  // A key's spend against its own limit (current reset window; lifetime when null).
  function keySpent(k) {
    if (k.limit === null) return 0;
    if (typeof k.limitRemaining === "number") return Math.max(0, k.limit - k.limitRemaining);
    const u = k.limitReset === "daily" ? k.usageDaily
      : k.limitReset === "weekly" ? k.usageWeekly
      : k.limitReset === "monthly" ? k.usageMonthly : k.usage;
    return u || 0;
  }
  function keyLeft(k) {
    if (k.limit === null) return null;
    if (typeof k.limitRemaining === "number") return k.limitRemaining;
    return k.limit - keySpent(k);
  }
  function keyActive(k) {
    if (k.disabled) return false;
    const t = k.expiresAt ? Date.parse(k.expiresAt) : NaN;
    return isNaN(t) || t > Date.now();
  }

  // ---- For AI tools (tools/Get.qml) ----
  // The numbers the panel shows, read again only when older than a minute. Nothing runs by itself.
  property var aiWaiting: []
  onBusyChanged: if (!busy && aiWaiting.length) Qt.callLater(aiFlush)
  function aiFlush() {
    if (busy) return;   // the key lookup went on to fetch
    const q = aiWaiting; aiWaiting = [];
    for (const f of q) f();
  }
  function aiRefresh(done) {
    aiWaiting = aiWaiting.concat([done]);
    refresh(60 * 1000, true);
    if (!busy) Qt.callLater(aiFlush);
  }
  function problem() {
    return error === "nokey" ? "Add an API key in the settings."
      : error === "refused" ? "OpenRouter refused the key."
      : error === "management" ? "This key can't read the balance. Use a management key."
      : error === "failed" ? "Couldn't read the balance." : "";
  }
  function aiSummary() {
    const r = v => Math.round(v * 10000) / 10000;
    const o = { currency: "USD", balance: r(balance), purchased: r(purchased), used: r(used),
                updated_s_ago: Math.round((Date.now() - updatedAt) / 1000) };
    if (hasSpend) Object.assign(o, { spent_today: r(today), spent_this_month: r(month),
      top_models_this_month: models.map(m => ({ model: m.name, usd: r(m.usd) })) });
    if (hasWorkspaces) o.workspaces = workspaces.map(w => ({
      name: w.name,
      spent_today_usd: r(w.today ?? 0),
      budgets: w.budgets.map(b => ({ interval: b.interval, limit_usd: r(b.limit), spent_usd: r(b.spent), remaining_usd: r(b.remaining) })),
      key_limits: w.keys.filter(k => k.limit !== null && keyActive(k)).map(k => {
        const left = keyLeft(k);
        return { key: k.name, limit_usd: r(k.limit), limit_reset: k.limitReset, spent_usd: r(keySpent(k)), remaining_usd: r(left) };
      })
    }));
    if (spendError === "management") o.note = "spending and models need a management key";
    else if (spendError) o.note = "could not update the spending";
    if (wsError === "management") o.workspaces_note = "workspaces need an organization management key";
    else if (wsError) o.workspaces_note = "could not update the workspaces";
    if (error) o.problem = problem();
    return o;
  }
}
