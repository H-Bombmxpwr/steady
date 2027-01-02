import SwiftUI
import WebKit

/// Which video plays: one at a time, and only while more than half of it is on
/// screen.
@MainActor @Observable
final class DiscoverPlayback {
    /// Off with Reduce Motion and in Low Power Mode. A tap still plays.
    var startsAlone = true
    /// A sheet is in front.
    var isCovered = false
    /// Another page is in front.
    var isAway = false
    private var visible: [String] = []
    private var tapped: String?
    /// Plays with sound whatever the setting: tapping Play asks for it.
    private var loud: String?

    var active: String? {
        guard !isCovered, !isAway else { return nil }
        if let tapped, visible.contains(tapped) { return tapped }
        return startsAlone ? visible.first : nil
    }

    func isLoud(_ id: String) -> Bool { loud == id }
    func hush() { loud = nil }

    func show(_ id: String, _ isVisible: Bool) {
        if isVisible {
            if !visible.contains(id) { visible.append(id) }
        } else {
            visible.removeAll { $0 == id }
            if tapped == id { tapped = nil }
            if loud == id { loud = nil }
        }
    }

    func play(_ id: String) { tapped = id; loud = id }
}

/// Whether videos that start by themselves have sound. On the Discover screen,
/// where it's heard.
struct DiscoverSoundButton: View {
    static let key = "discover.sound"
    let playback: DiscoverPlayback
    @AppStorage(key) private var isOn = true

    var body: some View {
        Button {
            Haptics.selection()
            isOn.toggle()
            playback.hush()
        } label: {
            Image(systemName: isOn ? "speaker.wave.2.fill" : "speaker.slash.fill")
        }
        .accessibilityLabel("Video sound")
        .accessibilityValue(isOn ? "On" : "Off")
        .accessibilityIdentifier("discover.sound")
    }
}

/// YouTube's own embedded player, as its rules ask (checked 2027-01-01):
/// - it's loaded from a page whose base address is the app's bundle ID, which
///   is how an app says who it is;
/// - at least 200 by 200 points;
/// - nothing is ever drawn on top of it, and no gesture of ours sits on it.
///   Everything about the video goes beside it.
struct YouTubePlayer: UIViewRepresentable {
    static let smallest: CGFloat = 200
    let videoID: String
    let muted: Bool

    static func isValid(_ id: String?) -> Bool { id?.range(of: "^[A-Za-z0-9_-]{6,20}$", options: .regularExpression) != nil }

    static var page: URL {
        URL(string: "https://\((Bundle.main.bundleIdentifier ?? "com.hunter.seventyfivehard").lowercased())")!
    }

    static func html(_ id: String, muted: Bool) -> String {
        """
        <!DOCTYPE html><html><head><meta name="viewport" content="width=device-width, initial-scale=1, user-scalable=no">
        <meta name="referrer" content="strict-origin-when-cross-origin">
        <style>html,body{margin:0;height:100%;background:#000;overflow:hidden}iframe{width:100%;height:100%;border:0;display:block}</style></head>
        <body><iframe src="https://www.youtube-nocookie.com/embed/\(id)?playsinline=1&autoplay=1&mute=\(muted ? 1 : 0)&rel=0&enablejsapi=1&origin=\(page.absoluteString)" \
        allow="autoplay; encrypted-media; picture-in-picture; fullscreen" allowfullscreen></iframe>
        <script>let asking; function sound(muted) { clearInterval(asking); let left = 8; const ask = () => {
        document.querySelector('iframe').contentWindow.postMessage(JSON.stringify({event: 'command', func: muted ? 'mute' : 'unMute', args: ''}), 'https://www.youtube-nocookie.com');
        if (--left <= 0) clearInterval(asking) }; ask(); asking = setInterval(ask, 400) }</script></body></html>
        """
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        // Nothing it stores outlives it.
        config.websiteDataStore = .nonPersistent()
        let view = WKWebView(frame: .zero, configuration: config)
        view.scrollView.isScrollEnabled = false
        view.isOpaque = false
        view.backgroundColor = .black
        view.navigationDelegate = context.coordinator
        view.uiDelegate = context.coordinator
        view.accessibilityLabel = "YouTube player"
        load(view, context)
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) { load(view, context) }

    private func load(_ view: WKWebView, _ context: Context) {
        guard Self.isValid(videoID) else { return }
        let was = context.coordinator
        if was.shown == videoID {
            guard was.muted != muted else { return }
            was.muted = muted
            // Asked of the player, so the video carries on where it is. Asked
            // a few times, in case it's still loading.
            view.evaluateJavaScript("sound(\(muted))")
            return
        }
        was.shown = videoID
        was.muted = muted
        view.loadHTMLString(Self.html(videoID, muted: muted), baseURL: Self.page)
    }

    /// Off screen: stopped and let go, not left playing.
    static func dismantleUIView(_ view: WKWebView, coordinator: Coordinator) {
        view.stopLoading()
        view.loadHTMLString("", baseURL: nil)
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
        var shown: String?
        var muted = false

        /// The player's own links ("Watch on YouTube") open outside.
        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
            guard action.navigationType == .linkActivated, let url = action.request.url else { return .allow }
            await UIApplication.shared.open(url)
            return .cancel
        }

        func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for action: WKNavigationAction,
                     windowFeatures: WKWindowFeatures) -> WKWebView? {
            if let url = action.request.url { UIApplication.shared.open(url) }
            return nil
        }
    }
}
