import Foundation

public struct NativeCastIdentity: Equatable {
    public let session: String
    public let testRunID: String
    public let castSessionID: String

    public init(session: String, testRunID: String, castSessionID: String) {
        self.session = session
        self.testRunID = testRunID
        self.castSessionID = castSessionID
    }
}

public enum NativeCastSourceKind: String {
    case mp4Direct = "mp4_direct"
    case hlsDirect = "hls_direct"
    case mseBlobBlocked = "mse_blob_blocked"
    case unsupportedOrUnknown = "unsupported_or_unknown"
}

public struct NativeCastSourceClassification {
    public let sourceKind: NativeCastSourceKind
    public let sourceScheme: String
    public let sourceHost: String?
    public let accepted: Bool
    public let classificationReason: String

    public init(
        sourceKind: NativeCastSourceKind,
        sourceScheme: String,
        sourceHost: String?,
        accepted: Bool,
        classificationReason: String
    ) {
        self.sourceKind = sourceKind
        self.sourceScheme = sourceScheme
        self.sourceHost = sourceHost
        self.accepted = accepted
        self.classificationReason = classificationReason
    }
}

public enum NativeCastPlayerState: String {
    case idle
    case preparing
    case ready
    case playing
    case paused
    case waiting
    case ended
    case failed
    case interrupted
    case stopped
}

public enum NativeCastAppState: String {
    case active
    case inactive
    case background
}

public struct NativeCastErrorInfo {
    public let domain: String
    public let code: Int

    public init(domain: String, code: Int) {
        self.domain = domain
        self.code = code
    }
}

public struct NativeCastStateChange {
    public let fromState: NativeCastPlayerState
    public let toState: NativeCastPlayerState
    public let playerStatus: String
    public let itemStatus: String
    public let timeControlStatus: String
    public let reasonForWaitingToPlay: String?
    public let currentTimeSec: Double?
    public let durationSec: Double?
    public let appState: NativeCastAppState
    public let reason: String?
    public let error: NativeCastErrorInfo?

    public init(
        fromState: NativeCastPlayerState,
        toState: NativeCastPlayerState,
        playerStatus: String,
        itemStatus: String,
        timeControlStatus: String,
        reasonForWaitingToPlay: String? = nil,
        currentTimeSec: Double? = nil,
        durationSec: Double? = nil,
        appState: NativeCastAppState,
        reason: String? = nil,
        error: NativeCastErrorInfo? = nil
    ) throws {
        guard toState != .failed || error != nil else {
            throw NativeCastTelemetryError.missingFailureDetails
        }
        self.fromState = fromState
        self.toState = toState
        self.playerStatus = playerStatus
        self.itemStatus = itemStatus
        self.timeControlStatus = timeControlStatus
        self.reasonForWaitingToPlay = reasonForWaitingToPlay
        self.currentTimeSec = currentTimeSec
        self.durationSec = durationSec
        self.appState = appState
        self.reason = reason
        self.error = error
    }
}

public struct NativeCastExternalPlaybackChange {
    public let active: Bool
    public let trigger: String
    public let currentTimeSec: Double?
    public let audioRouteOutputs: [String]
    public let playerStatus: String
    public let timeControlStatus: String
    public let appState: NativeCastAppState

    public init(
        active: Bool,
        trigger: String,
        currentTimeSec: Double? = nil,
        audioRouteOutputs: [String],
        playerStatus: String,
        timeControlStatus: String,
        appState: NativeCastAppState
    ) {
        self.active = active
        self.trigger = trigger
        self.currentTimeSec = currentTimeSec
        self.audioRouteOutputs = audioRouteOutputs
        self.playerStatus = playerStatus
        self.timeControlStatus = timeControlStatus
        self.appState = appState
    }
}

public enum NativeCastSeekOutcome: String {
    case completed
    case interrupted
    case cancelled
}

public struct NativeCastSeekResult {
    public let seekID: String
    public let requestedTimeSec: Double
    public let actualTimeSec: Double?
    public let outcome: NativeCastSeekOutcome
    public let elapsedMs: Int
    public let timeControlStatus: String
    public let cancellationReason: String?
    public let error: NativeCastErrorInfo?

    public var finished: Bool { outcome == .completed }

    public init(
        seekID: String,
        requestedTimeSec: Double,
        actualTimeSec: Double?,
        outcome: NativeCastSeekOutcome,
        elapsedMs: Int,
        timeControlStatus: String,
        cancellationReason: String? = nil,
        error: NativeCastErrorInfo? = nil
    ) throws {
        if outcome != .completed && error == nil && cancellationReason == nil {
            throw NativeCastTelemetryError.missingCancellationOrErrorDetails
        }
        self.seekID = seekID
        self.requestedTimeSec = requestedTimeSec
        self.actualTimeSec = actualTimeSec
        self.outcome = outcome
        self.elapsedMs = elapsedMs
        self.timeControlStatus = timeControlStatus
        self.cancellationReason = cancellationReason
        self.error = error
    }
}

public enum NativeCastTelemetryError: Error {
    case missingFailureDetails
    case missingCancellationOrErrorDetails
}

/// Four typed events form the v1 telemetry contract. Serialization is always a
/// single key=value line and intentionally never accepts a media URL field.
public enum NativeCastEvent {
    case sourceClassified(NativeCastIdentity, NativeCastSourceClassification)
    case stateChanged(NativeCastIdentity, NativeCastStateChange)
    case externalPlaybackActive(NativeCastIdentity, NativeCastExternalPlaybackChange)
    case seekResult(NativeCastIdentity, NativeCastSeekResult)

    public var eventName: String {
        switch self {
        case .sourceClassified: return "native_cast.source_classified"
        case .stateChanged: return "native_cast.state_changed"
        case .externalPlaybackActive: return "native_cast.external_playback_active"
        case .seekResult: return "native_cast.seek_result"
        }
    }

    public func serializedLine(timestamp: Date = Date()) -> String {
        let identity: NativeCastIdentity
        let eventFields: [(String, String)]

        switch self {
        case let .sourceClassified(value, source):
            identity = value
            eventFields = [
                ("sourceKind", source.sourceKind.rawValue),
                ("sourceScheme", source.sourceScheme),
                ("sourceHost", source.sourceHost ?? ""),
                ("accepted", source.accepted ? "true" : "false"),
                ("classificationReason", source.classificationReason)
            ]

        case let .stateChanged(value, state):
            identity = value
            eventFields = [
                ("fromState", state.fromState.rawValue),
                ("toState", state.toState.rawValue),
                ("playerStatus", state.playerStatus),
                ("itemStatus", state.itemStatus),
                ("timeControlStatus", state.timeControlStatus),
                ("reasonForWaitingToPlay", state.reasonForWaitingToPlay ?? ""),
                ("currentTimeSec", Self.number(state.currentTimeSec)),
                ("durationSec", Self.number(state.durationSec)),
                ("appState", state.appState.rawValue),
                ("reason", state.reason ?? ""),
                ("errorDomain", state.error?.domain ?? ""),
                ("errorCode", state.error.map { String($0.code) } ?? "")
            ]

        case let .externalPlaybackActive(value, external):
            identity = value
            eventFields = [
                ("active", external.active ? "true" : "false"),
                ("trigger", external.trigger),
                ("currentTimeSec", Self.number(external.currentTimeSec)),
                ("audioRouteOutputs", external.audioRouteOutputs.sorted().joined(separator: ",")),
                ("playerStatus", external.playerStatus),
                ("timeControlStatus", external.timeControlStatus),
                ("appState", external.appState.rawValue)
            ]

        case let .seekResult(value, seek):
            identity = value
            eventFields = [
                ("seekID", seek.seekID),
                ("requestedTimeSec", Self.number(seek.requestedTimeSec)),
                ("actualTimeSec", Self.number(seek.actualTimeSec)),
                ("finished", seek.finished ? "true" : "false"),
                ("result", seek.outcome.rawValue),
                ("elapsedMs", String(seek.elapsedMs)),
                ("timeControlStatus", seek.timeControlStatus),
                ("cancellationReason", seek.cancellationReason ?? ""),
                ("errorDomain", seek.error?.domain ?? ""),
                ("errorCode", seek.error.map { String($0.code) } ?? "")
            ]
        }

        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        let common: [(String, String)] = [
            ("schemaVersion", "1"),
            ("session", identity.session),
            ("testRunID", identity.testRunID),
            ("castSessionID", identity.castSessionID)
        ]
        let fields = common + eventFields
        let rendered = fields.map { key, value in
            "\(key)=\(Self.safeValue(value))"
        }.joined(separator: " ")

        return "\(formatter.string(from: timestamp)) event=\(eventName) \(rendered)\n"
    }

    private static func number(_ value: Double?) -> String {
        guard let value, value.isFinite else { return "" }
        return String(value)
    }

    /// Keep the legacy line parser safe: values cannot introduce spaces,
    /// new lines or additional key=value tokens. Sensitive URLs are never passed.
    private static func safeValue(_ value: String) -> String {
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._,:/@+-")
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
    }
}
