import AppKit
import WebKit

final class OverlayWindow: NSWindow {
  override var canBecomeKey: Bool { true }
  override var canBecomeMain: Bool { true }
}

private final class StageRootView: NSView {
  var onAppearanceChange: (() -> Void)?

  override func viewDidChangeEffectiveAppearance() {
    super.viewDidChangeEffectiveAppearance()
    effectiveAppearance.performAsCurrentDrawingAppearance {
      layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
    }
    onAppearanceChange?()
  }
}

final class FilePathPillView: NSView {
  let iconView = NSImageView()
  let pathLabel = NSTextField(labelWithString: "")
  let liveDot = NSView()
  var onClick: (() -> Void)?
  private var hovered = false

  override init(frame: NSRect) {
    super.init(frame: frame)
    wantsLayer = true
    layer?.cornerRadius = 7

    iconView.imageScaling = .scaleProportionallyDown
    iconView.contentTintColor = .secondaryLabelColor
    addSubview(iconView)

    pathLabel.lineBreakMode = .byTruncatingMiddle
    pathLabel.maximumNumberOfLines = 1
    addSubview(pathLabel)

    liveDot.wantsLayer = true
    liveDot.layer?.cornerRadius = 2.75
    liveDot.toolTip = "Live watching file for changes"
    liveDot.isHidden = true
    addSubview(liveDot)

    let area = NSTrackingArea(
      rect: .zero,
      options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
      owner: self,
      userInfo: nil
    )
    addTrackingArea(area)
    applyColors()
  }

  required init?(coder: NSCoder) { fatalError() }

  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

  func configure(target: StageTarget, watching: Bool) {
    let cfg = NSImage.SymbolConfiguration(pointSize: 11, weight: .medium)
    iconView.image = NSImage(systemSymbolName: target.kind.sfSymbol, accessibilityDescription: target.kind.badgeLabel)?
      .withSymbolConfiguration(cfg)
    let attr = NSMutableAttributedString()
    if let url = target.sourceURL, url.isFileURL {
      let parent = url.deletingLastPathComponent().lastPathComponent
      let name = target.displayName
      if !parent.isEmpty && parent != "/" {
        attr.append(NSAttributedString(string: "\(parent) / ", attributes: [
          .font: NSFont.systemFont(ofSize: 11.5, weight: .regular),
          .foregroundColor: NSColor.tertiaryLabelColor,
        ]))
      }
      attr.append(NSAttributedString(string: name, attributes: [
        .font: NSFont.systemFont(ofSize: 11.5, weight: .medium),
        .foregroundColor: NSColor.labelColor,
      ]))
    } else {
      attr.append(NSAttributedString(string: target.displayPath, attributes: [
        .font: NSFont.systemFont(ofSize: 11.5, weight: .medium),
        .foregroundColor: NSColor.labelColor,
      ]))
    }
    pathLabel.attributedStringValue = attr
    toolTip = "\(target.displayPath) — click or press ⌘L to enter URL or path"
    liveDot.isHidden = !watching
    needsLayout = true
    applyColors()
  }

  private func applyColors() {
    effectiveAppearance.performAsCurrentDrawingAppearance {
      layer?.backgroundColor = hovered
        ? NSColor.labelColor.withAlphaComponent(0.065).cgColor
        : NSColor.clear.cgColor
      liveDot.layer?.backgroundColor = NSColor.systemGreen.withAlphaComponent(0.88).cgColor
    }
  }

  override func viewDidChangeEffectiveAppearance() {
    super.viewDidChangeEffectiveAppearance()
    applyColors()
  }

  override func layout() {
    super.layout()
    let b = bounds
    iconView.frame = NSRect(x: 7, y: 4.5, width: 14, height: 14)
    let x: CGFloat = 25
    let rightReserve: CGFloat = liveDot.isHidden ? 8 : 18
    pathLabel.frame = NSRect(x: x, y: 3.5, width: max(0, b.width - x - rightReserve), height: 16)
    if !liveDot.isHidden {
      liveDot.frame = NSRect(x: max(x, b.width - 12), y: 8.5, width: 5.5, height: 5.5)
    }
  }

  override func mouseEntered(with event: NSEvent) {
    hovered = true
    applyColors()
  }

  override func mouseExited(with event: NSEvent) {
    hovered = false
    applyColors()
  }

  override func mouseDown(with event: NSEvent) {
    hovered = false
    applyColors()
    onClick?()
  }
}

final class Panel: NSObject, NSWindowDelegate, WKNavigationDelegate, WKUIDelegate, NSTextFieldDelegate {
  let id: String
  let session: String
  var windowID = ""
  let window: OverlayWindow
  let topBar = NSView()
  let tabScroll = NSScrollView()
  let tabStrip = NSView()
  let topDivider = NSView()
  let newTabButton = NSButton()
  let urlRow = NSView()
  let urlRowDivider = NSView()
  let urlField = NSTextField()
  let filePathPill = FilePathPillView(frame: .zero)
  let contextButton = NSButton()
  let moreButton = NSButton()
  let externalButton = NSButton()
  let backButton = NSButton()
  let forwardButton = NSButton()
  let reloadButton = NSButton()
  let webContainer = NSView()
  var zenMode = false
  var tabs: [StageTab] = []
  var activeIndex = 0
  var activeTabOrNil: StageTab? { tabs.isEmpty ? nil : tabs[min(activeIndex, tabs.count - 1)] }
  var activeTab: StageTab { tabs[min(activeIndex, max(0, tabs.count - 1))] }
  var web: WKWebView { activeTab.web }
  var lastLabel = ""
  var lastTabRenderKey = ""
  var lastNavRevealKey = ""
  var visible = false
  var occluded = false
  var tuckedOverlayID: Int?
  var pendingOverlayCheck: Int?
  var editingURL = false
  var lastFrame = NSRect.zero
  var layoutKey = ""
  var settleUntil = Date.distantPast
  var lastActive = Date()
  var focusedInRex = false
  var pendingFocus = false
  var focusURLWhenShown = false
  private var suppressingPersist = false

  static let topBarHeight: CGFloat = 32
  static let urlRowHeight: CGFloat = 29
  static let store = WKWebsiteDataStore(forIdentifier: UUID(uuidString: "6F1C0D2A-9C3B-4E55-9B7A-5E3B0AEB0001")!)

  init(id: String, session: String) {
    self.id = id
    self.session = session
    window = OverlayWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 300),
                           styleMask: [.borderless], backing: .buffered, defer: false)
    super.init()

    window.isReleasedWhenClosed = false
    window.hasShadow = false
    window.backgroundColor = .clear
    window.isOpaque = false
    window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
    window.delegate = self

    let root = StageRootView()
    root.wantsLayer = true
    root.layer?.cornerRadius = 10
    root.layer?.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
    root.layer?.masksToBounds = true
    root.onAppearanceChange = { [weak self] in self?.applyDividerColors() }
    window.contentView = root

    // Unified single-row 32px top strip (tabs or single-tab compact file/web header + right actions)
    tabScroll.drawsBackground = false
    tabScroll.hasHorizontalScroller = false
    tabScroll.hasVerticalScroller = false
    tabScroll.borderType = .noBorder
    tabScroll.documentView = tabStrip
    topBar.addSubview(tabScroll)

    topDivider.wantsLayer = true
    topBar.addSubview(topDivider)

    for (b, sym, size, tip, sel, parent) in [
      (newTabButton, "plus", 11.0, "New Tab (⌘T)", #selector(addBlankTabAndFocusURL), topBar),
      (backButton, "chevron.left", 11.5, "Back (⌘[)", #selector(goBack), urlRow),
      (forwardButton, "chevron.right", 11.5, "Forward (⌘])", #selector(goForward), urlRow),
      (reloadButton, "arrow.clockwise", 11.5, "Reload (⌘R)", #selector(reload), urlRow),
      (contextButton, "sparkles", 11.5, "Copy Context for Agent (⇧⌘C)", #selector(copyAgentContext), topBar),
      (externalButton, "arrow.up.forward.app", 11.5, "Open in External App (⌘O)", #selector(openExternal), topBar),
      (moreButton, "ellipsis", 11.5, "More Actions", #selector(showMoreMenu), topBar),
    ] as [(NSButton, String, CGFloat, String, Selector, NSView)] {
      let cfg = NSImage.SymbolConfiguration(pointSize: size, weight: .medium)
      b.image = NSImage(systemSymbolName: sym, accessibilityDescription: tip)?.withSymbolConfiguration(cfg)
      b.bezelStyle = .accessoryBarAction
      b.isBordered = false
      b.contentTintColor = .secondaryLabelColor
      b.toolTip = tip
      b.target = self
      b.action = sel
      parent.addSubview(b)
    }

    urlRowDivider.wantsLayer = true
    urlRow.addSubview(urlRowDivider)
    applyDividerColors()

    urlField.placeholderString = "Search, enter URL, or /path/to/file"
    urlField.font = .systemFont(ofSize: 12)
    urlField.bezelStyle = .roundedBezel
    urlField.focusRingType = .none
    urlField.lineBreakMode = .byTruncatingTail
    urlField.usesSingleLineMode = true
    urlField.delegate = self
    urlField.target = self
    urlField.action = #selector(submitURL)
    urlRow.addSubview(urlField)

    filePathPill.onClick = { [weak self] in self?.focusURL() }
    topBar.addSubview(filePathPill)

    root.addSubview(topBar)
    root.addSubview(urlRow)
    root.addSubview(webContainer)

    let first = StageTab(panel: self)
    tabs = [first]
    activeIndex = 0
    webContainer.addSubview(first.web)

    layout()
    updateChrome()
  }

  private func applyDividerColors() {
    guard let root = window.contentView else { return }
    root.effectiveAppearance.performAsCurrentDrawingAppearance {
      root.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
      let sep = NSColor.separatorColor.withAlphaComponent(0.28).cgColor
      topDivider.layer?.backgroundColor = sep
      urlRowDivider.layer?.backgroundColor = sep
    }
  }

  func windowDidResize(_ notification: Notification) {
    layout()
  }

  func windowDidBecomeKey(_ notification: Notification) {
    lastActive = Date()
    if !App.shared.tracker.rexWasActive {
      App.shared.tracker.rexWasActive = true
      pendingFocus = true
      App.shared.activateRex()
    }
    Rex.async(["focus", "-s", session, id])
  }

  var isMultiTab: Bool { tabs.count > 1 }
  var isLocalFileActive: Bool { activeTabOrNil?.target.isLocalFile ?? false }
  /// Only show a secondary URL input strip when needed: multi-tab Web browsing OR explicit ⌘L editing.
  /// Local files (Markdown, Images, Video, Audio, PDF, HTML) stay strictly single-row (32px total).
  var showSecondaryURLRow: Bool {
    if zenMode { return false }
    if isMultiTab { return editingURL || !isLocalFileActive }
    return false
  }
  /// Inline URL input mode inside single-row topBar (when 1 tab and Web or editingURL).
  var showInlineURLInTopBar: Bool {
    !zenMode && !isMultiTab && (editingURL || !isLocalFileActive)
  }

  private func reparent(_ views: [NSView], to container: NSView) {
    for v in views where v.superview !== container {
      v.removeFromSuperview()
      container.addSubview(v)
    }
  }

  private func endEditingURL(relayout: Bool = false) {
    let wasEditing = editingURL
    editingURL = false
    if let editor = urlField.currentEditor(), window.firstResponder === editor {
      window.makeFirstResponder(activeTabOrNil?.web)
    }
    if relayout && wasEditing {
      layout()
      updateChrome()
    }
  }

  private func layoutCompactNav(for tab: StageTab, defaultLeft: CGFloat) -> CGFloat {
    let showBack = tab.canGoBack || tab.canGoForward
    let showFwd = tab.canGoForward
    if showBack {
      reparent([backButton, forwardButton], to: topBar)
      backButton.isHidden = false
      backButton.frame = NSRect(x: 6, y: 5, width: 22, height: 22)
      forwardButton.isHidden = !showFwd
      if showFwd {
        forwardButton.frame = NSRect(x: 28, y: 5, width: 22, height: 22)
        return 54
      }
      return 30
    }
    backButton.isHidden = true
    forwardButton.isHidden = true
    return defaultLeft
  }

  private func layoutBrowserBar(in container: NSView, for tab: StageTab, y: CGFloat, rightLimit: CGFloat) {
    reparent([backButton, forwardButton, reloadButton, urlField], to: container)
    let showNav = !tab.target.isLocalFile || tab.target.kind == .localHTML || tab.canGoBack || tab.canGoForward
    backButton.isHidden = !showNav
    forwardButton.isHidden = !showNav
    reloadButton.isHidden = !showNav
    urlField.isHidden = false
    if showNav {
      backButton.frame = NSRect(x: 6, y: y, width: 24, height: 22)
      forwardButton.frame = NSRect(x: 30, y: y, width: 24, height: 22)
      reloadButton.frame = NSRect(x: 54, y: y, width: 24, height: 22)
    }
    let leftX: CGFloat = showNav ? 84 : 8
    urlField.frame = NSRect(x: leftX, y: y, width: max(0, rightLimit - leftX), height: 22)
  }

  private func positionNewTabButton(contentRight: CGFloat) {
    let plusX = min(tabScroll.frame.maxX + 2, tabScroll.frame.minX + contentRight + 4)
    newTabButton.frame = NSRect(x: plusX, y: 5, width: 22, height: 22)
  }

  func layout() {
    guard let root = window.contentView, let currentTab = activeTabOrNil else { return }
    let b = root.bounds
    let th: CGFloat = zenMode ? 0 : Panel.topBarHeight
    let uh: CGFloat = showSecondaryURLRow ? Panel.urlRowHeight : 0

    topBar.isHidden = zenMode
    urlRow.isHidden = !showSecondaryURLRow

    if !zenMode {
      topBar.frame = NSRect(x: 0, y: b.height - th, width: b.width, height: th)
      topDivider.frame = NSRect(x: 0, y: 0, width: b.width, height: 0.5)
      topDivider.isHidden = showSecondaryURLRow

      // Right action cluster inside the unified 32px topBar: [ ✨ ] [ ↗ ] [ ⋯ ]
      let showExt = currentTab.target.isLocalFile && !editingURL
      contextButton.isHidden = false
      externalButton.isHidden = !showExt
      moreButton.isHidden = false

      var rightEdge = b.width - 8
      moreButton.frame = NSRect(x: max(0, rightEdge - 22), y: 5, width: 22, height: 22)
      rightEdge -= 24
      if showExt {
        externalButton.frame = NSRect(x: max(0, rightEdge - 22), y: 5, width: 22, height: 22)
        rightEdge -= 24
      }
      contextButton.frame = NSRect(x: max(0, rightEdge - 22), y: 5, width: 22, height: 22)
      rightEdge -= 26

      if isMultiTab {
        // Multi-tab unified strip: [‹ ›]? [ Tabs ... ] [+]        [ ✨ ↗ ⋯ ]
        tabScroll.isHidden = false
        filePathPill.isHidden = true
        newTabButton.isHidden = false

        var leftStart: CGFloat = 6
        if !showSecondaryURLRow {
          leftStart = layoutCompactNav(for: currentTab, defaultLeft: 6)
          reloadButton.isHidden = true
          urlField.isHidden = true
        }

        let maxTabsRight = max(leftStart, rightEdge - 28)
        tabScroll.frame = NSRect(x: leftStart, y: 4, width: max(0, maxTabsRight - leftStart), height: 24)
        let contentRight = rebuildTabBar(force: false)
        positionNewTabButton(contentRight: contentRight)

        if showSecondaryURLRow {
          urlRow.frame = NSRect(x: 0, y: b.height - th - uh, width: b.width, height: uh)
          urlRowDivider.frame = NSRect(x: 0, y: 0, width: b.width, height: 0.5)
          layoutBrowserBar(in: urlRow, for: currentTab, y: 3.5, rightLimit: b.width - 8)
        }
      } else {
        // Single-tab unified 32px strip (zero second row!)
        tabScroll.isHidden = true
        newTabButton.isHidden = false
        newTabButton.frame = NSRect(x: max(0, rightEdge - 22), y: 5, width: 22, height: 22)
        rightEdge -= 26

        if showInlineURLInTopBar {
          filePathPill.isHidden = true
          layoutBrowserBar(in: topBar, for: currentTab, y: 5, rightLimit: rightEdge - 4)
        } else {
          let leftX = layoutCompactNav(for: currentTab, defaultLeft: 8)
          reloadButton.isHidden = true
          urlField.isHidden = true
          filePathPill.isHidden = false
          filePathPill.frame = NSRect(x: leftX, y: 4.5, width: max(0, rightEdge - leftX - 4), height: 23)
        }
      }
    }

    webContainer.frame = NSRect(x: 0, y: 0, width: b.width, height: max(0, b.height - th - uh))
    for (idx, t) in tabs.enumerated() {
      t.web.frame = webContainer.bounds
      t.web.isHidden = (idx != activeIndex)
    }
  }

  @discardableResult
  func rebuildTabBar(force: Bool = false) -> CGFloat {
    guard !zenMode && isMultiTab else { lastTabRenderKey = ""; return 0 }
    let availW = max(60, tabScroll.bounds.width)
    let gap: CGFloat = 3
    let n = CGFloat(tabs.count)
    let idealW = floor((availW - gap * max(0, n - 1)) / max(1, n))
    let itemW = min(192, max(88, idealW))
    let contentW = n * itemW + gap * max(0, n - 1)
    let key = "\(activeIndex)|\(Int(availW))|" + tabs.map { "\($0.id):\($0.target.kind.rawValue):\($0.isWatching):\($0.displayTitle)" }.joined(separator: "|")
    if !force && key == lastTabRenderKey { return min(availW, contentW) }
    lastTabRenderKey = key

    tabStrip.subviews.forEach { $0.removeFromSuperview() }
    tabStrip.frame = NSRect(x: 0, y: 0, width: max(availW, contentW), height: 24)

    for (idx, t) in tabs.enumerated() {
      let x = CGFloat(idx) * (itemW + gap)
      let v = TabItemView(
        index: idx,
        title: t.displayTitle,
        symbolName: t.target.kind.sfSymbol,
        tooltip: t.target.displayPath,
        active: idx == activeIndex,
        watching: t.isWatching,
        frame: NSRect(x: x, y: 0.5, width: itemW, height: 23)
      )
      v.onSelect = { [weak self] i in self?.selectTab(i) }
      v.onClose = { [weak self] i in self?.closeTabOrPanel(at: i) }
      tabStrip.addSubview(v)
    }
    let activeX = CGFloat(activeIndex) * (itemW + gap)
    tabStrip.scrollToVisible(NSRect(x: activeX, y: 0, width: itemW, height: 23))
    return min(availW, contentW)
  }

  func tab(for webView: WKWebView) -> StageTab? {
    tabs.first { $0.web === webView }
  }

  func updateChrome() {
    guard let currentTab = activeTabOrNil else { return }
    backButton.isEnabled = currentTab.canGoBack
    forwardButton.isEnabled = currentTab.canGoForward

    let isEditingField = urlField.currentEditor().map { window.firstResponder === $0 } ?? false
    if !isEditingField {
      editingURL = false
      urlField.stringValue = currentTab.editableLocationString
    }
    if currentTab.target.isLocalFile {
      filePathPill.configure(target: currentTab.target, watching: currentTab.isWatching)
    }

    let navKey = "\(currentTab.canGoBack)|\(currentTab.canGoForward)"
    let navChanged = navKey != lastNavRevealKey
    if navChanged { lastNavRevealKey = navKey }

    let wantURLRow = showSecondaryURLRow
    let wantInlineURL = showInlineURLInTopBar
    let chromeMismatch = !zenMode && (
      (urlRow.isHidden == wantURLRow)
      || (tabScroll.isHidden == isMultiTab)
      || (filePathPill.isHidden == (!isMultiTab && !wantInlineURL))
      || (externalButton.isHidden == (currentTab.target.isLocalFile && !editingURL))
    )

    if navChanged || chromeMismatch {
      layout()
    } else if !zenMode && isMultiTab {
      positionNewTabButton(contentRight: rebuildTabBar())
    }

    let title = currentTab.displayTitle
    let suffix = tabs.count > 1 ? " (\(activeIndex + 1)/\(tabs.count))" : ""
    let label = String((title + suffix).prefix(80))
    if !title.isEmpty && label != lastLabel {
      lastLabel = label
      Rex.setLabel(block: id, session: session, label)
    }
  }

  func info() -> [String: Any] {
    guard let currentTab = activeTabOrNil else {
      return ["id": id, "session": session, "window_id": windowID, "tab_count": 0, "tabs": []]
    }
    let tabList: [[String: Any]] = tabs.enumerated().map { idx, t in
      t.infoDict(index: idx, active: idx == activeIndex)
    }
    return [
      "id": id,
      "session": session,
      "window_id": windowID,
      "kind": currentTab.target.kind.rawValue,
      "target": currentTab.target.displayPath,
      "url": currentTab.currentURLString,
      "title": currentTab.displayTitle,
      "loading": currentTab.web.isLoading,
      "visible": visible,
      "occluded": occluded,
      "zen_mode": zenMode,
      "watching": currentTab.isWatching,
      "error": orNull(currentTab.lastError),
      "tab_count": tabs.count,
      "active_tab": activeIndex,
      "remote_url": MediaServer.shared.remoteHubURL(paneID: id),
      "tabs": tabList,
    ]
  }

  func persistTabs() {
    guard !suppressingPersist else { return }
    StageStateStore.shared.save(panel: self)
  }

  func restoreTabs(_ rawTargets: [String], activeIndex wantIndex: Int) {
    let parsed = rawTargets.compactMap { StageTarget.parse($0) }
    guard !parsed.isEmpty else { return }
    suppressingPersist = true
    for (idx, target) in parsed.enumerated() {
      let t: StageTab
      if idx == 0, tabs.count == 1, let first = activeTabOrNil, first.isBlank {
        t = first
      } else {
        t = StageTab(panel: self)
        tabs.append(t)
        webContainer.addSubview(t.web)
      }
      t.load(target)
    }
    activeIndex = min(max(0, wantIndex), max(0, tabs.count - 1))
    suppressingPersist = false
    layout()
    updateChrome()
    persistTabs()
  }

  func findTabIndex(matching target: StageTarget) -> Int? {
    guard !target.canonicalKey.isEmpty else { return nil }
    return tabs.firstIndex { $0.canonicalURLKey == target.canonicalKey }
  }

  @discardableResult
  func openOrFocusTarget(_ target: StageTarget, done: ((String?) -> Void)? = nil) -> Bool {
    if let existing = findTabIndex(matching: target) {
      selectTab(existing)
      done?(nil)
      return true
    }
    endEditingURL()
    if tabs.count == 1, let first = activeTabOrNil, first.isBlank {
      first.load(target, done: done)
      layout()
      updateChrome()
      persistTabs()
      return false
    }
    let prev = activeTabOrNil
    let t = StageTab(panel: self)
    tabs.append(t)
    webContainer.addSubview(t.web)
    activeIndex = tabs.count - 1
    if prev?.target.kind == .video { prev?.pauseMedia() }
    layout()
    t.load(target, done: done)
    updateChrome()
    persistTabs()
    return false
  }

  @discardableResult
  func openOrFocusURL(_ raw: String, done: ((String?) -> Void)? = nil) -> Bool {
    guard let target = StageTarget.parse(raw) else { done?("bad url"); return false }
    return openOrFocusTarget(target, done: done)
  }

  @objc func addBlankTabAndFocusURL() {
    endEditingURL()
    let prev = activeTabOrNil
    let t = StageTab(panel: self)
    tabs.append(t)
    webContainer.addSubview(t.web)
    activeIndex = tabs.count - 1
    if prev?.target.kind == .video { prev?.pauseMedia() }
    layout()
    updateChrome()
    focusURL()
  }

  func selectTab(_ index: Int) {
    guard index >= 0 && index < tabs.count else { return }
    let prev = activeTabOrNil
    activeIndex = index
    if let prev, prev !== activeTabOrNil, prev.target.kind == .video {
      prev.pauseMedia()
    }
    endEditingURL()
    for (idx, t) in tabs.enumerated() {
      t.web.isHidden = (idx != activeIndex)
    }
    layout()
    updateChrome()
    persistTabs()
    if window.isKeyWindow, let current = activeTabOrNil {
      window.makeFirstResponder(current.web)
    }
  }

  func selectRelativeTab(_ delta: Int) {
    guard tabs.count > 1 else { return }
    let next = (activeIndex + delta % tabs.count + tabs.count) % tabs.count
    selectTab(next)
  }

  func closeTab(at index: Int) -> Bool {
    guard index >= 0 && index < tabs.count else { return !tabs.isEmpty }
    if tabs.count <= 1 { return false }
    endEditingURL()
    let removed = tabs.remove(at: index)
    removed.dispose()
    if activeIndex >= tabs.count { activeIndex = tabs.count - 1 }
    else if index < activeIndex { activeIndex -= 1 }
    layout()
    updateChrome()
    persistTabs()
    if window.isKeyWindow, let current = activeTabOrNil {
      window.makeFirstResponder(current.web)
    }
    return true
  }

  func closeTabOrPanel(at index: Int) {
    if !closeTab(at: index) {
      let sid = session, bid = id
      App.shared.closePanel(bid, forgetState: true)
      App.shared.activateRex()
      Rex.async(["block", "close", "-s", sid, bid])
    }
  }

  func load(_ raw: String, done: ((String?) -> Void)? = nil) {
    guard let target = StageTarget.parse(raw) else { done?("bad url"); return }
    guard let currentTab = activeTabOrNil else { done?("pane closed"); return }
    endEditingURL()
    currentTab.load(target, done: done)
    layout()
    updateChrome()
    persistTabs()
  }

  var refusedError: String? { activeTabOrNil?.refusedError }

  func waitForLoad(_ done: @escaping (String?) -> Void) {
    guard let currentTab = activeTabOrNil else { done("pane closed"); return }
    currentTab.waitForLoad(done)
  }

  func finishWaiters(_ err: String?) {
    activeTabOrNil?.finishWaiters(err)
  }

  @objc func goBack() { activeTabOrNil?.goBack() }
  @objc func goForward() { activeTabOrNil?.goForward() }
  @objc func reload() { activeTabOrNil?.triggerLiveReload() }

  @objc func copyAgentContext() {
    guard let currentTab = activeTabOrNil else { return }
    let wantShot = currentTab.target.kind == .web || currentTab.target.kind == .localHTML || currentTab.target.kind == .video
    currentTab.captureContext(includeScreenshot: wantShot) { [weak self] ctx in
      guard let self, let md = ctx["markdown"] as? String else { return }
      NSPasteboard.general.clearContents()
      NSPasteboard.general.setString(md, forType: .string)
      self.activeTabOrNil?.showToast("Agent context copied")
      let okCfg = NSImage.SymbolConfiguration(pointSize: 11.5, weight: .semibold)
      self.contextButton.image = NSImage(systemSymbolName: "checkmark", accessibilityDescription: "Copied")?.withSymbolConfiguration(okCfg)
      self.contextButton.contentTintColor = .systemGreen
      DispatchQueue.main.asyncAfter(deadline: .now() + 1.1) { [weak self] in
        guard let self else { return }
        let cfg = NSImage.SymbolConfiguration(pointSize: 11.5, weight: .medium)
        self.contextButton.image = NSImage(systemSymbolName: "sparkles", accessibilityDescription: "Copy Context for Agent (⇧⌘C)")?.withSymbolConfiguration(cfg)
        self.contextButton.contentTintColor = .secondaryLabelColor
      }
    }
  }

  @objc func copyFilePath() {
    guard let currentTab = activeTabOrNil, let url = currentTab.target.sourceURL else { return }
    let text = url.isFileURL ? url.standardizedFileURL.path : url.absoluteString
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(text, forType: .string)
    currentTab.showToast("Path copied")
  }

  @objc func revealInFinder() {
    guard let url = activeTabOrNil?.target.sourceURL, url.isFileURL else { return }
    NSWorkspace.shared.activateFileViewerSelecting([url])
  }

  @objc func openExternal() {
    guard let url = activeTabOrNil?.target.sourceURL else { return }
    Links.forward(url)
  }

  @objc func toggleZenMode() {
    zenMode.toggle()
    layout()
    if zenMode {
      activeTabOrNil?.showToast("Zen Mode · ⇧⌘I to restore")
    }
  }

  @objc func showMoreMenu() {
    guard let currentTab = activeTabOrNil else { return }
    let menu = NSMenu()
    if currentTab.target.isLocalFile {
      let header = NSMenuItem(title: currentTab.target.displayPath, action: nil, keyEquivalent: "")
      header.isEnabled = false
      menu.addItem(header)
      menu.addItem(.separator())
      let cp = NSMenuItem(title: "Copy File Path", action: #selector(copyFilePath), keyEquivalent: "")
      cp.target = self
      menu.addItem(cp)
      let rv = NSMenuItem(title: "Reveal in Finder", action: #selector(revealInFinder), keyEquivalent: "")
      rv.target = self
      menu.addItem(rv)
      menu.addItem(.separator())
    }
    let go = NSMenuItem(title: "Go to URL or Path…", action: #selector(focusURL), keyEquivalent: "l")
    go.target = self
    menu.addItem(go)
    let rl = NSMenuItem(title: "Reload", action: #selector(reload), keyEquivalent: "r")
    rl.target = self
    menu.addItem(rl)
    let ctx = NSMenuItem(title: "Copy Context for Agent", action: #selector(copyAgentContext), keyEquivalent: "C")
    ctx.keyEquivalentModifierMask = [.command, .shift]
    ctx.target = self
    menu.addItem(ctx)
    if currentTab.target.sourceURL != nil {
      let ext = NSMenuItem(title: "Open in External App", action: #selector(openExternal), keyEquivalent: "o")
      ext.target = self
      menu.addItem(ext)
    }
    menu.addItem(.separator())
    let zen = NSMenuItem(title: zenMode ? "Show Top Bar" : "Zen Mode (Hide Top Bar)", action: #selector(toggleZenMode), keyEquivalent: "I")
    zen.keyEquivalentModifierMask = [.command, .shift]
    zen.state = zenMode ? .on : .off
    zen.target = self
    menu.addItem(zen)

    menu.popUp(positioning: nil, at: NSPoint(x: 0, y: -4), in: moreButton)
  }

  @objc func submitURL() {
    let text = urlField.stringValue
    endEditingURL()
    load(text)
    if let current = activeTabOrNil {
      window.makeFirstResponder(current.web)
    }
  }

  func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
    if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
      endEditingURL(relayout: true)
      return true
    }
    return false
  }

  func controlTextDidEndEditing(_ obj: Notification) {
    if editingURL {
      editingURL = false
      layout()
      updateChrome()
    }
  }

  @objc func focusURL() {
    guard let currentTab = activeTabOrNil else { return }
    if zenMode { zenMode = false }
    editingURL = true
    urlField.stringValue = currentTab.editableLocationString
    layout()
    window.makeFirstResponder(urlField)
    urlField.currentEditor()?.selectAll(nil)
  }

  func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
    tab(for: webView)?.lastError = nil
  }

  func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
    tab(for: webView)?.didCommitNavigation()
  }

  func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
    let t = tab(for: webView)
    t?.lastError = nil
    t?.didCommitNavigation()
    t?.syncFromWebNavigation()
    t?.finishWaiters(nil)
    updateChrome()
    persistTabs()
  }

  func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { failed(webView, error) }
  func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { failed(webView, error) }

  func failed(_ webView: WKWebView, _ error: Error) {
    let e = error as NSError
    if e.domain == NSURLErrorDomain && e.code == NSURLErrorCancelled { return }
    let t = tab(for: webView)
    t?.lastError = e.localizedDescription
    t?.finishWaiters(t?.lastError)
  }

  var popups: [Popup] = []

  func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
               for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
    let isPopup = windowFeatures.width != nil || windowFeatures.height != nil || navigationAction.navigationType == .other
    if !isPopup {
      if let url = navigationAction.request.url { openOrFocusURL(url.absoluteString) }
      return nil
    }
    let popup = Popup(configuration: configuration, features: windowFeatures, parent: window)
    popup.onClose = { [weak self, weak popup] in self?.popups.removeAll { $0 === popup } }
    popups.append(popup)
    return popup.web
  }

  func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
               decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
    if navigationAction.modifierFlags.contains(.command), let url = navigationAction.request.url,
       navigationAction.navigationType == .linkActivated {
      openOrFocusURL(url.absoluteString)
      decisionHandler(.cancel)
      return
    }
    decisionHandler(.allow)
  }

  func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
               initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
    let a = NSAlert(); a.messageText = message; a.beginSheetModal(for: window) { _ in completionHandler() }
  }

  func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
               initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
    let a = NSAlert(); a.messageText = message; a.addButton(withTitle: "OK"); a.addButton(withTitle: "Cancel")
    a.beginSheetModal(for: window) { completionHandler($0 == .alertFirstButtonReturn) }
  }

  func webView(_ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters,
               initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping ([URL]?) -> Void) {
    let p = NSOpenPanel(); p.allowsMultipleSelection = parameters.allowsMultipleSelection
    p.canChooseDirectories = parameters.allowsDirectories
    p.beginSheetModal(for: window) { completionHandler($0 == .OK ? p.urls : nil) }
  }

  func close() {
    editingURL = false
    window.delegate = nil
    window.makeFirstResponder(nil)
    let currentPopups = popups
    popups = []
    currentPopups.forEach { $0.window.close() }
    window.orderOut(nil)
    window.close()
    let currentTabs = tabs
    tabs = []
    currentTabs.forEach { $0.dispose() }
  }
}

final class Popup: NSObject, WKUIDelegate, WKNavigationDelegate, NSWindowDelegate {
  let web: WKWebView
  let window: NSWindow
  var onClose: (() -> Void)?

  init(configuration: WKWebViewConfiguration, features: WKWindowFeatures, parent: NSWindow) {
    let w = CGFloat(features.width?.doubleValue ?? 520), h = CGFloat(features.height?.doubleValue ?? 680)
    web = WKWebView(frame: NSRect(x: 0, y: 0, width: w, height: h), configuration: configuration)
    window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: w, height: h),
                      styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
    super.init()
    window.isReleasedWhenClosed = false
    window.contentView = web
    window.delegate = self
    web.uiDelegate = self
    web.navigationDelegate = self
    web.isInspectable = true
    let pf = parent.frame
    window.setFrameOrigin(NSPoint(x: pf.midX - w / 2, y: pf.midY - h / 2))
    window.level = .floating
    window.makeKeyAndOrderFront(nil)
    NSApp.activate(ignoringOtherApps: true)
  }

  func webViewDidClose(_ webView: WKWebView) { window.close() }
  func windowWillClose(_ n: Notification) {
    let cb = onClose
    onClose = nil
    window.delegate = nil
    web.uiDelegate = nil
    web.navigationDelegate = nil
    cb?()
  }
  func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { window.title = webView.title ?? "" }
}
