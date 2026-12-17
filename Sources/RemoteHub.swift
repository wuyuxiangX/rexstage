import Darwin
import Foundation

/// Mobile-first & desktop-ready Remote Stage Hub served strictly over the read-only MediaServer plane
/// (`/m/<mediaToken>/remote`). Designed to work seamlessly through Rex's built-in encrypted `rex open`
/// localhost port forwarding (iPhone / iPad / remote Mac) with zero control-plane exposure.
enum RemoteHub {
  /// Must be called on the main thread so Panel/StageTab state is read safely.
  static func snapshotPanelsOnMain() -> [[String: Any]] {
    let panels = App.shared.panels.values.sorted { $0.lastActive > $1.lastActive }
    return panels.compactMap { p -> [String: Any]? in
      guard let activeTab = p.activeTabOrNil else { return nil }
      let sessLabel = (App.shared.tracker.views[p.session]?["label"] as? String) ?? ""
      let tabPayloads: [[String: Any]] = p.tabs.enumerated().map { idx, t in
        let vp = MediaServer.shared.remoteViewPath(for: t)
        return [
          "id": t.id,
          "index": idx,
          "active": idx == p.activeIndex,
          "title": t.displayTitle,
          "kind": t.target.kind.rawValue,
          "badge": t.target.kind.badgeLabel.isEmpty ? "WEB" : t.target.kind.badgeLabel,
          "target": t.target.displayPath,
          "url": t.currentURLString,
          "view_path": vp ?? "",
          "watching": t.isWatching,
          "is_compare": t.target.compareBeforeURL != nil,
        ]
      }
      return [
        "id": p.id,
        "short_id": String(p.id.suffix(6)),
        "session": p.session,
        "session_label": sessLabel.isEmpty ? String(p.session.suffix(6)) : sessLabel,
        "title": activeTab.displayTitle,
        "active_tab": p.activeIndex,
        "tabs": tabPayloads,
      ]
    }
  }

  /// Reads the host Mac's active private LAN IPv4 (en0/en1) and Tailscale CGNAT IPv4 (100.64.0.0/10)
  /// so Remote Hub can offer direct clickable LAN / Tailscale links for `localhost:<port>` dev servers.
  private static func localNetworkAddresses() -> (lanIP: String?, tailscaleIP: String?) {
    var ifaddr: UnsafeMutablePointer<ifaddrs>?
    guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return (nil, nil) }
    defer { freeifaddrs(ifaddr) }

    var lanPrimary: String?
    var lanFallback: String?
    var tailscaleIP: String?

    var cur: UnsafeMutablePointer<ifaddrs>? = first
    while let ptr = cur {
      defer { cur = ptr.pointee.ifa_next }
      let flags = ptr.pointee.ifa_flags
      guard (flags & UInt32(IFF_UP)) != 0,
            (flags & UInt32(IFF_LOOPBACK)) == 0,
            let sa = ptr.pointee.ifa_addr,
            sa.pointee.sa_family == UInt8(AF_INET) else { continue }

      let name = String(cString: ptr.pointee.ifa_name)
      var sin = sa.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee }
      var buf = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
      guard inet_ntop(AF_INET, &sin.sin_addr, &buf, socklen_t(INET_ADDRSTRLEN)) != nil else { continue }
      let ip = String(cString: buf)
      let hostOrder = UInt32(bigEndian: sin.sin_addr.s_addr)
      let a = (hostOrder >> 24) & 0xff
      let b = (hostOrder >> 16) & 0xff

      if a == 100 && (64...127).contains(b) {
        if tailscaleIP == nil || name.hasPrefix("utun") { tailscaleIP = ip }
        continue
      }
      let isRFC1918 = (a == 192 && b == 168) || a == 10 || (a == 172 && (16...31).contains(b))
      guard isRFC1918 else { continue }
      if name == "en0" || name == "en1" {
        if lanPrimary == nil || name == "en0" { lanPrimary = ip }
      } else if !name.hasPrefix("utun") && !name.hasPrefix("bridge") && !name.hasPrefix("awdl") && !name.hasPrefix("llw") {
        if lanFallback == nil { lanFallback = ip }
      }
    }
    return (lanPrimary ?? lanFallback, tailscaleIP)
  }

  /// Combines the main-thread panel snapshot with off-main Inbox filesystem loading.
  static func buildStatePayload(panels: [[String: Any]]) -> [String: Any] {
    let addrs = localNetworkAddresses()
    return [
      "host": Host.current().localizedName ?? "Mac",
      "version": Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "",
      "lan_ip": addrs.lanIP ?? "",
      "tailscale_ip": addrs.tailscaleIP ?? "",
      "panels": panels,
      "inbox": loadRexShelfInbox(),
    ]
  }

  private static func loadRexShelfInbox() -> [[String: Any]] {
    let inboxURL = FileManager.default.homeDirectoryForCurrentUser
      .appendingPathComponent(".local/state/rex-shelf/inbox.json")
    guard let data = try? Data(contentsOf: inboxURL),
          let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          let rawItems = obj["items"] as? [[String: Any]] else { return [] }

    var out: [[String: Any]] = []
    for entry in rawItems.prefix(25) {
      guard let target = entry["target"] as? String, !target.isEmpty else { continue }
      let kindRaw = entry["kind"] as? String ?? "file"
      let title = (entry["title"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? (target as NSString).lastPathComponent
      let note = entry["note"] as? String ?? ""
      var viewPath = ""
      var stageKind = kindRaw
      var badge = kindRaw.uppercased()

      if target.hasPrefix("http://") || target.hasPrefix("https://") {
        stageKind = "web"
        badge = "URL"
      } else {
        let fURL: URL
        if target.hasPrefix("file://"), let parsed = URL(string: target), parsed.isFileURL {
          fURL = parsed.standardizedFileURL
        } else {
          fURL = URL(fileURLWithPath: (target as NSString).expandingTildeInPath).standardizedFileURL
        }
        guard MediaServer.isRegularFile(fURL.path),
              FileManager.default.isReadableFile(atPath: fURL.path) else { continue }
        let sk = StageKind.classify(url: fURL)
        stageKind = sk.rawValue
        badge = sk.badgeLabel.isEmpty ? "FILE" : sk.badgeLabel
        viewPath = MediaServer.shared.remoteViewPath(forFileURL: fURL) ?? ""
      }

      out.append([
        "title": title,
        "kind": stageKind,
        "badge": badge,
        "note": note,
        "target": target,
        "view_path": viewPath,
        "timestamp": entry["timestamp"] ?? 0,
      ])
    }
    return out
  }

  static func html(initialPaneID: String) -> String {
    let cfg = ViewerHTML.jsJSON([
      "stateUrl": "/m/\(Auth.mediaToken)/remote/state",
      "initialPane": initialPaneID,
    ])
    return """
    <!doctype html>
    <html lang="en">
    <head>
      <meta charset="utf-8" />
      <meta name="viewport" content="width=device-width,initial-scale=1,viewport-fit=cover" />
      <meta name="apple-mobile-web-app-capable" content="yes" />
      <link rel="icon" type="image/png" href="/m/\(Auth.mediaToken)/icon.png" />
      <link rel="apple-touch-icon" href="/m/\(Auth.mediaToken)/icon.png" />
      <title>RexStage Remote</title>
      <style>
        :root {
          --bg: #f6f7f9;
          --bar: rgba(255, 255, 255, 0.88);
          --card: #ffffff;
          --border: rgba(15, 23, 42, 0.10);
          --fg: #11141c;
          --muted: #64748b;
          --hover: rgba(15, 23, 42, 0.06);
          --accent: #2563eb;
          --accent-bg: rgba(37, 99, 235, 0.12);
          --shadow: 0 12px 36px rgba(15, 23, 42, 0.14);
          --ease: cubic-bezier(0.22, 1, 0.36, 1);
        }
        @media (prefers-color-scheme: dark) {
          :root {
            --bg: #0b0d12;
            --bar: rgba(18, 21, 29, 0.88);
            --card: #151923;
            --border: rgba(255, 255, 255, 0.10);
            --fg: #eef1f7;
            --muted: #8f99ad;
            --hover: rgba(255, 255, 255, 0.08);
            --accent: #60a5fa;
            --accent-bg: rgba(96, 165, 250, 0.18);
            --shadow: 0 16px 46px rgba(0, 0, 0, 0.52);
          }
        }
        * { box-sizing: border-box; -webkit-tap-highlight-color: transparent; }
        html, body {
          margin: 0; width: 100%; height: 100%; overflow: hidden;
          background: var(--bg); color: var(--fg);
          font-family: -apple-system, BlinkMacSystemFont, "SF Pro Text", "PingFang SC", sans-serif;
          -webkit-font-smoothing: antialiased;
        }
        #app { display: flex; flex-direction: column; width: 100%; height: 100dvh; }

        #topbar {
          flex-shrink: 0;
          padding: max(6px, env(safe-area-inset-top)) 10px 6px;
          background: var(--bar); border-bottom: 1px solid var(--border);
          -webkit-backdrop-filter: blur(20px) saturate(160%); backdrop-filter: blur(20px) saturate(160%);
          display: flex; align-items: center; gap: 8px; z-index: 20;
        }
        .btn {
          border: none; background: transparent; color: var(--fg);
          height: 32px; min-width: 32px; padding: 0 9px; border-radius: 10px;
          display: inline-flex; align-items: center; justify-content: center; gap: 6px;
          font-size: 13px; font-weight: 500; cursor: pointer;
          transition: background-color 140ms ease, transform 120ms ease;
        }
        .btn:hover { background: var(--hover); }
        .btn:active { transform: scale(0.96); }
        .btn svg { width: 16px; height: 16px; flex-shrink: 0; }

        #picker-btn {
          max-width: min(64vw, 340px); padding: 0 10px 0 8px;
          background: var(--hover);
        }
        #picker-title {
          overflow: hidden; text-overflow: ellipsis; white-space: nowrap;
          font-size: 13px; font-weight: 600;
        }
        .badge {
          font-size: 10px; font-weight: 700; letter-spacing: 0.04em;
          padding: 2px 5px; border-radius: 5px; flex-shrink: 0;
          background: var(--accent-bg); color: var(--accent);
        }
        .badge.inbox { background: rgba(16, 185, 129, 0.16); color: #10b981; }

        #desk-tabs {
          display: none; flex: 1; min-width: 0; overflow-x: auto; gap: 4px;
          scrollbar-width: none;
        }
        #desk-tabs::-webkit-scrollbar { display: none; }
        @media (min-width: 780px) {
          #desk-tabs { display: flex; align-items: center; }
          #picker-btn { max-width: 220px; }
        }
        .dtab {
          border: none; background: transparent; color: var(--muted);
          height: 28px; padding: 0 10px; border-radius: 8px;
          display: inline-flex; align-items: center; gap: 6px;
          font-size: 12px; font-weight: 500; cursor: pointer; flex-shrink: 0;
          max-width: 210px; transition: background-color 140ms ease, color 140ms ease;
        }
        .dtab:hover { background: var(--hover); color: var(--fg); }
        .dtab.active { background: var(--card); color: var(--fg); box-shadow: 0 1px 3px rgba(0,0,0,0.08); }
        .dtab .lbl { overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }

        .spacer { flex: 1; }
        @media (min-width: 780px) { .spacer { display: none; } }

        #stage-wrap { position: relative; flex: 1; min-height: 0; background: var(--bg); }
        #viewer { width: 100%; height: 100%; border: none; display: block; background: var(--bg); }

        #empty {
          position: absolute; inset: 0; display: none;
          align-items: center; justify-content: center; padding: 24px;
        }
        #empty.show { display: flex; }
        .card {
          max-width: 440px; width: 100%; background: var(--card);
          border: 1px solid var(--border); border-radius: 16px;
          padding: 20px 22px; box-shadow: var(--shadow);
        }
        .card h2 { margin: 0 0 8px; font-size: 16px; font-weight: 650; }
        .card p { margin: 0 0 14px; font-size: 13px; color: var(--muted); line-height: 1.55; word-break: break-all; }
        .actions { display: flex; flex-wrap: wrap; gap: 8px; }
        .primary-link, .secondary-link {
          display: inline-flex; align-items: center; gap: 6px;
          padding: 8px 14px; border-radius: 10px; text-decoration: none;
          font-size: 13px; font-weight: 600;
        }
        .primary-link { background: var(--accent); color: #fff; }
        .secondary-link { background: var(--hover); color: var(--fg); border: 1px solid var(--border); }
        .hint { margin: 12px 0 0; font-size: 11.5px; color: var(--muted); line-height: 1.5; }

        #scrim {
          position: fixed; inset: 0; z-index: 40;
          background: rgba(0, 0, 0, 0.32); opacity: 0; pointer-events: none;
          transition: opacity 200ms ease;
        }
        #scrim.open { opacity: 1; pointer-events: auto; }
        #drawer {
          position: fixed; top: 0; left: 0; bottom: 0; z-index: 50;
          width: min(86vw, 350px); background: var(--card);
          border-right: 1px solid var(--border); box-shadow: var(--shadow);
          transform: translateX(-104%); transition: transform 240ms var(--ease);
          display: flex; flex-direction: column;
          padding-top: env(safe-area-inset-top); padding-bottom: env(safe-area-inset-bottom);
        }
        #drawer.open { transform: translateX(0); }
        .dr-head {
          padding: 12px 14px; border-bottom: 1px solid var(--border);
          display: flex; align-items: center; justify-content: space-between;
        }
        .dr-brand { font-size: 14px; font-weight: 700; display: flex; align-items: center; gap: 7px; }
        .dr-sub { font-size: 11px; color: var(--muted); font-weight: 500; }
        #drawer-body { flex: 1; overflow-y: auto; padding: 10px 10px 24px; -webkit-overflow-scrolling: touch; }
        .sec-lbl {
          font-size: 11px; font-weight: 700; letter-spacing: 0.05em; text-transform: uppercase;
          color: var(--muted); padding: 10px 8px 6px;
        }
        .item {
          width: 100%; border: none; background: transparent; color: var(--fg);
          padding: 9px 10px; border-radius: 10px; cursor: pointer; text-align: left;
          display: flex; align-items: center; gap: 9px; font-family: inherit;
          transition: background-color 130ms ease;
        }
        .item:hover { background: var(--hover); }
        .item.active { background: var(--accent-bg); }
        .item-txt { flex: 1; min-width: 0; }
        .item-t { font-size: 13px; font-weight: 550; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
        .item-s { font-size: 11px; color: var(--muted); overflow: hidden; text-overflow: ellipsis; white-space: nowrap; margin-top: 1px; }
      </style>
    </head>
    <body>
      <div id="app">
        <header id="topbar">
          <button class="btn" id="picker-btn" aria-label="Open Stage menu">
            <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round"><path d="M4 7h16M4 12h16M4 17h10"/></svg>
            <span class="badge" id="cur-badge">STAGE</span>
            <span id="picker-title">RexStage Remote</span>
          </button>
          <div id="desk-tabs" role="tablist"></div>
          <div class="spacer"></div>
          <button class="btn" id="inbox-pill" title="Background auto-captured inbox" style="display:none">
            <span class="badge inbox" id="inbox-cnt">0</span>
          </button>
          <button class="btn" id="refresh-btn" title="Refresh list" aria-label="Refresh">
            <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.9" stroke-linecap="round" stroke-linejoin="round"><path d="M21 12a9 9 0 1 1-3-6.7L21 8"/><path d="M21 3v5h-5"/></svg>
          </button>
          <a class="btn" id="popout-btn" target="_blank" rel="noopener noreferrer" title="Open viewer in full browser tab" style="text-decoration:none;display:none">
            <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.9" stroke-linecap="round" stroke-linejoin="round"><path d="M15 3h6v6M10 14 21 3M18 13v6a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2V8a2 2 0 0 1 2-2h6"/></svg>
          </a>
        </header>

        <main id="stage-wrap">
          <iframe id="viewer" allow="fullscreen; autoplay" allowfullscreen></iframe>
          <div id="empty">
            <div class="card">
              <h2 id="empty-title">No Stage Tabs Open</h2>
              <p id="empty-desc">Open a file with RexStage on your Mac or check your background auto-captured Inbox.</p>
              <div id="empty-actions" class="actions"></div>
              <p id="empty-hint" class="hint" style="display:none"></p>
            </div>
          </div>
        </main>
      </div>

      <div id="scrim"></div>
      <aside id="drawer" aria-label="Stage tabs and inbox">
        <div class="dr-head">
          <div class="dr-brand">RexStage <span class="dr-sub" id="host-lbl">Remote</span></div>
          <button class="btn" id="close-dr" aria-label="Close">×</button>
        </div>
        <div id="drawer-body"></div>
      </aside>

      <script>
        const CFG = \(cfg);
        const viewer = document.getElementById('viewer');
        const emptyEl = document.getElementById('empty');
        const emptyTitle = document.getElementById('empty-title');
        const emptyDesc = document.getElementById('empty-desc');
        const emptyActions = document.getElementById('empty-actions');
        const emptyHint = document.getElementById('empty-hint');
        const pickerBtn = document.getElementById('picker-btn');
        const pickerTitle = document.getElementById('picker-title');
        const curBadge = document.getElementById('cur-badge');
        const deskTabs = document.getElementById('desk-tabs');
        const inboxPill = document.getElementById('inbox-pill');
        const inboxCnt = document.getElementById('inbox-cnt');
        const popoutBtn = document.getElementById('popout-btn');
        const scrim = document.getElementById('scrim');
        const drawer = document.getElementById('drawer');
        const drawerBody = document.getElementById('drawer-body');
        const hostLbl = document.getElementById('host-lbl');

        let state = { panels: [], inbox: [] };
        let selected = null; // { source: 'panel', paneId, tabId } | { source: 'inbox', target }
        let currentFrameUrl = '';
        let lastRenderSig = '';

        function openDrawer() { drawer.classList.add('open'); scrim.classList.add('open'); }
        function closeDrawer() { drawer.classList.remove('open'); scrim.classList.remove('open'); }
        pickerBtn.onclick = openDrawer;
        document.getElementById('close-dr').onclick = closeDrawer;
        scrim.onclick = closeDrawer;
        inboxPill.onclick = openDrawer;
        document.getElementById('refresh-btn').onclick = () => fetchState(true);

        function isSelectedPanelTab(paneId, tabId) {
          return Boolean(selected && selected.source === 'panel' && selected.paneId === paneId && selected.tabId === tabId);
        }
        function isSelectedInbox(target) {
          return Boolean(selected && selected.source === 'inbox' && selected.target === target);
        }
        function isSafeMediaPath(p) {
          return typeof p === 'string' && p.startsWith('/m/');
        }
        function parseLocalhostUrl(raw) {
          try {
            const u = new URL(raw);
            if (u.protocol !== 'http:' && u.protocol !== 'https:') return null;
            const h = u.hostname.toLowerCase();
            if (h === 'localhost' || h === '127.0.0.1' || h === '::1' || h === '[::1]') return u;
            return null;
          } catch { return null; }
        }
        function rewriteHost(u, host) {
          const copy = new URL(u.toString());
          copy.hostname = host;
          return copy.toString();
        }
        function addActionLink(label, href, primary) {
          const a = document.createElement('a');
          a.className = primary ? 'primary-link' : 'secondary-link';
          a.href = href;
          a.target = '_blank';
          a.rel = 'noopener noreferrer';
          a.textContent = label;
          emptyActions.appendChild(a);
        }
        function makeEl(tag, className, text) {
          const el = document.createElement(tag);
          if (className) el.className = className;
          if (text !== undefined) el.textContent = text;
          return el;
        }
        function makeDrawerRow(badgeText, badgeClass, titleText, subText, active, onClick) {
          const row = makeEl('button', 'item' + (active ? ' active' : ''));
          row.appendChild(makeEl('span', badgeClass, badgeText || 'FILE'));
          const txt = makeEl('div', 'item-txt');
          txt.appendChild(makeEl('div', 'item-t', titleText || ''));
          txt.appendChild(makeEl('div', 'item-s', subText || ''));
          row.appendChild(txt);
          row.onclick = onClick;
          return row;
        }

        function findSelectedItem() {
          if (selected && selected.source === 'panel') {
            const p = state.panels.find(x => x.id === selected.paneId || x.short_id === selected.paneId);
            if (p) {
              const t = p.tabs.find(x => x.id === selected.tabId) || p.tabs[p.active_tab] || p.tabs[0];
              if (t) return { source: 'panel', panel: p, item: t, ref: { source: 'panel', paneId: p.id, tabId: t.id } };
            }
          } else if (selected && selected.source === 'inbox') {
            const it = state.inbox.find(x => x.target === selected.target);
            if (it) return { source: 'inbox', item: it, ref: { source: 'inbox', target: it.target } };
          }
          if (CFG.initialPane) {
            const p = state.panels.find(x => x.id === CFG.initialPane || x.short_id === CFG.initialPane);
            if (p && p.tabs.length) {
              const t = p.tabs[p.active_tab] || p.tabs[0];
              return { source: 'panel', panel: p, item: t, ref: { source: 'panel', paneId: p.id, tabId: t.id } };
            }
          }
          if (state.panels.length && state.panels[0].tabs.length) {
            const p = state.panels[0];
            const t = p.tabs[p.active_tab] || p.tabs[0];
            return { source: 'panel', panel: p, item: t, ref: { source: 'panel', paneId: p.id, tabId: t.id } };
          }
          if (state.inbox.length) {
            const it = state.inbox[0];
            return { source: 'inbox', item: it, ref: { source: 'inbox', target: it.target } };
          }
          return null;
        }

        function showSelection(sel, forceReload = false) {
          if (!sel) {
            selected = null;
            pickerTitle.textContent = 'RexStage Remote';
            curBadge.textContent = 'STAGE';
            curBadge.classList.remove('inbox');
            popoutBtn.style.display = 'none';
            viewer.style.display = 'none';
            if (currentFrameUrl) viewer.src = 'about:blank';
            emptyEl.classList.add('show');
            emptyTitle.textContent = 'No Stage Tabs Open';
            emptyDesc.textContent = 'Open a file with RexStage on your Mac, or wait for background auto-captured deliverables.';
            emptyActions.textContent = '';
            emptyHint.style.display = 'none';
            currentFrameUrl = '';
            return;
          }
          selected = sel.ref;
          const it = sel.item;
          pickerTitle.textContent = it.title || it.target || '';
          curBadge.textContent = it.is_compare ? 'DIFF' : (it.badge || 'FILE');
          curBadge.classList.toggle('inbox', sel.source === 'inbox');

          if (isSafeMediaPath(it.view_path)) {
            emptyEl.classList.remove('show');
            viewer.style.display = 'block';
            popoutBtn.style.display = 'inline-flex';
            popoutBtn.href = it.view_path;
            if (forceReload || currentFrameUrl !== it.view_path) {
              currentFrameUrl = it.view_path;
              viewer.src = forceReload
                ? (it.view_path + (it.view_path.includes('?') ? '&' : '?') + '_r=' + Date.now())
                : it.view_path;
            }
          } else {
            viewer.style.display = 'none';
            if (currentFrameUrl) viewer.src = 'about:blank';
            currentFrameUrl = '';
            emptyEl.classList.add('show');
            emptyTitle.textContent = it.title || 'External Link';
            const href = it.url || it.target || '';
            emptyDesc.textContent = href;
            emptyActions.textContent = '';
            emptyHint.style.display = 'none';
            const localUrl = parseLocalhostUrl(href);
            if (localUrl) {
              const portTag = localUrl.port ? (':' + localUrl.port) : '';
              const candidates = [];
              if (state.lan_ip) {
                candidates.push({
                  host: state.lan_ip,
                  label: `局域网打开 (${state.lan_ip}${portTag}) ↗`,
                  href: rewriteHost(localUrl, state.lan_ip),
                });
              }
              if (state.tailscale_ip) {
                candidates.push({
                  host: state.tailscale_ip,
                  label: `Tailscale 打开 (${state.tailscale_ip}${portTag}) ↗`,
                  href: rewriteHost(localUrl, state.tailscale_ip),
                });
              }
              const curHost = location.hostname;
              candidates.sort((a, b) => (b.host === curHost ? 1 : 0) - (a.host === curHost ? 1 : 0));
              candidates.forEach((c, idx) => addActionLink(c.label, c.href, idx === 0));
              addActionLink(`Localhost${portTag} ↗`, href, candidates.length === 0);
              popoutBtn.href = candidates.length ? candidates[0].href : href;
              popoutBtn.style.display = 'inline-flex';
              emptyHint.textContent = '如果开发服务仅绑定 127.0.0.1（不监听局域网），可在远端 Rex 终端卡片里直接按 Enter 或点击链接，走 Rex 加密端口转发打开。';
              emptyHint.style.display = 'block';
            } else if (/^https?:\\/\\//i.test(href)) {
              addActionLink('Open Link ↗', href, true);
              popoutBtn.href = href;
              popoutBtn.style.display = 'inline-flex';
            } else {
              popoutBtn.style.display = 'none';
            }
          }
        }

        function selectAndRender(nextRef, shouldCloseDrawer) {
          selected = nextRef;
          const s = findSelectedItem();
          showSelection(s, false);
          renderChrome(s);
          if (shouldCloseDrawer) closeDrawer();
        }

        function renderChrome(sel) {
          hostLbl.textContent = `${state.host || 'Mac'} · v${state.version || ''}`;
          if (state.inbox.length) {
            inboxPill.style.display = 'inline-flex';
            inboxCnt.textContent = '📥 ' + state.inbox.length;
          } else {
            inboxPill.style.display = 'none';
          }

          deskTabs.textContent = '';
          const activePanel = sel?.panel || state.panels[0];
          if (activePanel && activePanel.tabs.length) {
            for (const t of activePanel.tabs) {
              const b = makeEl('button', 'dtab' + (isSelectedPanelTab(activePanel.id, t.id) ? ' active' : ''));
              b.appendChild(makeEl('span', 'badge', t.is_compare ? 'DIFF' : (t.badge || 'FILE')));
              b.appendChild(makeEl('span', 'lbl', t.title || ''));
              b.onclick = () => selectAndRender({ source: 'panel', paneId: activePanel.id, tabId: t.id }, false);
              deskTabs.appendChild(b);
            }
          }

          drawerBody.textContent = '';
          if (state.inbox.length) {
            drawerBody.appendChild(makeEl('div', 'sec-lbl', `📥 后台自动收录 (${state.inbox.length})`));
            for (const it of state.inbox) {
              drawerBody.appendChild(makeDrawerRow(
                it.badge || 'FILE', 'badge inbox', it.title || '', it.note || it.target || '',
                isSelectedInbox(it.target),
                () => selectAndRender({ source: 'inbox', target: it.target }, true)
              ));
            }
          }
          for (const p of state.panels) {
            drawerBody.appendChild(makeEl('div', 'sec-lbl', `${p.session_label} · Stage (${p.tabs.length})`));
            for (const t of p.tabs) {
              drawerBody.appendChild(makeDrawerRow(
                t.is_compare ? 'DIFF' : (t.badge || 'FILE'), 'badge', t.title || '', t.target || '',
                isSelectedPanelTab(p.id, t.id),
                () => selectAndRender({ source: 'panel', paneId: p.id, tabId: t.id }, true)
              ));
            }
          }
          if (!state.panels.length && !state.inbox.length) {
            drawerBody.appendChild(makeEl('div', 'sec-lbl', '暂无打开的预览项'));
          }
        }

        async function fetchState(forceReloadFrame = false) {
          try {
            const res = await fetch(CFG.stateUrl + '?_t=' + Date.now(), { cache: 'no-store' });
            if (!res.ok) return;
            const next = await res.json();
            const sig = JSON.stringify(next);
            state = next;
            const sel = findSelectedItem();
            if (sig !== lastRenderSig || forceReloadFrame) {
              lastRenderSig = sig;
              showSelection(sel, forceReloadFrame);
              renderChrome(sel);
            }
          } catch {}
        }

        fetchState(false);
        setInterval(() => { if (!document.hidden) fetchState(false); }, 4000);
      </script>
    </body>
    </html>
    """
  }
}
