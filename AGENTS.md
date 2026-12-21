# RexStage (`rexstage` CLI) for coding agents

RexStage gives each Rex tab a native, zero-flicker, multi-tab WebKit Stage pane
for **Web pages, local HTML reports, offline Markdown (Mermaid/KaTeX/highlight),
Images (with Before/After Diff), Videos/Audio (HTTP 206), PDFs, and Remote
Stage Hub viewing on iPhone/iPad/remote Macs**. Print this guide at any time
with `rexstage skill`. A `rexweb` compatibility symlink is also installed.

## Install

Requirements: macOS 14 or later, Rex with a working `rex` command, and `jq`
(plus Xcode command line tools only if building from source).

```sh
curl -fsSL https://raw.githubusercontent.com/wuyuxiangX/rexstage/main/install.sh | sh
```

The script asks no questions, downloads a prebuilt macOS release (or builds
from source automatically), migrates any legacy `~/.rexweb` config safely, and
ends with `rexstage doctor`.

## Check it

```sh
rexstage doctor        # one line per check; exits 1 if any check fails
rexstage update        # update to latest release (--check to inspect)
```

## Use it

`rexstage open <TARGET>` automatically reuses the stage pane belonging to your
current Rex tab (opening a new tab, or focusing an existing tab if the same
URL/file is already open). Relative local paths are automatically resolved. Pass
`--new-pane` if you explicitly need a second side-by-side stage pane.

Always keep the ID that `open` prints and pass it with `-b`. Without `-b`,
commands act on the most recently used stage pane, which may belong to another
tab or session.

```sh
id=$(rexstage open --focus=false localhost:3000) || echo "load failed: see stderr"
rexstage open --focus=false ./report.html   # adds/focuses a tab in the same pane
rexstage open --focus=false ./ROADMAP.md    # offline Markdown + Mermaid + KaTeX
rexstage diff ./before.png ./after.png      # interactive Before/After split diff
rexstage remote [-b "$id"] [--url-only]     # open Remote Stage Hub on iPhone / remote Mac
rexstage context -b "$id" --screenshot      # structured Stage context for agents
rexstage tabs -b "$id"                      # list tabs inside the pane
rexstage tabs select 1 -b "$id"             # switch active tab (1-based)
rexstage snapshot -b "$id"                  # numbered controls, then the page text
rexstage click -b "$id" e3                  # refs last until the next snapshot
rexstage type -b "$id" --submit e1 'hello'
rexstage wait -b "$id" --text 'Saved'
rexstage eval -b "$id" 'document.title'     # prints JSON
rexstage screenshot -b "$id" /tmp/page.png
rexstage mode [smart|stage|ask|external]    # view or change default Cmd+Click routing mode
rexstage close -b "$id"
```

- `open` prints the block ID, then waits for the target. If it fails to load, it
  still prints the ID, writes `Error: ...` to stderr, and exits 1.
- `open` accepts `http`/`https` URLs, bare ports (`3000`), `file://` URLs,
  relative or absolute local file paths (`.html`, `.md`/`.mdx`/`.mmd`,
  `.png`/`.jpg`/`.webp`/`.gif`/`.svg`, `.mp4`/`.mov`/`.webm`/`.mp3`/`.m4a`/`.wav`,
  `.pdf`), and stdin piping (`rexstage open - --md` / `--html` / `--mermaid`).
  Local files automatically open in their native Stage viewer with live reload watching.
- `remote` opens the mobile-first Remote Stage Hub on any connected remote
  iOS/Tailscale Rex client (using Rex's built-in localhost port forwarding over
  Tailscale). Remote clients require Remote Control enabled in Rex Settings.
- `snapshot`, `eval`, and `screenshot` work even when the pane is on an
  inactive tab or temporarily occluded by a Rex floating layer. `click`, `type`,
  and `press` require the pane to be visible.
- `info --json` prints `{id, session, window_id, kind, target, url, title, loading, visible, occluded, watching, error, tab_count, active_tab, tabs}`.
- Errors go to stderr as `Error: ...`, with exit status 1.

## Needs a person

These commands open a macOS dialog. Don't run them unattended:

- `rexstage links on` / `links off` (default browser confirmation)
- `rexstage html-links on` / `html-links off` (default `.html` handler)
- `rexstage route <group> on|off` (per-type file handler registration)
- `rexstage cookies import` (Keychain prompt for "Chrome Safe Storage")

## When something breaks

1. Run `rexstage doctor` and fix what it reports.
2. Restart RexStage: `pkill -x RexStage`. Panes reconnect within 2 seconds and
   restore all open tabs from `~/.rexstage/state.json`.
3. Read what the pane itself says: `rex capture -b "$id"`.
4. Force reinstall or rebuild from source: `rexstage update --force` (or `rexstage update --from-source`).

## How it talks

RexStage listens on `127.0.0.1:18802`.
- **Control plane**: POST requests with JSON and an `x-rexstage-token` header
  (legacy `x-rexweb-token` also accepted) holding `~/.rexstage/token` (`0600`),
  strictly limited to `127.0.0.1` / `localhost`.
- **Media / Remote plane**: Read-only GET requests under `/m/<mediaToken>/...`
  using a separate token stored in `~/.rexstage/media-token` (`0600`) that
  never grants control-plane access.
