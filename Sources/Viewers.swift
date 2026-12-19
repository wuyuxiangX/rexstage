import Foundation

enum Viewers {
  private static let sharedViewerCSS = """
    * { box-sizing: border-box; user-select: none; -webkit-user-select: none; }
    html, body {
      margin: 0; width: 100%; height: 100%; overflow: hidden;
      font-family: -apple-system, BlinkMacSystemFont, "SF Pro Text", sans-serif;
      -webkit-font-smoothing: antialiased;
    }
    .ibtn {
      position: relative; border: none; background: transparent; color: var(--fg);
      cursor: pointer; display: inline-flex; align-items: center; justify-content: center;
      font-size: 11.5px; font-weight: 500; font-family: inherit; white-space: nowrap;
      transition: background-color 140ms ease, color 140ms ease, transform 155ms var(--spring);
    }
    .ibtn:hover { background: var(--hover); }
    .ibtn:active { transform: scale(0.93); }
    .ibtn svg { width: 15px; height: 15px; flex-shrink: 0; }
    .help-title {
      font-size: 10.5px; font-weight: 700; text-transform: uppercase;
      letter-spacing: 0.06em; color: var(--muted); margin-bottom: 6px;
    }
    .help-grid { display: grid; grid-template-columns: 1fr auto; gap: 5px 12px; align-items: center; }
    kbd {
      font-family: ui-monospace, "SF Mono", Menlo, monospace; font-size: 10.5px;
      padding: 1px 6px; border-radius: 5px;
      background: var(--hover); border: 1px solid var(--glass-border); color: var(--fg);
    }
    #toast {
      position: fixed; top: 14px; left: 50%; transform: translateX(-50%) translateY(-6px);
      padding: 5px 12px; border-radius: 999px;
      background: var(--glass-bg); border: 1px solid var(--glass-border);
      box-shadow: var(--glass-rim), var(--glass-shadow);
      -webkit-backdrop-filter: blur(18px); backdrop-filter: blur(18px);
      color: var(--fg); font-size: 11.5px; font-weight: 600;
      opacity: 0; transition: opacity 180ms var(--ease), transform 180ms var(--ease);
      pointer-events: none; z-index: 25;
    }
    #toast.show { opacity: 1; transform: translateX(-50%) translateY(0); }
    #error {
      position: fixed; inset: 0; display: none; align-items: center; justify-content: center;
      color: var(--muted); font-size: 13px; text-align: center; padding: 24px; z-index: 16;
      pointer-events: none;
    }
    .hidden { display: none !important; }
  """

  /// Shared zero-dependency helpers + optional Web Audio tactile synthesizer (active only when config.sounds == true).
  private static let sharedViewerJS = """
    const clamp = (v, a, b) => Math.min(b, Math.max(a, v));
    function bustUrl(url, ts) {
      return url + (url.includes('?') ? '&' : '?') + '_t=' + (ts || Date.now());
    }
    function fmtBytes(n) {
      if (!n || n <= 0) return '0 B';
      const u = ['B', 'KB', 'MB', 'GB'];
      let i = 0, v = n;
      while (v >= 1024 && i < u.length - 1) { v /= 1024; i++; }
      return (i === 0 ? v : v.toFixed(v < 10 ? 1 : 0)) + ' ' + u[i];
    }
    function createToast(el) {
      let timer = null;
      return (msg) => {
        el.textContent = msg;
        el.classList.add('show');
        clearTimeout(timer);
        timer = setTimeout(() => el.classList.remove('show'), 1600);
      };
    }
    function createChromeWaker(canIdle, enabled, delayMs = 2200) {
      let timer = null;
      const touchOnly = Boolean(window.matchMedia && window.matchMedia('(hover: none) and (pointer: coarse)').matches);
      return () => {
        document.body.classList.remove('idle');
        clearTimeout(timer);
        if (!enabled || touchOnly) return;
        timer = setTimeout(() => {
          if (canIdle()) document.body.classList.add('idle');
        }, delayMs);
      };
    }
    const Sound = (() => {
      let ctx = null, noise = null;
      function schedule(notes, vol) {
        if (!ctx || ctx.state !== 'running') return;
        if (!noise) {
          noise = ctx.createBuffer(1, Math.floor(ctx.sampleRate * 0.5), ctx.sampleRate);
          const d = noise.getChannelData(0);
          for (let i = 0; i < d.length; i++) d[i] = Math.random() * 2 - 1;
        }
        const base = ctx.currentTime + 0.004;
        for (const n of notes) {
          const t0 = base + (n.at || 0) / 1000;
          const t1 = t0 + n.ms / 1000;
          let src, head;
          if (n.noise) {
            const s = ctx.createBufferSource();
            s.buffer = noise; s.loop = true;
            const f = ctx.createBiquadFilter();
            f.type = n.noise; f.frequency.setValueAtTime(n.hz, t0);
            if (n.q) f.Q.value = n.q;
            s.connect(f); src = s; head = f;
          } else {
            const o = ctx.createOscillator();
            o.type = n.wave || 'sine';
            o.frequency.setValueAtTime(n.hz, t0);
            if (n.to) o.frequency.exponentialRampToValueAtTime(n.to, t1);
            src = o; head = o;
          }
          const g = ctx.createGain();
          const atk = Math.min(0.002, (n.ms / 1000) * 0.4);
          g.gain.setValueAtTime(0.0001, t0);
          g.gain.exponentialRampToValueAtTime((n.gain || 0.05) * vol, t0 + atk);
          g.gain.exponentialRampToValueAtTime(0.0001, t1);
          head.connect(g).connect(ctx.destination);
          if (n.noise) src.start(t0, Math.random() * 0.25); else src.start(t0);
          src.stop(t1 + 0.015);
        }
      }
      function play(notes, vol = 0.45) {
        if (!CFG.sounds) return;
        try {
          const AC = window.AudioContext || window.webkitAudioContext;
          if (!AC) return;
          ctx = ctx || new AC();
          if (ctx.state === 'running') {
            schedule(notes, vol);
          } else {
            ctx.resume().then(() => schedule(notes, vol)).catch(() => {});
          }
        } catch {}
      }
      return {
        shutter: () => play([
          { hz: 2650, ms: 6, gain: 0.13, noise: 'bandpass', q: 1.6 },
          { hz: 740, to: 440, ms: 16, gain: 0.035 },
          { hz: 4500, ms: 4, gain: 0.08, noise: 'bandpass', q: 2.0, at: 3 },
        ]),
        tap: () => play([
          { hz: 1850, ms: 10, gain: 0.055, noise: 'bandpass', q: 2.4 },
          { hz: 2200, to: 1900, ms: 10, gain: 0.035 },
        ]),
      };
    })();
  """

  // MARK: - Image Studio Viewer + Elastic Before/After Diff

  static func imageHTML(
    filename: String,
    filePath: String,
    fileURL: String,
    siblingsURL: String,
    fileSize: Int64,
    compareBeforeURL: String? = nil,
    compareBeforeName: String? = nil
  ) -> String {
    let ext = (filename as NSString).pathExtension.lowercased()
    let defaultBg = ["png", "svg", "webp", "gif", "ico"].contains(ext) ? "checker" : "dark"
    var cfgDict: [String: Any] = [
      "name": filename,
      "path": filePath,
      "url": fileURL,
      "siblingsUrl": siblingsURL,
      "size": fileSize,
      "defaultBg": defaultBg,
      "hudAutoHide": config.hudAutoHide,
      "sounds": config.sounds,
    ]
    if let compareBeforeURL { cfgDict["beforeUrl"] = compareBeforeURL }
    if let compareBeforeName { cfgDict["beforeName"] = compareBeforeName }
    let cfg = ViewerHTML.jsJSON(cfgDict)
    let title = ViewerHTML.htmlEscape(compareBeforeName.map { "\($0) ↔ \(filename)" } ?? filename)
    let customCSS = Config.customCSS()

    return """
    <!doctype html>
    <html lang="en">
    <head>
      <meta charset="utf-8" />
      <meta name="viewport" content="width=device-width,initial-scale=1" />
      <title>\(title)</title>
      <style>
        :root {
          --surface: #f1f2f5;
          --glass-bg: rgba(252, 252, 254, 0.78);
          --glass-border: rgba(15, 23, 42, 0.10);
          --glass-rim: inset 0 1px 0 rgba(255, 255, 255, 0.75);
          --glass-shadow: 0 10px 30px rgba(15, 23, 42, 0.12), 0 1px 3px rgba(15, 23, 42, 0.06);
          --fg: #14171f;
          --muted: #646c7a;
          --hover: rgba(15, 23, 42, 0.07);
          --active-bg: rgba(37, 99, 235, 0.14);
          --accent: #2563eb;
          --ok: #16a34a;
          --checker-a: #e6e8ed;
          --checker-b: #f5f6f8;
          --img-shadow: 0 14px 40px rgba(15, 23, 42, 0.14), 0 0 0 0.5px rgba(15, 23, 42, 0.06);
          --ease: cubic-bezier(0.22, 1, 0.36, 1);
          --spring: cubic-bezier(0.24, 1.34, 0.38, 1);
        }
        @media (prefers-color-scheme: dark) {
          :root {
            --surface: #0c0e13;
            --glass-bg: rgba(22, 25, 33, 0.76);
            --glass-border: rgba(255, 255, 255, 0.11);
            --glass-rim: inset 0 1px 0 rgba(255, 255, 255, 0.14);
            --glass-shadow: 0 14px 38px rgba(0, 0, 0, 0.48), 0 1px 3px rgba(0, 0, 0, 0.28);
            --fg: #eef1f7;
            --muted: #939cad;
            --hover: rgba(255, 255, 255, 0.10);
            --active-bg: rgba(96, 165, 250, 0.20);
            --accent: #60a5fa;
            --ok: #4ade80;
            --checker-a: #161922;
            --checker-b: #1e222d;
            --img-shadow: 0 20px 52px rgba(0, 0, 0, 0.48), 0 0 0 0.5px rgba(255, 255, 255, 0.07);
          }
        }
        \(sharedViewerCSS)
        body { background: var(--surface); color: var(--fg); }

        #stage {
          position: fixed; inset: 0; overflow: hidden; cursor: grab; touch-action: none;
          transition: background-color 200ms ease;
        }
        #stage.dragging { cursor: grabbing; }
        #stage.bg-checker {
          background-image:
            linear-gradient(45deg, var(--checker-a) 25%, transparent 25%),
            linear-gradient(-45deg, var(--checker-a) 25%, transparent 25%),
            linear-gradient(45deg, transparent 75%, var(--checker-a) 75%),
            linear-gradient(-45deg, transparent 75%, var(--checker-a) 75%);
          background-size: 16px 16px;
          background-position: 0 0, 0 8px, 8px -8px, -8px 0;
          background-color: var(--checker-b);
        }
        #stage.bg-dark { background: #0a0c10; }
        #stage.bg-light { background: #f3f4f6; }

        .stage-img {
          position: absolute; top: 0; left: 0;
          transform-origin: 50% 50%;
          will-change: transform;
          max-width: none; max-height: none;
          box-shadow: var(--img-shadow);
          pointer-events: none;
          -webkit-user-drag: none;
        }
        .stage-img.pixelated { image-rendering: pixelated; }

        /* Elastic Before/After Compare Overlay */
        #before-clip {
          position: fixed; inset: 0; overflow: hidden;
          pointer-events: none; display: none; z-index: 3;
        }
        #before-clip.show { display: block; }
        #split-svg {
          position: fixed; inset: 0; width: 100%; height: 100%;
          pointer-events: none; display: none; z-index: 7; overflow: visible;
          filter: drop-shadow(0 0 6px rgba(0, 0, 0, 0.45));
        }
        #split-svg.show { display: block; }
        #split-line { fill: none; stroke: rgba(255, 255, 255, 0.94); stroke-width: 2; }
        #split-handle {
          position: fixed; top: 0; bottom: 0; width: 44px; margin-left: -22px;
          cursor: ew-resize; display: none; z-index: 8; touch-action: none;
        }
        #split-handle.show { display: block; }
        #split-knob {
          position: absolute; left: 50%; top: 50%;
          width: 36px; height: 36px; margin-left: -18px; margin-top: -18px;
          border-radius: 50%;
          background: rgba(255, 255, 255, 0.94); color: #11141c;
          display: grid; place-items: center;
          box-shadow: 0 4px 16px rgba(0, 0, 0, 0.34), 0 0 0 1px rgba(0, 0, 0, 0.08);
          transition: transform 220ms var(--spring);
        }
        #split-handle:hover #split-knob { transform: scale(1.08); }
        #split-handle.held #split-knob { transform: scale(0.90); }

        .diff-tag {
          position: fixed; top: 14px; padding: 4px 11px; border-radius: 999px;
          background: rgba(18, 20, 26, 0.56); border: 1px solid rgba(255, 255, 255, 0.14);
          -webkit-backdrop-filter: blur(12px) saturate(150%); backdrop-filter: blur(12px) saturate(150%);
          font-size: 11px; font-weight: 600; color: #fff; letter-spacing: 0.01em;
          display: none; z-index: 9; pointer-events: none;
          transition: opacity 120ms ease;
        }
        .diff-tag.show { display: inline-block; }
        .diff-tag.off { opacity: 0; }
        #tag-before { left: 14px; }
        #tag-after { right: 14px; }

        /* Chrome visibility choreography */
        .chrome { transition: opacity 220ms var(--ease), transform 220ms var(--ease); }
        body.idle .chrome { opacity: 0; pointer-events: none; }
        body.idle #hud { transform: translateX(-50%) translateY(6px); }
        body.idle #meta-pill { transform: translateY(-4px); }

        /* Top-left whisper meta pill */
        #meta-pill {
          position: fixed; top: 12px; left: 12px; z-index: 10;
          display: inline-flex; align-items: center; gap: 7px;
          padding: 4px 10px; border-radius: 10px;
          background: var(--glass-bg); border: 1px solid var(--glass-border);
          box-shadow: var(--glass-rim), 0 4px 14px rgba(0, 0, 0, 0.12);
          -webkit-backdrop-filter: blur(18px) saturate(160%); backdrop-filter: blur(18px) saturate(160%);
          font-size: 11px; font-weight: 500; color: var(--muted);
          font-variant-numeric: tabular-nums; pointer-events: none;
        }
        #meta-pill.shifted { top: 44px; }
        .meta-dot { width: 3px; height: 3px; border-radius: 50%; background: var(--muted); opacity: 0.45; }
        #nav-idx { color: var(--fg); font-weight: 600; }

        /* Edge sibling chevrons */
        .edge-nav {
          position: fixed; top: 50%; transform: translateY(-50%); z-index: 10;
          width: 34px; height: 34px; border-radius: 50%;
          border: 1px solid var(--glass-border);
          background: var(--glass-bg); color: var(--fg);
          box-shadow: var(--glass-rim), var(--glass-shadow);
          -webkit-backdrop-filter: blur(16px) saturate(160%); backdrop-filter: blur(16px) saturate(160%);
          display: grid; place-items: center; cursor: pointer;
          opacity: 0.72; transition: opacity 180ms ease, transform 180ms var(--spring), background-color 150ms ease;
        }
        .edge-nav:hover { opacity: 1; transform: translateY(-50%) scale(1.06); }
        .edge-nav:active { transform: translateY(-50%) scale(0.94); }
        .edge-nav:disabled { opacity: 0 !important; pointer-events: none; }
        #edge-prev { left: 12px; }
        #edge-next { right: 12px; }

        /* Bottom Concentric Floating Dock (outer 16px, pad 4px -> inner 12px) */
        #hud {
          position: fixed; left: 50%; bottom: 14px; transform: translateX(-50%);
          display: inline-flex; align-items: center; gap: 2px;
          padding: 4px; border-radius: 16px;
          background: var(--glass-bg); border: 1px solid var(--glass-border);
          box-shadow: var(--glass-rim), var(--glass-shadow);
          -webkit-backdrop-filter: blur(22px) saturate(170%); backdrop-filter: blur(22px) saturate(170%);
          max-width: calc(100vw - 20px); z-index: 12;
        }
        .sep { width: 1px; height: 16px; background: var(--glass-border); margin: 0 3px; flex-shrink: 0; }
        .ibtn { height: 30px; min-width: 30px; padding: 0 7px; border-radius: 12px; gap: 5px; }
        .ibtn.active { background: var(--active-bg); color: var(--accent); font-weight: 600; }
        .ibtn.ok { color: var(--ok); }
        #zoom-btn {
          min-width: 48px; font-variant-numeric: tabular-nums;
          font-family: ui-monospace, "SF Mono", Menlo, monospace; font-size: 11px;
        }
        #diff-group { display: inline-flex; align-items: center; gap: 2px; }

        /* Animated Copy -> Check icon */
        .copy-ico .chk { stroke-dasharray: 20; stroke-dashoffset: 20; opacity: 0; transition: stroke-dashoffset 240ms var(--ease), opacity 140ms ease; }
        .copy-ico .pages { transition: opacity 150ms ease, transform 180ms var(--ease); transform-origin: center; }
        .ibtn.copied .copy-ico .pages { opacity: 0; transform: scale(0.72); }
        .ibtn.copied .copy-ico .chk { opacity: 1; stroke-dashoffset: 0; }

        /* Filmstrip drawer */
        #filmstrip {
          position: fixed; left: 50%; bottom: 60px; transform: translateX(-50%) translateY(8px);
          display: flex; align-items: center; gap: 6px;
          padding: 6px; border-radius: 14px;
          background: var(--glass-bg); border: 1px solid var(--glass-border);
          box-shadow: var(--glass-rim), var(--glass-shadow);
          -webkit-backdrop-filter: blur(22px) saturate(170%); backdrop-filter: blur(22px) saturate(170%);
          max-width: min(560px, calc(100vw - 24px)); overflow-x: auto; scrollbar-width: none;
          opacity: 0; pointer-events: none; z-index: 11;
          transition: opacity 200ms var(--ease), transform 220ms var(--ease);
        }
        #filmstrip::-webkit-scrollbar { display: none; }
        #filmstrip.open { opacity: 1; pointer-events: auto; transform: translateX(-50%) translateY(0); }
        .thumb {
          width: 44px; height: 44px; flex-shrink: 0; border-radius: 9px; overflow: hidden;
          border: 1.5px solid transparent; padding: 0; background: rgba(128,128,128,0.14);
          cursor: pointer; transition: transform 160ms var(--spring), border-color 140ms ease;
        }
        .thumb:hover { transform: scale(1.06); }
        .thumb.active { border-color: var(--accent); box-shadow: 0 0 0 2px var(--active-bg); }
        .thumb img { width: 100%; height: 100%; object-fit: cover; display: block; pointer-events: none; }

        /* Shortcuts cheat-sheet popover */
        #help-pop {
          position: fixed; left: 50%; bottom: 60px; transform: translateX(-50%) translateY(6px);
          width: min(310px, calc(100vw - 24px));
          padding: 10px 12px; border-radius: 14px;
          background: var(--glass-bg); border: 1px solid var(--glass-border);
          box-shadow: var(--glass-rim), var(--glass-shadow);
          -webkit-backdrop-filter: blur(24px) saturate(170%); backdrop-filter: blur(24px) saturate(170%);
          font-size: 11.5px; color: var(--fg); z-index: 15;
          opacity: 0; pointer-events: none;
          transition: opacity 180ms var(--ease), transform 180ms var(--ease);
        }
        #help-pop.open { opacity: 1; pointer-events: auto; transform: translateX(-50%) translateY(0); }
      </style>
      <style id="rexstage-custom">\(customCSS)</style>
    </head>
    <body>
      <div id="stage">
        <img id="img" class="stage-img" alt="" decoding="async" />
        <div id="before-clip"><img id="img-before" class="stage-img" alt="" decoding="async" /></div>
      </div>

      <svg id="split-svg" aria-hidden="true"><path id="split-line" d="" /></svg>
      <div id="split-handle" role="slider" aria-label="Before and After Compare" aria-valuemin="0" aria-valuemax="100" aria-valuenow="50">
        <div id="split-knob">
          <svg width="15" height="10" viewBox="0 0 16 10" fill="none" stroke="currentColor" stroke-width="1.9" stroke-linecap="round" stroke-linejoin="round">
            <path d="M5 1 1 5l4 4M11 1l4 4-4 4" />
          </svg>
        </div>
      </div>
      <div id="tag-before" class="diff-tag">Before</div>
      <div id="tag-after" class="diff-tag">After</div>

      <div id="meta-pill" class="chrome">
        <span id="nav-idx" class="hidden">1/1</span>
        <span id="nav-dot" class="meta-dot hidden"></span>
        <span id="dims">…</span>
        <span class="meta-dot"></span>
        <span id="fsize"></span>
      </div>

      <button id="edge-prev" class="edge-nav chrome hidden" title="Previous image (←)" aria-label="Previous image">
        <svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="m15 18-6-6 6-6"/></svg>
      </button>
      <button id="edge-next" class="edge-nav chrome hidden" title="Next image (→)" aria-label="Next image">
        <svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="m9 18 6-6-6-6"/></svg>
      </button>

      <div id="filmstrip" aria-label="Folder images"></div>

      <div id="help-pop" role="dialog" aria-label="Keyboard shortcuts">
        <div class="help-title">Image Shortcuts</div>
        <div class="help-grid">
          <span>Fit / Actual 1:1</span><span><kbd>0</kbd> <kbd>1</kbd> <kbd>Space</kbd></span>
          <span>Zoom In / Out</span><span><kbd>+</kbd> <kbd>-</kbd> <kbd>Scroll</kbd></span>
          <span>Rotate 90°</span><span><kbd>R</kbd> <kbd>⇧R</kbd></span>
          <span>Backdrop (Grid/Dark/Light)</span><span><kbd>C</kbd></span>
          <span>Copy Image</span><span><kbd>Y</kbd></span>
          <span>Previous / Next Image</span><span><kbd>←</kbd> <kbd>→</kbd></span>
          <span>Toggle Filmstrip</span><span><kbd>G</kbd></span>
          <span>Cycle Diff / Hold Blink</span><span><kbd>D</kbd> <kbd>B</kbd></span>
        </div>
      </div>

      <div id="hud" class="chrome" role="toolbar" aria-label="Image controls">
        <button class="ibtn" id="zout-btn" title="Zoom out (-)" aria-label="Zoom out">
          <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round"><path d="M5 12h14"/></svg>
        </button>
        <button class="ibtn" id="zoom-btn" title="Toggle Fit / 100% (0 / 1)">100%</button>
        <button class="ibtn" id="zin-btn" title="Zoom in (+)" aria-label="Zoom in">
          <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round"><path d="M12 5v14M5 12h14"/></svg>
        </button>
        <span class="sep"></span>
        <button class="ibtn" id="rot-btn" title="Rotate 90° (R)" aria-label="Rotate">
          <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="M21 12a9 9 0 1 1-3-6.7L21 8"/><path d="M21 3v5h-5"/></svg>
        </button>
        <button class="ibtn" id="bg-btn" title="Cycle backdrop (C)" aria-label="Backdrop">
          <svg id="bg-ico" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"></svg>
        </button>
        <button class="ibtn" id="copy-btn" title="Copy image to clipboard (Y)" aria-label="Copy image">
          <svg class="copy-ico" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round">
            <g class="pages">
              <rect x="9" y="9" width="11" height="11" rx="2.2"/>
              <path d="M5 15H4.2A2.2 2.2 0 0 1 2 12.8V4.2A2.2 2.2 0 0 1 4.2 2h8.6A2.2 2.2 0 0 1 15 4.2V5"/>
            </g>
            <path class="chk" d="M5 12.5 9.8 17.2 19.5 7.5" stroke-width="2.1"/>
          </svg>
        </button>
        <span id="diff-group" class="hidden">
          <span class="sep"></span>
          <button class="ibtn" id="diff-btn" title="Cycle Diff: Split / Before / Latest (D) · Hold B to blink">
            <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><rect x="3" y="4" width="18" height="16" rx="2.5"/><path d="M12 4v16"/></svg>
            <span id="diff-label">Diff</span>
          </button>
        </span>
        <button class="ibtn hidden" id="strip-btn" title="Toggle filmstrip (G)" aria-label="Filmstrip">
          <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><rect x="3" y="5" width="18" height="14" rx="2"/><path d="M7 5v14M17 5v14M3 9.5h4M3 14.5h4M17 9.5h4M17 14.5h4"/></svg>
        </button>
        <span class="sep"></span>
        <button class="ibtn" id="help-btn" title="Shortcuts (?)" aria-label="Shortcuts">
          <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><circle cx="12" cy="12" r="9"/><path d="M9.5 9.5a2.5 2.5 0 0 1 4.8.8c0 1.6-2.3 2-2.3 3.4"/><circle cx="12" cy="17.2" r="0.7" fill="currentColor" stroke="none"/></svg>
        </button>
      </div>

      <div id="error">Unable to render image.</div>
      <div id="toast"></div>

      <script>
        const CFG = \(cfg);
        \(sharedViewerJS)
        const stage = document.getElementById('stage');
        const img = document.getElementById('img');
        const imgBefore = document.getElementById('img-before');
        const beforeClip = document.getElementById('before-clip');
        const splitSvg = document.getElementById('split-svg');
        const splitLine = document.getElementById('split-line');
        const splitHandle = document.getElementById('split-handle');
        const tagBefore = document.getElementById('tag-before');
        const tagAfter = document.getElementById('tag-after');
        const metaPill = document.getElementById('meta-pill');
        const navIdx = document.getElementById('nav-idx');
        const navDot = document.getElementById('nav-dot');
        const dimsEl = document.getElementById('dims');
        const sizeEl = document.getElementById('fsize');
        const edgePrev = document.getElementById('edge-prev');
        const edgeNext = document.getElementById('edge-next');
        const hud = document.getElementById('hud');
        const zoomBtn = document.getElementById('zoom-btn');
        const bgIco = document.getElementById('bg-ico');
        const copyBtn = document.getElementById('copy-btn');
        const diffGroup = document.getElementById('diff-group');
        const diffBtn = document.getElementById('diff-btn');
        const diffLabel = document.getElementById('diff-label');
        const stripBtn = document.getElementById('strip-btn');
        const filmstrip = document.getElementById('filmstrip');
        const helpBtn = document.getElementById('help-btn');
        const helpPop = document.getElementById('help-pop');
        const errEl = document.getElementById('error');

        let siblings = [];
        let sibIndex = -1;
        let current = { name: CFG.name, path: CFG.path, url: CFG.url, size: CFG.size };
        let currentBlobUrl = null;
        let prevBlobUrl = null;
        let prevLabel = CFG.beforeName || 'Before';
        let diffMode = 'latest'; // 'latest' | 'split' | 'prev'
        let scale = 1, cx = 0, cy = 0, rotation = 0, fitMode = true;
        let natW = 0, natH = 0, beforeNatW = 0, beforeNatH = 0;
        const bgModes = ['checker', 'dark', 'light'];
        let bgIdx = Math.max(0, bgModes.indexOf(CFG.defaultBg));
        let activePop = null, hudHover = false;
        let loadSeq = 0, loadAbort = null;

        // Elastic Split Compare physics
        let splitRatio = 0.5;
        const splitSpring = { cur: 0.5, target: null, endX: 0.5, endV: 0, raf: 0 };
        let splitDrag = null;

        const showToast = createToast(document.getElementById('toast'));
        const wakeChrome = createChromeWaker(() => !hudHover && !activePop && !splitDrag, CFG.hudAutoHide);

        function setPopover(name) {
          activePop = (activePop === name) ? null : name;
          const isHelp = activePop === 'help';
          const isStrip = activePop === 'strip';
          helpPop.classList.toggle('open', isHelp);
          helpBtn.classList.toggle('active', isHelp);
          filmstrip.classList.toggle('open', isStrip);
          stripBtn.classList.toggle('active', isStrip);
          if (isStrip) updateMeta();
        }

        const BG_ICONS = {
          checker: '<rect x="3" y="3" width="18" height="18" rx="3"/><path d="M9 3v18M15 3v18M3 9h18M3 15h18"/>',
          dark: '<path d="M21 12.8A9 9 0 1 1 11.2 3a7 7 0 0 0 9.8 9.8z"/>',
          light: '<circle cx="12" cy="12" r="4"/><path d="M12 2v2M12 20v2M4.9 4.9l1.4 1.4M17.7 17.7l1.4 1.4M2 12h2M20 12h2M6.3 17.7l-1.4 1.4M19.1 4.9l-1.4 1.4"/>',
        };

        function applyBg() {
          const mode = bgModes[bgIdx];
          stage.classList.remove('bg-checker', 'bg-dark', 'bg-light');
          stage.classList.add('bg-' + mode);
          bgIco.innerHTML = BG_ICONS[mode];
        }

        function renderSplitFrame(p, bendPx) {
          const w = window.innerWidth, h = window.innerHeight;
          const x = p * w;
          const top = x - bendPx;
          const curve = `M ${top.toFixed(1)} 0 Q ${(x + bendPx).toFixed(1)} ${(h / 2).toFixed(1)} ${top.toFixed(1)} ${h}`;
          const cut = `path("M 0 0 L ${top.toFixed(1)} 0 Q ${(x + bendPx).toFixed(1)} ${(h / 2).toFixed(1)} ${top.toFixed(1)} ${h} L 0 ${h} Z")`;
          splitSvg.setAttribute('viewBox', `0 0 ${w} ${h}`);
          splitLine.setAttribute('d', curve);
          beforeClip.style.clipPath = cut;
          splitHandle.style.left = x.toFixed(1) + 'px';
          splitHandle.setAttribute('aria-valuenow', String(Math.round(p * 100)));
          tagBefore.classList.toggle('off', p < 0.22);
          tagAfter.classList.toggle('off', p > 0.78);
        }

        function runSplitLoop() {
          if (splitSpring.raf) return;
          let prev = performance.now();
          const step = (now) => {
            const dt = clamp((now - prev) / 1000, 0.001, 0.033);
            prev = now;
            if (splitSpring.target !== null) {
              splitSpring.cur += (splitSpring.target - splitSpring.cur) * (1 - Math.pow(0.0004, dt));
              if (Math.abs(splitSpring.target - splitSpring.cur) < 0.0005) {
                splitSpring.cur = splitSpring.target;
                splitSpring.target = null;
              }
            }
            splitSpring.endV += ((splitSpring.cur - splitSpring.endX) * 620 - splitSpring.endV * 44) * dt;
            splitSpring.endX += splitSpring.endV * dt;
            splitRatio = splitSpring.cur;
            const bend = clamp((splitSpring.cur - splitSpring.endX) * window.innerWidth * 0.45, -14, 14);
            if (diffMode === 'split' && prevBlobUrl) renderSplitFrame(splitSpring.cur, bend);
            const still = splitSpring.target === null
              && Math.abs(splitSpring.cur - splitSpring.endX) < 0.0006
              && Math.abs(splitSpring.endV) < 0.002;
            if (still) {
              splitSpring.endX = splitSpring.cur;
              splitSpring.endV = 0;
              if (diffMode === 'split' && prevBlobUrl) renderSplitFrame(splitSpring.cur, 0);
              splitSpring.raf = 0;
              return;
            }
            splitSpring.raf = requestAnimationFrame(step);
          };
          splitSpring.raf = requestAnimationFrame(step);
        }

        function glideSplit(to) {
          splitSpring.target = clamp(to, 0, 1);
          runSplitLoop();
        }

        function placeSplit(v) {
          splitSpring.target = null;
          splitSpring.cur = clamp(v, 0, 1);
          splitRatio = splitSpring.cur;
          renderSplitFrame(splitSpring.cur, clamp((splitSpring.cur - splitSpring.endX) * window.innerWidth * 0.45, -14, 14));
          runSplitLoop();
        }

        function applyDiffUI() {
          const hasPrev = Boolean(prevBlobUrl);
          diffGroup.classList.toggle('hidden', !hasPrev);
          if (!hasPrev) diffMode = 'latest';
          const isSplit = hasPrev && diffMode === 'split';
          const isPrev = hasPrev && diffMode === 'prev';
          beforeClip.classList.toggle('show', isSplit || isPrev);
          splitSvg.classList.toggle('show', isSplit);
          splitHandle.classList.toggle('show', isSplit);
          tagBefore.classList.toggle('show', isSplit || isPrev);
          tagAfter.classList.toggle('show', isSplit);
          metaPill.classList.toggle('shifted', isSplit || isPrev);
          tagBefore.textContent = isPrev ? `Before · ${prevLabel}` : prevLabel;
          tagAfter.textContent = CFG.beforeUrl ? current.name : 'Latest';
          if (isSplit) {
            renderSplitFrame(splitRatio, 0);
            diffLabel.textContent = 'Split';
            diffBtn.classList.add('active');
          } else if (isPrev) {
            beforeClip.style.clipPath = 'none';
            tagBefore.classList.remove('off');
            diffLabel.textContent = 'Before';
            diffBtn.classList.add('active');
          } else {
            diffLabel.textContent = 'Diff';
            diffBtn.classList.remove('active');
          }
        }

        function cycleDiff() {
          if (!prevBlobUrl) return;
          const order = ['split', 'prev', 'latest'];
          diffMode = order[(order.indexOf(diffMode) + 1) % order.length];
          Sound.tap();
          applyDiffUI();
        }

        function applyTransform() {
          img.style.transform = `translate3d(${cx - natW / 2}px, ${cy - natH / 2}px, 0) scale(${scale}) rotate(${rotation}deg)`;
          const bw = beforeNatW || natW, bh = beforeNatH || natH;
          imgBefore.style.transform = `translate3d(${cx - bw / 2}px, ${cy - bh / 2}px, 0) scale(${scale}) rotate(${rotation}deg)`;
          img.classList.toggle('pixelated', scale >= 3);
          imgBefore.classList.toggle('pixelated', scale >= 3);
          zoomBtn.textContent = Math.round(scale * 100) + '%';
        }

        function fitToPane() {
          if (!natW || !natH) return;
          const pad = 28;
          const odd = Math.abs(rotation) % 180 === 90;
          const effW = odd ? natH : natW;
          const effH = odd ? natW : natH;
          const vw = Math.max(40, stage.clientWidth - pad * 2);
          const vh = Math.max(40, stage.clientHeight - pad * 2 - 48);
          const s = Math.min(vw / effW, vh / effH, 1);
          scale = s > 0 ? s : 1;
          cx = stage.clientWidth / 2;
          cy = stage.clientHeight / 2;
          fitMode = true;
          applyTransform();
        }

        function actualPixels() {
          if (!natW || !natH) return;
          scale = 1;
          cx = stage.clientWidth / 2;
          cy = stage.clientHeight / 2;
          fitMode = false;
          applyTransform();
        }

        function zoomAt(factor, mx, my) {
          const next = clamp(scale * factor, 0.05, 32);
          const ratio = next / scale;
          cx = mx - (mx - cx) * ratio;
          cy = my - (my - cy) * ratio;
          scale = next;
          fitMode = false;
          applyTransform();
        }

        function rotateBy(deg) {
          rotation = (rotation + deg + 360) % 360;
          Sound.tap();
          if (fitMode) fitToPane(); else applyTransform();
        }

        async function copyCurrentImage() {
          const showPrev = diffMode === 'prev' && Boolean(prevBlobUrl);
          const srcImg = showPrev ? imgBefore : img;
          const w = showPrev ? (beforeNatW || natW) : natW;
          const h = showPrev ? (beforeNatH || natH) : natH;
          if (!w || !h) return;
          Sound.tap();
          const bridge = window.webkit?.messageHandlers?.rexstage;
          const ext = (current.name.split('.').pop() || '').toLowerCase();
          const needsCanvas = showPrev || (rotation % 360 !== 0) || ext === 'svg' || Boolean(CFG.beforeUrl);

          const renderCanvas = () => {
            const odd = Math.abs(rotation) % 180 === 90;
            const dpr = ext === 'svg' ? 2 : 1;
            const c = document.createElement('canvas');
            c.width = Math.round((odd ? h : w) * dpr);
            c.height = Math.round((odd ? w : h) * dpr);
            const g = c.getContext('2d');
            g.translate(c.width / 2, c.height / 2);
            g.rotate((rotation * Math.PI) / 180);
            g.drawImage(srcImg, -(w * dpr) / 2, -(h * dpr) / 2, w * dpr, h * dpr);
            return c;
          };

          if (bridge) {
            if (needsCanvas) {
              try {
                bridge.postMessage({ type: 'copyImage', dataUrl: renderCanvas().toDataURL('image/png') });
              } catch {
                bridge.postMessage({ type: 'copyImage', path: current.path });
              }
            } else {
              bridge.postMessage({ type: 'copyImage', path: current.path });
            }
          } else {
            try {
              const blob = await new Promise((res, rej) => renderCanvas().toBlob(b => b ? res(b) : rej(), 'image/png'));
              await navigator.clipboard.write([new ClipboardItem({ 'image/png': blob })]);
              showToast('Image copied');
            } catch {
              showToast('Copy unavailable in browser');
              return;
            }
          }
          copyBtn.classList.add('copied', 'ok');
          setTimeout(() => copyBtn.classList.remove('copied', 'ok'), 1200);
        }

        function updateMeta() {
          dimsEl.textContent = (natW && natH) ? `${natW} × ${natH}` : '…';
          sizeEl.textContent = fmtBytes(current.size);
          document.title = CFG.beforeName ? `${CFG.beforeName} ↔ ${current.name}` : current.name;
          const multi = siblings.length > 1;
          navIdx.classList.toggle('hidden', !multi);
          navDot.classList.toggle('hidden', !multi);
          edgePrev.classList.toggle('hidden', !multi);
          edgeNext.classList.toggle('hidden', !multi);
          stripBtn.classList.toggle('hidden', !multi);
          if (multi) {
            navIdx.textContent = `${sibIndex + 1} / ${siblings.length}`;
            edgePrev.disabled = sibIndex <= 0;
            edgeNext.disabled = sibIndex >= siblings.length - 1;
            Array.from(filmstrip.children).forEach((el, i) => {
              el.classList.toggle('active', i === sibIndex);
              if (i === sibIndex && activePop === 'strip') {
                el.scrollIntoView({ behavior: 'smooth', inline: 'center', block: 'nearest' });
              }
            });
          }
        }

        function renderFilmstrip() {
          filmstrip.textContent = '';
          siblings.forEach((s, idx) => {
            const b = document.createElement('button');
            b.className = 'thumb' + (idx === sibIndex ? ' active' : '');
            b.title = s.name;
            const ti = document.createElement('img');
            ti.loading = 'lazy';
            ti.decoding = 'async';
            ti.src = s.url;
            b.appendChild(ti);
            b.onclick = () => selectSibling(idx);
            filmstrip.appendChild(b);
          });
        }

        function setBeforeBlob(url, label, bw, bh) {
          if (prevBlobUrl && prevBlobUrl !== url && prevBlobUrl !== currentBlobUrl) {
            URL.revokeObjectURL(prevBlobUrl);
          }
          prevBlobUrl = url;
          prevLabel = label || 'Before';
          beforeNatW = bw || 0;
          beforeNatH = bh || 0;
          if (url) imgBefore.src = url;
          else imgBefore.removeAttribute('src');
          applyDiffUI();
        }

        async function fetchBlobUrl(url, signal) {
          const res = await fetch(url, { cache: 'no-store', signal });
          if (!res.ok) throw new Error('HTTP ' + res.status);
          const blob = await res.blob();
          return URL.createObjectURL(blob);
        }

        async function loadImage(url, opts = {}) {
          const seq = ++loadSeq;
          if (loadAbort) loadAbort.abort();
          loadAbort = new AbortController();
          const preserveView = Boolean(opts.preserveView);
          const keepPrevious = Boolean(opts.keepPrevious);
          errEl.style.display = 'none';
          let nextBlob = null;
          try {
            nextBlob = await fetchBlobUrl(bustUrl(url), loadAbort.signal);
            if (seq !== loadSeq) {
              URL.revokeObjectURL(nextBlob);
              return false;
            }
            const probe = new Image();
            await new Promise((resolve, reject) => {
              probe.onload = resolve;
              probe.onerror = reject;
              probe.src = nextBlob;
            });
            if (seq !== loadSeq) {
              URL.revokeObjectURL(nextBlob);
              return false;
            }
            const oldW = natW, oldH = natH;
            if (keepPrevious && currentBlobUrl) {
              setBeforeBlob(currentBlobUrl, 'Previous', oldW, oldH);
            } else if (!keepPrevious && !CFG.beforeUrl) {
              if (currentBlobUrl) URL.revokeObjectURL(currentBlobUrl);
              setBeforeBlob(null, 'Before', 0, 0);
            } else if (currentBlobUrl && currentBlobUrl !== prevBlobUrl) {
              URL.revokeObjectURL(currentBlobUrl);
            }
            currentBlobUrl = nextBlob;
            img.src = nextBlob;
            natW = probe.naturalWidth || probe.width;
            natH = probe.naturalHeight || probe.height;
            if (!preserveView || fitMode) fitToPane(); else applyTransform();
            updateMeta();
            applyDiffUI();
            return true;
          } catch (err) {
            if (nextBlob && nextBlob !== currentBlobUrl && nextBlob !== prevBlobUrl) {
              URL.revokeObjectURL(nextBlob);
            }
            if (err && err.name === 'AbortError') return false;
            if (seq === loadSeq) errEl.style.display = 'flex';
            return false;
          }
        }

        async function initCompareBefore() {
          if (!CFG.beforeUrl) return;
          let bUrl = null;
          try {
            bUrl = await fetchBlobUrl(bustUrl(CFG.beforeUrl));
            await new Promise((resolve, reject) => {
              imgBefore.onload = resolve;
              imgBefore.onerror = reject;
              imgBefore.src = bUrl;
            });
            beforeNatW = imgBefore.naturalWidth || imgBefore.width;
            beforeNatH = imgBefore.naturalHeight || imgBefore.height;
            prevBlobUrl = bUrl;
            prevLabel = CFG.beforeName || 'Before';
            diffMode = 'split';
            splitSpring.cur = 0.5;
            splitSpring.endX = 0.5;
            splitRatio = 0.5;
            applyTransform();
            applyDiffUI();
          } catch {
            if (bUrl) URL.revokeObjectURL(bUrl);
          }
        }

        function selectSibling(next) {
          if (!siblings.length || next < 0 || next >= siblings.length || next === sibIndex) return;
          sibIndex = next;
          current = siblings[sibIndex];
          rotation = 0;
          fitMode = true;
          Sound.tap();
          loadImage(current.url, { preserveView: false, keepPrevious: false });
          window.webkit?.messageHandlers?.rexstage?.postMessage({ type: 'selectFile', path: current.path });
        }

        function stepSibling(delta) {
          selectSibling(sibIndex + delta);
        }

        async function loadSiblings() {
          if (!CFG.siblingsUrl) return;
          try {
            const res = await fetch(CFG.siblingsUrl, { cache: 'no-store' });
            if (!res.ok) return;
            const data = await res.json();
            siblings = Array.isArray(data.images) ? data.images : [];
            sibIndex = siblings.findIndex(s => s.path === current.path || s.name === current.name);
            if (sibIndex < 0 && siblings.length) sibIndex = 0;
            if (siblings.length > 1) renderFilmstrip();
            updateMeta();
          } catch {}
        }

        window.__rexstageLiveReload = function(ts, size) {
          if (typeof size === 'number' && size >= 0) current.size = size;
          loadImage(current.url, { preserveView: true, keepPrevious: !CFG.beforeUrl }).then((ok) => {
            if (ok) showToast(prevBlobUrl ? 'Updated · press D to Diff' : 'Live Updated');
          });
          loadSiblings();
        };

        window.__rexstageToast = showToast;
        window.__rexstageContext = function() {
          return {
            dims: (natW && natH) ? `${natW} × ${natH}` : '',
            zoom: Math.round(scale * 100) + '%',
            rotation,
            diffMode,
            hasPrev: Boolean(prevBlobUrl),
            beforeName: CFG.beforeName || '',
          };
        };

        // Pan on stage
        let dragging = false, startX = 0, startY = 0, startCX = 0, startCY = 0;
        stage.addEventListener('pointerdown', e => {
          if (e.button !== 0) return;
          dragging = true;
          stage.classList.add('dragging');
          stage.setPointerCapture(e.pointerId);
          startX = e.clientX; startY = e.clientY; startCX = cx; startCY = cy;
        });
        stage.addEventListener('pointermove', e => {
          wakeChrome();
          if (!dragging) return;
          cx = startCX + (e.clientX - startX);
          cy = startCY + (e.clientY - startY);
          fitMode = false;
          applyTransform();
        });
        function endDrag() { dragging = false; stage.classList.remove('dragging'); }
        stage.addEventListener('pointerup', endDrag);
        stage.addEventListener('pointercancel', endDrag);
        stage.addEventListener('dblclick', () => { if (fitMode) actualPixels(); else fitToPane(); });

        // Elastic Split Compare pointer drag + flick-to-edge
        splitHandle.addEventListener('pointerdown', e => {
          if (e.button !== 0) return;
          e.stopPropagation();
          splitHandle.setPointerCapture(e.pointerId);
          splitHandle.classList.add('held');
          const v = clamp(e.clientX / Math.max(1, window.innerWidth), 0, 1);
          splitDrag = { v: 0, t: performance.now(), last: v };
          glideSplit(v);
        });
        splitHandle.addEventListener('pointermove', e => {
          if (!splitDrag) return;
          const v = clamp(e.clientX / Math.max(1, window.innerWidth), 0, 1);
          const now = performance.now();
          splitDrag.v = (v - splitDrag.last) / Math.max(1, now - splitDrag.t);
          splitDrag.t = now;
          splitDrag.last = v;
          placeSplit(v);
        });
        function endSplit(e) {
          if (!splitDrag) return;
          const d = splitDrag;
          splitDrag = null;
          splitHandle.classList.remove('held');
          try { splitHandle.releasePointerCapture(e.pointerId); } catch {}
          if (performance.now() - d.t < 80 && Math.abs(d.v) > 0.0022) {
            glideSplit(d.v > 0 ? 1 : 0);
          }
          wakeChrome();
        }
        splitHandle.addEventListener('pointerup', endSplit);
        splitHandle.addEventListener('pointercancel', endSplit);

        stage.addEventListener('wheel', e => {
          e.preventDefault();
          const dy = e.deltaMode === 1 ? e.deltaY * 16 : (e.deltaMode === 2 ? e.deltaY * window.innerHeight : e.deltaY);
          const intensity = e.ctrlKey ? 0.012 : 0.0025;
          zoomAt(Math.exp(-dy * intensity), e.clientX, e.clientY);
          wakeChrome();
        }, { passive: false });

        // Dock & overlay interactions
        [hud, filmstrip, helpPop, edgePrev, edgeNext].forEach(el => {
          el.addEventListener('pointerenter', () => { hudHover = true; wakeChrome(); });
          el.addEventListener('pointerleave', () => { hudHover = false; wakeChrome(); });
        });
        document.getElementById('zout-btn').onclick = () => zoomAt(0.8, stage.clientWidth / 2, stage.clientHeight / 2);
        document.getElementById('zin-btn').onclick = () => zoomAt(1.25, stage.clientWidth / 2, stage.clientHeight / 2);
        zoomBtn.onclick = () => { if (fitMode) actualPixels(); else fitToPane(); };
        document.getElementById('rot-btn').onclick = () => rotateBy(90);
        document.getElementById('bg-btn').onclick = () => { bgIdx = (bgIdx + 1) % bgModes.length; Sound.tap(); applyBg(); };
        copyBtn.onclick = copyCurrentImage;
        diffBtn.onclick = cycleDiff;
        edgePrev.onclick = () => stepSibling(-1);
        edgeNext.onclick = () => stepSibling(1);
        stripBtn.onclick = () => setPopover('strip');
        helpBtn.onclick = () => setPopover('help');

        // Hold B to blink-peek Previous, or quick tap to toggle
        let blinkDownAt = 0, blinkPrevMode = 'latest';
        function restoreBlinkIfHeld(force) {
          if (blinkDownAt <= 0) return;
          const held = performance.now() - blinkDownAt;
          blinkDownAt = 0;
          if ((force || held > 220) && prevBlobUrl) {
            diffMode = blinkPrevMode;
            applyDiffUI();
          }
        }
        window.addEventListener('keydown', e => {
          if (e.metaKey || e.ctrlKey || e.altKey) return;
          wakeChrome();
          switch (e.key) {
            case '0': e.preventDefault(); fitToPane(); break;
            case '1': e.preventDefault(); actualPixels(); break;
            case ' ': e.preventDefault(); if (fitMode) actualPixels(); else fitToPane(); break;
            case '+': case '=': e.preventDefault(); zoomAt(1.25, stage.clientWidth / 2, stage.clientHeight / 2); break;
            case '-': e.preventDefault(); zoomAt(0.8, stage.clientWidth / 2, stage.clientHeight / 2); break;
            case 'r': e.preventDefault(); rotateBy(90); break;
            case 'R': e.preventDefault(); rotateBy(-90); break;
            case 'y': case 'Y': e.preventDefault(); copyCurrentImage(); break;
            case 'g': case 'G': if (siblings.length > 1) { e.preventDefault(); setPopover('strip'); } break;
            case '?': e.preventDefault(); setPopover('help'); break;
            case 'Escape': if (activePop) setPopover(null); break;
            case 'ArrowLeft':
              e.preventDefault();
              if (diffMode === 'split' && prevBlobUrl && siblings.length <= 1) glideSplit(splitRatio - 0.1);
              else stepSibling(-1);
              break;
            case 'ArrowRight':
              e.preventDefault();
              if (diffMode === 'split' && prevBlobUrl && siblings.length <= 1) glideSplit(splitRatio + 0.1);
              else stepSibling(1);
              break;
            case 'c': case 'C': e.preventDefault(); bgIdx = (bgIdx + 1) % bgModes.length; Sound.tap(); applyBg(); break;
            case 'd': case 'D': e.preventDefault(); cycleDiff(); break;
            case 'b': case 'B':
              if (prevBlobUrl && !e.repeat) {
                e.preventDefault();
                blinkDownAt = performance.now();
                blinkPrevMode = diffMode;
                diffMode = diffMode === 'prev' ? 'latest' : 'prev';
                applyDiffUI();
              }
              break;
          }
        });
        window.addEventListener('keyup', e => {
          if (e.key === 'b' || e.key === 'B') restoreBlinkIfHeld(false);
        });
        window.addEventListener('blur', () => restoreBlinkIfHeld(true));
        window.addEventListener('pagehide', () => {
          if (currentBlobUrl) URL.revokeObjectURL(currentBlobUrl);
          if (prevBlobUrl && prevBlobUrl !== currentBlobUrl) URL.revokeObjectURL(prevBlobUrl);
        });

        window.addEventListener('resize', () => {
          if (fitMode) fitToPane();
          if (diffMode === 'split' && prevBlobUrl) renderSplitFrame(splitRatio, 0);
        });
        window.addEventListener('pointermove', wakeChrome);

        applyBg();
        loadImage(current.url, { preserveView: false, keepPrevious: false });
        initCompareBefore();
        loadSiblings();
        wakeChrome();
      </script>
    </body>
    </html>
    """
  }

  // MARK: - Full-Bleed Cinema Video & Studio Audio Player

  static func mediaHTML(
    filename: String,
    mediaURL: String,
    mimeType: String,
    fileSize: Int64,
    isAudio: Bool
  ) -> String {
    let cfg = ViewerHTML.jsJSON([
      "name": filename,
      "url": mediaURL,
      "mime": mimeType,
      "size": fileSize,
      "isAudio": isAudio,
      "hudAutoHide": config.hudAutoHide,
      "sounds": config.sounds,
    ])
    let title = ViewerHTML.htmlEscape(filename)
    let customCSS = Config.customCSS()
    let mediaTag = isAudio
      ? "<audio id=\"media\" preload=\"auto\"></audio>"
      : "<video id=\"media\" playsinline preload=\"auto\"></video>"

    return """
    <!doctype html>
    <html lang="en">
    <head>
      <meta charset="utf-8" />
      <meta name="viewport" content="width=device-width,initial-scale=1" />
      <title>\(title)</title>
      <style>
        :root {
          --bg: #080a0f;
          --glass-bg: rgba(18, 21, 29, 0.78);
          --glass-border: rgba(255, 255, 255, 0.12);
          --glass-rim: inset 0 1px 0 rgba(255, 255, 255, 0.14);
          --glass-shadow: 0 16px 42px rgba(0, 0, 0, 0.52);
          --fg: #f3f5fa;
          --muted: #98a2b3;
          --hover: rgba(255, 255, 255, 0.11);
          --accent: #60a5fa;
          --accent-bg: rgba(96, 165, 250, 0.22);
          --ease: cubic-bezier(0.22, 1, 0.36, 1);
          --spring: cubic-bezier(0.24, 1.34, 0.38, 1);
        }
        \(sharedViewerCSS)
        html, body { background: var(--bg); color: var(--fg); }
        body.idle { cursor: none; }
        body.audio-mode .video-only { display: none !important; }

        /* Full-bleed viewport */
        #viewport {
          position: fixed; inset: 0;
          display: flex; align-items: center; justify-content: center;
          background: radial-gradient(circle at 50% 42%, #111520 0%, #080a0f 72%);
        }
        video#media {
          width: 100%; height: 100%; object-fit: contain;
          background: transparent; outline: none; display: block;
        }

        /* Subtle protective scrim only when controls are awake */
        #scrim {
          position: fixed; inset: 0; pointer-events: none; z-index: 3;
          background: linear-gradient(to top, rgba(6, 8, 13, 0.62) 0%, rgba(6, 8, 13, 0.14) 26%, transparent 52%);
          opacity: 1; transition: opacity 260ms var(--ease);
        }
        body.idle #scrim { opacity: 0; }

        /* Camera shutter flash on Frame PNG capture */
        #shutter-flash {
          position: fixed; inset: 0; pointer-events: none; z-index: 30;
          background: #fff; opacity: 0; transition: opacity 220ms ease-out;
        }
        #shutter-flash.fire { opacity: 0.38; transition: none; }

        /* Center morphing Play/Pause glass badge */
        #center-badge {
          position: fixed; left: 50%; top: 50%; transform: translate(-50%, -50%) scale(1);
          width: 60px; height: 60px; border-radius: 50%;
          background: rgba(18, 21, 29, 0.56); border: 1px solid rgba(255, 255, 255, 0.16);
          box-shadow: var(--glass-rim), 0 12px 32px rgba(0, 0, 0, 0.42);
          -webkit-backdrop-filter: blur(18px) saturate(160%); backdrop-filter: blur(18px) saturate(160%);
          display: grid; place-items: center; color: #fff;
          pointer-events: none; z-index: 5;
          opacity: 0; transition: opacity 220ms var(--ease), transform 220ms var(--ease);
        }
        body.paused #center-badge { opacity: 0.94; transform: translate(-50%, -50%) scale(1); }
        #center-badge.pulse { opacity: 0.96; transform: translate(-50%, -50%) scale(1.06); }

        /* Studio Audio Card */
        #audio-card {
          display: none; flex-direction: column; align-items: center; gap: 10px;
          padding: clamp(14px, 4vh, 28px) 28px; border-radius: 20px;
          background: rgba(255, 255, 255, 0.045); border: 1px solid rgba(255, 255, 255, 0.09);
          box-shadow: var(--glass-rim), 0 24px 60px rgba(0, 0, 0, 0.45);
          width: min(380px, calc(100vw - 32px)); text-align: center; z-index: 4;
          margin-bottom: 84px;
        }
        #audio-card.show { display: flex; }
        #eq {
          display: flex; align-items: flex-end; justify-content: center; gap: 4px;
          height: 44px; padding: 4px 0;
        }
        .eq-bar {
          width: 3.5px; height: 8px; border-radius: 99px;
          background: linear-gradient(to top, #3b82f6, #93c5fd);
          opacity: 0.45; transform-origin: bottom;
          transition: height 200ms ease, opacity 200ms ease;
        }
        body.playing .eq-bar {
          opacity: 0.92;
          animation: eqBounce var(--dur, 0.9s) ease-in-out var(--del, 0s) infinite alternate;
        }
        @keyframes eqBounce {
          0% { height: 7px; }
          100% { height: var(--peak, 36px); }
        }
        #audio-name { font-size: 14.5px; font-weight: 600; color: #f8fafc; word-break: break-word; line-height: 1.4; }
        #audio-sub { font-size: 11.5px; color: var(--muted); font-variant-numeric: tabular-nums; }

        /* Top-left whisper meta pill */
        #meta-pill {
          position: fixed; top: 12px; left: 12px; z-index: 10;
          padding: 4px 10px; border-radius: 10px;
          background: var(--glass-bg); border: 1px solid var(--glass-border);
          box-shadow: var(--glass-rim), 0 4px 14px rgba(0, 0, 0, 0.25);
          -webkit-backdrop-filter: blur(18px) saturate(160%); backdrop-filter: blur(18px) saturate(160%);
          font-size: 11px; font-weight: 500; color: var(--muted);
          font-variant-numeric: tabular-nums; pointer-events: none;
          transition: opacity 220ms var(--ease), transform 220ms var(--ease);
        }
        body.idle #meta-pill { opacity: 0; transform: translateY(-4px); }

        /* Floating Concentric Cinema Dock */
        #dock {
          position: fixed; left: 50%; bottom: 14px; transform: translateX(-50%);
          width: min(620px, calc(100vw - 20px));
          padding: 8px 11px 6px; border-radius: 18px;
          background: var(--glass-bg); border: 1px solid var(--glass-border);
          box-shadow: var(--glass-rim), var(--glass-shadow);
          -webkit-backdrop-filter: blur(24px) saturate(170%); backdrop-filter: blur(24px) saturate(170%);
          display: flex; flex-direction: column; gap: 3px; z-index: 12;
          transition: opacity 240ms var(--ease), transform 240ms var(--ease);
        }
        body.idle #dock { opacity: 0; transform: translateX(-50%) translateY(10px); pointer-events: none; }

        /* Precision Thickening Scrubber */
        #scrubber {
          position: relative; height: 18px; display: flex; align-items: center;
          cursor: pointer; touch-action: none;
        }
        #time-row {
          display: flex; align-items: center; justify-content: space-between;
          font-family: ui-monospace, "SF Mono", Menlo, monospace;
          font-size: 10.5px; color: var(--muted); font-variant-numeric: tabular-nums;
          line-height: 1; padding: 0 2px 3px;
        }
        #time-cur { color: var(--fg); font-weight: 500; }
        #track {
          position: relative; width: 100%; height: 4px; border-radius: 99px;
          background: rgba(255, 255, 255, 0.16); overflow: hidden;
          transition: height 160ms var(--ease);
        }
        #scrubber:hover #track, #scrubber.scrubbing #track { height: 7px; }
        #buf-bar {
          position: absolute; left: 0; top: 0; bottom: 0; width: 0%;
          background: rgba(255, 255, 255, 0.22); border-radius: 99px;
        }
        #prog-bar {
          position: absolute; left: 0; top: 0; bottom: 0; width: 0%;
          background: linear-gradient(90deg, #60a5fa, #93c5fd); border-radius: 99px;
        }
        #thumb {
          position: absolute; left: 0%; top: 50%; width: 13px; height: 13px;
          margin-left: -6.5px; margin-top: -6.5px; border-radius: 50%;
          background: #fff; box-shadow: 0 2px 8px rgba(0, 0, 0, 0.45);
          transform: scale(0); transition: transform 180ms var(--spring);
          pointer-events: none;
        }
        #scrubber:hover #thumb, #scrubber.scrubbing #thumb { transform: scale(1); }
        #scrub-tip {
          position: absolute; bottom: 24px; left: 0; transform: translateX(-50%) translateY(4px);
          padding: 3px 8px; border-radius: 7px;
          background: rgba(14, 17, 24, 0.92); border: 1px solid rgba(255, 255, 255, 0.14);
          font-family: ui-monospace, "SF Mono", Menlo, monospace; font-size: 10.5px; color: #f8fafc;
          font-variant-numeric: tabular-nums; white-space: nowrap; pointer-events: none;
          opacity: 0; transition: opacity 120ms ease, transform 120ms var(--ease);
        }
        #scrub-tip.show { opacity: 1; transform: translateX(-50%) translateY(0); }

        /* Controls row */
        #btn-row { display: flex; align-items: center; justify-content: space-between; gap: 4px; }
        .grp { display: inline-flex; align-items: center; gap: 2px; min-width: 0; }
        .ibtn { height: 28px; min-width: 28px; padding: 0 6px; border-radius: 10px; gap: 4px; }
        .ibtn.active { background: var(--accent-bg); color: var(--accent); font-weight: 600; }
        @media (max-width: 420px) {
          .ibtn { min-width: 26px; padding: 0 4px; }
        }

        /* Hover-expanding volume cluster */
        #vol-wrap {
          display: inline-flex; align-items: center; border-radius: 10px;
          transition: background-color 150ms ease;
        }
        #vol-slider-box {
          width: 0; overflow: hidden; display: flex; align-items: center;
          transition: width 200ms var(--ease), padding 200ms var(--ease);
        }
        #vol-wrap:hover #vol-slider-box, #vol-wrap.dragging #vol-slider-box { width: 64px; padding-right: 7px; }
        #vol-bar {
          position: relative; width: 56px; height: 18px; display: flex; align-items: center; cursor: pointer;
        }
        #vol-track { width: 100%; height: 3.5px; border-radius: 99px; background: rgba(255, 255, 255, 0.20); overflow: hidden; }
        #vol-fill { height: 100%; width: 100%; background: #fff; border-radius: 99px; }

        /* Speed popover */
        #speed-pop {
          position: fixed; bottom: 86px; right: 20px; z-index: 15;
          display: inline-flex; align-items: center; gap: 2px;
          padding: 4px; border-radius: 13px;
          background: var(--glass-bg); border: 1px solid var(--glass-border);
          box-shadow: var(--glass-rim), var(--glass-shadow);
          -webkit-backdrop-filter: blur(24px) saturate(170%); backdrop-filter: blur(24px) saturate(170%);
          opacity: 0; pointer-events: none; transform: translateY(6px) scale(0.97);
          transition: opacity 160ms var(--ease), transform 180ms var(--spring);
        }
        #speed-pop.open { opacity: 1; pointer-events: auto; transform: translateY(0) scale(1); }
        .spd-opt {
          border: none; background: transparent; color: var(--muted);
          height: 26px; padding: 0 8px; border-radius: 9px; cursor: pointer;
          font-family: ui-monospace, "SF Mono", Menlo, monospace; font-size: 11px; font-weight: 500;
          transition: background-color 130ms ease, color 130ms ease, transform 150ms var(--spring);
        }
        .spd-opt:hover { background: var(--hover); color: var(--fg); }
        .spd-opt.active { background: var(--accent-bg); color: var(--accent); font-weight: 650; }

        /* Shortcuts popover */
        #help-pop {
          position: fixed; left: 50%; bottom: 86px; transform: translateX(-50%) translateY(6px);
          width: min(320px, calc(100vw - 24px));
          padding: 10px 12px; border-radius: 14px;
          background: var(--glass-bg); border: 1px solid var(--glass-border);
          box-shadow: var(--glass-rim), var(--glass-shadow);
          -webkit-backdrop-filter: blur(24px) saturate(170%); backdrop-filter: blur(24px) saturate(170%);
          font-size: 11.5px; color: var(--fg); z-index: 15;
          opacity: 0; pointer-events: none;
          transition: opacity 180ms var(--ease), transform 180ms var(--ease);
        }
        #help-pop.open { opacity: 1; pointer-events: auto; transform: translateX(-50%) translateY(0); }
        #toast { color: #fff; }
      </style>
      <style id="rexstage-custom">\(customCSS)</style>
    </head>
    <body class="paused">
      <div id="viewport">
        \(mediaTag)
        <div id="audio-card">
          <div id="eq" aria-hidden="true"></div>
          <div id="audio-name"></div>
          <div id="audio-sub"></div>
        </div>
      </div>

      <div id="scrim" aria-hidden="true"></div>
      <div id="shutter-flash" aria-hidden="true"></div>
      <div id="center-badge" class="video-only" aria-hidden="true">
        <svg id="center-ico" width="26" height="26" viewBox="0 0 24 24" fill="currentColor"></svg>
      </div>

      <div id="meta-pill" class="video-only"></div>

      <div id="speed-pop" role="menu" aria-label="Playback speed"></div>

      <div id="help-pop" role="dialog" aria-label="Player shortcuts">
        <div class="help-title">Player Shortcuts</div>
        <div class="help-grid">
          <span>Play / Pause</span><span><kbd>Space</kbd> <kbd>K</kbd></span>
          <span class="video-only">Step Frame ±1</span><span class="video-only"><kbd>,</kbd> <kbd>.</kbd></span>
          <span>Seek ±5s / ±10s</span><span><kbd>←</kbd> <kbd>→</kbd> <kbd>J</kbd> <kbd>L</kbd></span>
          <span class="video-only">Capture Frame PNG</span><span class="video-only"><kbd>S</kbd></span>
          <span>Playback Speed</span><span><kbd>[</kbd> <kbd>]</kbd></span>
          <span>Volume / Mute</span><span><kbd>↑</kbd> <kbd>↓</kbd> <kbd>M</kbd></span>
          <span>Loop / Fullscreen</span><span><kbd>R</kbd> <kbd>F</kbd></span>
        </div>
      </div>

      <div id="dock" role="region" aria-label="Media controls">
        <div id="scrubber" role="slider" aria-label="Seek" aria-valuemin="0" aria-valuemax="100" aria-valuenow="0" tabindex="0">
          <div id="scrub-tip">00:00.00</div>
          <div id="track">
            <div id="buf-bar"></div>
            <div id="prog-bar"></div>
          </div>
          <div id="thumb"></div>
        </div>
        <div id="time-row">
          <span id="time-cur">00:00.00</span>
          <span id="time-dur">00:00.00</span>
        </div>
        <div id="btn-row">
          <div class="grp">
            <button class="ibtn" id="play-btn" title="Play / Pause (Space)" aria-label="Play or Pause">
              <svg id="play-ico" viewBox="0 0 24 24" fill="currentColor"></svg>
            </button>
            <button class="ibtn video-only" id="step-back" title="Previous frame (,)" aria-label="Previous frame">
              <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.9" stroke-linecap="round" stroke-linejoin="round"><path d="M6 5v14"/><path d="m18 18-8-6 8-6v12z" fill="currentColor"/></svg>
            </button>
            <button class="ibtn video-only" id="step-fwd" title="Next frame (.)" aria-label="Next frame">
              <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.9" stroke-linecap="round" stroke-linejoin="round"><path d="M18 5v14"/><path d="m6 6 8 6-8 6V6z" fill="currentColor"/></svg>
            </button>
            <button class="ibtn video-only" id="frame-btn" title="Capture current frame PNG & copy path (S)" aria-label="Capture Frame PNG">
              <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="M14.5 4h-5L7 7H4a2 2 0 0 0-2 2v9a2 2 0 0 0 2 2h16a2 2 0 0 0 2-2V9a2 2 0 0 0-2-2h-3l-2.5-3z"/><circle cx="12" cy="13" r="3.2"/></svg>
            </button>
          </div>
          <div class="grp">
            <button class="ibtn" id="speed-btn" title="Playback speed ([ / ])" style="font-family:ui-monospace,'SF Mono',Menlo,monospace;font-size:11px;min-width:36px">1×</button>
            <button class="ibtn" id="loop-btn" title="Loop (R)" aria-label="Loop">
              <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="m17 2 4 4-4 4"/><path d="M3 11v-1a4 4 0 0 1 4-4h14"/><path d="m7 22-4-4 4-4"/><path d="M21 13v1a4 4 0 0 1-4 4H3"/></svg>
            </button>
            <div id="vol-wrap">
              <button class="ibtn" id="mute-btn" title="Mute (M)" aria-label="Mute">
                <svg id="vol-ico" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"></svg>
              </button>
              <div id="vol-slider-box">
                <div id="vol-bar" role="slider" aria-label="Volume" aria-valuemin="0" aria-valuemax="100" aria-valuenow="100">
                  <div id="vol-track"><div id="vol-fill"></div></div>
                </div>
              </div>
            </div>
            <button class="ibtn video-only" id="fs-btn" title="Fullscreen (F)" aria-label="Fullscreen">
              <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="M8 3H5a2 2 0 0 0-2 2v3M21 8V5a2 2 0 0 0-2-2h-3M3 16v3a2 2 0 0 0 2 2h3M16 21h3a2 2 0 0 0 2-2v-3"/></svg>
            </button>
            <button class="ibtn" id="help-btn" title="Shortcuts (?)" aria-label="Shortcuts">
              <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><circle cx="12" cy="12" r="9"/><path d="M9.5 9.5a2.5 2.5 0 0 1 4.8.8c0 1.6-2.3 2-2.3 3.4"/><circle cx="12" cy="17.2" r="0.7" fill="currentColor" stroke="none"/></svg>
            </button>
          </div>
        </div>
      </div>

      <div id="error">Unable to play media file.</div>
      <div id="toast"></div>

      <script>
        const CFG = \(cfg);
        \(sharedViewerJS)
        const media = document.getElementById('media');
        const scrubber = document.getElementById('scrubber');
        const bufBar = document.getElementById('buf-bar');
        const progBar = document.getElementById('prog-bar');
        const thumb = document.getElementById('thumb');
        const scrubTip = document.getElementById('scrub-tip');
        const timeCur = document.getElementById('time-cur');
        const timeDur = document.getElementById('time-dur');
        const playBtn = document.getElementById('play-btn');
        const playIco = document.getElementById('play-ico');
        const centerBadge = document.getElementById('center-badge');
        const centerIco = document.getElementById('center-ico');
        const shutterFlash = document.getElementById('shutter-flash');
        const frameBtn = document.getElementById('frame-btn');
        const speedBtn = document.getElementById('speed-btn');
        const speedPop = document.getElementById('speed-pop');
        const loopBtn = document.getElementById('loop-btn');
        const muteBtn = document.getElementById('mute-btn');
        const volIco = document.getElementById('vol-ico');
        const volWrap = document.getElementById('vol-wrap');
        const volBar = document.getElementById('vol-bar');
        const volFill = document.getElementById('vol-fill');
        const fsBtn = document.getElementById('fs-btn');
        const helpBtn = document.getElementById('help-btn');
        const helpPop = document.getElementById('help-pop');
        const metaPill = document.getElementById('meta-pill');
        const dock = document.getElementById('dock');
        const errEl = document.getElementById('error');

        const speeds = [0.25, 0.5, 0.75, 1, 1.25, 1.5, 2];
        let speedIdx = 3;
        let scrubbing = false, volDragging = false, dockHover = false, activePop = null;
        let fileSize = CFG.size;
        let pulseTimer = null, progRaf = 0, scrubRaf = 0, pendingScrubTime = null;
        let stepTarget = null, reloadHandler = null, pendingReloadPlay = false;

        const PLAY_PATH = '<path d="M7.5 5.2a1 1 0 0 1 1.5-.86l10.6 6.8a1 1 0 0 1 0 1.72L9 19.66a1 1 0 0 1-1.5-.86V5.2z"/>';
        const PAUSE_PATH = '<rect x="6" y="4.5" width="4.2" height="15" rx="1.4"/><rect x="13.8" y="4.5" width="4.2" height="15" rx="1.4"/>';
        const VOL_HIGH = '<path d="M11 5 6 9H2v6h4l5 4V5z"/><path d="M15.5 8.5a5 5 0 0 1 0 7"/><path d="M19 5a9.5 9.5 0 0 1 0 14"/>';
        const VOL_LOW = '<path d="M11 5 6 9H2v6h4l5 4V5z"/><path d="M15.5 8.5a5 5 0 0 1 0 7"/>';
        const VOL_MUTE = '<path d="M11 5 6 9H2v6h4l5 4V5z"/><path d="m22 9-6 6M16 9l6 6"/>';

        const showToast = createToast(document.getElementById('toast'));
        const wakeChrome = createChromeWaker(
          () => !media.paused && !dockHover && !scrubbing && !volDragging && !activePop,
          CFG.hudAutoHide && !CFG.isAudio
        );

        function setPopover(name) {
          activePop = (activePop === name) ? null : name;
          const isSpeed = activePop === 'speed';
          const isHelp = activePop === 'help';
          if (isSpeed) {
            const r = speedBtn.getBoundingClientRect();
            speedPop.style.right = Math.max(12, Math.round(window.innerWidth - r.right - 20)) + 'px';
          }
          speedPop.classList.toggle('open', isSpeed);
          speedBtn.classList.toggle('active', isSpeed);
          helpPop.classList.toggle('open', isHelp);
          helpBtn.classList.toggle('active', isHelp);
        }

        function fmtTime(sec) {
          if (!isFinite(sec) || sec < 0) sec = 0;
          const m = Math.floor(sec / 60);
          const s = Math.floor(sec % 60);
          const cs = Math.floor((sec - Math.floor(sec)) * 100);
          return String(m).padStart(2, '0') + ':' + String(s).padStart(2, '0') + '.' + String(cs).padStart(2, '0');
        }

        function stopProgressLoop() {
          if (progRaf) { cancelAnimationFrame(progRaf); progRaf = 0; }
        }
        function startProgressLoop() {
          if (progRaf || media.paused || media.ended || document.hidden) return;
          const tick = () => {
            if (media.paused || media.ended || document.hidden) { progRaf = 0; return; }
            if (!scrubbing) updateTimeUI();
            progRaf = requestAnimationFrame(tick);
          };
          progRaf = requestAnimationFrame(tick);
        }

        function syncPlayState() {
          const playing = !media.paused && !media.ended;
          document.body.classList.toggle('playing', playing);
          document.body.classList.toggle('paused', !playing);
          playIco.innerHTML = playing ? PAUSE_PATH : PLAY_PATH;
          centerIco.innerHTML = playing ? PAUSE_PATH : PLAY_PATH;
          if (playing) { stepTarget = null; startProgressLoop(); }
          else stopProgressLoop();
          wakeChrome();
        }

        function pulseCenter() {
          if (CFG.isAudio) return;
          centerBadge.classList.add('pulse');
          clearTimeout(pulseTimer);
          pulseTimer = setTimeout(() => centerBadge.classList.remove('pulse'), 320);
        }

        function updateVolumeUI() {
          const v = media.muted ? 0 : media.volume;
          volFill.style.width = Math.round(v * 100) + '%';
          volBar.setAttribute('aria-valuenow', String(Math.round(v * 100)));
          volIco.innerHTML = v === 0 ? VOL_MUTE : (v < 0.5 ? VOL_LOW : VOL_HIGH);
          muteBtn.classList.toggle('active', media.muted);
        }

        function updateMeta() {
          const parts = [];
          if (!CFG.isAudio && media.videoWidth && media.videoHeight) {
            parts.push(`${media.videoWidth} × ${media.videoHeight}`);
          }
          parts.push(fmtBytes(fileSize));
          metaPill.textContent = parts.join('  ·  ');
          if (CFG.isAudio) {
            document.body.classList.add('audio-mode');
            document.getElementById('audio-card').classList.add('show');
            document.getElementById('audio-name').textContent = CFG.name;
            document.getElementById('audio-sub').textContent = `${CFG.mime}  ·  ${fmtBytes(fileSize)}`;
            const eq = document.getElementById('eq');
            if (!eq.children.length) {
              for (let i = 0; i < 24; i++) {
                const b = document.createElement('span');
                b.className = 'eq-bar';
                const peak = 14 + Math.round(Math.sin((i / 23) * Math.PI) * 26 + (i % 3) * 3);
                b.style.setProperty('--peak', peak + 'px');
                b.style.setProperty('--dur', (0.45 + (i % 5) * 0.14).toFixed(2) + 's');
                b.style.setProperty('--del', ((i % 7) * 0.08).toFixed(2) + 's');
                eq.appendChild(b);
              }
            }
          }
        }

        function renderScrubberPosition(cur, dur) {
          const pct = dur > 0 ? clamp((cur / dur) * 100, 0, 100) : 0;
          progBar.style.width = pct.toFixed(3) + '%';
          thumb.style.left = pct.toFixed(3) + '%';
          scrubber.setAttribute('aria-valuenow', String(Math.round(pct)));
          timeCur.textContent = fmtTime(cur);
          timeDur.textContent = fmtTime(dur);
        }

        function updateTimeUI() {
          const dur = isFinite(media.duration) && media.duration > 0 ? media.duration : 0;
          const cur = isFinite(media.currentTime) ? media.currentTime : 0;
          if (!scrubbing) renderScrubberPosition(cur, dur);
          try {
            if (dur > 0 && media.buffered.length) {
              let bufEnd = 0;
              for (let i = 0; i < media.buffered.length; i++) {
                if (media.buffered.start(i) <= cur + 0.5 && media.buffered.end(i) >= bufEnd) {
                  bufEnd = media.buffered.end(i);
                }
              }
              if (bufEnd === 0) bufEnd = media.buffered.end(0);
              bufBar.style.width = clamp((bufEnd / dur) * 100, 0, 100).toFixed(2) + '%';
            }
          } catch {}
        }

        function togglePlay() {
          if (media.paused) media.play().catch(() => {}); else media.pause();
          pulseCenter();
        }

        function renderSpeedPop() {
          speedPop.textContent = '';
          speeds.forEach((s, i) => {
            const b = document.createElement('button');
            b.className = 'spd-opt' + (i === speedIdx ? ' active' : '');
            b.textContent = s + '×';
            b.onclick = () => { setSpeed(i); setPopover(null); };
            speedPop.appendChild(b);
          });
        }

        function setSpeed(idx) {
          speedIdx = clamp(idx, 0, speeds.length - 1);
          media.defaultPlaybackRate = speeds[speedIdx];
          media.playbackRate = speeds[speedIdx];
          speedBtn.textContent = speeds[speedIdx] + '×';
          Sound.tap();
          renderSpeedPop();
        }

        function stepFrame(dir) {
          if (CFG.isAudio || !isFinite(media.duration) || media.duration <= 0) return;
          media.pause();
          const base = stepTarget !== null ? stepTarget : (isFinite(media.currentTime) ? media.currentTime : 0);
          stepTarget = clamp(base + (1 / 30) * dir, 0, media.duration);
          media.currentTime = stepTarget;
          Sound.tap();
          renderScrubberPosition(stepTarget, media.duration);
        }

        function seekBy(delta) {
          if (!isFinite(media.duration) || media.duration <= 0) return;
          stepTarget = null;
          media.currentTime = clamp(media.currentTime + delta, 0, media.duration);
          updateTimeUI();
        }

        function captureFrame() {
          if (CFG.isAudio || media.readyState < 2 || !media.videoWidth || !media.videoHeight) return false;
          try {
            const canvas = document.createElement('canvas');
            canvas.width = media.videoWidth;
            canvas.height = media.videoHeight;
            const ctx = canvas.getContext('2d');
            ctx.drawImage(media, 0, 0, canvas.width, canvas.height);
            const dataUrl = canvas.toDataURL('image/png');
            Sound.shutter();
            shutterFlash.classList.add('fire');
            requestAnimationFrame(() => requestAnimationFrame(() => shutterFlash.classList.remove('fire')));
            const bridge = window.webkit?.messageHandlers?.rexstage;
            if (bridge) {
              bridge.postMessage({
                type: 'saveFrame',
                name: CFG.name,
                time: isFinite(media.currentTime) ? media.currentTime : 0,
                dataUrl,
              });
            } else {
              const a = document.createElement('a');
              a.href = dataUrl;
              a.download = `frame-${Math.round((media.currentTime || 0) * 1000)}ms.png`;
              a.click();
              showToast('Frame PNG downloaded');
            }
            return true;
          } catch {
            showToast('Frame capture failed');
            return false;
          }
        }

        window.__rexstageCaptureFrame = captureFrame;
        window.__rexstageToast = showToast;
        window.__rexstageContext = function() {
          return {
            timecode: fmtTime(media.currentTime || 0),
            duration: fmtTime(media.duration || 0),
            dims: (!CFG.isAudio && media.videoWidth) ? `${media.videoWidth} × ${media.videoHeight}` : '',
          };
        };

        // Precision Scrubber interaction + coalesced HTTP 206 seeking
        function scrubFrac(clientX) {
          const r = scrubber.getBoundingClientRect();
          return clamp((clientX - r.left) / Math.max(1, r.width), 0, 1);
        }
        function showScrubTip(f) {
          const dur = isFinite(media.duration) && media.duration > 0 ? media.duration : 0;
          const t = f * dur;
          const frameNum = Math.round(t * 30);
          scrubTip.textContent = CFG.isAudio ? fmtTime(t) : `${fmtTime(t)}  #${frameNum}`;
          const r = scrubber.getBoundingClientRect();
          const px = clamp(f * r.width, 42, Math.max(42, r.width - 42));
          scrubTip.style.left = px + 'px';
          scrubTip.classList.add('show');
        }
        function flushScrubSeek(exact) {
          scrubRaf = 0;
          if (pendingScrubTime === null || !isFinite(media.duration) || media.duration <= 0) return;
          const t = clamp(pendingScrubTime, 0, media.duration);
          if (!exact && typeof media.fastSeek === 'function') media.fastSeek(t);
          else media.currentTime = t;
        }
        function scheduleScrubSeek(f) {
          const dur = isFinite(media.duration) && media.duration > 0 ? media.duration : 0;
          const t = f * dur;
          renderScrubberPosition(t, dur);
          if (dur <= 0) return;
          pendingScrubTime = t;
          if (!scrubRaf) scrubRaf = requestAnimationFrame(() => flushScrubSeek(false));
        }
        scrubber.addEventListener('pointerdown', e => {
          if (e.button !== 0) return;
          e.preventDefault();
          stepTarget = null;
          scrubbing = true;
          scrubber.classList.add('scrubbing');
          scrubber.setPointerCapture(e.pointerId);
          const f = scrubFrac(e.clientX);
          showScrubTip(f);
          scheduleScrubSeek(f);
        });
        scrubber.addEventListener('pointermove', e => {
          const f = scrubFrac(e.clientX);
          showScrubTip(f);
          if (!scrubbing) return;
          scheduleScrubSeek(f);
        });
        function endScrub(e) {
          if (!scrubbing) return;
          scrubbing = false;
          scrubber.classList.remove('scrubbing');
          try { scrubber.releasePointerCapture(e.pointerId); } catch {}
          if (scrubRaf) { cancelAnimationFrame(scrubRaf); scrubRaf = 0; }
          flushScrubSeek(true);
          pendingScrubTime = null;
          updateTimeUI();
          wakeChrome();
        }
        scrubber.addEventListener('pointerup', endScrub);
        scrubber.addEventListener('pointercancel', endScrub);
        scrubber.addEventListener('pointerleave', () => { if (!scrubbing) scrubTip.classList.remove('show'); });

        // Volume slider interaction
        function setVolFromClientX(clientX) {
          const r = volBar.getBoundingClientRect();
          const v = clamp((clientX - r.left) / Math.max(1, r.width), 0, 1);
          media.muted = (v === 0);
          media.volume = v;
          updateVolumeUI();
        }
        volBar.addEventListener('pointerdown', e => {
          if (e.button !== 0) return;
          e.preventDefault();
          volDragging = true;
          volWrap.classList.add('dragging');
          volBar.setPointerCapture(e.pointerId);
          setVolFromClientX(e.clientX);
        });
        volBar.addEventListener('pointermove', e => { if (volDragging) setVolFromClientX(e.clientX); });
        function endVol(e) {
          if (!volDragging) return;
          volDragging = false;
          volWrap.classList.remove('dragging');
          try { volBar.releasePointerCapture(e.pointerId); } catch {}
        }
        volBar.addEventListener('pointerup', endVol);
        volBar.addEventListener('pointercancel', endVol);

        media.addEventListener('loadstart', () => { errEl.style.display = 'none'; });
        media.addEventListener('loadedmetadata', () => {
          errEl.style.display = 'none';
          media.defaultPlaybackRate = speeds[speedIdx];
          media.playbackRate = speeds[speedIdx];
          updateMeta();
          updateTimeUI();
          syncPlayState();
        });
        media.addEventListener('timeupdate', () => { if (!scrubbing) updateTimeUI(); });
        media.addEventListener('progress', updateTimeUI);
        media.addEventListener('seeked', () => { stepTarget = null; if (!scrubbing) updateTimeUI(); });
        media.addEventListener('play', syncPlayState);
        media.addEventListener('playing', startProgressLoop);
        media.addEventListener('pause', syncPlayState);
        media.addEventListener('ended', syncPlayState);
        media.addEventListener('emptied', stopProgressLoop);
        media.addEventListener('error', () => {
          stopProgressLoop();
          errEl.style.display = 'flex';
        });
        media.addEventListener('volumechange', updateVolumeUI);
        document.addEventListener('visibilitychange', () => {
          if (document.hidden) stopProgressLoop();
          else startProgressLoop();
        });

        if (!CFG.isAudio) {
          let clickTimer = null;
          media.addEventListener('click', () => {
            clearTimeout(clickTimer);
            clickTimer = setTimeout(() => togglePlay(), 160);
          });
          media.addEventListener('dblclick', () => {
            clearTimeout(clickTimer);
            if (document.fullscreenElement) document.exitFullscreen().catch(() => {});
            else document.documentElement.requestFullscreen?.().catch(() => {});
          });
        }

        [dock, speedPop, helpPop].forEach(el => {
          el.addEventListener('pointerenter', () => { dockHover = true; wakeChrome(); });
          el.addEventListener('pointerleave', () => { dockHover = false; wakeChrome(); });
        });

        playBtn.onclick = togglePlay;
        document.getElementById('step-back').onclick = () => stepFrame(-1);
        document.getElementById('step-fwd').onclick = () => stepFrame(1);
        frameBtn.onclick = captureFrame;
        speedBtn.onclick = () => setPopover('speed');
        loopBtn.onclick = () => {
          media.loop = !media.loop;
          loopBtn.classList.toggle('active', media.loop);
          Sound.tap();
          showToast(media.loop ? 'Loop On' : 'Loop Off');
        };
        muteBtn.onclick = () => {
          media.muted = !media.muted;
          if (!media.muted && media.volume === 0) media.volume = 0.7;
          Sound.tap();
          updateVolumeUI();
        };
        fsBtn.onclick = () => {
          if (document.fullscreenElement) document.exitFullscreen().catch(() => {});
          else document.documentElement.requestFullscreen?.().catch(() => {});
        };
        helpBtn.onclick = () => setPopover('help');

        window.addEventListener('keydown', e => {
          if (e.metaKey || e.ctrlKey || e.altKey) return;
          wakeChrome();
          switch (e.key) {
            case ' ': case 'k': case 'K': e.preventDefault(); togglePlay(); break;
            case ',': e.preventDefault(); stepFrame(-1); break;
            case '.': e.preventDefault(); stepFrame(1); break;
            case 'ArrowLeft': e.preventDefault(); seekBy(-5); break;
            case 'ArrowRight': e.preventDefault(); seekBy(5); break;
            case 'j': case 'J': e.preventDefault(); seekBy(-10); break;
            case 'l': case 'L': e.preventDefault(); seekBy(10); break;
            case 'ArrowUp':
              e.preventDefault();
              media.muted = false;
              media.volume = clamp(media.volume + 0.1, 0, 1);
              updateVolumeUI();
              showToast('Volume ' + Math.round(media.volume * 100) + '%');
              break;
            case 'ArrowDown':
              e.preventDefault();
              media.volume = clamp(media.volume - 0.1, 0, 1);
              media.muted = (media.volume === 0);
              updateVolumeUI();
              showToast(media.muted ? 'Muted' : 'Volume ' + Math.round(media.volume * 100) + '%');
              break;
            case '[': e.preventDefault(); setSpeed(speedIdx - 1); showToast('Speed ' + speeds[speedIdx] + '×'); break;
            case ']': e.preventDefault(); setSpeed(speedIdx + 1); showToast('Speed ' + speeds[speedIdx] + '×'); break;
            case 'r': case 'R': e.preventDefault(); loopBtn.click(); break;
            case 'm': case 'M': e.preventDefault(); muteBtn.click(); break;
            case 's': case 'S': e.preventDefault(); captureFrame(); break;
            case 'f': case 'F': if (!CFG.isAudio) { e.preventDefault(); fsBtn.click(); } break;
            case '?': e.preventDefault(); setPopover('help'); break;
            case 'Escape': if (activePop) setPopover(null); break;
          }
        });

        window.addEventListener('pointermove', wakeChrome);

        window.__rexstageLiveReload = function(ts, size) {
          const cur = isFinite(media.currentTime) ? media.currentTime : 0;
          const wasPlaying = !media.paused || pendingReloadPlay;
          pendingReloadPlay = wasPlaying;
          if (typeof size === 'number' && size >= 0) fileSize = size;
          if (reloadHandler) media.removeEventListener('loadedmetadata', reloadHandler);
          reloadHandler = () => {
            reloadHandler = null;
            const resume = pendingReloadPlay;
            pendingReloadPlay = false;
            media.defaultPlaybackRate = speeds[speedIdx];
            media.playbackRate = speeds[speedIdx];
            if (cur > 0 && cur < (media.duration || 0)) media.currentTime = cur;
            if (resume) media.play().catch(() => {});
            updateMeta();
            updateTimeUI();
          };
          media.addEventListener('loadedmetadata', reloadHandler, { once: true });
          media.src = bustUrl(CFG.url, ts);
          showToast('File Updated');
        };

        media.src = CFG.url;
        renderSpeedPop();
        updateMeta();
        updateVolumeUI();
        syncPlayState();
        wakeChrome();
      </script>
    </body>
    </html>
    """
  }
}
