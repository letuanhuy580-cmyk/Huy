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
    let url: URL?
    let playlistText: String?
    let baseURL: URL
    let isHLS: Bool
    let capturedPlaylists: [String: String]
    let context: StreamRequestContext
    let localFiles: [String: URL]
    let masterPlaylistText: String?
    let localPlaylists: [String: String]
}

/// One manifest or media address reported by StreamSnifferScript.
struct CapturedStream {
    let address: String
    let baseURL: URL
    var text: String?
    var pageURL: URL?
    var userAgent: String?
    var isDirectMedia = false
    var isDASHManifest = false
    var isMaster = false
    var isUsablePlaylist = false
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
            ),
            localFiles: [:],
            masterPlaylistText: nil,
            localPlaylists: [:]
        )
    }
}

/// A privacy-safe summary of a media source. Full URLs and query tokens are never shown in the scanner UI.
struct MediaScanItem {
    let kind: String
    let sourceHost: String
    let pageHost: String
    let detail: String
    let order: Int
}

/// Streams are isolated by web view AND by the frame that reported them.
/// A player in one iframe must never borrow an unrelated iframe's ad or manifest.
final class StreamRegistry {
    private var streams: [ObjectIdentifier: [CapturedStream]] = [:]
    private var mseReports: [ObjectIdentifier: [MediaScanItem]] = [:]
    private var counter = 0
    private var scanCounter = 0
    private let limit = 120

    func add(_ body: [String: Any], type: String, from webView: WKWebView, frameURL: URL? = nil) {
        if type == "mse" {
            let page = (body["page"] as? String).flatMap { URL(string: $0) } ?? frameURL
            var fields = [
                "page": page?.host ?? "unknown",
                "kind": body["kind"] as? String ?? "unknown",
                "mime": body["mime"] as? String ?? ""
            ]
            if let bytes = body["bytes"] { fields["firstAppendBytes"] = String(describing: bytes) }
            let mime = body["mime"] as? String ?? "MIME chưa rõ"
            let kind = body["kind"] as? String ?? "source_buffer"
            let key = ObjectIdentifier(webView)
            scanCounter += 1
            let item = MediaScanItem(
                kind: "MediaSource · \(kind)",
                sourceHost: "Luồng nội bộ",
                pageHost: page?.host ?? "khung trang chưa rõ",
                detail: [mime, fields["firstAppendBytes"].map { "\($0) byte đầu tiên" }].compactMap { $0 }.joined(separator: " · "),
                order: scanCounter
            )
            var reports = mseReports[key] ?? []
            if !reports.contains(where: { $0.kind == item.kind && $0.pageHost == item.pageHost && $0.detail == item.detail }) {
                reports.append(item)
                if reports.count > 80 { reports.removeFirst(reports.count - 80) }
                mseReports[key] = reports
            }
            DispatchQueue.main.async {
                AirPlayDiagnostics.shared.record(event: "cast.mse_source_buffer", fields: fields)
            }
            return
        }
        guard ["playlist", "url", "media", "dash"].contains(type),
              let address = body["url"] as? String,
              !address.isEmpty, address.count <= 8000 else { return }

        let reportedPage = (body["page"] as? String).flatMap { URL(string: $0) }
        let page = reportedPage ?? frameURL
        let isLocal = address.hasPrefix("blob:") || address.hasPrefix("data:")
        guard let base = isLocal ? page : URL(string: address) else { return }

        var entry = CapturedStream(address: address, baseURL: base)
        entry.pageURL = page
        entry.userAgent = body["ua"] as? String
        entry.isDirectMedia = type == "media" && !address.lowercased().contains(".m3u8")
        entry.isDASHManifest = type == "dash"
        entry.duration = body["duration"] as? Double ?? 0

        if type == "playlist", let text = body["text"] as? String, text.utf8.count <= 4_000_000 {
            let info = Self.analyse(text, base: base)
            entry.text = text
            entry.isMaster = info.isMaster
            entry.isUsablePlaylist = info.isUsable
            entry.variants = info.variants
            entry.duration = info.duration
            entry.isLive = info.isLive
            entry.hasFairPlay = info.hasFairPlay
        }

        let key = ObjectIdentifier(webView)
        var list = streams[key] ?? []
        counter += 1
        entry.order = counter

        if let index = list.firstIndex(where: {
            $0.address == address && Self.sameFrame($0.pageURL, page)
        }) {
            // An address-only report must not wipe out an already captured playlist.
            if entry.text == nil && !entry.isDASHManifest { return }
            list[index] = entry
        } else {
            list.append(entry)
            logCapture(entry, type: type)
        }

        if list.count > limit {
            let removable = list.firstIndex(where: { !$0.isMaster && !$0.isDASHManifest }) ?? 0
            list.remove(at: removable)
        }
        streams[key] = list
        scanCounter += 1
        let kind: String
        if entry.isDASHManifest {
            kind = "DASH manifest"
        } else if entry.isDirectMedia {
            kind = "Media trực tiếp (MP4/video)"
        } else if entry.text != nil && entry.isMaster {
            kind = "HLS master playlist"
        } else if entry.text != nil {
            kind = entry.isLive ? "HLS trực tiếp" : "HLS playlist"
        } else {
            kind = "Nguồn media chưa phân loại"
        }
        let detailParts = [
            entry.duration > 0 ? "Thời lượng \(String(format: "%.1f", entry.duration)) giây" : nil,
            entry.isLive ? "Live" : nil,
            entry.hasFairPlay ? "Có FairPlay/DRM" : nil,
            entry.isUsablePlaylist ? "Playlist đã đọc được" : nil
        ].compactMap { $0 }
        var reports = mseReports[key] ?? []
        reports.removeAll { $0.kind == kind && $0.sourceHost == (entry.url?.host ?? "nguồn nội bộ") && $0.pageHost == (page?.host ?? "khung trang chưa rõ") }
        reports.append(MediaScanItem(
            kind: kind,
            sourceHost: entry.url?.host ?? "nguồn nội bộ",
            pageHost: page?.host ?? "khung trang chưa rõ",
            detail: detailParts.isEmpty ? "Đã phát hiện địa chỉ media" : detailParts.joined(separator: " · "),
            order: scanCounter
        ))
        if reports.count > 80 { reports.removeFirst(reports.count - 80) }
        mseReports[key] = reports

        if type == "dash" {
            DispatchQueue.main.async {
                AirPlayDiagnostics.shared.record(event: "cast.dash_manifest_detected", fields: [
                    "host": URL(string: address)?.host ?? "unknown",
                    "page": page?.host ?? "unknown"
                ])
            }
        }
    }

    func reset(for webView: WKWebView) {
        let key = ObjectIdentifier(webView)
        streams[key] = nil
        mseReports[key] = nil
    }

    /// Returns source types seen across all frames in this web view without exposing signed URLs.
    func scanItems(for webView: WKWebView) -> [MediaScanItem] {
        mseReports[ObjectIdentifier(webView)] ?? []
    }

    func playlistTexts(for webView: WKWebView, pageURL: URL? = nil) -> [String: String] {
        var texts: [String: String] = [:]
        for item in streams[ObjectIdentifier(webView)] ?? [] {
            guard !item.isDASHManifest, Self.sameFrame(item.pageURL, pageURL) else { continue }
            if let text = item.text { texts[item.address] = text }
        }
        return texts
    }

    func summary(for webView: WKWebView, pageURL: URL?) -> [String: String] {
        let all = (streams[ObjectIdentifier(webView)] ?? []).filter {
            Self.sameFrame($0.pageURL, pageURL)
        }
        let usableHLS = all.filter {
            !$0.isDirectMedia && !$0.isDASHManifest && $0.text != nil && $0.isUsablePlaylist
        }
        let detectedHLS = all.filter { !$0.isDirectMedia && !$0.isDASHManifest }
        let direct = all.filter { $0.isDirectMedia }
        return [
            "page": pageURL?.host ?? "unknown",
            "candidates": String(usableHLS.count + direct.count),
            "hls": String(usableHLS.count),
            "hlsDetected": String(detectedHLS.count),
            "direct": String(direct.count),
            "dash": String(all.filter { $0.isDASHManifest }.count)
        ]
    }

    /// Select only streams reported by the frame containing the tapped video.
    /// Prefer a duration-matched variant; never fall back to another iframe's stream.
    func candidate(for webView: WKWebView, duration: Double, directAddress: String?,
                   pageURL: URL?) -> CapturedStream? {
        let all = (streams[ObjectIdentifier(webView)] ?? [])
            .filter { Self.sameFrame($0.pageURL, pageURL) }
            .sorted { $0.order > $1.order }

        if let directAddress, !directAddress.isEmpty, let url = URL(string: directAddress) {
            if let known = all.first(where: { $0.address == directAddress }) { return known }
            var entry = CapturedStream(address: directAddress, baseURL: url)
            entry.pageURL = pageURL
            entry.isDirectMedia = !directAddress.lowercased().contains(".m3u8")
            return entry
        }

        let eligible = all.filter { !$0.isDASHManifest }
        // A Blob/MSE video has no trustworthy direct URL. Only use an HLS manifest whose
        // content was actually captured and validated; a bare .m3u8 resource can be an ad.
        let playlists = eligible.filter {
            !$0.isDirectMedia && $0.text != nil && $0.isUsablePlaylist
        }
        let masters = playlists.filter { $0.isMaster }
        let mediaPlaylists = playlists.filter { !$0.isMaster && $0.duration > 0 }
        let directMedia = eligible.filter { $0.isDirectMedia && $0.duration > 0 }

        if duration > 0 {
            let directTolerance = max(3, duration * 0.005)
            if let match = directMedia.first(where: {
                abs($0.duration - duration) <= directTolerance
            }) {
                return match
            }
            let playlistTolerance = max(5, duration * 0.01)
            let matching = mediaPlaylists.filter {
                abs($0.duration - duration) <= playlistTolerance
            }
            if let first = matching.first {
                return masters.first(where: { master in
                    matching.contains { master.lists($0.address) }
                }) ?? first
            }
        }

        if let master = masters.first { return master }
        if let longest = mediaPlaylists.max(by: { $0.duration < $1.duration }) { return longest }

        // Do not guess a direct media resource when it does not duration-match the tapped
        // element. A video frame can load ad creatives or previews from the same iframe;
        // choosing one of those would replace the actual MSE/Blob movie with unrelated media.

        // A captured live HLS playlist may have no EXTINF duration. This is safer than choosing
        // an unrelated MP4 advertisement from the same web view.
        if let capturedPlaylist = playlists.first {
            return capturedPlaylist
        }
        return nil
    }

    private static func sameFrame(_ lhs: URL?, _ rhs: URL?) -> Bool {
        guard let lhs, let rhs else { return lhs == nil && rhs == nil }
        return lhs.host?.lowercased() == rhs.host?.lowercased() && lhs.port == rhs.port
    }

    private func logCapture(_ entry: CapturedStream, type: String) {
        let kind: String
        if entry.isDASHManifest {
            kind = "dash_manifest"
        } else if entry.isMaster {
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
            "seconds": String(format: "%.1f", entry.duration),
            "live": String(entry.isLive),
            "hlsUsable": String(entry.isUsablePlaylist),
            "fairPlay": String(entry.hasFairPlay)
        ]
        DispatchQueue.main.async { AirPlayDiagnostics.shared.record(event: "cast.stream_captured", fields: fields) }
    }

    static func analyse(_ text: String, base: URL)
        -> (isMaster: Bool, variants: [String], duration: Double, isLive: Bool,
            hasFairPlay: Bool, isUsable: Bool) {
        var variants: [String] = []
        var duration = 0.0
        var partialSegmentDuration = 0.0
        var isMaster = false
        var expectsVariant = false
        var hasPlainSegmentURI = false
        var hasExtInf = false
        var hasPartURI = false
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
                    hasExtInf = true
                    duration += Double(line.dropFirst(8).prefix(while: { $0 != "," })) ?? 0
                }
                if line.hasPrefix("#EXT-X-PART:") {
                    // HLS requires a URI attribute on each EXT-X-PART tag.
                    hasPartURI = true
                    if let durationRange = line.range(of: "DURATION=") {
                        let value = line[durationRange.upperBound...].prefix(while: { $0 != "," })
                        partialSegmentDuration += Double(value) ?? 0
                    }
                }
                if line.hasPrefix("#EXT-X-ENDLIST") || line.uppercased().hasPrefix("#EXT-X-PLAYLIST-TYPE:VOD") {
                    ended = true
                }
                if line.contains("skd://") { hasFairPlay = true }
            } else if !line.isEmpty {
                hasPlainSegmentURI = true
                if expectsVariant {
                    expectsVariant = false
                    if let url = resolve(line, against: base) { variants.append(url.absoluteString) }
                }
            }
        }
        let measuredDuration = duration > 0 ? duration : partialSegmentDuration
        let usable = isMaster ? !variants.isEmpty : ((hasExtInf && hasPlainSegmentURI) || hasPartURI)
        return (isMaster, variants, measuredDuration, !isMaster && !ended, hasFairPlay, usable)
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
