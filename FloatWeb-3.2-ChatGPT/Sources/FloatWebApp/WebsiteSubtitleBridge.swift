import Foundation

struct WebsiteSubtitleCue: Hashable {
    let startTime: Double
    let endTime: Double
    let text: String
}

struct WebsiteSubtitleTrack {
    let id: String
    let label: String
    let language: String
    let isDefault: Bool
    let cues: [WebsiteSubtitleCue]

    static func decode(_ body: [String: Any]) -> WebsiteSubtitleTrack? {
        guard let id = body["trackID"] as? String,
              !id.isEmpty, id.count <= 8192,
              let raw = body["text"] as? String,
              !raw.isEmpty, raw.utf8.count <= 3_000_000 else { return nil }
        let cues = parse(raw)
        guard !cues.isEmpty else { return nil }
        let label = (body["label"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let language = (body["language"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        return WebsiteSubtitleTrack(
            id: id,
            label: String((label?.isEmpty == false ? label! : "Website subtitles").prefix(96)),
            language: String((language ?? "").prefix(24)),
            isDefault: body["isDefault"] as? Bool ?? false,
            cues: cues
        )
    }

    static func parse(_ raw: String) -> [WebsiteSubtitleCue] {
        let normalized = raw
            .replacingOccurrences(of: "\u{FEFF}", with: "")
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let lines = normalized.components(separatedBy: "\n")
        var result: [WebsiteSubtitleCue] = []
        var index = 0
        while index < lines.count {
            let line = lines[index]
            guard line.contains("-->") else {
                index += 1
                continue
            }
            let halves = line.components(separatedBy: "-->")
            guard halves.count == 2 else {
                index += 1
                continue
            }
            let startToken = halves[0].trimmingCharacters(in: .whitespaces)
                .components(separatedBy: .whitespaces).first ?? ""
            let endToken = halves[1].trimmingCharacters(in: .whitespaces)
                .components(separatedBy: .whitespaces).first ?? ""
            guard let start = timestamp(startToken),
                  let end = timestamp(endToken),
                  end > start, end <= 172_800 else {
                index += 1
                continue
            }
            index += 1
            var textLines: [String] = []
            while index < lines.count && !lines[index].trimmingCharacters(in: .whitespaces).isEmpty {
                textLines.append(lines[index])
                index += 1
            }
            let cueText = textLines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            if !cueText.isEmpty && cueText.utf8.count <= 8192 {
                result.append(WebsiteSubtitleCue(startTime: start, endTime: end, text: cueText))
                if result.count >= 20_000 { break }
            }
        }
        return result.sorted {
            if $0.startTime == $1.startTime { return $0.endTime < $1.endTime }
            return $0.startTime < $1.startTime
        }
    }

    private static func timestamp(_ raw: String) -> Double? {
        let normalized = raw.replacingOccurrences(of: ",", with: ".")
        let parts = normalized.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2 || parts.count == 3,
              let last = parts.last,
              let tail = Double(last) else { return nil }
        if parts.count == 2 {
            guard let minutes = Double(parts[0]), minutes >= 0 else { return nil }
            return minutes * 60 + tail
        }
        guard let hours = Double(parts[0]), let minutes = Double(parts[1]),
              hours >= 0, minutes >= 0 else { return nil }
        return hours * 3600 + minutes * 60 + tail
    }
}
