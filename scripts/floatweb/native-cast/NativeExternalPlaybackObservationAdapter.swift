import Foundation

/// Minimal read-only seam for AVPlayer.isExternalPlaybackActive.
/// The core package deliberately does not import AVFoundation, so tests can
/// supply a deterministic mock and the iOS app can add a separate AVPlayer
/// observer when that integration stage is authorized.
public protocol NativeExternalPlaybackStateProviding: AnyObject {
    var isExternalPlaybackActive: Bool { get }
}

/// Deterministic state adapter. Observation layers may either call refresh()
/// or forward the exact value delivered by KVO through accept(_:).
public final class NativeExternalPlaybackObservationAdapter {
    private let provider: NativeExternalPlaybackStateProviding
    private let onChange: (Bool) -> Void
    private var lastReportedValue: Bool?

    public init(
        provider: NativeExternalPlaybackStateProviding,
        onChange: @escaping (Bool) -> Void
    ) {
        self.provider = provider
        self.onChange = onChange
    }

    /// Accepts the value delivered by an observation callback without
    /// re-reading the provider, preserving rapid intermediate transitions.
    public func accept(_ active: Bool) {
        guard lastReportedValue != active else { return }
        lastReportedValue = active
        onChange(active)
    }

    /// Reads the provider's current value. Repeated identical values are ignored.
    public func refresh() {
        accept(provider.isExternalPlaybackActive)
    }
}
