# Z.ai Usage — macOS menu bar app

A tiny native menu bar app that shows your **GLM Coding Plan** quota without
opening the Z.ai website.

- Menu bar shows the 5-hour window percentage.
- Popover shows the 5-hour, weekly, and monthly tool quotas with reset times.
- Refreshes on a timer and whenever you open the popover.
- Optional launch at login.
- No dependencies, no background service, no telemetry.

## Install

```bash
cd zai-menubar
./install.sh
```

The app is built locally and installed to `/Applications/Z.ai Usage.app`
(falling back to `~/Applications`). It has no Dock icon; look for the
speedometer in the menu bar.

On first launch, paste a Z.ai API key:

1. Open the menu bar item.
2. Click **Get an API key** (or go to
   [z.ai/manage-apikey/apikey-list](https://z.ai/manage-apikey/apikey-list)).
3. Paste the key into the app and hit **Save & check**.

The key is written to
`~/Library/Application Support/ZaiUsage/config.json` with `0600` permissions.
The app also auto-detects keys from `ZAI_API_KEY` / `GLM_API_KEY` /
`ZHIPUAI_API_KEY` environment variables, `~/.claude/settings.json` (only when
`ANTHROPIC_BASE_URL` points at z.ai or bigmodel), `~/.api-zai`,
`~/.config/zai/key.json`, and shell startup files.

## How it works

The app calls the same private endpoint the subscription usage page uses:

```
GET https://api.z.ai/api/monitor/usage/quota/limit
Authorization: Bearer <Z.ai API key>
Accept: application/json
```

It renders `data.limits`:

| API limit | UI |
| --- | --- |
| `TOKENS_LIMIT` with `unit: 3` | 5-hour window |
| `TOKENS_LIMIT` with `unit: 6` | Weekly window |
| `TIME_LIMIT` | Monthly web-search / reader calls |

Menu bar percent = 5-hour window (falls back to weekly if absent).

This is an undocumented endpoint, so it can change without notice; when it
does, the app shows the error instead of crashing.

## Development

```bash
./build.sh          # build only -> build/ZaiUsage.app
./install.sh        # build, install, launch

# Offline parser check:
mkdir -p build
swiftc -parse-as-library Sources/Models.swift Sources/UsageClient.swift \
    Tools/DecodeCheck.swift -o build/decodecheck
./build/decodecheck
```

Requirements: macOS 13+, Xcode Command Line Tools (`swiftc`). No Xcode needed.

## Uninstall

```bash
./uninstall.sh
```

If you enabled launch at login and the entry lingers, remove it in
System Settings → General → Login Items.
