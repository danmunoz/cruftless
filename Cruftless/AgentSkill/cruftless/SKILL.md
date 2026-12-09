---
name: cruftless
description: Frees disk space taken by Xcode, simulator and Android development data through the cruftless CLI, which asks the Cruftless app and leaves every deletion to the user's approval. Use when disk space is low ("No space left on device") or the task involves Derived Data, Xcode Archives, simulators, simulator runtimes, Android SDK packages, AVDs or Gradle caches.
---

# Cruftless: free disk space from Xcode, simulator and Android build data

Use `cruftless` when the task is low disk space ("No space left on device"), stale Derived Data, Xcode Archives, simulators or runtimes, or Android SDK, AVD and Gradle data.

Never use `rm`, `du`, `find`, `xcrun simctl delete` or `xcrun simctl erase` on `~/Library/Developer`, `~/.gradle`, `~/Library/Android` or `~/Library/Caches/Google/AndroidStudio*`. They corrupt the simulator device set, lose dSYMs, report wrong sizes and raise macOS privacy alerts.

## Workflow

1. Read: `cruftless scan --json`. One row per tracked location with `freeableBytes`, `requestable` (`items`, `all` or `none`, with a reason) and `needsAccess`. Skip rows that are not requestable.
2. Narrow: `cruftless list '<location>' --json` lists items, largest first. `--select orphaned` or `--select unavailable` resolves a selector in the app.
3. Tell the user what you will request and why. Then run one of:
   - `cruftless request '<location>' --items '<id>' '<id>'`
   - `cruftless request '<location>' --select orphaned`
   - `cruftless request '<location>' --all` (only when `requestable` is `all`)
4. The user approves in the Cruftless menu bar popover. Wait for the command. Never approve it yourself: no clicking, no UI automation, no accessibility or computer-use.
5. Report `freedBytes` and per-item outcomes from the result. Never report an estimate as freed.

Pass item ids exactly as listed, single-quoted. They contain paths and `:` or `#`. An unknown id refuses the whole request.
Keep `--wait-for-slot` plus `--wait` (60 by default) under your shell tool's timeout, so the command returns the request id before the tool gives up.
Withdraw with `cruftless cancel '<request-id>'`.

## Exit codes

| Code | Meaning | Do |
|---|---|---|
| 0 | Read succeeded, or every item succeeded | Report the result |
| 1 | Internal or protocol error | Report it |
| 2 | Usage error | Fix the call |
| 3 | Refused at planning | Relay the message. Do not work around it with `rm` |
| 4 | The user declined | Stop |
| 5 | Expired or cancelled, or an unknown request id | Stop. Ask before requesting again |
| 6 | App unavailable (not running, setup unfinished, sandbox, version) | Relay the message. Ask the user to open Cruftless |
| 7 | Ran, but some items did not succeed | Report each item |
| 8 | Still waiting for the user, or scan queued | Run `cruftless request-status '<request-id>' --wait 60` once. If it is still 8, stop and tell the user the request is waiting in Cruftless |
| 9 | Busy with another request or cleanup, or a scan is still measuring the location | Run the same `request` once more with `--wait-for-slot 40`, which waits in turn until Cruftless can take it. If it is still 9, stop and tell the user |

## Sandbox setup

The CLI talks to a Unix socket at `~/Library/Application Support/Cruftless/Agent/agent.sock`. Exit 6 mentioning a sandbox means the agent blocks it.

- Claude Code: add the socket path to `sandbox.network.allowUnixSockets` in settings, or add `cruftless` to `sandbox.excludedCommands`.
- Codex: set `sandbox_workspace_write.network_access = true`, or use a permission profile with `network.enabled = true` and `unix_sockets = { "<socket path>" = "allow" }`. Codex cannot launch apps from its sandbox: the user must start Cruftless first.

Always spell out the socket path from the account's home directory, not `$HOME`.
