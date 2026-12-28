import SwiftUI
import UniformTypeIdentifiers

/// Share a reel, a post or a page to Steady, and it's read as a recipe right
/// there. What was shared is written down before anything else happens, so
/// closing the sheet halfway never loses it.
final class ShareViewController: UIViewController {
    override func viewDidLoad() {
        super.viewDidLoad()
        // SwiftUI's own way of asking for dark mode only reaches a window it
        // owns, and this sheet belongs to the other app.
        switch ThemeStore.shared.mode {
        case .dark: overrideUserInterfaceStyle = .dark
        case .light: overrideUserInterfaceStyle = .light
        case .system: break
        }
        let host = UIHostingController(rootView: ShareRootView(load: { [weak self] in await self?.shared() ?? "" },
                                                               close: { [weak self] in self?.extensionContext?.completeRequest(returningItems: nil) })
            .themedRoot())
        addChild(host)
        host.view.frame = view.bounds
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(host.view)
        host.didMove(toParent: self)
    }

    /// The link and any words that came with it.
    private func shared() async -> String {
        var link: String?, words: [String] = []
        for item in extensionContext?.inputItems.compactMap({ $0 as? NSExtensionItem }) ?? [] {
            for provider in item.attachments ?? [] {
                if provider.hasItemConformingToTypeIdentifier(UTType.url.identifier) {
                    let found = try? await provider.loadItem(forTypeIdentifier: UTType.url.identifier)
                    if let url = found as? URL ?? (found as? Data).flatMap({ URL(dataRepresentation: $0, relativeTo: nil) }), url.scheme?.hasPrefix("http") == true {
                        link = link ?? url.absoluteString
                    }
                } else if provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier) {
                    let found = try? await provider.loadItem(forTypeIdentifier: UTType.plainText.identifier)
                    if let text = found as? String ?? (found as? Data).map({ String(decoding: $0, as: UTF8.self) }) { words.append(text) }
                }
            }
            if words.isEmpty, let text = item.attributedContentText?.string, !text.isBlank { words.append(text) }
        }
        if let link, !words.contains(where: { $0.contains(link) }) { words.append(link) }
        return words.joined(separator: "\n")
    }
}

private struct ShareRootView: View {
    let load: () async -> String
    let close: () -> Void

    private enum Stage { case opening, reading(RecipeInbox.Item, isNew: Bool), kept, failed(String) }
    @State private var stage = Stage.opening

    var body: some View {
        switch stage {
        case .opening:
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity).background(Theme.background.ignoresSafeArea()).task { await open() }
        case .reading(let item, let isNew):
            RecipeIntakeView(start: .shared(item.input), importer: RecipeImporter(restrictions: SharedSettings.restrictions),
                             system: SharedSettings.units,
                             books: SharedSettings.books,
                             saveTitle: "Save",
                             onLater: { stage = .kept },
                             onSave: { draft in
                                 var done = item
                                 done.finished = draft
                                 try RecipeInbox.shared.save(done)
                                 close()
                             },
                             onCancel: {
                                 if isNew { RecipeInbox.shared.remove(item.id) }
                                 close()
                             })
        case .kept:
            message("checkmark.circle.fill", "Saved for later", "It's under To review in Saved meals & recipes.")
                .task {
                    try? await Task.sleep(for: .seconds(1.4))
                    close()
                }
        case .failed(let why):
            message("exclamationmark.triangle.fill", "Couldn't use that", why)
        }
    }

    private func message(_ icon: String, _ title: String, _ detail: String) -> some View {
        VStack(spacing: 14) {
            Image(systemName: icon).font(.system(size: 44)).foregroundStyle(Theme.accent)
            Text(title).font(.title3.bold())
            Text(detail).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
            Button("Close", action: close).buttonStyle(.bordered)
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.background.ignoresSafeArea())
    }

    private func open() async {
        let input = await load()
        guard !input.isBlank else {
            stage = .failed("There was no link or text in what was shared. Copy the recipe's text and use Import recipe in Steady.")
            return
        }
        let inbox = RecipeInbox.shared
        let isNew = inbox.item(RecipeInbox.id(for: input)) == nil
        do {
            let item = try inbox.receive(input)
            stage = SharedSettings.shareStyle == .later ? .kept : .reading(item, isNew: isNew)
        } catch {
            stage = .failed("Steady couldn't save it: \(error.localizedDescription)")
        }
    }
}
