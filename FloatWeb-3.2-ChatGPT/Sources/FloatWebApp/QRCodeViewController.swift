import UIKit
import CoreImage

final class QRCodeViewController: UIViewController {
    private let url: URL
    private let imageView = UIImageView()

    init(url: URL) {
        self.url = url
        super.init(nibName: nil, bundle: nil)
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
        title = "Mã QR trang web"
        view.backgroundColor = .systemBackground

        let titleLabel = UILabel()
        titleLabel.text = url.host ?? url.absoluteString
        titleLabel.font = .preferredFont(forTextStyle: .headline)
        titleLabel.textAlignment = .center
        titleLabel.numberOfLines = 2

        imageView.contentMode = .scaleAspectFit
        imageView.image = makeQRCode(from: url.absoluteString)
        imageView.accessibilityLabel = "Mã QR dẫn đến \(url.host ?? "website")"

        let share = UIButton(type: .system)
        share.setTitle("Chia sẻ liên kết", for: .normal)
        share.titleLabel?.font = .preferredFont(forTextStyle: .headline)
        share.addTarget(self, action: #selector(shareLink), for: .touchUpInside)

        let close = UIButton(type: .system)
        close.setTitle("Đóng", for: .normal)
        close.addTarget(self, action: #selector(closeView), for: .touchUpInside)

        let stack = UIStackView(arrangedSubviews: [titleLabel, imageView, share, close])
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.axis = .vertical
        stack.alignment = .fill
        stack.spacing = 18
        view.addSubview(stack)

        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 24),
            stack.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -24),
            stack.centerYAnchor.constraint(equalTo: view.safeAreaLayoutGuide.centerYAnchor),
            imageView.heightAnchor.constraint(equalTo: stack.widthAnchor, multiplier: 0.82)
        ])
    }

    private func makeQRCode(from string: String) -> UIImage? {
        guard let data = string.data(using: .utf8),
              let filter = CIFilter(name: "CIQRCodeGenerator") else { return nil }
        filter.setValue(data, forKey: "inputMessage")
        filter.setValue("M", forKey: "inputCorrectionLevel")
        guard let output = filter.outputImage else { return nil }
        let scaled = output.transformed(by: CGAffineTransform(scaleX: 9, y: 9))
        return UIImage(ciImage: scaled)
    }

    @objc private func shareLink() {
        let sheet = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        sheet.popoverPresentationController?.sourceView = view
        sheet.popoverPresentationController?.sourceRect = CGRect(x: view.bounds.midX, y: view.bounds.maxY - 80, width: 1, height: 1)
        present(sheet, animated: true)
    }

    @objc private func closeView() {
        dismiss(animated: true)
    }
}
