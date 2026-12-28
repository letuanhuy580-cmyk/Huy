#!/usr/bin/env python3
from pathlib import Path
import sys

FILES = (
    "NativeCastTelemetry.swift",
    "CastCapabilityClassifier.swift",
    "NativeExternalPlaybackObservationAdapter.swift",
    "NativeExternalPlaybackKVOObserver.swift",
    "NativeCastCoordinator.swift",
    "NativeCastDiagnosticsPanelViewController.swift",
)

def replace_once(text: str, old: str, new: str, label: str) -> str:
    count = text.count(old)
    if count != 1:
        raise SystemExit(f"{label}: expected one anchor, found {count}")
    return text.replace(old, new, 1)

def patch_diagnostics(path: Path) -> None:
    s = path.read_text(encoding="utf-8")
    if "var sessionIdentifier: String { sessionID }" not in s:
        s = replace_once(s,
            '    private let sessionID = String(UUID().uuidString.prefix(8))\n',
            '    private let sessionID = String(UUID().uuidString.prefix(8))\n'
            '    var sessionIdentifier: String { sessionID }\n',
            "session identifier accessor")
    if "func recordNativeCastLine(_ serializedLine: String)" not in s:
        method = r'''    /// Validates schema-v1 identity and forwards native events through the shared serial logger.
    func recordNativeCastLine(_ serializedLine: String) {
        let tokens = serializedLine.split(whereSeparator: { $0.isWhitespace })
        var parsed: [String: String] = [:]
        for token in tokens {
            guard let split = token.firstIndex(of: "=") else { continue }
            parsed[String(token[..<split])] = String(token[token.index(after: split)...])
        }
        let events: Set<String> = [
            "native_cast.source_classified", "native_cast.state_changed",
            "native_cast.external_playback_active", "native_cast.seek_result"
        ]
        guard let event = parsed["event"], events.contains(event),
              parsed["schemaVersion"] == "1", parsed["session"] == sessionID,
              let runID = parsed["testRunID"], !runID.isEmpty else { return }
        lock.lock()
        let currentRun = activeTestRunID == runID
        lock.unlock()
        guard currentRun else { return }

        let allowed: Set<String> = [
            "schemaVersion", "testRunID", "castSessionID", "sourceKind", "sourceScheme",
            "sourceHost", "accepted", "classificationReason", "fromState", "toState",
            "playerStatus", "itemStatus", "timeControlStatus", "reasonForWaitingToPlay",
            "currentTimeSec", "durationSec", "appState", "reason", "errorDomain", "errorCode",
            "active", "trigger", "audioRouteOutputs", "seekID", "requestedTimeSec",
            "actualTimeSec", "finished", "result", "elapsedMs", "cancellationReason"
        ]
        var fields: [String: String] = [:]
        for (key, value) in parsed where allowed.contains(key) { fields[key] = value }
        record(event: event, fields: fields)
    }

'''
        s = replace_once(s, "    struct LogSnapshot {\n", method + "    struct LogSnapshot {\n", "native cast telemetry bridge")
    for marker in ("sessionIdentifier", "recordNativeCastLine", "activeTestRunID == runID", "record(event: event, fields: fields)"):
        if marker not in s:
            raise SystemExit(f"diagnostics verification missing {marker}")
    path.write_text(s, encoding="utf-8")

def patch_controller(path: Path) -> None:
    s = path.read_text(encoding="utf-8")
    if "private var testRunID: String?" not in s:
        raise SystemExit("observer patcher must add testRunID before Native Cast injection")
    if "private let nativeCastOptInSwitch = UISwitch()" not in s:
        s = replace_once(s, "    private var testRunID: String?\n",
            "    private var testRunID: String?\n"
            "    private let nativeCastOptInSwitch = UISwitch()\n"
            "    private var nativeCastPanel: NativeCastDiagnosticsPanelViewController?\n"
            "    private var nativeCastNavigationController: UINavigationController?\n",
            "native cast opt-in state")
    if "let nativeCastOptInRow = UIStackView" not in s:
        row = r'''        let nativeCastTitle = UILabel()
        nativeCastTitle.text = "Native AVPlayer Cast · Debug"
        nativeCastTitle.font = .systemFont(ofSize: 13, weight: .semibold)
        nativeCastTitle.numberOfLines = 2
        nativeCastOptInSwitch.isOn = false
        nativeCastOptInSwitch.accessibilityLabel = "Bật Native Cast Debug"
        nativeCastOptInSwitch.addTarget(self, action: #selector(nativeCastOptInChanged), for: .valueChanged)
        let nativeCastOptInRow = UIStackView(arrangedSubviews: [nativeCastTitle, nativeCastOptInSwitch])
        nativeCastOptInRow.translatesAutoresizingMaskIntoConstraints = false
        nativeCastOptInRow.axis = .horizontal
        nativeCastOptInRow.alignment = .center
        nativeCastOptInRow.distribution = .equalSpacing
        nativeCastOptInRow.spacing = 12

'''
        s = replace_once(s, "        webContainer.translatesAutoresizingMaskIntoConstraints = false\n", row + "        webContainer.translatesAutoresizingMaskIntoConstraints = false\n", "native cast opt-in layout")
        s = replace_once(s,
            "        view.addSubview(instructionLabel)\n        view.addSubview(webContainer)\n",
            "        view.addSubview(instructionLabel)\n        view.addSubview(nativeCastOptInRow)\n        view.addSubview(webContainer)\n",
            "native cast opt-in hierarchy")
        s = replace_once(s,
            "            webContainer.topAnchor.constraint(equalTo: instructionLabel.bottomAnchor, constant: 10),\n",
            "            nativeCastOptInRow.topAnchor.constraint(equalTo: instructionLabel.bottomAnchor, constant: 8),\n"
            "            nativeCastOptInRow.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 14),\n"
            "            nativeCastOptInRow.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -14),\n"
            "            nativeCastOptInRow.heightAnchor.constraint(greaterThanOrEqualToConstant: 44),\n"
            "            webContainer.topAnchor.constraint(equalTo: nativeCastOptInRow.bottomAnchor, constant: 8),\n",
            "native cast opt-in constraints")
    if "@objc private func nativeCastOptInChanged()" not in s:
        action = r'''    @objc private func nativeCastOptInChanged() {
        guard nativeCastOptInSwitch.isOn else {
            nativeCastPanel?.stopSession()
            nativeCastPanel = nil
            let nav = nativeCastNavigationController
            nativeCastNavigationController = nil
            nav?.dismiss(animated: true)
            AirPlayDiagnostics.shared.record(event: "diagnostics.native_cast.opt_in", fields: ["enabled": "false"])
            return
        }
        guard let testRunID, !testRunID.isEmpty else {
            nativeCastOptInSwitch.setOn(false, animated: true)
            AirPlayDiagnostics.shared.record(event: "diagnostics.native_cast.opt_in_rejected", fields: ["reason": "missing_test_run_id"])
            return
        }
        let panel = NativeCastDiagnosticsPanelViewController(
            testRunID: testRunID,
            isManagedMediaSource: mode == .mediaSource
        )
        panel.onClose = { [weak self] in
            guard let self else { return }
            self.nativeCastOptInSwitch.setOn(false, animated: true)
            self.nativeCastPanel = nil
            self.nativeCastNavigationController = nil
        }
        let nav = UINavigationController(rootViewController: panel)
        nav.modalPresentationStyle = .pageSheet
        nav.isModalInPresentation = false
        nativeCastPanel = panel
        nativeCastNavigationController = nav
        AirPlayDiagnostics.shared.record(event: "diagnostics.native_cast.opt_in", fields: ["enabled": "true"])
        present(nav, animated: true)
    }

'''
        s = replace_once(s, "    @objc private func modeChanged() {\n", action + "    @objc private func modeChanged() {\n", "native cast runtime opt-in action")
    for marker in ("nativeCastOptInSwitch.isOn = false", "@objc private func nativeCastOptInChanged()",
                   "nativeCastPanel?.stopSession()", "testRunID: testRunID", "isManagedMediaSource: mode == .mediaSource"):
        if marker not in s:
            raise SystemExit(f"controller verification missing {marker}")
    path.write_text(s, encoding="utf-8")

def main() -> None:
    if len(sys.argv) != 3:
        raise SystemExit("Usage: patch_native_cast_build.py APP_ROOT NATIVE_SOURCE_DIR")
    app_root, source_root = map(lambda x: Path(x).resolve(), sys.argv[1:])
    src = app_root / "Sources/FloatWebApp"
    diagnostics = src / "AirPlayDiagnostics.swift"
    controller = src / "AirPlayDiagnosticsTestViewController.swift"
    if not diagnostics.is_file() or not controller.is_file():
        raise SystemExit(f"authoritative app sources missing in {src}")
    missing = [name for name in FILES if not (source_root / name).is_file()]
    if missing:
        raise SystemExit("Native Cast source bundle incomplete: " + ", ".join(missing))
    dest = src / "NativeCast"
    dest.mkdir(parents=True, exist_ok=True)
    for name in FILES:
        incoming = (source_root / name).read_bytes()
        target = dest / name
        if target.exists() and target.read_bytes() != incoming:
            raise SystemExit(f"refusing to replace unexpected Native Cast source: {target}")
        target.write_bytes(incoming)
    patch_diagnostics(diagnostics)
    patch_controller(controller)
    print("Native Cast Debug harness injected into authoritative restored app source; both opt-in gates remain off by default.")

if __name__ == "__main__":
    main()
