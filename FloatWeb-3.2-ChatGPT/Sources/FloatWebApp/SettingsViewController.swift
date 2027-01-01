import UIKit
import WebKit

final class SettingsViewController: UITableViewController {
    var onModeSelected: ((HiddenAirPlayMode) -> Void)?
    var onPrepareLogCapture: (() -> Void)?

    private enum Section: Int, CaseIterable {
        case hiddenAirPlay
        case web
        case data
        case diagnostics
    }

    private let defaults = UserDefaults.standard
    private let popupDefaultKey = "floatweb.popup.block.default"

    init() {
        super.init(style: .insetGrouped)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        BrowserFontManager.apply(to: view)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "Cài đặt"
        navigationItem.rightBarButtonItem = UIBarButtonItem(systemItem: .done, primaryAction: UIAction { [weak self] _ in
            self?.dismiss(animated: true)
        })
    }

    override func numberOfSections(in tableView: UITableView) -> Int {
        Section.allCases.count
    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        Section(rawValue: section) == Section.hiddenAirPlay ? HiddenAirPlayMode.allCases.count : 1
    }

    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        guard let kind = Section(rawValue: section) else { return nil }
        switch kind {
        case .hiddenAirPlay: return "Truyền ẩn"
        case .web: return "Trang web"
        case .data: return "Dữ liệu"
        case .diagnostics: return "Chẩn đoán"
        }
    }

    override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        guard let kind = Section(rawValue: section) else { return nil }
        switch kind {
        case .hiddenAirPlay:
            return "Chỉ chọn một. Áp dụng từ lần rời app tiếp theo, không cần mở lại app. Trình phát nhúng trong khung riêng có thể không tự mở PiP; video đang toàn màn hình thì iOS vẫn có thể tự mở PiP theo cài đặt hệ thống."
        case .web:
            return "Có thể đổi riêng cho từng trang trong menu ⋯."
        case .data:
            return nil
        case .diagnostics:
            let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
            return "FloatWeb \(version)"
        }
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = UITableViewCell(style: .default, reuseIdentifier: nil)
        var content = cell.defaultContentConfiguration()
        content.secondaryTextProperties.color = .secondaryLabel

        switch Section(rawValue: indexPath.section) ?? .diagnostics {
        case .hiddenAirPlay:
            let mode = HiddenAirPlayMode.allCases[indexPath.row]
            let selected = mode == HiddenAirPlayMode.current
            content.text = mode.title
            content.secondaryText = mode.detail
            content.image = UIImage(systemName: mode.symbol)
            cell.accessoryType = selected ? .checkmark : .none
            if selected { cell.accessibilityTraits.insert(.selected) }
        case .web:
            content.text = "Chặn cửa sổ bật lên"
            content.secondaryText = "Mặc định cho mọi trang"
            content.image = UIImage(systemName: "hand.raised")
            let toggle = UISwitch()
            toggle.isOn = defaults.object(forKey: popupDefaultKey) as? Bool ?? true
            toggle.accessibilityLabel = "Chặn cửa sổ bật lên"
            toggle.addAction(UIAction { [weak self, weak toggle] _ in
                guard let self, let toggle else { return }
                self.defaults.set(toggle.isOn, forKey: self.popupDefaultKey)
            }, for: .valueChanged)
            cell.accessoryView = toggle
            cell.selectionStyle = .none
        case .data:
            content.text = "Xoá dữ liệu website"
            content.textProperties.color = .systemRed
            content.image = UIImage(systemName: "trash")
            content.imageProperties.tintColor = .systemRed
        case .diagnostics:
            content.text = "Nhật ký AirPlay"
            content.secondaryText = "Xem, sao chép, chia sẻ log và video thử"
            content.image = UIImage(systemName: "waveform.path.ecg")
            cell.accessoryType = .disclosureIndicator
        }

        cell.contentConfiguration = content
        return cell
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        switch Section(rawValue: indexPath.section) ?? .web {
        case .hiddenAirPlay:
            onModeSelected?(HiddenAirPlayMode.allCases[indexPath.row])
            tableView.reloadSections(IndexSet(integer: indexPath.section), with: .none)
        case .web:
            break
        case .data:
            confirmClearWebsiteData()
        case .diagnostics:
            showLogs()
        }
    }

    private func showLogs() {
        let logs = AirPlayLogsViewController()
        logs.onPrepareCapture = { [weak self] in
            guard let self else { return }
            self.dismiss(animated: true) { [weak self] in
                self?.onPrepareLogCapture?()
            }
        }
        let navigation = UINavigationController(rootViewController: logs)
        navigation.modalPresentationStyle = .pageSheet
        present(navigation, animated: true)
    }

    private func confirmClearWebsiteData() {
        let alert = UIAlertController(
            title: "Xoá dữ liệu website?",
            message: "Cookie, bộ nhớ đệm và dữ liệu đăng nhập của các website trên FloatWeb sẽ bị xoá.",
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: "Huỷ", style: .cancel))
        alert.addAction(UIAlertAction(title: "Xoá dữ liệu", style: .destructive) { [weak self] _ in
            WKWebsiteDataStore.default().removeData(
                ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(),
                modifiedSince: .distantPast
            ) {
                let done = UIAlertController(title: "Đã xoá dữ liệu website", message: nil, preferredStyle: .alert)
                done.addAction(UIAlertAction(title: "OK", style: .default))
                self?.present(done, animated: true)
            }
        })
        present(alert, animated: true)
    }
}
