import AVFoundation
import Foundation

public enum NativeCastCoordinatorStatus: Equatable {
    case idle
    case disabled
    case rejected(String)
    case started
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

    public init(
        identity: NativeCastIdentity,
        emitLine: @escaping (String) -> Void,
        appState: @escaping () -> NativeCastAppState = { .active }
    ) {
        self.identity = identity
        self.emitLine = emitLine
        self.appState = appState
    }

    /// The disabled default is an explicit no-op: no AVPlayer, KVO or
    /// AVAudioSession work is performed. Classification happens before the
    /// AVPlayerItem is created.
    @discardableResult
    public func start(
        probe: NativeCastSourceProbe,
        featureEnabled: Bool = false
    ) -> NativeCastCoordinatorStatus {
        guard featureEnabled else {
            status = .disabled
            return status
        }

        guard player == nil else {
            return status
        }

        let classification = CastCapabilityClassifier.classify(probe)
        emit(.sourceClassified(identity, classification))

        guard classification.accepted,
              let rawURL = probe.candidateURL,
              let url = URL(string: rawURL),
              url.scheme?.lowercased() == "https",
              let host = url.host, !host.isEmpty else {
            let reason = classification.classificationReason
            status = .rejected(reason)
            return status
        }

        let item = AVPlayerItem(url: url)
        let nativePlayer = AVPlayer(playerItem: item)
        nativePlayer.allowsExternalPlayback = true
        player = nativePlayer

        let observer = NativeExternalPlaybackKVOObserver(
            source: nativePlayer,
            keyPath: \.isExternalPlaybackActive
        ) { [weak self, weak nativePlayer] active in
            guard let self, let nativePlayer, self.player === nativePlayer else { return }
            let change = NativeCastExternalPlaybackChange(
                active: active,
                trigger: "property_change",
                currentTimeSec: nativePlayer.currentTime().seconds.isFinite
                    ? nativePlayer.currentTime().seconds : nil,
                audioRouteOutputs: [],
                playerStatus: Self.playerStatusName(nativePlayer.status),
                timeControlStatus: Self.timeControlStatusName(nativePlayer.timeControlStatus),
                appState: self.appState()
            )
            self.emit(.externalPlaybackActive(self.identity, change))
        }
        playbackObserver = observer
        observer.start()

        let state = try? NativeCastStateChange(
            fromState: .idle,
            toState: .preparing,
            playerStatus: Self.playerStatusName(nativePlayer.status),
            itemStatus: Self.itemStatusName(item.status),
            timeControlStatus: Self.timeControlStatusName(nativePlayer.timeControlStatus),
            appState: appState(),
            reason: "coordinator_started"
        )
        if let state {
            emit(.stateChanged(identity, state))
        }
        status = .started
        return status
    }

    public func stop() {
        guard let currentPlayer = player else {
            if status == .disabled { return }
            status = .stopped
            return
        }

        playbackObserver?.stop()
        playbackObserver = nil
        currentPlayer.pause()
        currentPlayer.replaceCurrentItem(with: nil)
        player = nil

        if let state = try? NativeCastStateChange(
            fromState: .preparing,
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
