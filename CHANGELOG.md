# Changelog

## [1.7.0]

### Added

- `cruftless`, a command-line client for coding agents, embedded in the app at
  `Contents/Helpers/cruftless`. It reads the inventory Cruftless measured and
  stages cleanup requests that you approve in the Review step. Nothing is
  deleted without your click. `cruftless skill` prints agent instructions that
  match the installed version. It prints each state change of a request to
  stderr as it happens, and exits 10 when you approved a cleanup that is still
  running, so an agent never asks you to approve it again.
- Settings > CLI and Agents installs the `cruftless` command and the agent
  skill for Claude Code and Codex, only when you click Install. Each is a link
  into the app, so it updates with Cruftless; Reinstall and Remove are there
  too. Uninstalling Cruftless removes the links it made.

### Fixed

- Select Items closes when a platform change removes the location it was
  selecting from, instead of staying open on a screen that no longer exists.

## [1.6.1]

### Changed

- Rows and the header total show the space clearing each location would
  free, counting blocks shared between APFS clones once, and rows sort by it.
  A folder full of clones of files elsewhere still shows, and can still be
  cleared, even when clearing it frees little.
- The header total reads "about": clone sharing makes it approximate, and the
  info note says why.
- Result leads with the change in free space it measured, or says the figure
  is an estimate when a target lives on another volume.
- Items in Detail, Select Items, Review and Result show what deleting each one
  alone frees. Detail lists space clones share between its items once, as
  "Shared between items", so the items add up to the row, and notes the
  allocated size of an item that holds over 1 GB more than it frees.
- A selection's total in Select Items and Review counts clones shared among
  the selected items once, so twelve test simulators cloned from one another
  show what deleting them together frees, not what each frees alone. It reads
  "about" only when it is still an estimate: before this session's scan of the
  location, or where a location shares too many clones between items to count.
  Review of one item, or of a whole-location clear that leaves nothing behind,
  drops "about" too.
- Detail lists space clones share between items separately from space no
  listed item holds, such as loose files, as "Not in any item".
- The Gradle caches opt-in total counts what each cache entry frees on its own.

### Fixed

- Deleting retained Xcode test simulators waits once for their space instead
  of once per simulator, so clearing a dozen clones no longer takes most of an
  hour, and the list no longer shows them at many times the space they free.
- A folder deleted between two simulators in one plan no longer counts toward
  the simulators' space arriving, so the wait no longer ends early.
- Deleting several cloned test simulators waits for the space they free
  together, not only for what each frees alone.

## [1.6.0]

### Added

- Show where each Detail screen's files live, with Copy and Show in Finder
  buttons beside the folder's path.
- Show an item's folder in Finder from the folder button that appears on
  hover, or copy its path from the row's context menu. An item that is gone
  opens its nearest remaining folder.
- Clear Android Studio's temporary files, indexes and caches while Studio is
  closed. Local History, plugins and settings are never deleted.
- Gradle downloads: list and clear the JDKs Gradle toolchains downloaded,
  wrapper distributions and daemon logs. Anything a running Gradle daemon or
  Java process uses is refused.
- The footer names Android Studio and running Gradle daemons as it does Xcode
  and Simulator, and their Detail screens say what stays while they run.
- List the Maven local repository, Flutter's package cache and Kotlin/Native
  downloads, read-only, with their folders one click away.
- Project build folders: add your project folders in Settings > General, and
  Cruftless lists and clears the build output of the Gradle and Flutter
  projects inside them. It never searches anywhere else, and asks before
  looking in Documents or Desktop.

### Changed

- Android roots' source and volume now appear above their path in the
  Detail band instead of in the list.

## [1.5.0]

### Added

- Skip Remaining while a multi-item deletion runs: the item in progress
  finishes, and the rest are listed as not attempted.
- Show each item's folder in Review.
- Remove individual Android SDK packages, one at a time after review, through
  Google's Android CLI. Cruftless keeps any system image a virtual device uses,
  refuses while something runs from the package, and checks the disk afterwards
  instead of trusting the CLI's exit code. Package removal needs Android tools
  1.1.16919734 or later; when the installed copy is older, Cruftless offers to
  download Google's latest release into its own folder.

### Improved

- Select Items switches the Detail screen into selection mode in place
  instead of opening a separate screen; Cancel leaves it.

## [1.4.0]

### Added

- A welcome window on first launch that picks platforms, asks for folder
  access, and runs the first scan.
- Tag orphaned Derived Data, whose project no longer exists, on the Derived
  Data row.
- Ask before reading Documents, Desktop, Downloads, iCloud Drive, or removable
  volumes, and allow them from Settings.
- Remove Cruftless's own data from Settings > Support, and clean up the login
  item and settings on `brew uninstall --zap`.
- New sheep app icon and menu bar glyph.
- A laid-out installer DMG window.

### Improved

- Faster scans.
- Group empty locations under an Empty header.
- Offer Clear and Select Items only where they can succeed.
- Show a spinner while a single item is deleted.
- Bring the welcome and Settings windows to the front, with a Dock icon while
  they are open.
- Offer the Homebrew update command only for Homebrew installs.

### Changed

- Stop tracking the Xcode coding assistant folder.

## [1.3.1]

### Fixed

- Stop Settings warning that the login item is missing before Launch at login
  is ever turned on, and only ask to move Cruftless when it is outside an
  Applications folder.
- Stop a slow first check of Xcode's simulator tools marking every simulator
  "Runtime status unknown" until a manual refresh. A timeout is now reported as
  one, gets more time, and is checked again automatically.

## [1.3.0]

### Added

- Show per-item progress in Review while a cleanup runs.

### Improved

- Detail screens share one layout, and Review ends in a receipt card.
- Settings tabs are tighter, sized to their content, and list the About tab
  last.
- List rows grow to fit multi-line captions, and the Home screen is tidier.

### Fixed

- Resolve simulators that match several installed runtime builds.
- Stop the Settings window crashing when switching to the Support tab.
- List installed Xcodes when Settings > Support opens.
- Keep the weekly scan reminder's countdown across relaunches and settings
  changes.
- Stop List row actions pushing a screen twice.
- Keep the stale-selection notice out of running and finished cleanups.
- Drop the stale lock from the Android Virtual Devices row.
- Avoid redundant background rescans: gate them until the first scan, skip
  superseded walks, and watch folders that do not exist yet.

## [1.2.3]

### Fixed

- Discover Xcode UI-test simulator clones and allow individual reviewed deletion
  when they are inactive.
- Include all installed iOS runtimes and distinguish missing runtimes from
  installed runtimes that are unavailable.
- Remove inactive Android emulator devices through the modern Android CLI, with
  consent before preparing missing tools and verification after removal.
- Keep long device names clear of hover actions and use a static device icon
  for Xcode test simulators.

## [1.2.2]

### Changes

- add cleanup selection, detail notes, and correct free space (2a9da19)

## [1.2.1]

### Changes

- Added Support tab in settings with diagnostics (#8) (646ab89)

## [1.2.0] - 2026-09-29

### Added

- Inventory Android SDK packages, virtual devices, and Gradle caches alongside
  Xcode data. Eligible Gradle cache entries can be cleared after review, with
  additional safeguards for higher-risk entries.
- Check for app updates from Settings.

### Improved

- Filter the inventory by development environment and see clearer explanations
  when cleanup actions are unavailable.

## [1.1.0] - 2026-09-28

### Improved

- Refresh one inventory category without rescanning everything.
- Follow progress during scans and deletions, with more accurate free-space
  results after simulator cleanup.
- Improved the menu bar list, review, and result screens.

All notable changes to Cruftless are recorded here. Versions use
[Semantic Versioning](https://semver.org/).

## [1.0] - Initial release

### Added

- Native macOS menu bar app for finding and removing Xcode and CoreSimulator
  disk bloat.
- Drill-down inventory for projects, simulators, runtimes, toolchains, caches,
  archives, logs, and related developer data.
- APFS allocated-size reporting, hardlink deduplication, and separate purgeable
  space reporting.
- Review-before-delete flow with protected paths, symlink and identity checks,
  and `simctl`-mediated simulator mutations.
- Local-only operation with no account, cloud service, analytics, or telemetry.
- macOS 26+ distribution through the `danmunoz/tap` Homebrew cask.
- Developer ID signing and Apple notarization for the distributed release.

[1.0]: https://github.com/danmunoz/cruftless/releases/tag/v1.0
