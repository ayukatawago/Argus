---
name: argus-web
description: This skill should be used when the user asks to "open this URL in Argus", "open this HTML file in Argus", "show this page in Argus's web view", "open the dev server in Argus's side browser", "preview this in the Argus web view", or otherwise wants a web page (a dev server, docs page, PR link, localhost URL) or a local file (an HTML report, spec, or doc via a `file://` URL) displayed in Argus's side WebView (shared tabbed column) from the command line via the `argus` CLI. Requires the `argus` CLI (from https://github.com/ayukatawago/argus) to be installed; macOS only.
---

Open a URL in Argus's side web view (a new tab in the shared column) using the `argus` CLI.

## What this does

`argus` is a small command-line dispatcher shipped with the Argus macOS app
(a git-worktree-aware terminal manager). Its `web` subcommand shows an
`http`/`https` URL, or a local file given as a `file://` URL, as a new tab in the collapsible web view column on the right of
Argus's window — the same column Cmd+clicking a terminal link opens — with
back/forward/reload and an address field. The column is shared by every
worktree, so the tab shows up whichever worktree is selected; a URL a tab
already shows just activates that tab.

It does not switch Argus to another worktree and does not start a shell or
agent, and the directory you run it from no longer matters. `argus --help` is the source of truth if this doc and the
installed CLI ever drift.

## Requirements

- macOS (the CLI shells out to `open` against a custom `argus://` URL scheme
  registered by the Argus app).
- The `argus` CLI reachable one of two ways — check in this order:

  ```sh
  # 1. Already on PATH
  command -v argus

  # 2. Argus.app is installed but not linked onto PATH — the CLI ships
  #    bundled inside the app itself.
  ls /Applications/Argus.app/Contents/Resources/argus
  ```

  If neither is found, Argus isn't installed at all. Don't guess a path to a
  local checkout — tell the user and point them at
  https://github.com/ayukatawago/argus. Prefer running the bundled copy
  directly (`/Applications/Argus.app/Contents/Resources/argus web ...`) over
  a symlink unless the user wants `argus` typeable bare:
  `ln -s /Applications/Argus.app/Contents/Resources/argus /opt/homebrew/bin/argus`.

## Usage

```sh
argus web <url> [--workspace <path>]
```

- `<url>` — required: `http://…`, `https://…`, or `file:///absolute/path` for a
  local file. Quote it if it contains `&` or `?`. A file URL must be absolute,
  percent-encoded where needed (a space is `%20`), and name an existing file —
  not a directory. The page can load its own relative CSS/JS/images from the
  file's enclosing git checkout (else its own directory), but not from elsewhere on disk. To turn a path
  into a URL: `echo "file://$(realpath docs/overview.html)"` (add encoding if
  the path has spaces).
- `--workspace <path>` — optional and now ignored (the web column is shared
  by all worktrees); still accepted so existing invocations keep working.

## Examples

```sh
# Show the local dev server beside the terminal and agent panes
argus web http://localhost:3000

# Show a docs page (opens as another tab)
argus web "https://developer.apple.com/documentation/webkit/wkwebview"

# Preview a local HTML file (a generated report, a spec, rendered docs)
argus web file:///Users/me/work/docs/specs/overview.html
```

## Running inside Codex's sandbox

`argus` hands off to the app with `open argus://...`, which needs Launch Services.
In Codex's `workspace-write` sandbox this fails with `kLSExecutableIncorrectFormat:
No compatible executable was found`, even though the install is fine. If you see
that error, rerun the `argus ...` command outside the sandbox (request escalation).
Invoke `argus` directly, not wrapped in `/bin/zsh -lc`, so an approval rule such as
`prefix_rule(pattern=["argus", "<subcommand>"], decision="allow")` in
`~/.codex/rules/default.rules` can match it. Claude Code is not affected.
