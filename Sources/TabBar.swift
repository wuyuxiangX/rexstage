import AppKit

final class TabItemView: NSView {
  let index: Int
  let active: Bool
  let watching: Bool
  let iconView = NSImageView()
  let titleLabel = NSTextField(labelWithString: "")
  let liveDot = NSView()
  let closeButton = NSButton()
  var onSelect: ((Int) -> Void)?
  var onClose: ((Int) -> Void)?
  private var hovered = false

  init(index: Int, title: String, symbolName: String, tooltip: String, active: Bool, watching: Bool, frame: NSRect) {
    self.index = index
    self.active = active
    self.watching = watching
    super.init(frame: frame)
    self.toolTip = tooltip
    wantsLayer = true
    layer?.cornerRadius = 7
    layer?.borderWidth = active ? 0.5 : 0

    let iconCfg = NSImage.SymbolConfiguration(pointSize: 10.5, weight: active ? .semibold : .regular)
    iconView.image = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil)?
      .withSymbolConfiguration(iconCfg)
    iconView.contentTintColor = active ? .labelColor : .tertiaryLabelColor
    iconView.frame = NSRect(x: 8, y: 4.5, width: 13, height: 14)
    addSubview(iconView)

    titleLabel.stringValue = title
    titleLabel.font = active ? .systemFont(ofSize: 11.5, weight: .medium) : .systemFont(ofSize: 11.5, weight: .regular)
    titleLabel.textColor = active ? .labelColor : .secondaryLabelColor
    titleLabel.lineBreakMode = .byTruncatingTail
    titleLabel.maximumNumberOfLines = 1
    addSubview(titleLabel)

    liveDot.wantsLayer = true
    liveDot.layer?.cornerRadius = 2.5
    liveDot.toolTip = "Live watching for file changes"
    addSubview(liveDot)

    let closeCfg = NSImage.SymbolConfiguration(pointSize: 9, weight: .semibold)
    closeButton.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: "Close Tab")?
      .withSymbolConfiguration(closeCfg)
    closeButton.imageScaling = .scaleProportionallyDown
    closeButton.isBordered = false
    closeButton.bezelStyle = .accessoryBarAction
    closeButton.contentTintColor = active ? .secondaryLabelColor : .tertiaryLabelColor
    closeButton.target = self
    closeButton.action = #selector(closeClicked)
    addSubview(closeButton)

    applyAppearance()
    updateAccessoryLayout()

    let area = NSTrackingArea(
      rect: bounds,
      options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
      owner: self,
      userInfo: nil
    )
    addTrackingArea(area)
  }

  required init?(coder: NSCoder) { fatalError() }

  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

  private func updateAccessoryLayout() {
    let showClose = hovered || active
    closeButton.isHidden = !showClose
    let showDot = active && watching && !hovered
    liveDot.isHidden = !showDot
    var rightPad: CGFloat = 8
    if showClose {
      closeButton.frame = NSRect(x: max(8, bounds.width - 20), y: 3.5, width: 16, height: 16)
      rightPad = 22
      if showDot {
        liveDot.frame = NSRect(x: max(8, bounds.width - 28), y: 9, width: 5, height: 5)
        rightPad = 32
      }
    }
    titleLabel.frame = NSRect(x: 24, y: 3.5, width: max(16, bounds.width - 24 - rightPad), height: 16)
  }

  private func applyAppearance() {
    effectiveAppearance.performAsCurrentDrawingAppearance {
      let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
      if active {
        layer?.backgroundColor = isDark
          ? NSColor.white.withAlphaComponent(0.11).cgColor
          : NSColor.white.withAlphaComponent(0.95).cgColor
        layer?.borderColor = isDark
          ? NSColor.white.withAlphaComponent(0.10).cgColor
          : NSColor.black.withAlphaComponent(0.08).cgColor
        layer?.shadowColor = NSColor.black.cgColor
        layer?.shadowOpacity = isDark ? 0.18 : 0.06
        layer?.shadowRadius = 2.5
        layer?.shadowOffset = NSSize(width: 0, height: -0.5)
      } else {
        layer?.backgroundColor = hovered
          ? NSColor.labelColor.withAlphaComponent(0.055).cgColor
          : NSColor.clear.cgColor
        layer?.borderColor = NSColor.clear.cgColor
        layer?.shadowOpacity = 0
      }
      liveDot.layer?.backgroundColor = NSColor.systemGreen.withAlphaComponent(0.88).cgColor
    }
  }

  override func viewDidChangeEffectiveAppearance() {
    super.viewDidChangeEffectiveAppearance()
    applyAppearance()
  }

  override func mouseEntered(with event: NSEvent) {
    hovered = true
    applyAppearance()
    updateAccessoryLayout()
  }

  override func mouseExited(with event: NSEvent) {
    hovered = false
    applyAppearance()
    updateAccessoryLayout()
  }

  override func mouseDown(with event: NSEvent) {
    onSelect?(index)
  }

  @objc func closeClicked() {
    onClose?(index)
  }
}
