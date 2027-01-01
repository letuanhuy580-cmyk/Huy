import UIKit

final class MediaSourcesViewController: UITableViewController {
    private let items: [MediaScanItem]

    init(items: [MediaScanItem]) {
        self.items = items.sorted { $0.order > $1.order }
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
        title = "Nguồn media"
        navigationItem.rightBarButtonItem = UIBarButtonItem(systemItem: .done, primaryAction: UIAction { [weak self] _ in
            self?.dismiss(animated: true)
        })
        if items.isEmpty {
            let empty = UILabel()
            empty.text = "Chưa phát hiện nguồn media. Hãy mở trang video và nhấn Play trước."
            empty.textColor = .secondaryLabel
            empty.textAlignment = .center
            empty.numberOfLines = 0
            empty.translatesAutoresizingMaskIntoConstraints = false
            tableView.backgroundView = empty
            NSLayoutConstraint.activate([
                empty.leadingAnchor.constraint(equalTo: tableView.layoutMarginsGuide.leadingAnchor),
                empty.trailingAnchor.constraint(equalTo: tableView.layoutMarginsGuide.trailingAnchor),
                empty.centerYAnchor.constraint(equalTo: tableView.centerYAnchor)
            ])
        }
    }

    override func numberOfSections(in tableView: UITableView) -> Int { 1 }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        items.count
    }

    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        "Đã phát hiện \(items.count) mục"
    }

    override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        "Danh sách chỉ hiển thị loại nguồn và host, không hiển thị URL có token đăng nhập. Nhấn nút AirPlay ngay trên video để yêu cầu truyền đúng player. MSE tách audio/video thành nhiều SourceBuffer vẫn là giới hạn relay hiện tại."
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = UITableViewCell(style: .subtitle, reuseIdentifier: nil)
        let item = items[indexPath.row]
        var content = cell.defaultContentConfiguration()
        content.text = item.kind
        content.secondaryText = "\(item.sourceHost) · trang: \(item.pageHost)\n\(item.detail)"
        content.secondaryTextProperties.color = .secondaryLabel
        content.secondaryTextProperties.numberOfLines = 3
        content.image = UIImage(systemName: symbol(for: item.kind))
        content.imageProperties.tintColor = FloatWebTheme.cyan
        cell.contentConfiguration = content
        cell.selectionStyle = .none
        return cell
    }

    private func symbol(for kind: String) -> String {
        if kind.localizedCaseInsensitiveContains("DASH") { return "rectangle.stack" }
        if kind.localizedCaseInsensitiveContains("HLS") { return "dot.radiowaves.left.and.right" }
        if kind.localizedCaseInsensitiveContains("MediaSource") { return "waveform" }
        return "video"
    }
}
