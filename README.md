# irori-openrouter

A plugin for [irori](https://github.com/SeitaHigashi/irori) that shows how much [OpenRouter](https://openrouter.ai)
credit is left, and where it went.

- **Right island:** a wallet and the balance in US dollars. It turns red at or below $5 (adjustable). A click opens the panel.
- **Panel:** the balance with credits purchased and used, spending today and this month, and the three models that
  cost most this month. Days and months start at local midnight. The gear opens its page in irori Settings (irori 0.20 or later), which sets the key and the warning level.

All numbers are for the whole account, not per workspace or key.

Needs irori 0.41 or later (panel sizes on the widget grid).

## API key

Type a key on its page in irori Settings (the panel's gear, or Settings › Plugins) › API key. It is saved in your keyring through the Secret Service (`secret-tool`,
attribute `service irori-openrouter`), never in settings.json. You can also store it yourself:

```sh
secret-tool store --label "irori OpenRouter" service irori-openrouter
```

Without a Secret Service, the plugin reads `~/.config/irori/openrouter-key` (`chmod 600` it).

A **management key** (OpenRouter's settings › Management keys) is recommended: spending and models need one. It can't call
models, but it can create and delete your API keys, so keep it safe. With an ordinary API key the panel shows the
balance alone, if OpenRouter lets that key read it.

## AI tools

With irori's AI tool registry (irori 0.7+), the plugin offers one tool to an AI (irori-agent, or any MCP client when
irori's MCP server is on). It only reads, so it runs without asking (Settings › AI tools).

| Tool | Does |
|---|---|
| `openrouter.get` | Credit left, purchased and used; spending today and this month; top models this month |

## Power

Nothing runs while the island is hidden. The balance is read when the element comes on screen (at most every
5 minutes), when the panel opens (at most every 60 seconds) and when you press refresh; spending and models only in
the last two cases.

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

## License

MIT
