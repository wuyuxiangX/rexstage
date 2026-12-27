# RexStage Roadmap

**Vision**: One native, zero-flicker, multi-tab **AI-Native Visual Stage** beside your Rex terminal — scoped strictly per Worktree Tab, shared between human inspection, mobile remote viewing, and coding-agent automation across **Web pages, local HTML reports, Markdown documents, Images, Videos/Audio, and PDFs**.

---

## Shipped: Milestone 1 — Foundation, Rename & Core UX (`v0.4.0`)

- [x] Full rename & seamless migration (`RexWeb.app` → `RexStage.app`, `dev.wuyuxiang.rexstage`, `rexstage` CLI + `rexweb` compat alias, `~/.rexstage/`, `require("rexstage").setup{}`)
- [x] Modular Swift architecture under `Sources/` with zero-SPM fast `swiftc` builds
- [x] Decoupled `StageTarget` / `StageKind` model (`web`, `html`, `markdown`, `image`, `video`, `audio`, `pdf`) separating logical target from internal render URL
- [x] Multi-tab state persistence across `RexStage` restarts (`~/.rexstage/state.json`)
- [x] Floating layer occlusion avoidance for overlapping Rex floating layers (Lazygit, Yazi, drawers)
- [x] Adaptive background tick cadence (60Hz active / 4Hz background) + full structural event tracking
- [x] Carry-over `v0.3.0` core: single-pane multi-tab, URL deduplication, origin-locked `terminal.url_clicked` routing, zero-flicker `normal + 1` Z-order, local `.html` source routing, Rex 1.0+ & `--noproxy` support

---

## Shipped: Milestone 2 — Authenticated Media Server + Quick-Win Viewers (`v0.5.0`)

- [x] **Mount-based Local Media Server** (`GET /m/<mediaToken>/<mountId>/<relpath>`) with opaque allowlist mounts & symlink canonicalization
- [x] Background-queue chunked **`HTTP 206 Partial Content` + `Accept-Ranges: bytes`** streaming via `FileHandle`
- [x] **Atomic-rename-safe File Watcher** (`DispatchSourceFileSystemObject` on file & parent directory FDs) with direct Swift → WebView live reload
- [x] **PDF Viewer (`.pdf`)** — native Apple PDFKit rendering
- [x] **Image Viewer** — checkerboard/dark/light backdrop, cursor-anchored zoom/pan, `0`/`1`, sibling stepping (`←`/`→`), zero-flicker overwrite reload
- [x] **Video & Audio Player** — hardware 206 streaming, speed, loop, mute, frame stepping (`,`/`.`), live reload preserving timecode

---

## Shipped: Milestone 3 — Offline Markdown Viewer + Zero-Friction Entrypoints (`v0.7.0`)

- [x] **Offline Markdown Viewer (`.md`, `.mdx`, `.mmd`, `.mermaid`)** — zero CDN (`marked`, `highlight.js`, lazy `mermaid` with SVG cache & `katex`), YAML frontmatter, GitHub Alerts, scroll-anchor-preserving reload, worktree-root relative assets/links
- [x] **Smart Routing + Entrypoint Loop** — `open_mode: smart`, cursor-anchored **Open With HUD** (`Shift`/`Option` + `Cmd`-click), `Cmd-O` external handoff, CLI stdin piping (`rexstage open - --md/--html/--mermaid`), Yazi & `rex-shelf` integration

---

## Shipped: Milestone 4 — Agent Collaboration Differentiators (`v0.8.0`)

- [x] **Visual Iteration Diff (Image Before/After Compare)** — lossless in-memory previous version on overwrite (`D` / `B`) + `rexstage diff <before> <after>` CLI
- [x] **Stage → Agent Context Handoff** — `Shift+Cmd+C` & `rexstage context [-b BLOCK] [--screenshot]`, Video Frame PNG capture (`S`)
- [x] **Original Visuals & Notices** — original `docs/hero.png`, `docs/how-it-works.svg`, `THIRD_PARTY_NOTICES.md`, reproducible `scripts/vendor-md.sh`

---

## Shipped: Milestone 5 — Tactile Studio Redesign & Unified Chrome (`v0.9.0` – `v0.9.1`)

- [x] **Tactile Studio UI** across every viewer:
  - Image Viewer: concentric glass HUD, whisper meta pill, 90° rotation (`R`), native clipboard copy (`Y`), Filmstrip (`G`), elastic curved split-line Diff (Bencho MIT physics), hold-`B` blink, `?` shortcut sheet
  - Video/Audio Player: full-bleed cinema canvas, center Play/Pause badge, thickening precision scrubber with hover `MM:SS.cc #frame` tip, shutter flash (`S`), speed popover, 24-bar studio audio card
  - Markdown Studio: Click-to-Lightbox on images & Mermaid SVGs, custom `theme: 'base'` Mermaid palettes (light/dark/paper), widescreen (`>=1240px`) sticky right-rail TOC, Auto/Light/Dark/Paper themes, `~/.rexstage/custom.css`
- [x] **Unified 32px Top Chrome & Zen Mode** — merged tab strip & file bar into one single native 32px bar, frameless inactive tabs, inline `Cmd-L` edit, `Shift-Cmd-I` Zen Mode, 1pt card-border inset
- [x] **Global Single-Active Media Playback** — playing any Stage audio/video automatically pauses all other tabs/panes
- [x] **Origin Isolation & Silent Background Capture** — headless background CLI `open` calls never hijack the active Rex tab; optional `background_open: "shelf"` routes them silently into a global Inbox

---

## Shipped: Milestone 6 — Remote Stage Hub & Atomic Distribution (`v0.10.0`)

- [x] **Forwarding-Safe Read-Only Media Plane** — root-relative `/m/<mediaToken>/...` assets, `127.0.0.1` / `localhost` / Tailscale `*.ts.net` host validation, persistent read-only `~/.rexstage/media-token` surviving restarts, strictly isolated from `127.0.0.1:18802` control plane
- [x] **Remote Stage Hub (`/m/<mediaToken>/r/<shortID>`)** — mobile-first & desktop responsive web UI with slide-over drawer switching across all open Mac Stage tabs and auto-captured Inbox deliverables
- [x] **Interactive Remote Pane & `rexstage remote` CLI** — compact mobile-friendly `rexstage-pane` terminal card (`Enter`/`o`/`1-9` auto-targeting connected iOS/Tailscale Rex clients via `rex open -C`), self-`exec` auto-upgrade on install, atomic `Makefile` bundle swap, native macOS `AppIcon.icns`

---

## Planned: Milestone 7 — Rex 1.1.0 Native Lua Block & Ecosystem Integration (`v0.11+`)

- [ ] **Native Lua Block (`rex.block_type` + `rex.tui`)** — Replace shell-backed `rexstage-pane` with a first-class Lua block once Rex Server 1.1.0 stabilizes (`self.state` auto-persistence, rebindable `keys`, ~33 KB idle memory, live `rex config reload` without dropping open Stage panes)
- [ ] **Drag-and-Drop + Official `open.handlers` Integration** — Accept files dragged directly from Finder or Rex's built-in `com.superlogical.fs.browser`, and register RexStage as the `open.handlers` target for `.md`, `.html`, `.pdf`, and media files (complementing Rex 1.1.0's built-in `com.superlogical.viewer.file` for quick text/Hex/CSV/JSON peeks)
- [ ] Optional Kitty-graphics inline thumbnail inside the remote Stage block for instant glance on iPhone/iPad Rex before opening full interactive Remote Hub
- [ ] One-click port-forward handoff from Remote Stage Hub to Mac `localhost` dev servers
- [ ] Built-in standalone Inbox (usable without external shelf scripts) & optional Homebrew tap
- [ ] Optional Standalone Dock/Overlay Mode for non-Rex terminals (Ghostty, iTerm2, etc.)
