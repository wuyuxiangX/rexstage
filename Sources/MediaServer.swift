import Darwin
import Foundation
import Network
import Security
import UniformTypeIdentifiers

/// Local authenticated read-only media & viewer server on 127.0.0.1.
/// Uses a read-only `Auth.mediaToken` persisted in `~/.rexstage/media-token` (strictly isolated from `~/.rexstage/token`),
/// opaque allowlisted mount IDs, strict symlink canonicalization, and background-queue chunked HTTP 206 streaming.
final class MediaServer {
  static let shared = MediaServer()
  static let queue = DispatchQueue(label: "rexstage.media", qos: .userInitiated, attributes: .concurrent)

  private enum Mount {
    case singleFile(URL)
    case directory(URL)
    case comparePair(before: URL, after: URL)
  }

  private let lock = NSLock()
  private var mounts: [String: Mount] = [:]
  private var remotePathMounts: [String: (mountID: String, relPath: String)] = [:]
  private var remoteMountOrder: [String] = []

  static let imageExtensions: Set<String> = [
    "png", "jpg", "jpeg", "webp", "gif", "svg", "avif", "bmp", "ico", "heic", "heif",
  ]
  static let remoteAllowedExtensions: Set<String> = imageExtensions.union([
    "html", "htm", "xhtml", "md", "markdown", "mdx", "mmd", "mermaid",
    "mp4", "mov", "m4v", "webm", "mkv", "m4a", "mp3", "wav", "ogg", "flac", "aac", "pdf",
  ])

  var mountCount: Int {
    lock.lock(); defer { lock.unlock() }
    return mounts.count
  }

  private static func newMountID() -> String {
    var bytes = [UInt8](repeating: 0, count: 8)
    if SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) != errSecSuccess {
      var rng = SystemRandomNumberGenerator()
      for i in bytes.indices { bytes[i] = UInt8.random(in: 0...255, using: &rng) }
    }
    return bytes.map { String(format: "%02x", $0) }.joined()
  }

  static func encodeSegment(_ s: String) -> String {
    let allowed = CharacterSet.urlPathAllowed.subtracting(CharacterSet(charactersIn: "/?#%"))
    return s.addingPercentEncoding(withAllowedCharacters: allowed) ?? s
  }

  static func encodePath(_ relPath: String) -> String {
    relPath.split(separator: "/").map { encodeSegment(String($0)) }.joined(separator: "/")
  }

  static func isRegularFile(_ path: String) -> Bool {
    var st = stat()
    return stat(path, &st) == 0 && (st.st_mode & S_IFMT) == S_IFREG
  }

  /// Blocks broad/sensitive roots from ever being `.directory`-mounted (prevents exposing `~/.rexstage/token` or `~/.ssh`).
  private static func isUnsafeDirectoryMount(_ dirURL: URL) -> Bool {
    let p = dirURL.resolvingSymlinksInPath().standardizedFileURL.path
    let home = FileManager.default.homeDirectoryForCurrentUser.resolvingSymlinksInPath().standardizedFileURL.path
    let forbidden: Set<String> = [
      "/", "/Users", "/tmp", "/private/tmp", "/var", "/private/var", home,
      Config.dir.resolvingSymlinksInPath().standardizedFileURL.path,
      Config.legacyDir.resolvingSymlinksInPath().standardizedFileURL.path,
    ]
    return forbidden.contains(p)
  }

  func mountFile(_ fileURL: URL) -> String {
    let canonical = fileURL.resolvingSymlinksInPath().standardizedFileURL
    let id = Self.newMountID()
    lock.lock(); mounts[id] = .singleFile(canonical); lock.unlock()
    return id
  }

  func mountDirectory(_ dirURL: URL, fallbackFile: URL? = nil) -> String {
    let canonical = dirURL.resolvingSymlinksInPath().standardizedFileURL
    if Self.isUnsafeDirectoryMount(canonical), let fallbackFile {
      return mountFile(fallbackFile)
    }
    let id = Self.newMountID()
    lock.lock(); mounts[id] = .directory(canonical); lock.unlock()
    return id
  }

  func mountCompare(before: URL, after: URL) -> String {
    let b = before.resolvingSymlinksInPath().standardizedFileURL
    let a = after.resolvingSymlinksInPath().standardizedFileURL
    let id = Self.newMountID()
    lock.lock(); mounts[id] = .comparePair(before: b, after: a); lock.unlock()
    return id
  }

  func compareViewerURL(mountID: String) -> URL? {
    URL(string: "http://127.0.0.1:\(config.port)/m/\(Auth.mediaToken)/view/compare/\(mountID)/diff")
  }

  func unmount(_ id: String) {
    lock.lock(); mounts.removeValue(forKey: id); lock.unlock()
  }

  /// Finds the nearest git worktree root (without ascending to ~ or /) so relative links like `../ROADMAP.md`
  /// and `../docs/hero.png` inside a repo resolve naturally while remaining strictly sandboxed to the repo.
  func mountRootForMarkdown(_ fileURL: URL) -> (mountID: String, relPath: String) {
    let canonicalFile = fileURL.resolvingSymlinksInPath().standardizedFileURL
    let parent = canonicalFile.deletingLastPathComponent()
    if Self.isUnsafeDirectoryMount(parent) || canonicalFile.lastPathComponent.hasPrefix(".") {
      return (mountFile(canonicalFile), canonicalFile.lastPathComponent)
    }
    let homePath = FileManager.default.homeDirectoryForCurrentUser.resolvingSymlinksInPath().standardizedFileURL.path
    var cur = parent
    var root = parent
    for _ in 0..<12 {
      if cur.path == "/" || cur.path == homePath || Self.isUnsafeDirectoryMount(cur) { break }
      let gitMarker = cur.appendingPathComponent(".git").path
      if FileManager.default.fileExists(atPath: gitMarker) {
        root = cur
        break
      }
      // Do not ascend across a dot-directory (e.g. `.agents`, `.claude`, `.github`) because
      // `resolveSubpath(..., allowHidden: false)` blocks hidden path segments under directory mounts.
      if cur.lastPathComponent.hasPrefix(".") { break }
      let up = cur.deletingLastPathComponent()
      if up.path == cur.path { break }
      cur = up
    }
    let mid = mountDirectory(root, fallbackFile: canonicalFile)
    let prefix = root.path.hasSuffix("/") ? root.path : root.path + "/"
    let rel = canonicalFile.path.hasPrefix(prefix)
      ? String(canonicalFile.path.dropFirst(prefix.count))
      : canonicalFile.lastPathComponent
    return (mid, rel)
  }

  func fileURLString(mountID: String, relativePath: String) -> String {
    "/m/\(Auth.mediaToken)/file/\(mountID)/\(Self.encodePath(relativePath))"
  }

  func remoteHubURL(paneID: String? = nil) -> String {
    let base = "http://127.0.0.1:\(config.port)/m/\(Auth.mediaToken)/r"
    if let paneID, !paneID.isEmpty {
      let short = paneID.count > 6 ? String(paneID.suffix(6)) : paneID
      return "\(base)/\(Self.encodeSegment(short))"
    }
    return base
  }

  /// Returns a root-relative viewer path (`/m/<token>/...`) for an allowlisted local regular file,
  /// caching read-only mounts (LRU-bounded) so Remote Hub previews stay leak-free.
  func remoteViewPath(forFileURL fileURL: URL) -> String? {
    let canonical = fileURL.resolvingSymlinksInPath().standardizedFileURL
    let ext = canonical.pathExtension.lowercased()
    guard Self.isRegularFile(canonical.path),
          FileManager.default.isReadableFile(atPath: canonical.path),
          Self.remoteAllowedExtensions.contains(ext) else { return nil }
    let kind = StageKind.classify(url: canonical)
    let key = "\(kind.rawValue)|\(canonical.path)"

    lock.lock()
    if let cached = remotePathMounts[key], mounts[cached.mountID] != nil {
      remoteMountOrder.removeAll { $0 == key }
      remoteMountOrder.append(key)
      lock.unlock()
      return Self.relativeViewerPath(kind: kind, mountID: cached.mountID, relPath: cached.relPath)
    }
    lock.unlock()

    let mid: String
    let relPath: String
    switch kind {
    case .markdown:
      let res = mountRootForMarkdown(canonical)
      mid = res.mountID
      relPath = res.relPath
    case .image, .localHTML:
      mid = mountDirectory(canonical.deletingLastPathComponent(), fallbackFile: canonical)
      relPath = canonical.lastPathComponent
    case .video, .audio, .pdf:
      mid = mountFile(canonical)
      relPath = canonical.lastPathComponent
    default:
      return nil
    }

    lock.lock()
    if let prev = remotePathMounts[key], prev.mountID != mid {
      mounts.removeValue(forKey: prev.mountID)
    }
    remotePathMounts[key] = (mid, relPath)
    remoteMountOrder.removeAll { $0 == key }
    remoteMountOrder.append(key)
    while remoteMountOrder.count > 160 {
      let evict = remoteMountOrder.removeFirst()
      if let old = remotePathMounts.removeValue(forKey: evict) {
        mounts.removeValue(forKey: old.mountID)
      }
    }
    lock.unlock()
    return Self.relativeViewerPath(kind: kind, mountID: mid, relPath: relPath)
  }

  static func relativeViewerPath(kind: StageKind, mountID: String, relPath: String) -> String? {
    let base = "/m/\(Auth.mediaToken)"
    let enc = encodePath(relPath)
    switch kind {
    case .markdown: return "\(base)/view/md/\(mountID)/\(enc)"
    case .image: return "\(base)/view/image/\(mountID)/\(enc)"
    case .video, .audio: return "\(base)/view/media/\(mountID)/\(enc)"
    case .pdf, .localHTML: return "\(base)/file/\(mountID)/\(enc)"
    default: return nil
    }
  }

  func remoteViewPath(for tab: StageTab) -> String? {
    if let render = tab.renderURL,
       let host = render.host, (host == "127.0.0.1" || host == "localhost") {
      let encoded = render.path(percentEncoded: true)
      if encoded.hasPrefix("/m/\(Auth.mediaToken)/") { return encoded }
    }
    if tab.target.isLocalFile, let src = tab.target.sourceURL {
      return remoteViewPath(forFileURL: src)
    }
    return nil
  }

  static func isAllowedMediaHost(_ rawHost: String) -> Bool {
    let lower = rawHost.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    guard !lower.isEmpty else { return false }

    let hostOnly: String
    let portStr: String?
    if lower.hasPrefix("[") {
      guard let close = lower.firstIndex(of: "]") else { return false }
      hostOnly = String(lower[lower.index(after: lower.startIndex)..<close])
      let rest = lower[lower.index(after: close)...]
      if rest.isEmpty {
        portStr = nil
      } else if rest.hasPrefix(":") {
        portStr = String(rest.dropFirst())
      } else {
        return false
      }
    } else if let colon = lower.firstIndex(of: ":") {
      guard lower.lastIndex(of: ":") == colon else { return false }
      hostOnly = String(lower[..<colon])
      portStr = String(lower[lower.index(after: colon)...])
    } else {
      hostOnly = lower
      portStr = nil
    }

    if let portStr {
      guard !portStr.isEmpty, portStr.allSatisfy(\.isASCII), portStr.allSatisfy(\.isNumber),
            let portNum = Int(portStr), (1...65535).contains(portNum) else { return false }
    }

    if hostOnly == "127.0.0.1" || hostOnly == "localhost" || hostOnly == "::1" { return true }
    if hostOnly.hasSuffix(".ts.net") {
      let prefix = hostOnly.dropLast(".ts.net".count)
      let labels = prefix.split(separator: ".", omittingEmptySubsequences: false)
      let validLabel: (Substring) -> Bool = { lbl in
        !lbl.isEmpty && !lbl.hasPrefix("-") && !lbl.hasSuffix("-") &&
          lbl.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
      }
      return !labels.isEmpty && labels.allSatisfy(validLabel)
    }
    let parts = hostOnly.split(separator: ".", omittingEmptySubsequences: false)
    if parts.count == 4 {
      let octets = parts.compactMap { part -> UInt8? in
        guard !part.isEmpty, part.allSatisfy(\.isNumber) else { return nil }
        return UInt8(part)
      }
      if octets.count == 4, octets[0] == 100, (64...127).contains(octets[1]) { return true }
    }
    return false
  }

  static func isAllowedMediaOrigin(_ origin: String?, requestHost: String) -> Bool {
    guard let origin, !origin.isEmpty else { return true }
    if origin.lowercased() == "null" { return false }
    guard let u = URL(string: origin), let scheme = u.scheme?.lowercased(),
          scheme == "http" || scheme == "https", let h = u.host?.lowercased() else { return false }
    let formattedHost = h.contains(":") ? "[\(h)]" : h
    let originHostPort = u.port.map { "\(formattedHost):\($0)" } ?? formattedHost
    return originHostPort == requestHost.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
  }

  func markdownViewerURL(mountID: String, relativePath: String) -> URL? {
    guard let rel = Self.relativeViewerPath(kind: .markdown, mountID: mountID, relPath: relativePath) else { return nil }
    return URL(string: "http://127.0.0.1:\(config.port)\(rel)")
  }

  func viewerURL(kind: StageKind, mountID: String, filename: String) -> URL? {
    guard kind == .image || kind == .video || kind == .audio || kind == .pdf,
          let rel = Self.relativeViewerPath(kind: kind, mountID: mountID, relPath: filename) else { return nil }
    return URL(string: "http://127.0.0.1:\(config.port)\(rel)")
  }

  private func mount(for id: String) -> Mount? {
    lock.lock(); defer { lock.unlock() }
    return mounts[id]
  }

  /// Shared subpath resolver strictly enforcing root jail, regular files, and optional hidden-segment blocking.
  private static func resolveSubpath(under root: URL, encodedSegments: ArraySlice<Substring>, allowHidden: Bool) -> URL? {
    let canonicalRoot = root.resolvingSymlinksInPath().standardizedFileURL
    var candidate = canonicalRoot
    var count = 0
    for seg in encodedSegments {
      guard let s = String(seg).removingPercentEncoding, !s.isEmpty, s != ".", s != "..",
            !s.contains("/"), !s.contains("\0") else { return nil }
      if !allowHidden && s.hasPrefix(".") { return nil }
      candidate.appendPathComponent(s)
      count += 1
    }
    guard count > 0 else { return nil }
    let resolved = candidate.resolvingSymlinksInPath().standardizedFileURL
    let rootPath = canonicalRoot.path.hasSuffix("/") ? canonicalRoot.path : canonicalRoot.path + "/"
    guard resolved.path.hasPrefix(rootPath), isRegularFile(resolved.path) else { return nil }
    return resolved
  }

  /// Resolves a URL subpath strictly inside the allowlisted mount. Blocks `..`, NULs, hidden dotfiles, and symlink escapes.
  private func resolveFile(mountID: String, encodedSegments: ArraySlice<Substring>) -> URL? {
    guard let m = mount(for: mountID) else { return nil }
    switch m {
    case .singleFile(let fileURL):
      guard encodedSegments.count == 1,
            let name = String(encodedSegments[encodedSegments.startIndex]).removingPercentEncoding,
            name == fileURL.lastPathComponent else { return nil }
      let resolved = fileURL.resolvingSymlinksInPath().standardizedFileURL
      guard Self.isRegularFile(resolved.path), FileManager.default.isReadableFile(atPath: resolved.path) else { return nil }
      return resolved
    case .directory(let dirURL):
      return Self.resolveSubpath(under: dirURL, encodedSegments: encodedSegments, allowHidden: false)
    case .comparePair(let before, let after):
      guard encodedSegments.count == 1,
            let slot = String(encodedSegments[encodedSegments.startIndex]).removingPercentEncoding else { return nil }
      let target = slot == "before" ? before : (slot == "after" ? after : nil)
      guard let target else { return nil }
      let resolved = target.resolvingSymlinksInPath().standardizedFileURL
      return (Self.isRegularFile(resolved.path) && FileManager.default.isReadableFile(atPath: resolved.path)) ? resolved : nil
    }
  }

  func siblingImages(mountID: String) -> [[String: Any]]? {
    guard case .directory(let dirURL) = mount(for: mountID) else { return nil }
    let fm = FileManager.default
    guard let entries = try? fm.contentsOfDirectory(
      at: dirURL,
      includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey],
      options: [.skipsHiddenFiles]
    ) else { return nil }

    let rootPath = dirURL.path.hasSuffix("/") ? dirURL.path : dirURL.path + "/"
    var images: [(name: String, path: String, size: Int64)] = []
    for item in entries {
      let ext = item.pathExtension.lowercased()
      guard Self.imageExtensions.contains(ext) else { continue }
      let resolved = item.resolvingSymlinksInPath().standardizedFileURL
      guard resolved.path.hasPrefix(rootPath), Self.isRegularFile(resolved.path) else { continue }
      let vals = try? resolved.resourceValues(forKeys: [.fileSizeKey])
      images.append((name: item.lastPathComponent, path: resolved.path, size: Int64(vals?.fileSize ?? 0)))
    }
    images.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    return images.map { img in
      [
        "name": img.name,
        "path": img.path,
        "url": fileURLString(mountID: mountID, relativePath: img.name),
        "size": img.size,
      ]
    }
  }

  func handle(conn: NWConnection, method: String, rawPath: String, headers: [String: String]) {
    let host = headers["host"] ?? ""
    guard Self.isAllowedMediaHost(host) else {
      return sendSimple(conn, status: 403, reason: "Forbidden", contentType: "text/plain", body: Data("invalid host".utf8), headOnly: method == "HEAD")
    }
    guard Self.isAllowedMediaOrigin(headers["origin"], requestHost: host) else {
      return sendSimple(conn, status: 403, reason: "Forbidden", contentType: "text/plain", body: Data("cross-origin refused".utf8), headOnly: method == "HEAD")
    }
    guard method == "GET" || method == "HEAD" else {
      return sendSimple(conn, status: 405, reason: "Method Not Allowed", contentType: "text/plain", body: Data("GET/HEAD only".utf8), headOnly: false)
    }

    let pathOnly = rawPath.split(separator: "?", maxSplits: 1).first.map(String.init) ?? rawPath
    let parts = pathOnly.split(separator: "/", omittingEmptySubsequences: true)
    // Expect: ["m", "<token>", "<route>", ...]
    guard parts.count >= 3, parts[0] == "m", Auth.matchesMedia(String(parts[1])) else {
      return sendSimple(conn, status: 403, reason: "Forbidden", contentType: "text/plain", body: Data("unauthorized".utf8), headOnly: method == "HEAD")
    }

    let route = String(parts[2])
    let headOnly = (method == "HEAD")

    if route == "icon.png" {
      if let iconURL = Bundle.main.resourceURL?.appendingPathComponent("icon.png"),
         Self.isRegularFile(iconURL.path) {
        return serveFile(conn: conn, fileURL: iconURL, rangeHeader: headers["range"], headOnly: headOnly, cacheControl: "public, max-age=86400")
      }
      return sendSimple(conn, status: 404, reason: "Not Found", contentType: "text/plain", body: Data("icon not found".utf8), headOnly: headOnly)
    }

    if route == "remote" || route == "r" {
      let sub = parts.count >= 4 ? (String(parts[3]).removingPercentEncoding ?? String(parts[3])) : ""
      if sub == "state" {
        DispatchQueue.main.async {
          let panels = RemoteHub.snapshotPanelsOnMain()
          Self.queue.async {
            let payload = RemoteHub.buildStatePayload(panels: panels)
            let data = (try? JSONSerialization.data(withJSONObject: payload, options: [.fragmentsAllowed])) ?? Data("{}".utf8)
            self.sendSimple(conn, status: 200, reason: "OK", contentType: "application/json; charset=utf-8", body: data, headOnly: headOnly)
          }
        }
        return
      }
      let html = RemoteHub.html(initialPaneID: sub)
      return sendSimple(conn, status: 200, reason: "OK", contentType: "text/html; charset=utf-8", body: Data(html.utf8), headOnly: headOnly)
    }

    guard parts.count >= 4 else {
      return sendSimple(conn, status: 404, reason: "Not Found", contentType: "text/plain", body: Data("not found".utf8), headOnly: headOnly)
    }
    let mountID = String(parts[3])

    switch route {
    case "vendor":
      guard let resURL = Bundle.main.resourceURL else {
        return sendSimple(conn, status: 404, reason: "Not Found", contentType: "text/plain", body: Data("no resources".utf8), headOnly: headOnly)
      }
      let vendorRoot = resURL.appendingPathComponent("vendor")
      guard let resolved = Self.resolveSubpath(under: vendorRoot, encodedSegments: parts[3...], allowHidden: false) else {
        return sendSimple(conn, status: 404, reason: "Not Found", contentType: "text/plain", body: Data("vendor asset not found".utf8), headOnly: headOnly)
      }
      serveFile(conn: conn, fileURL: resolved, rangeHeader: headers["range"], headOnly: headOnly, cacheControl: "public, max-age=86400")

    case "file":
      guard parts.count >= 5, let fileURL = resolveFile(mountID: mountID, encodedSegments: parts[4...]) else {
        return sendSimple(conn, status: 404, reason: "Not Found", contentType: "text/plain", body: Data("not found".utf8), headOnly: headOnly)
      }
      serveFile(conn: conn, fileURL: fileURL, rangeHeader: headers["range"], headOnly: headOnly)

    case "siblings":
      guard let list = siblingImages(mountID: mountID),
            let data = try? JSONSerialization.data(withJSONObject: ["images": list]) else {
        return sendSimple(conn, status: 404, reason: "Not Found", contentType: "application/json", body: Data("{\"images\":[]}".utf8), headOnly: headOnly)
      }
      sendSimple(conn, status: 200, reason: "OK", contentType: "application/json; charset=utf-8", body: data, headOnly: headOnly)

    case "view":
      guard parts.count >= 6 else {
        return sendSimple(conn, status: 404, reason: "Not Found", contentType: "text/plain", body: Data("bad viewer route".utf8), headOnly: headOnly)
      }
      let viewerKind = String(parts[3])
      let targetMount = String(parts[4])
      if viewerKind == "compare" {
        guard case .comparePair(let before, let after) = mount(for: targetMount) else {
          return sendSimple(conn, status: 404, reason: "Not Found", contentType: "text/plain", body: Data("compare mount not found".utf8), headOnly: headOnly)
        }
        let afterSize = (try? FileManager.default.attributesOfItem(atPath: after.path)[.size] as? NSNumber)?.int64Value ?? 0
        let beforeSrc = fileURLString(mountID: targetMount, relativePath: "before")
        let afterSrc = fileURLString(mountID: targetMount, relativePath: "after")
        let html = Viewers.imageHTML(
          filename: after.lastPathComponent,
          filePath: after.path,
          fileURL: afterSrc,
          siblingsURL: "",
          fileSize: afterSize,
          compareBeforeURL: beforeSrc,
          compareBeforeName: before.lastPathComponent
        )
        return sendSimple(conn, status: 200, reason: "OK", contentType: "text/html; charset=utf-8", body: Data(html.utf8), headOnly: headOnly)
      }
      guard let fileURL = resolveFile(mountID: targetMount, encodedSegments: parts[5...]) else {
        return sendSimple(conn, status: 404, reason: "Not Found", contentType: "text/plain", body: Data("file not found".utf8), headOnly: headOnly)
      }
      let fileSize = (try? FileManager.default.attributesOfItem(atPath: fileURL.path)[.size] as? NSNumber)?.int64Value ?? 0
      let relSegments = parts[5...].compactMap { String($0).removingPercentEncoding }
      let relPath = relSegments.joined(separator: "/")
      let mediaSrc = fileURLString(mountID: targetMount, relativePath: relPath)
      let html: String
      switch viewerKind {
      case "md":
        let dirParts = relSegments.dropLast()
        let baseSuffix = dirParts.isEmpty ? "" : (dirParts.map { Self.encodeSegment($0) }.joined(separator: "/") + "/")
        let baseHref = "/m/\(Auth.mediaToken)/file/\(targetMount)/\(baseSuffix)"
        let vendorBase = "/m/\(Auth.mediaToken)/vendor"
        let ext = fileURL.pathExtension.lowercased()
        let isPureMermaid = (ext == "mmd" || ext == "mermaid")
        html = MarkdownViewer.html(
          filename: fileURL.lastPathComponent,
          filePath: fileURL.path,
          fileDirPath: fileURL.deletingLastPathComponent().path,
          rawURL: mediaSrc,
          baseHref: baseHref,
          vendorBase: vendorBase,
          isPureMermaid: isPureMermaid
        )
      case "image":
        let sibURL = "/m/\(Auth.mediaToken)/siblings/\(targetMount)"
        html = Viewers.imageHTML(
          filename: fileURL.lastPathComponent,
          filePath: fileURL.path,
          fileURL: mediaSrc,
          siblingsURL: sibURL,
          fileSize: fileSize
        )
      case "media":
        let isAudio = StageKind.classify(url: fileURL) == .audio
        html = Viewers.mediaHTML(
          filename: fileURL.lastPathComponent,
          mediaURL: mediaSrc,
          mimeType: Self.mimeType(for: fileURL),
          fileSize: fileSize,
          isAudio: isAudio
        )
      default:
        return sendSimple(conn, status: 404, reason: "Not Found", contentType: "text/plain", body: Data("unknown viewer".utf8), headOnly: headOnly)
      }
      sendSimple(conn, status: 200, reason: "OK", contentType: "text/html; charset=utf-8", body: Data(html.utf8), headOnly: headOnly)

    default:
      sendSimple(conn, status: 404, reason: "Not Found", contentType: "text/plain", body: Data("unknown route".utf8), headOnly: headOnly)
    }
  }

  private static func finishConnection(_ conn: NWConnection) {
    // `.finalMessage` sends TCP FIN; wait for peer EOF (or short timeout) before cancelling
    // so large responses over loopback or Tailscale are never truncated with TCP RST.
    let lock = NSLock()
    var finished = false
    let cancelOnce = {
      lock.lock()
      let shouldCancel = !finished
      finished = true
      lock.unlock()
      if shouldCancel { conn.cancel() }
    }
    conn.receive(minimumIncompleteLength: 1, maximumLength: 1) { _, _, _, _ in
      cancelOnce()
    }
    Self.queue.asyncAfter(deadline: .now() + 5) {
      cancelOnce()
    }
  }

  private func sendSimple(_ conn: NWConnection, status: Int, reason: String, contentType: String, body: Data, headOnly: Bool, extraHeaders: String = "") {
    let head = "HTTP/1.1 \(status) \(reason)\r\n" +
      "Content-Type: \(contentType)\r\n" +
      "Content-Length: \(body.count)\r\n" +
      "Cache-Control: no-store\r\n" +
      "Referrer-Policy: no-referrer\r\n" +
      "X-Content-Type-Options: nosniff\r\n" +
      extraHeaders +
      "Connection: close\r\n\r\n"
    let payload = headOnly ? Data(head.utf8) : (Data(head.utf8) + body)
    conn.send(content: payload, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { err in
      if err != nil { conn.cancel() } else { Self.finishConnection(conn) }
    })
  }

  private static func sanitizeDispositionFilename(_ name: String) -> String {
    let cleaned = name.unicodeScalars.filter { $0.value >= 0x20 && $0.value != 0x7f && $0 != "\"" && $0 != "\\" }
    let ascii = String(String.UnicodeScalarView(cleaned).map { $0.isASCII ? Character($0) : "_" })
    return ascii.isEmpty ? "file" : ascii
  }

  private func serveFile(conn: NWConnection, fileURL: URL, rangeHeader: String?, headOnly: Bool, cacheControl: String = "no-store") {
    let fd = open(fileURL.path, O_RDONLY | O_NONBLOCK)
    guard fd >= 0 else {
      return sendSimple(conn, status: 404, reason: "Not Found", contentType: "text/plain", body: Data("unreadable".utf8), headOnly: headOnly)
    }
    var st = stat()
    guard fstat(fd, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG else {
      close(fd)
      return sendSimple(conn, status: 404, reason: "Not Found", contentType: "text/plain", body: Data("not a regular file".utf8), headOnly: headOnly)
    }
    let totalSize = UInt64(max(0, st.st_size))
    let fh = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
    let mime = Self.mimeType(for: fileURL)

    var extra = ""
    if mime == "application/pdf" {
      let safeName = Self.sanitizeDispositionFilename(fileURL.lastPathComponent)
      let encName = Self.encodeSegment(fileURL.lastPathComponent)
      extra += "Content-Disposition: inline; filename=\"\(safeName)\"; filename*=UTF-8''\(encName)\r\n"
    } else if mime == "image/svg+xml" {
      extra += "Content-Security-Policy: default-src 'none'; style-src 'unsafe-inline'; sandbox\r\n"
    }

    var start: UInt64 = 0
    var end: UInt64 = totalSize > 0 ? totalSize - 1 : 0
    var isPartial = false

    func send416() {
      try? fh.close()
      sendSimple(conn, status: 416, reason: "Range Not Satisfiable", contentType: "text/plain",
                 body: Data(), headOnly: headOnly, extraHeaders: "Content-Range: bytes */\(totalSize)\r\n")
    }

    if let rangeHeader, rangeHeader.lowercased().hasPrefix("bytes=") {
      let rawSpec = String(rangeHeader.dropFirst(6)).trimmingCharacters(in: .whitespaces)
      // Multi-range requests fall back cleanly to 200 OK instead of silently truncating to the first range.
      if !rawSpec.contains(",") {
        if totalSize == 0 { return send416() }
        let bounds = rawSpec.split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false)
        guard bounds.count == 2 else { return send416() }
        let sPart = String(bounds[0]).trimmingCharacters(in: .whitespaces)
        let ePart = String(bounds[1]).trimmingCharacters(in: .whitespaces)
        if sPart.isEmpty {
          guard let suffix = UInt64(ePart), suffix > 0 else { return send416() }
          start = suffix >= totalSize ? 0 : (totalSize - suffix)
          end = totalSize - 1
        } else {
          guard let parsedStart = UInt64(sPart), parsedStart < totalSize else { return send416() }
          start = parsedStart
          if !ePart.isEmpty {
            guard let parsedEnd = UInt64(ePart), parsedEnd >= start else { return send416() }
            end = min(parsedEnd, totalSize - 1)
          } else {
            end = totalSize - 1
          }
        }
        isPartial = true
      }
    }

    let length: UInt64 = totalSize == 0 ? 0 : (end - start + 1)
    let statusLine = isPartial ? "HTTP/1.1 206 Partial Content\r\n" : "HTTP/1.1 200 OK\r\n"
    let rangeLine = isPartial ? "Content-Range: bytes \(start)-\(end)/\(totalSize)\r\n" : ""
    let headerStr = statusLine +
      "Content-Type: \(mime)\r\n" +
      "Content-Length: \(length)\r\n" +
      rangeLine +
      "Accept-Ranges: bytes\r\n" +
      "Cache-Control: \(cacheControl)\r\n" +
      "Referrer-Policy: no-referrer\r\n" +
      "X-Content-Type-Options: nosniff\r\n" +
      extra +
      "Connection: close\r\n\r\n"

    if headOnly || length == 0 {
      try? fh.close()
      conn.send(content: Data(headerStr.utf8), contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { err in
        if err != nil { conn.cancel() } else { Self.finishConnection(conn) }
      })
      return
    }

    do {
      try fh.seek(toOffset: start)
    } catch {
      try? fh.close()
      return sendSimple(conn, status: 500, reason: "Internal Server Error", contentType: "text/plain", body: Data("seek failed".utf8), headOnly: false)
    }

    conn.send(content: Data(headerStr.utf8), contentContext: .defaultMessage, isComplete: true, completion: .contentProcessed { err in
      if err != nil {
        try? fh.close()
        conn.cancel()
        return
      }
      Self.queue.async {
        Self.streamChunks(conn: conn, fh: fh, remaining: length)
      }
    })
  }

  private static func streamChunks(conn: NWConnection, fh: FileHandle, remaining: UInt64) {
    if remaining == 0 {
      try? fh.close()
      conn.send(content: nil, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { err in
        if err != nil { conn.cancel() } else { Self.finishConnection(conn) }
      })
      return
    }
    let chunkSize = Int(min(remaining, 256 * 1024))
    let data = (try? fh.read(upToCount: chunkSize)) ?? Data()
    if data.isEmpty {
      try? fh.close()
      conn.send(content: nil, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { err in
        if err != nil { conn.cancel() } else { Self.finishConnection(conn) }
      })
      return
    }
    let nextRemaining = remaining > UInt64(data.count) ? remaining - UInt64(data.count) : 0
    let isLast = nextRemaining == 0
    // Every TCP chunk send MUST pass `isComplete: true` so Network.framework delivers `.contentProcessed`;
    // only `.finalMessage` signals TCP FIN on the last chunk.
    conn.send(
      content: data,
      contentContext: isLast ? .finalMessage : .defaultMessage,
      isComplete: true,
      completion: .contentProcessed { err in
        if err != nil {
          try? fh.close()
          conn.cancel()
          return
        }
        if isLast {
          try? fh.close()
          Self.finishConnection(conn)
          return
        }
        Self.queue.async {
          Self.streamChunks(conn: conn, fh: fh, remaining: nextRemaining)
        }
      }
    )
  }

  static func mimeType(for url: URL) -> String {
    switch url.pathExtension.lowercased() {
    case "html", "htm", "xhtml": return "text/html; charset=utf-8"
    case "css": return "text/css; charset=utf-8"
    case "js", "mjs": return "application/javascript; charset=utf-8"
    case "json": return "application/json; charset=utf-8"
    case "png": return "image/png"
    case "jpg", "jpeg": return "image/jpeg"
    case "webp": return "image/webp"
    case "gif": return "image/gif"
    case "svg": return "image/svg+xml"
    case "avif": return "image/avif"
    case "bmp": return "image/bmp"
    case "ico": return "image/x-icon"
    case "heic", "heif": return "image/heic"
    case "mp4", "m4v": return "video/mp4"
    case "mov": return "video/quicktime"
    case "webm": return "video/webm"
    case "mkv": return "video/x-matroska"
    case "mp3": return "audio/mpeg"
    case "m4a": return "audio/mp4"
    case "wav": return "audio/wav"
    case "ogg": return "audio/ogg"
    case "flac": return "audio/flac"
    case "aac": return "audio/aac"
    case "pdf": return "application/pdf"
    case "woff2": return "font/woff2"
    case "woff": return "font/woff"
    case "ttf": return "font/ttf"
    case "md", "markdown", "mdx", "mmd", "mermaid", "txt": return "text/plain; charset=utf-8"
    default:
      return UTType(filenameExtension: url.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
    }
  }
}
