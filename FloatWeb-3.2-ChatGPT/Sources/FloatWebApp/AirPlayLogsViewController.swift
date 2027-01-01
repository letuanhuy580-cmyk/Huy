import UIKit
import Foundation

final class AirPlayLogsViewController: UIViewController {
    /// Called after the log screen closes; the Settings screen can close itself
    /// before the browser reloads the current page.
    var onPrepareCapture: (() -> Void)?

    private let statusLabel = UILabel()
    private let instructionLabel = UILabel()
    private let textView = UITextView()
    private let prepareButton = UIButton(type: .system)
    private let sendButton = UIButton(type: .system)
    private var refreshTimer: Timer?

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        BrowserFontManager.apply(to: view)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "Nhật ký AirPlay"
        view.backgroundColor = .systemBackground
        navigationItem.leftBarButtonItem = UIBarButtonItem(
            barButtonSystemItem: .done,
            target: self,
            action: #selector(closeViewer)
        )
        configureInterface()
        refreshLogs()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        refreshTimer?.invalidate()
        refreshTimer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
            self?.refreshLogs()
        }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        refreshTimer?.invalidate()
        refreshTimer = nil
    }

    private func configureInterface() {
        statusLabel.translatesAutoresizingMaskIntoConstraints = false
        statusLabel.font = .systemFont(ofSize: 12, weight: .medium)
        statusLabel.textColor = .secondaryLabel
        statusLabel.numberOfLines = 0
        statusLabel.text = "Đang đọc nhật ký…"

        instructionLabel.translatesAutoresizingMaskIntoConstraints = false
        instructionLabel.font = .systemFont(ofSize: 13)
        instructionLabel.textColor = .secondaryLabel
        instructionLabel.numberOfLines = 0
        instructionLabel.text =
            "1. Chạm “Chuẩn bị log” để xóa log cũ và tải lại trang đang mở.\n" +
            "2. Phát video, thử AirPlay và chờ lỗi xảy ra hoặc bị ngắt.\n" +
            "3. Quay lại đây, chạm “Gửi log” và chọn nơi gửi tệp cho nhà phát triển."

        textView.translatesAutoresizingMaskIntoConstraints = false
        textView.isEditable = false
        textView.isSelectable = true
        textView.alwaysBounceVertical = true
        textView.backgroundColor = .secondarySystemBackground
        textView.textColor = .label
        textView.font = .monospacedSystemFont(ofSize: 10, weight: .regular)
        textView.layer.cornerRadius = 12
        textView.clipsToBounds = true
        textView.textContainerInset = UIEdgeInsets(top: 12, left: 10, bottom: 12, right: 10)

        configureButton(prepareButton, title: "Chuẩn bị log", symbol: "arrow.clockwise", primary: false)
        prepareButton.addTarget(self, action: #selector(prepareTapped), for: .touchUpInside)
        configureButton(sendButton, title: "Gửi log", symbol: "square.and.arrow.up", primary: true)
        sendButton.addTarget(self, action: #selector(sendTapped), for: .touchUpInside)

        let actions = UIStackView(arrangedSubviews: [prepareButton, sendButton])
        actions.translatesAutoresizingMaskIntoConstraints = false
        actions.axis = .horizontal
        actions.alignment = .fill
        actions.distribution = .fillEqually
        actions.spacing = 10

        let pathLabel = UILabel()
        pathLabel.translatesAutoresizingMaskIntoConstraints = false
        pathLabel.font = .systemFont(ofSize: 11)
        pathLabel.textColor = .tertiaryLabel
        pathLabel.numberOfLines = 2
        pathLabel.text = "Tệp chia sẻ: FloatWeb-AirPlay-Diagnostics.log"

        view.addSubview(statusLabel)
        view.addSubview(instructionLabel)
        view.addSubview(textView)
        view.addSubview(actions)
        view.addSubview(pathLabel)

        NSLayoutConstraint.activate([
            statusLabel.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 10),
            statusLabel.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 14),
            statusLabel.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -14),

            instructionLabel.topAnchor.constraint(equalTo: statusLabel.bottomAnchor, constant: 9),
            instructionLabel.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 14),
            instructionLabel.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -14),

            actions.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 12),
            actions.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -12),
            actions.bottomAnchor.constraint(equalTo: pathLabel.topAnchor, constant: -8),
            actions.heightAnchor.constraint(equalToConstant: 48),

            pathLabel.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 14),
            pathLabel.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -14),
            pathLabel.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -8),

            textView.topAnchor.constraint(equalTo: instructionLabel.bottomAnchor, constant: 10),
            textView.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 12),
            textView.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -12),
            textView.bottomAnchor.constraint(equalTo: actions.topAnchor, constant: -10)
        ])
    }

    private func configureButton(_ button: UIButton, title: String, symbol: String, primary: Bool) {
        button.translatesAutoresizingMaskIntoConstraints = false
        var configuration = UIButton.Configuration.filled()
        configuration.title = title
        configuration.image = UIImage(systemName: symbol)
        configuration.imagePadding = 7
        configuration.cornerStyle = .large
        configuration.baseBackgroundColor = primary ? .systemBlue : .secondarySystemBackground
        configuration.baseForegroundColor = primary ? .white : .label
        button.configuration = configuration
        button.accessibilityLabel = title
    }

    private func refreshLogs() {
        // readLogSnapshot waits for queued appends so this screen never reads a partial write.
        let snapshot = AirPlayDiagnostics.shared.readLogSnapshot()
        let lineCount = snapshot.text.isEmpty ? 0 : snapshot.text.split(separator: "\n").count
        let size = ByteCountFormatter.string(fromByteCount: Int64(snapshot.byteCount), countStyle: .file)
        let updated = snapshot.modifiedAt.map {
            ISO8601DateFormatter().string(from: $0)
        } ?? "chưa có"

        var status = "\(lineCount) dòng • \(size) • cập nhật: \(updated)"
        if let error = snapshot.writeError, !error.isEmpty {
            status += "\nLỗi ghi log: \(error)"
            statusLabel.textColor = .systemRed
        } else {
            statusLabel.textColor = .secondaryLabel
        }
        statusLabel.text = status
        textView.text = snapshot.text.isEmpty
            ? "Chưa có sự kiện nào. Hãy chuẩn bị log, tải lại trang và thử phát video."
            : snapshot.text
    }

    @objc private func prepareTapped() {
        let alert = UIAlertController(
            title: "Bắt đầu phiên log mới?",
            message: "FloatWeb sẽ xóa log cũ, đóng màn hình này và tải lại trang hiện tại. Sau đó anh hãy phát video, thử AirPlay và quay lại gửi log.",
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: "Để sau", style: .cancel))
        alert.addAction(UIAlertAction(title: "Xóa log và tải lại", style: .destructive) { [weak self] _ in
            guard let self else { return }
            AirPlayDiagnostics.shared.clearLog()
            self.refreshLogs()
            self.dismiss(animated: true) { [weak self] in
                self?.onPrepareCapture?()
            }
        })
        present(alert, animated: true)
    }

    @objc private func sendTapped() {
        let snapshot = AirPlayDiagnostics.shared.readLogSnapshot()
        guard !snapshot.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let url = AirPlayDiagnostics.shared.logFileURLForSharing() else {
            showMessage("Chưa có log để gửi. Hãy chạm “Chuẩn bị log”, thử lại lỗi rồi gửi log.")
            return
        }
        let activity = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        if let popover = activity.popoverPresentationController {
            popover.sourceView = sendButton
            popover.sourceRect = sendButton.bounds
        }
        present(activity, animated: true)
    }

    @objc private func closeViewer() {
        dismiss(animated: true)
    }

    private func showMessage(_ message: String) {
        let alert = UIAlertController(title: "Nhật ký AirPlay", message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Đóng", style: .default))
        present(alert, animated: true)
    }
}
