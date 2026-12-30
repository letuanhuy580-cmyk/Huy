import Darwin
import Foundation
import Network

/// Serves the page's HLS stream to the TV from the iPhone. The TV only talks to the phone, and the
/// phone fetches from the video server the same way the page did (user agent, referrer, cookies, VPN).
final class HLSProxyServer {
    private enum Kind: String {
        case playlist, segment, key, map
    }

    private struct Resource {
        let url: URL?
        var text: String?
        let base: URL
        let kind: Kind
        let localFileURL: URL?
    }

    private let context: StreamRequestContext
    private var capturedPlaylists: [String: String]
    private let queue = DispatchQueue(label: "com.huy.floatweb.hls-proxy")
    private let session: URLSession
    private let token = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()

    // Everything below is only touched on `queue`.
    private var listener: NWListener?
    private var port: UInt16?
    private var startCompletion: ((Result<UInt16, Error>) -> Void)?
    private var isStopped = false
    private var resources: [String: Resource] = [:]
    private var names: [String: String] = [:]
    private var localFilesByName: [String: URL] = [:]
    private var localPlaylistsByName: [String: String] = [:]
    private var localPlaylistName: String?
    private var latestLocalHLSContent: MSELocalHLSContent?
    private var lastNumber = 0
    private var connections: [ObjectIdentifier: NWConnection] = [:]
    private var hostsWithoutPageHeaders = Set<String>()
    private var refusedPlaylistURLs = Set<String>()
    private var didLogSegment = false
    private var localFileServeLogCount = 0

    init(context: StreamRequestContext, capturedPlaylists: [String: String]) {
        self.context = context
        self.capturedPlaylists = capturedPlaylists
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 20
        configuration.httpShouldSetCookies = false
        configuration.urlCache = nil
        session = URLSession(configuration: configuration)
    }

    /// Called as the page refreshes its live HLS manifests while the cast screen is open.
    func updateCapturedPlaylists(_ updates: [String: String]) {
        queue.async {
            for (address, text) in updates where text.utf8.count <= 4_000_000 {
                self.capturedPlaylists[address] = text
            }
        }
    }

    // MARK: - Lifecycle

    /// Calls back on the proxy queue.
    func start(completion: @escaping (Result<UInt16, Error>) -> Void) {
        queue.async {
            if let port = self.port {
                completion(.success(port))
                return
            }
            do {
                let parameters = NWParameters.tcp
                parameters.allowLocalEndpointReuse = true
                let listener = try NWListener(using: parameters, on: .any)
                self.startCompletion = completion
                listener.stateUpdateHandler = { [weak self] state in
                    self?.listenerChanged(to: state)
                }
                listener.newConnectionHandler = { [weak self] connection in
                    self?.accept(connection)
                }
                self.listener = listener
                listener.start(queue: self.queue)
            } catch {
                completion(.failure(error))
            }
        }
    }

    func stop() {
        queue.async {
            self.isStopped = true
            self.listener?.cancel()
            self.listener = nil
            self.port = nil
            self.startCompletion = nil
            self.connections.values.forEach { $0.cancel() }
            self.connections.removeAll()
            self.session.invalidateAndCancel()
        }
    }

    private func listenerChanged(to state: NWListener.State) {
        switch state {
        case .ready:
            guard let value = listener?.port?.rawValue else { return }
            port = value
            startCompletion?(.success(value))
            startCompletion = nil
        case .failed(let error):
            note("cast.proxy_failed", ["error": error.localizedDescription])
            startCompletion?(.failure(error))
            startCompletion = nil
        default:
            break
        }
    }

    /// Registers the first playlist and returns the address the player, and then the TV, opens.
    /// Call from outside the proxy queue.
    func entryURL(for stream: CastStream, host: String) -> URL? {
        queue.sync { () -> URL? in
            guard let port = self.port else { return nil }
            self.localFilesByName = stream.localFiles
            self.localPlaylistsByName = stream.localPlaylists
            let rootText = stream.masterPlaylistText ?? stream.playlistText
            let name = self.register(url: stream.url, text: rootText,
                                     base: stream.baseURL, kind: .playlist)
            self.localPlaylistName = name
            if let latest = self.latestLocalHLSContent {
                self.localFilesByName = latest.files
                self.localPlaylistsByName = latest.localPlaylists
                if var resource = self.resources[name] {
                    resource.text = latest.masterPlaylistText ?? latest.playlistText
                    self.resources[name] = resource
                }
            }
            return URL(string: "http://\(host):\(port)/\(self.token)/\(name)")
        }
    }

    /// Updates a user-initiated MSE-to-HLS relay as new complete fragments arrive.
    func updateLocalHLS(_ content: MSELocalHLSContent) {
        queue.async {
            self.latestLocalHLSContent = content
            self.localFilesByName = content.files
            self.localPlaylistsByName = content.localPlaylists
            let shape = Self.playlistShape(content.masterPlaylistText ?? content.playlistText)
            self.note("cast.proxy_live_playlist_updated", shape.merging([
                "inputBytes": String((content.masterPlaylistText ?? content.playlistText).utf8.count),
                "subtitleTracks": String(content.localPlaylists.keys.filter { $0.hasPrefix("subtitle-") }.count)
            ]) { _, latest in latest })
            if let name = self.localPlaylistName, var resource = self.resources[name] {
                resource.text = content.masterPlaylistText ?? content.playlistText
                self.resources[name] = resource
            }
            for (path, text) in content.localPlaylists {
                let key = Kind.playlist.rawValue + "|local:" + path
                if let name = self.names[key], var resource = self.resources[name] {
                    resource.text = text
                    self.resources[name] = resource
                }
            }
        }
    }

    /// The Wi-Fi address the TV can reach. Nil when the phone is not on a local network.
    static func localAddress() -> String? {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0, let first = list else { return nil }
        defer { freeifaddrs(list) }

        var found: [String: String] = [:]
        for pointer in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let interface = pointer.pointee
            guard let address = interface.ifa_addr,
                  address.pointee.sa_family == sa_family_t(AF_INET) else { continue }
            let flags = Int32(bitPattern: interface.ifa_flags)
            guard flags & IFF_UP != 0, flags & IFF_LOOPBACK == 0 else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            let capacity = socklen_t(host.count)
            guard getnameinfo(address, socklen_t(address.pointee.sa_len), &host, capacity,
                              nil, 0, NI_NUMERICHOST) == 0 else { continue }
            found[String(cString: interface.ifa_name)] = String(cString: host)
        }
        // en0 is Wi-Fi; bridge100 is the phone's own hotspot.
        return found["en0"] ?? found["bridge100"] ?? found.first(where: { $0.key.hasPrefix("en") })?.value
    }

    /// The log lives on the main thread's side of the app.
    private func note(_ event: String, _ fields: [String: String]) {
        DispatchQueue.main.async { AirPlayDiagnostics.shared.record(event: event, fields: fields) }
    }

    // MARK: - Connections

    private func accept(_ connection: NWConnection) {
        connections[ObjectIdentifier(connection)] = connection
        connection.stateUpdateHandler = { [weak self, weak connection] state in
            guard let connection else { return }
            switch state {
            case .failed, .cancelled:
                self?.connections[ObjectIdentifier(connection)] = nil
            default:
                break
            }
        }
        connection.start(queue: queue)
        receive(connection, buffer: Data())
    }

    private func receive(_ connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16 * 1024) { [weak self] data, _, isComplete, error in
            guard let self else {
                connection.cancel()
                return
            }
            var collected = buffer
            if let data { collected.append(data) }
            if let end = collected.range(of: Data("\r\n\r\n".utf8)) {
                self.handle(connection, head: collected.subdata(in: collected.startIndex..<end.lowerBound))
            } else if isComplete || error != nil || collected.count > 32 * 1024 {
                connection.cancel()
            } else {
                self.receive(connection, buffer: collected)
            }
        }
    }

    private func handle(_ connection: NWConnection, head: Data) {
        let lines = String(decoding: head, as: UTF8.self).components(separatedBy: "\r\n")
        let request = lines[0].split(separator: " ")
        guard request.count >= 2 else {
            connection.cancel()
            return
        }
        let method = String(request[0])
        var range: String?
        for line in lines.dropFirst() {
            let parts = line.split(separator: ":", maxSplits: 1)
            if parts.count == 2 && parts[0].lowercased() == "range" {
                range = parts[1].trimmingCharacters(in: .whitespaces)
            }
        }
        let path = request[1].split(separator: "/").map(String.init)
        guard method == "GET" || method == "HEAD",
              path.count == 2, path[0] == token,
              let resource = resources[path[1]] else {
            reply(connection, status: 404)
            return
        }
        let headOnly = method == "HEAD"
        if resource.kind == .playlist {
            servePlaylist(resource, on: connection, headOnly: headOnly)
        } else {
            serveData(resource, on: connection, range: range, headOnly: headOnly)
        }
    }

    private func reply(_ connection: NWConnection, status: Int, headers: [String: String] = [:],
                       body: Data = Data(), headOnly: Bool = false) {
        let reason: String
        switch status {
        case 200: reason = "OK"
        case 206: reason = "Partial Content"
        case 404: reason = "Not Found"
        default: reason = "Error"
        }
        var head = "HTTP/1.1 \(status) \(reason)\r\n"
        for (name, value) in headers { head += "\(name): \(value)\r\n" }
        head += "Content-Length: \(body.count)\r\n"
        head += "Access-Control-Allow-Origin: *\r\n"
        head += "Connection: close\r\n\r\n"
        var payload = Data(head.utf8)
        if !headOnly { payload.append(body) }
        connection.send(content: payload, contentContext: .finalMessage, isComplete: true,
                        completion: .contentProcessed { _ in connection.cancel() })
    }

    // MARK: - Upstream

    /// Completion runs on `queue`. Tries the page's referrer first, then without it, because some
    /// video servers reject a referrer the page itself never sends.
    private func fetch(_ url: URL, range: String?,
                       completion: @escaping (Data?, HTTPURLResponse?, Error?) -> Void) {
        let host = url.host ?? ""
        let usePageHeaders = !hostsWithoutPageHeaders.contains(host)
        perform(url, range: range, includePageHeaders: usePageHeaders) { [weak self] data, response, error in
            guard let self else { return }
            guard usePageHeaders, let status = response?.statusCode, status == 401 || status == 403 else {
                completion(data, response, error)
                return
            }
            self.perform(url, range: range, includePageHeaders: false) { [weak self] data, response, error in
                if let status = response?.statusCode, (200..<300).contains(status) {
                    self?.hostsWithoutPageHeaders.insert(host)
                }
                completion(data, response, error)
            }
        }
    }

    private func perform(_ url: URL, range: String?, includePageHeaders: Bool,
                         completion: @escaping (Data?, HTTPURLResponse?, Error?) -> Void) {
        guard !isStopped else { return }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.httpShouldHandleCookies = false
        for (name, value) in context.headers(for: url, includePageHeaders: includePageHeaders) {
            request.setValue(value, forHTTPHeaderField: name)
        }
        if let range { request.setValue(range, forHTTPHeaderField: "Range") }
        let queue = self.queue
        session.dataTask(with: request) { data, response, error in
            queue.async { completion(data, response as? HTTPURLResponse, error) }
        }.resume()
    }

    // MARK: - Playlists

    private func servePlaylist(_ resource: Resource, on connection: NWConnection, headOnly: Bool) {
        let capturedText = resource.url.flatMap { capturedPlaylists[$0.absoluteString] } ?? resource.text
        guard let url = resource.url, url.scheme?.lowercased().hasPrefix("http") == true else {
            if let text = capturedText, Self.isPlayablePlaylist(text) {
                sendPlaylist(text, base: resource.base, on: connection, headOnly: headOnly)
            } else {
                note("cast.proxy_playlist_invalid", [
                    "host": resource.base.host ?? "unknown",
                    "reason": "no_usable_captured_manifest"
                ])
                reply(connection, status: 502)
            }
            return
        }
        if refusedPlaylistURLs.contains(url.absoluteString), let text = capturedText,
           Self.isPlayablePlaylist(text) {
            note("cast.proxy_playlist_cached_fallback", [
                "host": url.host ?? "unknown",
                "reason": "upstream_401_403"
            ])
            sendPlaylist(text, base: resource.base, on: connection, headOnly: headOnly)
            return
        }
        fetch(url, range: nil) { [weak self] data, response, error in
            guard let self else { return }
            // A newer page-captured live snapshot may have arrived while this request was in flight.
            let latestCapturedText = self.capturedPlaylists[url.absoluteString] ?? resource.text
            let status = response?.statusCode ?? 0
            if let data, (200..<300).contains(status), Self.isPlaylist(data) {
                let text = String(decoding: data, as: UTF8.self)
                if Self.isPlayablePlaylist(text) {
                    self.capturedPlaylists[url.absoluteString] = text
                    self.sendPlaylist(text, base: response?.url ?? url,
                                      on: connection, headOnly: headOnly)
                    return
                }
                self.note("cast.proxy_playlist_invalid", [
                    "host": url.host ?? "unknown",
                    "reason": "upstream_manifest_has_no_media_references"
                ])
            }
            if status == 401 || status == 403 {
                self.refusedPlaylistURLs.insert(url.absoluteString)
            }
            self.note("cast.proxy_playlist_refused", [
                "host": url.host ?? "unknown",
                "status": String(status),
                "error": error?.localizedDescription ?? "none",
                "usedCapturedCopy": String(latestCapturedText != nil),
                "futureFetchSuppressed": String(status == 401 || status == 403)
            ])
            if let text = latestCapturedText, Self.isPlayablePlaylist(text) {
                self.sendPlaylist(text, base: resource.base, on: connection, headOnly: headOnly)
            } else {
                self.note("cast.proxy_playlist_invalid", [
                    "host": url.host ?? "unknown",
                    "reason": "no_usable_fallback_manifest"
                ])
                self.reply(connection, status: 502)
            }
        }
    }

    private func sendPlaylist(_ text: String, base: URL, on connection: NWConnection, headOnly: Bool) {
        // A UTF-8 BOM or leading blank line can make CoreMedia reject an otherwise valid
        // manifest. Remove only presentation-level prefix noise; keep HLS tags and URIs intact.
        let withoutBOM = text.replacingOccurrences(of: "\u{FEFF}", with: "")
        let normalized = withoutBOM.trimmingCharacters(in: .whitespacesAndNewlines)
        let rewritten = rewrite(normalized, base: base)
        let body = Data(rewritten.utf8)
        var fields = Self.playlistShape(normalized)
        fields["inputBytes"] = String(text.utf8.count)
        fields["outputBytes"] = String(body.count)
        fields["bomRemoved"] = String(text.contains("\u{FEFF}"))
        fields["host"] = base.host ?? "unknown"
        note("cast.proxy_playlist_served", fields)
        reply(connection, status: 200, headers: [
            "Content-Type": "application/vnd.apple.mpegurl",
            "Cache-Control": "no-store, no-cache, must-revalidate",
            "Pragma": "no-cache",
            "Expires": "0"
        ], body: body, headOnly: headOnly)
    }

    private static func playlistShape(_ text: String) -> [String: String] {
        let lines = text.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        let parts = lines.filter { $0.hasPrefix("#EXT-X-PART:") }
        let segments = lines.filter { !$0.hasPrefix("#") }
        let partTargetLine = lines.first { $0.hasPrefix("#EXT-X-PART-INF:") } ?? ""
        let partTarget = partTargetLine
            .components(separatedBy: "PART-TARGET=").dropFirst().first?
            .prefix(while: { $0 != "," }) ?? ""
        let partDurations = parts.compactMap { line -> Double? in
            guard let range = line.range(of: "DURATION=") else { return nil }
            let value = line[range.upperBound...].prefix(while: { $0 != "," })
            return Double(value)
        }
        let extInfCount = lines.filter { $0.hasPrefix("#EXTINF:") }.count
        let targetDuration = lines.first(where: { $0.hasPrefix("#EXT-X-TARGETDURATION:") })?
            .replacingOccurrences(of: "#EXT-X-TARGETDURATION:", with: "") ?? "none"
        let mediaSequence = lines.first(where: { $0.hasPrefix("#EXT-X-MEDIA-SEQUENCE:") })?
            .replacingOccurrences(of: "#EXT-X-MEDIA-SEQUENCE:", with: "") ?? "none"
        let tagNames = Array(Set(lines.filter { $0.hasPrefix("#") }
            .map { String($0.prefix(while: { $0 != ":" })) })).sorted().prefix(12)
        let longestLineBytes = lines.map { $0.utf8.count }.max() ?? 0
        return [
            "lineCount": String(lines.count),
            "segmentCount": String(segments.count),
            "extInfCount": String(extInfCount),
            "targetDuration": targetDuration,
            "mediaSequence": mediaSequence,
            "firstSegment": segments.first ?? "none",
            "lastSegment": segments.last ?? "none",
            "hasTargetDuration": String(lines.contains(where: { $0.hasPrefix("#EXT-X-TARGETDURATION:") })),
            "hasPartURI": String(!parts.isEmpty),
            "longestLineBytes": String(longestLineBytes),
            "tagSummary": tagNames.joined(separator: ","),
            "partCount": String(parts.count),
            "hlsVersion": lines.first(where: { $0.hasPrefix("#EXT-X-VERSION:") })?
                .replacingOccurrences(of: "#EXT-X-VERSION:", with: "") ?? "unspecified",
            "partTarget": String(partTarget),
            "maxPartDuration": partDurations.max().map { String(format: "%.3f", $0) } ?? "none",
            "hasDeltaSkip": String(lines.contains(where: { $0.hasPrefix("#EXT-X-SKIP:") })),
            "hasInitMap": String(lines.contains(where: { $0.hasPrefix("#EXT-X-MAP:") })),
            "hasPreloadHint": String(lines.contains(where: { $0.hasPrefix("#EXT-X-PRELOAD-HINT:") })),
            "hasEndList": String(lines.contains("#EXT-X-ENDLIST")),
            "isMaster": String(lines.contains(where: { $0.hasPrefix("#EXT-X-STREAM-INF:") }))
        ]
    }

    private static func isPlayablePlaylist(_ text: String) -> Bool {
        let lines = text.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        // Accept a leading UTF-8 BOM; sendPlaylist removes it before delivery.
        guard lines.first(where: { !$0.isEmpty })?.hasSuffix("#EXTM3U") == true else { return false }
        let hasVariant = lines.contains(where: { $0.hasPrefix("#EXT-X-STREAM-INF:") })
            && lines.contains(where: { !$0.hasPrefix("#") })
        let hasMediaSegments = lines.contains(where: { $0.hasPrefix("#EXTINF:") })
            && lines.contains(where: { !$0.hasPrefix("#") })
        let hasLowLatencyParts = lines.contains(where: { $0.hasPrefix("#EXT-X-PART:") })
        return hasVariant || hasMediaSegments || hasLowLatencyParts
    }

    private static func isPlaylist(_ data: Data) -> Bool {
        String(decoding: data.prefix(64), as: UTF8.self)
            .drop { $0.isWhitespace || $0 == "\u{FEFF}" }
            .hasPrefix("#EXTM3U")
    }

    /// Points every address in the playlist back at this server.
    private func rewrite(_ playlist: String, base: URL) -> String {
        var output: [String] = []
        var nextIsPlaylist = false
        for rawLine in playlist.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { continue }
            if line.hasPrefix("#") {
                if line.hasPrefix("#EXT-X-STREAM-INF") { nextIsPlaylist = true }
                output.append(rewriteAttribute(in: line, base: base))
                continue
            }
            let kind: Kind = nextIsPlaylist ? .playlist : .segment
            nextIsPlaylist = false
            output.append(proxiedName(for: line, base: base, kind: kind) ?? line)
        }
        return output.joined(separator: "\n") + "\n"
    }

    private func rewriteAttribute(in line: String, base: URL) -> String {
        let kind: Kind
        if line.hasPrefix("#EXT-X-KEY:") || line.hasPrefix("#EXT-X-SESSION-KEY:") {
            kind = .key
        } else if line.hasPrefix("#EXT-X-MAP:") {
            kind = .map
        } else if line.hasPrefix("#EXT-X-MEDIA:") || line.hasPrefix("#EXT-X-I-FRAME-STREAM-INF:")
                    || line.hasPrefix("#EXT-X-RENDITION-REPORT:") {
            kind = .playlist
        } else if line.hasPrefix("#EXT-X-PART:") || line.hasPrefix("#EXT-X-PRELOAD-HINT:") {
            kind = .segment
        } else {
            return line
        }
        guard let start = line.range(of: "URI=\""),
              let end = line.range(of: "\"", range: start.upperBound..<line.endIndex),
              let name = proxiedName(for: String(line[start.upperBound..<end.lowerBound]), base: base, kind: kind)
        else { return line }
        return line.replacingCharacters(in: start.upperBound..<end.lowerBound, with: name)
    }

    /// Nil for addresses that must stay as they are (data:, skd:).
    private func proxiedName(for value: String, base: URL, kind: Kind) -> String? {
        if kind == .playlist, let text = localPlaylistsByName[value] {
            return register(url: nil, text: text, base: base, kind: kind, identity: "local:" + value)
        }
        // Some players point their master playlist at in-memory copies; only the captured text exists.
        if kind == .playlist, value.hasPrefix("blob:"), let text = capturedPlaylists[value] {
            return register(url: nil, text: text, base: base, kind: kind, identity: value)
        }
        guard let url = StreamRegistry.resolve(value, against: base),
              url.scheme?.lowercased().hasPrefix("http") == true else { return nil }
        if let localFile = localFilesByName[value] {
            return register(localFileURL: localFile, base: base, kind: kind, identity: value)
        }
        let text = kind == .playlist ? capturedPlaylists[url.absoluteString] : nil
        return register(url: url, text: text, base: url, kind: kind)
    }

    /// Returns the file name a rewritten playlist uses for this resource.
    private func register(url: URL?, text: String?, base: URL, kind: Kind, identity: String? = nil) -> String {
        let key = kind.rawValue + "|" + (identity ?? url?.absoluteString ?? base.absoluteString)
        if let name = names[key] { return name }
        lastNumber += 1
        let name = "\(lastNumber).\(Self.fileExtension(for: url, kind: kind))"
        names[key] = name
        resources[name] = Resource(url: url, text: text, base: base, kind: kind, localFileURL: nil)
        return name
    }

    private func register(localFileURL: URL, base: URL, kind: Kind, identity: String) -> String {
        let key = kind.rawValue + "|local|" + identity
        if let name = names[key] { return name }
        lastNumber += 1
        let name = "\(lastNumber).\(Self.fileExtension(for: localFileURL, kind: kind))"
        names[key] = name
        resources[name] = Resource(
            url: localFileURL,
            text: nil,
            base: base,
            kind: kind,
            localFileURL: localFileURL
        )
        return name
    }

    private static func fileExtension(for url: URL?, kind: Kind) -> String {
        switch kind {
        case .playlist: return "m3u8"
        case .key: return "key"
        case .map: return "mp4"
        case .segment:
            let value = url?.pathExtension.lowercased() ?? ""
            let known = ["ts", "m4s", "mp4", "m4v", "m4a", "aac", "vtt", "cmfv", "cmfa"]
            return known.contains(value) ? value : "ts"
        }
    }

    // MARK: - Segments and keys

    private func serveData(_ resource: Resource, on connection: NWConnection, range: String?, headOnly: Bool) {
        if let localFileURL = resource.localFileURL {
            do {
                let data = try Data(contentsOf: localFileURL, options: [.mappedIfSafe])
                let typeURL = URL(fileURLWithPath: localFileURL.lastPathComponent)
                let contentType = Self.contentType(for: data, kind: resource.kind, url: typeURL)
                if resource.kind == .map || resource.kind == .segment {
                    if resource.kind == .segment { didLogSegment = true }
                    if localFileServeLogCount < 40 {
                        localFileServeLogCount += 1
                        note("cast.proxy_local_file_served", [
                            "requestNumber": String(localFileServeLogCount),
                            "kind": resource.kind.rawValue,
                            "name": localFileURL.lastPathComponent,
                            "bytes": String(data.count),
                            "contentType": contentType,
                            "headOnly": String(headOnly),
                            "range": range ?? "none"
                        ])
                    }
                }
                var headers = ["Content-Type": contentType, "Accept-Ranges": "bytes"]
                if let range, range.lowercased().hasPrefix("bytes=") {
                    let value = String(range.dropFirst(6))
                    let bounds = value.split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false)
                    if let first = bounds.first, let start = Int(first), start >= 0, start < data.count {
                        let requestedEnd = bounds.count > 1 ? Int(bounds[1]) : nil
                        let end = min(max(start, requestedEnd ?? (data.count - 1)), data.count - 1)
                        let chunk = data.subdata(in: start..<(end + 1))
                        headers["Content-Range"] = "bytes \(start)-\(end)/\(data.count)"
                        reply(connection, status: 206, headers: headers, body: chunk, headOnly: headOnly)
                        return
                    }
                }
                reply(connection, status: 200, headers: headers, body: data, headOnly: headOnly)
            } catch {
                note("cast.proxy_local_file_failed", [
                    "name": localFileURL.lastPathComponent,
                    "error": error.localizedDescription
                ])
                reply(connection, status: 404)
            }
            return
        }
        guard let url = resource.url else {
            reply(connection, status: 404)
            return
        }
        fetch(url, range: range) { [weak self] data, response, error in
            guard let self else { return }
            guard var body = data, let response, (200..<300).contains(response.statusCode) else {
                self.note("cast.proxy_fetch_failed", [
                    "kind": resource.kind.rawValue,
                    "host": url.host ?? "unknown",
                    "status": String(response?.statusCode ?? 0),
                    "error": error?.localizedDescription ?? "none"
                ])
                self.reply(connection, status: response?.statusCode ?? 502)
                return
            }
            let originalSize = body.count
            if resource.kind == .segment && range == nil { body = Self.removingImageWrapper(body) }
            let type = Self.contentType(for: body, kind: resource.kind, url: url)
            if resource.kind == .segment && !self.didLogSegment {
                self.didLogSegment = true
                self.note("cast.proxy_first_segment", [
                    "host": url.host ?? "unknown",
                    "serverType": response.mimeType ?? "none",
                    "sentType": type,
                    "bytes": String(body.count),
                    "wrapperBytesRemoved": String(originalSize - body.count)
                ])
            }
            var headers = ["Content-Type": type, "Accept-Ranges": "bytes"]
            if response.statusCode == 206, let contentRange = response.value(forHTTPHeaderField: "Content-Range") {
                headers["Content-Range"] = contentRange
            }
            self.reply(connection, status: response.statusCode, headers: headers, body: body, headOnly: headOnly)
        }
    }

    /// Some servers store MPEG-TS segments behind a picture header. Browsers' players skip it;
    /// the TV does not, so send it only the video packets.
    private static func removingImageWrapper(_ data: Data) -> Data {
        let head = [UInt8](data.prefix(4))
        let isPicture = head.starts(with: [0x89, 0x50, 0x4E, 0x47]) || head.starts(with: [0x47, 0x49, 0x46, 0x38])
            || head.starts(with: [0xFF, 0xD8, 0xFF]) || head.starts(with: [0x42, 0x4D])
        guard isPicture else { return data }
        let bytes = [UInt8](data)
        let packet = 188
        guard bytes.count > packet * 3 else { return data }
        for offset in 0..<min(bytes.count - packet * 2, 1_000_000)
        where bytes[offset] == 0x47 && bytes[offset + packet] == 0x47 && bytes[offset + packet * 2] == 0x47 {
            return Data(bytes[offset...])
        }
        return data
    }

    /// Video servers often label segments as images or text, which the TV refuses.
    private static func contentType(for data: Data, kind: Kind, url: URL) -> String {
        if kind == .key { return "application/octet-stream" }
        let head = [UInt8](data.prefix(189))
        if head.count > 188 && head[0] == 0x47 && head[188] == 0x47 { return "video/mp2t" }
        if head.count >= 8 {
            let box = String(decoding: head[4..<8], as: UTF8.self)
            if box == "ftyp" { return "video/mp4" }
            if ["styp", "moof", "sidx", "emsg", "prft"].contains(box) {
                return url.pathExtension.lowercased() == "m4s" ? "video/iso.segment" : "video/mp4"
            }
        }
        if head.starts(with: Array("WEBVTT".utf8)) || head.starts(with: [0xEF, 0xBB, 0xBF, 0x57]) {
            return "text/vtt"
        }
        // Packed audio segments start with an ID3 tag. Shorter markers would also match encrypted data.
        if head.starts(with: Array("ID3".utf8)) {
            return "audio/aac"
        }
        switch url.pathExtension.lowercased() {
        case "m4s": return "video/iso.segment"
        case "mp4", "m4v", "cmfv": return "video/mp4"
        case "m4a", "cmfa": return "audio/mp4"
        case "aac": return "audio/aac"
        case "vtt": return "text/vtt"
        default: return "video/mp2t"
        }
    }
}
