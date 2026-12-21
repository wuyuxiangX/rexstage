<div align="center">

<img src="docs/icon.png" width="88" height="88" alt="RexStage app icon" />

# RexStage

**See everything your coding agent builds, right beside your [Rex](https://www.superlogical.com/rex) terminal.**

[中文说明](README.zh-CN.md) · [Roadmap](ROADMAP.md) · [Architecture](docs/how-it-works.svg) · [Agent CLI Guide](AGENTS.md)

</div>

<br />

<img src="docs/hero.png" alt="Rex terminal running beside RexStage.">

## Why RexStage

Coding agents produce web apps, HTML reports, Markdown specs, diagrams, screenshots, recordings, and PDFs—none of which belong inside a scrolling chat log. RexStage puts a single native preview workspace right next to your terminal in Rex:

- **One place for everything agents output** — Live dev servers, HTML reports, offline Markdown (with Mermaid & KaTeX), images, videos/audio, and PDFs—all in the same workspace beside your terminal, auto-reloading as files change.
- **Visual diff & frame-by-frame review** — When an agent updates a screenshot or UI capture, drag the split slider (`D`) or hold `B` to compare Before vs. After in place; step through recordings frame-by-frame (`,`/`.`) and grab any frame as PNG (`S`).
- **Send what you see back to your agent** — Press `Shift-Cmd-C` (or run `rexstage context --screenshot`) to copy the exact file, active Markdown section, selected text, video timecode, and screenshot straight into your agent prompt.
- **Inspect from your phone or remote Mac** — Browse every open Mac preview from iPhone, iPad, or a remote Mac over Rex's built-in Tailscale tunnel (`rexstage remote`)—no manual port forwarding, no exposed control API.
- **Never hijacks your default browser** — Local files and `localhost` open beside your terminal; normal web links keep opening in your usual browser, and `Cmd-O` hands any file to an external app anytime.

## Install

Requires macOS 14+, [Rex](https://www.superlogical.com/rex/docs/installation), and `jq` (`brew install jq`).

```sh
curl -fsSL https://raw.githubusercontent.com/wuyuxiangX/rexstage/main/install.sh | sh
```

*(Downloads the prebuilt app from GitHub Releases when available, or builds from source automatically. Update anytime with `rexstage update` (or `rexstage update --check`); uninstall with `~/.local/share/rexstage/uninstall.sh`.)*

## Quick Start

```sh
rexstage open localhost:3000                 # preview a local dev server beside your terminal
rexstage open ./README.md                    # offline Markdown + Mermaid + KaTeX
rexstage diff ./before.png ./after.png       # interactive Before/After image diff
rexstage open ./demo.mp4                     # video player with frame step & PNG capture
rexstage remote                              # open Remote Stage Hub on iPhone / remote Mac
rexstage context --screenshot                # send current preview context back to your agent
```

## Key Shortcuts

| Shortcut | Action |
| --- | --- |
| `Shift-Cmd-B` / `Shift-Cmd-O` | Open Stage pane · Pick any link/file in current terminal |
| `Shift-Cmd-C` | Copy visual context (+ screenshot) for coding agents |
| `Cmd-O` / `Shift-Cmd-I` | Open in external app · Toggle Zen Mode |
| `D` / `B` · `S` / `,` `.` · `T` | Image Diff · Video Frame PNG / Step · Markdown TOC (press `?` in viewers for more) |
| `Enter` (in remote Rex pane) | Open Remote Stage Hub on iPhone / iPad / remote Mac |

See [AGENTS.md](AGENTS.md) (`rexstage skill`) for full CLI and agent automation commands.

## More Rex Plugins

- **[rex-worktree](https://github.com/wuyuxiangX/rex-worktree)** — Native Git worktree workflow (`1 Repo = 1 Session, 1 Worktree = 1 Tab`)
- **[rex-agent-resume](https://github.com/wuyuxiangX/rex-agent-resume)** — Restore AI coding agent sessions across Rex restarts exactly as you left them

## License

MIT — see [LICENSE](LICENSE) and [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md). Originally built upon the macOS window-overlay concept from [`acoyfellow/rexweb`](https://github.com/acoyfellow/rexweb) (MIT).
