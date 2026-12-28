import XCTest
@testable import NativeCastCore

private final class MockExternalPlaybackStateProvider: NativeExternalPlaybackStateProviding {
    var isExternalPlaybackActive: Bool

    init(isExternalPlaybackActive: Bool) {
        self.isExternalPlaybackActive = isExternalPlaybackActive
    }
}

private final class MockKVOPlayer: NSObject {
    @objc dynamic var isExternalPlaybackActive = false
}

final class NativeExternalPlaybackObservationAdapterTests: XCTestCase {
    func testReportsFalseTrueFalseTransitionsFromProviderProperty() {
        let mock = MockExternalPlaybackStateProvider(isExternalPlaybackActive: false)
        var observed: [Bool] = []
        let adapter = NativeExternalPlaybackObservationAdapter(provider: mock) {
            observed.append($0)
        }

        adapter.refresh()
        mock.isExternalPlaybackActive = true
        adapter.refresh()
        mock.isExternalPlaybackActive = false
        adapter.refresh()

        XCTAssertEqual(observed, [false, true, false])
    }

    func testAcceptPreservesForwardedRapidTransitions() {
        let mock = MockExternalPlaybackStateProvider(isExternalPlaybackActive: false)
        var observed: [Bool] = []
        let adapter = NativeExternalPlaybackObservationAdapter(provider: mock) {
            observed.append($0)
        }

        adapter.accept(false)
        adapter.accept(true)
        adapter.accept(false)

        XCTAssertEqual(observed, [false, true, false])
    }

    func testIgnoresRepeatedUnchangedValues() {
        let mock = MockExternalPlaybackStateProvider(isExternalPlaybackActive: false)
        var observed: [Bool] = []
        let adapter = NativeExternalPlaybackObservationAdapter(provider: mock) {
            observed.append($0)
        }

        adapter.accept(false)
        adapter.accept(false)
        adapter.accept(true)
        adapter.accept(true)

        XCTAssertEqual(observed, [false, true])
    }
}

@MainActor
final class NativeExternalPlaybackKVOObserverTests: XCTestCase {
    private func drainMainActorTasks() async {
        for _ in 0..<8 {
            await Task.yield()
        }
    }

    func testInitialValueIsDelivered() async {
        let player = MockKVOPlayer()
        var observed: [Bool] = []
        let observer = NativeExternalPlaybackKVOObserver(
            source: player,
            keyPath: \.isExternalPlaybackActive
        ) { observed.append($0) }

        observer.start()
        await drainMainActorTasks()

        XCTAssertEqual(observed, [false])
        observer.stop()
    }

    func testReportsFalseTrueFalseTransitions() async {
        let player = MockKVOPlayer()
        var observed: [Bool] = []
        let observer = NativeExternalPlaybackKVOObserver(
            source: player,
            keyPath: \.isExternalPlaybackActive
        ) { observed.append($0) }

        observer.start()
        await drainMainActorTasks()
        player.isExternalPlaybackActive = true
        await drainMainActorTasks()
        player.isExternalPlaybackActive = false
        await drainMainActorTasks()

        XCTAssertEqual(observed, [false, true, false])
        observer.stop()
    }

    func testStartIsIdempotent() async {
        let player = MockKVOPlayer()
        var observed: [Bool] = []
        let observer = NativeExternalPlaybackKVOObserver(
            source: player,
            keyPath: \.isExternalPlaybackActive
        ) { observed.append($0) }

        observer.start()
        observer.start()
        await drainMainActorTasks()
        player.isExternalPlaybackActive = true
        await drainMainActorTasks()

        XCTAssertEqual(observed, [false, true])
        observer.stop()
    }

    func testStopPreventsFurtherCallbacks() async {
        let player = MockKVOPlayer()
        var observed: [Bool] = []
        let observer = NativeExternalPlaybackKVOObserver(
            source: player,
            keyPath: \.isExternalPlaybackActive
        ) { observed.append($0) }

        observer.start()
        await drainMainActorTasks()
        observer.stop()
        player.isExternalPlaybackActive = true
        await drainMainActorTasks()

        XCTAssertEqual(observed, [false])
    }

    func testStopRejectsCallbackAlreadyQueuedOnMainActor() async {
        let player = MockKVOPlayer()
        var observed: [Bool] = []
        let observer = NativeExternalPlaybackKVOObserver(
            source: player,
            keyPath: \.isExternalPlaybackActive
        ) { observed.append($0) }

        observer.start()
        await drainMainActorTasks()
        player.isExternalPlaybackActive = true
        observer.stop()
        await drainMainActorTasks()

        XCTAssertEqual(observed, [false])
    }

    func testRestartDoesNotAcceptStaleCallbacksFromPriorGeneration() async {
        let player = MockKVOPlayer()
        var observed: [Bool] = []
        let observer = NativeExternalPlaybackKVOObserver(
            source: player,
            keyPath: \.isExternalPlaybackActive
        ) { observed.append($0) }

        observer.start()
        await drainMainActorTasks()
        player.isExternalPlaybackActive = true
        observer.stop()
        player.isExternalPlaybackActive = false
        observer.start()
        await drainMainActorTasks()

        // The queued "true" from the old generation must be discarded.
        // Only the new generation's initial "false" should be delivered.
        XCTAssertEqual(observed, [false, false])
        observer.stop()
    }
}
