# FloatWeb Native Cast POC — Stage 2

This branch is intentionally separate from the shipping browser, the Build #57/#62 baselines, the #89 telemetry branch, and Claude's work.

## Scope

Stage 2 adds a feature-flagged native AVPlayer coordinator and connects the existing lifecycle-safe KVO observer to `AVPlayer.isExternalPlaybackActive`. The default feature flag is off. When disabled, the coordinator is a no-op: it does not create an AVPlayer, start KVO, or access AVAudioSession.

## Locked telemetry v1 schema

The coordinator uses only the existing four event names; it does not introduce alternate session event names:

- `native_cast.source_classified`
- `native_cast.state_changed`
- `native_cast.external_playback_active`
- `native_cast.seek_result`

Every serialized event retains `schemaVersion=1`, `session`, `testRunID`, and `castSessionID`, with one physical ISO-8601 `key=value` line. The coordinator currently emits source classification, preparing/stopped state, and both external-playback transitions. Seek telemetry remains owned by the future seek implementation and is not fabricated by this stage.

No URL, query, token, cookie, authorization header, or media credential is passed to the telemetry serializer.

## Fail-closed source gate

`NativeCastCoordinator.start(probe:featureEnabled:)` calls `CastCapabilityClassifier` before constructing an `AVPlayerItem`. Only accepted direct HTTPS MP4/HLS probes with explicit provider permission and an applicable page policy proceed. `blob:`, ManagedMediaSource/MSE, unknown permission, explicit page denial, hostless URLs, and unsupported types remain rejected.

## Lifecycle

- The coordinator owns the AVPlayer and its KVO observer.
- Repeated start calls do not create another player or duplicate observation.
- Stop invalidates KVO before releasing the player.
- The observer generation check rejects callbacks queued by an earlier lifecycle.
- The external-playback event reports the AVPlayer property only. It is not proof that video frames reached a physical TV.
- The app-state provider is mandatory; production callers must inject real UIApplication state. Call recordAppLifecycleChange(reason:) for lifecycle/interruption notifications so state-change telemetry includes actual appState and a stable reason.
- No AVAudioSession configuration or route mutation is performed.

## Verification

Run:

```sh
swift test --package-path native-cast-poc
```

Unit tests cover disabled no-op, accepted start/stop, duplicate start, rejected source, external-playback transitions, and stale callbacks after stop/restart.

## Not included

No cast UI, no WebKit-player replacement, no local server, no stream extraction/proxying, no DRM or page-policy bypass, and no claim of successful TV video output. Real-device/TV acceptance tests A (direct MP4), B (direct HLS), C (background), and D (MSE/blob rejection) remain separate gates.
