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
- Any way for another user, or a process that is not the signed-in user's, to
  reach the local agent socket, or to make a request delete something without
  the click in Review. See "Local agent socket" below.

Ordinary bugs, wrong sizes, and missing locations are welcome as
[public issues](https://github.com/danmunoz/cruftless/issues/new/choose).

## Local agent socket

The app listens on a Unix socket for the `cruftless` command-line client:
`~/Library/Application Support/Cruftless/Agent/agent.sock` (`agent-debug.sock`
in Debug builds). The trust model:

- The socket is mode 0600 inside a 0700 directory, and the server refuses a
  peer whose uid differs from its own (`getpeereid`). Any process of the
  signed-in user can connect, as it could equally run the CLI. A code-signature
  check of the peer would add no boundary and is not done.
- The socket path comes from the account database, never `$HOME` or `$TMPDIR`.
  The server holds an exclusive lock beside the socket for as long as it runs.
  A stale socket is replaced only under that lock, and only if it is a socket
  of this uid that accepts no connection; a live one is left alone.
- A request names a tracked location and item ids the app listed itself. The
  app plans and executes. The CLI links no deletion code and never plans.
- Nothing is deleted without the user's click in the Review step, and the app
  replans from current state at that click. Flagged items are refused.
- The requester label ("codex via Terminal") is derived from the peer's process
  ancestry. It is a hint shown in fixed copy, not an identity.
- An agent with Accessibility or computer-use permission could click Delete
  itself. That exposure already exists for the app.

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
