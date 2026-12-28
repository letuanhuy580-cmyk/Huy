# FloatWeb Native Cast POC — Stage 1

This branch is intentionally separate from the shipping browser and from Claude's work.

## Scope

Stage 1 contains only the typed telemetry contract and fail-closed source classifier. It does not add an AVPlayer screen, alter the WKWebView player, modify page remote-playback policy, proxy media, or create an AVPlayer instance.

The four events are:

- `native_cast.source_classified`
- `native_cast.state_changed`
- `native_cast.external_playback_active`
- `native_cast.seek_result`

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
- `blob:`, ManagedMediaSource/MSE, unknown permission, and explicit page denial fail closed. Rejection must occur before a caller creates AVPlayer.

## Verify

Run:

```sh
swift test --package-path native-cast-poc
```

The package is Foundation-only so the contract and classifier can be tested on a macOS runner before adding UIKit/AVFoundation UI code.
