import XCTest
@testable import NativeCastCore

private final class MockExternalPlaybackStateProvider: NativeExternalPlaybackStateProviding {
    var isExternalPlaybackActive: Bool

    init(isExternalPlaybackActive: Bool) {
        self.isExternalPlaybackActive = isExternalPlaybackActive
    }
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

    func testIgnoresRepeatedUnchangedProviderValues() {
        let mock = MockExternalPlaybackStateProvider(isExternalPlaybackActive: false)
        var observed: [Bool] = []
        let adapter = NativeExternalPlaybackObservationAdapter(provider: mock) {
            observed.append($0)
        }

        adapter.refresh()
        adapter.refresh()
        mock.isExternalPlaybackActive = true
        adapter.refresh()
        adapter.refresh()

        XCTAssertEqual(observed, [false, true])
    }
}
