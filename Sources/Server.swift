import Foundation
import Network

final class Server {
  static let ioQueue = DispatchQueue(label: "rexstage.http.io", qos: .userInitiated, attributes: .concurrent)
  private static let maxHeaderBytes = 16 * 1024
  private static let maxBodyBytes = 4 * 1024 * 1024
  private static let headerDelim = Data("\r\n\r\n".utf8)

  var listener: NWListener!
  private(set) var boundPort: Int = 18802

  static func refuseControl(method: String, path: String, headers: [String: String], port: Int) -> (Int, String)? {
    if headers["origin"] != nil || headers["sec-fetch-site"] != nil || headers["sec-fetch-mode"] != nil {
      return (403, "rexstage doesn't accept control requests from web pages")
    }
    let host = headers["host"] ?? ""
    guard host == "127.0.0.1:\(port)" || host == "localhost:\(port)" else {
      return (403, "rexstage only accepts requests to 127.0.0.1:\(port)")
    }
    guard method == "POST" else { return (405, "use POST") }
    let route = path.split(separator: "?").first.map(String.init) ?? path
    if route == "/health" { return nil }
    let given = headers["x-rexstage-token"] ?? headers["x-rexweb-token"]
    guard Auth.matches(given) else {
      return (401, "missing or wrong token; send the contents of ~/.rexstage/token in an x-rexstage-token header")
    }
    return nil
  }

  func start() {
    let rawPort = config.port
    let safePort = (1...65535).contains(rawPort) ? rawPort : 18802
    boundPort = safePort
    do {
      let params = NWParameters.tcp
      guard let nwPort = NWEndpoint.Port(rawValue: UInt16(safePort)) else {
        log("invalid port: \(safePort)"); exit(1)
      }
      params.requiredLocalEndpoint = NWEndpoint.hostPort(host: "127.0.0.1", port: nwPort)
      params.allowLocalEndpointReuse = true
      listener = try NWListener(using: params)
    } catch { log("listen failed: \(error)"); exit(1) }
    listener.newConnectionHandler = { conn in
      conn.start(queue: Server.ioQueue)
      self.read(conn, Data())
    }
    listener.stateUpdateHandler = { st in
      if case .failed(let e) = st { log("listener failed: \(e)"); exit(1) }
    }
    listener.start(queue: Server.ioQueue)
  }

  private func sendJSON(_ conn: NWConnection, status: Int, out: Any) {
    let bytes = (try? JSONSerialization.data(withJSONObject: out, options: [.fragmentsAllowed])) ?? Data("{}".utf8)
    let top = "HTTP/1.1 \(status) X\r\ncontent-type: application/json\r\ncontent-length: \(bytes.count)\r\nconnection: close\r\n\r\n"
    conn.send(content: Data(top.utf8) + bytes, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { _ in
      conn.cancel()
    })
  }

  func read(_ conn: NWConnection, _ sofar: Data) {
    conn.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) { data, _, done, error in
      if error != nil { conn.cancel(); return }
      var buf = sofar
      if let data { buf.append(data) }
      guard let split = buf.range(of: Server.headerDelim) else {
        if buf.count > Server.maxHeaderBytes {
          return self.sendJSON(conn, status: 431, out: ["error": "headers too large"])
        }
        return done || data == nil ? conn.cancel() : self.read(conn, buf)
      }
      if split.lowerBound > Server.maxHeaderBytes {
        return self.sendJSON(conn, status: 431, out: ["error": "headers too large"])
      }

      let head = String(decoding: buf[..<split.lowerBound], as: UTF8.self)
      let lines = head.split(separator: "\r\n", omittingEmptySubsequences: false)
      var headers: [String: String] = [:]
      let singleOnly: Set<String> = ["host", "origin", "content-length", "transfer-encoding"]
      for line in lines.dropFirst() where !line.isEmpty {
        guard let c = line.firstIndex(of: ":") else {
          return self.sendJSON(conn, status: 400, out: ["error": "malformed header"])
        }
        let rawKey = line[..<c]
        if rawKey.isEmpty || rawKey.contains(where: { $0.isWhitespace }) {
          return self.sendJSON(conn, status: 400, out: ["error": "invalid header name"])
        }
        let key = rawKey.lowercased()
        if singleOnly.contains(key), headers[key] != nil {
          return self.sendJSON(conn, status: 400, out: ["error": "duplicate \(key) header"])
        }
        headers[key] = line[line.index(after: c)...].trimmingCharacters(in: .whitespaces)
      }
      if headers["transfer-encoding"] != nil {
        return self.sendJSON(conn, status: 400, out: ["error": "transfer-encoding not supported"])
      }

      let request = lines.first?.split(separator: " ") ?? []
      let method = request.first.map(String.init) ?? ""
      let path = request.dropFirst().first.map(String.init) ?? "/"

      // Read-only local media & viewer plane (isolated token, off-main streaming, HTTP 206 Range).
      if (method == "GET" || method == "HEAD") && path.hasPrefix("/m/") {
        MediaServer.queue.async {
          MediaServer.shared.handle(conn: conn, method: method, rawPath: path, headers: headers)
        }
        return
      }

      let length: Int
      if let rawLen = headers["content-length"] {
        guard let n = Int(rawLen), n >= 0 else {
          return self.sendJSON(conn, status: 400, out: ["error": "invalid content-length"])
        }
        guard n <= Server.maxBodyBytes else {
          return self.sendJSON(conn, status: 413, out: ["error": "request body too large"])
        }
        length = n
      } else {
        length = 0
      }

      let body = buf[split.upperBound...]
      if body.count < length {
        if done || data == nil {
          return self.sendJSON(conn, status: 400, out: ["error": "truncated request body"])
        }
        return self.read(conn, buf)
      }

      let respond: (Int, Any) -> Void = { status, out in
        self.sendJSON(conn, status: status, out: out)
      }
      if let refusal = Server.refuseControl(method: method, path: path, headers: headers, port: self.boundPort) {
        return respond(refusal.0, ["error": refusal.1])
      }

      let payload = Data(body.prefix(length))
      let input: [String: Any]
      if payload.isEmpty {
        input = [:]
      } else if let obj = try? JSONSerialization.jsonObject(with: payload) as? [String: Any] {
        input = obj
      } else {
        return respond(400, ["error": "invalid JSON body"])
      }

      DispatchQueue.main.async {
        App.shared.handle(path: path, input: input, reply: respond)
      }
    }
  }
}
