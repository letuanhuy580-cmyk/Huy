import UIKit
import AVKit
import AVFoundation

/// Plays the page's stream in the system player, which sends picture and sound over AirPlay.
/// First choice is through the phone (HLSProxyServer); the fallback lets the TV load it itself.
final class CastViewController: UIViewController {
    private enum Delivery: String {
        case throughPhone
        case direct
    }

    var onClose: (() -> Void)?
    var onExternalPlaybackChanged: ((Bool) -> Void)?

    private let stream: CastStream
    private let player = AVPlayer()
    private let playerController = AVPlayerViewController()
    private let routePicker = AVRoutePickerView()
    private let hintLabel = UILabel()
    private var proxy: HLSProxyServer?
    private var proxyEntryURL: URL?
    private var activeMSEInitializationName: String?
    private var methods: [Delivery] = []
    private var methodIndex = 0
    private var attempt = 0
    private var resumeAt: Double
    private var didSeek = false
    private var isTornDown = false
    private var lastConfirmedExternalPlaybackActive = false
    private var hasActivatedExternalPlayback = false
    private var externalConfirmationWorkItem: DispatchWorkItem?
    private var externalObservation: NSKeyValueObservation?
    private var timeControlObservation: NSKeyValueObservation?
    private var itemObservation: NSKeyValueObservation?

    init(stream: CastStream, startTime: Double) {
        self.stream = stream
        self.resumeAt = startTime.isFinite ? max(startTime, 0) : 0
        self.activeMSEInitializationName = Self.initializationMapName(in: stream.playlistText ?? "")
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override var preferredStatusBarStyle: UIStatusBarStyle { .lightContent }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        BrowserFontManager.apply(to: view)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        // Keep the browser video visible underneath while the native AirPlay player loads.
        view.backgroundColor = .clear
        view.isOpaque = false
        configureInterface()
        activateCastAudioSession()

        player.allowsExternalPlayback = true
        player.usesExternalPlaybackWhileExternalScreenIsActive = true
        // Keep the native attempt silent on the phone until AirPlay is really active.
        // The original WKWebView video remains the audio fallback while connection is pending.
        player.isMuted = true
        playerController.player = player
        observePlayer()

        if stream.isHLS && HLSProxyServer.localAddress() != nil { methods.append(.throughPhone) }
        if stream.url != nil { methods.append(.direct) }
        AirPlayDiagnostics.shared.record(event: "cast.opened", fields: [
            "hls": String(stream.isHLS),
            "host": stream.url?.host ?? "local",
            "wifi": String(HLSProxyServer.localAddress() != nil)
        ])
        playCurrentMethod()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        // A locked phone can stop the local server the TV is loading from.
        UIApplication.shared.isIdleTimerDisabled = true
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if isBeingDismissed { tearDown() }
    }

    // MARK: - Interface

    private func configureInterface() {
        let closeButton = UIButton(type: .system)
        closeButton.setImage(UIImage(systemName: "xmark"), for: .normal)
        closeButton.tintColor = .white
        closeButton.accessibilityLabel = "Đóng"
        closeButton.addTarget(self, action: #selector(close), for: .touchUpInside)

        let titleLabel = UILabel()
        titleLabel.text = "Truyền lên TV"
        titleLabel.textColor = .white
        titleLabel.font = .preferredFont(forTextStyle: .headline)
        titleLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)

        let switchButton = UIButton(type: .system)
        switchButton.setTitle("Đổi cách phát", for: .normal)
        switchButton.tintColor = FloatWebTheme.cyan
        switchButton.addTarget(self, action: #selector(switchMethod), for: .touchUpInside)

        routePicker.tintColor = .white
        routePicker.activeTintColor = FloatWebTheme.cyan
        routePicker.prioritizesVideoDevices = true
        routePicker.accessibilityLabel = "Chọn TV AirPlay"

        // Keep the primary AirPlay picker on the LEFT so the instruction matches the visible control.
        let header = UIStackView(arrangedSubviews: [closeButton, routePicker, titleLabel, switchButton])
        header.axis = .horizontal
        header.alignment = .center
        header.spacing = 10

        hintLabel.textColor = FloatWebTheme.muted
        hintLabel.font = .preferredFont(forTextStyle: .footnote)
        hintLabel.textAlignment = .center
        hintLabel.numberOfLines = 0
        hintLabel.text = "Đang mở video…"

        addChild(playerController)
        let playerView: UIView = playerController.view
        playerView.backgroundColor = .clear
        playerView.isOpaque = false
        playerView.isHidden = true
        let subviews: [UIView] = [header, playerView, hintLabel]
        for subview in subviews {
            subview.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(subview)
        }
        playerController.didMove(toParent: self)

        let safe = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            header.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: 10),
            header.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -10),
            header.topAnchor.constraint(equalTo: safe.topAnchor, constant: 4),
            header.heightAnchor.constraint(equalToConstant: 48),
            closeButton.widthAnchor.constraint(equalToConstant: 44),
            routePicker.widthAnchor.constraint(equalToConstant: 44),
            routePicker.heightAnchor.constraint(equalToConstant: 44),

            playerView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            playerView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            playerView.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 4),
            playerView.bottomAnchor.constraint(equalTo: hintLabel.topAnchor, constant: -8),

            hintLabel.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: 16),
            hintLabel.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -16),
            hintLabel.bottomAnchor.constraint(equalTo: safe.bottomAnchor, constant: -8)
        ])
    }

    @objc private func close() {
        dismiss(animated: true)
    }

    @objc private func switchMethod() {
        guard methods.count > 1 else {
            hintLabel.text = "Video này chỉ có một cách phát."
            return
        }
        rememberPosition()
        methodIndex = methodIndex + 1 < methods.count ? methodIndex + 1 : 0
        let chosen = methods[methodIndex]
        playCurrentMethod()
        hintLabel.text = chosen == .direct ? "Đang thử: TV tự tải video." : "Đang thử: truyền qua iPhone."
    }

    private func updateHint() {
        let status = lastConfirmedExternalPlaybackActive
            ? "Đã xác nhận phát qua AirPlay."
            : "Chạm nút AirPlay ở BÊN TRÁI khung phát để chọn TV."
        hintLabel.text = status +
            "\nNếu video website bị ngắt, hãy mở Trung tâm điều khiển → Phản chiếu màn hình → chọn TV. " +
            "Cách này phản chiếu màn hình iPhone, phù hợp làm phương án dự phòng khi luồng AirPlay của website không ổn định."
    }

    // MARK: - Playback

    private func playCurrentMethod() {
        guard !isTornDown else { return }
        cancelPendingExternalConfirmation()
        if lastConfirmedExternalPlaybackActive {
            lastConfirmedExternalPlaybackActive = false
            player.isMuted = true
            onExternalPlaybackChanged?(false)
        }
        attempt += 1
        didSeek = false
        itemObservation = nil
        player.replaceCurrentItem(with: nil)
        // Do not cover the still-playing WKWebView with an empty AVPlayer surface.
        playerController.view.isHidden = true
        guard methods.indices.contains(methodIndex) else {
            hintLabel.text = stream.url == nil && HLSProxyServer.localAddress() == nil
                ? "Cần kết nối Wi-Fi chung với TV để truyền video này."
                : "Chưa phát được video này. Vào Cài đặt › Nhật ký AirPlay và gửi log để sửa tiếp."
            return
        }
        hintLabel.text = "Đang mở video…"
        switch methods[methodIndex] {
        case .throughPhone: playThroughPhone(attempt: attempt)
        case .direct: playDirect(attempt: attempt)
        }
    }

    private func playThroughPhone(attempt current: Int) {
        let server = proxy ?? HLSProxyServer(context: stream.context, capturedPlaylists: stream.capturedPlaylists)
        proxy = server
        server.start { [weak self] result in
            DispatchQueue.main.async {
                guard let self, current == self.attempt else { return }
                guard case .success = result,
                      let host = HLSProxyServer.localAddress(),
                      let url = server.entryURL(for: self.stream, host: host) else {
                    self.tryNextMethod(reason: "local_server_unavailable")
                    return
                }
                self.proxyEntryURL = url
                self.load(AVURLAsset(url: url), attempt: current)
            }
        }
    }

    private func playDirect(attempt current: Int) {
        guard let url = stream.url else {
            tryNextMethod(reason: "no_address")
            return
        }
        var headers = stream.context.headers(for: url, includePageHeaders: true)
        headers["Cookie"] = nil
        // The header key is not documented, but it is the only way to give AVPlayer the page's referrer.
        let options: [String: Any] = [
            AVURLAssetHTTPCookiesKey: stream.context.cookies,
            "AVURLAssetHTTPHeaderFieldsKey": headers
        ]
        load(AVURLAsset(url: url, options: options), attempt: current)
    }

    private func load(_ asset: AVURLAsset, attempt current: Int) {
        let item = AVPlayerItem(asset: asset)
        itemObservation = item.observe(\.status, options: [.new]) { [weak self] observed, _ in
            DispatchQueue.main.async { self?.statusChanged(of: observed, attempt: current) }
        }
        player.replaceCurrentItem(with: item)
        player.play()
        DispatchQueue.main.asyncAfter(deadline: .now() + 20) { [weak self, weak item] in
            guard let self, let item, current == self.attempt, item.status == .unknown else { return }
            self.tryNextMethod(reason: "timeout")
        }
    }

    private func statusChanged(of item: AVPlayerItem, attempt current: Int) {
        guard current == attempt, methods.indices.contains(methodIndex) else { return }
        switch item.status {
        case .readyToPlay:
            playerController.view.isHidden = false
            AirPlayDiagnostics.shared.record(event: "cast.ready", fields: ["method": methods[methodIndex].rawValue])
            if !didSeek && !item.duration.isIndefinite && resumeAt > 3 {
                didSeek = true
                player.seek(to: CMTime(seconds: resumeAt, preferredTimescale: 600))
            }
            refreshExternalPlaybackState(reason: "item_ready")
        case .failed:
            playerController.view.isHidden = true
            recordPlayerFailure(item.error, item: item, source: "item_status_failed")
            tryNextMethod(reason: describe(item.error))
        default:
            break
        }
    }

    private func tryNextMethod(reason: String) {
        guard methods.indices.contains(methodIndex) else { return }
        AirPlayDiagnostics.shared.record(event: "cast.method_failed", fields: [
            "method": methods[methodIndex].rawValue,
            "reason": reason
        ])
        rememberPosition()
        methodIndex += 1
        playCurrentMethod()
    }

    private func rememberPosition() {
        let seconds = player.currentTime().seconds
        if seconds.isFinite && seconds > 3 { resumeAt = seconds }
    }

    private func describe(_ error: Error?) -> String {
        guard let error = error as NSError? else { return "unknown" }
        let detail = error.localizedDescription
            .replacingOccurrences(of: "\n", with: " ")
            .prefix(120)
        return "\(error.domain) \(error.code) \(detail)"
    }

    // MARK: - Observers

    private func observePlayer() {
        externalObservation = player.observe(\.isExternalPlaybackActive, options: [.initial, .new]) { [weak self] _, _ in
            DispatchQueue.main.async { self?.refreshExternalPlaybackState(reason: "external_playback_kvo") }
        }
        timeControlObservation = player.observe(\.timeControlStatus, options: [.initial, .new]) { [weak self] _, _ in
            DispatchQueue.main.async { self?.refreshExternalPlaybackState(reason: "time_control_kvo") }
        }
        NotificationCenter.default.addObserver(self, selector: #selector(audioRouteChanged(_:)),
                                               name: AVAudioSession.routeChangeNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(playbackFailed(_:)),
                                               name: .AVPlayerItemFailedToPlayToEndTime, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(errorLogged(_:)),
                                               name: .AVPlayerItemNewErrorLogEntry, object: nil)
    }

    @objc private func audioRouteChanged(_ notification: Notification) {
        refreshExternalPlaybackState(reason: "audio_route_changed")
    }

    /// A raw AVPlayer external-playback flag is not enough. Require a stable, ready,
    /// actively-playing external route before pausing the browser's video.
    private func refreshExternalPlaybackState(reason: String) {
        guard !isTornDown else { return }
        let outputs = AVAudioSession.sharedInstance().currentRoute.outputs
        let outputNames = outputs.map { $0.portType.rawValue }.joined(separator: ",")
        let hasAirPlayAudioRoute = outputs.contains { $0.portType == .airPlay }
        let itemReady = player.currentItem?.status == .readyToPlay
        let isPlaying = player.timeControlStatus == .playing
        let rawExternalPlayback = player.isExternalPlaybackActive
        let confirmed = rawExternalPlayback && hasAirPlayAudioRoute && itemReady && isPlaying

        AirPlayDiagnostics.shared.record(event: "cast.external_playback_check", fields: [
            "rawActive": String(rawExternalPlayback),
            "confirmed": String(confirmed),
            "stableActive": String(lastConfirmedExternalPlaybackActive),
            "airPlayAudioRoute": String(hasAirPlayAudioRoute),
            "itemReady": String(itemReady),
            "playing": String(isPlaying),
            "outputs": outputNames.isEmpty ? "none" : outputNames,
            "reason": reason
        ])

        if confirmed {
            scheduleExternalPlaybackConfirmation()
        } else {
            cancelPendingExternalConfirmation()
            if lastConfirmedExternalPlaybackActive {
                lastConfirmedExternalPlaybackActive = false
                player.isMuted = true
                onExternalPlaybackChanged?(false)
            }
        }

        // Do not hand audio away on a transient KVO state that may immediately fail.
        player.isMuted = !lastConfirmedExternalPlaybackActive
        updateHint()
    }

    private func scheduleExternalPlaybackConfirmation() {
        guard !lastConfirmedExternalPlaybackActive, externalConfirmationWorkItem == nil else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self, !self.isTornDown else { return }
            self.externalConfirmationWorkItem = nil
            let outputs = AVAudioSession.sharedInstance().currentRoute.outputs
            let hasAirPlayAudioRoute = outputs.contains { $0.portType == .airPlay }
            let ready = self.player.currentItem?.status == .readyToPlay
            let playing = self.player.timeControlStatus == .playing
            let active = self.player.isExternalPlaybackActive
            let stable = active && hasAirPlayAudioRoute && ready && playing

            AirPlayDiagnostics.shared.record(event: "cast.external_playback_stability_check", fields: [
                "stable": String(stable),
                "rawActive": String(active),
                "airPlayAudioRoute": String(hasAirPlayAudioRoute),
                "itemReady": String(ready),
                "playing": String(playing)
            ])

            guard stable else {
                self.refreshExternalPlaybackState(reason: "stability_check_failed")
                return
            }

            self.lastConfirmedExternalPlaybackActive = true
            self.hasActivatedExternalPlayback = true
            self.player.isMuted = false
            self.onExternalPlaybackChanged?(true)
            self.updateHint()
        }
        externalConfirmationWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.25, execute: work)
    }

    private func cancelPendingExternalConfirmation() {
        externalConfirmationWorkItem?.cancel()
        externalConfirmationWorkItem = nil
    }

    @objc private func playbackFailed(_ notification: Notification) {
        let item = notification.object as? AVPlayerItem
        let error = notification.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error
        DispatchQueue.main.async {
            guard let item, item === self.player.currentItem else { return }
            self.recordPlayerFailure(error ?? item.error, item: item, source: "failed_to_play_to_end")
            self.tryNextMethod(reason: self.describe(error ?? item.error))
        }
    }

    private func recordPlayerFailure(_ error: Error?, item: AVPlayerItem, source: String) {
        guard let error = error as NSError? else { return }
        let underlying = error.userInfo[NSUnderlyingErrorKey] as? NSError
        let classification: String
        if underlying?.domain == "NSOSStatusErrorDomain" && underlying?.code == -12911 {
            classification = "videotoolbox_video_decoder_malfunction"
        } else if underlying?.domain == "NSOSStatusErrorDomain" && underlying?.code == -12909 {
            classification = "videotoolbox_video_decoder_bad_data"
        } else {
            classification = "avfoundation_or_other_media_error"
        }
        AirPlayDiagnostics.shared.record(event: "cast.player_error_detail", fields: [
            "source": source,
            "domain": error.domain,
            "code": String(error.code),
            "classification": classification,
            "description": error.localizedDescription,
            "failureReason": error.localizedFailureReason ?? "none",
            "recoverySuggestion": error.localizedRecoverySuggestion ?? "none",
            "underlyingDomain": underlying?.domain ?? "none",
            "underlyingCode": underlying.map { String($0.code) } ?? "none",
            "itemStatus": String(item.status.rawValue),
            "bufferEmpty": String(item.isPlaybackBufferEmpty),
            "bufferFull": String(item.isPlaybackBufferFull),
            "likelyToKeepUp": String(item.isPlaybackLikelyToKeepUp),
            "externalPlaybackActive": String(player.isExternalPlaybackActive)
        ])
    }

    @objc private func errorLogged(_ notification: Notification) {
        guard let item = notification.object as? AVPlayerItem,
              let entry = item.errorLog()?.events.last else { return }
        let uriHost = URLComponents(string: entry.uri ?? "")?.host ?? "none"
        AirPlayDiagnostics.shared.record(event: "cast.player_error", fields: [
            "status": String(entry.errorStatusCode),
            "domain": entry.errorDomain,
            "comment": entry.errorComment ?? "none",
            "uriHost": uriHost
        ])
    }

    // MARK: - Audio session and teardown

    private func activateCastAudioSession() {
        let session = AVAudioSession.sharedInstance()
        // Use the default route-sharing policy with mixing. AVRoutePickerView changes the
        // selected video route when the user chooses a TV; do not force longFormVideo before
        // selection, which can interrupt the WebView's still-playing fallback.
        try? session.setCategory(
            .playback,
            mode: .moviePlayback,
            options: [.mixWithOthers, .allowAirPlay]
        )
        try? session.setActive(true)
        AirPlayDiagnostics.shared.logSessionSnapshot(reason: "cast_opened")
    }

    /// Restore the browser's playback/mixing behavior after the cast screen closes.
    private func restoreBrowserAudioSession() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(
            .playback,
            mode: .moviePlayback,
            options: [.mixWithOthers, .allowAirPlay]
        )
        try? session.setActive(true)
    }

    /// Refresh a page-captured HLS playlist while the stream is live.
    func updateCapturedPlaylists(_ playlists: [String: String]) {
        proxy?.updateCapturedPlaylists(playlists)
    }

    /// Publish newly captured MSE fragments to the active local HLS playlist.
    /// When the website swaps MediaSource/SourceBuffer, the existing AVPlayerItem
    /// has already decoded against the previous initialization segment. Some
    /// AVFoundation/VideoToolbox paths fail after an in-place HLS EXT-X-MAP
    /// discontinuity, so start a fresh item against the updated live playlist.
    func updateLocalHLS(_ content: MSELocalHLSContent) {
        proxy?.updateLocalHLS(content)

        guard let nextInitialization = Self.initializationMapName(in: content.playlistText) else {
            return
        }
        guard let previousInitialization = activeMSEInitializationName else {
            activeMSEInitializationName = nextInitialization
            return
        }
        guard nextInitialization != previousInitialization else { return }
        activeMSEInitializationName = nextInitialization

        guard !isTornDown,
              methods.indices.contains(methodIndex),
              methods[methodIndex] == .throughPhone,
              let url = proxyEntryURL else {
            AirPlayDiagnostics.shared.record(event: "cast.mse_source_generation_reload_deferred", fields: [
                "previousInitialization": previousInitialization,
                "initialization": nextInitialization,
                "reason": "through_phone_player_not_active"
            ])
            return
        }

        let previousAttempt = attempt
        attempt += 1
        let currentAttempt = attempt
        cancelPendingExternalConfirmation()
        itemObservation = nil
        didSeek = false
        // A replacement MediaSource restarts its time domain; do not seek the
        // new item to the old AVPlayer timeline.
        resumeAt = 0

        let outputs = AVAudioSession.sharedInstance().currentRoute.outputs
            .map { $0.portType.rawValue }.joined(separator: ",")
        AirPlayDiagnostics.shared.record(event: "cast.mse_source_generation_player_reload", fields: [
            "previousInitialization": previousInitialization,
            "initialization": nextInitialization,
            "previousAttempt": String(previousAttempt),
            "attempt": String(currentAttempt),
            "externalPlaybackActive": String(player.isExternalPlaybackActive),
            "outputs": outputs.isEmpty ? "none" : outputs,
            "samePlayerInstance": "true"
        ])
        load(AVURLAsset(url: url), attempt: currentAttempt)
    }

    private static func initializationMapName(in playlist: String) -> String? {
        for line in playlist.components(separatedBy: .newlines) {
            guard line.hasPrefix("#EXT-X-MAP:"),
                  let start = line.range(of: "URI=\""),
                  let end = line.range(of: "\"", range: start.upperBound..<line.endIndex) else {
                continue
            }
            let value = String(line[start.upperBound..<end.lowerBound])
            if value.hasPrefix("mse-init-") && value.hasSuffix(".mp4") {
                return value
            }
        }
        return nil
    }

    func relayDidFail(reason: String) {
        hintLabel.text = "Luồng video không thể tiếp tục: \(reason)"
        AirPlayDiagnostics.shared.record(event: "cast.mse_relay_ui_failure", fields: [
            "reason": reason
        ])
    }

    private func tearDown() {
        guard !isTornDown else { return }
        isTornDown = true
        attempt += 1
        NotificationCenter.default.removeObserver(self)
        cancelPendingExternalConfirmation()
        externalObservation = nil
        timeControlObservation = nil
        itemObservation = nil
        player.pause()
        player.replaceCurrentItem(with: nil)
        proxy?.stop()
        proxy = nil
        UIApplication.shared.isIdleTimerDisabled = false
        restoreBrowserAudioSession()
        AirPlayDiagnostics.shared.record(event: "cast.closed")
        onClose?()
    }
}
