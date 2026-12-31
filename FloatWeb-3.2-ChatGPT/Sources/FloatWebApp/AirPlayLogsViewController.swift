import UIKit
import Foundation

final class AirPlayLogsViewController: UIViewController {
    private let statusLabel = UILabel()
    private let textView = UITextView()
    private let refreshButton = UIButton(type: .system)
    private let copyButton = UIButton(type: .system)
    private let shareButton = UIButton(type: .system)
    private let clearButton = UIButton(type: .system)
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
        navigationItem.rightBarButtonItem = UIBarButtonItem(
            title: "Thử video",
            style: .plain,
            target: self,
            action: #selector(openVideoTest)
        )
        configureInterface()
        refreshLogs(scrollToEnd: true)
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        refreshTimer?.invalidate()
        refreshTimer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
            self?.refreshLogs(scrollToEnd: false)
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

        textView.translatesAutoresizingMaskIntoConstraints = false
        textView.isEditable = false
        textView.isSelectable = true
        textView.alwaysBounceVertical = true
        textView.backgroundColor = .secondarySystemBackground
        textView.textColor = .label
        textView.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        textView.layer.cornerRadius = 12
        textView.clipsToBounds = true
        textView.textContainerInset = UIEdgeInsets(top: 12, left: 10, bottom: 12, right: 10)
        textView.text = "Chưa có log. Mở một video hoặc thử AirPlay để tạo sự kiện."

        configureActionButton(refreshButton, title: "Làm mới", symbol: "arrow.clockwise", action: #selector(refreshTapped))
        configureActionButton(copyButton, title: "Sao chép", symbol: "doc.on.doc", action: #selector(copyTapped))
        configureActionButton(shareButton, title: "Chia sẻ", symbol: "square.and.arrow.up", action: #selector(shareTapped))
        configureActionButton(clearButton, title: "Xóa log", symbol: "trash", action: #selector(clearTapped))
        clearButton.tintColor = .systemRed

        let actions = UIStackView(arrangedSubviews: [refreshButton, copyButton, shareButton, clearButton])
        actions.translatesAutoresizingMaskIntoConstraints = false
        actions.axis = .horizontal
        actions.alignment = .fill
        actions.distribution = .fillEqually
        actions.spacing = 7

        let pathLabel = UILabel()
        pathLabel.translatesAutoresizingMaskIntoConstraints = false
        pathLabel.font = .systemFont(ofSize: 11)
        pathLabel.textColor = .tertiaryLabel
        pathLabel.numberOfLines = 2
        pathLabel.text = "Tệp: Documents/FloatWeb-AirPlay-Diagnostics.log • tự cập nhật mỗi 2 giây"

        view.addSubview(statusLabel)
        view.addSubview(textView)
        view.addSubview(actions)
        view.addSubview(pathLabel)

        NSLayoutConstraint.activate([
            statusLabel.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 10),
            statusLabel.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 14),
            statusLabel.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -14),

            actions.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 12),
            actions.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -12),
            actions.bottomAnchor.constraint(equalTo: pathLabel.topAnchor, constant: -8),
            actions.heightAnchor.constraint(equalToConstant: 46),

            pathLabel.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 14),
            pathLabel.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -14),
            pathLabel.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -8),

            textView.topAnchor.constraint(equalTo: statusLabel.bottomAnchor, constant: 10),
            textView.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 12),
            textView.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -12),
            textView.bottomAnchor.constraint(equalTo: actions.topAnchor, constant: -10)
        ])
    }

    private func configureActionButton(_ button: UIButton, title: String, symbol: String, action: Selector) {
        button.translatesAutoresizingMaskIntoConstraints = false
        button.setTitle(title, for: .normal)
        button.setImage(UIImage(systemName: symbol), for: .normal)
        button.tintColor = .systemBlue
        button.setTitleColor(.systemBlue, for: .normal)
        button.titleLabel?.font = .systemFont(ofSize: 12, weight: .semibold)
        button.backgroundColor = .secondarySystemBackground
        button.layer.cornerRadius = 10
        button.layer.borderWidth = 1
        button.layer.borderColor = UIColor.separator.cgColor
        button.addTarget(self, action: action, for: .touchUpInside)
        button.accessibilityLabel = title
    }

    @objc private func refreshTapped() {
        refreshLogs(scrollToEnd: true)
    }

    private func refreshLogs(scrollToEnd: Bool) {
        // readLogSnapshot waits on the logger's serial queue, so all queued appends
        // finish before this screen reads the file.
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

        let shouldFollow = scrollToEnd ||
            (textView.contentOffset.y + textView.bounds.height >= textView.contentSize.height - 48)
        let visibleText = snapshot.text.isEmpty
            ? "Chưa có sự kiện nào được ghi.\n\nMở một video, bấm AirPlay hoặc thử chuyển ứng dụng. Màn hình này sẽ tự cập nhật."
            : snapshot.text
        if textView.text != visibleText {
            textView.text = visibleText
        }
        if shouldFollow, !visibleText.isEmpty {
            let end = NSRange(location: max(0, (visibleText as NSString).length - 1), length: 0)
            textView.scrollRangeToVisible(end)
        }
    }

    @objc private func copyTapped() {
        let snapshot = AirPlayDiagnostics.shared.readLogSnapshot()
        guard !snapshot.text.isEmpty else {
            showMessage("Chưa có nội dung log để sao chép.")
            return
        }
        UIPasteboard.general.string = snapshot.text
        showMessage("Đã sao chép \(snapshot.text.split(separator: "\n").count) dòng log.")
    }

    @objc private func shareTapped() {
        guard let url = AirPlayDiagnostics.shared.logFileURLForSharing() else {
            showMessage("Chưa có file log để chia sẻ.")
            return
        }
        let activity = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        if let popover = activity.popoverPresentationController {
            popover.sourceView = shareButton
            popover.sourceRect = shareButton.bounds
        }
        present(activity, animated: true)
    }

    @objc private func clearTapped() {
        let alert = UIAlertController(
            title: "Xóa nhật ký AirPlay?",
            message: "Log cũ sẽ được xóa. FloatWeb tiếp tục ghi log mới ngay sau đó.",
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: "Giữ lại", style: .cancel))
        alert.addAction(UIAlertAction(title: "Xóa log", style: .destructive, handler: { [weak self] _ in
            AirPlayDiagnostics.shared.clearLog()
            self?.refreshLogs(scrollToEnd: true)
        }))
        present(alert, animated: true)
    }

    @objc private func closeViewer() {
        dismiss(animated: true)
    }

    @objc private func openVideoTest() {
        let controller = AirPlayDiagnosticsTestViewController()
        if let navigationController {
            navigationController.pushViewController(controller, animated: true)
        } else {
            let navigation = UINavigationController(rootViewController: controller)
            present(navigation, animated: true)
        }
    }

    private func showMessage(_ message: String) {
        let alert = UIAlertController(title: "Nhật ký AirPlay", message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Đóng", style: .default))
        present(alert, animated: true)
    }
}
