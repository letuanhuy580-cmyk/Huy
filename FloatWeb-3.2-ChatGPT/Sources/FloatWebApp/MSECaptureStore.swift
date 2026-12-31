import Foundation

/// A user-initiated relay for one unencrypted, multiplexed ISO-BMFF MediaSource buffer.
/// It deliberately rejects encrypted/protected samples and never attempts decryption.
struct MSELocalHLSContent {
    let playlistText: String
    let files: [String: URL]
    let masterPlaylistText: String?
    let localPlaylists: [String: String]
}

final class MSECaptureStore {
    private struct PartialPayload {
        let expectedParts: Int
        let kind: String
        let bufferID: String
        let sequence: Int
        let startTime: Double
        let duration: Double
        var parts: [Int: Data] = [:]
    }

    private struct Segment {
        let sequence: Int
        let startTime: Double
        let duration: Double
        let fileName: String
        let fileURL: URL
        let bytes: Int
        let initializationName: String
        let discontinuityBefore: Bool
    }

    let captureID: String
    let pageURL: URL?
    let userAgent: String?

    private let directory: URL
    private var partials: [String: PartialPayload] = [:]
    private var initializationFiles: [String: URL] = [:]
    private var currentInitializationName: String?
    private var videoTrackID: UInt32?
    private var videoDefaultSampleFlags: UInt32?
    private var videoDefaultSampleSize: UInt32?
    private var videoNALLengthSize: Int?
    private var videoResolution: String?
    private var videoFrameRate: Double?
    private var currentGenerationHasRandomAccessPoint = false
    // expectedBufferID changes as soon as the WebView reports a source handoff;
    // activeBufferID changes only after that source's init segment is accepted.
    private var expectedBufferID: String?
    private var activeBufferID: String?
    private var initializationGeneration = 0
    private var discontinuitySequenceNumber = 0
    private var fixedTargetDuration: Int?
    private var discontinuityPending = false
    private var segments: [Segment] = []
    // Keep superseded media files briefly: AVPlayer may still request a segment
    // from the previous live-playlist snapshot while the new source warms up.
    private var retiredSegments: [Segment] = []
    private var subtitleTracks: [String: WebsiteSubtitleTrack] = [:]
    private var subtitleRevisions: [String: Int] = [:]
    private var subtitleFileSignatures: [String: String] = [:]
    private var subtitleSegmentDiagnosticsCount = 0
    private var lastPublishedInitializationName: String?
    private var sourceCodecs: [String] = []
    private var nextSequence = 0
    private var rejected = false
    private var finished = false
    private var lastSnapshotSignature = ""
    private var fragmentLayoutLogCount = 0

    var onUpdate: ((MSELocalHLSContent) -> Void)?
    var onReject: ((String) -> Void)?
    private(set) var failureReason: String?

    init(captureID: String, pageURL: URL?, userAgent: String?) {
        self.captureID = captureID
        self.pageURL = pageURL
        self.userAgent = userAgent
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("FloatWeb-MSE-\(captureID)", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: directory)
    }

    /// Called before the replacement SourceBuffer posts its init/media payloads.
    /// This immediately makes delayed chunks from the previous buffer stale.
    func beginSourceGeneration(bufferID: String) {
        guard !rejected, !finished, !bufferID.isEmpty else { return }
        let previousBufferID = expectedBufferID ?? activeBufferID
        guard previousBufferID != bufferID else { return }
        let discardedPartialCount = partials.count
        expectedBufferID = bufferID
        partials = partials.filter { $0.value.bufferID == bufferID }
        AirPlayDiagnostics.shared.record(event: "cast.mse_relay_source_buffer_activated", fields: [
            "previousBufferID": previousBufferID ?? "none",
            "bufferID": bufferID,
            "discardedPartialPayloads": String(discardedPartialCount),
            "hasPreviousInitialization": String(currentInitializationName != nil)
        ])
    }

    func receive(_ body: [String: Any]) {
        guard !rejected, !finished,
              body["captureID"] as? String == captureID,
              body["type"] as? String == "mse_payload",
              let kind = body["payloadKind"] as? String,
              kind == "init" || kind == "segment",
              let payloadID = body["payloadID"] as? String,
              let bufferID = body["bufferID"] as? String,
              !bufferID.isEmpty,
              let part = body["part"] as? Int,
              let parts = body["parts"] as? Int,
              parts > 0, parts <= 44, part >= 0, part < parts,
              let mime = body["mime"] as? String,
              mime.lowercased().hasPrefix("video/mp4"),
              let encoded = body["data"] as? String,
              let bytes = Data(base64Encoded: encoded), !bytes.isEmpty, bytes.count <= 96 * 1024 else { return }

        if let mime = body["mime"] as? String,
           let range = mime.range(of: "codecs=\"", options: .caseInsensitive),
           let end = mime[range.upperBound...].firstIndex(of: "\"") {
            let parsed = mime[range.upperBound..<end].split(separator: ",")
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
            if !parsed.isEmpty { sourceCodecs = parsed }
        }
        // Old SourceBuffers can finish posting chunks after the page has swapped
        // its MediaSource. Reject both media and init chunks from an older buffer.
        let expectedBuffer = expectedBufferID ?? activeBufferID
        if let expectedBuffer, expectedBuffer != bufferID {
            AirPlayDiagnostics.shared.record(event: "cast.mse_relay_stale_source_payload_ignored", fields: [
                "kind": kind,
                "expectedBufferID": expectedBuffer,
                "bufferID": bufferID,
                "payloadID": payloadID
            ])
            return
        }
        let sequence = body["sequence"] as? Int ?? 0
        let duration = body["duration"] as? Double ?? 0
        let startTime = body["startTime"] as? Double ?? (segments.last.map { $0.startTime + $0.duration } ?? 0)
        // Sequence numbers restart for each SourceBuffer, so bufferID is part of
        // the key. Without it, two live payloads with the same sequence can collide.
        let key = "\(kind)|\(bufferID)|\(payloadID)"
        if partials[key] == nil && partials.count >= 8 {
            partials.removeAll()
            AirPlayDiagnostics.shared.record(event: "cast.mse_relay_partial_payloads_cleared", fields: [
                "reason": "incomplete_payload_limit"
            ])
        }
        var partial = partials[key] ?? PartialPayload(
            expectedParts: parts, kind: kind, bufferID: bufferID, sequence: sequence,
            startTime: startTime, duration: duration
        )
        guard partial.expectedParts == parts,
              partial.kind == kind,
              partial.bufferID == bufferID else {
            partials[key] = nil
            return
        }
        partial.parts[part] = bytes
        partials[key] = partial

        guard partial.parts.count == partial.expectedParts else { return }
        partials[key] = nil

        var combined = Data()
        for index in 0..<partial.expectedParts {
            guard let fragment = partial.parts[index] else { return }
            combined.append(fragment)
        }
        guard combined.count <= 4 * 1024 * 1024 else {
            reject("append_over_4mb")
            return
        }

        if kind == "init" {
            acceptInitialization(combined, bufferID: bufferID)
        } else {
            acceptSegment(
                combined,
                bufferID: bufferID,
                sequence: sequence,
                startTime: partial.startTime,
                duration: duration
            )
        }
    }

    var hasWebsiteSubtitles: Bool { !subtitleTracks.isEmpty }

    func receiveWebsiteSubtitle(_ body: [String: Any]) {
        guard !rejected, body["captureID"] as? String == captureID,
              let incoming = WebsiteSubtitleTrack.decode(body) else { return }
        let previous = subtitleTracks[incoming.id]
        var merged = previous?.cues ?? []
        var seen = Set(merged.map {
            "\(Int(($0.startTime * 1000).rounded()))|\(Int(($0.endTime * 1000).rounded()))|\($0.text)"
        })
        for cue in incoming.cues {
            let key = "\(Int((cue.startTime * 1000).rounded()))|\(Int((cue.endTime * 1000).rounded()))|\(cue.text)"
            if seen.insert(key).inserted { merged.append(cue) }
        }
        merged.sort { $0.startTime < $1.startTime }
        if merged.count > 20_000 { merged = Array(merged.suffix(20_000)) }
        let updated = WebsiteSubtitleTrack(
            id: incoming.id,
            label: incoming.label,
            language: incoming.language.isEmpty ? (previous?.language ?? "") : incoming.language,
            isDefault: incoming.isDefault,
            cues: merged
        )
        let cueMin = updated.cues.first?.startTime ?? 0
        let cueMax = updated.cues.map(\.endTime).max() ?? 0
        guard updated.cues != previous?.cues || updated.label != previous?.label ||
              updated.language != previous?.language || updated.isDefault != previous?.isDefault else { return }

        // TextTrack.mode can change when the user selects a subtitle. Treat the
        // currently showing track as the active default instead of leaving several
        // tracks marked DEFAULT=YES forever.
        if incoming.isDefault {
            let oldDefaultIDs = subtitleTracks.keys.filter {
                $0 != incoming.id && subtitleTracks[$0]?.isDefault == true
            }
            for otherID in oldDefaultIDs {
                guard let other = subtitleTracks[otherID] else { continue }
                subtitleTracks[otherID] = WebsiteSubtitleTrack(
                    id: other.id, label: other.label, language: other.language,
                    isDefault: false, cues: other.cues
                )
                subtitleRevisions[otherID] = (subtitleRevisions[otherID] ?? 0) + 1
            }
        }
        subtitleTracks[incoming.id] = updated
        subtitleRevisions[incoming.id] = (subtitleRevisions[incoming.id] ?? 0) + 1
        AirPlayDiagnostics.shared.record(event: "cast.website_subtitle_captured", fields: [
            "captureID": captureID,
            "label": incoming.label,
            "language": incoming.language.isEmpty ? "unknown" : incoming.language,
            "cueCount": String(updated.cues.count),
            "cueMinStart": String(format: "%.3f", cueMin),
            "cueMaxEnd": String(format: "%.3f", cueMax),
            "selected": String(incoming.isDefault),
            "source": (body["sourceURL"] as? String).flatMap { URL(string: $0)?.host } ?? "text_track"
        ])
        publishSnapshot()
    }

    func finish() {
        guard !rejected, !finished else { return }
        finished = true
        AirPlayDiagnostics.shared.record(event: "cast.mse_relay_finished", fields: [
            "segments": String(segments.count)
        ])
        publishSnapshot()
    }

    func currentContent() -> MSELocalHLSContent? {
        makeSnapshot(deduplicate: false)
    }

    func makeCastStream(context: StreamRequestContext) -> CastStream? {
        guard let snapshot = currentContent(), let pageURL = pageURL else { return nil }
        return CastStream(
            url: nil,
            playlistText: snapshot.playlistText,
            baseURL: pageURL,
            isHLS: true,
            capturedPlaylists: [:],
            context: context,
            localFiles: snapshot.files,
            masterPlaylistText: snapshot.masterPlaylistText,
            localPlaylists: snapshot.localPlaylists
        )
    }

    private func acceptInitialization(_ data: Data, bufferID: String) {
        guard Self.containsBox("ftyp", in: data),
              Self.containsBox("moov", in: data) else {
            reject("initialization_missing_ftyp_or_moov")
            return
        }
        if let marker = Self.protectedInitializationMarker(in: data) {
            reject("protected_initialization_\(marker)")
            return
        }

        initializationGeneration += 1
        let fileName = String(format: "mse-init-%03d.mp4", initializationGeneration)
        let file = directory.appendingPathComponent(fileName)
        do {
            try data.write(to: file, options: .atomic)

            let previousBufferID = activeBufferID
            let previousInitializationName = currentInitializationName
            let previousSegmentCount = segments.count
            if previousInitializationName != nil {
                // Preserve only discontinuity tags that disappear with the retired
                // generation. The replacement generation's first segment keeps its
                // own #EXT-X-DISCONTINUITY marker in the new playlist.
                discontinuitySequenceNumber += segments.filter { $0.discontinuityBefore }.count
                // A new init segment defines a new decode/timestamp domain. Retire
                // the old files for in-flight TV requests, but do not expose their
                // media segments in the replacement HLS timeline.
                retiredSegments.append(contentsOf: segments)
                segments.removeAll(keepingCapacity: true)
                discontinuityPending = true
                partials = partials.filter { $0.value.bufferID == bufferID }
                trimRetainedSegments()
                AirPlayDiagnostics.shared.record(event: "cast.mse_relay_source_generation_switched", fields: [
                    "previousBufferID": previousBufferID ?? "none",
                    "bufferID": bufferID,
                    "previousInitialization": previousInitializationName ?? "none",
                    "initialization": fileName,
                    "retiredSegments": String(previousSegmentCount),
                    "retainedOldSegments": String(retiredSegments.count)
                ])
            }
            activeBufferID = bufferID
            expectedBufferID = bufferID
            let metadata = Self.videoTrackMetadata(data)
            videoTrackID = metadata?.trackID
            videoDefaultSampleFlags = metadata?.defaultSampleFlags
            videoDefaultSampleSize = metadata?.defaultSampleSize
            videoNALLengthSize = metadata?.nalLengthSize
            if let width = metadata?.width, let height = metadata?.height,
               width > 0, height > 0 {
                videoResolution = "\(width)x\(height)"
            } else {
                videoResolution = nil
            }
            videoFrameRate = nil
            currentGenerationHasRandomAccessPoint = false
            fragmentLayoutLogCount = 0
            initializationFiles[fileName] = file
            currentInitializationName = fileName
            pruneUnusedInitializationFiles()
            AirPlayDiagnostics.shared.record(event: "cast.mse_relay_init_accepted", fields: [
                "bytes": String(data.count),
                "generation": String(initializationGeneration),
                "bufferID": bufferID,
                "file": fileName,
                "previousBufferID": previousBufferID ?? "none",
                "afterExistingSegments": String(previousSegmentCount > 0)
            ])
            var layout = Self.initializationLayout(data)
            layout["videoTrackID"] = videoTrackID.map { String($0) } ?? "unknown"
            layout["videoTrexDefaultSampleFlags"] = videoDefaultSampleFlags.map { String($0) } ?? "unknown"
            AirPlayDiagnostics.shared.record(event: "cast.mse_relay_init_layout", fields: layout)
            publishSnapshot()
        } catch {
            reject("initialization_write_failed")
        }
    }
    private func acceptSegment(_ data: Data, bufferID: String, sequence: Int, startTime: Double, duration: Double) {
        guard Self.containsBox("moof", in: data),
              Self.containsBox("mdat", in: data) else {
            AirPlayDiagnostics.shared.record(event: "cast.mse_relay_segment_rejected", fields: [
                "reason": "append_is_not_complete_fmp4_segment",
                "bytes": String(data.count)
            ])
            return
        }
        if let marker = Self.protectedFragmentMarker(in: data) {
            reject("protected_fragment_\(marker)")
            return
        }
        guard duration.isFinite, duration >= 0.15, duration <= 30 else {
            AirPlayDiagnostics.shared.record(event: "cast.mse_relay_segment_rejected", fields: [
                "reason": "duration_unavailable_or_out_of_range",
                "duration": String(format: "%.3f", duration)
            ])
            return
        }
        guard let initializationName = currentInitializationName,
              initializationFiles[initializationName] != nil,
              activeBufferID == bufferID,
              expectedBufferID == bufferID else {
            AirPlayDiagnostics.shared.record(event: "cast.mse_relay_segment_rejected", fields: [
                "reason": activeBufferID == bufferID ? "segment_arrived_without_initialization" : "stale_source_buffer",
                "bufferID": bufferID,
                "activeBufferID": activeBufferID ?? "none"
            ])
            return
        }

        if videoFrameRate == nil, duration > 0,
           let sampleCount = Self.videoSampleCount(in: data, videoTrackID: videoTrackID),
           sampleCount > 0 {
            let measuredRate = Double(sampleCount) / duration
            if measuredRate.isFinite, measuredRate >= 1, measuredRate <= 120 {
                videoFrameRate = measuredRate
            }
        }

        if !currentGenerationHasRandomAccessPoint {
            let access = Self.firstVideoSampleAccess(
                in: data,
                videoTrackID: videoTrackID,
                trexDefaultFlags: videoDefaultSampleFlags
            )
            let h264Access = Self.firstH264SampleAccessPoint(
                in: data,
                videoTrackID: videoTrackID,
                nalLengthSize: videoNALLengthSize,
                defaultSampleSize: videoDefaultSampleSize
            )
            let shouldSkip = access.isSync == false || h264Access.isIDR == false
            let action: String
            if shouldSkip {
                action = h264Access.isIDR == false
                    ? "skip_until_h264_idr"
                    : "skip_until_sync_sample"
            } else if h264Access.isIDR == true {
                action = "accept_verified_h264_idr"
            } else {
                action = "accept_sample_flags_fallback"
            }
            AirPlayDiagnostics.shared.record(event: "cast.mse_relay_random_access_gate", fields: [
                "bufferID": bufferID,
                "source": access.source,
                "sampleFlags": access.flags.map { String($0) } ?? "unknown",
                "firstVideoSampleSync": access.isSync.map { String($0) } ?? "unknown",
                "h264IDR": h264Access.isIDR.map { String($0) } ?? "unknown",
                "h264NALTypes": h264Access.nalTypes.prefix(12).map { String($0) }.joined(separator: ","),
                "h264Check": h264Access.reason,
                "action": action
            ])
            if shouldSkip {
                return
            }
            // A new MSE generation is exposed to AVPlayer only after an actual AVC
            // IDR is confirmed. If an AVC sample cannot be inspected, preserve the
            // original ISO-BMFF sync-flag fallback for compatibility.
            currentGenerationHasRandomAccessPoint = true
        }

        nextSequence = max(nextSequence + 1, sequence)
        let fileName = String(format: "mse-%06d.m4s", nextSequence)
        let file = directory.appendingPathComponent(fileName)
        do {
            try data.write(to: file, options: .atomic)
            let discontinuity = discontinuityPending
            let safeStart = startTime.isFinite && startTime >= 0
                ? startTime
                : (segments.last.map { $0.startTime + $0.duration } ?? 0)
            segments.append(Segment(
                sequence: nextSequence,
                startTime: safeStart,
                duration: duration,
                fileName: fileName,
                fileURL: file,
                bytes: data.count,
                initializationName: initializationName,
                discontinuityBefore: discontinuity
            ))
            discontinuityPending = false
            // Keep recent segments from prior generations for TV requests already in flight.
            trimRetainedSegments()
            pruneUnusedInitializationFiles()
            AirPlayDiagnostics.shared.record(event: "cast.mse_relay_segment_accepted", fields: [
                "sequence": String(nextSequence),
                "bufferID": bufferID,
                "bytes": String(data.count),
                "startTime": String(format: "%.3f", safeStart),
                "endTime": String(format: "%.3f", safeStart + duration),
                "duration": String(format: "%.3f", duration),
                "windowSegments": String(segments.count),
                "retainedSegments": String(segments.count + retiredSegments.count),
                "retainedBytes": String((segments + retiredSegments).reduce(Int64(0)) { $0 + Int64($1.bytes) }),
                "initialization": initializationName,
                "discontinuityBefore": String(discontinuity)
            ])
            if fragmentLayoutLogCount < 8 {
                fragmentLayoutLogCount += 1
                AirPlayDiagnostics.shared.record(event: "cast.mse_relay_fragment_layout", fields:
                    Self.fragmentLayout(
                        data,
                        sequence: nextSequence,
                        videoTrackID: videoTrackID,
                        trexDefaultFlags: videoDefaultSampleFlags,
                        nalLengthSize: videoNALLengthSize,
                        defaultSampleSize: videoDefaultSampleSize
                    ))
            }
            publishSnapshot()
        } catch {
            reject("segment_write_failed")
        }
    }
    private func trimRetainedSegments() {
        let maximumRetainedCount = 96
        let maximumRetainedBytes: Int64 = 256 * 1024 * 1024
        func retainedByteCount() -> Int64 {
            (segments + retiredSegments).reduce(Int64(0)) { $0 + Int64($1.bytes) }
        }
        while segments.count + retiredSegments.count > maximumRetainedCount ||
              retainedByteCount() > maximumRetainedBytes {
            let old: Segment
            if !retiredSegments.isEmpty {
                old = retiredSegments.removeFirst()
            } else if segments.count > 1 {
                old = segments.removeFirst()
                if old.discontinuityBefore { discontinuitySequenceNumber += 1 }
            } else {
                break
            }
            try? FileManager.default.removeItem(at: old.fileURL)
        }
    }

    private func pruneUnusedInitializationFiles() {
        var required = Set((segments + retiredSegments).map(\.initializationName))
        if let currentInitializationName { required.insert(currentInitializationName) }
        for name in Array(initializationFiles.keys) where !required.contains(name) {
            if let file = initializationFiles[name] { try? FileManager.default.removeItem(at: file) }
            initializationFiles[name] = nil
        }
    }

    private func makeSnapshot(deduplicate: Bool) -> MSELocalHLSContent? {
        guard !segments.isEmpty, let activeInitializationName = currentInitializationName else { return nil }

        // A page can replace its MediaSource when the user changes subtitle/quality
        // or the player reinitializes. The new SourceBuffer often restarts tfdt and
        // buffered time at zero. Do not concatenate two timestamp domains in one HLS
        // live rendition: keep serving the prior generation until the new one has a
        // playable buffer, then publish only the latest initialization generation.
        let activeSegments = segments.filter { $0.initializationName == activeInitializationName }
        let current = Array(activeSegments.suffix(24))
        let omittedPrefixCount = max(0, activeSegments.count - current.count)
        let leadingDiscontinuityCount = current.first?.discontinuityBefore == true ? 1 : 0
        let windowDiscontinuitySequence = discontinuitySequenceNumber +
            activeSegments.prefix(omittedPrefixCount).filter { $0.discontinuityBefore }.count +
            leadingDiscontinuityCount
        guard let first = current.first,
              let firstMapURL = initializationFiles[first.initializationName] else { return nil }

        // HLS receivers use TARGETDURATION to schedule live-playlist reloads.
        // Keep it close to the actual media-fragment duration so newly captured
        // MSE segments are discovered promptly. Never advertise a value below the
        // largest segment duration rounded up to a whole second.
        let observedMaxDuration = current.map(\.duration).max() ?? 1
        let requiredTargetDuration = max(1, Int(ceil(observedMaxDuration)))
        let targetDuration = max(fixedTargetDuration ?? 1, requiredTargetDuration)
        let totalDuration = current.reduce(0) { $0 + $1.duration }
        if !finished {
            // Buffer readiness is independent of TARGETDURATION. Requiring
            // targetDuration * 3 here would accidentally require 90s of media.
            guard current.count >= 6, totalDuration >= 6.0 else { return nil }
        }
        if fixedTargetDuration != targetDuration {
            fixedTargetDuration = targetDuration
            AirPlayDiagnostics.shared.record(event: "cast.mse_relay_target_duration", fields: [
                "targetDuration": String(targetDuration),
                "maxSegmentDuration": String(format: "%.3f", observedMaxDuration),
                "segmentsInWindow": String(current.count),
                "windowDuration": String(format: "%.3f", totalDuration)
            ])
        }
        var playlist = [
            "#EXTM3U",
            "#EXT-X-VERSION:7",
            "#EXT-X-DISCONTINUITY-SEQUENCE:\(windowDiscontinuitySequence)",
            "#EXT-X-TARGETDURATION:\(targetDuration)",
            "#EXT-X-MEDIA-SEQUENCE:\(first.sequence)"
        ]
        // A discontinuity before the first listed segment has no preceding
        // segment in this playlist. Represent it in DISCONTINUITY-SEQUENCE instead
        // of emitting a leading EXT-X-DISCONTINUITY, which can confuse a freshly
        // reloaded AVPlayerItem after an MSE source-generation handoff.
        playlist.append("#EXT-X-MAP:URI=\"\(first.initializationName)\"")
        var files: [String: URL] = [first.initializationName: firstMapURL]
        var currentMapName = first.initializationName
        for (index, segment) in current.enumerated() {
            if index > 0 {
                if segment.discontinuityBefore { playlist.append("#EXT-X-DISCONTINUITY") }
                if segment.initializationName != currentMapName {
                    if !segment.discontinuityBefore { playlist.append("#EXT-X-DISCONTINUITY") }
                    guard let mapURL = initializationFiles[segment.initializationName] else { return nil }
                    playlist.append("#EXT-X-MAP:URI=\"\(segment.initializationName)\"")
                    files[segment.initializationName] = mapURL
                    currentMapName = segment.initializationName
                }
            }
            playlist.append(String(format: "#EXTINF:%.3f,", locale: Locale(identifier: "en_US_POSIX"), segment.duration))
            playlist.append(segment.fileName)
            files[segment.fileName] = segment.fileURL
        }
        if finished { playlist.append("#EXT-X-ENDLIST") }
        let videoPlaylistText = playlist.joined(separator: "\n") + "\n"
        let segmentSignature = current.map {
            "\($0.sequence):\($0.bytes):\($0.initializationName):\($0.discontinuityBefore):\($0.startTime):\($0.duration)"
        }.joined(separator: ",")
        let trackSignature = subtitleTracks.keys.sorted().map {
            "\($0):\(subtitleRevisions[$0] ?? 0)"
        }.joined(separator: ",")
        let signature = (finished ? "end|" : "live|") +
            "discontinuity|\(windowDiscontinuitySequence)|target|\(fixedTargetDuration ?? 0)|" +
            segmentSignature +
            "|codecs|" + sourceCodecs.sorted().joined(separator: ",") +
            "|subs|" + trackSignature
        if deduplicate && signature == lastSnapshotSignature { return nil }
        if lastPublishedInitializationName != first.initializationName {
            lastPublishedInitializationName = first.initializationName
            AirPlayDiagnostics.shared.record(event: "cast.mse_relay_playlist_generation", fields: [
                "initialization": first.initializationName,
                "firstSequence": String(first.sequence),
                "lastSequence": String(current.last?.sequence ?? first.sequence),
                "startTime": String(format: "%.3f", first.startTime),
                "endTime": String(format: "%.3f", (current.last?.startTime ?? first.startTime) + (current.last?.duration ?? first.duration)),
                "segments": String(current.count),
                "discontinuitySequence": String(windowDiscontinuitySequence),
                "firstSegmentDiscontinuity": String(first.discontinuityBefore),
                "subtitleTracks": String(subtitleTracks.count)
            ])
        }

        var masterPlaylistText: String?
        var localPlaylists: [String: String] = [:]
        if !subtitleTracks.isEmpty {
            localPlaylists["video.m3u8"] = videoPlaylistText
            let orderedTracks = subtitleTracks.values.sorted { lhs, rhs in
                if lhs.isDefault != rhs.isDefault { return lhs.isDefault }
                let lhsVietnamese = lhs.language.lowercased().hasPrefix("vi")
                let rhsVietnamese = rhs.language.lowercased().hasPrefix("vi")
                if lhsVietnamese != rhsVietnamese { return lhsVietnamese }
                return lhs.label.localizedCaseInsensitiveCompare(rhs.label) == .orderedAscending
            }
            // Only advertise an explicit website-selected/default track as
            // the default rendition. Do not silently turn an unselected website
            // subtitle into the TV's default subtitle just because it is the only track.
            let preferredDefault = orderedTracks.first(where: { $0.isDefault })?.id
            var master = ["#EXTM3U", "#EXT-X-VERSION:7"]
            var addedTrackCount = 0
            var activeSubtitleFileNames = Set<String>()
            for track in orderedTracks {
                let safeID = Self.safeSubtitleID(track.id)
                let playlistName = "subtitle-\(safeID).m3u8"
                var subtitleLines = [
                    "#EXTM3U",
                    "#EXT-X-VERSION:3",
                    "#EXT-X-DISCONTINUITY-SEQUENCE:\(windowDiscontinuitySequence)",
                    "#EXT-X-TARGETDURATION:\(targetDuration)",
                    "#EXT-X-MEDIA-SEQUENCE:\(first.sequence)"
                ]
                // Match the video playlist's first-segment discontinuity exactly.
                // The leading discontinuity is already represented by
                // windowDiscontinuitySequence; repeating the tag here would make
                // this subtitle rendition one discontinuity ahead of the video.
                for (index, segment) in current.enumerated() {
                    if index > 0 && segment.discontinuityBefore {
                        subtitleLines.append("#EXT-X-DISCONTINUITY")
                    }
                    let vttName = "subtitle-\(safeID)-\(segment.sequence).vtt"
                    let vttURL = directory.appendingPathComponent(vttName)
                    activeSubtitleFileNames.insert(vttName)
                    let fileSignature = "\(subtitleRevisions[track.id] ?? 0)|\(segment.startTime)|\(segment.duration)"
                    if subtitleFileSignatures[vttName] != fileSignature ||
                       !FileManager.default.fileExists(atPath: vttURL.path) {
                        do {
                            let vtt = Self.webVTT(track: track, segment: segment)
                            try Data(vtt.utf8).write(to: vttURL, options: .atomic)
                            subtitleFileSignatures[vttName] = fileSignature

                            if subtitleSegmentDiagnosticsCount < 64 {
                                subtitleSegmentDiagnosticsCount += 1
                                let cueMatches = track.cues.filter {
                                    $0.endTime > segment.startTime &&
                                    $0.startTime < segment.startTime + segment.duration
                                }.count
                                let cueMin = track.cues.first?.startTime ?? 0
                                let cueMax = track.cues.map(\.endTime).max() ?? 0
                                AirPlayDiagnostics.shared.record(event: "cast.subtitle_segment_timeline", fields: [
                                    "track": safeID,
                                    "sequence": String(segment.sequence),
                                    "segmentStart": String(format: "%.3f", segment.startTime),
                                    "segmentEnd": String(format: "%.3f", segment.startTime + segment.duration),
                                    "cueMinStart": String(format: "%.3f", cueMin),
                                    "cueMaxEnd": String(format: "%.3f", cueMax),
                                    "cueMatches": String(cueMatches),
                                    "vttBytes": String(vtt.utf8.count),
                                    "initialization": segment.initializationName
                                ])
                            }
                        } catch {
                            continue
                        }
                    }
                    files[vttName] = vttURL
                    subtitleLines.append(String(format: "#EXTINF:%.3f,", locale: Locale(identifier: "en_US_POSIX"), segment.duration))
                    subtitleLines.append(vttName)
                }
                guard subtitleLines.contains(where: { $0.hasSuffix(".vtt") }) else { continue }
                if finished { subtitleLines.append("#EXT-X-ENDLIST") }
                localPlaylists[playlistName] = subtitleLines.joined(separator: "\n") + "\n"
                var attributes = [
                    "TYPE=SUBTITLES",
                    "GROUP-ID=\"floatweb-subs\"",
                    "NAME=\"\(Self.hlsAttribute(track.label))\"",
                    "LANGUAGE=\"\(Self.hlsAttribute(track.language.isEmpty ? "und" : track.language))\"",
                    "AUTOSELECT=\(track.id == preferredDefault ? "YES" : "NO")",
                    "DEFAULT=\(track.id == preferredDefault ? "YES" : "NO")",
                    "URI=\"\(playlistName)\""
                ]
                master.append("#EXT-X-MEDIA:" + attributes.joined(separator: ","))
                addedTrackCount += 1
            }
            // A TV may request WebVTT from a playlist snapshot that predates the
            // current 24-segment window. Keep those files until their matching video
            // segment ages out of the larger retained segment window.
            let retainedSubtitleIDs = Set(subtitleTracks.keys.map(Self.safeSubtitleID))
            let oldestRetainedSequence = segments.first?.sequence ?? first.sequence
            for staleName in Array(subtitleFileSignatures.keys) where !activeSubtitleFileNames.contains(staleName) {
                let parts = staleName.split(separator: "-")
                let trackID = parts.count >= 3 ? String(parts[1]) : ""
                let sequenceText = parts.last.map {
                    String($0).replacingOccurrences(of: ".vtt", with: "")
                } ?? ""
                let sequence = Int(sequenceText)
                let shouldRetain = retainedSubtitleIDs.contains(trackID) &&
                    (sequence.map { $0 >= oldestRetainedSequence } ?? false)
                if !shouldRetain {
                    try? FileManager.default.removeItem(at: directory.appendingPathComponent(staleName))
                    subtitleFileSignatures[staleName] = nil
                }
            }
            if addedTrackCount > 0 {
                let peakRate = current.map {
                    Int((Double($0.bytes) * 8 / max($0.duration, 0.001)).rounded(.up))
                }.max() ?? 6_000_000
                let averageRate = Int((
                    Double(current.reduce(0) { $0 + $1.bytes }) * 8 /
                    max(totalDuration, 0.001)
                ).rounded(.up))
                // The captured fragments are variable bitrate; add generous headroom
                // so CoreMedia does not reject a valid high-bitrate segment as exceeding
                // the variant declaration.
                let bandwidth = max(peakRate * 2, averageRate + max(1_000_000, averageRate / 2))
                let averageBandwidth = min(bandwidth, averageRate + max(500_000, averageRate / 3))
                var codecs: [String] = []
                for codec in sourceCodecs where !codecs.contains(codec) {
                    codecs.append(codec)
                }
                var variantAttributes = [
                    "BANDWIDTH=\(bandwidth)",
                    "AVERAGE-BANDWIDTH=\(averageBandwidth)",
                    "CODECS=\"\(codecs.joined(separator: ","))\""
                ]
                if let resolution = videoResolution {
                    variantAttributes.append("RESOLUTION=\(resolution)")
                }
                if let frameRate = videoFrameRate {
                    variantAttributes.append(String(
                        format: "FRAME-RATE=%.3f",
                        locale: Locale(identifier: "en_US_POSIX"),
                        frameRate
                    ))
                }
                variantAttributes.append("SUBTITLES=\"floatweb-subs\"")
                master.append("#EXT-X-STREAM-INF:" + variantAttributes.joined(separator: ","))
                master.append("video.m3u8")
                masterPlaylistText = master.joined(separator: "\n") + "\n"
            } else {
                localPlaylists.removeAll()
            }
        }

        if deduplicate { lastSnapshotSignature = signature }
        return MSELocalHLSContent(
            playlistText: videoPlaylistText,
            files: files,
            masterPlaylistText: masterPlaylistText,
            localPlaylists: localPlaylists
        )
    }

    private static func safeSubtitleID(_ value: String) -> String {
        // Never place signed subtitle URLs or query tokens in the TV-visible HLS playlist.
        var hash: UInt64 = 14_695_981_039_346_656_037
        for byte in value.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 1_099_511_628_211
        }
        return String(hash, radix: 16)
    }

    private static func hlsAttribute(_ value: String) -> String {
        value.replacingOccurrences(of: "\"", with: "")
            .replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: ",", with: " ")
            .trimmingCharacters(in: .whitespaces)
    }

    private static func webVTT(track: WebsiteSubtitleTrack, segment: Segment) -> String {
        let start = segment.startTime
        let end = start + segment.duration
        let ticks = UInt64(max(0, start * 90_000).rounded()) % 8_589_934_592
        var lines = [
            "WEBVTT",
            "X-TIMESTAMP-MAP=LOCAL:00:00:00.000,MPEGTS:\(ticks)",
            ""
        ]
        for cue in track.cues where cue.endTime > start && cue.startTime < end {
            let localStart = max(0, cue.startTime - start)
            let localEnd = min(segment.duration, cue.endTime - start)
            guard localEnd > localStart else { continue }
            lines.append("\(timestampString(localStart)) --> \(timestampString(localEnd))")
            lines.append(contentsOf: cue.text.components(separatedBy: "\n"))
            lines.append("")
        }
        return lines.joined(separator: "\n")
    }

    private static func timestampString(_ seconds: Double) -> String {
        let milliseconds = max(0, Int((seconds * 1000).rounded()))
        let hours = milliseconds / 3_600_000
        let minutes = (milliseconds % 3_600_000) / 60_000
        let wholeSeconds = (milliseconds % 60_000) / 1000
        let remainder = milliseconds % 1000
        return String(format: "%02d:%02d:%02d.%03d", hours, minutes, wholeSeconds, remainder)
    }
    private func publishSnapshot() {
        guard let snapshot = makeSnapshot(deduplicate: true) else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.rejected else { return }
            self.onUpdate?(snapshot)
        }
    }

    private func reject(_ reason: String) {
        guard !rejected else { return }
        rejected = true
        failureReason = reason
        AirPlayDiagnostics.shared.record(event: "cast.mse_relay_rejected", fields: [
            "reason": reason
        ])
        onUpdate = nil
        let callback = onReject
        DispatchQueue.main.async { callback?(reason) }
    }

    private struct BMFFBox {
        let type: String
        let offset: Int
        let size: Int
        let headerSize: Int
        var payloadOffset: Int { offset + headerSize }
        var end: Int { offset + size }
    }

    private static func readUInt32(_ data: Data, at offset: Int) -> UInt32? {
        guard offset >= 0, offset + 4 <= data.count else { return nil }
        return (UInt32(data[offset]) << 24) |
            (UInt32(data[offset + 1]) << 16) |
            (UInt32(data[offset + 2]) << 8) |
            UInt32(data[offset + 3])
    }

    private static func readUInt64(_ data: Data, at offset: Int) -> UInt64? {
        guard let high = readUInt32(data, at: offset),
              let low = readUInt32(data, at: offset + 4) else { return nil }
        return (UInt64(high) << 32) | UInt64(low)
    }

    private static func boxes(in data: Data, range: Range<Int>) -> [BMFFBox] {
        guard range.lowerBound >= 0, range.upperBound <= data.count,
              range.lowerBound <= range.upperBound else { return [] }
        var result: [BMFFBox] = []
        var offset = range.lowerBound
        while offset + 8 <= range.upperBound {
            guard let shortSize = readUInt32(data, at: offset) else { break }
            let type = String(decoding: data[(offset + 4)..<(offset + 8)], as: UTF8.self)
            var headerSize = 8
            var boxSize: UInt64
            if shortSize == 1 {
                guard let extended = readUInt64(data, at: offset + 8) else { break }
                headerSize = 16
                boxSize = extended
            } else if shortSize == 0 {
                boxSize = UInt64(range.upperBound - offset)
            } else {
                boxSize = UInt64(shortSize)
            }
            guard boxSize >= UInt64(headerSize),
                  boxSize <= UInt64(Int.max),
                  offset + Int(boxSize) <= range.upperBound else { break }
            let size = Int(boxSize)
            result.append(BMFFBox(type: type, offset: offset, size: size, headerSize: headerSize))
            offset += size
        }
        return result
    }

    private static func childBoxes(_ box: BMFFBox, in data: Data) -> [BMFFBox] {
        boxes(in: data, range: box.payloadOffset..<box.end)
    }

    private static func initializationLayout(_ data: Data) -> [String: String] {
        let top = boxes(in: data, range: 0..<data.count)
        guard let moov = top.first(where: { $0.type == "moov" }) else {
            return ["topBoxes": top.map(\.type).joined(separator: ","), "moov": "missing"]
        }
        let tracks = childBoxes(moov, in: data).filter { $0.type == "trak" }
        var descriptions: [String] = []
        for track in tracks {
            let trackChildren = childBoxes(track, in: data)
            let tkhd = trackChildren.first { $0.type == "tkhd" }
            let mdia = trackChildren.first { $0.type == "mdia" }
            var trackID = "unknown"
            if let tkhd {
                let version = data[tkhd.payloadOffset]
                let idOffset = tkhd.payloadOffset + (version == 1 ? 20 : 12)
                trackID = readUInt32(data, at: idOffset).map(String.init) ?? "unknown"
            }
            var handler = "unknown"
            var sampleEntries: [String] = []
            if let mdia {
                let mediaChildren = childBoxes(mdia, in: data)
                if let hdlr = mediaChildren.first(where: { $0.type == "hdlr" }) {
                    let offset = hdlr.payloadOffset + 8
                    if offset + 4 <= data.count {
                        handler = String(decoding: data[offset..<(offset + 4)], as: UTF8.self)
                    }
                }
                if let minf = mediaChildren.first(where: { $0.type == "minf" }) {
                    if let stbl = childBoxes(minf, in: data).first(where: { $0.type == "stbl" }),
                       let stsd = childBoxes(stbl, in: data).first(where: { $0.type == "stsd" }) {
                        let entriesStart = stsd.payloadOffset + 8
                        if entriesStart < stsd.end {
                            sampleEntries = boxes(in: data, range: entriesStart..<stsd.end).map(\.type)
                        }
                    }
                }
            }
            descriptions.append("id=\(trackID):handler=\(handler):entries=\(sampleEntries.joined(separator: "+"))")
        }
        let trex = top.first(where: { $0.type == "moov" })
            .flatMap { childBoxes($0, in: data).first(where: { $0.type == "mvex" }) }
            .map { childBoxes($0, in: data).filter { $0.type == "trex" } } ?? []
        let trexIDs = trex.compactMap { readUInt32(data, at: $0.payloadOffset + 4) }.map(String.init)
        return [
            "topBoxes": top.map(\.type).joined(separator: ","),
            "trackCount": String(tracks.count),
            "tracks": descriptions.joined(separator: "|"),
            "trexTrackIDs": trexIDs.joined(separator: ",")
        ]
    }

    private struct VideoTrackMetadata {
        let trackID: UInt32
        let defaultSampleFlags: UInt32?
        let defaultSampleSize: UInt32?
        let nalLengthSize: Int?
        let width: Int?
        let height: Int?
    }

    private struct VideoSampleAccess {
        let flags: UInt32?
        let source: String

        var isSync: Bool? {
            guard let flags else { return nil }
            return (flags & 0x0001_0000) == 0
        }
    }

    private static func videoTrackMetadata(_ data: Data) -> VideoTrackMetadata? {
        let top = boxes(in: data, range: 0..<data.count)
        guard let moov = top.first(where: { $0.type == "moov" }) else { return nil }
        let moovChildren = childBoxes(moov, in: data)
        var videoID: UInt32?

        for track in moovChildren where track.type == "trak" {
            let children = childBoxes(track, in: data)
            guard let tkhd = children.first(where: { $0.type == "tkhd" }),
                  let mdia = children.first(where: { $0.type == "mdia" }),
                  let hdlr = childBoxes(mdia, in: data).first(where: { $0.type == "hdlr" }) else {
                continue
            }
            let handlerOffset = hdlr.payloadOffset + 8
            guard handlerOffset + 4 <= hdlr.end,
                  String(decoding: data[handlerOffset..<(handlerOffset + 4)], as: UTF8.self) == "vide",
                  tkhd.payloadOffset < tkhd.end else {
                continue
            }
            let version = data[tkhd.payloadOffset]
            let idOffset = tkhd.payloadOffset + (version == 1 ? 20 : 12)
            videoID = readUInt32(data, at: idOffset)
            break
        }

        guard let videoID else { return nil }
        let mvex = moovChildren.first(where: { $0.type == "mvex" })
        let trexBoxes = mvex.map { childBoxes($0, in: data).filter { $0.type == "trex" } } ?? []
        let matchingTrex = trexBoxes.first {
            readUInt32(data, at: $0.payloadOffset + 4) == videoID
        }
        let defaultFlags = matchingTrex.flatMap {
            readUInt32(data, at: $0.payloadOffset + 20)
        }
        let defaultSize = matchingTrex.flatMap {
            readUInt32(data, at: $0.payloadOffset + 16)
        }
        let matchingTrack = moovChildren.first { track in
            guard track.type == "trak",
                  let tkhd = childBoxes(track, in: data).first(where: { $0.type == "tkhd" }) else {
                return false
            }
            let version = data[tkhd.payloadOffset]
            let idOffset = tkhd.payloadOffset + (version == 1 ? 20 : 12)
            return readUInt32(data, at: idOffset) == videoID
        }
        let dimensions: (Int?, Int?) = {
            guard let track = matchingTrack,
                  let tkhd = childBoxes(track, in: data).first(where: { $0.type == "tkhd" }) else {
                return (nil, nil)
            }
            let version = data[tkhd.payloadOffset]
            let widthOffset = tkhd.payloadOffset + (version == 1 ? 88 : 76)
            guard widthOffset + 8 <= tkhd.end,
                  let rawWidth = readUInt32(data, at: widthOffset),
                  let rawHeight = readUInt32(data, at: widthOffset + 4) else {
                return (nil, nil)
            }
            return (Int(rawWidth >> 16), Int(rawHeight >> 16))
        }()
        let videoSampleEntry: BMFFBox? = matchingTrack.flatMap { track in
            guard let mdia = childBoxes(track, in: data).first(where: { $0.type == "mdia" }),
                  let minf = childBoxes(mdia, in: data).first(where: { $0.type == "minf" }),
                  let stbl = childBoxes(minf, in: data).first(where: { $0.type == "stbl" }),
                  let stsd = childBoxes(stbl, in: data).first(where: { $0.type == "stsd" }) else {
                return nil
            }
            let entriesStart = stsd.payloadOffset + 8
            guard entriesStart < stsd.end else { return nil }
            return boxes(in: data, range: entriesStart..<stsd.end).first {
                $0.type == "avc1" || $0.type == "avc3"
            }
        }
        let nalLengthSize: Int? = videoSampleEntry.flatMap { entry in
            // VisualSampleEntry has 78 fixed bytes before its child boxes.
            let childStart = entry.payloadOffset + 78
            guard childStart <= entry.end,
                  let avcC = boxes(in: data, range: childStart..<entry.end)
                    .first(where: { $0.type == "avcC" }),
                  avcC.payloadOffset + 5 <= avcC.end else {
                return nil
            }
            return Int(data[avcC.payloadOffset + 4] & 0x03) + 1
        }
        return VideoTrackMetadata(
            trackID: videoID,
            defaultSampleFlags: defaultFlags,
            defaultSampleSize: defaultSize,
            nalLengthSize: nalLengthSize,
            width: dimensions.0,
            height: dimensions.1
        )
    }

    private struct H264SampleAccessPoint {
        let isIDR: Bool?
        let nalTypes: [UInt8]
        let reason: String
    }

    /// Verify the first video sample's actual AVC NAL units. MP4 sample flags can
    /// incorrectly label an inter-predicted sample as a random-access point.
    private static func firstH264SampleAccessPoint(
        in data: Data,
        videoTrackID: UInt32?,
        nalLengthSize: Int?,
        defaultSampleSize: UInt32?
    ) -> H264SampleAccessPoint {
        guard let videoTrackID else {
            return H264SampleAccessPoint(isIDR: nil, nalTypes: [], reason: "video_track_unknown")
        }
        guard let nalLengthSize, (1...4).contains(nalLengthSize) else {
            return H264SampleAccessPoint(isIDR: nil, nalTypes: [], reason: "avcc_nal_length_unavailable")
        }

        let top = boxes(in: data, range: 0..<data.count)
        for moof in top where moof.type == "moof" {
            for traf in childBoxes(moof, in: data) where traf.type == "traf" {
                let children = childBoxes(traf, in: data)
                guard let tfhd = children.first(where: { $0.type == "tfhd" }),
                      readUInt32(data, at: tfhd.payloadOffset + 4) == videoTrackID else {
                    continue
                }
                let tfhdFlags = readUInt24(data, at: tfhd.payloadOffset + 1) ?? 0
                var tfhdCursor = tfhd.payloadOffset + 8
                var baseDataOffset = moof.offset
                var sampleSize = defaultSampleSize

                if (tfhdFlags & 0x000001) != 0 {
                    guard let rawBase = readUInt64(data, at: tfhdCursor),
                          rawBase <= UInt64(Int.max) else {
                        return H264SampleAccessPoint(isIDR: nil, nalTypes: [], reason: "tfhd_base_offset_invalid")
                    }
                    baseDataOffset = Int(rawBase)
                    tfhdCursor += 8
                }
                if (tfhdFlags & 0x000002) != 0 { tfhdCursor += 4 }
                if (tfhdFlags & 0x000008) != 0 { tfhdCursor += 4 }
                if (tfhdFlags & 0x000010) != 0 {
                    sampleSize = readUInt32(data, at: tfhdCursor)
                    tfhdCursor += 4
                }
                if (tfhdFlags & 0x000020) != 0 { tfhdCursor += 4 }

                guard let trun = children.first(where: { $0.type == "trun" }),
                      let sampleCount = readUInt32(data, at: trun.payloadOffset + 4),
                      sampleCount > 0 else {
                    return H264SampleAccessPoint(isIDR: nil, nalTypes: [], reason: "video_trun_missing")
                }
                let trunFlags = readUInt24(data, at: trun.payloadOffset + 1) ?? 0
                var trunCursor = trun.payloadOffset + 8
                var sampleStart: Int?
                if (trunFlags & 0x000001) != 0 {
                    guard let rawOffset = readUInt32(data, at: trunCursor) else {
                        return H264SampleAccessPoint(isIDR: nil, nalTypes: [], reason: "trun_data_offset_invalid")
                    }
                    let relativeOffset = Int(Int32(bitPattern: rawOffset))
                    let (absoluteOffset, overflow) = baseDataOffset.addingReportingOverflow(relativeOffset)
                    guard !overflow else {
                        return H264SampleAccessPoint(isIDR: nil, nalTypes: [], reason: "trun_data_offset_overflow")
                    }
                    sampleStart = absoluteOffset
                    trunCursor += 4
                }
                if (trunFlags & 0x000004) != 0 { trunCursor += 4 }
                if (trunFlags & 0x000100) != 0 { trunCursor += 4 }
                if (trunFlags & 0x000200) != 0 {
                    sampleSize = readUInt32(data, at: trunCursor)
                }

                guard let sizeValue = sampleSize,
                      sizeValue > 0,
                      sizeValue <= UInt32(data.count),
                      let firstSampleOffset = sampleStart ?? top.first(where: { $0.type == "mdat" })?.payloadOffset else {
                    return H264SampleAccessPoint(isIDR: nil, nalTypes: [], reason: "first_video_sample_bounds_unavailable")
                }
                let size = Int(sizeValue)
                let (sampleEnd, overflow) = firstSampleOffset.addingReportingOverflow(size)
                guard !overflow,
                      top.contains(where: {
                          $0.type == "mdat" &&
                          firstSampleOffset >= $0.payloadOffset &&
                          sampleEnd <= $0.end
                      }) else {
                    return H264SampleAccessPoint(isIDR: nil, nalTypes: [], reason: "first_video_sample_outside_mdat")
                }

                var cursor = firstSampleOffset
                var nalTypes: [UInt8] = []
                while cursor < sampleEnd {
                    guard cursor + nalLengthSize <= sampleEnd else {
                        return H264SampleAccessPoint(isIDR: nil, nalTypes: nalTypes, reason: "nal_length_truncated")
                    }
                    var nalSize = 0
                    for _ in 0..<nalLengthSize {
                        nalSize = (nalSize << 8) | Int(data[cursor])
                        cursor += 1
                    }
                    guard nalSize > 0, nalSize <= sampleEnd - cursor else {
                        return H264SampleAccessPoint(isIDR: nil, nalTypes: nalTypes, reason: "nal_payload_invalid")
                    }
                    let nalType = data[cursor] & 0x1F
                    nalTypes.append(nalType)
                    if nalType == 5 {
                        return H264SampleAccessPoint(isIDR: true, nalTypes: nalTypes, reason: "idr_nal_type_5")
                    }
                    cursor += nalSize
                }
                return H264SampleAccessPoint(
                    isIDR: false,
                    nalTypes: nalTypes,
                    reason: "first_sample_has_no_idr"
                )
            }
        }
        return H264SampleAccessPoint(isIDR: nil, nalTypes: [], reason: "video_traf_not_found")
    }

    private static func videoSampleCount(in data: Data, videoTrackID: UInt32?) -> UInt32? {
        guard let videoTrackID else { return nil }
        var total: UInt64 = 0
        for moof in boxes(in: data, range: 0..<data.count) where moof.type == "moof" {
            for traf in childBoxes(moof, in: data) where traf.type == "traf" {
                let children = childBoxes(traf, in: data)
                guard let tfhd = children.first(where: { $0.type == "tfhd" }),
                      readUInt32(data, at: tfhd.payloadOffset + 4) == videoTrackID else {
                    continue
                }
                for trun in children where trun.type == "trun" {
                    guard trun.payloadOffset + 8 <= trun.end,
                          let count = readUInt32(data, at: trun.payloadOffset + 4) else {
                        continue
                    }
                    total += UInt64(count)
                }
            }
        }
        guard total > 0, total <= UInt64(UInt32.max) else { return nil }
        return UInt32(total)
    }

    private static func readUInt24(_ data: Data, at offset: Int) -> UInt32? {
        guard offset >= 0, offset + 3 <= data.count else { return nil }
        return (UInt32(data[offset]) << 16) |
            (UInt32(data[offset + 1]) << 8) |
            UInt32(data[offset + 2])
    }

    private static func firstVideoSampleAccess(
        in data: Data,
        videoTrackID: UInt32?,
        trexDefaultFlags: UInt32?
    ) -> VideoSampleAccess {
        guard let videoTrackID else {
            return VideoSampleAccess(flags: nil, source: "video_track_unknown")
        }

        let top = boxes(in: data, range: 0..<data.count)
        for moof in top where moof.type == "moof" {
            for traf in childBoxes(moof, in: data) where traf.type == "traf" {
                let children = childBoxes(traf, in: data)
                guard let tfhd = children.first(where: { $0.type == "tfhd" }),
                      readUInt32(data, at: tfhd.payloadOffset + 4) == videoTrackID else {
                    continue
                }

                let tfhdFlags = readUInt24(data, at: tfhd.payloadOffset + 1) ?? 0
                var tfhdCursor = tfhd.payloadOffset + 8
                if (tfhdFlags & 0x000001) != 0 { tfhdCursor += 8 } // base_data_offset
                if (tfhdFlags & 0x000002) != 0 { tfhdCursor += 4 } // sample_description_index
                if (tfhdFlags & 0x000008) != 0 { tfhdCursor += 4 } // default_sample_duration
                if (tfhdFlags & 0x000010) != 0 { tfhdCursor += 4 } // default_sample_size
                let tfhdDefaultFlags = (tfhdFlags & 0x000020) != 0
                    ? readUInt32(data, at: tfhdCursor) : nil
                let defaultFlags = tfhdDefaultFlags ?? trexDefaultFlags
                let defaultSource = tfhdDefaultFlags != nil ? "tfhd_default" :
                    (trexDefaultFlags != nil ? "trex_default" : "unknown")

                guard let trun = children.first(where: { $0.type == "trun" }),
                      let sampleCount = readUInt32(data, at: trun.payloadOffset + 4),
                      sampleCount > 0 else {
                    return VideoSampleAccess(flags: defaultFlags, source: defaultSource)
                }

                let trunFlags = readUInt24(data, at: trun.payloadOffset + 1) ?? 0
                var trunCursor = trun.payloadOffset + 8
                if (trunFlags & 0x000001) != 0 { trunCursor += 4 } // data_offset
                if (trunFlags & 0x000004) != 0 {
                    return VideoSampleAccess(
                        flags: readUInt32(data, at: trunCursor),
                        source: "trun_first_sample_flags"
                    )
                }
                if (trunFlags & 0x000400) != 0 {
                    if (trunFlags & 0x000100) != 0 { trunCursor += 4 }
                    if (trunFlags & 0x000200) != 0 { trunCursor += 4 }
                    return VideoSampleAccess(
                        flags: readUInt32(data, at: trunCursor),
                        source: "trun_sample_flags"
                    )
                }
                return VideoSampleAccess(flags: defaultFlags, source: defaultSource)
            }
        }
        return VideoSampleAccess(flags: nil, source: "video_traf_not_found")
    }

    private static func fragmentLayout(
        _ data: Data,
        sequence: Int,
        videoTrackID: UInt32?,
        trexDefaultFlags: UInt32?,
        nalLengthSize: Int?,
        defaultSampleSize: UInt32?
    ) -> [String: String] {
        let top = boxes(in: data, range: 0..<data.count)
        let moofs = top.filter { $0.type == "moof" }
        let mdatBytes = top.filter { $0.type == "mdat" }.reduce(0) { $0 + $1.size }
        let access = firstVideoSampleAccess(
            in: data,
            videoTrackID: videoTrackID,
            trexDefaultFlags: trexDefaultFlags
        )
        let h264Access = firstH264SampleAccessPoint(
            in: data,
            videoTrackID: videoTrackID,
            nalLengthSize: nalLengthSize,
            defaultSampleSize: defaultSampleSize
        )
        var trafDescriptions: [String] = []
        var missingTFDT = false
        for moof in moofs {
            let moofChildren = childBoxes(moof, in: data)
            for traf in moofChildren where traf.type == "traf" {
                let children = childBoxes(traf, in: data)
                let tfhd = children.first { $0.type == "tfhd" }
                let tfdt = children.first { $0.type == "tfdt" }
                let truns = children.filter { $0.type == "trun" }
                let trackID = tfhd.flatMap {
                    readUInt32(data, at: $0.payloadOffset + 4)
                }.map(String.init) ?? "unknown"
                var decodeTime = "missing"
                if let tfdt {
                    let version = data[tfdt.payloadOffset]
                    if version == 1 {
                        decodeTime = readUInt64(data, at: tfdt.payloadOffset + 4).map(String.init) ?? "invalid"
                    } else {
                        decodeTime = readUInt32(data, at: tfdt.payloadOffset + 4).map(String.init) ?? "invalid"
                    }
                } else {
                    missingTFDT = true
                }
                let sampleCounts = truns.compactMap {
                    readUInt32(data, at: $0.payloadOffset + 4)
                }.map(String.init)
                trafDescriptions.append("track=\(trackID):tfdt=\(decodeTime):trunSamples=\(sampleCounts.joined(separator: "+"))")
            }
        }
        return [
            "sequence": String(sequence),
            "topBoxes": top.map(\.type).joined(separator: ","),
            "moofCount": String(moofs.count),
            "trafCount": String(trafDescriptions.count),
            "trafs": trafDescriptions.joined(separator: "|"),
            "mdatBytes": String(mdatBytes),
            "videoFirstSampleFlags": access.flags.map { String($0) } ?? "unknown",
            "videoFirstSampleFlagsSource": access.source,
            "videoFirstSampleSync": access.isSync.map { String($0) } ?? "unknown",
            "videoFirstSampleH264IDR": h264Access.isIDR.map { String($0) } ?? "unknown",
            "videoFirstSampleNALTypes": h264Access.nalTypes.prefix(12).map { String($0) }.joined(separator: ","),
            "videoFirstSampleH264Check": h264Access.reason,
            "missingTFDT": String(missingTFDT)
        ]
    }

    private static func containsBox(_ type: String, in data: Data) -> Bool {
        guard type.utf8.count == 4, data.count >= 8 else { return false }
        let needle = Array(type.utf8)
        let bytes = [UInt8](data)
        guard bytes.count >= 8 else { return false }
        for index in 4...(bytes.count - 4) {
            if bytes[index] == needle[0],
               bytes[index + 1] == needle[1],
               bytes[index + 2] == needle[2],
               bytes[index + 3] == needle[3] {
                return true
            }
        }
        return false
    }

    /// Detect encryption only from actual ISO-BMFF box boundaries. Never scan mdat payload
    /// bytes: compressed H.264/AAC samples can coincidentally contain strings like "senc".
    private static func protectedInitializationMarker(in data: Data) -> String? {
        let top = boxes(in: data, range: 0..<data.count)
        if top.contains(where: { $0.type == "pssh" }) { return "pssh" }
        guard let moov = top.first(where: { $0.type == "moov" }) else { return nil }
        let moovChildren = childBoxes(moov, in: data)
        if moovChildren.contains(where: { $0.type == "pssh" }) { return "pssh" }

        for trak in moovChildren where trak.type == "trak" {
            guard let mdia = childBoxes(trak, in: data).first(where: { $0.type == "mdia" }),
                  let minf = childBoxes(mdia, in: data).first(where: { $0.type == "minf" }),
                  let stbl = childBoxes(minf, in: data).first(where: { $0.type == "stbl" }),
                  let stsd = childBoxes(stbl, in: data).first(where: { $0.type == "stsd" }) else {
                continue
            }
            let entriesStart = stsd.payloadOffset + 8
            guard entriesStart < stsd.end else { continue }
            for entry in boxes(in: data, range: entriesStart..<stsd.end) {
                if entry.type == "encv" || entry.type == "enca" || entry.type == "pssh" {
                    return entry.type
                }
            }
        }
        return nil
    }

    private static func protectedFragmentMarker(in data: Data) -> String? {
        let top = boxes(in: data, range: 0..<data.count)
        if top.contains(where: { $0.type == "pssh" }) { return "pssh" }
        for moof in top where moof.type == "moof" {
            for traf in childBoxes(moof, in: data) where traf.type == "traf" {
                for child in childBoxes(traf, in: data) {
                    switch child.type {
                    case "senc", "saiz", "saio", "sinf", "schm", "tenc", "encv", "enca", "pssh":
                        return child.type
                    case "sgpd", "sbgp":
                        let groupingTypeOffset = child.payloadOffset + 4
                        if groupingTypeOffset + 4 <= child.end,
                           String(decoding: data[groupingTypeOffset..<(groupingTypeOffset + 4)],
                                  as: UTF8.self) == "seig" {
                            return "\(child.type)_seig"
                        }
                    default:
                        break
                    }
                }
            }
        }
        return nil
    }
}
