# FloatWeb diagnostic source mirror

The IPA build does **not** compile these mirror files directly. The authoritative app source is restored by the workflow from the seven chunks in `floatweb-ui-source/`.

After restoration, the workflow extracts `scripts/floatweb/patch_observer_bundle.tar.gz.b64` and runs `patch_observer_build.py` against the restored `AirPlayDiagnostics.swift` and `AirPlayDiagnosticsTestViewController.swift` files before XcodeGen and compilation.

Keep this directory as a readable reference only. Changes intended for the IPA must be implemented in the build-time patcher and validated against the restored source; editing a mirror file alone does not affect the app artifact.
