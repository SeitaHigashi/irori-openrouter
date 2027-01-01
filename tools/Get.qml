import QtQuick

// AI tool openrouter.get: credit left, spending today / this month, top models, workspaces (budgets + key limits).
QtObject {
  required property var api
  function run(args, reply) {
    const s = api.state;
    s.aiRefresh(() => {
      if (!s.hasData) { reply({ error: s.problem() || "could not read the OpenRouter balance" }); return; }
      reply({ data: s.aiSummary() });
    });
  }
}
