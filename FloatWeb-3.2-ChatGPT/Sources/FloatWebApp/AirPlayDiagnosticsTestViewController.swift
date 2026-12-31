import UIKit
import WebKit
import Foundation

final class AirPlayDiagnosticsTestViewController: UIViewController {
    private enum TestMode: Int {
        case directMP4 = 0
        case mediaSource = 1

        var logValue: String {
            switch self {
            case .directMP4: return "mp4_direct"
            case .mediaSource: return "mse_blob"
            }
        }

        var instruction: String {
            switch self {
            case .directMP4:
                return "MP4 trực tiếp: phát video, sau đó chạm nút AirPlay nằm ngay dưới video."
            case .mediaSource:
                return "MSE / Blob: đợi mẫu tải xong, bật tiếng nếu cần, phát video rồi chạm nút AirPlay."
            }
        }
    }

    private let modeControl = UISegmentedControl(items: ["MP4 trực tiếp", "MSE / Blob"])
    private let instructionLabel = UILabel()
    private let webContainer = UIView()
    private var webView: WKWebView?
    private var mode: TestMode = .directMP4

    private static let directMP4HTML = #"""
    <!doctype html>
    <html lang="vi">
    <head>
      <meta charset="utf-8">
      <meta name="viewport" content="width=device-width,initial-scale=1,maximum-scale=1">
      <title>FloatWeb AirPlay MP4 test</title>
      <style>
        body{font:16px -apple-system,BlinkMacSystemFont,sans-serif;margin:16px;background:#101827;color:#f5f7fb}
        h2{font-size:19px;margin:8px 0}
        p{color:#c3ccda;line-height:1.45}
        video{width:100%;max-height:48vh;background:#000;border-radius:12px}
      </style>
    </head>
    <body>
      <h2>Kiểm tra MP4 trực tiếp</h2>
      <p>Nguồn MP4 mẫu công khai. Đây là video trực tiếp, không dùng MediaSource hay Blob URL.</p>
      <video id="floatweb-direct-test-video" controls playsinline webkit-playsinline preload="metadata"
        src="https://interactive-examples.mdn.mozilla.net/media/cc0-videos/flower.mp4"></video>
      <p>1. Chạm Play và đợi hình ảnh xuất hiện.</p>
      <p>2. Chạm nút “Chọn AirPlay cho video” được thêm ngay dưới trình phát.</p>
      <p>3. Quan sát TV và đối chiếu các dòng diagnostics.test trong nhật ký.</p>
    </body>
    </html>
    """#

    private static let testPickerScript = #"""
    (() => {
      if (window.__floatWebAirPlayDiagnosticTestPickerInstalled) return;
      window.__floatWebAirPlayDiagnosticTestPickerInstalled = true;
      const bridgeName = "floatwebAirPlayDiagnostics";

      const kindOf = video => {
        const value = video.currentSrc || video.src || "";
        if (!value) return "empty";
        try { return new URL(value, location.href).protocol.replace(":", ""); }
        catch (_) { return "unparseable"; }
      };

      const report = (eventName, video, extra = {}) => {
        try {
          const info = {
            event: eventName,
            testMode: document.title,
            pageHost: location.hostname,
            tag: video ? "video" : "document",
            paused: video ? !!video.paused : null,
            readyState: video ? video.readyState : null,
            networkState: video ? video.networkState : null,
            videoWidth: video ? video.videoWidth : null,
            videoHeight: video ? video.videoHeight : null,
            currentTime: video && Number.isFinite(video.currentTime) ? Math.round(video.currentTime * 10) / 10 : null,
            currentSrcKind: video ? kindOf(video) : null,
            disableRemotePlayback: video ? !!video.disableRemotePlayback : null,
            remotePlaybackAttributePresent: video ? video.hasAttribute("disableremoteplayback") : null,
            remotePlaybackAttributeValue: video ? (video.getAttribute("disableremoteplayback") === null ? "absent" : video.getAttribute("disableremoteplayback")) : null,
            wirelessVideoPlaybackDisabled: video && typeof video.webkitWirelessVideoPlaybackDisabled === "boolean"
              ? video.webkitWirelessVideoPlaybackDisabled : null,
            wirelessTarget: video && typeof video.webkitCurrentPlaybackTargetIsWireless === "boolean"
              ? video.webkitCurrentPlaybackTargetIsWireless : null,
            playbackPickerAvailable: video ? typeof video.webkitShowPlaybackTargetPicker === "function" : false
          };
          Object.keys(extra).forEach(key => { info[key] = extra[key]; });
          window.webkit.messageHandlers[bridgeName].postMessage(info);
        } catch (_) {}
      };

      const attach = () => {
        document.querySelectorAll("video").forEach((video, index) => {
          video.controls = true;
          if (video.dataset.floatwebAirPlayTestButton === "1") return;
          video.dataset.floatwebAirPlayTestButton = "1";

          const button = document.createElement("button");
          button.type = "button";
          button.textContent = "Chọn AirPlay cho video";
          button.setAttribute("aria-label", "Chọn AirPlay cho video kiểm tra");
          button.style.cssText = "display:block;width:100%;min-height:44px;margin:10px 0 18px;padding:10px 14px;border:1px solid #7186a8;border-radius:12px;background:#2459a6;color:#fff;font:600 15px -apple-system,BlinkMacSystemFont,sans-serif;touch-action:manipulation;";
          button.addEventListener("click", event => {
            event.preventDefault();
            event.stopPropagation();
            const trusted = !!event.isTrusted;
            const activation = navigator.userActivation ? !!navigator.userActivation.isActive : "unavailable";
            report("diagnostics.test.picker_tapped", video, {
              trustedGesture: trusted,
              userActivation: activation,
              testStatus: "video_index_" + String(index + 1)
            });
            if (typeof video.webkitShowPlaybackTargetPicker !== "function") {
              report("diagnostics.test.picker_unavailable", video, { testStatus: "api_missing" });
              return;
            }
            try {
              // The picker call stays synchronous inside this real button tap.
              video.webkitShowPlaybackTargetPicker();
              report("diagnostics.test.picker_invoked", video, {
                trustedGesture: trusted,
                userActivation: activation
              });
            } catch (error) {
              report("diagnostics.test.picker_error", video, {
                trustedGesture: trusted,
                userActivation: activation,
                testStatus: error && error.name ? error.name : "unknown_error"
              });
            }
          }, true);

          video.insertAdjacentElement("afterend", button);
          report("diagnostics.test.video_ready", video, { testStatus: "test_button_added" });
        });
      };

      attach();
      const observer = new MutationObserver(() => attach());
      observer.observe(document, { childList: true, subtree: true });
      document.addEventListener("DOMContentLoaded", attach, { once: true });
    })();
    """#

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        BrowserFontManager.apply(to: view)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "Thử AirPlay"
        view.backgroundColor = .systemBackground
        configureInterface()
        load(mode: .directMP4)
    }

    private func configureInterface() {
        modeControl.translatesAutoresizingMaskIntoConstraints = false
        modeControl.selectedSegmentIndex = 0
        modeControl.addTarget(self, action: #selector(modeChanged), for: .valueChanged)

        instructionLabel.translatesAutoresizingMaskIntoConstraints = false
        instructionLabel.font = .systemFont(ofSize: 12, weight: .medium)
        instructionLabel.textColor = .secondaryLabel
        instructionLabel.numberOfLines = 0
        instructionLabel.text = TestMode.directMP4.instruction

        webContainer.translatesAutoresizingMaskIntoConstraints = false
        webContainer.backgroundColor = .secondarySystemBackground
        webContainer.layer.cornerRadius = 12
        webContainer.clipsToBounds = true

        view.addSubview(modeControl)
        view.addSubview(instructionLabel)
        view.addSubview(webContainer)

        NSLayoutConstraint.activate([
            modeControl.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 10),
            modeControl.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 12),
            modeControl.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -12),

            instructionLabel.topAnchor.constraint(equalTo: modeControl.bottomAnchor, constant: 10),
            instructionLabel.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 14),
            instructionLabel.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -14),

            webContainer.topAnchor.constraint(equalTo: instructionLabel.bottomAnchor, constant: 10),
            webContainer.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 10),
            webContainer.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -10),
            webContainer.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -10)
        ])
    }

    @objc private func modeChanged() {
        let selected = TestMode(rawValue: modeControl.selectedSegmentIndex) ?? .directMP4
        load(mode: selected)
    }

    private func load(mode: TestMode) {
        self.mode = mode
        instructionLabel.text = mode.instruction

        webView?.navigationDelegate = nil
        webView?.stopLoading()
        webView?.removeFromSuperview()

        let contentController = WKUserContentController()
        contentController.add(AirPlayDiagnostics.shared, name: AirPlayDiagnostics.messageName)
        contentController.addUserScript(WKUserScript(
            source: AirPlayDiagnostics.mediaProbeScript,
            injectionTime: .atDocumentStart,
            forMainFrameOnly: false
        ))
        contentController.addUserScript(WKUserScript(
            source: Self.testPickerScript,
            injectionTime: .atDocumentEnd,
            forMainFrameOnly: false
        ))

        let configuration = WKWebViewConfiguration()
        configuration.userContentController = contentController
        configuration.allowsAirPlayForMediaPlayback = true
        configuration.allowsInlineMediaPlayback = true

        let browser = WKWebView(frame: .zero, configuration: configuration)
        browser.translatesAutoresizingMaskIntoConstraints = false
        browser.backgroundColor = .systemBackground
        browser.isOpaque = false
        browser.navigationDelegate = self
        webContainer.addSubview(browser)
        NSLayoutConstraint.activate([
            browser.topAnchor.constraint(equalTo: webContainer.topAnchor),
            browser.leadingAnchor.constraint(equalTo: webContainer.leadingAnchor),
            browser.trailingAnchor.constraint(equalTo: webContainer.trailingAnchor),
            browser.bottomAnchor.constraint(equalTo: webContainer.bottomAnchor)
        ])
        webView = browser

        AirPlayDiagnostics.shared.record(
            event: "diagnostics.test.opened",
            fields: ["testMode": mode.logValue]
        )

        switch mode {
        case .directMP4:
            browser.loadHTMLString(
                Self.directMP4HTML,
                baseURL: URL(string: "https://interactive-examples.mdn.mozilla.net/")
            )
        case .mediaSource:
            guard let url = URL(string: "https://r-w-c.github.io/mse-demo/") else {
                AirPlayDiagnostics.shared.record(event: "diagnostics.test.invalid_mse_url")
                return
            }
            browser.load(URLRequest(url: url))
        }
    }

    deinit {
        webView?.navigationDelegate = nil
        webView?.stopLoading()
    }
}

extension AirPlayDiagnosticsTestViewController: WKNavigationDelegate {
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        AirPlayDiagnostics.shared.record(
            event: "diagnostics.test.page_loaded",
            fields: ["testMode": mode.logValue]
        )
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        let nsError = error as NSError
        AirPlayDiagnostics.shared.record(
            event: "diagnostics.test.page_load_failed",
            fields: [
                "testMode": mode.logValue,
                "errorDomain": nsError.domain,
                "errorCode": String(nsError.code)
            ]
        )
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        let nsError = error as NSError
        AirPlayDiagnostics.shared.record(
            event: "diagnostics.test.page_load_failed",
            fields: [
                "testMode": mode.logValue,
                "errorDomain": nsError.domain,
                "errorCode": String(nsError.code)
            ]
        )
    }
}
