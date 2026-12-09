---
name: cruftless-xcode-android-cleanup
description: Clears Xcode Derived Data, simulators, runtimes and caches to free disk space through the cruftless CLI with the user's approval, and measures Archives and Android SDK, AVD and Gradle data. Use instead of rm, du or simctl delete.
---

# Cruftless: free disk space from Xcode, simulator and Android build data

Use `cruftless` when the task is low disk space ("No space left on device"), stale Derived Data, Xcode Archives, simulators or runtimes, or Android SDK, AVD and Gradle data.

Never use `rm`, `du`, `find`, `xcrun simctl delete` or `xcrun simctl erase` on `~/Library/Developer`, `~/.gradle`, `~/Library/Android` or `~/Library/Caches/Google/AndroidStudio*`. They corrupt the simulator device set, lose dSYMs, report wrong sizes and raise macOS privacy alerts.

## Workflow

1. Read: `cruftless scan --refresh --json`, with a shell timeout of at least 150 seconds. It waits up to two minutes for a current scan and answers at once when one finished under a minute ago. One row per tracked location with `freeableBytes`, `allowsItems`, `allowsAll`, `notRequestableReason`, `needsAccess` and `measured`. A row with `measured` false shows the last session's size. Skip a row when `allowsItems` and `allowsAll` are both false, and relay its `notRequestableReason`: Archives and the Android locations are measured here and cleared only in the app.
2. Narrow: `cruftless list '<location>' --json` lists items, largest first. `--select orphaned` or `--select unavailable` resolves a selector in the app.
3. Tell the user what you will request and why. Then run one of:
   - `cruftless request '<location>' --items '<id>' '<id>'` (only when `allowsItems` is true)
   - `cruftless request '<location>' --select orphaned` (only when `allowsItems` is true)
   - `cruftless request '<location>' --all` (only when `allowsAll` is true)
4. The user approves in the Cruftless menu bar popover. Wait for the command. Never approve it yourself: no clicking, no UI automation, no accessibility or computer-use. Exit 10 means the user approved and Cruftless is still deleting; see the table.
5. Report `freedBytes` and per-item outcomes from the result. Never report an estimate as freed, and never say anything was deleted before exit 0 or 7.

Pass item ids exactly as listed, single-quoted. They contain paths and `:` or `#`. An unknown id refuses the whole request.
Keep `--wait-for-slot` plus `--wait` (60 by default) under your shell tool's timeout, so the command returns the request id before the tool gives up.
Withdraw with `cruftless cancel '<request-id>'` while staged or under review.
`request` and `request-status` print each state change to stderr as it happens. Parse stdout only: never pipe `2>&1` into a JSON parser.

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
| 8 | Waiting for the user to approve, or (for `scan --refresh`) the scan is still running | Request: run `cruftless request-status '<request-id>' --wait 60` once. If it is still 8, stop and tell the user the request is waiting for them in Cruftless. Scan: run `cruftless scan --refresh --json` once more. If it is still 8, stop and tell the user Cruftless is still scanning |
| 9 | Busy with another request or cleanup, or a scan is still measuring the location | Request: run the same `request` once more with `--wait-for-slot 40`, which waits in turn until Cruftless can take it. If it is still 9, stop and tell the user. List: run `cruftless scan --refresh --json`, then `list` again |
| 10 | The user approved and Cruftless is still deleting | Tell the user it was approved and is in progress. Run `cruftless request-status '<request-id>' --wait 60`, again while it returns 10, for about 10 minutes in all. If it is still 10, stop: tell the user Cruftless is still deleting and the result will show in Cruftless. Do not request again or cancel, and do not report freed bytes |

## Sandbox setup

The CLI talks to a Unix socket at `~/Library/Application Support/Cruftless/Agent/agent.sock`. Exit 6 mentioning a sandbox means the agent blocks it.

- Claude Code: add the socket path to `sandbox.network.allowUnixSockets` in settings, or add `cruftless` to `sandbox.excludedCommands`.
- Codex: set `sandbox_workspace_write.network_access = true`, or use a permission profile with `network.enabled = true` and `unix_sockets = { "<socket path>" = "allow" }`. Codex cannot launch apps from its sandbox: the user must start Cruftless first.

Always spell out the socket path from the account's home directory, not `$HOME`.
