import AVFoundation
import XCTest
@testable import NativeCastCore

@MainActor
final class NativeCastCoordinatorTests: XCTestCase {
    private let identity = NativeCastIdentity(
        session: "COORD-SESSION",
        testRunID: "COORD-TEST",
        castSessionID: "COORD-CAST"
    )

    private func acceptedProbe() -> NativeCastSourceProbe {
        NativeCastSourceProbe(
            candidateURL: "https://media.example.test/sample.mp4",
            mimeType: "video/mp4",
            providerPermission: .allowed,
            pagePolicy: .allowed
        )
    }

    func testFeatureFlagDefaultsOffAndCoordinatorIsNoOp() {
        var lines: [String] = []
        let coordinator = NativeCastCoordinator(identity: identity, emitLine: { lines.append($0) }, appState: { .active })

        let result = coordinator.start(probe: acceptedProbe())

        XCTAssertEqual(result, .disabled)
        XCTAssertNil(coordinator.player)
        XCTAssertTrue(lines.isEmpty)
    }

    func testStartCreatesPlayerOnlyAfterAcceptedClassificationAndStopReleasesIt() {
        var lines: [String] = []
        let coordinator = NativeCastCoordinator(identity: identity, emitLine: { lines.append($0) }, appState: { .active })

        XCTAssertEqual(coordinator.start(probe: acceptedProbe(), featureEnabled: true), .started)
        XCTAssertNotNil(coordinator.player)
        XCTAssertTrue(lines.contains { $0.contains("event=native_cast.source_classified") })
        XCTAssertTrue(lines.contains { $0.contains("event=native_cast.state_changed") })
        XCTAssertTrue(lines.allSatisfy {
            $0.contains("schemaVersion=1") &&
            $0.contains("session=COORD-SESSION") &&
            $0.contains("testRunID=COORD-TEST") &&
            $0.contains("castSessionID=COORD-CAST")
        })

        coordinator.stop()
        XCTAssertNil(coordinator.player)
        XCTAssertEqual(coordinator.status, .stopped)
    }

    func testRepeatedStartDoesNotCreateSecondPlayerOrDuplicateEvents() {
        var lines: [String] = []
        let coordinator = NativeCastCoordinator(identity: identity, emitLine: { lines.append($0) }, appState: { .active })

        _ = coordinator.start(probe: acceptedProbe(), featureEnabled: true)
        let firstPlayer = coordinator.player
        let firstEventCount = lines.count
        _ = coordinator.start(probe: acceptedProbe(), featureEnabled: true)

        XCTAssertTrue(coordinator.player === firstPlayer)
        XCTAssertEqual(lines.count, firstEventCount)
        coordinator.stop()
    }

    func testRejectedSourceDoesNotCreatePlayerOrStartObservation() {
        var lines: [String] = []
        let coordinator = NativeCastCoordinator(identity: identity, emitLine: { lines.append($0) }, appState: { .active })
        let rejected = NativeCastSourceProbe(
            candidateURL: "blob:https://media.example.test/opaque",
            providerPermission: .allowed,
            pagePolicy: .allowed
        )

        let result = coordinator.start(probe: rejected, featureEnabled: true)

        XCTAssertEqual(result, .rejected("blob_url_not_direct_media"))
        XCTAssertNil(coordinator.player)
        XCTAssertEqual(lines.count, 1)
        XCTAssertTrue(lines[0].contains("event=native_cast.source_classified"))
    }

    func testEvaluateRejectedBlobWhilePlayerIsActivePreservesSessionAndEmitsOnlyClassification() {
        var lines: [String] = []
        let coordinator = NativeCastCoordinator(
            identity: identity,
            emitLine: { lines.append($0) },
            appState: { .active }
        )
        XCTAssertEqual(coordinator.start(probe: acceptedProbe(), featureEnabled: true), .started)

        let originalPlayer = coordinator.player
        let originalItem = coordinator.playerItem
        let originalCurrentItem = originalPlayer?.currentItem
        XCTAssertNotNil(originalPlayer)
        XCTAssertNotNil(originalItem)
        XCTAssertTrue(originalCurrentItem === originalItem)

        let eventCountBeforeD = lines.count
        let dProbe = NativeCastSourceProbe(
            candidateURL: "blob:https://media.example.test/opaque",
            providerPermission: .allowed,
            pagePolicy: .allowed
        )
        let classification = coordinator.evaluateSource(dProbe)

        XCTAssertFalse(classification.accepted, "Gate D must be rejected before any new player is created")
        XCTAssertEqual(classification.classificationReason, "blob_url_not_direct_media")
        XCTAssertTrue(coordinator.player === originalPlayer, "The active A/B player must remain identical")
        XCTAssertTrue(coordinator.playerItem === originalItem, "The active item must remain identical")
        XCTAssertTrue(originalPlayer?.currentItem === originalCurrentItem, "The active item must remain attached")

        let dEvents = Array(lines.dropFirst(eventCountBeforeD))
        XCTAssertEqual(dEvents.count, 1, "D evaluation emits only one classification event")
        XCTAssertTrue(dEvents[0].contains("event=native_cast.source_classified"))
        XCTAssertFalse(dEvents.contains { $0.contains("toState=preparing") })
        XCTAssertFalse(dEvents.contains { $0.contains("event=native_cast.external_playback_active") })

        coordinator.stop()
    }

    func testDisabledFlagDoesNotEmitTelemetryOrTouchPlayer() {
        var lines: [String] = []
        let coordinator = NativeCastCoordinator(identity: identity, emitLine: { lines.append($0) }, appState: { .active })

        _ = coordinator.start(probe: acceptedProbe(), featureEnabled: false)
        coordinator.stop()

        XCTAssertNil(coordinator.player)
        XCTAssertTrue(lines.isEmpty)
        XCTAssertEqual(coordinator.status, .disabled)
    }

    func testDisablingFlagDuringActiveSessionTearsDownAndEmitsStoppedBeforeDisabled() {
        var lines: [String] = []
        let coordinator = NativeCastCoordinator(identity: identity, emitLine: { lines.append($0) }, appState: { .active })
        XCTAssertEqual(coordinator.start(probe: acceptedProbe(), featureEnabled: true), .started)
        XCTAssertNotNil(coordinator.player)

        let result = coordinator.start(probe: acceptedProbe(), featureEnabled: false)

        XCTAssertEqual(result, .disabled)
        XCTAssertNil(coordinator.player)
        XCTAssertTrue(lines.contains {
            $0.contains("event=native_cast.state_changed") &&
            $0.contains("toState=stopped") &&
            $0.contains("reason=coordinator_stopped")
        })
        XCTAssertEqual(coordinator.status, .disabled)
    }

    func testFailureTelemetryIncludesErrorDomainAndCodeAndIsDeduplicated() {
        var lines: [String] = []
        let coordinator = NativeCastCoordinator(identity: identity, emitLine: { lines.append($0) }, appState: { .active })
        XCTAssertEqual(coordinator.start(probe: acceptedProbe(), featureEnabled: true), .started)

        let error = NSError(domain: "TestMediaDomain", code: 410)
        coordinator.handleFailure(error: error)
        coordinator.handleFailure(error: NSError(domain: "SecondError", code: 500))

        let failures = lines.filter {
            $0.contains("event=native_cast.state_changed") && $0.contains("toState=failed")
        }
        XCTAssertEqual(failures.count, 1)
        XCTAssertTrue(failures[0].contains("errorDomain=TestMediaDomain"))
        XCTAssertTrue(failures[0].contains("errorCode=410"))
        XCTAssertEqual(coordinator.status, .failed)
        coordinator.stop()
    }

    func testLifecycleChangeRecordsInjectedAppStateAndReason() {
        var lines: [String] = []
        var currentAppState: NativeCastAppState = .active
        let coordinator = NativeCastCoordinator(
            identity: identity,
            emitLine: { lines.append($0) },
            appState: { currentAppState }
        )
        XCTAssertEqual(coordinator.start(probe: acceptedProbe(), featureEnabled: true), .started)

        currentAppState = .background
        coordinator.recordAppLifecycleChange(reason: "UIApplication.didEnterBackground")

        let lifecycleLine = lines.first {
            $0.contains("event=native_cast.state_changed") &&
            $0.contains("reason=UIApplication.didEnterBackground")
        }
        XCTAssertNotNil(lifecycleLine)
        XCTAssertTrue(lifecycleLine?.contains("appState=background") == true)
        coordinator.stop()
    }

    func testStopIsIdempotentAndReleasesCoordinatorOwnedPlayerAndItem() {
        var lines: [String] = []
        var coordinator: NativeCastCoordinator? = NativeCastCoordinator(identity: identity, emitLine: { lines.append($0) }, appState: { .active })
        weak var weakCoordinator = coordinator
        XCTAssertEqual(coordinator?.start(probe: acceptedProbe(), featureEnabled: true), .started)

        // Keep the AVPlayer alive only to verify that stop detaches its current item.
        // AVFoundation may retain player/item internals transiently while cancelling
        // asynchronous asset work, so object destruction itself is not synchronous.
        let playerBeforeStop = coordinator?.player
        XCTAssertNotNil(coordinator?.playerItem)

        coordinator?.stop()
        let stoppedEventCount = lines.filter {
            $0.contains("event=native_cast.state_changed") && $0.contains("toState=stopped")
        }.count

        XCTAssertNil(coordinator?.player)
        XCTAssertNil(coordinator?.playerItem)
        XCTAssertNil(playerBeforeStop?.currentItem)

        coordinator?.stop()
        XCTAssertEqual(lines.filter {
            $0.contains("event=native_cast.state_changed") && $0.contains("toState=stopped")
        }.count, stoppedEventCount)

        coordinator = nil
        XCTAssertNil(weakCoordinator, "Coordinator should deallocate after its owned observations are stopped")
    }
}
