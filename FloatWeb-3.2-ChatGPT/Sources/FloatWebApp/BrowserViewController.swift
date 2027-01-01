import UIKit
import WebKit
import AVKit
import AVFoundation
import MediaPlayer

final class BrowserViewController: UIViewController {
    private struct PendingMSECast {
        let captureID: String
        let webView: WKWebView
        let pageURL: URL
        let userAgent: String?
        let duration: Double
        let mediaID: String?
        let cookies: [HTTPCookie]
    }

    private let maxTabs = 12
    private let defaults = UserDefaults.standard
    private let homeURL = URL(string: "https://www.google.com")!
    private let zoomSteps: [CGFloat] = [0.75, 0.85, 1.0, 1.15, 1.3, 1.5, 1.75]
    private let disabledTint = UIColor.white.withAlphaComponent(0.3)

    private var tabs: [BrowserTab] = []
    private var activeTabID: UUID?
    private var trustedGestureTime: [ObjectIdentifier: TimeInterval] = [:]
    private var trustedGestureInPlayerTime: [ObjectIdentifier: TimeInterval] = [:]
    private var scriptProxies: [WeakScriptMessageHandler] = []
    private var remoteCommandsInstalled = false
    private var isEditingAddress = false
    private var observations: [NSKeyValueObservation] = []
    private var pendingAutoPiPWorkItem: DispatchWorkItem?
    private let streamRegistry = StreamRegistry()
    private var castController: CastViewController?
    private var mseCaptureStores: [String: MSECaptureStore] = [:]
    private var pendingMSECast: PendingMSECast?
    private var mseSubtitleGraceStarted = Set<String>()
    private var mseSubtitleGraceCompleted = Set<String>()
    private var activeMSECaptureID: String?
    private weak var activeMSECaptureWebView: WKWebView?

    private let backgroundGradient = CAGradientLayer()
    private let topRow = UIStackView()
    private let addressBar = GlassView(cornerRadius: 16)
    private let addressField = UITextField()
    private let securityIcon = UIImageView()
    private let reloadButton = UIButton(type: .system)
    private let routePicker = AVRoutePickerView()
    private let cancelButton = UIButton(type: .system)
    private let progressView = UIProgressView(progressViewStyle: .bar)
    private let webContainer = UIView()
    private let toolbar = GlassView(cornerRadius: 22)
    private let backButton = UIButton(type: .system)
    private let forwardButton = UIButton(type: .system)
    private let shareButton = UIButton(type: .system)
    private let libraryButton = UIButton(type: .system)
    private let tabsButton = UIButton(type: .system)
    private let menuButton = UIButton(type: .system)
    private let statusLabel = ToastLabel()

    private var activeTab: BrowserTab? {
        guard let id = activeTabID else { return nil }
        return tabs.first(where: { $0.id == id })
    }

    private var currentWebURL: URL? {
        guard let url = activeTab?.webView.url,
              ["http", "https"].contains(url.scheme?.lowercased() ?? "") else { return nil }
        return url
    }

    /// "Truyền ẩn: Có PiP" is the only mode in which FloatWeb asks for PiP by itself.
    private var autoPiPEnabled: Bool { HiddenAirPlayMode.current == .pip }

    private var pageZoom: CGFloat {
        let value = defaults.double(forKey: "floatweb.pageZoom")
        return value > 0 ? CGFloat(value) : 1
    }

    override var preferredStatusBarStyle: UIStatusBarStyle { .lightContent }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = FloatWebTheme.ink
        configureInterface()
        configureRemoteCommands()
        configureLifecycleObservers()
        AirPlayDiagnostics.shared.record(
            event: "setting.hidden_airplay_mode",
            fields: ["mode": HiddenAirPlayMode.current.rawValue]
        )
        restoreLastPage()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        backgroundGradient.frame = view.bounds
        BrowserFontManager.apply(to: view)
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    // MARK: - Interface

    private func configureInterface() {
        backgroundGradient.colors = [FloatWebTheme.ink.cgColor, FloatWebTheme.navy.cgColor]
        view.layer.insertSublayer(backgroundGradient, at: 0)

        webContainer.translatesAutoresizingMaskIntoConstraints = false
        webContainer.backgroundColor = UIColor.secondarySystemBackground
        webContainer.clipsToBounds = true

        statusLabel.translatesAutoresizingMaskIntoConstraints = false
        statusLabel.alpha = 0

        configureAddressBar()
        configureToolbar()

        view.addSubview(webContainer)
        view.addSubview(topRow)
        view.addSubview(toolbar)
        view.addSubview(statusLabel)

        let safe = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            topRow.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: 10),
            topRow.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -10),
            topRow.topAnchor.constraint(equalTo: safe.topAnchor, constant: 6),

            webContainer.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            webContainer.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            webContainer.topAnchor.constraint(equalTo: topRow.bottomAnchor, constant: 8),
            webContainer.bottomAnchor.constraint(equalTo: toolbar.topAnchor, constant: -8),

            toolbar.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: 10),
            toolbar.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -10),
            toolbar.bottomAnchor.constraint(equalTo: safe.bottomAnchor, constant: -4),
            toolbar.heightAnchor.constraint(equalToConstant: 50),

            statusLabel.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            statusLabel.bottomAnchor.constraint(equalTo: webContainer.bottomAnchor, constant: -12),
            statusLabel.leadingAnchor.constraint(greaterThanOrEqualTo: view.leadingAnchor, constant: 20),
            statusLabel.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor, constant: -20)
        ])

        updateControls()
    }

    private func configureAddressBar() {
        addressField.translatesAutoresizingMaskIntoConstraints = false
        addressField.borderStyle = .none
        addressField.textColor = .white
        addressField.tintColor = FloatWebTheme.cyan
        addressField.attributedPlaceholder = NSAttributedString(
            string: "Tìm kiếm hoặc nhập địa chỉ",
            attributes: [.foregroundColor: FloatWebTheme.muted]
        )
        addressField.autocorrectionType = .no
        addressField.autocapitalizationType = .none
        addressField.spellCheckingType = .no
        addressField.keyboardType = .webSearch
        addressField.keyboardAppearance = .dark
        addressField.returnKeyType = .go
        addressField.clearButtonMode = .whileEditing
        addressField.delegate = self
        addressField.font = UIFontMetrics(forTextStyle: .body)
            .scaledFont(for: .systemFont(ofSize: 16, weight: .medium), maximumPointSize: 22)
        addressField.adjustsFontForContentSizeCategory = true
        addressField.accessibilityLabel = "Địa chỉ website hoặc từ khóa tìm kiếm"

        securityIcon.translatesAutoresizingMaskIntoConstraints = false
        securityIcon.contentMode = .scaleAspectFit
        securityIcon.isAccessibilityElement = true

        configureButton(reloadButton, symbol: "arrow.clockwise", title: "Tải lại trang", action: #selector(reloadPage))
        reloadButton.tintColor = FloatWebTheme.muted
        reloadButton.setPreferredSymbolConfiguration(
            UIImage.SymbolConfiguration(pointSize: 15, weight: .semibold),
            forImageIn: .normal
        )

        progressView.translatesAutoresizingMaskIntoConstraints = false
        progressView.progressTintColor = FloatWebTheme.cyan
        progressView.trackTintColor = .clear
        progressView.isHidden = true

        let content = addressBar.contentView
        content.addSubview(securityIcon)
        content.addSubview(addressField)
        content.addSubview(reloadButton)
        content.addSubview(progressView)
        NSLayoutConstraint.activate([
            addressBar.heightAnchor.constraint(equalToConstant: 46),

            securityIcon.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 13),
            securityIcon.centerYAnchor.constraint(equalTo: content.centerYAnchor),
            securityIcon.widthAnchor.constraint(equalToConstant: 15),

            addressField.leadingAnchor.constraint(equalTo: securityIcon.trailingAnchor, constant: 8),
            addressField.trailingAnchor.constraint(equalTo: reloadButton.leadingAnchor, constant: -2),
            addressField.topAnchor.constraint(equalTo: content.topAnchor),
            addressField.bottomAnchor.constraint(equalTo: content.bottomAnchor),

            reloadButton.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -2),
            reloadButton.centerYAnchor.constraint(equalTo: content.centerYAnchor),
            reloadButton.widthAnchor.constraint(equalToConstant: 42),

            progressView.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            progressView.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            progressView.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            progressView.heightAnchor.constraint(equalToConstant: 2)
        ])

        routePicker.translatesAutoresizingMaskIntoConstraints = false
        routePicker.tintColor = .white
        routePicker.activeTintColor = FloatWebTheme.cyan
        routePicker.prioritizesVideoDevices = true
        routePicker.delegate = self
        routePicker.backgroundColor = FloatWebTheme.glassFill
        routePicker.layer.cornerRadius = 22
        routePicker.layer.borderWidth = 1
        routePicker.layer.borderColor = FloatWebTheme.glassStroke.cgColor
        routePicker.accessibilityLabel = "Chọn TV hoặc thiết bị AirPlay"
        routePicker.widthAnchor.constraint(equalToConstant: 44).isActive = true
        routePicker.heightAnchor.constraint(equalToConstant: 44).isActive = true

        cancelButton.setTitle("Huỷ", for: .normal)
        cancelButton.tintColor = FloatWebTheme.cyan
        cancelButton.isHidden = true
        cancelButton.setContentHuggingPriority(.required, for: .horizontal)
        cancelButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        cancelButton.addAction(UIAction { [weak self] _ in
            self?.addressField.resignFirstResponder()
        }, for: .touchUpInside)

        topRow.translatesAutoresizingMaskIntoConstraints = false
        topRow.axis = .horizontal
        topRow.alignment = .center
        topRow.spacing = 8
        topRow.addArrangedSubview(addressBar)
        topRow.addArrangedSubview(routePicker)
        topRow.addArrangedSubview(cancelButton)
    }

    private func configureToolbar() {
        configureButton(backButton, symbol: "chevron.backward", title: "Quay lại", action: #selector(goBack))
        configureButton(forwardButton, symbol: "chevron.forward", title: "Tiến", action: #selector(goForward))
        configureButton(shareButton, symbol: "square.and.arrow.up", title: "Chia sẻ", action: #selector(sharePage))
        configureButton(libraryButton, symbol: "book", title: "Dấu trang, lịch sử và tải về", action: #selector(showLibrary))
        configureButton(tabsButton, symbol: "square.on.square", title: "Quản lý tab", action: #selector(showTabs))
        configureButton(menuButton, symbol: "ellipsis.circle", title: "Menu", action: nil)

        tabsButton.titleLabel?.font = .systemFont(ofSize: 13, weight: .semibold)
        // Long press on the tab button.
        tabsButton.menu = UIMenu(children: [
            UIAction(title: "Tab mới", image: UIImage(systemName: "plus")) { [weak self] _ in
                self?.openNewTab()
            },
            UIAction(title: "Đóng tab hiện tại", image: UIImage(systemName: "xmark"), attributes: .destructive) { [weak self] _ in
                self?.closeActiveTab()
            }
        ])

        menuButton.menu = UIMenu(children: [
            UIDeferredMenuElement.uncached { [weak self] completion in
                completion(self?.menuElements() ?? [])
            }
        ])
        menuButton.showsMenuAsPrimaryAction = true
        menuButton.preferredMenuElementOrder = .fixed

        let stack = UIStackView(arrangedSubviews: [backButton, forwardButton, shareButton, libraryButton, tabsButton, menuButton])
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.axis = .horizontal
        stack.alignment = .center
        stack.distribution = .fillEqually
        toolbar.contentView.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: toolbar.contentView.leadingAnchor, constant: 4),
            stack.trailingAnchor.constraint(equalTo: toolbar.contentView.trailingAnchor, constant: -4),
            stack.topAnchor.constraint(equalTo: toolbar.contentView.topAnchor),
            stack.bottomAnchor.constraint(equalTo: toolbar.contentView.bottomAnchor)
        ])
    }

    private func configureButton(_ button: UIButton, symbol: String, title: String, action: Selector?) {
        button.translatesAutoresizingMaskIntoConstraints = false
        button.setImage(UIImage(systemName: symbol), for: .normal)
        button.setPreferredSymbolConfiguration(
            UIImage.SymbolConfiguration(pointSize: 19, weight: .medium),
            forImageIn: .normal
        )
        button.tintColor = .white
        button.accessibilityLabel = title
        if let action {
            button.addTarget(self, action: action, for: .touchUpInside)
        }
        button.heightAnchor.constraint(equalToConstant: 44).isActive = true
    }

    // MARK: - Web views and tabs

    private func makeWebView(configuration supplied: WKWebViewConfiguration? = nil) -> WKWebView {
        let configuration = supplied ?? WKWebViewConfiguration()
        configuration.allowsInlineMediaPlayback = true
        configuration.allowsAirPlayForMediaPlayback = true
        configuration.allowsPictureInPictureMediaPlayback = true
        configuration.mediaTypesRequiringUserActionForPlayback = .all

        if supplied == nil {
            let controller = WKUserContentController()
            let proxy = WeakScriptMessageHandler(owner: self)
            scriptProxies.append(proxy)
            controller.add(proxy, name: "floatWebTrustedGesture")
            controller.add(proxy, name: StreamSnifferScript.messageName)
            // First, so it sees the player's requests from the very start of the page.
            controller.addUserScript(WKUserScript(
                source: StreamSnifferScript.source,
                injectionTime: .atDocumentStart,
                forMainFrameOnly: false
            ))
            controller.addUserScript(WKUserScript(
                source: BrowserScripts.trustedGesture,
                injectionTime: .atDocumentStart,
                forMainFrameOnly: false
            ))
            controller.addUserScript(WKUserScript(
                source: BrowserScripts.autoPiP,
                injectionTime: .atDocumentStart,
                forMainFrameOnly: false
            ))
            controller.addUserScript(WKUserScript(
                source: VideoAirPlayScript.source,
                injectionTime: .atDocumentStart,
                forMainFrameOnly: false
            ))
            configuration.userContentController = controller
            controller.add(AirPlayDiagnostics.shared, name: AirPlayDiagnostics.messageName)
            controller.addUserScript(WKUserScript(
                source: AirPlayDiagnostics.mediaProbeScript,
                injectionTime: .atDocumentStart,
                forMainFrameOnly: false
            ))
            // Apply the same custom font inside cross-origin iframes and embedded players.
            controller.addUserScript(WKUserScript(
                source: BrowserFeatureStore.webFontBridgeScript,
                injectionTime: .atDocumentStart,
                forMainFrameOnly: false
            ))
        }

        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.allowsBackForwardNavigationGestures = true
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        webView.isOpaque = false
        webView.backgroundColor = UIColor.systemBackground
        webView.scrollView.backgroundColor = UIColor.systemBackground
        webView.pageZoom = pageZoom
        webView.translatesAutoresizingMaskIntoConstraints = false
        webContainer.addSubview(webView)
        NSLayoutConstraint.activate([
            webView.leadingAnchor.constraint(equalTo: webContainer.leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: webContainer.trailingAnchor),
            webView.topAnchor.constraint(equalTo: webContainer.topAnchor),
            webView.bottomAnchor.constraint(equalTo: webContainer.bottomAnchor)
        ])
        webView.isHidden = true
        let earlyTouch = EarlyTouchGestureRecognizer { [weak self, weak webView] in
            guard let self, let webView else { return }
            self.trustedGestureTime[ObjectIdentifier(webView)] = ProcessInfo.processInfo.systemUptime
        }
        webView.addGestureRecognizer(earlyTouch)
        let refresh = UIRefreshControl()
        refresh.addTarget(self, action: #selector(pullToRefresh(_:)), for: .valueChanged)
        webView.scrollView.refreshControl = refresh
        return webView
    }

    @discardableResult
    private func createTab(url: URL? = nil, configuration: WKWebViewConfiguration? = nil, shouldLoadURL: Bool = true) -> BrowserTab {
        let webView = makeWebView(configuration: configuration)
        let tab = BrowserTab(webView: webView)
        tab.lastURL = url
        tabs.append(tab)
        activate(tab)
        if shouldLoadURL, let url {
            webView.load(URLRequest(url: url, cachePolicy: .useProtocolCachePolicy, timeoutInterval: 30))
        } else if shouldLoadURL, configuration == nil {
            webView.load(URLRequest(url: homeURL))
        }
        return tab
    }

    private func activate(_ tab: BrowserTab) {
        activeTabID = tab.id
        for item in tabs { item.webView.isHidden = item.id != tab.id }
        tab.webView.superview?.bringSubviewToFront(tab.webView)
        updateAddress(for: tab)
        updateControls()
        observeActiveTab(tab)
        applyAutoPiPPreference(to: tab.webView)
        applyPageEnhancements(to: tab.webView)
    }

    private func observeActiveTab(_ tab: BrowserTab) {
        let webView = tab.webView
        observations = [
            webView.observe(\.isLoading, options: [.initial, .new]) { [weak self] _, _ in
                DispatchQueue.main.async { self?.refreshLoadingState() }
            },
            webView.observe(\.estimatedProgress, options: [.new]) { [weak self] _, _ in
                DispatchQueue.main.async { self?.refreshLoadingState() }
            },
            webView.observe(\.title, options: [.new]) { [weak self, weak tab] observed, _ in
                DispatchQueue.main.async {
                    tab?.title = observed.title ?? "Tab mới"
                    self?.updateControls()
                }
            },
            // Single-page sites change the address and history without a full navigation.
            webView.observe(\.url, options: [.new]) { [weak self] _, _ in
                DispatchQueue.main.async { self?.refreshAddress() }
            },
            webView.observe(\.canGoBack, options: [.new]) { [weak self] _, _ in
                DispatchQueue.main.async { self?.updateControls() }
            },
            webView.observe(\.canGoForward, options: [.new]) { [weak self] _, _ in
                DispatchQueue.main.async { self?.updateControls() }
            }
        ]
    }

    private func refreshLoadingState() {
        guard let webView = activeTab?.webView else { return }
        progressView.progress = Float(webView.estimatedProgress)
        progressView.isHidden = !webView.isLoading
        updateControls()
    }

    private func refreshAddress() {
        guard let tab = activeTab else { return }
        updateAddress(for: tab)
        updateControls()
    }

    private func restoreLastPage() {
        let restored = defaults.string(forKey: "floatweb.lastURL").flatMap(URL.init(string:))
        createTab(url: restored ?? homeURL)
    }

    private func persistCurrentPage() {
        if let url = currentWebURL {
            defaults.set(url.absoluteString, forKey: "floatweb.lastURL")
        }
    }

    private func displayText(for url: URL?) -> String {
        guard let url else { return "" }
        guard let host = url.host, !host.isEmpty else { return url.absoluteString }
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }

    private func updateAddress(for tab: BrowserTab) {
        let url = tab.webView.url
        if !isEditingAddress {
            addressField.text = displayText(for: url)
        }
        if url == nil {
            securityIcon.image = UIImage(systemName: "magnifyingglass")
            securityIcon.tintColor = FloatWebTheme.muted
            securityIcon.accessibilityLabel = "Tìm kiếm"
        } else if url?.scheme?.lowercased() == "https" {
            securityIcon.image = UIImage(systemName: "lock.fill")
            securityIcon.tintColor = FloatWebTheme.cyan
            securityIcon.accessibilityLabel = "Kết nối HTTPS"
        } else {
            securityIcon.image = UIImage(systemName: "exclamationmark.triangle.fill")
            securityIcon.tintColor = .systemOrange
            securityIcon.accessibilityLabel = "Không có kết nối HTTPS"
        }
    }

    private func setAddressEditing(_ editing: Bool) {
        isEditingAddress = editing
        routePicker.isHidden = editing
        cancelButton.isHidden = !editing
        reloadButton.isHidden = editing
    }

    @objc private func pullToRefresh(_ sender: UIRefreshControl) {
        activeTab?.webView.reload()
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) { sender.endRefreshing() }
    }

    private func updateControls() {
        let webView = activeTab?.webView
        let canGoBack = webView?.canGoBack ?? false
        let canGoForward = webView?.canGoForward ?? false
        let canShare = currentWebURL != nil
        let loading = webView?.isLoading ?? false

        backButton.isEnabled = canGoBack
        backButton.tintColor = canGoBack ? .white : disabledTint
        forwardButton.isEnabled = canGoForward
        forwardButton.tintColor = canGoForward ? .white : disabledTint
        shareButton.isEnabled = canShare
        shareButton.tintColor = canShare ? .white : disabledTint
        tabsButton.setTitle(" \(tabs.count)", for: .normal)
        tabsButton.accessibilityLabel = "Quản lý tab, đang mở \(tabs.count)"
        reloadButton.setImage(UIImage(systemName: loading ? "xmark" : "arrow.clockwise"), for: .normal)
        reloadButton.accessibilityLabel = loading ? "Dừng tải" : "Tải lại trang"
    }

    // MARK: - Address and navigation

    private func url(from input: String) -> URL? {
        let value = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return nil }
        if let components = URLComponents(string: value),
           let scheme = components.scheme?.lowercased(), ["http", "https"].contains(scheme),
           let url = components.url, url.host != nil {
            return url
        }
        if !value.contains(" "), value.contains("."),
           let candidate = URL(string: "https://" + value), candidate.host != nil {
            return candidate
        }
        var search = URLComponents(string: "https://www.google.com/search")!
        search.queryItems = [URLQueryItem(name: "q", value: value)]
        return search.url
    }

    private func loadAddress(_ text: String) {
        guard let target = url(from: text) else {
            showNotice("Địa chỉ không hợp lệ")
            return
        }
        if activeTab == nil { createTab(url: target); return }
        activeTab?.lastURL = target
        activeTab?.webView.load(URLRequest(url: target, cachePolicy: .useProtocolCachePolicy, timeoutInterval: 30))
        addressField.resignFirstResponder()
    }

    @objc private func goBack() { activeTab?.webView.goBack(); updateControls() }
    @objc private func goForward() { activeTab?.webView.goForward(); updateControls() }
    @objc private func reloadPage() {
        guard let webView = activeTab?.webView else { return }
        if webView.isLoading { webView.stopLoading() } else { webView.reload() }
        updateControls()
    }

    // MARK: - Menu and screens

    private func menuElements() -> [UIMenuElement] {
        let needsPage: UIMenuElement.Attributes = currentWebURL == nil ? [.disabled] : []

        let tabItems: [UIMenuElement] = [
            UIAction(title: "Tab mới", image: UIImage(systemName: "plus")) { [weak self] _ in
                self?.openNewTab()
            }
        ]

        var pageItems: [UIMenuElement] = [
            UIAction(title: "Thêm dấu trang", image: UIImage(systemName: "bookmark"), attributes: needsPage) { [weak self] _ in
                self?.bookmarkCurrentPage()
            },
            UIAction(title: "Tìm trong trang", image: UIImage(systemName: "magnifyingglass"), attributes: needsPage) { [weak self] _ in
                self?.findInPage()
            },
            zoomMenu(),
            UIAction(title: "Nhập font cho toàn app + website…", image: UIImage(systemName: "textformat")) { [weak self] _ in
                self?.showExtensions()
            },
            textSizeMenu()
        ]
        if currentWebURL != nil {
            let desktopEnabled = BrowserFeatureStore.desktopMode(for: currentWebURL)
            pageItems.append(UIAction(
                title: desktopEnabled ? "Dùng website di động" : "Yêu cầu website máy tính",
                image: UIImage(systemName: "desktopcomputer"),
                state: desktopEnabled ? .on : .off
            ) { [weak self] _ in
                self?.toggleDesktopMode()
            })
        }
        if let host = activeTab?.webView.url?.host?.lowercased(), !host.isEmpty {
            let blocked = popupBlockingEnabled(for: host)
            pageItems.append(UIAction(
                title: "Chặn cửa sổ bật lên ở trang này",
                image: UIImage(systemName: "hand.raised"),
                state: blocked ? .on : .off
            ) { [weak self] _ in
                self?.setPopupBlocking(!blocked, for: host)
                self?.showNotice(!blocked ? "Đã bật chặn cửa sổ bật lên" : "Đã tắt chặn cửa sổ bật lên cho trang này")
            })
        }

        var videoItems: [UIMenuElement] = [
            UIAction(title: "Truyền video lên TV", image: UIImage(systemName: "tv"), attributes: needsPage) { [weak self] _ in
                // The active player is often inside a cross-origin iframe. Ask that frame
                // to highlight its own AirPlay control; the actual picker must be opened
                // by the user's next direct tap inside that frame to preserve user activation.
                self?.requestVideoAirPlay()
            },
            UIAction(title: "Nguồn media đã phát hiện", image: UIImage(systemName: "waveform.badge.magnifyingglass"), attributes: needsPage) { [weak self] _ in
                self?.showMediaSources()
            }
        ]
        if HiddenAirPlayMode.current == .pip {
            videoItems.append(UIAction(title: "Mở PiP", image: UIImage(systemName: "pip.enter")) { [weak self] _ in
                self?.requestPictureInPicture()
            })
        }

        let utilityItems: [UIMenuElement] = [
            UIAction(title: "Trình đọc", image: UIImage(systemName: "text.book.closed"), attributes: needsPage) { [weak self] _ in
                self?.openReaderMode()
            },
            UIAction(title: "Dịch trang sang tiếng Việt", image: UIImage(systemName: "translate"), attributes: needsPage) { [weak self] _ in
                self?.translateCurrentPage()
            },
            UIAction(title: "Lưu trang thành PDF", image: UIImage(systemName: "doc.richtext"), attributes: needsPage) { [weak self] _ in
                self?.saveCurrentPageAsPDF()
            },
            UIAction(title: "Tạo mã QR", image: UIImage(systemName: "qrcode"), attributes: needsPage) { [weak self] _ in
                self?.showQRCode()
            }
        ]

        let settingsItems: [UIMenuElement] = [
            UIAction(title: "Tiện ích", image: UIImage(systemName: "puzzlepiece.extension")) { [weak self] _ in
                self?.showExtensions()
            },
            UIAction(
                title: "Cài đặt · Truyền ẩn: \(HiddenAirPlayMode.current.title)",
                image: UIImage(systemName: "gearshape")
            ) { [weak self] _ in
                self?.showSettings()
            }
        ]

        return [tabItems, pageItems, videoItems, utilityItems, settingsItems].map { UIMenu(options: .displayInline, children: $0) }
    }

    private func zoomMenu() -> UIMenu {
        UIMenu(
            title: "Thu phóng trang · \(Int((pageZoom * 100).rounded()))%",
            image: UIImage(systemName: "textformat.size"),
            children: [
                UIAction(title: "Lớn hơn", image: UIImage(systemName: "plus.magnifyingglass")) { [weak self] _ in
                    self?.stepZoom(by: 1)
                },
                UIAction(title: "Nhỏ hơn", image: UIImage(systemName: "minus.magnifyingglass")) { [weak self] _ in
                    self?.stepZoom(by: -1)
                },
                UIAction(title: "Mặc định 100%") { [weak self] _ in
                    self?.setZoom(1)
                }
            ]
        )
    }

    private func textSizeMenu() -> UIMenu {
        let current = BrowserFeatureStore.textScale(for: currentWebURL)
        let sizes: [Double] = [0.8, 0.9, 1.0, 1.1, 1.2, 1.35, 1.5]
        let actions = sizes.map { value in
            UIAction(
                title: "\(Int((value * 100).rounded()))%",
                state: abs(current - value) < 0.02 ? .on : .off
            ) { [weak self] _ in
                guard let self else { return }
                BrowserFeatureStore.setTextScale(value, for: self.currentWebURL)
                if let webView = self.activeTab?.webView {
                    self.applyPageEnhancements(to: webView)
                }
                self.showNotice("Cỡ chữ \(Int((value * 100).rounded()))%")
            }
        }
        return UIMenu(
            title: "Cỡ chữ · \(Int((current * 100).rounded()))%",
            image: UIImage(systemName: "textformat.size"),
            children: actions
        )
    }

    private func toggleDesktopMode() {
        guard let url = currentWebURL, let webView = activeTab?.webView else { return }
        let enabled = !BrowserFeatureStore.desktopMode(for: url)
        BrowserFeatureStore.setDesktopMode(enabled, for: url)
        showNotice(enabled ? "Đang tải lại ở chế độ máy tính…" : "Đang chuyển về website di động…")
        webView.reload()
    }

    private func applyPageEnhancements(to webView: WKWebView) {
        let script = BrowserFeatureStore.pageEnhancementScript(for: webView.url ?? activeTab?.lastURL)
        webView.evaluateJavaScript(script, completionHandler: nil)
    }

    private func openReaderMode() {
        guard let webView = activeTab?.webView else { return }
        webView.evaluateJavaScript(BrowserFeatureStore.readerModeScript) { [weak self] result, error in
            DispatchQueue.main.async {
                guard let self else { return }
                if error != nil {
                    self.showNotice("Không thể mở trình đọc trên trang này")
                } else if result as? String == "not-enough-text" {
                    self.showNotice("Trang này chưa có đủ nội dung văn bản")
                } else {
                    self.showNotice(result as? String == "closed" ? "Đã đóng trình đọc" : "Đã mở trình đọc")
                }
            }
        }
    }

    private func translateCurrentPage() {
        guard let url = currentWebURL,
              var components = URLComponents(string: "https://translate.google.com/translate") else { return }
        components.queryItems = [
            URLQueryItem(name: "sl", value: "auto"),
            URLQueryItem(name: "tl", value: "vi"),
            URLQueryItem(name: "u", value: url.absoluteString)
        ]
        guard let target = components.url else { return }
        createTab(url: target)
    }

    private func saveCurrentPageAsPDF() {
        guard let webView = activeTab?.webView else { return }
        showNotice("Đang tạo PDF…", seconds: 8)
        webView.createPDF(configuration: WKPDFConfiguration()) { [weak self] result in
            DispatchQueue.main.async {
                guard let self else { return }
                switch result {
                case .success(let data):
                    let host = webView.url?.host ?? "website"
                    let safeHost = host.replacingOccurrences(of: "/", with: "-")
                    let destination = DownloadStore.destination(for: "\(safeHost).pdf")
                    do {
                        try data.write(to: destination, options: .atomic)
                        self.showNotice("Đã lưu PDF vào mục Tải về")
                    } catch {
                        self.showNotice("Không lưu được PDF")
                    }
                case .failure:
                    self.showNotice("Không thể tạo PDF từ trang này")
                }
            }
        }
    }

    private func showQRCode() {
        guard let url = currentWebURL else { return }
        presentSheet(QRCodeViewController(url: url))
    }

    private func showMediaSources() {
        guard let webView = activeTab?.webView else { return }
        let controller = MediaSourcesViewController(items: streamRegistry.scanItems(for: webView))
        presentSheet(controller)
    }

    private func showExtensions() {
        let controller = BrowserExtensionsViewController()
        controller.onChanged = { [weak self] in
            guard let self else { return }
            BrowserFontManager.applyToVisibleAppWindows()
            for tab in self.tabs {
                self.applyPageEnhancements(to: tab.webView)
            }
            if !BrowserFontManager.isAppFontAvailable && !BrowserFeatureStore.appFontName.isEmpty {
                self.showNotice("Đã lưu tên font. Font này chưa có trong iOS nên giao diện app đang dùng font hệ thống.", seconds: 4)
            } else {
                self.showNotice("Đã áp dụng font cho FloatWeb và mọi website")
            }
        }
        presentSheet(controller)
    }

    private func stepZoom(by direction: Int) {
        let current = zoomSteps.firstIndex(where: { abs($0 - pageZoom) < 0.01 }) ?? 2
        let next = min(max(current + direction, 0), zoomSteps.count - 1)
        setZoom(zoomSteps[next])
    }

    private func setZoom(_ value: CGFloat) {
        defaults.set(Double(value), forKey: "floatweb.pageZoom")
        for tab in tabs { tab.webView.pageZoom = value }
        showNotice("Thu phóng \(Int((value * 100).rounded()))%")
    }

    private func findInPage() {
        guard let webView = activeTab?.webView else { return }
        webView.isFindInteractionEnabled = true
        webView.findInteraction?.presentFindNavigator(showingReplace: false)
    }

    /// Page sheets keep the web view in the window, so opening one never looks like leaving the page
    /// (which would trigger auto-PiP).
    private func presentSheet(_ root: UIViewController) {
        addressField.resignFirstResponder()
        let navigation = UINavigationController(rootViewController: root)
        navigation.modalPresentationStyle = .pageSheet
        navigation.overrideUserInterfaceStyle = .dark
        navigation.view.tintColor = FloatWebTheme.cyan
        if let sheet = navigation.sheetPresentationController {
            sheet.detents = [.medium(), .large()]
            sheet.prefersGrabberVisible = true
        }
        present(navigation, animated: true) {
            BrowserFontManager.applyToVisibleAppWindows()
        }
    }

    private func showSettings() {
        let settings = SettingsViewController()
        settings.onModeSelected = { [weak self] mode in self?.applyHiddenAirPlayMode(mode) }
        settings.onPrepareLogCapture = { [weak self] in
            guard let self, let webView = self.activeTab?.webView else { return }
            let host = webView.url?.host ?? "unknown"
            webView.reload()
            AirPlayDiagnostics.shared.record(event: "diagnostics.capture_page_reloaded", fields: [
                "pageHost": host
            ])
            self.showNotice("Đã xóa log cũ và tải lại trang. Hãy phát video, thử AirPlay, chờ lỗi rồi vào Nhật ký AirPlay để gửi log.")
        }
        presentSheet(settings)
    }

    @objc private func showLibrary() {
        presentSheet(LibraryViewController(onOpen: { [weak self] url in
            self?.loadAddress(url.absoluteString)
        }))
    }

    @objc private func showTabs() {
        guard !tabs.isEmpty else { openNewTab(); return }
        presentSheet(TabsViewController(browser: self))
    }

    @objc private func sharePage() {
        guard let url = currentWebURL else {
            showNotice("Chưa có trang để chia sẻ")
            return
        }
        let activity = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        activity.popoverPresentationController?.sourceView = shareButton
        activity.popoverPresentationController?.sourceRect = shareButton.bounds
        present(activity, animated: true)
    }

    /// Applies from the next time the app leaves the foreground. No web view is rebuilt or reloaded,
    /// so a running AirPlay session is not touched.
    private func applyHiddenAirPlayMode(_ mode: HiddenAirPlayMode) {
        mode.save()
        for tab in tabs { applyAutoPiPPreference(to: tab.webView) }
        AirPlayDiagnostics.shared.record(event: "setting.hidden_airplay_mode", fields: ["mode": mode.rawValue])
    }

    func openNewTab() {
        guard tabs.count < maxTabs else { showNotice("Đã đạt giới hạn \(maxTabs) tab"); return }
        createTab(url: homeURL)
    }

    private func closeActiveTab() {
        if let tab = activeTab { closeTab(tab) }
    }

    func closeTab(_ tab: BrowserTab) {
        guard let index = tabs.firstIndex(where: { $0.id == tab.id }) else { return }
        let wasActive = tab.id == activeTabID
        tab.webView.stopLoading()
        tab.webView.navigationDelegate = nil
        tab.webView.uiDelegate = nil
        tab.webView.removeFromSuperview()
        trustedGestureTime.removeValue(forKey: ObjectIdentifier(tab.webView))
        streamRegistry.reset(for: tab.webView)
        tabs.remove(at: index)
        if tabs.isEmpty {
            createTab(url: homeURL)
        } else if wasActive {
            activate(tabs[min(index, tabs.count - 1)])
        } else {
            updateControls()
        }
    }

    private func bookmarkCurrentPage() {
        guard let url = currentWebURL else {
            showNotice("Không có trang hợp lệ để lưu")
            return
        }
        var saved = defaults.array(forKey: "floatweb.bookmarks") as? [[String: String]] ?? []
        saved.removeAll { $0["url"] == url.absoluteString }
        saved.insert(["url": url.absoluteString, "title": activeTab?.webView.title ?? url.host ?? url.absoluteString], at: 0)
        defaults.set(Array(saved.prefix(100)), forKey: "floatweb.bookmarks")
        showNotice("Đã lưu dấu trang")
    }

    // MARK: - Popup protection

    func receivedTrustedPageInteraction(_ message: WKScriptMessage) {
        if message.name == StreamSnifferScript.messageName {
            receivedStreamMessage(message)
            return
        }
        guard message.name == "floatWebTrustedGesture",
              let body = message.body as? [String: Any],
              body["trusted"] as? Bool == true,
              let webView = message.webView else { return }
        let identifier = ObjectIdentifier(webView)
        let now = ProcessInfo.processInfo.systemUptime
        trustedGestureTime[identifier] = now
        if body["inVideoPlayer"] as? Bool == true {
            trustedGestureInPlayerTime[identifier] = now
        } else {
            trustedGestureInPlayerTime[identifier] = nil
        }
    }

    private func hasRecentTrustedGesture(in webView: WKWebView) -> Bool {
        guard let last = trustedGestureTime[ObjectIdentifier(webView)] else { return false }
        return ProcessInfo.processInfo.systemUptime - last <= 1.0
    }

    private func hasRecentTrustedPlayerGesture(in webView: WKWebView) -> Bool {
        guard let last = trustedGestureInPlayerTime[ObjectIdentifier(webView)] else { return false }
        return ProcessInfo.processInfo.systemUptime - last <= 1.0
    }

    private func popupBlockingEnabled(for host: String) -> Bool {
        let key = "floatweb.popup.block.host.\(host.lowercased())"
        if let saved = defaults.object(forKey: key) as? Bool { return saved }
        return defaults.object(forKey: "floatweb.popup.block.default") as? Bool ?? true
    }

    private func setPopupBlocking(_ enabled: Bool, for host: String) {
        defaults.set(enabled, forKey: "floatweb.popup.block.host.\(host.lowercased())")
    }

    private func applyAutoPiPPreference(to webView: WKWebView) {
        let value = autoPiPEnabled ? "1" : "0"
        let script = "try { localStorage.setItem('floatweb.autoPiP', '\(value)'); } catch (_) {}"
        webView.evaluateJavaScript(script, completionHandler: nil)
    }

    // MARK: - Casting to the TV

    /// Handles page stream reports and user-initiated MSE relay messages.
    private func receivedStreamMessage(_ message: WKScriptMessage) {
        guard let body = message.body as? [String: Any],
              let type = body["type"] as? String,
              let webView = message.webView else { return }
        let frameURL = message.frameInfo.request.url

        switch type {
        case "website_subtitle_track":
            guard let captureID = body["captureID"] as? String,
                  let store = mseCaptureStores[captureID] else {
                AirPlayDiagnostics.shared.record(event: "cast.website_subtitle_ignored", fields: [
                    "reason": "no_matching_capture_store"
                ])
                return
            }
            store.receiveWebsiteSubtitle(body)
            return

        case "mse_capture_reused":
            AirPlayDiagnostics.shared.record(event: "cast.mse_capture_reused", fields: [
                "captureID": body["captureID"] as? String ?? "unknown",
                "bufferID": body["bufferID"] as? String ?? "unknown",
                "currentTime": String(describing: body["currentTime"] ?? "unknown")
            ])
            return

        case "mse_capture_start":
            // A web page cannot silently enroll its media in the local relay.
            guard hasRecentTrustedGesture(in: webView),
                  let captureID = body["captureID"] as? String,
                  !captureID.isEmpty else {
                AirPlayDiagnostics.shared.record(event: "cast.mse_capture_start_ignored", fields: [
                    "reason": "missing_recent_trusted_gesture"
                ])
                return
            }
            let pageURL = (body["page"] as? String).flatMap { URL(string: $0) } ?? frameURL ?? webView.url
            _ = prepareMSECaptureStore(
                captureID: captureID,
                pageURL: pageURL,
                userAgent: body["ua"] as? String,
                webView: webView,
                mime: body["mime"] as? String
            )
            maybePresentPendingMSECast(for: captureID)
            return

        case "mse_capture_continue":
            guard let captureID = body["captureID"] as? String,
                  captureID == activeMSECaptureID,
                  activeMSECaptureWebView === webView,
                  castController != nil,
                  mseCaptureStores[captureID] != nil else {
                AirPlayDiagnostics.shared.record(event: "cast.mse_relay_source_handoff_ignored", fields: [
                    "reason": "no_matching_active_cast_session",
                    "captureID": body["captureID"] as? String ?? "unknown"
                ])
                return
            }
            guard let bufferID = body["bufferID"] as? String, !bufferID.isEmpty,
                  let store = mseCaptureStores[captureID] else {
                AirPlayDiagnostics.shared.record(event: "cast.mse_relay_source_handoff_ignored", fields: [
                    "reason": "missing_buffer_id_or_capture_store",
                    "captureID": captureID
                ])
                return
            }
            store.beginSourceGeneration(bufferID: bufferID)
            AirPlayDiagnostics.shared.record(event: "cast.mse_relay_source_handoff", fields: [
                "captureID": captureID,
                "bufferID": bufferID,
                "replacedBufferIDs": body["replacedBufferIDs"] as? String ?? "none",
                "mime": body["mime"] as? String ?? "unknown",
                "sourceURL": body["sourceURL"] as? String ?? "unknown",
                "currentTime": String(describing: body["currentTime"] ?? "unknown")
            ])
            return

        case "mse_capture_continue_rejected":
            AirPlayDiagnostics.shared.record(event: "cast.mse_relay_source_handoff_rejected", fields: [
                "captureID": body["captureID"] as? String ?? "unknown",
                "reason": body["reason"] as? String ?? "unsupported",
                "mime": body["mime"] as? String ?? "unknown",
                "marker": body["marker"] as? String ?? "none"
            ])
            return

        case "mse_source_playback":
            AirPlayDiagnostics.shared.record(event: "cast.mse_source_playback", fields: [
                "captureID": body["captureID"] as? String ?? "unknown",
                "outcome": body["outcome"] as? String ?? "unknown",
                "reason": body["reason"] as? String ?? "none",
                "pausedBefore": body["pausedBefore"] as? String ?? "unknown",
                "readyState": body["readyState"] as? String ?? "unknown",
                "currentTime": body["currentTime"] as? String ?? "unknown"
            ])
            return

        case "mse_payload":
            guard let captureID = body["captureID"] as? String,
                  let store = mseCaptureStores[captureID] else { return }
            store.receive(body)
            return

        case "mse_capture_rejected":
            AirPlayDiagnostics.shared.record(event: "cast.mse_capture_rejected_by_page", fields: [
                "reason": body["reason"] as? String ?? "unsupported",
                "mime": body["mime"] as? String ?? "unknown"
            ])
            // VideoAirPlayScript immediately tries a same-frame HLS/MP4 fallback.
            // Do not show a premature error before that fallback is evaluated.
            return

        case "mse_capture_fragment_skipped":
            AirPlayDiagnostics.shared.record(event: "cast.mse_capture_fragment_skipped", fields: [
                "reason": body["reason"] as? String ?? "unknown",
                "bytes": String(describing: body["bytes"] ?? 0)
            ])
            return

        case "mse_capture_end":
            if let captureID = body["captureID"] as? String {
                mseCaptureStores[captureID]?.finish()
            }
            return

        default:
            break
        }

        guard type != "cast" else {
            // The page can post messages by itself, so the cast screen only opens right after a real tap.
            guard hasRecentTrustedGesture(in: webView) else { return }
            startCast(
                from: webView,
                duration: body["duration"] as? Double ?? 0,
                position: body["currentTime"] as? Double ?? 0,
                directURL: body["url"] as? String,
                pageURL: (body["page"] as? String).flatMap { URL(string: $0) } ?? frameURL,
                userAgent: body["ua"] as? String,
                sourceKind: body["sourceKind"] as? String,
                mediaID: body["mediaID"] as? String,
                mseCaptureID: body["captureID"] as? String,
                mseFallbackReason: body["mseFallbackReason"] as? String
            )
            return
        }

        streamRegistry.add(body, type: type, from: webView, frameURL: frameURL)
        if type == "playlist", let castController {
            castController.updateCapturedPlaylists(
                streamRegistry.playlistTexts(for: webView, pageURL: frameURL)
            )
        }
    }

    @discardableResult
    private func prepareMSECaptureStore(captureID: String, pageURL: URL?,
                                        userAgent: String?, webView: WKWebView,
                                        mime: String?) -> MSECaptureStore {
        if let existing = mseCaptureStores[captureID] { return existing }
        let store = MSECaptureStore(
            captureID: captureID,
            pageURL: pageURL,
            userAgent: userAgent
        )
        mseCaptureStores[captureID] = store
        store.onUpdate = { [weak self] content in
            guard let self else { return }
            if self.activeMSECaptureID == captureID {
                self.castController?.updateLocalHLS(content)
                let lines = content.playlistText.components(separatedBy: .newlines)
                    .map { $0.trimmingCharacters(in: .whitespaces) }
                    .filter { !$0.isEmpty }
                let segmentNames = lines.filter { !$0.hasPrefix("#") }
                let mediaSequence = lines.first(where: { $0.hasPrefix("#EXT-X-MEDIA-SEQUENCE:") })?
                    .replacingOccurrences(of: "#EXT-X-MEDIA-SEQUENCE:", with: "") ?? "unknown"
                AirPlayDiagnostics.shared.record(event: "cast.mse_live_playlist_published", fields: [
                    "captureID": captureID,
                    "mediaSequence": mediaSequence,
                    "segments": String(segmentNames.count),
                    "firstSegment": segmentNames.first ?? "none",
                    "lastSegment": segmentNames.last ?? "none",
                    "playlistBytes": String(content.playlistText.utf8.count),
                    "websiteSubtitleTracks": String(content.localPlaylists.keys.filter { $0.hasPrefix("subtitle-") }.count),
                    "hasSubtitleMaster": String(content.masterPlaylistText != nil)
                ])
            } else {
                self.maybePresentPendingMSECast(for: captureID)
            }
        }
        store.onReject = { [weak self] reason in
            guard let self else { return }
            if self.activeMSECaptureID == captureID {
                self.castController?.relayDidFail(reason: reason)
                self.stopMSECapture(in: webView, captureID: captureID)
                return
            }
            guard self.pendingMSECast?.captureID == captureID else { return }
            self.pendingMSECast = nil
            self.stopMSECapture(in: webView, captureID: captureID)
            self.mseCaptureStores[captureID] = nil
            self.mseSubtitleGraceStarted.remove(captureID)
            self.mseSubtitleGraceCompleted.remove(captureID)
            self.showCastUnavailable("Không thể tạo luồng HLS từ video này (\(reason)). Hãy thử nguồn video HLS/MP4 trực tiếp.")
        }
        AirPlayDiagnostics.shared.record(event: "cast.mse_capture_store_ready", fields: [
            "page": pageURL?.host ?? "unknown",
            "mime": mime ?? "unknown"
        ])
        return store
    }

    private func startCast(from webView: WKWebView, duration: Double, position: Double,
                           directURL: String?, pageURL: URL?, userAgent: String?,
                           sourceKind: String? = nil, mediaID: String? = nil,
                           mseCaptureID: String? = nil, mseFallbackReason: String? = nil) {
        guard castController == nil else { return }
        let framePage = pageURL ?? webView.url

        if sourceKind == "mse_fallback" {
            AirPlayDiagnostics.shared.record(event: "cast.mse_fallback_attempted", fields: [
                "page": framePage?.host ?? "unknown",
                "reason": mseFallbackReason ?? "unsupported_mse_layout",
                "mediaID": mediaID ?? "unknown"
            ])
        }

        if sourceKind == "blob" || sourceKind == "managed_media_source" {
            if let pending = pendingMSECast {
                AirPlayDiagnostics.shared.record(event: "cast.mse_duplicate_request_ignored", fields: [
                    "pendingCaptureID": pending.captureID,
                    "requestedCaptureID": mseCaptureID ?? "unknown",
                    "reason": "capture_already_waiting_for_complete_segments"
                ])
                return
            }
            guard let mseCaptureID, !mseCaptureID.isEmpty, let framePage else {
                showCastUnavailable("FloatWeb chưa bắt đầu được bộ thu MSE cho video này.")
                return
            }
            webView.configuration.websiteDataStore.httpCookieStore.getAllCookies { [weak self, weak webView] cookies in
                DispatchQueue.main.async {
                    guard let self, let webView, self.castController == nil else { return }
                    let store = self.prepareMSECaptureStore(
                        captureID: mseCaptureID,
                        pageURL: framePage,
                        userAgent: userAgent,
                        webView: webView,
                        mime: nil
                    )
                    if let failure = store.failureReason {
                        self.stopMSECapture(in: webView, captureID: mseCaptureID)
                        self.showCastUnavailable("Không thể tạo luồng video cục bộ (\(failure)).")
                        self.mseCaptureStores[mseCaptureID] = nil
                        return
                    }
                    self.pendingMSECast = PendingMSECast(
                        captureID: mseCaptureID,
                        webView: webView,
                        pageURL: framePage,
                        userAgent: userAgent,
                        duration: duration,
                        mediaID: mediaID,
                        cookies: cookies
                    )
                    self.showNotice("Đang ghép luồng video để truyền lên TV…", seconds: 40)
                    DispatchQueue.main.asyncAfter(deadline: .now() + 40) { [weak self, weak webView] in
                        guard let self,
                              self.pendingMSECast?.captureID == mseCaptureID,
                              let webView else { return }
                        self.pendingMSECast = nil
                        self.stopMSECapture(in: webView, captureID: mseCaptureID)
                        self.mseCaptureStores[mseCaptureID] = nil
                        self.mseSubtitleGraceStarted.remove(mseCaptureID)
                        self.mseSubtitleGraceCompleted.remove(mseCaptureID)
                        self.showCastUnavailable("FloatWeb chưa nhận đủ phân đoạn video hoàn chỉnh để mở luồng cho TV.")
                    }
                    AirPlayDiagnostics.shared.record(event: "cast.mse_relay_waiting_for_segments", fields: [
                        "page": framePage.host ?? "unknown",
                        "captureID": mseCaptureID
                    ])
                    self.maybePresentPendingMSECast(for: mseCaptureID)
                }
            }
            return
        }

        guard let captured = streamRegistry.candidate(
            for: webView,
            duration: duration,
            directAddress: directURL,
            pageURL: framePage
        ) else {
            var fields = streamRegistry.summary(for: webView, pageURL: framePage)
            fields["host"] = framePage?.host ?? "unknown"
            fields["sourceKind"] = sourceKind ?? "unknown"
            fields["mediaID"] = mediaID ?? "unknown"
            AirPlayDiagnostics.shared.record(event: "cast.no_stream", fields: fields)
            if sourceKind == "mse_fallback" {
                showCastUnavailable("Video dùng MSE nhiều luồng riêng; FloatWeb không ghép trực tiếp được và chưa tìm thấy nguồn HLS/MP4 dự phòng của chính video này.")
            } else if (Int(fields["dash"] ?? "0") ?? 0) > 0 {
                showCastUnavailable("Video đang dùng DASH; FloatWeb chưa có nguồn HLS/MP4 tương thích để truyền.")
            } else {
                showCastUnavailable("Chưa tìm được nguồn HLS/MP4 của video này để truyền.")
            }
            return
        }
        guard !captured.hasFairPlay else {
            showNotice("Video có khoá bản quyền (FairPlay) nên không truyền kiểu này được.", seconds: 4)
            return
        }
        webView.configuration.websiteDataStore.httpCookieStore.getAllCookies { [weak self, weak webView] cookies in
            DispatchQueue.main.async {
                guard let self, let webView, self.castController == nil else { return }
                let stream = captured.castStream(
                    cookies: cookies,
                    capturedPlaylists: self.streamRegistry.playlistTexts(for: webView, pageURL: framePage),
                    fallbackPage: framePage,
                    fallbackUserAgent: userAgent
                )
                AirPlayDiagnostics.shared.record(event: "cast.stream_selected", fields: [
                    "kind": captured.isDirectMedia ? "direct_media" : "hls",
                    "sourceKind": captured.address.lowercased().hasPrefix("blob:") ? "blob" : (captured.url == nil ? "local_or_unknown" : "https"),
                    "sourceHost": captured.url?.host ?? "local",
                    "videoSeconds": String(format: "%.1f", duration.isFinite ? duration : 0),
                    "candidateSeconds": String(format: "%.1f", captured.duration.isFinite ? captured.duration : 0),
                    "live": String(captured.isLive),
                    "playlistTextCaptured": String(captured.text != nil),
                    "playlistBytes": String(captured.text?.utf8.count ?? 0),
                    "capturedPlaylistCount": String(stream.capturedPlaylists.count),
                    "framePage": framePage?.host ?? "unknown",
                    "fairPlay": String(captured.hasFairPlay)
                ])
                self.presentCastController(
                    stream: stream,
                    startTime: captured.isLive ? 0 : position,
                    webView: webView,
                    framePage: framePage,
                    mseCaptureID: nil
                )
            }
        }
    }

    private func maybePresentPendingMSECast(for captureID: String) {
        guard let pending = pendingMSECast,
              pending.captureID == captureID,
              castController == nil,
              let store = mseCaptureStores[captureID],
              let content = store.currentContent() else { return }

        if !store.hasWebsiteSubtitles && !mseSubtitleGraceCompleted.contains(captureID) {
            if mseSubtitleGraceStarted.insert(captureID).inserted {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
                    guard let self else { return }
                    self.mseSubtitleGraceCompleted.insert(captureID)
                    if self.mseCaptureStores[captureID]?.hasWebsiteSubtitles != true {
                        AirPlayDiagnostics.shared.record(event: "cast.website_subtitle_wait_expired", fields: [
                            "captureID": captureID,
                            "reason": "no_external_website_cues_seen_before_cast_start"
                        ])
                    }
                    self.maybePresentPendingMSECast(for: captureID)
                }
            }
            return
        }

        pendingMSECast = nil
        let context = StreamRequestContext(
            pageURL: pending.pageURL,
            userAgent: pending.userAgent,
            cookies: pending.cookies
        )
        let stream = CastStream(
            url: nil,
            playlistText: content.playlistText,
            baseURL: pending.pageURL,
            isHLS: true,
            capturedPlaylists: [:],
            context: context,
            localFiles: content.files,
            masterPlaylistText: content.masterPlaylistText,
            localPlaylists: content.localPlaylists
        )
        activeMSECaptureID = captureID
        activeMSECaptureWebView = pending.webView
        let initialLines = content.playlistText.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        let initialSegments = initialLines.filter { !$0.hasPrefix("#") }
        AirPlayDiagnostics.shared.record(event: "cast.mse_local_hls_ready", fields: [
            "captureID": captureID,
            "page": pending.pageURL.host ?? "unknown",
            "segments": String(initialSegments.count),
            "firstSegment": initialSegments.first ?? "none",
            "lastSegment": initialSegments.last ?? "none",
            "playlistBytes": String(content.playlistText.utf8.count),
            "websiteSubtitleTracks": String(content.localPlaylists.keys.filter { $0.hasPrefix("subtitle-") }.count),
            "hasSubtitleMaster": String(content.masterPlaylistText != nil),
            "videoSeconds": String(format: "%.1f", pending.duration.isFinite ? pending.duration : 0),
            "mediaID": pending.mediaID ?? "unknown"
        ])
        presentCastController(
            stream: stream,
            startTime: 0,
            webView: pending.webView,
            framePage: pending.pageURL,
            mseCaptureID: captureID
        )
    }

    private func stopMSECapture(in webView: WKWebView, captureID: String) {
        let encoded = (try? JSONSerialization.data(withJSONObject: [captureID])) ?? Data()
        let literal = String(data: encoded, encoding: .utf8) ?? "[\"\"]"
        let script = "try { const id = \(literal)[0]; window.postMessage({ type: '__floatweb_stop_mse_capture', captureID: id }, '*'); } catch (_) {}"
        webView.evaluateJavaScript(script, completionHandler: nil)
    }

    private func presentCastController(stream: CastStream, startTime: Double,
                                       webView: WKWebView, framePage: URL?,
                                       mseCaptureID: String?) {
        guard castController == nil else { return }
        let controller = CastViewController(stream: stream, startTime: startTime)
        var pageMediaAdjustedForExternalPlayback = false
        let restorePageMessage = mseCaptureID == nil ? "__floatweb_resume_media" : "__floatweb_unmute_media"
        controller.onExternalPlaybackChanged = { [weak webView] active in
            guard let webView else { return }
            let message: String
            if mseCaptureID != nil {
                message = active ? "__floatweb_mute_media" : "__floatweb_unmute_media"
            } else {
                message = active ? "__floatweb_pause_media" : "__floatweb_resume_media"
            }
            webView.evaluateJavaScript(
                "try { window.postMessage({ type: '\(message)' }, '*'); } catch (_) {}",
                completionHandler: nil
            )
            pageMediaAdjustedForExternalPlayback = active
        }
        controller.onClose = { [weak self, weak webView] in
            if pageMediaAdjustedForExternalPlayback || mseCaptureID != nil {
                webView?.evaluateJavaScript(
                    "try { window.postMessage({ type: '\(restorePageMessage)' }, '*'); } catch (_) {}",
                    completionHandler: nil
                )
            }
            self?.castController = nil
            if let mseCaptureID {
                if let webView {
                    self?.stopMSECapture(in: webView, captureID: mseCaptureID)
                }
                if self?.activeMSECaptureID == mseCaptureID {
                    self?.activeMSECaptureID = nil
                    self?.activeMSECaptureWebView = nil
                }
                self?.mseCaptureStores[mseCaptureID] = nil
                self?.mseSubtitleGraceStarted.remove(mseCaptureID)
                self?.mseSubtitleGraceCompleted.remove(mseCaptureID)
                if self?.pendingMSECast?.captureID == mseCaptureID {
                    self?.pendingMSECast = nil
                }
            }
        }
        // Keep the browser WebView in place underneath the relay screen.
        controller.modalPresentationStyle = .overFullScreen
        castController = controller
        addressField.resignFirstResponder()
        var presenter: UIViewController = self
        while let presented = presenter.presentedViewController { presenter = presented }
        presenter.present(controller, animated: true)
    }

    // MARK: - Picture in Picture and media controls

    private func requestVideoAirPlay() {
        guard let webView = activeTab?.webView else {
            showNotice("Không có tab đang hoạt động")
            return
        }
        let script = #"""
        (() => {
          const request = {
            type: "__floatweb_native_video_airplay_picker_20261226",
            action: "highlight"
          };
          window.postMessage(request, "*");
          const frames = Array.from(document.querySelectorAll("iframe"));
          frames.forEach(frame => {
            try { if (frame.contentWindow) frame.contentWindow.postMessage(request, "*"); } catch (_) {}
          });
          return {
            videos: document.querySelectorAll("video").length,
            frames: frames.length
          };
        })();
        """#
        AirPlayDiagnostics.shared.record(
            event: "toolbar.video_airplay.highlight_tapped",
            fields: ["host": webView.url?.host ?? "unknown"]
        )
        webView.evaluateJavaScript(script) { [weak self] result, error in
            DispatchQueue.main.async {
                if error != nil {
                    self?.showNotice("Không tìm thấy điều khiển video AirPlay")
                    return
                }
                let info = result as? [String: Any]
                let videos = info?["videos"] as? Int ?? 0
                let frames = info?["frames"] as? Int ?? 0
                if videos == 0 && frames == 0 {
                    self?.showNotice("Trang này chưa có video để truyền")
                } else {
                    self?.showNotice("Chạm nút AirPlay nổi trên video để chọn TV")
                }
            }
        }
    }

    private func requestPictureInPicture() {
        guard let webView = activeTab?.webView else { return }
        requestPictureInPicture(in: webView, reason: "manual_menu", showNotice: true)
    }

    private func requestPictureInPicture(in webView: WKWebView, reason: String, showNotice: Bool) {
        let payload: [String: String] = [
            "type": "__floatweb_request_pip_20261230",
            "reason": reason
        ]
        let data = (try? JSONSerialization.data(withJSONObject: payload)) ?? Data()
        let literal = String(data: data, encoding: .utf8) ?? "{}"
        let script = """
        (() => {
          const request = \(literal);
          window.postMessage(request, "*");
          const frames = Array.from(document.querySelectorAll("iframe"));
          frames.forEach(frame => {
            try { if (frame.contentWindow) frame.contentWindow.postMessage(request, "*"); } catch (_) {}
          });
          return { frames: frames.length, videos: document.querySelectorAll("video").length };
        })();
        """
        webView.evaluateJavaScript(script) { [weak self] result, error in
            guard showNotice else { return }
            DispatchQueue.main.async {
                if error != nil {
                    self?.showNotice("Không thể gửi yêu cầu PiP tới trình phát")
                    return
                }
                let summary = result as? [String: Any]
                if (summary?["videos"] as? Int ?? 0) == 0 && (summary?["frames"] as? Int ?? 0) == 0 {
                    self?.showNotice("Trang này chưa có video để mở PiP")
                } else {
                    self?.showNotice("Đã gửi yêu cầu PiP tới video; iOS có thể từ chối nếu trang không hỗ trợ")
                }
            }
        }
    }

    private func configureRemoteCommands() {
        guard !remoteCommandsInstalled else { return }
        remoteCommandsInstalled = true
        let center = MPRemoteCommandCenter.shared()
        center.playCommand.isEnabled = true
        center.pauseCommand.isEnabled = true
        center.togglePlayPauseCommand.isEnabled = true
        center.playCommand.addTarget { [weak self] _ in self?.sendMediaCommand("play"); return .success }
        center.pauseCommand.addTarget { [weak self] _ in self?.sendMediaCommand("pause"); return .success }
        center.togglePlayPauseCommand.addTarget { [weak self] _ in self?.sendMediaCommand("toggle"); return .success }
    }

    private func sendMediaCommand(_ command: String) {
        // While casting, play and pause belong to the cast screen's player, not the web page.
        guard castController == nil else { return }
        let script = #"""
        (function () {
          const media = Array.from(document.querySelectorAll("video,audio"));
          if (!media.length) return false;
          media.forEach(m => {
            if ("COMMAND" === "play") { const p = m.play(); if (p && p.catch) p.catch(() => {}); }
            else if ("COMMAND" === "pause") m.pause();
            else if ("COMMAND" === "toggle") { if (m.paused) { const p=m.play(); if (p&&p.catch)p.catch(()=>{}); } else m.pause(); }
          });
          return true;
        })();
        """#.replacingOccurrences(of: "COMMAND", with: command)
        activeTab?.webView.evaluateJavaScript(script, completionHandler: nil)
    }

    // MARK: - Lifecycle and notices

    private func configureLifecycleObservers() {
        NotificationCenter.default.addObserver(self, selector: #selector(appWillResignActive), name: UIApplication.willResignActiveNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(appDidBecomeActive), name: UIApplication.didBecomeActiveNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(appDidEnterBackground), name: UIApplication.didEnterBackgroundNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(audioSessionInterrupted(_:)), name: AVAudioSession.interruptionNotification, object: AVAudioSession.sharedInstance())
    }

    @objc private func appWillResignActive() {
        persistCurrentPage()
        pendingAutoPiPWorkItem?.cancel()
        guard autoPiPEnabled else { return }

        // The AirPlay route picker also causes willResignActive. Delay PiP briefly
        // and request it only if iOS really moved this app to the background.
        let work = DispatchWorkItem { [weak self] in
            guard let self,
                  self.autoPiPEnabled,
                  UIApplication.shared.applicationState == .background,
                  let webView = self.activeTab?.webView else { return }
            self.requestPictureInPicture(
                in: webView, reason: "app_backgrounded", showNotice: false
            )
        }
        pendingAutoPiPWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.65, execute: work)
        // Do not stop loading, pause media or remove WKWebView here.
    }

    @objc private func appDidEnterBackground() {
        persistCurrentPage()
    }

    @objc private func appDidBecomeActive() {
        pendingAutoPiPWorkItem?.cancel()
        pendingAutoPiPWorkItem = nil
        if let tab = activeTab { activate(tab) }
    }

    @objc private func audioSessionInterrupted(_ notification: Notification) {
        guard let info = notification.userInfo,
              let raw = info[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
        if type == .began {
            showNotice("Âm thanh đang được hệ thống hoặc ứng dụng khác ưu tiên")
        }
    }

    private func showCastUnavailable(_ message: String) {
        AirPlayDiagnostics.shared.record(event: "cast.no_stream_notice", fields: ["reason": message])
        guard isViewLoaded, view.window != nil else {
            showNotice(message, seconds: 6)
            return
        }
        guard presentedViewController == nil else {
            showNotice(message, seconds: 6)
            return
        }
        let alert = UIAlertController(
            title: "Chưa thể bắt đầu truyền",
            message: message,
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: "Đóng", style: .default))
        present(alert, animated: true)
    }

    private func showNotice(_ message: String, seconds: TimeInterval = 2.0) {
        statusLabel.layer.removeAllAnimations()
        statusLabel.text = message
        statusLabel.alpha = 1
        UIAccessibility.post(notification: .announcement, argument: message)
        UIView.animate(withDuration: 0.25, delay: seconds, options: [.beginFromCurrentState]) {
            self.statusLabel.alpha = 0
        }
    }
}

// MARK: - Tab overview

extension BrowserViewController: TabsViewControllerDelegate {
    var openTabs: [BrowserTab] { tabs }
    var activeTabIdentifier: UUID? { activeTabID }
    var tabLimit: Int { maxTabs }

    func selectTab(_ tab: BrowserTab) {
        activate(tab)
    }
}

// MARK: - UITextFieldDelegate

extension BrowserViewController: UITextFieldDelegate {
    func textFieldDidBeginEditing(_ textField: UITextField) {
        if let url = activeTab?.webView.url { textField.text = url.absoluteString }
        setAddressEditing(true)
        DispatchQueue.main.async { textField.selectAll(nil) }
    }

    func textFieldDidEndEditing(_ textField: UITextField) {
        setAddressEditing(false)
        if let tab = activeTab { updateAddress(for: tab) }
    }

    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        loadAddress(textField.text ?? "")
        return true
    }
}

// MARK: - AVRoutePickerViewDelegate

extension BrowserViewController: AVRoutePickerViewDelegate {
    func routePickerViewWillBeginPresentingRoutes(_ routePickerView: AVRoutePickerView) {
        AirPlayDiagnostics.shared.record(event: "route_picker.opened")
    }

    func routePickerViewDidEndPresentingRoutes(_ routePickerView: AVRoutePickerView) {
        AirPlayDiagnostics.shared.record(event: "route_picker.closed")
        AirPlayDiagnostics.shared.logSessionSnapshot(reason: "route_picker_closed")
    }
}

// MARK: - WKNavigationDelegate

extension BrowserViewController: WKNavigationDelegate {
    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        if let tab = tabs.first(where: { $0.webView === webView }) { tab.lastURL = webView.url }
        if webView === activeTab?.webView {
            progressView.isHidden = false
            progressView.progress = 0.08
            updateControls()
        }
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        // A new document: streams seen on the previous page no longer apply.
        streamRegistry.reset(for: webView)
        // Set the PiP choice as soon as the document exists, before any video can play.
        applyAutoPiPPreference(to: webView)
        if let tab = activeTab, webView === tab.webView { updateAddress(for: tab) }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        webView.scrollView.refreshControl?.endRefreshing()
        guard let tab = tabs.first(where: { $0.webView === webView }) else { return }
        tab.lastURL = webView.url
        tab.title = webView.title ?? webView.url?.host ?? "Tab mới"
        if let url = webView.url, ["http", "https"].contains(url.scheme?.lowercased() ?? "") {
            var history = defaults.stringArray(forKey: "floatweb.history") ?? []
            history.removeAll { $0 == url.absoluteString }
            history.insert(url.absoluteString, at: 0)
            defaults.set(Array(history.prefix(100)), forKey: "floatweb.history")
        }
        applyAutoPiPPreference(to: webView)
        applyPageEnhancements(to: webView)
        if webView === activeTab?.webView {
            progressView.progress = 1
            progressView.isHidden = true
            updateAddress(for: tab)
            updateControls()
            persistCurrentPage()
        }
        updateNowPlayingMetadata()
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        webView.scrollView.refreshControl?.endRefreshing()
        if webView === activeTab?.webView { updateControls(); showNotice("Không tải được trang: \(error.localizedDescription)") }
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        webView.scrollView.refreshControl?.endRefreshing()
        let failure = error as NSError
        // Ignore cancelled loads, and WebKit's "frame load interrupted" when a link turns into a download.
        guard failure.code != NSURLErrorCancelled,
              !(failure.domain == "WebKitErrorDomain" && failure.code == 102) else { return }
        if webView === activeTab?.webView { updateControls(); showNotice("Không tải được trang: \(error.localizedDescription)") }
    }

    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction,
        preferences: WKWebpagePreferences,
        decisionHandler: @escaping (WKNavigationActionPolicy, WKWebpagePreferences) -> Void
    ) {
        // Apply the per-site mode to top-level navigations and new windows only.
        // Keep embedded player frames on WebKit's recommended mode.
        if navigationAction.targetFrame?.isMainFrame != false {
            let targetURL = navigationAction.request.url ?? webView.url
            preferences.preferredContentMode = BrowserFeatureStore.desktopMode(for: targetURL) ? .desktop : .mobile
        }
        self.webView(webView, decidePolicyFor: navigationAction) { policy in
            decisionHandler(policy, preferences)
        }
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let target = navigationAction.request.url, let scheme = target.scheme?.lowercased() else {
            decisionHandler(.cancel)
            return
        }

        if hasRecentTrustedPlayerGesture(in: webView),
           navigationAction.targetFrame != nil,
           (navigationAction.navigationType == .linkActivated ||
            navigationAction.navigationType == .other) {
            let destinationHost = target.host?.lowercased() ?? ""
            let sourceHost = navigationAction.sourceFrame.securityOrigin.host.lowercased()
            let pageHost = webView.url?.host?.lowercased() ?? ""
            let allowedHosts = Set([sourceHost, pageHost].filter { !$0.isEmpty })
            if !destinationHost.isEmpty && !allowedHosts.contains(destinationHost) {
                AirPlayDiagnostics.shared.record(event: "popup.player_navigation_blocked", fields: [
                    "page": pageHost.isEmpty ? "unknown" : pageHost,
                    "source": sourceHost.isEmpty ? "unknown" : sourceHost,
                    "destination": destinationHost,
                    "navigationType": String(describing: navigationAction.navigationType)
                ])
                showNotice("Đã chặn chuyển trang quảng cáo từ trình phát")
                decisionHandler(.cancel)
                return
            }
        }

        if ["http", "https", "about", "data", "blob"].contains(scheme) {
            decisionHandler(navigationAction.shouldPerformDownload ? .download : .allow)
            return
        }
        // Never dispatch unknown/custom schemes silently. Require a visible user confirmation.
        if ["mailto", "tel", "sms"].contains(scheme), navigationAction.navigationType == .linkActivated {
            let alert = UIAlertController(title: "Mở ứng dụng bên ngoài?", message: "Trang web muốn mở liên kết \(target.absoluteString). Chỉ tiếp tục nếu anh tin tưởng website này.", preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "Chặn", style: .cancel, handler: { _ in decisionHandler(.cancel) }))
            alert.addAction(UIAlertAction(title: "Mở", style: .default, handler: { _ in
                UIApplication.shared.open(target, options: [:]) { _ in decisionHandler(.cancel) }
            }))
            present(alert, animated: true)
            return
        }
        decisionHandler(.cancel)
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse, decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
        if navigationResponse.canShowMIMEType {
            decisionHandler(.allow)
        } else {
            decisionHandler(navigationResponse.isForMainFrame ? .download : .cancel)
        }
    }

    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
        download.delegate = self
    }

    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
        download.delegate = self
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        showNotice("Trang web vừa được iOS khởi động lại. Hãy tải lại nếu cần.")
    }

    private func updateNowPlayingMetadata() {
        guard castController == nil, let tab = activeTab else { return }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: tab.webView.title ?? "FloatWeb",
            MPMediaItemPropertyArtist: tab.webView.url?.host ?? "Trình duyệt FloatWeb",
            MPNowPlayingInfoPropertyIsLiveStream: false
        ]
        info[MPNowPlayingInfoPropertyPlaybackRate] = 1.0
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }
}

// MARK: - WKDownloadDelegate

extension BrowserViewController: WKDownloadDelegate {
    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse, suggestedFilename: String, completionHandler: @escaping (URL?) -> Void) {
        showNotice("Đang tải: \(suggestedFilename)")
        completionHandler(DownloadStore.destination(for: suggestedFilename))
    }

    func downloadDidFinish(_ download: WKDownload) {
        showNotice("Đã tải xong · xem trong mục Tải về")
    }

    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        showNotice("Tải về không thành công")
    }
}

// MARK: - WKUIDelegate

extension BrowserViewController: WKUIDelegate {
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        guard navigationAction.targetFrame == nil else { return nil }

        let topLevelHost = webView.url?.host?.lowercased() ?? navigationAction.sourceFrame.securityOrigin.host.lowercased()
        let blockedBySite = popupBlockingEnabled(for: topLevelHost.isEmpty ? "unknown" : topLevelHost)
        let trustedGesture = hasRecentTrustedGesture(in: webView)
        let tappedVideoPlayer = hasRecentTrustedPlayerGesture(in: webView)

        // There is no public WKNavigationAction.isUserInitiated API. Use trusted DOM input events
        // observed by a document-start script, with a short native monotonic-clock expiry.
        guard trustedGesture else {
            showNotice("Đã chặn window.open không có thao tác người dùng")
            return nil
        }

        // A trusted tap on a player surface is not enough to authorize a new window:
        // video ad overlays commonly wrap their click-through as a real anchor.
        if tappedVideoPlayer {
            AirPlayDiagnostics.shared.record(event: "popup.player_clickthrough_blocked", fields: [
                "host": topLevelHost,
                "destination": navigationAction.request.url?.host ?? "unknown",
                "navigationType": String(describing: navigationAction.navigationType)
            ])
            showNotice("Đã chặn cửa sổ quảng cáo bật lên từ trình phát")
            return nil
        }

        // Ordinary target=_blank links outside a player remain usable when site popups are enabled.
        let directUserLink = navigationAction.navigationType == .linkActivated
        if blockedBySite && !directUserLink {
            AirPlayDiagnostics.shared.record(event: "popup.automatic_window_blocked", fields: [
                "host": topLevelHost,
                "destination": navigationAction.request.url?.host ?? "unknown"
            ])
            showNotice("Đã chặn cửa sổ bật lên từ trang này")
            return nil
        }

        if tabs.count >= maxTabs {
            showNotice("Đã đạt giới hạn tab, cửa sổ mới bị chặn")
            return nil
        }

        if let destination = navigationAction.request.url,
           let scheme = destination.scheme?.lowercased(),
           !["http", "https", "about"].contains(scheme) {
            showNotice("Đã chặn cửa sổ mới dùng giao thức không an toàn")
            return nil
        }

        let popupTab = createTab(url: navigationAction.request.url, configuration: configuration, shouldLoadURL: false)
        return popupTab.webView
    }

    func webViewDidClose(_ webView: WKWebView) {
        guard let tab = tabs.first(where: { $0.webView === webView }) else { return }
        closeTab(tab)
    }

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
        let alert = UIAlertController(title: frame.securityOrigin.host.isEmpty ? "Website" : frame.securityOrigin.host, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default) { _ in completionHandler() })
        present(alert, animated: true)
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
        let alert = UIAlertController(title: frame.securityOrigin.host.isEmpty ? "Website" : frame.securityOrigin.host, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Huỷ", style: .cancel) { _ in completionHandler(false) })
        alert.addAction(UIAlertAction(title: "OK", style: .default) { _ in completionHandler(true) })
        present(alert, animated: true)
    }

    func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String, defaultText: String?, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (String?) -> Void) {
        let alert = UIAlertController(title: frame.securityOrigin.host.isEmpty ? "Website" : frame.securityOrigin.host, message: prompt, preferredStyle: .alert)
        alert.addTextField { $0.text = defaultText }
        alert.addAction(UIAlertAction(title: "Huỷ", style: .cancel) { _ in completionHandler(nil) })
        alert.addAction(UIAlertAction(title: "OK", style: .default) { [weak alert] _ in completionHandler(alert?.textFields?.first?.text) })
        present(alert, animated: true)
    }
}
