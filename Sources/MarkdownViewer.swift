import Foundation

enum MarkdownViewer {
  private static let darkThemeVars = """
    --bg: #0f1117;
    --fg: #e6edf3;
    --muted: #8b949e;
    --border: #2b313c;
    --subtle: #161b22;
    --code-bg: #161b22;
    --accent: #58a6ff;
    --quote-border: #3b434f;
    --toc-bg: rgba(20, 24, 32, 0.86);
    --dock-hover: rgba(255, 255, 255, 0.09);
    --shadow: rgba(0, 0, 0, 0.42);
    --hl-kw: #ff7b72; --hl-str: #a5d6ff; --hl-num: #79c0ff; --hl-com: #8b949e;
    --hl-fn: #d2a8ff; --hl-type: #ffa657; --hl-attr: #7ee787; --hl-add: #7ee787; --hl-del: #ffa198;
    --note: #58a6ff; --tip: #3fb950; --important: #a371f7; --warning: #d29922; --caution: #f85149;
  """

  static func html(
    filename: String,
    filePath: String,
    fileDirPath: String,
    rawURL: String,
    baseHref: String,
    vendorBase: String,
    isPureMermaid: Bool
  ) -> String {
    let cfg = ViewerHTML.jsJSON([
      "name": filename,
      "filePath": filePath,
      "fileDirPath": fileDirPath,
      "rawUrl": rawURL,
      "vendorBase": vendorBase,
      "isPureMermaid": isPureMermaid,
    ])
    let title = ViewerHTML.htmlEscape(filename)
    let safeBase = ViewerHTML.htmlEscape(baseHref)
    let safeVendor = ViewerHTML.htmlEscape(vendorBase)
    let customCSS = Config.customCSS()

    return """
    <!doctype html>
    <html lang="en">
    <head>
      <meta charset="utf-8" />
      <meta name="viewport" content="width=device-width,initial-scale=1" />
      <base href="\(safeBase)" />
      <title>\(title)</title>
      <style>
        :root {
          --bg: #ffffff;
          --fg: #1f2328;
          --muted: #656d76;
          --border: #d0d7de;
          --subtle: #f6f8fa;
          --code-bg: #f6f8fa;
          --accent: #0969da;
          --quote-border: #d0d7de;
          --toc-bg: rgba(255, 255, 255, 0.86);
          --dock-hover: rgba(15, 23, 42, 0.07);
          --shadow: rgba(15, 23, 42, 0.12);
          --hl-kw: #cf222e; --hl-str: #0a3069; --hl-num: #0550ae; --hl-com: #6e7781;
          --hl-fn: #8250df; --hl-type: #953800; --hl-attr: #116329; --hl-add: #116329; --hl-del: #82071e;
          --note: #0969da; --tip: #1a7f37; --important: #8250df; --warning: #9a6700; --caution: #cf222e;
          --md-font-size: 15px;
          --md-max-width: 820px;
          --ease: cubic-bezier(0.22, 1, 0.36, 1);
        }
        @media (prefers-color-scheme: dark) {
          :root:not([data-theme="light"]):not([data-theme="paper"]) {
            \(darkThemeVars)
          }
        }
        :root[data-theme="dark"] {
          \(darkThemeVars)
        }
        :root[data-theme="paper"] {
          --bg: #faf6ee;
          --fg: #2c2620;
          --muted: #786d5f;
          --border: #e5dccb;
          --subtle: #f3ede0;
          --code-bg: #f2ebdc;
          --accent: #a65222;
          --quote-border: #d8ccb8;
          --toc-bg: rgba(250, 246, 238, 0.90);
          --dock-hover: rgba(44, 38, 32, 0.07);
          --shadow: rgba(44, 38, 32, 0.12);
          --hl-kw: #b5342b; --hl-str: #285943; --hl-num: #8a4b08; --hl-com: #8c8273;
          --hl-fn: #6c3fa0; --hl-type: #9a5216; --hl-attr: #2f6b3c; --hl-add: #2f6b3c; --hl-del: #a82727;
          --note: #2c6496; --tip: #2d7344; --important: #73449e; --warning: #9a6412; --caution: #b83227;
        }
        * { box-sizing: border-box; }
        html, body { margin: 0; padding: 0; background: var(--bg); color: var(--fg); transition: background-color 180ms ease, color 180ms ease; }
        body {
          font-family: -apple-system, BlinkMacSystemFont, "SF Pro Text", "PingFang SC", "Helvetica Neue", sans-serif;
          font-size: var(--md-font-size); line-height: 1.72;
          -webkit-font-smoothing: antialiased;
        }
        #rex-page {
          max-width: var(--md-max-width);
          margin: 0 auto;
          padding: 36px 32px 84px;
          transition: max-width 220ms var(--ease);
        }
        @media (max-width: 720px) {
          #rex-page { padding: 48px 22px 76px; }
        }
        #rex-frontmatter {
          display: none;
          margin-bottom: 10px;
          padding: 0;
          font-size: 11.5px;
          color: var(--muted);
        }
        #rex-frontmatter.show { display: flex; flex-wrap: wrap; align-items: center; gap: 6px 12px; }
        .fm-item {
          display: inline-flex; gap: 4px; align-items: baseline;
          padding: 2px 8px; border-radius: 999px;
          background: color-mix(in srgb, var(--subtle) 85%, transparent);
          border: 1px solid color-mix(in srgb, var(--border) 60%, transparent);
        }
        .fm-k { font-weight: 500; color: var(--muted); }
        .fm-v { font-weight: 500; color: var(--fg); }

        #rex-content > :first-child { margin-top: 0; }
        h1, h2, h3, h4, h5, h6 {
          margin-top: 1.55em; margin-bottom: 0.6em;
          font-weight: 650; line-height: 1.3; letter-spacing: -0.01em;
          scroll-margin-top: 18px;
        }
        h1 { font-size: 1.9em; padding-bottom: 0.3em; border-bottom: 1px solid var(--border); }
        h2 { font-size: 1.42em; padding-bottom: 0.25em; border-bottom: 1px solid var(--border); }
        h3 { font-size: 1.18em; }
        h4 { font-size: 1.02em; }
        p { margin: 0 0 1em; }
        a { color: var(--accent); text-decoration: none; }
        a:hover { text-decoration: underline; }
        hr { border: none; border-top: 1px solid var(--border); margin: 1.8em 0; }
        img {
          max-width: 100%; height: auto; border-radius: 8px;
          border: 1px solid var(--border); background: var(--subtle);
          cursor: zoom-in; transition: transform 180ms var(--ease), box-shadow 180ms ease;
        }
        img[width] { border: none; background: transparent; border-radius: 0; }
        img:hover { box-shadow: 0 6px 22px var(--shadow); }
        img[width]:hover { box-shadow: none; }
        ul, ol { padding-left: 1.6em; margin: 0 0 1em; }
        li { margin: 0.25em 0; }
        li > p { margin: 0.25em 0; }
        input[type="checkbox"] { margin-right: 6px; accent-color: var(--accent); transform: translateY(1px); }

        blockquote {
          margin: 0 0 1em; padding: 0.3em 1em;
          color: var(--muted); border-left: 3.5px solid var(--quote-border);
        }
        blockquote > :last-child { margin-bottom: 0; }

        .md-alert {
          margin: 1em 0; padding: 11px 15px; border-radius: 8px;
          background: var(--subtle); border: 1px solid var(--border);
          border-left: 4px solid var(--alert-color);
        }
        .md-alert-title {
          font-size: 12.5px; font-weight: 700; letter-spacing: 0.02em;
          color: var(--alert-color); margin-bottom: 4px;
        }
        .md-alert p:last-child { margin-bottom: 0; }
        .md-alert-note { --alert-color: var(--note); }
        .md-alert-tip { --alert-color: var(--tip); }
        .md-alert-important { --alert-color: var(--important); }
        .md-alert-warning { --alert-color: var(--warning); }
        .md-alert-caution { --alert-color: var(--caution); }

        code {
          font-family: ui-monospace, "SF Mono", SFMono-Regular, Menlo, Consolas, monospace;
          font-size: 0.87em;
          padding: 0.16em 0.38em;
          border-radius: 5px;
          background: var(--code-bg);
        }
        .code-wrap {
          position: relative; margin: 0 0 1.1em;
          border-radius: 10px; border: 1px solid var(--border);
          background: var(--code-bg); overflow: hidden;
        }
        .code-head {
          display: flex; align-items: center; justify-content: space-between;
          padding: 5px 10px 5px 13px;
          border-bottom: 1px solid var(--border);
          font-size: 11px; color: var(--muted);
          font-family: ui-monospace, "SF Mono", Menlo, monospace;
        }
        .copy-btn {
          border: none; background: transparent; color: var(--muted);
          height: 22px; padding: 0 6px; border-radius: 5px; cursor: pointer;
          display: inline-flex; align-items: center; gap: 4px; font-size: 11px;
          transition: background-color 140ms ease, color 140ms ease;
        }
        .copy-btn:hover { background: var(--dock-hover); color: var(--fg); }
        .copy-btn.copied { color: var(--tip); }
        .copy-btn svg { width: 13px; height: 13px; }
        .copy-btn .chk { stroke-dasharray: 20; stroke-dashoffset: 20; opacity: 0; transition: stroke-dashoffset 220ms var(--ease), opacity 140ms ease; }
        .copy-btn .pages { transition: opacity 140ms ease; }
        .copy-btn.copied .pages { opacity: 0; }
        .copy-btn.copied .chk { opacity: 1; stroke-dashoffset: 0; }
        .code-wrap pre {
          margin: 0; padding: 12px 14px; overflow-x: auto; line-height: 1.55;
        }
        .code-wrap pre code { padding: 0; background: transparent; font-size: 12.8px; }

        /* Highlight.js adaptive tokens */
        .hljs-keyword, .hljs-selector-tag, .hljs-subst, .hljs-meta { color: var(--hl-kw); }
        .hljs-string, .hljs-regexp, .hljs-template-variable { color: var(--hl-str); }
        .hljs-number, .hljs-literal, .hljs-variable, .hljs-symbol { color: var(--hl-num); }
        .hljs-comment, .hljs-quote { color: var(--hl-com); font-style: italic; }
        .hljs-title, .hljs-section, .hljs-title.function_ { color: var(--hl-fn); }
        .hljs-type, .hljs-class .hljs-title, .hljs-built_in { color: var(--hl-type); }
        .hljs-attr, .hljs-attribute, .hljs-name, .hljs-tag { color: var(--hl-attr); }
        .hljs-addition { color: var(--hl-add); }
        .hljs-deletion { color: var(--hl-del); }

        .table-wrap { overflow-x: auto; margin: 0 0 1.1em; }
        table { border-collapse: collapse; width: 100%; font-size: 13.8px; }
        th, td { border: 1px solid var(--border); padding: 7px 11px; text-align: left; }
        th { background: var(--subtle); font-weight: 600; }
        tr:nth-child(even) td { background: color-mix(in srgb, var(--subtle) 45%, transparent); }

        .mermaid-box {
          margin: 1.15em 0; padding: 20px 18px; border-radius: 12px;
          background: color-mix(in srgb, var(--subtle) 78%, var(--bg));
          border: 1px solid color-mix(in srgb, var(--border) 82%, transparent);
          overflow-x: auto; text-align: center; cursor: zoom-in;
          transition: border-color 160ms ease, box-shadow 160ms ease;
        }
        .mermaid-box:hover { border-color: color-mix(in srgb, var(--accent) 45%, var(--border)); box-shadow: 0 6px 20px var(--shadow); }
        .mermaid-box svg { max-width: 100%; height: auto; }
        .mermaid-box svg .node rect { rx: 8px; ry: 8px; }
        .mermaid-box svg .edgeLabel { font-size: 11.5px; }
        .mermaid-err {
          text-align: left; color: var(--caution); font-family: ui-monospace, Menlo, monospace;
          font-size: 12px; white-space: pre-wrap;
        }
        .math-display { overflow-x: auto; padding: 8px 0; text-align: center; }

        /* Floating Concentric Reading Micro-Dock, TOC Drawer & Widescreen Ambient TOC Rail */
        #rex-md-dock {
          position: fixed; top: 10px; right: 14px; z-index: 30;
          display: inline-flex; align-items: center; gap: 2px;
          padding: 3px; border-radius: 12px;
          background: var(--toc-bg); border: 1px solid color-mix(in srgb, var(--border) 75%, transparent);
          -webkit-backdrop-filter: blur(18px) saturate(160%); backdrop-filter: blur(18px) saturate(160%);
          box-shadow: 0 4px 16px var(--shadow);
          opacity: 0.42; transition: opacity 180ms ease;
        }
        #rex-md-dock:hover, #rex-md-dock.pinned { opacity: 1; }
        @media (hover: none), (pointer: coarse) {
          #rex-md-dock { opacity: 0.92; }
        }
        .dock-sep { width: 1px; height: 14px; background: var(--border); margin: 0 2px; }
        .dock-btn {
          border: none; background: transparent; color: var(--muted);
          height: 25px; min-width: 25px; padding: 0 6px; border-radius: 9px;
          cursor: pointer; display: inline-flex; align-items: center; justify-content: center; gap: 4px;
          font-size: 11px; font-weight: 600; font-family: inherit;
          transition: background-color 140ms ease, color 140ms ease;
        }
        .dock-btn:hover { background: var(--dock-hover); color: var(--fg); }
        .dock-btn.active { background: color-mix(in srgb, var(--accent) 16%, transparent); color: var(--accent); }
        .dock-btn svg { width: 13.5px; height: 13.5px; }
        #rex-toc-toggle { display: none; }
        #rex-toc-toggle.show { display: inline-flex; }
        #rex-toc-sep { display: none; }
        #rex-toc-sep.show { display: inline-block; }

        /* Widescreen sticky ambient outline (sits cleanly in right margin whitespace) */
        #rex-toc-rail {
          display: none;
          position: fixed; top: 58px;
          right: max(18px, calc((100vw - 820px) / 2 - 228px));
          width: 196px; max-height: calc(100vh - 96px);
          overflow-y: auto; scrollbar-width: none; z-index: 10;
        }
        #rex-toc-rail::-webkit-scrollbar { display: none; }
        @media (min-width: 1240px) {
          body.has-toc:not(.wide-mode) #rex-toc-rail { display: block; }
          body.has-toc:not(.wide-mode) #rex-toc-toggle,
          body.has-toc:not(.wide-mode) #rex-toc-sep { display: none; }
        }
        .rail-hdr {
          font-size: 10px; font-weight: 700; color: var(--muted);
          text-transform: uppercase; letter-spacing: 0.08em;
          padding: 0 0 8px 11px; opacity: 0.72;
        }
        .rail-list { border-left: 1px solid color-mix(in srgb, var(--border) 75%, transparent); }
        .rail-link {
          display: block; padding: 3.5px 6px 3.5px 11px; margin-left: -1px;
          border-left: 1.5px solid transparent;
          font-size: 12px; line-height: 1.4; color: var(--muted); text-decoration: none;
          white-space: nowrap; overflow: hidden; text-overflow: ellipsis;
          transition: color 140ms ease, border-color 140ms ease;
        }
        .rail-link:hover { color: var(--fg); text-decoration: none; }
        .rail-link.active { color: var(--accent); border-left-color: var(--accent); font-weight: 500; }
        .rail-l2 { padding-left: 11px; }
        .rail-l3 { padding-left: 20px; font-size: 11.5px; opacity: 0.88; }

        #rex-toc-drawer {
          position: fixed; top: 46px; right: 12px; bottom: 14px; width: 252px; z-index: 29;
          background: var(--toc-bg); border: 1px solid var(--border); border-radius: 14px;
          -webkit-backdrop-filter: blur(20px) saturate(160%); backdrop-filter: blur(20px) saturate(160%);
          box-shadow: 0 12px 32px var(--shadow);
          padding: 10px 10px; overflow-y: auto;
          display: none;
        }
        #rex-toc-drawer.open { display: block; }
        .toc-hdr { font-size: 10.5px; font-weight: 700; color: var(--muted); text-transform: uppercase; letter-spacing: 0.06em; padding: 2px 6px 6px; }
        .toc-link {
          display: block; padding: 4px 8px; border-radius: 7px;
          font-size: 12.5px; color: var(--muted); text-decoration: none;
          white-space: nowrap; overflow: hidden; text-overflow: ellipsis;
        }
        .toc-link:hover { background: var(--dock-hover); color: var(--fg); text-decoration: none; }
        .toc-link.active { background: color-mix(in srgb, var(--accent) 14%, transparent); color: var(--accent); font-weight: 600; }
        .toc-l2 { padding-left: 16px; }
        .toc-l3 { padding-left: 26px; font-size: 12px; }

        /* Image & Mermaid Click-to-Lightbox (Zoom + Pan) */
        .mermaid-box { cursor: zoom-in; }
        article img:not([width]) { cursor: zoom-in; }
        #rex-lightbox {
          position: fixed; inset: 0; z-index: 60;
          background: rgba(8, 10, 15, 0.86);
          -webkit-backdrop-filter: blur(18px); backdrop-filter: blur(18px);
          overflow: hidden; touch-action: none; user-select: none; -webkit-user-select: none;
          opacity: 0; pointer-events: none; transition: opacity 180ms var(--ease);
        }
        #rex-lightbox.open { opacity: 1; pointer-events: auto; }
        #rex-lb-canvas {
          position: absolute; inset: 0; overflow: hidden; cursor: grab;
        }
        #rex-lb-canvas.dragging { cursor: grabbing; }
        #rex-lb-stage {
          position: absolute; top: 0; left: 0;
          transform-origin: 0 0;
          border-radius: 12px; box-shadow: 0 24px 72px rgba(0, 0, 0, 0.55);
          background: var(--bg); padding: 18px;
          pointer-events: none;
        }
        #rex-lb-stage.is-img { padding: 8px; }
        #rex-lb-stage img, #rex-lb-stage svg {
          display: block; max-width: none !important; max-height: none !important;
          border: none; -webkit-user-drag: none;
        }
        #rex-lb-close {
          position: fixed; top: 14px; right: 16px; z-index: 62;
          width: 34px; height: 34px; border-radius: 50%;
          border: 1px solid rgba(255,255,255,0.18); background: rgba(20,24,32,0.78); color: #fff;
          -webkit-backdrop-filter: blur(16px); backdrop-filter: blur(16px);
          cursor: pointer; display: grid; place-items: center; font-size: 18px; line-height: 1;
          transition: background-color 140ms ease, transform 140ms ease;
        }
        #rex-lb-close:hover { background: rgba(38,44,58,0.92); transform: scale(1.06); }
        #rex-lb-hud {
          position: fixed; left: 50%; bottom: 18px; transform: translateX(-50%); z-index: 62;
          display: inline-flex; align-items: center; gap: 2px;
          padding: 4px; border-radius: 14px;
          background: rgba(22, 25, 34, 0.84); border: 1px solid rgba(255, 255, 255, 0.14);
          box-shadow: 0 12px 34px rgba(0, 0, 0, 0.45);
          -webkit-backdrop-filter: blur(20px) saturate(160%); backdrop-filter: blur(20px) saturate(160%);
          color: #eef1f7;
        }
        .lb-btn {
          border: none; background: transparent; color: inherit;
          height: 30px; min-width: 30px; padding: 0 8px; border-radius: 10px;
          display: inline-flex; align-items: center; justify-content: center;
          font-size: 12px; font-weight: 550; font-family: inherit; cursor: pointer;
          transition: background-color 130ms ease, transform 120ms ease;
        }
        .lb-btn:hover { background: rgba(255, 255, 255, 0.12); }
        .lb-btn:active { transform: scale(0.94); }
        #rex-lb-pct {
          min-width: 52px; font-family: ui-monospace, "SF Mono", Menlo, monospace;
          font-size: 11.5px; font-variant-numeric: tabular-nums;
        }
        .lb-sep { width: 1px; height: 16px; background: rgba(255, 255, 255, 0.14); margin: 0 2px; }

        #rex-toast {
          position: fixed; bottom: 14px; right: 16px; z-index: 40;
          padding: 5px 12px; border-radius: 999px;
          background: var(--toc-bg); border: 1px solid var(--border);
          -webkit-backdrop-filter: blur(16px); backdrop-filter: blur(16px);
          box-shadow: 0 6px 20px var(--shadow);
          color: var(--fg); font-size: 11.5px; font-weight: 600;
          opacity: 0; transform: translateY(4px); transition: opacity 0.2s, transform 0.2s;
          pointer-events: none;
        }
        #rex-toast.show { opacity: 1; transform: translateY(0); }
      </style>
      <style id="rexstage-custom">\(customCSS)</style>
      <script src="\(safeVendor)/marked.min.js"></script>
      <script src="\(safeVendor)/highlight.min.js"></script>
    </head>
    <body>
      <div id="rex-md-dock" role="toolbar" aria-label="Reading controls">
        <button class="dock-btn" id="rex-toc-toggle" title="Toggle Outline (T)">
          <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.9" stroke-linecap="round"><path d="M4 6h16M4 12h11M4 18h14"/></svg>
        </button>
        <span class="dock-sep" id="rex-toc-sep"></span>
        <button class="dock-btn" id="rex-font-dec" title="Smaller text">A-</button>
        <button class="dock-btn" id="rex-font-inc" title="Larger text">A+</button>
        <span class="dock-sep"></span>
        <button class="dock-btn" id="rex-width-btn" title="Toggle wide / editorial width">
          <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.9" stroke-linecap="round" stroke-linejoin="round"><path d="M4 6v12M20 6v12M8 12h8M11 9l-3 3 3 3M13 9l3 3-3 3"/></svg>
        </button>
        <button class="dock-btn" id="rex-theme-btn" title="Cycle theme: Auto / Light / Dark / Paper">
          <svg id="rex-theme-ico" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.9" stroke-linecap="round" stroke-linejoin="round"></svg>
        </button>
      </div>
      <nav id="rex-toc-drawer"></nav>
      <aside id="rex-toc-rail" aria-label="On this page"></aside>
      <div id="rex-lightbox" role="dialog" aria-label="Media preview">
        <button id="rex-lb-close" aria-label="Close" title="Close (Esc)">×</button>
        <div id="rex-lb-canvas">
          <div id="rex-lb-stage"></div>
        </div>
        <div id="rex-lb-hud" role="toolbar" aria-label="Zoom controls">
          <button class="lb-btn" id="rex-lb-out" title="Zoom out (-)">−</button>
          <button class="lb-btn" id="rex-lb-pct" title="Toggle Fit / 100% (Space)">100%</button>
          <button class="lb-btn" id="rex-lb-in" title="Zoom in (+)">+</button>
          <span class="lb-sep"></span>
          <button class="lb-btn" id="rex-lb-fit" title="Fit to window (0)">Fit</button>
          <button class="lb-btn" id="rex-lb-actual" title="Actual size 1:1 (1)">1:1</button>
        </div>
      </div>
      <main id="rex-page">
        <div id="rex-frontmatter"></div>
        <article id="rex-content"></article>
      </main>
      <div id="rex-toast">Live Updated</div>

      <script>
        const CFG = \(cfg);
        const contentEl = document.getElementById('rex-content');
        const fmEl = document.getElementById('rex-frontmatter');
        const mdDock = document.getElementById('rex-md-dock');
        const tocToggle = document.getElementById('rex-toc-toggle');
        const tocSep = document.getElementById('rex-toc-sep');
        const tocDrawer = document.getElementById('rex-toc-drawer');
        const tocRail = document.getElementById('rex-toc-rail');
        const lightbox = document.getElementById('rex-lightbox');
        const lbCanvas = document.getElementById('rex-lb-canvas');
        const lbStage = document.getElementById('rex-lb-stage');
        const lbPct = document.getElementById('rex-lb-pct');
        const toastEl = document.getElementById('rex-toast');

        const mermaidCache = new Map();
        const MAX_MERMAID_CACHE = 64;
        let mermaidLoader = null;
        let katexLoader = null;
        let lastMarkdown = '';
        let renderSeq = 0;
        let loadSeq = 0;
        let lastReloadTs = 0;
        let toastTimer = null;
        let lbClearTimer = null;
        let tocRaf = 0;
        const darkQuery = window.matchMedia('(prefers-color-scheme: dark)');

        // Persistent reading preferences (fontSize, wide, theme)
        const THEMES = ['auto', 'light', 'dark', 'paper'];
        const THEME_ICONS = {
          auto: '<circle cx="12" cy="12" r="9"/><path d="M12 3v18a9 9 0 0 0 0-18z" fill="currentColor"/>',
          light: '<circle cx="12" cy="12" r="4"/><path d="M12 2v2M12 20v2M4.9 4.9l1.4 1.4M17.7 17.7l1.4 1.4M2 12h2M20 12h2M6.3 17.7l-1.4 1.4M19.1 4.9l-1.4 1.4"/>',
          dark: '<path d="M21 12.8A9 9 0 1 1 11.2 3a7 7 0 0 0 9.8 9.8z"/>',
          paper: '<path d="M4 19.5v-15A2.5 2.5 0 0 1 6.5 2H19a1 1 0 0 1 1 1v18a1 1 0 0 1-1 1H6.5a2.5 2.5 0 0 1 0-5H20"/>',
        };
        let prefs = { fontSize: 15, wide: false, theme: 'auto' };
        try { Object.assign(prefs, JSON.parse(localStorage.getItem('rexstage.md.prefs') || '{}')); } catch {}

        function savePrefs() {
          try { localStorage.setItem('rexstage.md.prefs', JSON.stringify(prefs)); } catch {}
        }

        function effectiveTheme() {
          if (prefs.theme === 'dark' || prefs.theme === 'light' || prefs.theme === 'paper') return prefs.theme;
          return darkQuery.matches ? 'dark' : 'light';
        }

        function safeDecode(s) {
          try { return decodeURIComponent(s); } catch { return s; }
        }

        function mermaidThemeConfig(mode) {
          const font = '-apple-system, BlinkMacSystemFont, "SF Pro Text", "PingFang SC", sans-serif';
          const vars = mode === 'dark' ? {
            fontFamily: font, fontSize: '13px',
            background: 'transparent',
            primaryColor: '#191f2b', primaryBorderColor: '#3b4860', primaryTextColor: '#e6edf3',
            secondaryColor: '#141923', secondaryBorderColor: '#303b4f', secondaryTextColor: '#cbd5e1',
            tertiaryColor: '#1f2736', tertiaryBorderColor: '#3b4860', tertiaryTextColor: '#e6edf3',
            lineColor: '#7c8ba6', textColor: '#cbd5e1',
            edgeLabelBackground: '#161b22', clusterBkg: '#111620', clusterBorder: '#2a3346',
            nodeBorder: '#3b4860', mainBkg: '#191f2b',
          } : mode === 'paper' ? {
            fontFamily: font, fontSize: '13px',
            background: 'transparent',
            primaryColor: '#fffdf8', primaryBorderColor: '#d4c6ae', primaryTextColor: '#2c2620',
            secondaryColor: '#f5efe2', secondaryBorderColor: '#d4c6ae', secondaryTextColor: '#4a4035',
            tertiaryColor: '#efe7d6', tertiaryBorderColor: '#cbbba0', tertiaryTextColor: '#2c2620',
            lineColor: '#8c7d68', textColor: '#4a4035',
            edgeLabelBackground: '#faf6ee', clusterBkg: '#f5efe2', clusterBorder: '#d8ccb8',
            nodeBorder: '#d4c6ae', mainBkg: '#fffdf8',
          } : {
            fontFamily: font, fontSize: '13px',
            background: 'transparent',
            primaryColor: '#ffffff', primaryBorderColor: '#cbd5e1', primaryTextColor: '#0f172a',
            secondaryColor: '#f8fafc', secondaryBorderColor: '#cbd5e1', secondaryTextColor: '#334155',
            tertiaryColor: '#f1f5f9', tertiaryBorderColor: '#94a3b8', tertiaryTextColor: '#0f172a',
            lineColor: '#64748b', textColor: '#334155',
            edgeLabelBackground: '#f8fafc', clusterBkg: '#f8fafc', clusterBorder: '#cbd5e1',
            nodeBorder: '#cbd5e1', mainBkg: '#ffffff',
          };
          return {
            startOnLoad: false,
            securityLevel: 'strict',
            suppressErrorRendering: true,
            theme: 'base',
            themeVariables: vars,
            flowchart: { curve: 'basis', padding: 14, nodeSpacing: 34, rankSpacing: 46 },
          };
        }

        function applyPrefs(rerenderMermaid = false) {
          document.documentElement.style.setProperty('--md-font-size', prefs.fontSize + 'px');
          document.documentElement.style.setProperty('--md-max-width', prefs.wide ? '1140px' : '820px');
          document.body.classList.toggle('wide-mode', prefs.wide);
          if (prefs.theme === 'auto') document.documentElement.removeAttribute('data-theme');
          else document.documentElement.setAttribute('data-theme', prefs.theme);
          document.getElementById('rex-width-btn').classList.toggle('active', prefs.wide);
          document.getElementById('rex-theme-ico').innerHTML = THEME_ICONS[prefs.theme] || THEME_ICONS.auto;
          if (rerenderMermaid && lastMarkdown) renderMarkdown(lastMarkdown, true);
        }
        applyPrefs(false);

        function loadScript(src) {
          return new Promise((resolve, reject) => {
            const s = document.createElement('script');
            s.src = src;
            s.onload = () => resolve();
            s.onerror = () => { s.remove(); reject(new Error('Failed to load ' + src)); };
            document.head.appendChild(s);
          });
        }

        function ensureMermaid() {
          if (window.mermaid) return Promise.resolve(window.mermaid);
          if (!mermaidLoader) {
            mermaidLoader = loadScript(CFG.vendorBase + '/mermaid.min.js')
              .then(() => {
                window.mermaid.initialize(mermaidThemeConfig(effectiveTheme()));
                return window.mermaid;
              })
              .catch(err => { mermaidLoader = null; throw err; });
          }
          return mermaidLoader;
        }

        function ensureKaTeX() {
          if (window.katex) return Promise.resolve(window.katex);
          if (!katexLoader) {
            let link = document.querySelector('link[data-rex-katex]');
            if (!link) {
              link = document.createElement('link');
              link.rel = 'stylesheet';
              link.dataset.rexKatex = '1';
              link.href = CFG.vendorBase + '/katex.min.css';
              document.head.appendChild(link);
            }
            katexLoader = loadScript(CFG.vendorBase + '/katex.min.js')
              .then(() => window.katex)
              .catch(err => { katexLoader = null; throw err; });
          }
          return katexLoader;
        }

        // Strict DOM sanitizer using inert DOMParser so untrusted Markdown HTML cannot execute scripts or handlers.
        const BLOCKED_TAGS = new Set([
          'script', 'iframe', 'object', 'embed', 'style', 'link', 'meta', 'base',
          'form', 'template', 'portal', 'frame', 'frameset', 'applet', 'svg', 'math',
        ]);
        function isSafeUrl(raw, allowDataImage) {
          const norm = String(raw || '').replace(/[\\u0000-\\u0020]+/g, '');
          if (!norm) return true;
          if (/^(javascript|vbscript):/i.test(norm)) return false;
          if (/^data:/i.test(norm)) {
            return Boolean(allowDataImage && /^data:image\\/(png|jpe?g|gif|webp|avif);base64,/i.test(norm));
          }
          return true;
        }
        function sanitizeHTML(html) {
          const doc = new DOMParser().parseFromString(html, 'text/html');
          const walk = (parent) => {
            for (const node of Array.from(parent.childNodes)) {
              if (node.nodeType === Node.COMMENT_NODE) { node.remove(); continue; }
              if (node.nodeType !== Node.ELEMENT_NODE) continue;
              const tag = node.tagName.toLowerCase();
              if (BLOCKED_TAGS.has(tag)) { node.remove(); continue; }
              if (tag === 'input') {
                if ((node.getAttribute('type') || '').toLowerCase() !== 'checkbox') { node.remove(); continue; }
                node.setAttribute('disabled', '');
              }
              for (const attr of Array.from(node.attributes)) {
                const name = attr.name.toLowerCase();
                if (name.startsWith('on') || name === 'srcdoc' || name === 'formaction' || name === 'action') {
                  node.removeAttribute(attr.name);
                  continue;
                }
                if (name === 'id' && attr.value.startsWith('rex-')) {
                  node.removeAttribute(attr.name);
                  continue;
                }
                if (name === 'href' || name === 'xlink:href') {
                  if (!isSafeUrl(attr.value, false)) node.removeAttribute(attr.name);
                } else if (name === 'src' || name === 'poster') {
                  if (!isSafeUrl(attr.value, tag === 'img')) node.removeAttribute(attr.name);
                } else if (name === 'srcset') {
                  const ok = attr.value.split(',').every(part => isSafeUrl(part.trim().split(/\\s+/)[0] || '', tag === 'img'));
                  if (!ok) node.removeAttribute(attr.name);
                }
              }
              walk(node);
            }
          };
          walk(doc.body);
          const container = document.createElement('div');
          while (doc.body.firstChild) container.appendChild(document.adoptNode(doc.body.firstChild));
          return container;
        }

        function stripFrontmatter(md) {
          if (!md.startsWith('---\\n') && !md.startsWith('---\\r\\n')) return { fm: null, body: md };
          const m = md.match(/^---\\r?\\n([\\s\\S]*?)\\r?\\n---\\r?\\n/);
          if (!m) return { fm: null, body: md };
          const pairs = [];
          for (const line of m[1].split(/\\r?\\n/)) {
            const idx = line.indexOf(':');
            if (idx > 0) {
              const k = line.slice(0, idx).trim();
              const v = line.slice(idx + 1).trim().replace(/^["']|["']$/g, '');
              if (k && v) pairs.push([k, v]);
            }
          }
          return { fm: pairs.length ? pairs : null, body: md.slice(m[0].length) };
        }

        // Protect math expressions outside fenced and inline code spans so marked doesn't mangle _ or *.
        function extractMath(md) {
          const blocks = [];
          let out = '';
          const lines = md.split('\\n');
          let fenceChar = null;
          let fenceLen = 0;
          let inDisplayMath = false;
          let mathBuf = [];

          for (let i = 0; i < lines.length; i++) {
            const line = lines[i];
            if (!inDisplayMath) {
              if (!fenceChar) {
                const open = line.match(/^\\s*(`{3,}|~{3,})/);
                if (open) {
                  fenceChar = open[1][0];
                  fenceLen = open[1].length;
                  out += line + '\\n';
                  continue;
                }
              } else {
                const close = line.match(/^\\s*(`{3,}|~{3,})\\s*$/);
                if (close && close[1][0] === fenceChar && close[1].length >= fenceLen) {
                  fenceChar = null;
                  fenceLen = 0;
                }
                out += line + '\\n';
                continue;
              }
            }
            const trimmed = line.trim();
            if (!inDisplayMath && trimmed === '$$') {
              inDisplayMath = true;
              mathBuf = [];
              continue;
            }
            if (inDisplayMath) {
              if (trimmed === '$$') {
                const idx = blocks.length;
                blocks.push({ display: true, tex: mathBuf.join('\\n') });
                out += `\\n<div class="rex-math-slot" data-math-idx="${idx}"></div>\\n`;
                inDisplayMath = false;
              } else {
                mathBuf.push(line);
              }
              continue;
            }
            // Split inline code spans first so $$...$$ and $...$ inside backticks are preserved verbatim.
            let processed = line;
            if (processed.includes('$')) {
              const parts = processed.split(/(`+[^`]*`+)/g);
              processed = parts.map((seg, pi) => {
                if (pi % 2 === 1) return seg;
                let s = seg.replace(/\\$\\$(.+?)\\$\\$/g, (_, tex) => {
                  const idx = blocks.length;
                  blocks.push({ display: true, tex: tex.trim() });
                  return `<div class="rex-math-slot" data-math-idx="${idx}"></div>`;
                });
                return s.replace(/(^|[^\\\\$])\\$([^\\s$](?:[^$]*?[^\\s$])?)\\$(?!\\d)/g, (full, pre, tex) => {
                  const idx = blocks.length;
                  blocks.push({ display: false, tex });
                  return `${pre}<span class="rex-math-slot" data-math-idx="${idx}"></span>`;
                });
              }).join('');
            }
            out += processed + '\\n';
          }
          if (inDisplayMath) {
            out += '$$\\n' + mathBuf.join('\\n') + '\\n';
          }
          return { text: out, blocks };
        }

        function slugify(s) {
          return s.toLowerCase().trim().replace(/[^\\p{L}\\p{N}\\s-]/gu, '').replace(/\\s+/g, '-') || 'section';
        }

        function transformAlerts(root) {
          const map = {
            NOTE: ['Note', 'md-alert-note'],
            TIP: ['Tip', 'md-alert-tip'],
            IMPORTANT: ['Important', 'md-alert-important'],
            WARNING: ['Warning', 'md-alert-warning'],
            CAUTION: ['Caution', 'md-alert-caution'],
          };
          for (const bq of Array.from(root.querySelectorAll('blockquote'))) {
            const firstP = bq.querySelector(':scope > p');
            if (!firstP) continue;
            const firstNode = firstP.firstChild;
            if (!firstNode || firstNode.nodeType !== Node.TEXT_NODE) continue;
            const m = firstNode.nodeValue.match(/^\\[!(NOTE|TIP|IMPORTANT|WARNING|CAUTION)\\](?:\\s+)?/i);
            if (!m) continue;
            const kind = m[1].toUpperCase();
            const [label, cls] = map[kind];
            firstNode.nodeValue = firstNode.nodeValue.slice(m[0].length);
            if (!firstNode.nodeValue) {
              firstNode.remove();
              if (firstP.firstChild && firstP.firstChild.nodeName === 'BR') firstP.firstChild.remove();
            }
            if (!firstP.textContent.trim() && firstP.children.length === 0) firstP.remove();
            const box = document.createElement('div');
            box.className = 'md-alert ' + cls;
            const title = document.createElement('div');
            title.className = 'md-alert-title';
            title.textContent = label;
            box.appendChild(title);
            while (bq.firstChild) box.appendChild(bq.firstChild);
            bq.replaceWith(box);
          }
        }

        function enhanceCodeAndTables(root) {
          for (const table of Array.from(root.querySelectorAll('table'))) {
            const wrap = document.createElement('div');
            wrap.className = 'table-wrap';
            table.parentNode.insertBefore(wrap, table);
            wrap.appendChild(table);
          }

          const mermaidSlots = [];
          for (const pre of Array.from(root.querySelectorAll('pre'))) {
            const code = pre.querySelector('code');
            if (!code) continue;
            const cls = code.className || '';
            const langMatch = cls.match(/language-([\\w+-]+)/i);
            const lang = langMatch ? langMatch[1].toLowerCase() : '';
            const rawCode = code.textContent || '';

            if (lang === 'mermaid') {
              const box = document.createElement('div');
              box.className = 'mermaid-box';
              box.dataset.mermaidSrc = rawCode;
              box.textContent = 'Rendering diagram…';
              pre.replaceWith(box);
              mermaidSlots.push(box);
              continue;
            }

            if (window.hljs) {
              try {
                if (lang && window.hljs.getLanguage(lang)) {
                  code.innerHTML = window.hljs.highlight(rawCode, { language: lang }).value;
                } else {
                  code.innerHTML = window.hljs.highlightAuto(rawCode).value;
                }
              } catch (_) {}
            }

            const wrap = document.createElement('div');
            wrap.className = 'code-wrap';
            const head = document.createElement('div');
            head.className = 'code-head';
            const langSpan = document.createElement('span');
            langSpan.textContent = lang || 'text';
            const btn = document.createElement('button');
            btn.className = 'copy-btn';
            btn.title = 'Copy code';
            btn.innerHTML = '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.9" stroke-linecap="round" stroke-linejoin="round"><g class="pages"><rect x="9" y="9" width="11" height="11" rx="2"/><path d="M5 15H4a2 2 0 0 1-2-2V4a2 2 0 0 1 2-2h9a2 2 0 0 1 2 2v1"/></g><path class="chk" d="M5 12.5 9.8 17.2 19.5 7.5" stroke-width="2.2"/></svg>';
            btn.onclick = () => {
              navigator.clipboard?.writeText(rawCode).catch(() => {});
              btn.classList.add('copied');
              setTimeout(() => btn.classList.remove('copied'), 1100);
            };
            head.appendChild(langSpan);
            head.appendChild(btn);
            pre.parentNode.insertBefore(wrap, pre);
            wrap.appendChild(head);
            wrap.appendChild(pre);
          }
          return mermaidSlots;
        }

        function buildTOCLink(h, prefix) {
          const a = document.createElement('a');
          a.className = `${prefix}-link ${prefix}-l${h.level}`;
          a.href = '#' + encodeURIComponent(h.id);
          a.dataset.tocId = h.id;
          a.textContent = h.text;
          a.addEventListener('click', e => {
            e.preventDefault();
            const el = document.getElementById(h.id);
            if (el) el.scrollIntoView({ behavior: 'smooth', block: 'start' });
          });
          return a;
        }

        function assignHeadingsAndTOC(root) {
          const seen = new Map();
          const headings = [];
          for (const h of root.querySelectorAll('h1, h2, h3, h4, h5, h6')) {
            const base = slugify(h.textContent || '');
            const count = seen.get(base) || 0;
            seen.set(base, count + 1);
            const rawId = count === 0 ? base : `${base}-${count}`;
            h.id = rawId.startsWith('rex-') ? 'h-' + rawId : rawId;
            const lvl = Number(h.tagName[1]);
            if (lvl <= 3) headings.push({ id: h.id, text: h.textContent || '', level: lvl });
          }

          tocDrawer.textContent = '';
          tocRail.textContent = '';
          if (headings.length >= 2) {
            document.body.classList.add('has-toc');
            tocToggle.classList.add('show');
            tocSep.classList.add('show');

            const dHdr = document.createElement('div');
            dHdr.className = 'toc-hdr';
            dHdr.textContent = 'Contents';
            tocDrawer.appendChild(dHdr);
            for (const h of headings) tocDrawer.appendChild(buildTOCLink(h, 'toc'));

            const railItems = headings.filter(h => h.level >= 2);
            const railSrc = railItems.length >= 2 ? railItems : headings;
            const rHdr = document.createElement('div');
            rHdr.className = 'rail-hdr';
            rHdr.textContent = 'On This Page';
            const rList = document.createElement('div');
            rList.className = 'rail-list';
            for (const h of railSrc) rList.appendChild(buildTOCLink(h, 'rail'));
            tocRail.append(rHdr, rList);
          } else {
            document.body.classList.remove('has-toc');
            tocToggle.classList.remove('show');
            tocSep.classList.remove('show');
            tocDrawer.classList.remove('open');
          }
        }

        function captureScrollAnchor() {
          const y = window.scrollY;
          if (y < 20) return { id: null, offset: 0, rawY: 0 };
          let best = null;
          for (const h of contentEl.querySelectorAll('h1, h2, h3, h4')) {
            const top = h.getBoundingClientRect().top;
            if (top <= 40) best = { id: h.id, offset: top };
          }
          return { id: best?.id || null, offset: best?.offset || 0, rawY: y };
        }

        function restoreScrollAnchor(anchor) {
          if (!anchor) return;
          if (anchor.id) {
            const el = document.getElementById(anchor.id);
            if (el) {
              const targetY = window.scrollY + el.getBoundingClientRect().top - anchor.offset;
              window.scrollTo(0, Math.max(0, targetY));
              return;
            }
          }
          if (typeof anchor.rawY === 'number') {
            window.scrollTo(0, anchor.rawY);
          }
        }

        function syncActiveTOC() {
          tocRaf = 0;
          const anchor = captureScrollAnchor();
          const activeId = anchor.id || (contentEl.querySelector('h2, h3, h1')?.id || '');
          for (const a of document.querySelectorAll('#rex-toc-drawer a, #rex-toc-rail a')) {
            a.classList.toggle('active', a.dataset.tocId === activeId);
          }
        }
        window.addEventListener('scroll', () => {
          if (!tocRaf) tocRaf = requestAnimationFrame(syncActiveTOC);
        }, { passive: true });

        function setMermaidError(box, text) {
          box.textContent = '';
          const div = document.createElement('div');
          div.className = 'mermaid-err';
          div.textContent = text;
          box.appendChild(div);
        }

        function cacheMermaidSVG(key, svg) {
          if (mermaidCache.has(key)) mermaidCache.delete(key);
          mermaidCache.set(key, svg);
          while (mermaidCache.size > MAX_MERMAID_CACHE) {
            mermaidCache.delete(mermaidCache.keys().next().value);
          }
        }

        async function renderMarkdown(rawMd, preserveScroll) {
          const seq = ++renderSeq;
          const anchor = preserveScroll ? captureScrollAnchor() : null;
          lastMarkdown = rawMd;

          let temp;
          let mathBlocks = [];
          let mermaidSlots = [];
          let fm = null;

          if (CFG.isPureMermaid) {
            temp = document.createElement('div');
            const box = document.createElement('div');
            box.className = 'mermaid-box';
            box.dataset.mermaidSrc = rawMd.trim();
            box.textContent = 'Rendering diagram…';
            temp.appendChild(box);
            mermaidSlots.push(box);
          } else {
            const stripped = stripFrontmatter(rawMd);
            fm = stripped.fm;
            const extracted = extractMath(stripped.body);
            mathBlocks = extracted.blocks;
            if (window.marked) {
              const renderedHTML = window.marked.parse(extracted.text, { gfm: true, breaks: false });
              temp = sanitizeHTML(renderedHTML);
            } else {
              temp = document.createElement('div');
              const pre = document.createElement('pre');
              pre.textContent = extracted.text;
              temp.appendChild(pre);
            }
            transformAlerts(temp);
            mermaidSlots = enhanceCodeAndTables(temp);
            assignHeadingsAndTOC(temp);
          }

          fmEl.textContent = '';
          if (fm) {
            for (const [k, v] of fm) {
              const item = document.createElement('span');
              item.className = 'fm-item';
              const ks = document.createElement('span');
              ks.className = 'fm-k';
              ks.textContent = k;
              const vs = document.createElement('span');
              vs.className = 'fm-v';
              vs.textContent = v;
              item.append(ks, vs);
              fmEl.appendChild(item);
            }
            fmEl.classList.add('show');
          } else {
            fmEl.classList.remove('show');
          }

          // Cache-bust same-origin local images before swapping into live DOM so reloads paint fresh pixels on frame 1.
          if (lastReloadTs > 0) {
            for (const img of temp.querySelectorAll('img')) {
              const rawSrc = (img.getAttribute('src') || '').trim();
              if (!rawSrc || /^(data|blob):/i.test(rawSrc)) continue;
              try {
                const u = new URL(rawSrc, document.baseURI);
                if (u.origin === location.origin) {
                  u.searchParams.set('_t', String(lastReloadTs));
                  img.setAttribute('src', u.toString());
                }
              } catch {}
            }
          }

          // Pre-fill cached Mermaid SVGs before DOM swap to eliminate flicker on live reload.
          const themeKey = effectiveTheme();
          const uncachedMermaid = [];
          for (const box of mermaidSlots) {
            const cacheKey = themeKey + '|' + box.dataset.mermaidSrc;
            if (mermaidCache.has(cacheKey)) {
              box.innerHTML = mermaidCache.get(cacheKey);
            } else {
              uncachedMermaid.push({ box, cacheKey, src: box.dataset.mermaidSrc });
            }
          }

          contentEl.textContent = '';
          while (temp.firstChild) contentEl.appendChild(temp.firstChild);

          const h1 = contentEl.querySelector('h1');
          document.title = (h1 && h1.textContent.trim()) ? h1.textContent.trim() : CFG.name;

          if (preserveScroll) restoreScrollAnchor(anchor);
          syncActiveTOC();

          // Lazy-load KaTeX only when math exists
          if (mathBlocks.length > 0) {
            try {
              const katex = await ensureKaTeX();
              if (seq !== renderSeq) return;
              for (const slot of contentEl.querySelectorAll('.rex-math-slot')) {
                const b = mathBlocks[Number(slot.dataset.mathIdx)];
                if (!b) continue;
                try {
                  katex.render(b.tex, slot, { displayMode: b.display, throwOnError: false });
                  if (b.display) slot.classList.add('math-display');
                } catch (_) {
                  slot.textContent = b.tex;
                }
              }
            } catch (_) {}
          }

          // Lazy-load Mermaid only when diagrams exist
          if (uncachedMermaid.length > 0) {
            try {
              const m = await ensureMermaid();
              if (seq !== renderSeq) return;
              m.initialize(mermaidThemeConfig(themeKey));
              for (let i = 0; i < uncachedMermaid.length; i++) {
                const item = uncachedMermaid[i];
                try {
                  const { svg } = await m.render(`rex-mmd-${seq}-${i}`, item.src);
                  if (seq !== renderSeq) return;
                  cacheMermaidSVG(item.cacheKey, svg);
                  item.box.innerHTML = svg;
                } catch (err) {
                  setMermaidError(item.box, 'Mermaid syntax error:\\n' + String(err.message || err));
                }
              }
              if (preserveScroll) restoreScrollAnchor(anchor);
            } catch (err) {
              for (const item of uncachedMermaid) {
                setMermaidError(item.box, 'Failed to load Mermaid: ' + String(err));
              }
            }
          }
        }

        async function loadFromDisk(ts, preserveScroll, showToast) {
          const myLoad = ++loadSeq;
          if (ts) lastReloadTs = ts;
          const url = ts ? `${CFG.rawUrl}?v=${ts}` : CFG.rawUrl;
          try {
            const res = await fetch(url, { cache: 'no-store' });
            if (!res.ok) throw new Error('HTTP ' + res.status);
            const md = await res.text();
            if (myLoad !== loadSeq) return;
            await renderMarkdown(md, preserveScroll);
            if (myLoad === loadSeq && showToast) {
              window.__rexstageToast('Live Updated');
            }
          } catch (err) {
            if (myLoad !== loadSeq) return;
            contentEl.textContent = '';
            const p = document.createElement('p');
            p.style.color = 'var(--caution)';
            p.textContent = 'Failed to load Markdown: ' + String(err);
            contentEl.appendChild(p);
          }
        }

        window.__rexstageLiveReload = function(ts) {
          loadFromDisk(ts || Date.now(), true, true);
        };
        window.__rexstageToast = function(msg) {
          toastEl.textContent = msg;
          toastEl.classList.add('show');
          clearTimeout(toastTimer);
          toastTimer = setTimeout(() => toastEl.classList.remove('show'), 1600);
        };
        window.__rexstageContext = function() {
          const anchor = captureScrollAnchor();
          const hEl = anchor.id ? document.getElementById(anchor.id) : null;
          return {
            heading: hEl ? (hEl.textContent || '').trim() : '',
            headingId: anchor.id || '',
          };
        };

        // Interactive Zoom & Pan Lightbox for Mermaid diagrams and inline images (mouse, trackpad & touch pinch)
        const lb = { scale: 1, tx: 0, ty: 0, cardW: 0, cardH: 0, fitMode: true, drag: null, pinch: null, pointers: new Map(), moved: false };
        const lbClamp = (v, a, b) => Math.min(b, Math.max(a, v));

        function lbApply() {
          lbStage.style.transform = `translate(${lb.tx.toFixed(1)}px, ${lb.ty.toFixed(1)}px) scale(${lb.scale})`;
          lbPct.textContent = Math.round(lb.scale * 100) + '%';
        }
        function lbMeasureCard() {
          const prev = lbStage.style.transform;
          lbStage.style.transform = 'none';
          lb.cardW = lbStage.offsetWidth || 100;
          lb.cardH = lbStage.offsetHeight || 100;
          lbStage.style.transform = prev;
        }
        function lbFit() {
          if (!lb.cardW || !lb.cardH) return;
          const vw = lbCanvas.clientWidth || window.innerWidth;
          const vh = lbCanvas.clientHeight || window.innerHeight;
          const s = Math.min((vw - 64) / lb.cardW, (vh - 110) / lb.cardH, 1);
          lb.scale = lbClamp(s > 0 ? s : 1, 0.08, 12);
          lb.tx = (vw - lb.cardW * lb.scale) / 2;
          lb.ty = (vh - lb.cardH * lb.scale) / 2 - 12;
          lb.fitMode = true;
          lbApply();
        }
        function lbSetScaleAt(nextScale, mx, my) {
          const next = lbClamp(nextScale, 0.08, 12);
          const ratio = next / lb.scale;
          lb.tx = mx - (mx - lb.tx) * ratio;
          lb.ty = my - (my - lb.ty) * ratio;
          lb.scale = next;
          lb.fitMode = false;
          lbApply();
        }
        function lbActual(mx, my) {
          const vw = lbCanvas.clientWidth || window.innerWidth;
          const vh = lbCanvas.clientHeight || window.innerHeight;
          const target = Math.abs(lb.scale - 1) < 0.06 ? 1.8 : 1;
          if (typeof mx === 'number' && typeof my === 'number') {
            lbSetScaleAt(target, mx, my);
          } else {
            lb.scale = target;
            lb.tx = (vw - lb.cardW * lb.scale) / 2;
            lb.ty = (vh - lb.cardH * lb.scale) / 2 - 12;
            lb.fitMode = false;
            lbApply();
          }
        }
        function openLightbox(node, isImg) {
          clearTimeout(lbClearTimer);
          lbStage.textContent = '';
          lbStage.classList.toggle('is-img', Boolean(isImg));
          lbStage.appendChild(node);
          lightbox.classList.add('open');
          requestAnimationFrame(() => {
            lbMeasureCard();
            lbFit();
          });
        }
        function closeLightbox() {
          lightbox.classList.remove('open');
          lb.drag = null;
          lb.pinch = null;
          lb.pointers.clear();
          lbCanvas.classList.remove('dragging');
          clearTimeout(lbClearTimer);
          lbClearTimer = setTimeout(() => {
            if (!lightbox.classList.contains('open')) lbStage.textContent = '';
          }, 220);
        }

        document.getElementById('rex-lb-close').onclick = closeLightbox;
        document.getElementById('rex-lb-in').onclick = () => lbSetScaleAt(lb.scale * 1.25, lbCanvas.clientWidth / 2, lbCanvas.clientHeight / 2);
        document.getElementById('rex-lb-out').onclick = () => lbSetScaleAt(lb.scale * 0.8, lbCanvas.clientWidth / 2, lbCanvas.clientHeight / 2);
        document.getElementById('rex-lb-fit').onclick = lbFit;
        document.getElementById('rex-lb-actual').onclick = () => lbActual();
        lbPct.onclick = () => { if (lb.fitMode) lbActual(); else lbFit(); };

        lbCanvas.addEventListener('pointerdown', e => {
          if (e.pointerType === 'mouse' && e.button !== 0) return;
          lb.pointers.set(e.pointerId, { x: e.clientX, y: e.clientY });
          lbCanvas.setPointerCapture(e.pointerId);
          if (lb.pointers.size === 1) {
            lb.drag = { x: e.clientX, y: e.clientY, tx: lb.tx, ty: lb.ty };
            lb.pinch = null;
            lb.moved = false;
            lbCanvas.classList.add('dragging');
          } else if (lb.pointers.size === 2) {
            const [p1, p2] = Array.from(lb.pointers.values());
            lb.drag = null;
            lb.moved = true;
            lb.pinch = {
              dist: Math.hypot(p2.x - p1.x, p2.y - p1.y) || 1,
              midX: (p1.x + p2.x) / 2,
              midY: (p1.y + p2.y) / 2,
              scale: lb.scale,
              tx: lb.tx,
              ty: lb.ty,
            };
          }
        });
        lbCanvas.addEventListener('pointermove', e => {
          if (!lb.pointers.has(e.pointerId)) return;
          lb.pointers.set(e.pointerId, { x: e.clientX, y: e.clientY });
          if (lb.pinch && lb.pointers.size === 2) {
            const [p1, p2] = Array.from(lb.pointers.values());
            const dist = Math.hypot(p2.x - p1.x, p2.y - p1.y) || 1;
            const midX = (p1.x + p2.x) / 2;
            const midY = (p1.y + p2.y) / 2;
            const next = lbClamp(lb.pinch.scale * (dist / lb.pinch.dist), 0.08, 12);
            const ratio = next / lb.pinch.scale;
            lb.scale = next;
            lb.tx = midX - (lb.pinch.midX - lb.pinch.tx) * ratio;
            lb.ty = midY - (lb.pinch.midY - lb.pinch.ty) * ratio;
            lb.fitMode = false;
            lbApply();
            return;
          }
          if (!lb.drag) return;
          const dx = e.clientX - lb.drag.x;
          const dy = e.clientY - lb.drag.y;
          if (Math.hypot(dx, dy) > 4) lb.moved = true;
          lb.tx = lb.drag.tx + dx;
          lb.ty = lb.drag.ty + dy;
          lb.fitMode = false;
          lbApply();
        });
        function endLbDrag(e) {
          if (!lb.pointers.has(e.pointerId)) return;
          lb.pointers.delete(e.pointerId);
          try { lbCanvas.releasePointerCapture(e.pointerId); } catch {}
          if (lb.pointers.size < 2) lb.pinch = null;
          if (lb.pointers.size === 0) {
            const wasMoved = lb.moved;
            lb.drag = null;
            lbCanvas.classList.remove('dragging');
            if (!wasMoved) {
              const r = lbStage.getBoundingClientRect();
              const inside = e.clientX >= r.left && e.clientX <= r.right && e.clientY >= r.top && e.clientY <= r.bottom;
              if (!inside) closeLightbox();
            }
          }
        }
        lbCanvas.addEventListener('pointerup', endLbDrag);
        lbCanvas.addEventListener('pointercancel', endLbDrag);
        lbCanvas.addEventListener('dblclick', e => {
          e.preventDefault();
          if (lb.fitMode) lbActual(e.clientX, e.clientY); else lbFit();
        });
        lbCanvas.addEventListener('wheel', e => {
          e.preventDefault();
          const dy = e.deltaMode === 1 ? e.deltaY * 16 : (e.deltaMode === 2 ? e.deltaY * window.innerHeight : e.deltaY);
          const intensity = e.ctrlKey ? 0.012 : 0.0028;
          lbSetScaleAt(lb.scale * Math.exp(-dy * intensity), e.clientX, e.clientY);
        }, { passive: false });
        window.addEventListener('resize', () => {
          if (lightbox.classList.contains('open') && lb.fitMode) lbFit();
        });

        contentEl.addEventListener('click', e => {
          const a = e.target.closest('a[href]');
          if (a) {
            const rawHref = (a.getAttribute('href') || '').trim();
            if (!rawHref) return;
            e.preventDefault();
            if (!isSafeUrl(rawHref, false)) return;

            if (rawHref.startsWith('#')) {
              const decoded = safeDecode(rawHref.slice(1));
              const target = document.getElementById(decoded) || document.getElementById(slugify(decoded));
              if (target) target.scrollIntoView({ behavior: 'smooth', block: 'start' });
              return;
            }
            const bridge = window.webkit?.messageHandlers?.rexstage;
            const newTab = Boolean(e.metaKey || e.ctrlKey);
            if (/^https?:\\/\\//i.test(rawHref)) {
              if (bridge) bridge.postMessage({ type: 'openExternalURL', url: rawHref, newTab });
              else window.open(rawHref, '_blank', 'noopener,noreferrer');
              return;
            }
            if (/^(mailto|tel):/i.test(rawHref)) {
              if (bridge) bridge.postMessage({ type: 'openExternalURL', url: rawHref, newTab: false });
              else window.location.href = rawHref;
              return;
            }
            if (/^file:\\/\\//i.test(rawHref)) {
              if (bridge) bridge.postMessage({ type: 'openTarget', url: rawHref, newTab });
              return;
            }
            const cleanRel = rawHref.split('#')[0].split('?')[0];
            const decodedRel = safeDecode(cleanRel);
            if (bridge) {
              bridge.postMessage({
                type: 'openRelative',
                rel: decodedRel,
                baseDir: CFG.fileDirPath,
                newTab,
              });
            } else {
              // Remote Hub browser fallback: resolve relative link within the same mount.
              try {
                const resolved = new URL(cleanRel, document.baseURI);
                if (resolved.origin === location.origin) {
                  let dest = resolved.pathname;
                  if (/\\.(md|markdown|mdx|mmd|mermaid)$/i.test(dest)) {
                    dest = dest.replace(/^(\\/m\\/[^/]+)\\/file\\//, '$1/view/md/');
                  }
                  if (window.parent && window.parent !== window) {
                    window.parent.postMessage({ type: 'rexstage:navigate', path: dest }, location.origin);
                  } else {
                    window.location.href = dest;
                  }
                }
              } catch {}
            }
            return;
          }

          // Click-to-Lightbox on inline images
          const clickedImg = e.target.closest('img');
          if (clickedImg && clickedImg.src) {
            const clone = document.createElement('img');
            clone.src = clickedImg.src;
            clone.alt = clickedImg.alt || '';
            const sizeImg = () => {
              const w = clone.naturalWidth || clickedImg.naturalWidth || clickedImg.clientWidth || 600;
              const h = clone.naturalHeight || clickedImg.naturalHeight || clickedImg.clientHeight || 400;
              clone.style.width = w + 'px';
              clone.style.height = h + 'px';
              lbMeasureCard();
              lbFit();
            };
            clone.onload = sizeImg;
            openLightbox(clone, true);
            if (clone.complete && clone.naturalWidth) sizeImg();
            return;
          }

          // Click-to-Lightbox on rendered Mermaid diagrams (true vector intrinsic size for crisp zooming)
          const mBox = e.target.closest('.mermaid-box');
          const mSvg = mBox && mBox.querySelector('svg');
          if (mSvg) {
            const clone = mSvg.cloneNode(true);
            let w = 0, h = 0;
            const vb = mSvg.viewBox && mSvg.viewBox.baseVal;
            if (vb && vb.width > 0 && vb.height > 0) {
              w = vb.width; h = vb.height;
            } else {
              const rect = mSvg.getBoundingClientRect();
              w = rect.width || 900; h = rect.height || 500;
            }
            clone.removeAttribute('style');
            clone.setAttribute('width', String(Math.ceil(w)));
            clone.setAttribute('height', String(Math.ceil(h)));
            clone.style.width = Math.ceil(w) + 'px';
            clone.style.height = Math.ceil(h) + 'px';
            openLightbox(clone, false);
          }
        });

        tocToggle.onclick = () => {
          const open = tocDrawer.classList.toggle('open');
          tocToggle.classList.toggle('active', open);
          mdDock.classList.toggle('pinned', open);
        };
        document.getElementById('rex-font-dec').onclick = () => {
          prefs.fontSize = Math.max(12, prefs.fontSize - 1);
          savePrefs(); applyPrefs(false);
          window.__rexstageToast(prefs.fontSize + 'px');
        };
        document.getElementById('rex-font-inc').onclick = () => {
          prefs.fontSize = Math.min(22, prefs.fontSize + 1);
          savePrefs(); applyPrefs(false);
          window.__rexstageToast(prefs.fontSize + 'px');
        };
        document.getElementById('rex-width-btn').onclick = () => {
          prefs.wide = !prefs.wide;
          savePrefs(); applyPrefs(false);
          window.__rexstageToast(prefs.wide ? 'Wide Layout' : 'Editorial Layout');
        };
        document.getElementById('rex-theme-btn').onclick = () => {
          prefs.theme = THEMES[(THEMES.indexOf(prefs.theme) + 1) % THEMES.length];
          savePrefs(); applyPrefs(true);
          const names = { auto: 'Theme: Auto', light: 'Theme: Light', dark: 'Theme: Dark', paper: 'Theme: Paper' };
          window.__rexstageToast(names[prefs.theme]);
        };

        window.addEventListener('keydown', e => {
          if (e.metaKey || e.ctrlKey || e.altKey) return;
          if (lightbox.classList.contains('open')) {
            switch (e.key) {
              case 'Escape': e.preventDefault(); closeLightbox(); return;
              case '+': case '=': e.preventDefault(); lbSetScaleAt(lb.scale * 1.25, lbCanvas.clientWidth / 2, lbCanvas.clientHeight / 2); return;
              case '-': e.preventDefault(); lbSetScaleAt(lb.scale * 0.8, lbCanvas.clientWidth / 2, lbCanvas.clientHeight / 2); return;
              case '0': e.preventDefault(); lbFit(); return;
              case '1': e.preventDefault(); lbActual(); return;
              case ' ': e.preventDefault(); if (lb.fitMode) lbActual(); else lbFit(); return;
              case 'ArrowLeft': e.preventDefault(); lb.tx += 80; lb.fitMode = false; lbApply(); return;
              case 'ArrowRight': e.preventDefault(); lb.tx -= 80; lb.fitMode = false; lbApply(); return;
              case 'ArrowUp': e.preventDefault(); lb.ty += 80; lb.fitMode = false; lbApply(); return;
              case 'ArrowDown': e.preventDefault(); lb.ty -= 80; lb.fitMode = false; lbApply(); return;
            }
            return;
          }
          if ((e.key === 't' || e.key === 'T') && tocToggle.offsetParent !== null) {
            e.preventDefault();
            tocToggle.click();
          }
        });

        darkQuery.addEventListener('change', () => {
          if (prefs.theme === 'auto' && lastMarkdown) renderMarkdown(lastMarkdown, true);
        });

        loadFromDisk(0, false, false);
      </script>
    </body>
    </html>
    """
  }
}
