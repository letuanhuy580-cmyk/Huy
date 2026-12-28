import Foundation

/// Main-actor KVO bridge for a Bool property on an NSObject.
///
/// The source is weakly held. Each start/stop cycle advances a generation so
/// callbacks already queued on the main actor cannot leak across a stop/restart.
@MainActor
public final class NativeExternalPlaybackKVOObserver<Source: NSObject> {
    private weak var source: Source?
    private let keyPath: KeyPath<Source, Bool>
    private let onChange: (Bool) -> Void
    private var observation: NSKeyValueObservation?
    private var generation: UInt64 = 0
    private var isStopped = true

    public init(
        source: Source,
        keyPath: KeyPath<Source, Bool>,
        onChange: @escaping (Bool) -> Void
    ) {
        self.source = source
        self.keyPath = keyPath
        self.onChange = onChange
    }

    /// Installs one KVO observation. Repeated starts while active are ignored.
    public func start() {
        guard observation == nil, let source else { return }

        generation &+= 1
        let registrationGeneration = generation
        isStopped = false

        observation = source.observe(keyPath, options: [.initial, .new]) {
            [weak self] _, change in
            guard let value = change.newValue else { return }

            Task { @MainActor [weak self] in
                guard let self,
                      !self.isStopped,
                      self.generation == registrationGeneration else {
                    return
                }
                self.onChange(value)
            }
        }
    }

    /// Stops observation and rejects callbacks queued by an earlier generation.
    public func stop() {
        isStopped = true
        generation &+= 1
        let token = observation
        observation = nil
        token?.invalidate()
    }

    deinit {
        observation?.invalidate()
    }
}
