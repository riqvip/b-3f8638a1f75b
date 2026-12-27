import UIKit
import UniformTypeIdentifiers

/// Resonance in the share menu: hands the shared link to the app and closes. It shows something only
/// when that didn't work.
@objc(ShareViewController)
final class ShareViewController: UIViewController {
    /// The app the menu was opened in went to the back: Resonance is open.
    private var left = false

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        NotificationCenter.default.addObserver(self, selector: #selector(hostLeft), name: .NSExtensionHostWillResignActive, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(hostLeft), name: .NSExtensionHostDidEnterBackground, object: nil)
    }

    @objc private func hostLeft() { left = true }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        Task {
            guard let link = await sharedLink(), let address = AppLink.opening(link) else {
                return fail("There's no link in this", detail: kinds.isEmpty ? "Nothing was shared." : "Shared: \(kinds)")
            }
            guard await open(address) else { return fail("Resonance couldn't be opened from here", detail: link.absoluteString) }
            extensionContext?.completeRequest(returningItems: nil)
        }
    }

    private var items: [NSExtensionItem] { (extensionContext?.inputItems ?? []).compactMap { $0 as? NSExtensionItem } }
    private var providers: [NSItemProvider] { items.flatMap { $0.attachments ?? [] } }
    private var kinds: String { providers.flatMap(\.registeredTypeIdentifiers).joined(separator: ", ") }

    private func fail(_ title: String, detail: String) {
        let alert = UIAlertController(title: title, message: detail, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default) { [weak self] _ in
            self?.extensionContext?.completeRequest(returningItems: nil)
        })
        present(alert, animated: true)
    }

    // MARK: The link

    /// A link itself, or the one in a text: apps share either, some both, and each in its own way.
    private func sharedLink() async -> URL? {
        for provider in providers where provider.canLoadObject(ofClass: URL.self) {
            let url: URL? = await withCheckedContinuation { done in
                _ = provider.loadObject(ofClass: URL.self) { url, _ in done.resume(returning: url) }
            }
            if let url, AppLink.opening(url) != nil { return url }
        }
        for provider in providers where provider.canLoadObject(ofClass: String.self) {
            let text: String? = await withCheckedContinuation { done in
                _ = provider.loadObject(ofClass: String.self) { text, _ in done.resume(returning: text) }
            }
            if let text, let url = AppLink.first(in: text) { return url }
        }
        for provider in providers {
            for kind in provider.registeredTypeIdentifiers {
                let text: String? = await withCheckedContinuation { done in
                    provider.loadItem(forTypeIdentifier: kind, options: nil) { item, _ in
                        let text: String? = switch item {
                        case let url as URL: url.absoluteString
                        case let text as String: text
                        case let text as NSAttributedString: text.string
                        case let data as Data where data.count < 100_000: String(data: data, encoding: .utf8)
                        default: nil
                        }
                        done.resume(returning: text)
                    }
                }
                if let text, let url = AppLink.first(in: text) { return url }
            }
        }
        return items.lazy.compactMap(\.attributedContentText?.string).compactMap(AppLink.first(in:)).first
    }

    // MARK: Opening the app

    /// Apple promises `extensionContext.open` to widgets only. Where nothing happens, the application at
    /// the end of the responder chain can still open the address; its method is hidden from extensions,
    /// so it is called by name (the app is installed by its owner, not from the App Store).
    private func open(_ address: URL) async -> Bool {
        extensionContext?.open(address, completionHandler: nil)
        if await hasLeft() { return true }
        typealias Open = @convention(c) (AnyObject, Selector, NSURL, NSDictionary, AnyObject?) -> Void
        let selector = NSSelectorFromString("openURL:options:completionHandler:")
        var responder: UIResponder? = self
        while let current = responder {
            if current is UIApplication, current.responds(to: selector), let method = current.method(for: selector) {
                unsafeBitCast(method, to: Open.self)(current, selector, address as NSURL, NSDictionary(), nil)
                return await hasLeft()
            }
            responder = current.next
        }
        return false
    }

    /// Whether the app came to the front within a second.
    private func hasLeft() async -> Bool {
        for _ in 0..<10 where !left { try? await Task.sleep(for: .milliseconds(100)) }
        return left
    }
}
