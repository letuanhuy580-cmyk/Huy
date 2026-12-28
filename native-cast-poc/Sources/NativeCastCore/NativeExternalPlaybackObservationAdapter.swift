import Foundation

/// Minimal read-only seam for AVPlayer.isExternalPlaybackActive.
/// The core package deliberately does not import AVFoundation, so tests can
/// supply a deterministic mock and the iOS app can add a separate AVPlayer
/// adapter when that integration stage is authorized.
public protocol NativeExternalPlaybackStateProviding: AnyObject {
    var isExternalPlaybackActive: Bool { get }
}

/// Deterministic state adapter. The owner calls refresh() when its observation
/// layer receives a change. This type does not infer video playback from audio
/// routes and does not install KVO or create an AVPlayer.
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

    /// Reads only the provider's external-playback property and emits the
    /// initial value plus subsequent transitions. Repeated identical values
    /// are ignored.
    public func refresh() {
        let currentValue = provider.isExternalPlaybackActive
        guard lastReportedValue != currentValue else { return }
        lastReportedValue = currentValue
        onChange(currentValue)
    }
}
