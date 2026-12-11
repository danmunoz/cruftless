<p align="center">
  <img src="Screenshots/app-icon.png" width="128" alt="The Cruftless app icon: a sheep on a blue tile">
</p>

<h1 align="center">Cruftless</h1>

<p align="center">
  <b>Get back the disk space Xcode and Android Studio leave behind.</b><br>
  A macOS menu bar app that shows what each cleanup costs you, and deletes nothing you have not reviewed.
</p>

<p align="center">
  <a href="https://github.com/danmunoz/cruftless/releases/latest"><img src="https://img.shields.io/github/v/release/danmunoz/cruftless?label=release" alt="Latest release"></a>
  <a href="https://github.com/danmunoz/cruftless/actions/workflows/ci.yml"><img src="https://github.com/danmunoz/cruftless/actions/workflows/ci.yml/badge.svg" alt="CI status"></a>
  <img src="https://img.shields.io/badge/macOS-26%2B-blue" alt="Requires macOS 26 or later">
  <a href="LICENSE"><img src="https://img.shields.io/github/license/danmunoz/cruftless" alt="MIT License"></a>
</p>

<p align="center">
  <a href="#install">Install</a> ·
  <a href="#what-cruftless-scans">What it scans</a> ·
  <a href="#safety-model">Safety model</a> ·
  <a href="#command-line-for-agents">For coding agents</a> ·
  <a href="#build-from-source">Build from source</a>
</p>

Xcode, the Simulator, Android Studio and Gradle keep everything: support files
for every iOS version you ever connected, simulator runtimes you stopped
testing against, Derived Data for projects you deleted, caches that only grow.
None of them clean up after themselves, and on a working Mac it adds up to tens
of gigabytes. The Mac in these screenshots had 73.9 GB of it.

Cruftless finds that storage, breaks it down by project, simulator, runtime,
toolchain and cache, and removes the items you choose. Before anything is
deleted, it tells you what comes back by itself and what is gone for good, and
asks you to confirm on a review screen.

<p align="center">
  <img src="Screenshots/overview.png" width="31%" alt="Cruftless overview showing reclaimable developer disk space">
  <img src="Screenshots/simulator-devices.png" width="31%" alt="Simulator device cleanup with per-device reclaimable storage">
  <img src="Screenshots/derived-data.png" width="31%" alt="Derived Data drill-down grouped by project and cache type">
</p>
<p align="center"><sub>
  The overview sorted by reclaimable size, the caches inside one simulator device, and Derived Data by project.
</sub></p>

> [!IMPORTANT]
> Cruftless deletes permanently. Moving files to the Trash frees no disk space
> until the Trash is emptied, so there is no Trash step and no undo. That is
> why every deletion goes through a review screen, and why the
> [safety model](#safety-model) is the most important part of the project.

## Install

With Homebrew:

```bash
brew install --cask danmunoz/tap/cruftless
```

Or download the DMG from
[GitHub Releases](https://github.com/danmunoz/cruftless/releases/latest), open
it, and drag Cruftless to Applications.

Cruftless requires macOS 26 or later. Releases are signed with a Developer ID
and notarized by Apple. Settings › About links back to Releases when a newer
version is out, and [CHANGELOG.md](CHANGELOG.md) lists what changed.

On first launch, a welcome window asks which platforms you develop for, offers
access to any protected folders your setup uses, and runs the first scan.

## Highlights

- **Lives in the menu bar.** It rescans automatically when tracked folders
  change.
- **Breaks usage down** by project, simulator, runtime, toolchain, and cache.
- **Says what a deletion costs.** It separates data that tools regenerate from
  downloads, app data, and files that cannot be recovered. Each location opens
  in a detail screen with an explanation of its contents and the risk of
  deleting them.
- **Finds orphaned Derived Data.** Folders whose project was deleted or moved
  are tagged.
- **Shows what you actually get back.** Each row is the space clearing that
  location would free, measured from APFS allocated size with clones counted
  once, not misleading logical file size. Purgeable space is reported
  separately from free space.
- **Protects what you choose.** You can protect your own folders from deletion.
- **Apple, Android, or both.** It scans only the platforms you develop for.
- **Works with coding agents.** A [command-line client](#command-line-for-agents)
  lets Claude Code or Codex ask for a cleanup, which you approve in the app.
- **Stays on your Mac.** It runs locally, with no account, analytics, or
  telemetry.

## How a cleanup works

```
scan ──► inventory ──► you choose ──► Review ──► you click Delete ──► Result
reads only             a location     lists exactly      │            the free space
                       or its items   what will go       │            actually gained
                                                         ▼
                                          path guard, then an identity re-check
                                          on every item right before it is removed
```

1. **Scan.** Cruftless measures each tracked location. Scanning never deletes
   anything.
2. **Choose.** Open a location to see its items, what they are, and whether
   they come back. Clear the location, or select the items you want gone.
3. **Review.** A review screen lists exactly what will be deleted and what it
   costs you. Nothing happens until you click Delete.
4. **Result.** Every item reports its own outcome, and Result shows the change
   in free space that was measured afterwards.

## What Cruftless scans

Locations are sorted by reclaimable size, and each one lets you inspect its
items before deciding what to remove.

### Xcode and Simulator

| Location | What Cruftless can do | Good to know |
|---|---|---|
| Simulator devices | Clear known caches, erase a device, or delete it | Changed through `simctl`. |
| Xcode test simulators | Delete retained test simulators | Changed through `simctl`. |
| Simulator runtimes | Delete, including unusable runtimes | Changed through `simctl`. |
| Derived Data | Delete by project, or clear the location | Xcode rebuilds it. Folders whose project no longer exists are tagged for review. |
| Device Support | Delete | Xcode recreates it when the device reconnects. |
| Previews cache | Delete | Xcode Previews regenerates it. |
| SwiftPM cache | Delete | Packages download again when they resolve. |
| Interface Builder support | Delete | Interface Builder rebuilds it on demand. |
| Build products & logs | Delete build output, logs, and caches | Device logs do not regenerate. |
| Toolchains | Delete installed toolchains | The active toolchain gets an explicit warning. |
| Archives ⚠ | Delete one at a time, with a warning | Archives hold the dSYMs for shipped builds and cannot be recovered. |
| Xcode installs | Inspect and reveal in Finder | Cruftless does not delete Xcode. |
| Simulator dyld cache | Inspect only | Root-owned data; Cruftless gives you a `sudo` command for it. |

### Android

| Location | What Cruftless can do | Good to know |
|---|---|---|
| Android Studio caches | Clear temporary files, indexes and caches | Only while Studio is closed. Local History and settings stay. |
| Gradle caches | Remove one eligible entry at a time | Needs a risk acknowledgement and review. |
| Gradle downloads | Clear provisioned JDKs, wrapper distributions and daemon logs | Only those no running Gradle process uses. |
| Project build folders | Clear `build`, `.gradle`, `.kotlin` and `.dart_tool` | For Gradle and Flutter projects in folders you add in Settings. |
| Android SDK | Remove one installed package at a time | Through Google's `android` command-line tool. |
| Android Virtual Devices | Delete one stopped device at a time | Through Google's `android` command-line tool. |
| Maven, Flutter, Kotlin/Native | Inspect and reveal in Finder | Cruftless does not delete them. |

## Safety model

Cruftless deletes files permanently, because moving them to the Trash frees no
disk space until the Trash is emptied. That makes the deletion boundary the most
important part of the project:

- **Nothing is deleted without an explicit action and a review screen.**
  Scanning never deletes anything.
- **A path guard limits deletion to known development-data folders.** It
  resolves paths before comparing them, refuses symlinks, and refuses any
  target that contains a protected location.
- **Identity is checked again just before deletion.** An item whose filesystem
  identity changed after the scan is refused.
- **Simulators are changed through Apple's `simctl`**, never by deleting
  CoreSimulator folders directly.
- **Items that cannot be recovered are never batched.** Archives and the like
  are flagged, explained, and left out of every whole-location or batch action.
- **A batch never stops at the first failure.** It reports the result of every
  item.
- **A selection is still reviewed.** Select Items lets you check several
  entries in one location; the selection goes through Review and confirmation.

You can protect your own folders in **Settings › General**. A deletion that
contains a protected folder is refused as a whole rather than quietly skipping
part of what you asked for.

<details>
<summary><b>Android: what each location allows, and when it is refused</b></summary>

<br>

- Android Studio caches: only `tmp`, `index` and `caches` in Studio's default
  system folder can be cleared, and only while Android Studio is closed. Local
  History, plugins and settings are never deleted.
- Gradle downloads: a JDK, wrapper distribution or daemon log folder is refused
  while a running Gradle daemon or Java process uses it.
- Project build folders: Cruftless searches only the folders you add in
  **Settings › General**, never inside `.git`, and asks before reading
  Documents, Desktop or other protected folders.
- The Maven local repository, Flutter's package cache and Kotlin/Native
  downloads are inventory only. The Maven repository can hold artifacts you
  published locally, which cannot be downloaded again.
- An Android SDK package can be removed one at a time through Google's
  `android` command-line tool (1.1.16919734 or later) and the normal review
  step. A system image that a virtual device uses, or a package something is
  running from, stays put.
- An Android Virtual Device can be deleted only while it is stopped and not in
  use, through Google's `android` command-line tool and the normal review step.
  Cruftless checks for the tools when you choose Delete Device and asks before
  installing them. If something launches the device after the final check,
  Cruftless cannot stop it; an incomplete removal is reported and the remaining
  storage stays visible.
- Gradle caches are shared across projects, so each removal needs its own risk
  acknowledgement. Cruftless cannot verify that Gradle has stopped using those
  files: a running build may be interrupted, and offline builds may fail.

</details>

## Command line for agents

`cruftless` is a small command-line client for coding agents such as Claude
Code and Codex. It reads what Cruftless already measured and asks you to
approve a cleanup. It never deletes anything itself: **every deletion still
needs your click on Delete in the Review step inside the app.** There is no
`--yes` and no headless mode.

```
agent ──► cruftless request ──► staged in the app ──► you open Review ──► you click Delete
  ▲                                                                              │
  └───────────────────────── the outcome, to that request only ◄─────────────────┘
```

```bash
cruftless status                            # is Cruftless reachable (never launches it)
cruftless scan --refresh --json             # one row per tracked location, from a current scan
cruftless list '<location>' --json          # items in one location, largest first
cruftless request '<location>' --items '<id>' '<id>'
cruftless request '<location>' --select orphaned
cruftless request '<location>' --all        # where the row's allowsAll is true
cruftless request-status '<request-id>' --wait 60
cruftless cancel '<request-id>'             # withdraw a request that is not yet executing
cruftless skill                             # the agent instructions, for this version
```

`status` never launches the app. `scan`, `list` and `request` start Cruftless
in the background if it is not running, once the first-run welcome is done.
Plain `scan` answers at once from the last inventory, which right after launch
is the previous session's. `scan --refresh` waits for a current scan, and a
`request` is taken only for a location measured this session.
`cruftless --help` lists the exit codes. A `request` that returns while the
user's approved cleanup is still running exits 10 rather than 8, and
`request` and `request-status` print each state change to stderr as it
happens, while stdout keeps one final result.

### Set it up

**Install.** The Homebrew cask links `cruftless` onto your `PATH`. For a DMG
install, open Settings > CLI and Agents and click Install under Command-Line
Tool. It adds a link in `/opt/homebrew/bin` (or `/usr/local/bin`) when that
folder is writable, and in `~/.local/bin` otherwise, which your shell may need
on its `PATH`. Reinstall points the link at the copy of Cruftless you are
running; Remove deletes only the link.

**Teach your agent.** In the same pane, Install under Agent Skill links the
bundled skill, `cruftless-xcode-android-cleanup`, into `~/.claude/skills`
(Claude Code) or `~/.codex/skills` (Codex). The skill stays inside the app and
updates with it. For other agents, print it with `cruftless skill`.

<details>
<summary><b>Sandboxed agents: allowing the socket</b></summary>

<br>

Sandboxed agents need the socket allowed. It lives at
`~/Library/Application Support/Cruftless/Agent/agent.sock`.

- Claude Code: add the socket path to `sandbox.network.allowUnixSockets`, or
  `cruftless` to `sandbox.excludedCommands`.
- Codex: set `sandbox_workspace_write.network_access = true`, or use a
  permission profile with `network.enabled = true` and
  `unix_sockets = { "<socket path>" = "allow" }`. Codex cannot launch apps from
  its sandbox, so start Cruftless first.

</details>

<details>
<summary><b>Optional hook: block <code>rm</code> in these folders</b></summary>

<br>

To catch common `rm` calls on these folders, add a `PreToolUse` hook to
`~/.claude/settings.json`. This is an example, not installed by the app, and
it is a pattern match rather than a guarantee. It also blocks `git rm` and
removing a project's own `.gradle` folder. Exit code 2 blocks the call and
shows the message to the agent. It needs `jq`.

```json
{
  "hooks": {
    "PreToolUse": [
      {
        "matcher": "Bash",
        "hooks": [
          {
            "type": "command",
            "command": "jq -r '.tool_input.command' | grep -Eq '(^|[[:space:];&|/(])rm[[:space:]].*(Library/Developer|\\.gradle|Library/Android|Library/Caches/Google/AndroidStudio)' && { echo 'Blocked: use the cruftless CLI (run: cruftless skill) instead of rm in Xcode, simulator and Android data folders.' >&2; exit 2; }; exit 0"
          }
        ]
      }
    ]
  }
}
```

</details>

## Privacy

Inventory and cleanup run on your Mac. Cruftless contacts the network only
when you check for updates (public release metadata from GitHub) or approve
setting up Android tools (official downloads from Google).

macOS asks for permission before an app reads Documents, Desktop, Downloads,
iCloud Drive, or removable and network volumes. Cruftless never reads one of
those places unless you allow it, in the welcome window or in
**Settings › Access**. Until then, an affected location shows that it needs
access instead of a size.

**Settings › Support** can prepare a diagnostic report for you to review. It
holds only version, toolchain, and Android SDK status fields; paths, usernames,
host details, logs, and inventories are left out. The report is copied or saved
only when you choose to, it is never sent automatically, and the issue tracker
link does not include it.

## About the numbers

The figure on a row is what clearing that location would free, not what
Finder says the folder weighs. Cruftless measures allocated disk usage,
including filesystem metadata, counts hardlinked files once per volume and
inode, and counts blocks shared between APFS clones inside a location once.
Purgeable space is shown separately because macOS already counts it as free.
After a deletion, Result shows the change in free space it measured.

<details>
<summary><b>How each figure is counted</b></summary>

<br>

- **The total** is approximate in both directions: compressed clones still
  count once per copy, and clones shared with another location count in
  neither. Compressed files count in full even when cloned, because macOS
  reports no sharing for them.
- **Items in a detail screen** show what deleting each one alone would free.
  Clones shared between items belong to none of them, so the screen lists that
  space once, as "Shared between items", and space the row holds outside every
  listed item, such as loose files, as "Not in any item". The items plus those
  lines add up to the row.
- **An item that holds much more than it frees** notes its allocated size and
  the part it shares with clones.
- **A selection's total** counts clones shared among the selected items once,
  from the same scan, so it shows without "about". It falls back to adding
  each item's own figure, and reads "about", when the location has not been
  scanned this session or shares too many clones between items to count.
- **A whole-location clear** shows the location's figure.

</details>

## Uninstall

- **Homebrew:** `brew uninstall --zap --cask cruftless` removes the app, its
  data and settings, its login item, its scan reminders, and the privacy
  permissions macOS recorded for it. If your copy predates uninstall support,
  run `brew upgrade cruftless` first, because Homebrew zaps with the cask it
  installed.
- **DMG:** Settings › Support › Remove Cruftless Data shows what it will delete,
  removes it, and quits. Then drag Cruftless to the Trash.
- **By hand**, for a copy already deleted: turn off Launch at login in System
  Settings › General › Login Items, then delete
  `~/Library/Application Support/Cruftless`,
  `~/Library/Caches/com.danmunoz.Cruftless`,
  `~/Library/HTTPStorages/com.danmunoz.Cruftless`,
  `~/Library/Preferences/com.danmunoz.Cruftless.plist`, and
  `$(getconf DARWIN_USER_CACHE_DIR)com.danmunoz.Cruftless`.

Uninstalling does not bring back anything Cruftless deleted, and it does not
touch the developer data Cruftless tracks. macOS may write an empty
`com.danmunoz.Cruftless.plist` back a few seconds after it is removed; it holds
no settings.

## Build from source

You need macOS 26 or later and Xcode 26 with Swift 6.4 or later.

```bash
git clone https://github.com/danmunoz/cruftless.git
cd cruftless
make run
```

`make run` builds the `Cruftless` scheme and opens the app, which appears in
the menu bar.

## Development

Filesystem and deletion logic live apart from the UI:

| Path | Purpose |
|---|---|
| [`CruftlessCore/`](CruftlessCore) | Swift package for scanning, inventory, planning, deletion, and naming. |
| [`Cruftless/`](Cruftless) | SwiftUI menu bar app, welcome window, and Settings. |
| [`scripts/`](scripts) | Maintainer tools: device-table generation and release scripts. |

`make` runs the full validation suite, or run each step on its own:

```bash
make lint   # swiftlint --strict
make test   # swift test --package-path CruftlessCore
make build  # xcodebuild for the Cruftless scheme
```

`make fmt` formats the code with SwiftFormat. Maintainers cutting a release
follow [RELEASING.md](RELEASING.md).

## Contributing

Cruftless is a small, independent project, and thoughtful contributions are
very welcome. If you find a bug, have an idea, or know about a development
folder the app is missing, please
[open an issue](https://github.com/danmunoz/cruftless/issues/new/choose) and
tell me about it. Pull requests are welcome too.

Because Cruftless permanently deletes files, I am deliberately conservative
about changes to its deletion logic. For anything substantial, please start
with an issue so we can agree on the behavior and safety boundary first.
Deletion-path changes need focused tests, and every new tracked location must
prove that paths outside its allowed root are rejected. Filesystem work belongs
in `CruftlessCore`, and bug fixes should include a regression test whenever
practical.

If Cruftless deleted something it should not have, or you found a way around
its path guard, please report it privately as described in
[SECURITY.md](SECURITY.md).

## Contact

Hi, I’m [Daniel](https://www.danmunoz.com), the indie developer behind
Cruftless. I’m based in Berlin and always happy to hear from people using the
app. If you have a question, found something odd, or just want to say hello,
you can reach me here:

- **Mastodon:** [@danmunoz@mastodon.social](https://mastodon.social/@danmunoz)
- **Twitter:** [@Makias](https://twitter.com/Makias)
- **Website:** [danmunoz.com](https://www.danmunoz.com)

For bugs and feature ideas, I’d prefer a
[GitHub issue](https://github.com/danmunoz/cruftless/issues) so the conversation
can help other people too.

## Acknowledgements

These projects shaped Cruftless's approach. Only ideas were adopted; no code is
shared.

- [XCleanup](https://github.com/DevEverton/XCleanup) (MIT): a root allowlist for
  deletion, reading `device.plist` to enumerate simulators with `simctl` only
  for changes, and a core library separate from the app.
- [cleardisk](https://github.com/bysiber/cleardisk) (MIT): hardlink and APFS
  clone deduplication, purgeable space reporting, and FSEvents-driven rescans.
- [plonge](https://github.com/mattt/plonge) (MIT): finding orphaned Derived Data
  from each folder's recorded workspace path.
- [DevCleaner for Xcode](https://github.com/vashpan/xcode-dev-cleaner) (GPL-3):
  human-readable device and build names.

The device-identifier table is generated from local CoreSimulator device
profiles plus a baseline of historical models from
[DeviceKit](https://github.com/devicekit/DeviceKit) (MIT).

## License

Cruftless is available under the MIT License. See [LICENSE](LICENSE).
