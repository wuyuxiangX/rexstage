import Foundation

enum Rex {
  static let queue = DispatchQueue(label: "rexstage.rex", attributes: .concurrent)

  static func makeProcess(_ args: [String]) -> Process {
    let bin = config.rexBin
    let p = Process()
    if bin.contains("/") {
      p.executableURL = URL(fileURLWithPath: bin)
      p.arguments = args
    } else {
      p.executableURL = URL(fileURLWithPath: "/usr/bin/env")
      p.arguments = [bin] + args
    }
    p.standardInput = FileHandle.nullDevice
    return p
  }

  @discardableResult
  static func run(_ args: [String]) -> Data? {
    let p = makeProcess(args)
    let out = Pipe()
    p.standardOutput = out
    p.standardError = FileHandle.nullDevice
    defer { try? out.fileHandleForReading.close() }
    do { try p.run() } catch { log("rex failed: \(error)"); return nil }
    let data = (try? out.fileHandleForReading.readToEnd()) ?? Data()
    p.waitUntilExit()
    return p.terminationStatus == 0 ? data : nil
  }

  static func view(_ session: String) -> [String: Any]? {
    guard let payload = try? JSONSerialization.data(withJSONObject: ["session_id": session]),
          let args = String(data: payload, encoding: .utf8),
          let data = run(["api", "call", "session.view", args]) else { return nil }
    return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
  }

  static func async(_ args: [String]) { queue.async { run(args) } }

  static var version: String?
  static func checkVersion() {
    queue.async {
      let bin = config.rexBin
      let v = run(["version"]).map { String(decoding: $0, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines) }
      DispatchQueue.main.async { version = v }
      if v == nil { log("can't run rex at \(bin); set rex_bin in ~/.rexstage/config.json") }
    }
  }

  struct Grid { let columns, rows, cellWidth, cellHeight: Double }

  static func size(block: String, session: String) -> (displayed: Bool, grid: Grid?)? {
    guard let data = run(["block", "call", "-s", session, "-b", block, "size"]),
          let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
    let shown = !((o["desired"] as? [Any]) ?? []).isEmpty
    func n(_ k: String) -> Double? { (o[k] as? NSNumber)?.doubleValue }
    guard let c = n("columns"), let r = n("rows"), let w = n("cell_width_px"), let h = n("cell_height_px") else { return (shown, nil) }
    return (shown, Grid(columns: c, rows: r, cellWidth: w, cellHeight: h))
  }

  static let labelQueue = DispatchQueue(label: "rexstage.label")
  static var pendingLabels: [String: (String, String)] = [:]
  static let labelLock = NSLock()

  static func setLabel(block: String, session: String, _ label: String) {
    labelLock.lock(); pendingLabels[block] = (session, label); labelLock.unlock()
    labelQueue.async {
      labelLock.lock(); let next = pendingLabels.removeValue(forKey: block); labelLock.unlock()
      guard let (session, label) = next else { return }
      run(["block", "rename", "-s", session, "--", block, label])
    }
  }
}
