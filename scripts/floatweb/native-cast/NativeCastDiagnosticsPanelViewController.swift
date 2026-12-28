import AVFoundation
import AVFAudio
import AVKit
import UIKit

@MainActor
final class NativeCastDiagnosticsPanelViewController: UIViewController {
    private enum SourceMode: Int, Equatable {
        case directMP4, directHLS, gateD
    }

    var onClose: (() -> Void)?
    private let testRunID: String
    private let isManagedMediaSource: Bool
    private let sourceControl = UISegmentedControl(items: ["A · MP4", "B · HLS", "D · Blob/MSE"])
    private let playerContainer = UIView()
    private let routePicker = AVRoutePickerView(frame: .zero)
    private let startButton = UIButton(type: .system)
    private let stopButton = UIButton(type: .system)
    private let seekButton = UIButton(type: .system)
    private let statusLabel = UILabel()
    private var coordinator: NativeCastCoordinator?
    private var playerController: AVPlayerViewController?
    private var lifecycleTokens: [NSObjectProtocol] = []
    private var didNotifyClose = false

    init(testRunID: String, isManagedMediaSource: Bool) {
        self.testRunID = testRunID
        self.isManagedMediaSource = isManagedMediaSource
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "Native Cast Debug"
        view.backgroundColor = .systemBackground
        navigationItem.leftBarButtonItem = UIBarButtonItem(
            title: "Đóng", style: .done, target: self, action: #selector(closeTapped)
        )
        configureUI()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if isBeingDismissed || navigationController?.isBeingDismissed == true {
            stopSession()
            notifyClose()
        }
    }

    private func configureUI() {
        let stack = UIStackView()
        stack.axis = .vertical
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false

        let intro = UILabel()
        intro.numberOfLines = 0
        intro.font = .systemFont(ofSize: 13)
        intro.textColor = .secondaryLabel
        intro.text = "AVPlayer độc lập với WKWebView. A/B dùng nguồn HTTPS trực tiếp; D chỉ phân loại Blob/MSE và không thay đổi phiên đang chạy."

        sourceControl.selectedSegmentIndex = SourceMode.directMP4.rawValue
        sourceControl.addTarget(self, action: #selector(sourceChanged), for: .valueChanged)

        playerContainer.translatesAutoresizingMaskIntoConstraints = false
        playerContainer.backgroundColor = .black
        playerContainer.layer.cornerRadius = 12
        playerContainer.clipsToBounds = true
        playerContainer.heightAnchor.constraint(equalToConstant: 220).isActive = true

        routePicker.translatesAutoresizingMaskIntoConstraints = false
        routePicker.tintColor = .label
        routePicker.activeTintColor = .systemBlue
        routePicker.prioritizesVideoDevices = true
        NSLayoutConstraint.activate([
            routePicker.widthAnchor.constraint(equalToConstant: 48),
            routePicker.heightAnchor.constraint(equalToConstant: 44)
        ])

        styleButton(startButton, title: "Start Native Cast", action: #selector(startTapped))
        styleButton(stopButton, title: "Stop", action: #selector(stopTapped))
        styleButton(seekButton, title: "Seek +10s", action: #selector(seekTapped))
        seekButton.isEnabled = false

        let controls = UIStackView(arrangedSubviews: [routePicker, startButton, stopButton])
        controls.axis = .horizontal
        controls.alignment = .center
        controls.spacing = 8
        controls.distribution = .fill

        statusLabel.numberOfLines = 0
        statusLabel.font = .monospacedSystemFont(ofSize: 11, weight: .medium)
        statusLabel.textColor = .secondaryLabel
        statusLabel.text = "Runtime opt-in: ON · Chưa khởi tạo AVPlayer."

        [intro, sourceControl, playerContainer, controls, seekButton, statusLabel].forEach(stack.addArrangedSubview)
        let scroll = UIScrollView()
        scroll.alwaysBounceVertical = true
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(stack)
        view.addSubview(scroll)
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            scroll.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor),
            stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: 14),
            stack.leadingAnchor.constraint(equalTo: scroll.frameLayoutGuide.leadingAnchor, constant: 14),
            stack.trailingAnchor.constraint(equalTo: scroll.frameLayoutGuide.trailingAnchor, constant: -14),
            stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -18)
        ])
        updateStartTitle()
    }

    private func styleButton(_ button: UIButton, title: String, action: Selector) {
        button.setTitle(title, for: .normal)
        button.setTitleColor(.white, for: .normal)
        button.titleLabel?.font = .systemFont(ofSize: 13, weight: .semibold)
        button.backgroundColor = .systemBlue
        button.layer.cornerRadius = 9
        button.contentEdgeInsets = UIEdgeInsets(top: 10, left: 10, bottom: 10, right: 10)
        button.addTarget(self, action: action, for: .touchUpInside)
    }

    @objc private func sourceChanged() { updateStartTitle() }

    private func selectedMode() -> SourceMode {
        SourceMode(rawValue: sourceControl.selectedSegmentIndex) ?? .directMP4
    }

    private func updateStartTitle() {
        startButton.setTitle(selectedMode() == .gateD ? "Evaluate Gate D" : "Start Native Cast", for: .normal)
    }

    @objc private func startTapped() {
        let mode = selectedMode()
        if mode == .gateD { evaluateGateD() } else { startPlayback(mode) }
    }

    private func startPlayback(_ mode: SourceMode) {
        stopSession()
        let url: String
        let mime: String
        switch mode {
        case .directMP4:
            url = "https://interactive-examples.mdn.mozilla.net/media/cc0-videos/flower.mp4"
            mime = "video/mp4"
        case .directHLS:
            url = "https://test-streams.mux.dev/x36xhzz/x36xhzz.m3u8"
            mime = "application/vnd.apple.mpegurl"
        case .gateD:
            evaluateGateD()
            return
        }
        let native = makeCoordinator()
        let probe = NativeCastSourceProbe(
            candidateURL: url, mimeType: mime,
            providerPermission: .allowed, pagePolicy: .notApplicable
        )
        let result = native.start(probe: probe, featureEnabled: true)
        guard result == .started, let player = native.player else {
            coordinator = native
            statusLabel.text = "Start failed: \(result)"
            return
        }
        coordinator = native
        attach(player)
        installLifecycleObservers()
        player.play()
        seekButton.isEnabled = true
        statusLabel.text = mode == .directMP4 ? "A · MP4 started. Kiểm tra hình/tiếng trên TV." : "B · HLS started. Kiểm tra hình/tiếng trên TV."
    }

    private func evaluateGateD() {
        if coordinator == nil { coordinator = makeCoordinator() }
        guard let coordinator else { return }
        let originalPlayer = coordinator.player
        let originalItem = originalPlayer?.currentItem
        let probe = NativeCastSourceProbe(
            candidateURL: "blob:https://mse-test.invalid/opaque",
            isManagedMediaSource: isManagedMediaSource,
            providerPermission: .allowed,
            pagePolicy: .allowed
        )
        let result = coordinator.evaluateSource(probe)
        let playerPreserved = coordinator.player === originalPlayer
        let itemPreserved = coordinator.player?.currentItem === originalItem
        statusLabel.text = "D · accepted=\(result.accepted) reason=\(result.classificationReason) · samePlayer=\(playerPreserved) · sameItem=\(itemPreserved)"
    }

    private func makeCoordinator() -> NativeCastCoordinator {
        let identity = NativeCastIdentity(
            session: AirPlayDiagnostics.shared.sessionIdentifier,
            testRunID: testRunID,
            castSessionID: String(UUID().uuidString.prefix(8))
        )
        return NativeCastCoordinator(
            identity: identity,
            emitLine: { AirPlayDiagnostics.shared.recordNativeCastLine($0) },
            appState: {
                switch UIApplication.shared.applicationState {
                case .active: return .active
                case .inactive: return .inactive
                case .background: return .background
                @unknown default: return .inactive
                }
            }
        )
    }

    private func attach(_ player: AVPlayer) {
        let controller = AVPlayerViewController()
        controller.player = player
        controller.showsPlaybackControls = true
        addChild(controller)
        playerContainer.addSubview(controller.view)
        controller.view.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            controller.view.topAnchor.constraint(equalTo: playerContainer.topAnchor),
            controller.view.leadingAnchor.constraint(equalTo: playerContainer.leadingAnchor),
            controller.view.trailingAnchor.constraint(equalTo: playerContainer.trailingAnchor),
            controller.view.bottomAnchor.constraint(equalTo: playerContainer.bottomAnchor)
        ])
        controller.didMove(toParent: self)
        playerController = controller
    }

    private func installLifecycleObservers() {
        removeLifecycleObservers()
        let center = NotificationCenter.default
        let events: [(Notification.Name, String)] = [
            (UIApplication.didEnterBackgroundNotification, "UIApplication.didEnterBackground"),
            (UIApplication.willEnterForegroundNotification, "UIApplication.willEnterForeground"),
            (UIApplication.willResignActiveNotification, "UIApplication.willResignActive"),
            (UIApplication.didBecomeActiveNotification, "UIApplication.didBecomeActive")
        ]
        for (name, reason) in events {
            lifecycleTokens.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in self?.coordinator?.recordAppLifecycleChange(reason: reason) }
            })
        }
        lifecycleTokens.append(center.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: AVAudioSession.sharedInstance(), queue: .main
        ) { [weak self] notification in
            guard let raw = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                  let kind = AVAudioSession.InterruptionType(rawValue: raw) else { return }
            let reason = kind == .began ? "interruption_began" : "interruption_ended"
            Task { @MainActor [weak self] in self?.coordinator?.recordAppLifecycleChange(reason: reason) }
        })
    }

    private func removeLifecycleObservers() {
        lifecycleTokens.forEach(NotificationCenter.default.removeObserver)
        lifecycleTokens.removeAll()
    }

    @objc private func seekTapped() {
        guard let player = coordinator?.player else { return }
        let current = player.currentTime().seconds
        coordinator?.seek(to: (current.isFinite ? current : 0) + 10, seekID: String(UUID().uuidString.prefix(8)))
    }

    @objc private func stopTapped() { stopSession() }

    func stopSession() {
        coordinator?.stop()
        removeLifecycleObservers()
        playerController?.player = nil
        playerController?.willMove(toParent: nil)
        playerController?.view.removeFromSuperview()
        playerController?.removeFromParent()
        playerController = nil
        coordinator = nil
        seekButton.isEnabled = false
        statusLabel.text = "Stopped · AVPlayer detached."
    }

    @objc private func closeTapped() {
        stopSession()
        notifyClose()
        dismiss(animated: true)
    }

    private func notifyClose() {
        guard !didNotifyClose else { return }
        didNotifyClose = true
        onClose?()
        onClose = nil
    }
}
