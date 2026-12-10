import UIKit
import UniformTypeIdentifiers

/// Saves what was shared to the App Group inbox and closes. TalkToMe imports
/// it the next time it opens.
final class ShareViewController: UIViewController {
    private let label = UILabel()
    private let spinner = UIActivityIndicatorView(style: .medium)
    private var started = false

    override func viewDidLoad() {
        super.viewDidLoad()
        let card = UIView()
        card.backgroundColor = .secondarySystemBackground
        card.layer.cornerRadius = 14
        card.translatesAutoresizingMaskIntoConstraints = false
        label.text = "Saving to TalkToMe…"
        label.font = .preferredFont(forTextStyle: .headline)
        label.numberOfLines = 0
        label.textAlignment = .center
        let stack = UIStackView(arrangedSubviews: [spinner, label])
        stack.axis = .vertical
        stack.spacing = 10
        stack.alignment = .center
        stack.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(stack)
        view.addSubview(card)
        NSLayoutConstraint.activate([
            card.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            card.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            card.widthAnchor.constraint(equalToConstant: 260),
            stack.topAnchor.constraint(equalTo: card.topAnchor, constant: 22),
            stack.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -22),
            stack.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -16),
        ])
        spinner.startAnimating()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard !started else { return }
        started = true
        Task { await save() }
    }

    private func save() async {
        let input = await collect()
        let message: String
        var ok = false
        if let item = ShareClassifier.classify(input) {
            if let inbox = Inbox.shared() {
                do {
                    try inbox.write(item)
                    ok = true
                    message = switch item.kind {
                    case .selection: "Saved to TalkToMe"
                    case .article: "Article saved to TalkToMe"
                    case .link: "Link saved. TalkToMe will fetch it when you open it."
                    }
                } catch {
                    message = "Couldn’t save: \(error.localizedDescription)"
                }
            } else {
                message = "Couldn’t save: TalkToMe’s shared storage isn’t available."
            }
        } else {
            message = "Nothing to read here. Select some text or share a web page."
        }
        spinner.stopAnimating()
        label.text = message
        try? await Task.sleep(for: .milliseconds(ok ? 900 : 2200))
        extensionContext?.completeRequest(returningItems: nil)
    }

    private func collect() async -> ShareClassifier.Input {
        var input = ShareClassifier.Input()
        let items = extensionContext?.inputItems as? [NSExtensionItem] ?? []
        for item in items {
            if input.text == nil, let s = item.attributedContentText?.string, !s.isEmpty { input.text = s }
            for provider in item.attachments ?? [] {
                if provider.hasItemConformingToTypeIdentifier(UTType.propertyList.identifier),
                   let dict = try? await provider.loadItem(forTypeIdentifier: UTType.propertyList.identifier) as? NSDictionary,
                   let page = dict[NSExtensionJavaScriptPreprocessingResultsKey] as? [String: Any] {
                    input.pageTitle = page["title"] as? String
                    input.pageURL = (page["url"] as? String).flatMap(URL.init(string:))
                    input.pageSelection = page["selection"] as? String
                    input.pageArticle = page["article"] as? String
                } else if provider.hasItemConformingToTypeIdentifier(UTType.url.identifier),
                          let url = try? await provider.loadItem(forTypeIdentifier: UTType.url.identifier) as? URL,
                          !url.isFileURL {
                    input.url = input.url ?? url
                } else if provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier),
                          let text = try? await provider.loadItem(forTypeIdentifier: UTType.plainText.identifier) as? String {
                    // A share of plain text replaces the item's preview text.
                    input.text = text
                }
            }
        }
        return input
    }
}
