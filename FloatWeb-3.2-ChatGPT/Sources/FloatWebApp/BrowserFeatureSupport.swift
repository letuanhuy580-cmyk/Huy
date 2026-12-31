import UIKit
import WebKit
import ObjectiveC

/// Per-site presentation preferences and global built-in extension switches.
enum BrowserFeatureStore {
    static let defaults = UserDefaults.standard
    static let darkWebsitesKey = "floatweb.extension.darkWebsites"
    static let typographyKey = "floatweb.extension.typography"
    static let popupProtectionKey = "floatweb.popup.block.default"
    static let appFontNameKey = "floatweb.browser.appFontName"

    /// One shared family name for all native FloatWeb controls and every website.
    static var appFontName: String {
        defaults.string(forKey: appFontNameKey)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    static func setAppFontName(_ name: String) {
        let cleaned = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(80))
        defaults.set(cleaned, forKey: appFontNameKey)
    }

    static var darkWebsitesEnabled: Bool {
        defaults.object(forKey: darkWebsitesKey) as? Bool ?? false
    }

    static var typographyEnabled: Bool {
        defaults.object(forKey: typographyKey) as? Bool ?? true
    }

    static var popupProtectionEnabled: Bool {
        defaults.object(forKey: popupProtectionKey) as? Bool ?? true
    }

    private static func siteKey(_ prefix: String, for url: URL?) -> String? {
        guard let host = url?.host?.lowercased(), !host.isEmpty else { return nil }
        return "\(prefix).\(host)"
    }

    static func desktopMode(for url: URL?) -> Bool {
        guard let key = siteKey("floatweb.desktop", for: url) else { return false }
        return defaults.bool(forKey: key)
    }

    static func setDesktopMode(_ enabled: Bool, for url: URL?) {
        guard let key = siteKey("floatweb.desktop", for: url) else { return }
        defaults.set(enabled, forKey: key)
    }

    static func textScale(for url: URL?) -> Double {
        guard let key = siteKey("floatweb.textScale", for: url) else { return 1 }
        let value = defaults.double(forKey: key)
        return value > 0 ? min(max(value, 0.75), 1.6) : 1
    }

    static func setTextScale(_ scale: Double, for url: URL?) {
        guard let key = siteKey("floatweb.textScale", for: url) else { return }
        defaults.set(min(max(scale, 0.75), 1.6), forKey: key)
    }

    static func pageEnhancementScript(for url: URL?) -> String {
        let config: [String: Any] = [
            "dark": darkWebsitesEnabled,
            "typography": typographyEnabled,
            "font": appFontName,
            "fontEnabled": !appFontName.isEmpty,
            "scale": textScale(for: url)
        ]
        let data = (try? JSONSerialization.data(withJSONObject: config, options: [.fragmentsAllowed])) ?? Data("{}".utf8)
        let json = String(data: data, encoding: .utf8) ?? "{}"
        return """
        (() => {
          const cfg = \(json);
          const id = "floatweb-browser-enhancements";
          let style = document.getElementById(id);
          if (!style) {
            style = document.createElement("style");
            style.id = id;
            (document.head || document.documentElement).appendChild(style);
          }
          const rules = [];
          if (cfg.typography) {
            rules.push("html{font-size:" + (100 * cfg.scale) + "% !important}");
          }
          if (cfg.fontEnabled && cfg.font) {
            rules.push("html,body,body *{font-family:" + JSON.stringify(cfg.font) + ",-apple-system,BlinkMacSystemFont,sans-serif !important}");
          }
          if (cfg.dark) {
            rules.push("html{background:#15171b !important;filter:invert(1) hue-rotate(180deg) !important}");
            rules.push("img,video,canvas,iframe,svg,picture{filter:invert(1) hue-rotate(180deg) !important}");
          }
          style.textContent = rules.join("\\n");
          window.dispatchEvent(new Event("floatweb:appearanceChanged"));
          window.__floatWebLastFontConfig = cfg;
          if (typeof window.__floatWebApplyFontConfig === "function") window.__floatWebApplyFontConfig(cfg);
          try {
            document.querySelectorAll("iframe").forEach(frame => {
              frame.contentWindow && frame.contentWindow.postMessage({ __floatwebFontConfig: cfg }, "*");
            });
          } catch (_) {}
        })();
        """
    }

    /// Injected into every main frame and iframe so a single global font preference
    /// can be relayed into cross-origin embedded players without reading their content.
    static let webFontBridgeScript = #"""
    (() => {
      if (window.__floatWebFontBridgeInstalled) return;
      window.__floatWebFontBridgeInstalled = true;
      const apply = cfg => {
        if (!cfg || typeof cfg !== "object") return;
        let style = document.getElementById("floatweb-browser-enhancements");
        if (!style) {
          style = document.createElement("style");
          style.id = "floatweb-browser-enhancements";
          (document.head || document.documentElement).appendChild(style);
        }
        const rules = [];
        if (cfg.typography) rules.push("html{font-size:" + (100 * cfg.scale) + "% !important}");
        if (cfg.fontEnabled && cfg.font) {
          rules.push("html,body,body *{font-family:" + JSON.stringify(cfg.font) + ",-apple-system,BlinkMacSystemFont,sans-serif !important}");
        }
        if (cfg.dark) {
          rules.push("html{background:#15171b !important;filter:invert(1) hue-rotate(180deg) !important}");
          rules.push("img,video,canvas,iframe,svg,picture{filter:invert(1) hue-rotate(180deg) !important}");
        }
        style.textContent = rules.join("\n");
        try {
          document.querySelectorAll("iframe").forEach(frame => {
            frame.contentWindow && frame.contentWindow.postMessage({ __floatwebFontConfig: cfg }, "*");
          });
        } catch (_) {}
      };
      window.addEventListener("message", event => {
        const data = event && event.data;
        if (data && data.__floatwebFontConfig) {
          window.__floatWebLastFontConfig = data.__floatwebFontConfig;
          apply(data.__floatwebFontConfig);
        }
      });
      const watchFrames = () => {
        if (!document.documentElement) {
          document.addEventListener("DOMContentLoaded", watchFrames, { once: true });
          return;
        }
        try {
          new MutationObserver(records => {
            records.forEach(record => record.addedNodes.forEach(node => {
              if (!node || !window.__floatWebLastFontConfig) return;
              const frames = node.tagName === "IFRAME"
                ? [node]
                : (node.querySelectorAll ? Array.from(node.querySelectorAll("iframe")) : []);
              frames.forEach(frame => {
                const send = () => {
                  try { frame.contentWindow.postMessage({ __floatwebFontConfig: window.__floatWebLastFontConfig }, "*"); } catch (_) {}
                };
                frame.addEventListener("load", send, { once: true });
                send();
              });
            }));
          }).observe(document.documentElement, { childList: true, subtree: true });
        } catch (_) {}
      };
      watchFrames();
      const receive = apply;
      window.__floatWebApplyFontConfig = cfg => {
        window.__floatWebLastFontConfig = cfg;
        receive(cfg);
      };
    })();
    """#

    static let readerModeScript = #"""
    (() => {
      const existing = document.getElementById("floatweb-reader-overlay");
      if (existing) { existing.remove(); return "closed"; }
      const candidates = Array.from(document.querySelectorAll("article, main, [role='main']"));
      const source = candidates.sort((a, b) => (b.innerText || "").length - (a.innerText || "").length)[0] || document.body;
      const text = (source && source.innerText ? source.innerText : document.body.innerText || "").trim();
      if (text.length < 120) return "not-enough-text";
      const overlay = document.createElement("section");
      overlay.id = "floatweb-reader-overlay";
      overlay.setAttribute("role", "dialog");
      overlay.setAttribute("aria-label", "Trình đọc FloatWeb");
      const close = document.createElement("button");
      close.type = "button";
      close.textContent = "Đóng trình đọc";
      close.style.cssText = "position:sticky;top:0;float:right;padding:10px 14px;border:0;border-radius:18px;background:#1769aa;color:#fff;font:600 14px -apple-system,sans-serif";
      close.addEventListener("click", () => overlay.remove());
      const heading = document.createElement("h1");
      heading.textContent = document.title || "Bài viết";
      const content = document.createElement("pre");
      content.textContent = text;
      content.style.cssText = "white-space:pre-wrap;overflow-wrap:anywhere;font:18px/1.75 Georgia,serif;color:#20242a";
      overlay.style.cssText = "position:fixed;inset:0;z-index:2147483647;overflow:auto;padding:22px max(20px,calc((100vw - 760px)/2));background:#faf8f2;color:#20242a;box-sizing:border-box;font:18px/1.7 Georgia,serif";
      heading.style.cssText = "font:700 30px/1.2 Georgia,serif;margin:36px 0 24px";
      overlay.append(close, heading, content);
      document.documentElement.appendChild(overlay);
      return "opened";
    })();
    """#
}

/// Changes the font of native FloatWeb controls while preserving each control's
/// original point size and bold/italic traits. WKWebView internals are deliberately skipped.
private var floatWebOriginalFontAssociationKey: UInt8 = 0

enum BrowserFontManager {
    static func resolvedFont(named familyName: String, matching template: UIFont) -> UIFont? {
        let name = familyName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return nil }

        let direct = UIFont(name: name, size: template.pointSize)
        let family = UIFont.familyNames.first {
            $0.localizedCaseInsensitiveCompare(name) == .orderedSame
        }
        let familyFace = family.flatMap { familyName -> String? in
            let faces = UIFont.fontNames(forFamilyName: familyName)
            return faces.first(where: { $0.localizedCaseInsensitiveContains("regular") }) ?? faces.first
        }
        guard let base = direct ?? familyFace.flatMap({ UIFont(name: $0, size: template.pointSize) }) else {
            return nil
        }
        let traits = template.fontDescriptor.symbolicTraits.intersection(.traitBold.union(.traitItalic))
        guard !traits.isEmpty,
              let descriptor = base.fontDescriptor.withSymbolicTraits(traits) else { return base }
        return UIFont(descriptor: descriptor, size: template.pointSize)
    }

    static var isAppFontAvailable: Bool {
        let family = BrowserFeatureStore.appFontName
        guard !family.isEmpty else { return true }
        return resolvedFont(named: family, matching: .systemFont(ofSize: 14)) != nil
    }

    static func apply(to root: UIView) {
        if root is WKWebView { return }
        if let label = root as? UILabel { applyFont(to: label) }
        if let field = root as? UITextField { applyFont(to: field) }
        if let textView = root as? UITextView { applyFont(to: textView) }
        root.subviews.forEach { apply(to: $0) }
    }

    static func applyToVisibleAppWindows() {
        let windows = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap { $0.windows }
        windows.forEach { apply(to: $0) }
    }

    private static func originalFont(for view: UIView, current: UIFont) -> UIFont {
        if let saved = objc_getAssociatedObject(view, &floatWebOriginalFontAssociationKey) as? UIFont {
            return saved
        }
        objc_setAssociatedObject(view, &floatWebOriginalFontAssociationKey, current, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        return current
    }

    private static func applyFont(to label: UILabel) {
        let original = originalFont(for: label, current: label.font)
        applyFont(named: BrowserFeatureStore.appFontName, original: original) { label.font = $0 }
    }

    private static func applyFont(to field: UITextField) {
        let original = originalFont(for: field, current: field.font ?? .systemFont(ofSize: 16))
        applyFont(named: BrowserFeatureStore.appFontName, original: original) { field.font = $0 }
    }

    private static func applyFont(to textView: UITextView) {
        let original = originalFont(for: textView, current: textView.font ?? .systemFont(ofSize: 16))
        applyFont(named: BrowserFeatureStore.appFontName, original: original) { textView.font = $0 }
    }

    private static func applyFont(named name: String, original: UIFont, set: (UIFont) -> Void) {
        guard !name.isEmpty else { set(original); return }
        if let font = resolvedFont(named: name, matching: original) { set(font) }
        else { set(original) }
    }
}

/// Built-in website enhancements. These are app-managed WKWebView features,
/// not installable Safari .appex bundles.
final class BrowserExtensionsViewController: UITableViewController, UITextFieldDelegate {
    private enum Feature: Int, CaseIterable {
        case appFontName
        case darkWebsites
        case typography
        case popupProtection
        case mediaScanner
    }

    var onChanged: (() -> Void)?

    init() {
        super.init(style: .insetGrouped)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "Tiện ích"
        navigationItem.rightBarButtonItem = UIBarButtonItem(systemItem: .done, primaryAction: UIAction { [weak self] _ in
            self?.dismiss(animated: true)
        })
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        BrowserFontManager.apply(to: view)
    }

    override func numberOfSections(in tableView: UITableView) -> Int { 1 }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        Feature.allCases.count
    }

    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        "Tiện ích tích hợp"
    }

    override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        "Nhập tên font một lần để áp dụng cho giao diện FloatWeb và tất cả website. Hãy dùng tên family font có trong iOS hoặc được đóng gói trong app; tên font không tự cài thêm file font. Các tiện ích bên dưới chạy trong FloatWeb, chưa phải Safari Extension (.appex)."
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = UITableViewCell(style: .subtitle, reuseIdentifier: nil)
        guard let feature = Feature(rawValue: indexPath.row) else { return cell }
        cell.selectionStyle = .none
        cell.detailTextLabel?.numberOfLines = 0

        var content = cell.defaultContentConfiguration()
        content.secondaryTextProperties.color = .secondaryLabel

        switch feature {
        case .appFontName:
            content.text = "Font chữ cho app + website"
            content.secondaryText = "Một tên font dùng chung toàn bộ FloatWeb và mọi trang web."
            content.image = UIImage(systemName: "textformat")
            let field = UITextField(frame: CGRect(x: 0, y: 0, width: 150, height: 36))
            field.borderStyle = .roundedRect
            field.placeholder = "Nhập tên font"
            field.text = BrowserFeatureStore.appFontName
            field.autocapitalizationType = .words
            field.autocorrectionType = .no
            field.clearButtonMode = .whileEditing
            field.returnKeyType = .done
            field.delegate = self
            field.accessibilityLabel = "Tên font dùng cho toàn ứng dụng và website"
            cell.accessoryView = field
        case .darkWebsites:
            content.text = "Chế độ tối cho website"
            content.secondaryText = "Làm tối nền và đảo màu ảnh/video để dễ đọc ban đêm."
            content.image = UIImage(systemName: "moon")
            let toggle = makeSwitch(isOn: BrowserFeatureStore.darkWebsitesEnabled, key: BrowserFeatureStore.darkWebsitesKey)
            cell.accessoryView = toggle
        case .typography:
            content.text = "Tùy chỉnh cỡ chữ website"
            content.secondaryText = "Cỡ chữ riêng cho từng website; font chung được nhập ở dòng đầu."
            content.image = UIImage(systemName: "textformat")
            let toggle = makeSwitch(isOn: BrowserFeatureStore.typographyEnabled, key: BrowserFeatureStore.typographyKey)
            cell.accessoryView = toggle
        case .popupProtection:
            content.text = "Chặn cửa sổ bật lên"
            content.secondaryText = "Chặn popup tự động; liên kết do anh chủ động chạm vẫn được giữ."
            content.image = UIImage(systemName: "hand.raised")
            let toggle = makeSwitch(isOn: BrowserFeatureStore.popupProtectionEnabled, key: BrowserFeatureStore.popupProtectionKey)
            cell.accessoryView = toggle
        case .mediaScanner:
            content.text = "Quét video & nguồn AirPlay"
            content.secondaryText = "Đang hoạt động: theo dõi nguồn media, HLS, MP4, DASH và MediaSource."
            content.image = UIImage(systemName: "waveform.badge.magnifyingglass")
            cell.accessoryView = nil
            cell.accessoryType = .detailButton
        }

        cell.contentConfiguration = content
        return cell
    }

    func textFieldDidEndEditing(_ textField: UITextField) {
        BrowserFeatureStore.setAppFontName(textField.text ?? "")
        onChanged?()
    }

    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        textField.resignFirstResponder()
        return true
    }

    private func makeSwitch(isOn: Bool, key: String) -> UISwitch {
        let toggle = UISwitch()
        toggle.isOn = isOn
        toggle.addAction(UIAction { [weak self, weak toggle] _ in
            guard let self, let toggle else { return }
            BrowserFeatureStore.defaults.set(toggle.isOn, forKey: key)
            self.onChanged?()
        }, for: .valueChanged)
        return toggle
    }

    override func tableView(_ tableView: UITableView, accessoryButtonTappedForRowWith indexPath: IndexPath) {
        guard Feature(rawValue: indexPath.row) == .mediaScanner else { return }
        let alert = UIAlertController(
            title: "Quét video & nguồn AirPlay",
            message: "FloatWeb tự theo dõi các nguồn media trong trang và iframe. Khả năng truyền còn tùy định dạng, quyền phát từ xa và DRM của website.",
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: "Đóng", style: .default))
        present(alert, animated: true)
    }
}
