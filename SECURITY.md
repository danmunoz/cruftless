# Security Policy

Cruftless permanently deletes files. A bug that lets it delete something
outside what you reviewed is treated as a security issue, not only a defect.

## Supported versions

Only the latest release receives fixes. Check Settings › About in the app, or
the [latest release](https://github.com/danmunoz/cruftless/releases/latest).

## What to report privately

- A deletion of any path outside the location you selected, or outside what
  the Review screen listed.
- A way around the path guard: symlinks, `..` components, custom Derived Data
  or Archives locations, or any other input that makes the app delete a
  protected folder (for example `~/.ssh`, Keychains, or a project folder).
- A simulator device or runtime mutated other than through `simctl`.
- A file or folder deleted without an explicit action and the Review step.
- A subprocess run with an attacker-controlled executable, argument, or
  environment.
- Signing, notarization, DMG, or Homebrew cask problems that could let someone
  ship a modified build.

Ordinary bugs, wrong sizes, and missing locations are welcome as
[public issues](https://github.com/danmunoz/cruftless/issues/new/choose).

## How to report

Use [GitHub private vulnerability reporting](https://github.com/danmunoz/cruftless/security/advisories/new).
Please include:

- The Cruftless version and macOS version.
- The exact path that was deleted, or could be, and the location it belongs to.
- Steps to reproduce, ideally with a disposable folder layout.
- Whether you installed from the DMG or Homebrew.

Please do not include personal files or anything you would not want shared.

## What to expect

Cruftless is maintained by one person. You can expect an acknowledgement
within a week. Confirmed issues are fixed in a patch release with a regression
test, and credited in the release notes unless you prefer otherwise. Please
keep details private until a fixed release is available.
