import XCTest
@testable import NativeCastCore

final class NativeCastCoreTests: XCTestCase {
    private let identity = NativeCastIdentity(
        session: "1F9994AE",
        testRunID: "TEST-A",
        castSessionID: "CAST-A"
    )

    func testDirectMP4IsAcceptedWhenPermissionsAreExplicit() {
        let result = CastCapabilityClassifier.classify(NativeCastSourceProbe(
            candidateURL: "https://media.example.test/sample.mp4?token=must-not-be-logged",
            mimeType: "video/mp4",
            providerPermission: .allowed,
            pagePolicy: .allowed
        ))

        XCTAssertTrue(result.accepted)
        XCTAssertEqual(result.sourceKind, .mp4Direct)
        XCTAssertEqual(result.sourceHost, "media.example.test")
        XCTAssertFalse(result.classificationReason.contains("token"))
    }

    func testDirectHLSIsAcceptedWhenPermissionsAreExplicit() {
        let result = CastCapabilityClassifier.classify(NativeCastSourceProbe(
            candidateURL: "https://media.example.test/master.m3u8?signature=private",
            mimeType: "application/vnd.apple.mpegurl",
            providerPermission: .allowed,
            pagePolicy: .allowed
        ))

        XCTAssertTrue(result.accepted)
        XCTAssertEqual(result.sourceKind, .hlsDirect)
    }

    func testHTTPSWithoutHostIsRejectedAsUnsupported() {
        for candidate in ["https:///movie.mp4", "https://", "https:/movie.mp4"] {
            let result = CastCapabilityClassifier.classify(NativeCastSourceProbe(
                candidateURL: candidate,
                mimeType: "video/mp4",
                providerPermission: .allowed,
                pagePolicy: .allowed
            ))
            XCTAssertFalse(result.accepted, "Unexpected acceptance for: \(candidate)")
            XCTAssertEqual(result.sourceKind, .unsupportedOrUnknown)
            XCTAssertNil(result.sourceHost)
            XCTAssertEqual(result.classificationReason, "missing_or_invalid_host")
        }
    }

    func testBlobAndManagedMediaSourceAreRejectedBeforePlayerCreation() {
        let blob = CastCapabilityClassifier.classify(NativeCastSourceProbe(
            candidateURL: "blob:https://media.example.test/opaque-id",
            isManagedMediaSource: false,
            providerPermission: .allowed,
            pagePolicy: .allowed
        ))
        XCTAssertFalse(blob.accepted)
        XCTAssertEqual(blob.sourceKind, .mseBlobBlocked)
        XCTAssertNil(blob.sourceHost)

        let managed = CastCapabilityClassifier.classify(NativeCastSourceProbe(
            candidateURL: "https://media.example.test/opaque",
            isManagedMediaSource: true,
            providerPermission: .allowed,
            pagePolicy: .allowed
        ))
        XCTAssertFalse(managed.accepted)
        XCTAssertEqual(managed.sourceKind, .mseBlobBlocked)
    }

    func testUnknownPermissionAndExplicitPageDenialFailClosed() {
        let unknownProvider = CastCapabilityClassifier.classify(NativeCastSourceProbe(
            candidateURL: "https://media.example.test/movie.mp4",
            providerPermission: .unknown,
            pagePolicy: .notApplicable
        ))
        XCTAssertFalse(unknownProvider.accepted)
        XCTAssertEqual(unknownProvider.classificationReason, "provider_permission_unverified")

        let pageDenied = CastCapabilityClassifier.classify(NativeCastSourceProbe(
            candidateURL: "https://media.example.test/movie.mp4",
            providerPermission: .allowed,
            pagePolicy: .denied
        ))
        XCTAssertFalse(pageDenied.accepted)
        XCTAssertEqual(pageDenied.classificationReason, "page_policy_denied")
    }

    func testFourEventTypesUseSingleLineKeyValueAndRedactURLSecrets() throws {
        let source = CastCapabilityClassifier.classify(NativeCastSourceProbe(
            candidateURL: "https://media.example.test/sample.mp4?token=secret-value",
            mimeType: "video/mp4",
            providerPermission: .allowed,
            pagePolicy: .allowed
        ))

        let state = try NativeCastStateChange(
            fromState: .preparing,
            toState: .playing,
            playerStatus: "readyToPlay",
            itemStatus: "readyToPlay",
            timeControlStatus: "playing",
            currentTimeSec: 12.5,
            durationSec: 300,
            appState: .active
        )
        let external = NativeCastExternalPlaybackChange(
            active: true,
            trigger: "property_change",
            currentTimeSec: 12.5,
            audioRouteOutputs: ["AirPlay"],
            playerStatus: "readyToPlay",
            timeControlStatus: "playing",
            appState: .active
        )
        let seek = try NativeCastSeekResult(
            seekID: "SEEK-OLD",
            requestedTimeSec: 120,
            actualTimeSec: 120,
            outcome: .cancelled,
            elapsedMs: 240,
            timeControlStatus: "playing",
            cancellationReason: "superseded_by_newer_seek"
        )

        let events: [NativeCastEvent] = [
            .sourceClassified(identity, source),
            .stateChanged(identity, state),
            .externalPlaybackActive(identity, external),
            .seekResult(identity, seek)
        ]

        for event in events {
            let line = event.serializedLine(timestamp: Date(timeIntervalSince1970: 1_800_000_000))
            XCTAssertTrue(line.hasSuffix("\n"))
            XCTAssertEqual(line.filter { $0 == "\n" }.count, 1)
            XCTAssertTrue(line.contains("schemaVersion=1"))
            XCTAssertTrue(line.contains("session=1F9994AE"))
            XCTAssertTrue(line.contains("testRunID=TEST-A"))
            XCTAssertTrue(line.contains("castSessionID=CAST-A"))
            XCTAssertFalse(line.contains("secret-value"))
            XCTAssertFalse(line.contains("?token="))
        }
    }

    func testTelemetryEscapesUntrustedValuesAndKeepsAudioRouteArrayOnOneField() throws {
        let hostile = "reason with spaces=and\nnew\rline☃"
        let state = try NativeCastStateChange(
            fromState: .playing,
            toState: .failed,
            playerStatus: "failed",
            itemStatus: "failed",
            timeControlStatus: "paused",
            appState: .active,
            reason: hostile,
            error: NativeCastErrorInfo(domain: "Domain With=Equals\nAndCR\r☃", code: -42)
        )
        let stateLine = NativeCastEvent.stateChanged(identity, state)
            .serializedLine(timestamp: Date(timeIntervalSince1970: 1_800_000_000))
        XCTAssertTrue(stateLine.contains("reason=reason%20with%20spaces%3Dand%0Anew%0Dline"))
        XCTAssertTrue(stateLine.contains("errorDomain=Domain%20With%3DEquals%0AAndCR%0D"))
        XCTAssertTrue(stateLine.contains("errorCode=-42"))
        XCTAssertEqual(stateLine.filter { $0 == "\n" }.count, 1)

        let seek = try NativeCastSeekResult(
            seekID: "SEEK-HOSTILE",
            requestedTimeSec: 30,
            actualTimeSec: nil,
            outcome: .cancelled,
            elapsedMs: 10,
            timeControlStatus: "waiting",
            cancellationReason: "cancelled because=overlap\nsecond line\rthird"
        )
        let seekLine = NativeCastEvent.seekResult(identity, seek)
            .serializedLine(timestamp: Date(timeIntervalSince1970: 1_800_000_000))
        XCTAssertTrue(seekLine.contains("cancellationReason=cancelled%20because%3Doverlap%0Asecond%20line%0Dthird"))
        XCTAssertEqual(seekLine.filter { $0 == "\n" }.count, 1)

        let external = NativeCastExternalPlaybackChange(
            active: false,
            trigger: "property change",
            audioRouteOutputs: ["Speaker", "AirPlay", "Living Room=TV\n"],
            playerStatus: "ready",
            timeControlStatus: "paused",
            appState: .active
        )
        let externalLine = NativeCastEvent.externalPlaybackActive(identity, external)
            .serializedLine(timestamp: Date(timeIntervalSince1970: 1_800_000_000))
        XCTAssertTrue(externalLine.contains("audioRouteOutputs=AirPlay,Living%20Room%3DTV%0A,Speaker"))
        XCTAssertFalse(externalLine.contains("audioRouteOutputs=AirPlay, Living"))
        XCTAssertEqual(externalLine.filter { $0 == "\n" }.count, 1)

        // Every whitespace-delimited token after the event header must remain key=value.
        for line in [stateLine, seekLine, externalLine] {
            let fields = line.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: " ")
            XCTAssertTrue(fields.dropFirst(2).allSatisfy { $0.contains("=") })
        }
    }

    func testBackgroundStateDoesNotInventPausedPlayerState() throws {
        let state = try NativeCastStateChange(
            fromState: .playing,
            toState: .playing,
            playerStatus: "readyToPlay",
            itemStatus: "readyToPlay",
            timeControlStatus: "playing",
            appState: .background,
            reason: "app_did_enter_background"
        )

        let line = NativeCastEvent.stateChanged(identity, state)
            .serializedLine(timestamp: Date(timeIntervalSince1970: 1_800_000_000))

        XCTAssertTrue(line.contains("toState=playing"))
        XCTAssertTrue(line.contains("appState=background"))
        XCTAssertTrue(line.contains("reason=app_did_enter_background"))
    }

    func testExternalPlaybackTransitionIsLoggedBothDirections() {
        func event(active: Bool) -> String {
            let value = NativeCastExternalPlaybackChange(
                active: active,
                trigger: "property_change",
                audioRouteOutputs: ["AirPlay"],
                playerStatus: "readyToPlay",
                timeControlStatus: "playing",
                appState: .active
            )
            return NativeCastEvent.externalPlaybackActive(identity, value)
                .serializedLine(timestamp: Date(timeIntervalSince1970: 1_800_000_000))
        }

        XCTAssertTrue(event(active: true).contains("active=true"))
        XCTAssertTrue(event(active: false).contains("active=false"))
    }

    func testOverlappingSeekIsCancelledAndNewSeekCanComplete() throws {
        let superseded = try NativeCastSeekResult(
            seekID: "SEEK-1",
            requestedTimeSec: 900,
            actualTimeSec: 120,
            outcome: .cancelled,
            elapsedMs: 120,
            timeControlStatus: "playing",
            cancellationReason: "superseded_by_newer_seek"
        )
        let completed = try NativeCastSeekResult(
            seekID: "SEEK-2",
            requestedTimeSec: 180,
            actualTimeSec: 180,
            outcome: .completed,
            elapsedMs: 540,
            timeControlStatus: "playing"
        )

        let cancelledLine = NativeCastEvent.seekResult(identity, superseded)
            .serializedLine(timestamp: Date(timeIntervalSince1970: 1_800_000_000))
        let completedLine = NativeCastEvent.seekResult(identity, completed)
            .serializedLine(timestamp: Date(timeIntervalSince1970: 1_800_000_000))

        XCTAssertTrue(cancelledLine.contains("finished=false"))
        XCTAssertTrue(cancelledLine.contains("result=cancelled"))
        XCTAssertTrue(cancelledLine.contains("cancellationReason=superseded_by_newer_seek"))
        XCTAssertTrue(completedLine.contains("finished=true"))
        XCTAssertTrue(completedLine.contains("result=completed"))
    }

    func testFailureStatesAndInterruptedSeeksRequireErrorDetails() {
        XCTAssertThrowsError(try NativeCastStateChange(
            fromState: .playing,
            toState: .failed,
            playerStatus: "failed",
            itemStatus: "failed",
            timeControlStatus: "paused",
            appState: .active
        ))

        XCTAssertThrowsError(try NativeCastSeekResult(
            seekID: "SEEK-INTERRUPTED",
            requestedTimeSec: 60,
            actualTimeSec: nil,
            outcome: .interrupted,
            elapsedMs: 200,
            timeControlStatus: "waiting"
        ))
    }
}
