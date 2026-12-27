import AppKit
import DiscountReminderCore
import Foundation
import SwiftUI
import WebKit

public struct StorePreviewSlot: Hashable, Sendable {
    public let isMenuBarPopover: Bool
    public let isFullscreen: Bool

    public init(isMenuBarPopover: Bool, isFullscreen: Bool) {
        self.isMenuBarPopover = isMenuBarPopover
        self.isFullscreen = isFullscreen
    }
}

/// Manages a single lazily-created persistent `WKWebView` for WishPal's live Store Page Preview.
/// Supports zero-reload reparenting between inline detail and fullscreen slots (and between the
/// menu bar popover and full window), debounced navigation, media muting, zoom, media suspension
/// when collapsed/hidden, and configurable idle unload to reclaim WebContent memory.
@MainActor
public final class StorePagePreviewController: NSObject, ObservableObject, WKNavigationDelegate, WKUIDelegate {
    private static let userAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 14_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15"
    private static let debounceNanoseconds: UInt64 = 250_000_000

    @Published public var isLoading: Bool = false
    @Published public var statusText: String = ""
    @Published public var canGoBack: Bool = false
    @Published public var canGoForward: Bool = false

    private var webView: WKWebView?
    private var slotContainers: [StorePreviewSlot: WeakNSViewBox] = [:]
    private var activeSlot: StorePreviewSlot?

    private var generation: Int = 0
    private var debounceTask: Task<Void, Never>?
    private var idleUnloadTask: Task<Void, Never>?

    // Current synchronized state
    private var featureEnabled: Bool = true
    private var isExpanded: Bool = false
    private var isFullscreen: Bool = false
    private var windowVisible: Bool = true
    private var windowActive: Bool = true
    private var targetIsMenuBarPopover: Bool = false
    private var desiredURLString: String?
    private var loadedURLString: String?
    private var pendingURLString: String?

    private var zoomPercent: Int = 100
    private var idleMinutes: Int = 2
    private var isMuted: Bool = true

    private var observers: [NSObjectProtocol] = []

    public override init() {
        super.init()
        installAppLifecycleObservers()
    }

    deinit {
        debounceTask?.cancel()
        idleUnloadTask?.cancel()
        for observer in observers {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    // MARK: - Host Slot Registration

    public func registerContainer(_ view: NSView, for slot: StorePreviewSlot) {
        slotContainers[slot] = WeakNSViewBox(view)
        if activeSlot == slot || (slot.isFullscreen == isFullscreen && slot.isMenuBarPopover == targetIsMenuBarPopover) {
            attachWebViewToActiveSlotIfPossible()
        }
    }

    public func unregisterContainer(_ view: NSView, for slot: StorePreviewSlot) {
        if slotContainers[slot]?.view === view {
            slotContainers.removeValue(forKey: slot)
        }
        if let webView, webView.superview === view {
            webView.removeFromSuperview()
        }
    }

    // MARK: - Options & State Sync

    public func updateOptions(zoomPercent: Int, idleMinutes: Int, muted: Bool) {
        let clampedZoom = min(150, max(50, zoomPercent))
        let clampedIdle = min(60, max(0, idleMinutes))
        let muteChanged = (self.isMuted != muted)

        self.zoomPercent = clampedZoom
        self.idleMinutes = clampedIdle
        self.isMuted = muted

        if let webView {
            webView.pageZoom = CGFloat(clampedZoom) / 100.0
            if muteChanged {
                applyMuteState(to: webView, muted: muted)
            }
        }

        if clampedIdle == 0 {
            idleUnloadTask?.cancel()
            idleUnloadTask = nil
        } else if webView != nil && (!(isExpanded || isFullscreen) || !windowVisible || !windowActive) {
            restartIdleUnloadTimer()
        }
    }

    public func syncState(
        featureEnabled: Bool,
        isExpanded: Bool,
        isFullscreen: Bool,
        windowVisible: Bool,
        windowActive: Bool,
        isMenuBarPopover: Bool,
        itemURL: String?
    ) {
        self.featureEnabled = featureEnabled
        self.isExpanded = isExpanded
        self.isFullscreen = isFullscreen
        self.windowVisible = windowVisible
        self.windowActive = windowActive
        self.targetIsMenuBarPopover = isMenuBarPopover
        self.desiredURLString = itemURL?.trimmingCharacters(in: .whitespacesAndNewlines)

        // 1. Feature disabled -> hard unload immediately
        if !featureEnabled {
            hardUnload(statusMessage: "")
            return
        }

        // 2. Collapsed or window hidden -> hide & suspend media, start idle unload timer
        if !(isExpanded || isFullscreen) || !windowVisible {
            cancelDebounce()
            pendingURLString = nil
            if let webView {
                webView.isHidden = true
                suspendMedia(in: webView, suspended: true)
                restartIdleUnloadTimer()
            }
            setStatus(loading: false, text: "")
            return
        }

        // 3. Reparent live WKWebView to the active container slot (zero reload)
        activeSlot = StorePreviewSlot(isMenuBarPopover: isMenuBarPopover, isFullscreen: isFullscreen)
        attachWebViewToActiveSlotIfPossible()

        // 4. Window unfocused -> arm idle unload timer; keep already-loaded page visible, don't start new loads
        if !windowActive {
            restartIdleUnloadTimer()
            if let webView,
               let loaded = loadedURLString,
               let desired = desiredURLString,
               loaded.caseInsensitiveCompare(desired) == .orderedSame {
                webView.isHidden = false
            }
            return
        }

        // 5. Active + visible + expanded/fullscreen
        cancelIdleUnloadTimer()

        guard let desired = desiredURLString,
              let parsedURL = validatedHTTPURL(from: desired) else {
            cancelDebounce()
            pendingURLString = nil
            webView?.isHidden = true
            setStatus(loading: false, text: "No store page URL for this item.")
            return
        }

        if let webView,
           let loaded = loadedURLString,
           loaded.caseInsensitiveCompare(parsedURL.absoluteString) == .orderedSame {
            suspendMedia(in: webView, suspended: false)
            webView.isHidden = false
            setStatus(loading: false, text: "")
            return
        }

        // Schedule debounced navigation so rapid sidebar clicks don't thrash WebKit
        if pendingURLString?.caseInsensitiveCompare(parsedURL.absoluteString) == .orderedSame,
           debounceTask != nil {
            return
        }

        pendingURLString = parsedURL.absoluteString
        setStatus(loading: true, text: "Loading store page…")
        scheduleDebouncedLoad(url: parsedURL)
    }

    // MARK: - Navigation Actions

    public func reload() {
        guard featureEnabled else { return }
        guard let desired = desiredURLString, let url = validatedHTTPURL(from: desired) else {
            setStatus(loading: false, text: "No store page URL for this item.")
            return
        }
        cancelDebounce()
        cancelIdleUnloadTimer()
        loadedURLString = nil
        pendingURLString = url.absoluteString
        setStatus(loading: true, text: "Loading store page…")
        loadImmediately(url: url, expectedGeneration: generation)
    }

    public func goBack() {
        webView?.goBack()
    }

    public func goForward() {
        webView?.goForward()
    }

    public func dispose() {
        hardUnload(statusMessage: "")
        slotContainers.removeAll()
    }

    // MARK: - Internal Loading & Lifecycle

    private func scheduleDebouncedLoad(url: URL) {
        cancelDebounce()
        let currentGen = generation
        debounceTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(nanoseconds: Self.debounceNanoseconds)
            } catch {
                return
            }
            guard !Task.isCancelled, let self, self.generation == currentGen else { return }
            guard self.featureEnabled,
                  (self.isExpanded || self.isFullscreen),
                  self.windowVisible,
                  self.windowActive else {
                return
            }
            self.loadImmediately(url: url, expectedGeneration: currentGen)
        }
    }

    private func loadImmediately(url: URL, expectedGeneration: Int) {
        guard generation == expectedGeneration else { return }
        let view = ensureWebView()
        attachWebViewToActiveSlotIfPossible()
        view.isHidden = false
        view.pageZoom = CGFloat(zoomPercent) / 100.0
        suspendMedia(in: view, suspended: false)
        loadedURLString = url.absoluteString
        pendingURLString = nil
        var req = URLRequest(url: url, timeoutInterval: 25)
        req.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        view.load(req)
    }

    private func ensureWebView() -> WKWebView {
        if let existing = webView {
            return existing
        }

        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        config.mediaTypesRequiringUserActionForPlayback = .all

        let muteScript = WKUserScript(
            source: Self.buildMuteBootstrapScript(muted: isMuted),
            injectionTime: .atDocumentStart,
            forMainFrameOnly: false
        )
        config.userContentController.addUserScript(muteScript)

        let view = WKWebView(frame: .zero, configuration: config)
        view.navigationDelegate = self
        view.uiDelegate = self
        view.customUserAgent = Self.userAgent
        view.allowsMagnification = true
        view.allowsBackForwardNavigationGestures = true
        view.isInspectable = false
        view.pageZoom = CGFloat(zoomPercent) / 100.0
        view.autoresizingMask = [.width, .height]
        self.webView = view
        return view
    }

    private func attachWebViewToActiveSlotIfPossible() {
        guard let webView else { return }
        let preferredSlot = activeSlot ?? StorePreviewSlot(isMenuBarPopover: targetIsMenuBarPopover, isFullscreen: isFullscreen)
        let targetContainer = slotContainers[preferredSlot]?.view
            ?? slotContainers[StorePreviewSlot(isMenuBarPopover: !preferredSlot.isMenuBarPopover, isFullscreen: preferredSlot.isFullscreen)]?.view
        guard let container = targetContainer else { return }

        if webView.superview !== container {
            webView.removeFromSuperview()
            webView.frame = container.bounds
            webView.autoresizingMask = [.width, .height]
            container.addSubview(webView)
        } else if webView.frame != container.bounds {
            webView.frame = container.bounds
        }
    }

    private func restartIdleUnloadTimer() {
        cancelIdleUnloadTimer()
        guard idleMinutes > 0, webView != nil else { return }
        let minutes = idleMinutes
        let currentGen = generation
        idleUnloadTask = Task { @MainActor [weak self] in
            let delayNs = UInt64(minutes) * 60 * 1_000_000_000
            do {
                try await Task.sleep(nanoseconds: delayNs)
            } catch {
                return
            }
            guard !Task.isCancelled, let self, self.generation == currentGen else { return }
            self.onIdleUnloadTick()
        }
    }

    private func onIdleUnloadTick() {
        guard idleMinutes > 0 else { return }
        // Keep alive if the user is actively viewing the expanded/fullscreen preview in the foreground
        if featureEnabled && (isExpanded || isFullscreen) && windowVisible && windowActive {
            return
        }
        let stillVisibleExpanded = featureEnabled && (isExpanded || isFullscreen) && windowVisible
        let message = stillVisibleExpanded
            ? "Paused to save memory — click WishPal or Reload to resume"
            : ""
        hardUnload(statusMessage: message)
    }

    public func hardUnload(statusMessage: String = "") {
        generation += 1
        cancelDebounce()
        cancelIdleUnloadTimer()
        loadedURLString = nil
        pendingURLString = nil

        if let view = webView {
            view.stopLoading()
            view.navigationDelegate = nil
            view.uiDelegate = nil
            view.configuration.userContentController.removeAllUserScripts()
            view.loadHTMLString("", baseURL: nil)
            view.removeFromSuperview()
        }
        webView = nil
        canGoBack = false
        canGoForward = false
        setStatus(loading: false, text: statusMessage)
    }

    private func cancelDebounce() {
        debounceTask?.cancel()
        debounceTask = nil
    }

    private func cancelIdleUnloadTimer() {
        idleUnloadTask?.cancel()
        idleUnloadTask = nil
    }

    private func setStatus(loading: Bool, text: String) {
        if isLoading != loading { isLoading = loading }
        if statusText != text { statusText = text }
    }

    private func validatedHTTPURL(from raw: String) -> URL? {
        var candidate = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !candidate.isEmpty else { return nil }
        let lower = candidate.lowercased()
        if !lower.hasPrefix("http://") && !lower.hasPrefix("https://") {
            candidate = "https://" + candidate
        }
        guard let url = URL(string: candidate),
              let scheme = url.scheme?.lowercased(),
              (scheme == "http" || scheme == "https"),
              url.host != nil else {
            return nil
        }
        return url
    }

    private func suspendMedia(in webView: WKWebView, suspended: Bool) {
        if #available(macOS 12.0, *) {
            webView.setAllMediaPlaybackSuspended(suspended, completionHandler: nil)
            if suspended {
                webView.pauseAllMediaPlayback(completionHandler: nil)
            }
        }
    }

    private func applyMuteState(to webView: WKWebView, muted: Bool) {
        let js = """
        (function() {
          window.__wishpalMuted = \(muted ? "true" : "false");
          document.querySelectorAll('audio, video').forEach(function(el) {
            try { el.muted = window.__wishpalMuted; } catch (e) {}
          });
        })();
        """
        webView.evaluateJavaScript(js, completionHandler: nil)
        if muted {
            if #available(macOS 12.0, *) {
                webView.pauseAllMediaPlayback(completionHandler: nil)
            }
        }
    }

    private static func buildMuteBootstrapScript(muted: Bool) -> String {
        """
        (function() {
          window.__wishpalMuted = \(muted ? "true" : "false");
          function applyMute(root) {
            if (!root || !root.querySelectorAll) return;
            var list = root.querySelectorAll('audio, video');
            for (var i = 0; i < list.length; i++) {
              try { list[i].muted = !!window.__wishpalMuted; } catch (e) {}
            }
          }
          document.addEventListener('play', function(ev) {
            if (window.__wishpalMuted && ev && ev.target && (ev.target.tagName === 'AUDIO' || ev.target.tagName === 'VIDEO')) {
              try { ev.target.muted = true; } catch (e) {}
            }
          }, true);
          var obs = new MutationObserver(function() {
            if (window.__wishpalMuted) applyMute(document);
          });
          if (document.documentElement) {
            obs.observe(document.documentElement, { childList: true, subtree: true });
          }
          document.addEventListener('DOMContentLoaded', function() { applyMute(document); });
        })();
        """
    }

    private func installAppLifecycleObservers() {
        let center = NotificationCenter.default
        let handleFocusChange: @Sendable (Notification) -> Void = { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                let appActive = NSApp?.isActive ?? false
                let anyVisible = NSApp?.windows.contains { $0.isVisible && !$0.isMiniaturized } ?? false
                self.syncState(
                    featureEnabled: self.featureEnabled,
                    isExpanded: self.isExpanded,
                    isFullscreen: self.isFullscreen,
                    windowVisible: anyVisible,
                    windowActive: appActive,
                    isMenuBarPopover: self.targetIsMenuBarPopover,
                    itemURL: self.desiredURLString
                )
            }
        }
        observers.append(center.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main, using: handleFocusChange))
        observers.append(center.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main, using: handleFocusChange))
        observers.append(center.addObserver(forName: NSWindow.didMiniaturizeNotification, object: nil, queue: .main, using: handleFocusChange))
        observers.append(center.addObserver(forName: NSWindow.didDeminiaturizeNotification, object: nil, queue: .main, using: handleFocusChange))
        observers.append(center.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.dispose()
            }
        })
    }

    // MARK: - WKNavigationDelegate

    public func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        guard webView === self.webView else { return }
        setStatus(loading: true, text: "Loading store page…")
    }

    public func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard webView === self.webView else { return }
        webView.pageZoom = CGFloat(zoomPercent) / 100.0
        applyMuteState(to: webView, muted: isMuted)
        canGoBack = webView.canGoBack
        canGoForward = webView.canGoForward
        setStatus(loading: false, text: "")
    }

    public func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        guard webView === self.webView else { return }
        let nsError = error as NSError
        if nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled {
            setStatus(loading: false, text: "")
            return
        }
        canGoBack = webView.canGoBack
        canGoForward = webView.canGoForward
        setStatus(loading: false, text: "Could not load page (\(error.localizedDescription)). Use Open in Browser instead.")
    }

    public func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        guard webView === self.webView else { return }
        let nsError = error as NSError
        if nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled {
            setStatus(loading: false, text: "")
            return
        }
        canGoBack = webView.canGoBack
        canGoForward = webView.canGoForward
        setStatus(loading: false, text: "Could not load page (\(error.localizedDescription)). Use Open in Browser instead.")
    }

    public func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        guard webView === self.webView else { return }
        hardUnload(statusMessage: "Preview process closed — click Reload to resume")
    }

    // MARK: - WKUIDelegate (Open target="_blank" popups in default browser)

    public func webView(
        _ webView: WKWebView,
        createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction,
        windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        if let url = navigationAction.request.url,
           let scheme = url.scheme?.lowercased(),
           (scheme == "http" || scheme == "https") {
            NSWorkspace.shared.open(url)
        }
        return nil
    }
}

private final class WeakNSViewBox {
    weak var view: NSView?
    init(_ view: NSView) { self.view = view }
}

/// Lightweight container NSView hosting the shared `StorePagePreviewController`'s `WKWebView`
/// without reloading when switching between inline detail and fullscreen slots.
public struct StorePreviewHostView: NSViewRepresentable {
    public let slot: StorePreviewSlot
    public let controller: StorePagePreviewController

    public init(slot: StorePreviewSlot, controller: StorePagePreviewController) {
        self.slot = slot
        self.controller = controller
    }

    public func makeNSView(context: Context) -> NSView {
        let container = NSView(frame: .zero)
        container.wantsLayer = true
        controller.registerContainer(container, for: slot)
        return container
    }

    public func updateNSView(_ nsView: NSView, context: Context) {
        controller.registerContainer(nsView, for: slot)
    }

    public static func dismantleNSView(_ nsView: NSView, coordinator: ()) {
        // Detach safely without destroying the shared WKWebView
        nsView.subviews.forEach { $0.removeFromSuperview() }
    }
}
