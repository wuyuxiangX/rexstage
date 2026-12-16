import AppKit

private final class HUDWindow: NSPanel {
  var onKey: ((NSEvent) -> Bool)?
  override var canBecomeKey: Bool { true }
  override var canBecomeMain: Bool { true }
  override func keyDown(with event: NSEvent) {
    if onKey?(event) == true { return }
    super.keyDown(with: event)
  }
}

private final class HUDContainerView: NSVisualEffectView {
  let badgeLabel: NSTextField
  let sepView: NSView

  init(frame: NSRect, badge: NSTextField, sep: NSView) {
    self.badgeLabel = badge
    self.sepView = sep
    super.init(frame: frame)
    material = .menu
    blendingMode = .behindWindow
    state = .active
    wantsLayer = true
    layer?.cornerRadius = 11
    layer?.masksToBounds = true
    layer?.borderWidth = 1
    applyColors()
  }

  required init?(coder: NSCoder) { fatalError() }

  func applyColors() {
    effectiveAppearance.performAsCurrentDrawingAppearance {
      layer?.borderColor = NSColor.separatorColor.withAlphaComponent(0.45).cgColor
      badgeLabel.layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(0.07).cgColor
      sepView.layer?.backgroundColor = NSColor.separatorColor.withAlphaComponent(0.32).cgColor
    }
  }

  override func viewDidChangeEffectiveAppearance() {
    super.viewDidChangeEffectiveAppearance()
    applyColors()
  }
}

private final class HUDRowView: NSView {
  let index: Int
  let keyBadge = NSTextField(labelWithString: "")
  let iconView = NSImageView()
  let titleLabel = NSTextField(labelWithString: "")
  var onHover: ((Int) -> Void)?
  var onTrigger: ((Int) -> Void)?
  var selected = false { didSet { applyStyle() } }
  private let usesTemplateIcon: Bool

  init(index: Int, shortcut: String, icon: NSImage?, isTemplate: Bool, title: String, frame: NSRect) {
    self.index = index
    self.usesTemplateIcon = isTemplate
    super.init(frame: frame)
    wantsLayer = true
    layer?.cornerRadius = 7

    iconView.image = icon
    iconView.imageScaling = .scaleProportionallyDown
    iconView.frame = NSRect(x: 10, y: (frame.height - 18) / 2, width: 18, height: 18)
    addSubview(iconView)

    titleLabel.stringValue = title
    titleLabel.font = .systemFont(ofSize: 13, weight: .medium)
    titleLabel.lineBreakMode = .byTruncatingTail
    titleLabel.maximumNumberOfLines = 1
    titleLabel.frame = NSRect(x: 35, y: (frame.height - 17) / 2, width: frame.width - 68, height: 17)
    addSubview(titleLabel)

    keyBadge.stringValue = shortcut
    keyBadge.font = .monospacedSystemFont(ofSize: 10.5, weight: .semibold)
    keyBadge.alignment = .center
    keyBadge.wantsLayer = true
    keyBadge.layer?.cornerRadius = 4
    keyBadge.frame = NSRect(x: frame.width - 30, y: (frame.height - 18) / 2, width: 22, height: 18)
    addSubview(keyBadge)

    let area = NSTrackingArea(
      rect: bounds,
      options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
      owner: self,
      userInfo: nil
    )
    addTrackingArea(area)
    applyStyle()
  }

  required init?(coder: NSCoder) { fatalError() }

  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

  private func applyStyle() {
    effectiveAppearance.performAsCurrentDrawingAppearance {
      if selected {
        layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.24).cgColor
        if usesTemplateIcon { iconView.contentTintColor = .controlAccentColor }
        titleLabel.textColor = .labelColor
        keyBadge.textColor = .labelColor
        keyBadge.layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.30).cgColor
      } else {
        layer?.backgroundColor = NSColor.clear.cgColor
        if usesTemplateIcon { iconView.contentTintColor = .secondaryLabelColor }
        titleLabel.textColor = .labelColor
        keyBadge.textColor = .secondaryLabelColor
        keyBadge.layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(0.08).cgColor
      }
    }
  }

  override func viewDidChangeEffectiveAppearance() {
    super.viewDidChangeEffectiveAppearance()
    applyStyle()
  }

  override func mouseEntered(with event: NSEvent) {
    onHover?(index)
  }

  override func mouseDown(with event: NSEvent) {
    onTrigger?(index)
  }
}

/// Compact Raycast/context-menu style "Open With" chooser anchored right at the mouse cursor.
final class OpenWithHUD: NSObject, NSWindowDelegate {
  static let shared = OpenWithHUD()

  struct Action {
    let shortcut: String
    let icon: NSImage?
    let isTemplate: Bool
    let title: String
    let run: () -> Void
  }

  private var panel: HUDWindow?
  private var rows: [HUDRowView] = []
  private var actions: [Action] = []
  private var selectedIndex = 0
  private var outsideClickMonitor: Any?

  private static func symbolIcon(_ name: String) -> NSImage? {
    let cfg = NSImage.SymbolConfiguration(pointSize: 13.5, weight: .medium)
    let img = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(cfg)
    img?.isTemplate = true
    return img
  }

  func show(for url: URL, origin: ClickOrigin? = nil) {
    dismiss(reactivateRex: false)
    let target = StageTarget.from(url: url)
    let savedOrigin = origin ?? App.shared.tracker.consumeClickOrigin(for: url)

    let fallbackApp = Links.fallbackAppURL(for: url)
    let fallbackName = Links.appDisplayName(for: fallbackApp)
    let fallbackAppIcon: NSImage? = fallbackApp.map {
      let img = NSWorkspace.shared.icon(forFile: $0.path)
      img.size = NSSize(width: 18, height: 18)
      return img
    }

    var list: [Action] = [
      Action(
        shortcut: "⏎",
        icon: Self.symbolIcon("rectangle.split.2x1"),
        isTemplate: true,
        title: "在 RexStage 右侧分屏打开",
        run: {
          let c = config
          App.shared.smartOpen(
            url: url.absoluteString,
            session: savedOrigin?.session,
            anchorBlock: savedOrigin?.block,
            newPane: c.linkTarget == "tab",
            openInNewRexTab: c.linkTarget == "tab",
            focus: true
          ) { ok in
            if !ok { DispatchQueue.main.async { Links.forward(url) } }
          }
        }
      ),
      Action(
        shortcut: "2",
        icon: fallbackAppIcon ?? Self.symbolIcon("arrow.up.forward.app"),
        isTemplate: fallbackAppIcon == nil,
        title: "用 \(fallbackName) 打开",
        run: { Links.forward(url) }
      ),
    ]

    if url.isFileURL {
      let finderIcon: NSImage? = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.finder").map {
        let img = NSWorkspace.shared.icon(forFile: $0.path)
        img.size = NSSize(width: 18, height: 18)
        return img
      }
      list.append(Action(
        shortcut: "3",
        icon: finderIcon ?? Self.symbolIcon("folder"),
        isTemplate: finderIcon == nil,
        title: "在 Finder 中显示",
        run: { NSWorkspace.shared.activateFileViewerSelecting([url]) }
      ))
    }

    let copyShortcut = String(list.count + 1)
    list.append(Action(
      shortcut: copyShortcut,
      icon: Self.symbolIcon("doc.on.doc"),
      isTemplate: true,
      title: url.isFileURL ? "复制路径" : "复制链接",
      run: {
        let text = url.isFileURL ? url.standardizedFileURL.path : url.absoluteString
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        App.shared.activateRex()
      }
    ))

    actions = list
    selectedIndex = 0

    let width: CGFloat = 310
    let headerH: CGFloat = 34
    let rowH: CGFloat = 34
    let rowGap: CGFloat = 2
    let pad: CGFloat = 6
    let rowsH = CGFloat(list.count) * rowH + CGFloat(max(0, list.count - 1)) * rowGap
    let height = headerH + rowsH + pad * 2 + 1

    let win = HUDWindow(
      contentRect: NSRect(x: 0, y: 0, width: width, height: height),
      styleMask: [.borderless],
      backing: .buffered,
      defer: false
    )
    win.isReleasedWhenClosed = false
    win.backgroundColor = .clear
    win.isOpaque = false
    win.hasShadow = true
    win.level = .floating
    win.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
    win.delegate = self
    win.onKey = { [weak self] e in self?.handleKey(e) ?? false }

    let badgeText = target.kind.badgeLabel.isEmpty ? "Open" : target.kind.badgeLabel
    let badge = NSTextField(labelWithString: badgeText)
    badge.font = .systemFont(ofSize: 10, weight: .semibold)
    badge.textColor = .tertiaryLabelColor
    badge.alignment = .center
    badge.wantsLayer = true
    badge.layer?.cornerRadius = 4
    badge.frame = NSRect(x: width - 48, y: height - 25, width: 38, height: 16)

    let sep = NSView(frame: NSRect(x: 0, y: height - headerH, width: width, height: 1))
    sep.wantsLayer = true

    let vfx = HUDContainerView(frame: NSRect(x: 0, y: 0, width: width, height: height), badge: badge, sep: sep)
    win.contentView = vfx

    let hdrIcon = NSImageView(frame: NSRect(x: 11, y: height - 25, width: 15, height: 15))
    hdrIcon.image = Self.symbolIcon(target.kind.sfSymbol)
    hdrIcon.contentTintColor = .secondaryLabelColor
    vfx.addSubview(hdrIcon)

    let titleField = NSTextField(labelWithString: target.displayName)
    titleField.font = .systemFont(ofSize: 12, weight: .semibold)
    titleField.textColor = .secondaryLabelColor
    titleField.lineBreakMode = .byTruncatingMiddle
    titleField.maximumNumberOfLines = 1
    titleField.toolTip = target.displayPath
    titleField.frame = NSRect(x: 31, y: height - 25, width: width - 84, height: 16)
    vfx.addSubview(titleField)
    vfx.addSubview(badge)
    vfx.addSubview(sep)
    vfx.applyColors()

    rows = []
    var y = height - headerH - 1 - pad - rowH
    for (idx, act) in list.enumerated() {
      let rv = HUDRowView(
        index: idx,
        shortcut: act.shortcut,
        icon: act.icon,
        isTemplate: act.isTemplate,
        title: act.title,
        frame: NSRect(x: pad, y: y, width: width - pad * 2, height: rowH)
      )
      rv.selected = (idx == 0)
      rv.onHover = { [weak self] i in self?.select(i) }
      rv.onTrigger = { [weak self] i in self?.trigger(i) }
      vfx.addSubview(rv)
      rows.append(rv)
      y -= (rowH + rowGap)
    }

    win.setFrameOrigin(cursorAnchoredOrigin(width: width, height: height))
    panel = win

    outsideClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
      DispatchQueue.main.async { self?.dismiss(reactivateRex: false) }
    }

    NSApp.activate(ignoringOtherApps: true)
    win.makeKeyAndOrderFront(nil)
  }

  private func cursorAnchoredOrigin(width: CGFloat, height: CGFloat) -> NSPoint {
    let mouse = NSEvent.mouseLocation
    let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
    let vis = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 800)
    var x = mouse.x + 10
    var y = mouse.y - height - 8
    if x + width > vis.maxX - 8 { x = mouse.x - width - 10 }
    if x < vis.minX + 8 { x = vis.minX + 8 }
    if y < vis.minY + 8 { y = mouse.y + 10 }
    if y + height > vis.maxY - 8 { y = vis.maxY - height - 8 }
    return NSPoint(x: round(x), y: round(y))
  }

  private func select(_ idx: Int) {
    guard idx >= 0 && idx < rows.count else { return }
    selectedIndex = idx
    for (i, r) in rows.enumerated() { r.selected = (i == idx) }
  }

  private func trigger(_ idx: Int) {
    guard idx >= 0 && idx < actions.count else { return }
    let action = actions[idx]
    dismiss(reactivateRex: false)
    action.run()
  }

  private func handleKey(_ e: NSEvent) -> Bool {
    let m = e.modifierFlags.intersection(.deviceIndependentFlagsMask)
    let c = e.charactersIgnoringModifiers?.lowercased() ?? ""
    if e.keyCode == 53 { dismiss(reactivateRex: true); return true }
    if e.keyCode == 36 || e.keyCode == 76 { trigger(selectedIndex); return true }
    if e.keyCode == 126 || (m.isEmpty && c == "k") {
      select((selectedIndex - 1 + rows.count) % max(1, rows.count)); return true
    }
    if e.keyCode == 125 || (m.isEmpty && c == "j") {
      select((selectedIndex + 1) % max(1, rows.count)); return true
    }
    if m.isEmpty, let n = Int(c), n >= 1 && n <= actions.count {
      trigger(n - 1); return true
    }
    return false
  }

  func dismiss(reactivateRex: Bool = false) {
    if let mon = outsideClickMonitor {
      NSEvent.removeMonitor(mon)
      outsideClickMonitor = nil
    }
    if let p = panel {
      panel = nil
      p.onKey = nil
      p.delegate = nil
      p.orderOut(nil)
      p.close()
    }
    rows = []
    actions = []
    if reactivateRex { App.shared.activateRex() }
  }

  func windowDidResignKey(_ notification: Notification) {
    if panel != nil { dismiss(reactivateRex: false) }
  }
}
