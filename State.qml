import QtQuick
import Quickshell
import Quickshell.Io

// Shared by the element, the panel and the AI tool: the OpenRouter account's balance and spending.
//   GET  /api/v1/credits           balance = total_credits - total_usage (USD, whole account)
//   POST /api/v1/analytics/query   total_usage today / this month / per model; management keys only (else 403)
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

  property int pending: 0
  readonly property bool busy: pending > 0 || keyLookup.running
  property bool settingsOpen: false
  property string notice: ""       // result of saving a key, shown in the settings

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
    if (!b && !sp) return;
    if (b) triedAt = now;
    if (sp) spendTriedAt = now;
    withKey(() => {
      if (b) fetchBalance();
      if (sp) fetchSpend();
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

  // The key goes over stdin, never on a command line.
  function saveKey(k) {
    k = (k || "").trim();
    if (!k || keySave.running) return;
    keySave.value = k;
    keySave.running = true;
  }
  property Process keySave: Process {
    property string value: ""
    command: ["sh", "-c", "secret-tool store --label='irori OpenRouter' service irori-openrouter"]
    stdinEnabled: true
    onStarted: { write(value); stdinEnabled = false; }
    onExited: code => {
      stdinEnabled = true;
      const k = value;
      value = "";
      if (code !== 0) { s.notice = "No keyring (Secret Service). Put the key in ~/.config/irori/openrouter-key instead."; return; }
      s.notice = "Saved in the keyring.";
      s.gen++;
      s.pending = 0;
      s.key = k;
      s.hasData = s.hasSpend = false;
      s.error = s.spendError = "";
      s.refresh(undefined, true);
    }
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
    if (spendError === "management") o.note = "spending and models need a management key";
    else if (spendError) o.note = "could not update the spending";
    if (error) o.problem = problem();
    return o;
  }
}
