import AVFoundation
import Foundation
#if os(iOS)
import AVFAudio
#endif

public enum NativeCastCoordinatorStatus: Equatable {
    case idle
    case disabled
    case rejected(String)
    case started
    case failed
    case stopped
}

/// Owns one native AVPlayer session. It is deliberately inert unless the
/// caller explicitly enables the feature flag and the fail-closed classifier
/// accepts the source probe.
@MainActor
public final class NativeCastCoordinator {
    public private(set) var player: AVPlayer?
    public private(set) var status: NativeCastCoordinatorStatus = .idle

    private let identity: NativeCastIdentity
    private let emitLine: (String) -> Void
    private let appState: () -> NativeCastAppState
    private var playbackObserver: NativeExternalPlaybackKVOObserver<AVPlayer>?
    private var playerStatusObservation: NSKeyValueObservation?
    private var itemStatusObservation: NSKeyValueObservation?
    private var timeControlObservation: NSKeyValueObservation?
    private(set) var playerItem: AVPlayerItem?
    private var hasEmittedFailure = false

    public init(
        identity: NativeCastIdentity,
        emitLine: @escaping (String) -> Void,
        appState: @escaping () -> NativeCastAppState
    ) {
        self.identity = identity
        self.emitLine = emitLine
        self.appState = appState
    }

    /// Classifies a source independently of the active playback session.
    /// This is intentionally safe to call while A/B is playing: it emits only
    /// source_classified telemetry and never changes status, player, or item.
    @discardableResult
    public func evaluateSource(_ probe: NativeCastSourceProbe) -> NativeCastSourceClassification {
        let classification = CastCapabilityClassifier.classify(probe)
        emit(.sourceClassified(identity, classification))
        return classification
    }

    /// The disabled default is an explicit no-op. Disabling an already active
    /// session performs the same teardown as stop() before setting .disabled.
    /// Classification happens before the AVPlayerItem is created.
    @discardableResult
    public func start(
        probe: NativeCastSourceProbe,
        featureEnabled: Bool = false
    ) -> NativeCastCoordinatorStatus {
        guard featureEnabled else {
            if player != nil {
                stop()
            }
            status = .disabled
            return status
        }

        guard player == nil else {
            return status
        }

        let classification = evaluateSource(probe)

        guard classification.accepted,
              let rawURL = probe.candidateURL,
              let url = URL(string: rawURL),
              url.scheme?.lowercased() == "https",
              let host = url.host, !host.isEmpty else {
            let reason = classification.classificationReason
            status = .rejected(reason)
            return status
        }

        hasEmittedFailure = false
        let item = AVPlayerItem(url: url)
        let nativePlayer = AVPlayer(playerItem: item)
        nativePlayer.allowsExternalPlayback = true
        playerItem = item
        player = nativePlayer

        let observer = NativeExternalPlaybackKVOObserver(
            source: nativePlayer,
            keyPath: \.isExternalPlaybackActive
        ) { [weak self, weak nativePlayer] active in
            guard let self, let nativePlayer, self.player === nativePlayer else { return }
            let currentTime = nativePlayer.currentTime().seconds
            let change = NativeCastExternalPlaybackChange(
                active: active,
                trigger: "property_change",
                currentTimeSec: currentTime.isFinite ? currentTime : nil,
                audioRouteOutputs: Self.currentAudioRouteOutputs(),
                playerStatus: Self.playerStatusName(nativePlayer.status),
                timeControlStatus: Self.timeControlStatusName(nativePlayer.timeControlStatus),
                appState: self.appState()
            )
            self.emit(.externalPlaybackActive(self.identity, change))
        }
        playbackObserver = observer
        observer.start()

        playerStatusObservation = nativePlayer.observe(\.status, options: [.initial, .new]) {
            [weak self, weak nativePlayer] observedPlayer, change in
            // KVO may arrive off the main actor. Inspect only immutable newValue here.
            guard change.newValue == .failed else { return }
            Task { @MainActor [weak self, weak nativePlayer] in
                guard let self, let nativePlayer, self.player === nativePlayer else { return }
                let error = nativePlayer.error as NSError?
                    ?? nativePlayer.currentItem?.error as NSError?
                    ?? Self.fallbackFailureError()
                self.handleFailure(error: error)
            }
        }

        itemStatusObservation = item.observe(\.status, options: [.initial, .new]) {
            [weak self, weak nativePlayer, weak item] observedItem, change in
            // Do not read observedItem.error or status on the KVO callback queue.
            guard change.newValue == .failed else { return }
            Task { @MainActor [weak self, weak nativePlayer, weak item] in
                guard let self, let nativePlayer, let item,
                      self.player === nativePlayer, self.playerItem === item else { return }
                let error = item.error as NSError? ?? Self.fallbackFailureError()
                self.handleFailure(error: error)
            }
        }

        timeControlObservation = nativePlayer.observe(\\.timeControlStatus, options: [.old, .new]) {
            [weak self, weak nativePlayer] _, change in
            guard let newStatus = change.newValue else { return }
            let oldStatus = change.oldValue
            Task { @MainActor [weak self, weak nativePlayer] in
                guard let self, let nativePlayer, self.player === nativePlayer else { return }
                self.recordTimeControlStatusChange(from: oldStatus, to: newStatus, player: nativePlayer)
            }
        }

        if let state = try? NativeCastStateChange(
            fromState: .idle,
            toState: .preparing,
            playerStatus: Self.playerStatusName(nativePlayer.status),
            itemStatus: Self.itemStatusName(item.status),
            timeControlStatus: Self.timeControlStatusName(nativePlayer.timeControlStatus),
            appState: appState(),
            reason: "coordinator_started"
        ) {
            emit(.stateChanged(identity, state))
        }
        status = .started
        return status
    }

    /// Emits seek_result only after AVPlayer's real seek completion callback.
    public func seek(to requestedTimeSec: Double, seekID: String) {
        guard requestedTimeSec.isFinite, requestedTimeSec >= 0,
              let currentPlayer = player else { return }
        let startedAt = Date()
        let requestedTime = CMTime(seconds: requestedTimeSec, preferredTimescale: 600)
        currentPlayer.seek(to: requestedTime, toleranceBefore: .zero, toleranceAfter: .zero) {
            [weak self, weak currentPlayer] finished in
            Task { @MainActor [weak self, weak currentPlayer] in
                guard let self, let currentPlayer, self.player === currentPlayer else { return }
                let actualTime = currentPlayer.currentTime().seconds
                let result = try? NativeCastSeekResult(
                    seekID: seekID,
                    requestedTimeSec: requestedTimeSec,
                    actualTimeSec: actualTime.isFinite ? actualTime : nil,
                    outcome: finished ? .completed : .interrupted,
                    elapsedMs: Int(max(0, Date().timeIntervalSince(startedAt) * 1000)),
                    timeControlStatus: Self.timeControlStatusName(currentPlayer.timeControlStatus),
                    cancellationReason: finished ? nil : "seek_completion_not_finished"
                )
                if let result { self.emit(.seekResult(self.identity, result)) }
            }
        }
    }

    /// Internal failure seam is also used by deterministic unit tests. The
    /// first failure wins for a player/item generation; later KVO notifications
    /// cannot emit a duplicate failed transition.
    func handleFailure(error: NSError) {
        guard !hasEmittedFailure, let currentPlayer = player else { return }
        hasEmittedFailure = true

        let state = try? NativeCastStateChange(
            fromState: .preparing,
            toState: .failed,
            playerStatus: Self.playerStatusName(currentPlayer.status),
            itemStatus: Self.itemStatusName(playerItem?.status ?? .unknown),
            timeControlStatus: Self.timeControlStatusName(currentPlayer.timeControlStatus),
            currentTimeSec: currentPlayer.currentTime().seconds.isFinite
                ? currentPlayer.currentTime().seconds : nil,
            appState: appState(),
            reason: "native_player_failed",
            error: NativeCastErrorInfo(domain: error.domain, code: error.code)
        )
        if let state {
            emit(.stateChanged(identity, state))
        }
        status = .failed
    }

    /// Records app lifecycle/interruption transitions using the caller's
    /// real UIApplication state and a stable notification reason.
    public func recordAppLifecycleChange(reason: String) {
        guard let currentPlayer = player else { return }
        let playbackState: NativeCastPlayerState
        switch currentPlayer.timeControlStatus {
        case .playing: playbackState = .playing
        case .waitingToPlayAtSpecifiedRate: playbackState = .waiting
        case .paused: playbackState = .paused
        @unknown default: playbackState = .preparing
        }
        let state = try? NativeCastStateChange(
            fromState: playbackState,
            toState: playbackState,
            playerStatus: Self.playerStatusName(currentPlayer.status),
            itemStatus: Self.itemStatusName(playerItem?.status ?? .unknown),
            timeControlStatus: Self.timeControlStatusName(currentPlayer.timeControlStatus),
            currentTimeSec: currentPlayer.currentTime().seconds.isFinite
                ? currentPlayer.currentTime().seconds : nil,
            appState: appState(),
            reason: reason
        )
        if let state { emit(.stateChanged(identity, state)) }
    }

    public func stop() {
        guard let currentPlayer = player else {
            if status != .disabled { status = .stopped }
            return
        }

        playbackObserver?.stop()
        playbackObserver = nil
        playerStatusObservation?.invalidate()
        playerStatusObservation = nil
        itemStatusObservation?.invalidate()
        itemStatusObservation = nil
        timeControlObservation?.invalidate()
        timeControlObservation = nil

        currentPlayer.pause()
        currentPlayer.replaceCurrentItem(with: nil)
        playerItem = nil
        player = nil

        if let state = try? NativeCastStateChange(
            fromState: status == .failed ? .failed : .preparing,
            toState: .stopped,
            playerStatus: Self.playerStatusName(currentPlayer.status),
            itemStatus: "unknown",
            timeControlStatus: Self.timeControlStatusName(currentPlayer.timeControlStatus),
            appState: appState(),
            reason: "coordinator_stopped"
        ) {
            emit(.stateChanged(identity, state))
        }
        status = .stopped
    }

    private func emit(_ event: NativeCastEvent) {
        emitLine(event.serializedLine())
    }

    private func recordTimeControlStatusChange(
        from oldStatus: AVPlayer.TimeControlStatus?,
        to newStatus: AVPlayer.TimeControlStatus,
        player currentPlayer: AVPlayer
    ) {
        let currentTime = currentPlayer.currentTime().seconds
        let duration = currentPlayer.currentItem?.duration.seconds ?? .nan
        let state = try? NativeCastStateChange(
            fromState: oldStatus.map(Self.playerState) ?? .preparing,
            toState: Self.playerState(newStatus),
            playerStatus: Self.playerStatusName(currentPlayer.status),
            itemStatus: Self.itemStatusName(currentPlayer.currentItem?.status ?? .unknown),
            timeControlStatus: Self.timeControlStatusName(newStatus),
            currentTimeSec: currentTime.isFinite ? currentTime : nil,
            durationSec: duration.isFinite ? duration : nil,
            appState: appState(),
            reason: "time_control_status_changed"
        )
        if let state { emit(.stateChanged(identity, state)) }
    }

    private static func playerState(_ status: AVPlayer.TimeControlStatus) -> NativeCastPlayerState {
        switch status {
        case .playing: return .playing
        case .waitingToPlayAtSpecifiedRate: return .waiting
        case .paused: return .paused
        @unknown default: return .preparing
        }
    }

    private static func currentAudioRouteOutputs() -> [String] {
        #if os(iOS)
        return AVAudioSession.sharedInstance().currentRoute.outputs.map { $0.portType.rawValue }
        #else
        return []
        #endif
    }

    private static func fallbackFailureError() -> NSError {
        NSError(
            domain: "NativeCastCoordinatorErrorDomain",
            code: -1,
            userInfo: [NSLocalizedDescriptionKey: "Player or item entered failed state without an exposed error"]
        )
    }

    private static func playerStatusName(_ status: AVPlayer.Status) -> String {
        switch status {
        case .unknown: return "unknown"
        case .readyToPlay: return "readyToPlay"
        case .failed: return "failed"
        @unknown default: return "unknown"
        }
    }

    private static func itemStatusName(_ status: AVPlayerItem.Status) -> String {
        switch status {
        case .unknown: return "unknown"
        case .readyToPlay: return "readyToPlay"
        case .failed: return "failed"
        @unknown default: return "unknown"
        }
    }

    private static func timeControlStatusName(_ status: AVPlayer.TimeControlStatus) -> String {
        switch status {
        case .paused: return "paused"
        case .waitingToPlayAtSpecifiedRate: return "waiting"
        case .playing: return "playing"
        @unknown default: return "unknown"
        }
    }
}
