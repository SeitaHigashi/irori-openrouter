# irori-openrouter

A plugin for [irori](https://github.com/SeitaHigashi/irori) that shows how much [OpenRouter](https://openrouter.ai)
credit is left, and where it went.

- **Right island:** a wallet and the balance in US dollars. It turns red at or below $5 (adjustable). A click opens the panel.
- **Panel:** the balance with credits purchased and used, spending today and this month, each workspace with its
  budget limit and current spend (and the spend limit on each of its keys), and the three models that cost most
  this month. Account spending uses local midnight. Workspace budgets and key limits reset on OpenRouter's UTC
  windows (daily at 00:00 UTC, weekly on Monday, monthly on the 1st), so they can differ from Today / This month;
  a lifetime budget counts the larger of its keys' all-time usage and the past year of analytics (OpenRouter's
  analytics stops at 367 days). The gear opens its page in irori Settings (irori 0.20 or later), which sets the
  key and the warning level.

Balance, spending and models cover the whole account. Workspaces, their budgets and per-key limits need a
management key (an organization management key to list every workspace); an ordinary API key shows the balance
alone, if OpenRouter lets it read that.

Needs irori 0.41 or later (panel sizes on the widget grid).

## API key

Type a key on its page in irori Settings (the panel's gear, or Settings › Plugins) › API key. It is saved in your keyring through the Secret Service (`secret-tool`,
attribute `service irori-openrouter`), never in settings.json. You can also store it yourself:

```sh
secret-tool store --label "irori OpenRouter" service irori-openrouter
```

Without a Secret Service, the plugin reads `~/.config/irori/openrouter-key` (`chmod 600` it).

A **management key** (OpenRouter's settings › Management keys) is recommended: spending, models, workspaces and
key limits need one, and listing workspaces needs an organization management key. It can't call models, but it
can create and delete your API keys, so keep it safe. With an ordinary API key the panel shows the balance alone,
if OpenRouter lets that key read it.

## AI tools

With irori's AI tool registry (irori 0.7+), the plugin offers one tool to an AI (irori-agent, or any MCP client when
irori's MCP server is on). It only reads, so it runs without asking (Settings › AI tools).

| Tool | Does |
|---|---|
| `openrouter.get` | Credit left, purchased and used; spending today and this month; top models this month; each workspace's budget limit, current spend and key limits |

## Power

Nothing runs while the island is hidden. The balance is read when the element comes on screen (at most every
5 minutes), when the panel opens (at most every 60 seconds) and when you press refresh; spending, models,
workspaces and their keys only in the last two cases.

## Install

```sh
git clone https://github.com/SeitaHigashi/irori-openrouter ~/.config/irori/plugins/openrouter
```

The folder must be named `openrouter` (the plugin id). Then in irori: **Settings › Plugins › Rescan**, and switch
**OpenRouter** on.

### With Nix

The flake exports the plugin as `packages.<system>.default`, for irori's home-manager module:

```nix
{
  inputs.irori.url = "github:SeitaHigashi/irori";
  inputs.irori-openrouter.url = "github:SeitaHigashi/irori-openrouter";
  inputs.irori-openrouter.inputs.irori.follows = "irori";
  # in your home-manager configuration:
  imports = [ inputs.irori.homeManagerModules.default ];
  programs.irori.plugins = [ inputs.irori-openrouter.packages.${pkgs.system}.default ];
}
```

It still starts off: switch it on in Settings › Plugins.

## Testing

`tools/mock-api.py` is a fake OpenRouter API; its header says how to point the plugin at it.
Inside the dev VM, use `http://10.0.2.2:8788` to reach the mock running on the host.

## Develop

```sh
nix develop
qsdev up              # VM with this checkout at ~/.config/irori/plugins/openrouter
qsdev enable openrouter # first boot / fresh guest disk
qsdev reload          # after editing QML (9p does not forward inotify)
plugin-lint           # irori's plugin components check + qmllint syntax check
```

## License

MIT
