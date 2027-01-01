import UIKit

protocol TabsViewControllerDelegate: AnyObject {
    var openTabs: [BrowserTab] { get }
    var activeTabIdentifier: UUID? { get }
    var tabLimit: Int { get }
    func selectTab(_ tab: BrowserTab)
    func closeTab(_ tab: BrowserTab)
    func openNewTab()
}

/// Tab overview backed directly by the browser's tab list. Switching never reloads a page.
final class TabsViewController: UITableViewController {
    private weak var browser: TabsViewControllerDelegate?

    init(browser: TabsViewControllerDelegate) {
        self.browser = browser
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
        title = "Tab"
        navigationItem.leftBarButtonItem = UIBarButtonItem(systemItem: .add, primaryAction: UIAction { [weak self] _ in
            self?.browser?.openNewTab()
            self?.dismiss(animated: true)
        })
        navigationItem.leftBarButtonItem?.accessibilityLabel = "Tab mới"
        navigationItem.rightBarButtonItem = UIBarButtonItem(systemItem: .done, primaryAction: UIAction { [weak self] _ in
            self?.dismiss(animated: true)
        })
    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        browser?.openTabs.count ?? 0
    }

    override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        guard let browser else { return nil }
        return "\(browser.openTabs.count)/\(browser.tabLimit) tab"
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = UITableViewCell(style: .default, reuseIdentifier: nil)
        guard let browser, indexPath.row < browser.openTabs.count else { return cell }
        let tab = browser.openTabs[indexPath.row]
        let isActive = tab.id == browser.activeTabIdentifier

        var content = cell.defaultContentConfiguration()
        content.text = tab.displayTitle
        content.textProperties.numberOfLines = 1
        content.secondaryText = tab.webView.url?.host ?? tab.lastURL?.host
        content.secondaryTextProperties.color = .secondaryLabel
        content.image = UIImage(systemName: isActive ? "checkmark.circle.fill" : "globe")
        content.imageProperties.tintColor = isActive ? FloatWebTheme.cyan : FloatWebTheme.muted
        cell.contentConfiguration = content
        if isActive { cell.accessibilityTraits.insert(.selected) }

        let close = UIButton(type: .system, primaryAction: UIAction(image: UIImage(systemName: "xmark")) { [weak self] _ in
            self?.close(tab)
        })
        close.frame = CGRect(x: 0, y: 0, width: 44, height: 44)
        close.accessibilityLabel = "Đóng tab \(tab.displayTitle)"
        cell.accessoryView = close
        return cell
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        guard let browser, indexPath.row < browser.openTabs.count else { return }
        browser.selectTab(browser.openTabs[indexPath.row])
        dismiss(animated: true)
    }

    override func tableView(_ tableView: UITableView, commit editingStyle: UITableViewCell.EditingStyle, forRowAt indexPath: IndexPath) {
        guard editingStyle == .delete, let browser, indexPath.row < browser.openTabs.count else { return }
        close(browser.openTabs[indexPath.row])
    }

    private func close(_ tab: BrowserTab) {
        browser?.closeTab(tab)
        tableView.reloadData()
    }
}
