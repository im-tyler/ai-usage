# AI Usage — macOS menu bar app

A tiny native menu bar app that shows the quota left in the AI coding plans you
already pay for. Each provider is optional; turn on only the ones you use.

- Menu bar shows the provider closest to its limit, e.g. `100%`.
- Pick a specific provider for the menu bar percentage in Settings, or leave it
  on Automatic.
- Popover lists every enabled provider, sorted by how constrained it is.
- Windows with reset countdowns, color-coded at 60% / 85%.
- Refreshes on a timer and whenever you open the popover.
- Optional launch at login. No dependencies, no background service, no telemetry.

| Provider | Source of truth | Setup |
| --- | --- | --- |
| Claude Code | Claude Code's OAuth session (login Keychain) | Sign in with the `claude` CLI |
| Codex | `~/.codex/auth.json` | `codex login` |
| Antigravity | `agy usage --json` | Sign in with the `agy` CLI |
| Z.ai Coding Plan | Usage API with an API key | Paste a key in Settings |
| Grok Build | `~/.grok/auth.json` | `grok login` |
| OpenCode Go | Go usage API with a personal API key | Paste an `oc_sk_...` key in Settings |
| Fylun | Credits balance API with an API key | Paste a `fyl_...` key in Settings |

Providers whose CLI login is missing are left off until you connect them.

## Install

```bash
git clone https://github.com/im-tyler/ai-usage.git
cd ai-usage
./install.sh
```

The app is built locally and installed to `/Applications/AI Usage.app`
(falling back to `~/Applications`). It has no Dock icon; look for the gauge in
the menu bar.

On first launch, any provider already signed in on the Mac is detected and
enabled automatically. For Z.ai, OpenCode Go, and Fylun, paste an API key:

1. Open the menu bar item.
2. Click the gear, then **Get a key** next to the provider (or use the links
   below).
3. Paste the key into the app and hit **Save & check**.

- Z.ai: [z.ai/manage-apikey/apikey-list](https://z.ai/manage-apikey/apikey-list)
- OpenCode Go: [opencode.ai/console](https://opencode.ai/console) → Account →
  Personal API keys
- Fylun: [fylun.ai/settings](https://fylun.ai/settings) → API keys

Keys are written to
`~/Library/Application Support/AIUsage/config.json` with `0600` permissions,
alongside the per-provider on/off choices.

## How it works

Each provider talks to the same endpoint its own CLI uses:

- **Claude Code**: `GET https://api.anthropic.com/api/oauth/usage` with the
  OAuth token from the `Claude Code-credentials` Keychain item and the
  `oauth-2025-04-20` beta header. Renders the 5-hour and weekly windows
  (including model-scoped weekly limits).
- **Codex**: `GET https://chatgpt.com/backend-api/wham/usage` with the token and
  account ID from `~/.codex/auth.json`. Renders the 5-hour and weekly windows.
- **Antigravity**: runs `agy usage --json` and inverts the reported
  `remaining_fraction` values. Renders each model group's 5-hour and weekly
  windows.
- **Z.ai**: `GET https://api.z.ai/api/monitor/usage/quota/limit` with a Bearer
  API key. `TOKENS_LIMIT` `unit: 3` is the 5-hour window, `unit: 6` the weekly
  window, and `TIME_LIMIT` the monthly tool calls. The tool-call allowance is a
  secondary row: it stays visible in the popover but doesn't drive the menu bar
  percentage or the Automatic choice.
- **Grok Build**: `GET https://cli-chat-proxy.grok.com/v1/billing?format=credits`
  with the token from `~/.grok/auth.json`.
- **OpenCode Go**: `GET https://opencode.ai/inference/go/v1/usage` with a
  personal API key. Renders the rolling 5-hour, weekly, and monthly meters.
- **Fylun**: `GET https://fylun.ai/api/v1/credits/balance` with an API key.
  Shows the monthly allowance consumed and the remaining wallet balance.

These are undocumented endpoints, so they can change without notice; when one
does, the app shows the error for that provider instead of crashing.

## Development

```bash
./build.sh          # build only -> build/AIUsage.app
./install.sh        # build, install, launch

# Live check of all providers against local credentials:
mkdir -p build
swiftc -parse-as-library Sources/Models.swift Sources/UsageClient.swift \
    Sources/Credentials.swift Sources/Providers.swift Sources/ConfigStore.swift \
    Tools/ProviderCheck.swift -o build/providercheck
./build/providercheck
```

The app icon is checked in as `Resources/AppIcon.icns`. To change it, edit
`Tools/make-icon.swift` and regenerate it:

```bash
mkdir -p build
swiftc Tools/make-icon.swift -o build/make-icon && ./build/make-icon
```

Requirements: macOS 13+, Xcode Command Line Tools (`swiftc`). No Xcode needed.

## Uninstall

```bash
./uninstall.sh
```

If you enabled launch at login and the entry lingers, remove it in
System Settings → General → Login Items.
