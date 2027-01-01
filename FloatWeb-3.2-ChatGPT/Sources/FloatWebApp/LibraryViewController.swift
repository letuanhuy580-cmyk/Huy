import UIKit

/// Downloaded files live in Documents/Downloads, visible in the Files app.
enum DownloadStore {
    static var directory: URL {
        let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Downloads", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// A new, unused file URL. The server's suggested name is reduced to a plain file name.
    static func destination(for suggestedName: String) -> URL {
        var name = (suggestedName as NSString).lastPathComponent
        if name.isEmpty || name == "." || name == ".." || name == "/" { name = "download" }
        var candidate = directory.appendingPathComponent(name)
        let base = candidate.deletingPathExtension().lastPathComponent
        let ext = candidate.pathExtension
        var index = 1
        while FileManager.default.fileExists(atPath: candidate.path) {
            index += 1
            candidate = directory.appendingPathComponent(ext.isEmpty ? "\(base) \(index)" : "\(base) \(index).\(ext)")
        }
        return candidate
    }

    static func files() -> [URL] {
        let urls = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        return urls.sorted { modified($0) > modified($1) }
    }

    static func sizeText(of url: URL) -> String {
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
        return ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file)
    }

    private static func modified(_ url: URL) -> Date {
        (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? Date.distantPast
    }
}

/// Bookmarks, history and downloads in one sheet. Uses the same storage keys as earlier builds.
final class LibraryViewController: UITableViewController {
    private enum Page: Int {
        case bookmarks
        case history
        case downloads
    }

    private struct Row {
        let title: String
        let detail: String
        let url: URL
    }

    private let picker = UISegmentedControl(items: ["Dấu trang", "Lịch sử", "Tải về"])
    private let onOpen: (URL) -> Void
    private let defaults = UserDefaults.standard
    private var rows: [Row] = []

    private var page: Page { Page(rawValue: picker.selectedSegmentIndex) ?? .bookmarks }

    init(onOpen: @escaping (URL) -> Void) {
        self.onOpen = onOpen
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
        picker.selectedSegmentIndex = Page.bookmarks.rawValue
        picker.addAction(UIAction { [weak self] _ in self?.reload() }, for: .valueChanged)
        navigationItem.titleView = picker
        navigationItem.rightBarButtonItem = UIBarButtonItem(systemItem: .done, primaryAction: UIAction { [weak self] _ in
            self?.dismiss(animated: true)
        })
        reload()
    }

    private func reload() {
        switch page {
        case .bookmarks:
            let saved = defaults.array(forKey: "floatweb.bookmarks") as? [[String: String]] ?? []
            rows = saved.compactMap { (item: [String: String]) -> Row? in
                guard let raw = item["url"], let url = URL(string: raw) else { return nil }
                return Row(title: item["title"] ?? url.host ?? raw, detail: raw, url: url)
            }
        case .history:
            let history = defaults.stringArray(forKey: "floatweb.history") ?? []
            rows = history.compactMap { (raw: String) -> Row? in
                guard let url = URL(string: raw) else { return nil }
                return Row(title: url.host ?? raw, detail: raw, url: url)
            }
        case .downloads:
            rows = DownloadStore.files().map { (url: URL) -> Row in
                Row(title: url.lastPathComponent, detail: DownloadStore.sizeText(of: url), url: url)
            }
        }

        navigationItem.leftBarButtonItem = page == .history && !rows.isEmpty
            ? UIBarButtonItem(title: "Xoá hết", primaryAction: UIAction { [weak self] _ in self?.clearHistory() })
            : nil

        if rows.isEmpty {
            let label = UILabel()
            label.textAlignment = .center
            label.textColor = .secondaryLabel
            label.font = .preferredFont(forTextStyle: .body)
            switch page {
            case .bookmarks: label.text = "Chưa có dấu trang"
            case .history: label.text = "Chưa có lịch sử"
            case .downloads: label.text = "Chưa có tệp tải về"
            }
            tableView.backgroundView = label
        } else {
            tableView.backgroundView = nil
        }
        tableView.reloadData()
    }

    private func clearHistory() {
        defaults.removeObject(forKey: "floatweb.history")
        reload()
    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        rows.count
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = UITableViewCell(style: .default, reuseIdentifier: nil)
        let row = rows[indexPath.row]
        var content = cell.defaultContentConfiguration()
        content.text = row.title
        content.textProperties.numberOfLines = 1
        content.secondaryText = row.detail
        content.secondaryTextProperties.numberOfLines = 1
        content.secondaryTextProperties.color = .secondaryLabel
        cell.contentConfiguration = content
        return cell
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        let row = rows[indexPath.row]
        if page == .downloads {
            let activity = UIActivityViewController(activityItems: [row.url], applicationActivities: nil)
            if let cell = tableView.cellForRow(at: indexPath) {
                activity.popoverPresentationController?.sourceView = cell
                activity.popoverPresentationController?.sourceRect = cell.bounds
            }
            present(activity, animated: true)
        } else {
            dismiss(animated: true) { [onOpen] in onOpen(row.url) }
        }
    }

    override func tableView(_ tableView: UITableView, commit editingStyle: UITableViewCell.EditingStyle, forRowAt indexPath: IndexPath) {
        guard editingStyle == .delete else { return }
        let row = rows[indexPath.row]
        switch page {
        case .bookmarks:
            var saved = defaults.array(forKey: "floatweb.bookmarks") as? [[String: String]] ?? []
            saved.removeAll { $0["url"] == row.detail }
            defaults.set(saved, forKey: "floatweb.bookmarks")
        case .history:
            var history = defaults.stringArray(forKey: "floatweb.history") ?? []
            history.removeAll { $0 == row.detail }
            defaults.set(history, forKey: "floatweb.history")
        case .downloads:
            try? FileManager.default.removeItem(at: row.url)
        }
        reload()
    }
}
