import Foundation
import WebKit

/// What the video server expects to see in a request, copied from the page that was playing.
struct StreamRequestContext {
    let pageURL: URL?
    let userAgent: String?
    let cookies: [HTTPCookie]

    func headers(for url: URL, includePageHeaders: Bool) -> [String: String] {
        var headers: [String: String] = [:]
        if let userAgent, !userAgent.isEmpty { headers["User-Agent"] = userAgent }
        if includePageHeaders, let pageURL, let scheme = pageURL.scheme, let host = pageURL.host {
            var origin = scheme + "://" + host
            if let port = pageURL.port { origin += ":\(port)" }
            if url.host == host {
                headers["Referer"] = pageURL.absoluteString
            } else {
                headers["Referer"] = origin + "/"
                headers["Origin"] = origin
            }
        }
        if let cookie = cookieHeader(for: url) { headers["Cookie"] = cookie }
        return headers
    }

    private func cookieHeader(for url: URL) -> String? {
        guard let host = url.host?.lowercased() else { return nil }
        let now = Date()
        let matching = cookies.filter { cookie in
            let domain = cookie.domain.lowercased()
            let bare = domain.hasPrefix(".") ? String(domain.dropFirst()) : domain
            guard host == bare || (domain.hasPrefix(".") && host.hasSuffix("." + bare)) else { return false }
            if cookie.isSecure && url.scheme?.lowercased() != "https" { return false }
            if let expires = cookie.expiresDate, expires < now { return false }
            return url.path.isEmpty || url.path.hasPrefix(cookie.path)
        }
        guard !matching.isEmpty else { return nil }
        return matching.map { "\($0.name)=\($0.value)" }.joined(separator: "; ")
    }
}

/// The stream picked for the TV.
struct CastStream {
    let url: URL?                               // http(s) address of the playlist or media file
    let playlistText: String?                   // captured copy, for addresses that cannot be fetched again
    let baseURL: URL
    let isHLS: Bool
    let capturedPlaylists: [String: String]
    let context: StreamRequestContext
}

/// One playlist or media address reported by StreamSnifferScript.
struct CapturedStream {
    let address: String
    let baseURL: URL
    var text: String?
    var pageURL: URL?
    var userAgent: String?
    var isDirectMedia = false
    var isMaster = false
    var variants: [String] = []
    var duration = 0.0
    var isLive = false
    var hasFairPlay = false
    var order = 0

    var url: URL? {
        address.lowercased().hasPrefix("http") ? URL(string: address) : nil
    }

    func lists(_ other: String) -> Bool {
        let wanted = StreamRegistry.withoutQuery(other)
        return variants.contains { StreamRegistry.withoutQuery($0) == wanted }
    }

    func castStream(cookies: [HTTPCookie], capturedPlaylists: [String: String],
                    fallbackPage: URL?, fallbackUserAgent: String?) -> CastStream {
        CastStream(
            url: url,
            playlistText: text,
            baseURL: baseURL,
            isHLS: !isDirectMedia,
            capturedPlaylists: capturedPlaylists,
            context: StreamRequestContext(
                pageURL: pageURL ?? fallbackPage,
                userAgent: userAgent ?? fallbackUserAgent,
                cookies: cookies
            )
        )
    }
}

/// Streams seen by each web view, and the choice of which one belongs to the video on screen.
/// Addresses stay in memory only; the log records the host and the kind of stream.
final class StreamRegistry {
    private var streams: [ObjectIdentifier: [CapturedStream]] = [:]
    private var counter = 0
    private let limit = 80

    func add(_ body: [String: Any], type: String, from webView: WKWebView) {
        guard ["playlist", "url", "media"].contains(type),
              let address = body["url"] as? String, !address.isEmpty, address.count <= 8000 else { return }
        let page = (body["page"] as? String).flatMap { URL(string: $0) }
        let isLocal = address.hasPrefix("blob:") || address.hasPrefix("data:")
        guard let base = isLocal ? page : URL(string: address) else { return }

        var entry = CapturedStream(address: address, baseURL: base)
        entry.pageURL = page
        entry.userAgent = body["ua"] as? String
        entry.isDirectMedia = type == "media" && !address.lowercased().contains(".m3u8")
        entry.duration = body["duration"] as? Double ?? 0
        if type == "playlist", let text = body["text"] as? String, text.utf8.count <= 4_000_000 {
            let info = Self.analyse(text, base: base)
            entry.text = text
            entry.isMaster = info.isMaster
            entry.variants = info.variants
            entry.duration = info.duration
            entry.isLive = info.isLive
            entry.hasFairPlay = info.hasFairPlay
        }

        let key = ObjectIdentifier(webView)
        var list = streams[key] ?? []
        counter += 1
        entry.order = counter
        if let index = list.firstIndex(where: { $0.address == address }) {
            // An address-only report must not wipe out a captured playlist.
            if entry.text == nil { return }
            list[index] = entry
        } else {
            list.append(entry)
            logCapture(entry, type: type)
        }
        if list.count > limit {
            list.remove(at: list.firstIndex(where: { !$0.isMaster }) ?? 0)
        }
        streams[key] = list
    }

    func reset(for webView: WKWebView) {
        streams[ObjectIdentifier(webView)] = nil
    }

    func playlistTexts(for webView: WKWebView) -> [String: String] {
        var texts: [String: String] = [:]
        for item in streams[ObjectIdentifier(webView)] ?? [] {
            if let text = item.text { texts[item.address] = text }
        }
        return texts
    }

    /// Advertisement playlists are short, so a playlist whose length matches the tapped video
    /// wins over whatever was loaded last.
    func candidate(for webView: WKWebView, duration: Double, directAddress: String?) -> CapturedStream? {
        let all = (streams[ObjectIdentifier(webView)] ?? []).sorted { $0.order > $1.order }
        if let directAddress, !directAddress.isEmpty, let url = URL(string: directAddress) {
            if let known = all.first(where: { $0.address == directAddress }) { return known }
            var entry = CapturedStream(address: directAddress, baseURL: url)
            entry.isDirectMedia = !directAddress.lowercased().contains(".m3u8")
            return entry
        }
        let playlists = all.filter { !$0.isDirectMedia }
        let masters = playlists.filter { $0.isMaster }
        let media = playlists.filter { !$0.isMaster && $0.duration > 0 }
        if duration > 30 {
            let tolerance = max(10, duration * 0.02)
            let matching = media.filter { abs($0.duration - duration) <= tolerance }
            if let first = matching.first {
                let owner = masters.first { master in
                    matching.contains { master.lists($0.address) }
                }
                return owner ?? first
            }
        }
        if let master = masters.first { return master }
        if let longest = media.max(by: { $0.duration < $1.duration }) { return longest }
        return playlists.first ?? all.first
    }

    private func logCapture(_ entry: CapturedStream, type: String) {
        let kind: String
        if entry.isMaster {
            kind = "hls_master"
        } else if entry.text != nil {
            kind = "hls_media"
        } else if entry.isDirectMedia {
            kind = "direct_media"
        } else {
            kind = "hls_address"
        }
        let fields = [
            "kind": kind,
            "report": type,
            "host": entry.url?.host ?? "local",
            "page": entry.pageURL?.host ?? "unknown",
            "seconds": String(format: "%.0f", entry.duration),
            "live": String(entry.isLive),
            "fairPlay": String(entry.hasFairPlay)
        ]
        DispatchQueue.main.async { AirPlayDiagnostics.shared.record(event: "cast.stream_captured", fields: fields) }
    }

    static func analyse(_ text: String, base: URL)
        -> (isMaster: Bool, variants: [String], duration: Double, isLive: Bool, hasFairPlay: Bool) {
        var variants: [String] = []
        var duration = 0.0
        var partialSegmentDuration = 0.0
        var isMaster = false
        var expectsVariant = false
        var ended = false
        var hasFairPlay = false
        for rawLine in text.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("#") {
                if line.hasPrefix("#EXT-X-STREAM-INF") {
                    isMaster = true
                    expectsVariant = true
                }
                if line.hasPrefix("#EXTINF:") {
                    duration += Double(line.dropFirst(8).prefix(while: { $0 != "," })) ?? 0
                }
                if line.hasPrefix("#EXT-X-PART:"),
                   let durationRange = line.range(of: "DURATION=") {
                    let value = line[durationRange.upperBound...].prefix(while: { $0 != "," })
                    partialSegmentDuration += Double(value) ?? 0
                }
                if line.hasPrefix("#EXT-X-ENDLIST") || line.uppercased().hasPrefix("#EXT-X-PLAYLIST-TYPE:VOD") {
                    ended = true
                }
                if line.contains("skd://") { hasFairPlay = true }
            } else if expectsVariant && !line.isEmpty {
                expectsVariant = false
                if let url = resolve(line, against: base) { variants.append(url.absoluteString) }
            }
        }
        // Low-latency HLS may publish EXT-X-PART entries without EXTINF segments.
        // Use their duration only when no complete-segment duration was present to avoid double counting.
        let measuredDuration = duration > 0 ? duration : partialSegmentDuration
        return (isMaster, variants, measuredDuration, !isMaster && !ended, hasFairPlay)
    }

    static func resolve(_ value: String, against base: URL) -> URL? {
        if let url = URL(string: value, relativeTo: base) { return url.absoluteURL }
        var allowed = CharacterSet.urlQueryAllowed
        allowed.insert(charactersIn: "%#")
        guard let encoded = value.addingPercentEncoding(withAllowedCharacters: allowed) else { return nil }
        return URL(string: encoded, relativeTo: base)?.absoluteURL
    }

    static func withoutQuery(_ address: String) -> String {
        String(address.prefix(while: { $0 != "?" && $0 != "#" }))
    }
}
