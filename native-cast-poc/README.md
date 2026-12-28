# FloatWeb Native Cast POC — Stage 1

This branch is intentionally separate from the shipping browser and from Claude's work.

## Scope

Stage 1 contains only the typed telemetry contract, fail-closed source classifier, and a deterministic external-playback observation seam. It does not add an AVPlayer screen, alter the WKWebView player, modify page remote-playback policy, proxy media, install KVO, or create an AVPlayer instance.

## Locked conventions

- One physical log line per event, in the existing ISO-8601 + `key=value` format.
- Identity scopes remain separate: `session`, `testRunID`, `castSessionID`.
- The serializer accepts no source URL field. Only the parsed host may be recorded; missing or invalid hosts serialize as `sourceHost=`.
- Values are percent-escaped so spaces, equals signs, and line breaks cannot create extra parser fields or lines.
- `toState=failed` requires `errorDomain` and `errorCode`.
- Interrupted/cancelled seeks require error details or a `cancellationReason`.
- Player state and app lifecycle are separate. Moving the app to the background does not itself claim the player paused.
- Both transitions of `isExternalPlaybackActive` must be recorded. Audio route is supporting context only.
- Direct MP4/HLS sources are accepted only over HTTPS, with explicit provider permission and a page policy that permits external playback or is not applicable.
- `blob:`, ManagedMediaSource/MSE, unknown permission, explicit page denial, and hostless URLs fail closed. Rejection must occur before a caller creates AVPlayer.

## Stage 1.1 hardening

- Hostless HTTPS media candidates classify as `unsupported_or_unknown` and are rejected.
- Telemetry tests exercise spaces, equals signs, LF, CR, and non-ASCII characters in free-form values.
- Multiple audio route outputs remain a single comma-delimited, percent-escaped `audioRouteOutputs` value.

## Stage 1.2 observation seam

- `NativeExternalPlaybackStateProviding` exposes only the read-only external-playback boolean.
- `NativeExternalPlaybackObservationAdapter` reports the initial state and subsequent changes, suppressing duplicate values.
- A deterministic mock verifies `false → true → false`.
- This layer does not install KVO and does not infer video playback from `audioRouteOutputs`. A future iOS integration must bind the provider directly to `AVPlayer.isExternalPlaybackActive` and retain a separately testable seam.

## Verify

Run:

```sh
swift test --package-path native-cast-poc
```

The package is Foundation-only so the contract, classifier, and observation seam can be tested on a macOS runner before adding UIKit/AVFoundation integration.
