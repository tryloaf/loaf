import AppKit
import WebKit

/// The manual AppKit Passwords picker, reached through a temporary native text client.
/// This provides no vault-query or passkey capability. macOS owns account selection and authentication.
@MainActor final class SystemPasswordPicker {
    private static let command = NSSelectorFromString("_handleInsertFromPasswordsCommand:")
    static var available: Bool {
        NativeControlHooks.matches(NSTextView.self, command, arguments: ["@", ":", "@"])
    }
    private weak var tab: BrowserTab?
    private let offer: PasswordFillOffer
    private let proxy = PickerTextView()
    private let dispatch: (NSTextView, NSMenuItem) -> Void
    private var timer: Timer?
    private var started = Date()
    private var finished = false
    private var received = false
    deinit { timer?.invalidate() }

    static func present(tab: BrowserTab, offer: PasswordFillOffer,
        dispatch: @escaping (NSTextView, NSMenuItem) -> Void = { view, item in
            view.perform(item.action!, with: item)
        }) {
        guard available, tab.store?.preferences.systemPasswordPicker == true,
            tab.store?.preferences.autofillPasswords != false, tab.store?.passwordFillOffer?.id == offer.id,
            ["password", "username"].contains(offer.systemField ?? ""), offer.targetID != nil,
            NSApp.isActive, let window = tab.existingWebView?.window, window.isKeyWindow,
            PasswordVault.canFill(tab: tab, origin: offer.origin, navigationID: offer.navigationID)
        else { return }
        tab.systemPasswordPicker?.cancel()
        let picker = Self(tab: tab, offer: offer, dispatch: dispatch)
        tab.systemPasswordPicker = picker
        picker.start()
    }
    private init(tab: BrowserTab, offer: PasswordFillOffer, dispatch: @escaping (NSTextView, NSMenuItem) -> Void) {
        self.tab = tab
        self.offer = offer
        self.dispatch = dispatch
    }
    private var valid: Bool {
        guard !finished, let tab, tab.store?.preferences.systemPasswordPicker == true,
            tab.store?.preferences.autofillPasswords != false, Date().timeIntervalSince(started) < 120
        else { return false }
        return PasswordVault.canFill(tab: tab, origin: offer.origin, navigationID: offer.navigationID)
    }
    private func start() {
        guard valid, let tab, let web = tab.existingWebView, offer.targetID != nil,
            let anchor = offer.anchor
        else { cancel(); return }
        // Keep this synchronous: AppKit may use the current mouse/keyboard event.
        // The browser-owned offer already identifies the page; revalidate the DOM atomically on return.
        guard let window = web.window, window.isKeyWindow, NSApp.isActive else { cancel(); return }
        // No password is placed in this view's text storage, undo manager, or pasteboard.
        proxy.frame = anchor.rect(in: web, webView: web).intersection(web.bounds)
        guard !proxy.frame.isEmpty else { cancel(); return }
        proxy.drawsBackground = false
        proxy.isRichText = false
        proxy.contentType = offer.systemField == "password" ? .password : .username
        proxy.isAutomaticTextCompletionEnabled = false
        proxy.isAutomaticSpellingCorrectionEnabled = false
        proxy.isContinuousSpellCheckingEnabled = false
        proxy.allowsUndo = false
        proxy.insertionPointColor = .clear
        proxy.setAccessibilityLabel("system password selection for " + (URL(string: offer.origin)?.host ?? "this page"))
        proxy.receive = { [weak self] value in self?.receive(value) }
        proxy.abort = { [weak self] in self?.cancel() }
        web.addSubview(proxy)
        guard window.makeFirstResponder(proxy) else { cancel(); return }
        tab.store?.passwordFillOffer = nil
        let item = NSMenuItem(title: "Passwords…", action: Self.command, keyEquivalent: "")
        dispatch(proxy, item)
        guard !finished else { return }
        let timer = Timer(timeInterval: 0.2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                if !self.valid || self.proxy.window == nil {
                    self.cancel()
                } else if let window = self.proxy.window, NSApp.isActive, window.isKeyWindow,
                    window.firstResponder !== self.proxy {
                    self.cancel()
                }
            }
        }
        self.timer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func receive(_ value: String) {
        guard !received else { return }
        guard valid, !value.isEmpty, value.utf8.count <= 16_384, let tab, let web = tab.existingWebView,
            let target = offer.targetID, NSApp.isActive, web.window?.isKeyWindow == true
        else { cancel(); return }
        received = true
        // Validation and insertion are one JS operation against the original element binding.
        // Never fall back to whichever form happens to be focused when the system returns.
        web.callAsyncJavaScript(Self.fillScript,
            arguments: ["origin": offer.origin, "targetID": target, "kind": offer.systemField ?? "", "value": value],
            in: nil, in: PageScripts.passwordWorld) { [weak self] _ in self?.cancel() }
    }
    func cancel() {
        guard !finished else { return }
        finished = true
        timer?.invalidate()
        timer = nil
        proxy.receive = nil
        proxy.abort = nil
        if let web = tab?.existingWebView, let window = proxy.window, window.firstResponder === proxy {
            window.makeFirstResponder(web)
        }
        proxy.string = ""
        proxy.removeFromSuperview()
        if tab?.systemPasswordPicker === self { tab?.systemPasswordPicker = nil }
    }
    private static let targetScript = #"""
        const forms = globalThis.__loafCredentials;
        const bound = forms?.bound(targetID);
        const field = bound?.[kind === 'password' ? 'password' : 'user'];
        const valid = location.origin === origin && ['password','username'].includes(kind) && !!field
            && forms.active() === field && !!forms.anchor(targetID, bound);
        """#
    static let validateScript = targetScript + "\nreturn valid;"
    static let fillScript = targetScript + #"""

        if (!valid) return false;
        forms.discard(targetID);
        Object.getOwnPropertyDescriptor(HTMLInputElement.prototype,'value').set.call(field, value);
        if ('autofilled' in field) field.autofilled = true;
        for (const type of ['input','change']) field.dispatchEvent(new Event(type,{bubbles:true,composed:true}));
        return true;
        """#

    private final class PickerTextView: NSTextView {
        var receive: ((String) -> Void)?
        var abort: (() -> Void)?
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func insertText(_ insertString: Any, replacementRange: NSRange) {
            let value = (insertString as? NSAttributedString)?.string ?? (insertString as? String)
            if let value { receive?(value) } else { abort?() }
        }
        override func keyDown(with event: NSEvent) {
            let web = superview as? WKWebView
            abort?()
            if event.keyCode != 53 { web?.keyDown(with: event) }
        }
        override func cancelOperation(_ sender: Any?) { abort?() }
    }
}
