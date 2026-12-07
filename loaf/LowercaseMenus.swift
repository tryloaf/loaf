import AppKit
import Combine
import ObjectiveC.runtime
import WebKit

@MainActor enum LowercaseMenus {
    private static var installed = false
    private static var trackingObserver: NSObjectProtocol?
    private static var mutationObservers: [NSObjectProtocol] = []
    private static var normalizing = false
    private static var pendingMenus = Set<ObjectIdentifier>()
    private static var capitalizationEnabled: () -> Bool = { true }
    private static var originalTitleKey: UInt8 = 0
    private static var displayedTitleKey: UInt8 = 0

    static func configure(capitalizationEnabled: @escaping () -> Bool) {
        self.capitalizationEnabled = capitalizationEnabled
        if let menu = NSApp.mainMenu { normalize(menu) }
    }

    static func install() {
        guard !installed else { return }
        for (selector, replacement) in [
            (NSSelectorFromString("_agent_setHighlighted:"), #selector(NSMenuItem.loaf_setAgentHighlighted(_:))),
            (
                NSSelectorFromString("_agent_setHighlighted:fencedWithWindow:"),
                #selector(NSMenuItem.loaf_setAgentHighlighted(_:fencedWithWindow:))
            ),
        ] {
            if let original = class_getInstanceMethod(NSMenuItem.self, selector),
                let guarded = class_getInstanceMethod(NSMenuItem.self, replacement)
            {
                method_exchangeImplementations(original, guarded)
            }
        }
        installed = true
        SearchableContextMenus.install()
        SelectedValuePickerSizing.install()
        trackingObserver = NotificationCenter.default.addObserver(
            forName: NSMenu.didBeginTrackingNotification, object: nil, queue: .main
        ) { note in
            guard let menu = note.object as? NSMenu else { return }
            MainActor.assumeIsolated { LowercaseMenus.normalize(menu) }
        }

        for name in [NSMenu.didAddItemNotification, NSMenu.didChangeItemNotification] {
            mutationObservers.append(
                NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { note in
                    MainActor.assumeIsolated {
                        guard !normalizing, let menu = note.object as? NSMenu, isApplicationMenu(menu) else { return }
                        let identity = ObjectIdentifier(menu)
                        guard pendingMenus.insert(identity).inserted else { return }

                        DispatchQueue.main.async { [weak menu] in
                            pendingMenus.remove(identity)
                            guard let menu, isApplicationMenu(menu) else { return }
                            normalize(menu)
                        }
                    }
                })
        }
        if let menu = NSApp.mainMenu { normalize(menu) }
    }

    static func normalize(_ menu: NSMenu) {
        for item in menu.items where !item.isSeparatorItem { normalize(item) }
    }

    static func normalize(_ item: NSMenuItem) {
        let wasNormalizing = normalizing
        normalizing = true
        defer { normalizing = wasNormalizing }
        if item.action == #selector(NSWindow.makeKeyAndOrderFront(_:)) { return }
        if item.identifier?.rawValue == "loaf.page" || item.identifier?.rawValue == "loaf.profile" { return }
        if item.identifier?.rawValue == "loaf.profileWindow" {
            let prefix = "new window · "
            guard item.title.lowercased().hasPrefix(prefix) else { return }
            item.title =
                (capitalizationEnabled() ? "New Window · " : prefix)
                + item.title.dropFirst(prefix.count)
            return
        }
        if item.identifier?.rawValue == "loaf.applicationMenu" {
            if item.title != "loaf" { item.title = "loaf" }

            normalizeAttributedTitle(item, to: "loaf")
            if item.submenu?.title != "loaf" { item.submenu?.title = "loaf" }
            if let submenu = item.submenu { normalize(submenu) }
            return
        }
        let lastDisplayed = objc_getAssociatedObject(item, &displayedTitleKey) as? String
        let original =
            lastDisplayed == item.title
            ? (objc_getAssociatedObject(item, &originalTitleKey) as? String ?? item.title) : item.title
        objc_setAssociatedObject(item, &originalTitleKey, original, .OBJC_ASSOCIATION_COPY_NONATOMIC)
        let title =
            capitalizationEnabled()
            ? standardTitle(original)
            : item.menu.map(isApplicationMenu) == true ? original.lowercased(with: Locale.current) : original
        if item.title != title { item.title = title }
        objc_setAssociatedObject(item, &displayedTitleKey, title, .OBJC_ASSOCIATION_COPY_NONATOMIC)
        normalizeAttributedTitle(item, to: title)
        if let submenu = item.submenu {
            if submenu.title != title { submenu.title = title }
            normalize(submenu)
        }
    }

    private static func normalizeAttributedTitle(_ item: NSMenuItem, to title: String) {
        guard let attributed = item.attributedTitle, attributed.string != title else { return }
        let updated = NSMutableAttributedString(attributedString: attributed)
        updated.mutableString.setString(title)
        item.attributedTitle = updated
    }

    private static func isApplicationMenu(_ menu: NSMenu) -> Bool {
        var root = menu
        while let parent = root.supermenu { root = parent }
        return root === NSApp.mainMenu || menu === NSApp.windowsMenu
    }

    private static func standardTitle(_ title: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: #"“[^”]*”|\"[^\"]*\"|[\p{L}][\p{L}\p{N}'’]*"#) else {
            return title
        }
        let source = title as NSString
        var result = ""
        var offset = 0
        for match in regex.matches(in: title, range: NSRange(location: 0, length: source.length)) {
            result += source.substring(with: NSRange(location: offset, length: match.range.location - offset))
            let word = source.substring(with: match.range)

            result +=
                word.lowercased() == "loaf"
                ? "loaf"
                : word.contains(where: \.isUppercase) || word.hasPrefix("“") || word.hasPrefix("\"")
                    ? word : word.prefix(1).uppercased(with: Locale.current) + word.dropFirst()
            offset = NSMaxRange(match.range)
        }
        return result + source.substring(from: offset)
    }

    static func normalizeWebContext(_ menu: NSMenu) {
        guard !capitalizationEnabled() else { return }
        let verbs: Set<String> = [
            "open", "download", "copy", "look", "share", "save", "inspect", "enter", "exit",
            "play", "pause", "mute", "unmute", "show", "hide", "loop", "back", "forward", "reload", "stop",
            "print", "search", "add", "remove", "cut", "paste", "select", "translate", "view", "reading",
        ]
        for item in menu.items where !item.isSeparatorItem {
            if let submenu = item.submenu { normalizeWebContext(submenu) }
            let original = item.title
            guard let first = original.lowercased().split(whereSeparator: { !$0.isLetter }).first,
                verbs.contains(String(first))
            else { continue }
            let expression = try! NSRegularExpression(
                pattern: #"“[^”]*”|\"[^\"]*\"|\b(?:Google|Safari|AirPlay|JavaScript|WebKit|PDF|URL|HTML|macOS)\b"#)
            let string = original as NSString
            var title = ""
            var position = 0
            for match in expression.matches(in: original, range: NSRange(location: 0, length: string.length)) {
                title += string.substring(with: NSRange(location: position, length: match.range.location - position))
                    .lowercased(with: Locale.current)
                title += string.substring(with: match.range)
                position = NSMaxRange(match.range)
            }
            title += string.substring(from: position).lowercased(with: Locale.current)
            if title != original {
                item.title = title
                if let attributed = item.attributedTitle {
                    let updated = NSMutableAttributedString(attributedString: attributed)
                    updated.mutableString.setString(title)
                    item.attributedTitle = updated
                }
            }
        }
    }

}

extension NSMenuItem {
    @objc fileprivate func loaf_setAgentHighlighted(_ highlighted: Bool) {
        loaf_setAgentHighlighted(highlighted && isEnabled)
    }

    @objc fileprivate func loaf_setAgentHighlighted(_ highlighted: Bool, fencedWithWindow window: NSWindow?) {
        loaf_setAgentHighlighted(highlighted && isEnabled, fencedWithWindow: window)
    }
}

@MainActor final class LoafMainMenus: NSObject, NSMenuDelegate, NSMenuItemValidation {
    private enum Command: String {
        case about, updates, settings, defaultBrowser, newWindow, newTab, newPrivateWindow, closeTab, save, printPage
        case find, location, copyURL, wonderbarCommands, sidebar, sideChat, summarize, reload, reloadFromOrigin, reader,
            zoomIn,
            zoomOut, actualSize
        case back, forward, history, reopenTab, reopenWindow, bookmark, favorites
        case nextTab, previousTab, pin, duplicate, downloads, previousProfile, nextProfile, editProfile, addProfile
        case gameMode, powerSaver, extensions, tray
        case inspector, inlineInspector, detachedInspector, source, report, help
    }
    private struct BookmarkTarget {
        let profileID: UUID
        let bookmarkID: UUID
        let address: String
    }
    private let coordinator: WindowCoordinator
    private var observations = Set<AnyCancellable>()
    private var editingMenu: NSMenu?
    private var refreshPending = false
    private var mainMenu: NSMenu?
    private var applicationMenu: NSMenu?
    private var baseItems: [NSMenuItem] = []
    private var mainMenuObservation: NSKeyValueObservation?
    private var applicationMenuTitleObservation: NSKeyValueObservation?
    private var restoringMainMenu = false
    private let bookmarks = NSMenu(title: "Bookmarks")
    private let history = NSMenu(title: "history")
    private let profiles = NSMenu(title: "Profiles")
    private let develop = NSMenu(title: "develop")
    private let developItem = NSMenuItem(title: "develop", action: nil, keyEquivalent: "")
    private let userAgents = NSMenu(title: "User Agent")
    private var store: BrowserStore? { coordinator.commandState }

    init(coordinator: WindowCoordinator) {
        self.coordinator = coordinator
        super.init()
    }

    func dockMenu() -> NSMenu {
        let menu = NSMenu(title: "loaf")
        for (title, command) in [
            ("New Window", Command.newWindow),
            ("New Private Window", Command.newPrivateWindow),
        ] {
            let item = add(title, command, to: menu)
            item.action = #selector(runDockCommand(_:))
        }
        return menu
    }

    @objc private func runDockCommand(_ item: NSMenuItem) {
        guard validateMenuItem(item), let raw = item.representedObject as? String,
            let command = Command(rawValue: raw)
        else { return }
        switch command {
        case .newWindow:
            let profileID =
                store?.profile.privateMode == true
                ? coordinator.application.profiles.first(where: { !$0.privateMode })?.id : store?.selectedProfileID
            coordinator.newWindow(profileID: profileID)
        case .newPrivateWindow:
            coordinator.newPrivateWindow()
        default: return
        }
        NSApp.activate()
    }

    func install() {
        LowercaseMenus.install()
        LowercaseMenus.configure(capitalizationEnabled: { [weak coordinator] in
            coordinator?.application.preferences.capitalizeMenus != false
        })
        SearchableContextMenus.configure(enabled: { [weak coordinator] in
            coordinator?.application.preferences.searchableContextMenus != false
        })
        guard mainMenu == nil else {
            restoreMainMenu()
            return
        }
        let main = NSMenu(title: "loaf")
        let app = appendMenu("loaf", to: main)
        applicationMenu = app
        main.items.first?.identifier = .init("loaf.applicationMenu")
        add("About loaf", .about, to: app)
        add("Check for Updates…", .updates, to: app)
        app.addItem(.separator())
        add("Settings…", .settings, key: ",", to: app)
        add("Make Default Browser…", .defaultBrowser, to: app)
        app.addItem(.separator())
        let services = appendMenu("Services", to: app)
        NSApp.servicesMenu = services
        app.addItem(.separator())
        system("Hide loaf", #selector(NSApplication.hide(_:)), key: "h", target: NSApp, to: app)
        system(
            "Hide Others", #selector(NSApplication.hideOtherApplications(_:)), key: "h", flags: [.command, .option],
            target: NSApp, to: app)
        system("Show All", #selector(NSApplication.unhideAllApplications(_:)), target: NSApp, to: app)
        app.addItem(.separator())
        system("Quit loaf", #selector(NSApplication.terminate(_:)), key: "q", target: NSApp, to: app)

        let file = appendMenu("File", to: main)
        add("New Window", .newWindow, key: "n", to: file)
        add("New Tab", .newTab, key: "t", to: file)
        add("New Private Window", .newPrivateWindow, key: "n", flags: [.command, .shift], to: file)
        file.addItem(.separator())
        add("Close Tab", .closeTab, key: "w", to: file)
        system("Close Window", #selector(NSWindow.performClose(_:)), key: "w", flags: [.command, .shift], to: file)
        add("Save As…", .save, key: "s", flags: [.command, .shift], to: file)
        add("Print…", .printPage, key: "p", to: file)

        let edit = appendMenu("Edit", to: main)
        editingMenu = edit
        system("Undo", NSSelectorFromString("undo:"), key: "z", to: edit)
        system("Redo", NSSelectorFromString("redo:"), key: "z", flags: [.command, .shift], to: edit)
        edit.addItem(.separator())
        system("Cut", #selector(NSText.cut(_:)), key: "x", to: edit)
        system("Copy", #selector(NSText.copy(_:)), key: "c", to: edit)
        system("Paste", #selector(NSText.paste(_:)), key: "v", to: edit)
        system(
            "Paste and Match Style", #selector(NSTextView.pasteAsPlainText(_:)), key: "v",
            flags: [.command, .option, .shift], to: edit)
        system("Delete", #selector(NSText.delete(_:)), to: edit)
        system("Select All", #selector(NSText.selectAll(_:)), key: "a", to: edit)
        edit.addItem(.separator())
        add("Find on Page", .find, key: "f", to: edit)
        add("Search or Enter URL", .location, key: "l", to: edit)
        add("Copy Current URL", .copyURL, key: "c", flags: [.command, .shift], to: edit)
        add("Search Commands…", .wonderbarCommands, key: "p", flags: [.command, .shift], to: edit)
        edit.addItem(.separator())
        let spelling = appendMenu("Spelling and Grammar", to: edit)
        for (title, action) in [
            ("Show Spelling and Grammar", "showGuessPanel:"), ("Check Document Now", "checkSpelling:"),
            ("Check Spelling While Typing", "toggleContinuousSpellChecking:"),
            ("Check Grammar With Spelling", "toggleGrammarChecking:"),
            ("Correct Spelling Automatically", "toggleAutomaticSpellingCorrection:"),
        ] {
            system(title, NSSelectorFromString(action), to: spelling)
        }
        let substitutions = appendMenu("Substitutions", to: edit)
        for (title, action) in [
            ("Smart Copy/Paste", "toggleSmartInsertDelete:"), ("Smart Quotes", "toggleAutomaticQuoteSubstitution:"),
            ("Smart Dashes", "toggleAutomaticDashSubstitution:"), ("Smart Links", "toggleAutomaticLinkDetection:"),
            ("Data Detectors", "toggleAutomaticDataDetection:"),
            ("Text Replacement", "toggleAutomaticTextReplacement:"),
        ] {
            system(title, NSSelectorFromString(action), to: substitutions)
        }
        let transformations = appendMenu("Transformations", to: edit)
        for (title, action) in [
            ("Make Upper Case", "uppercaseWord:"), ("Make Lower Case", "lowercaseWord:"),
            ("Capitalize", "capitalizeWord:"),
        ] {
            system(title, NSSelectorFromString(action), to: transformations)
        }
        let speech = appendMenu("Speech", to: edit)
        system("Start Speaking", NSSelectorFromString("startSpeaking:"), to: speech)
        system("Stop Speaking", NSSelectorFromString("stopSpeaking:"), to: speech)
        edit.addItem(.separator())
        system(
            "Emoji & Symbols", #selector(NSApplication.orderFrontCharacterPalette(_:)), key: " ",
            flags: [.control, .command], target: NSApp, to: edit)

        let view = appendMenu("View", to: main)
        add("Game Mode", .gameMode, key: "g", flags: [.command, .option], to: view)
            .image = InterfaceIcons.image(.gameMode, size: 16)
        add("Power Saver", .powerSaver, to: view)
            .image = InterfaceIcons.image(.powerSaver, size: 16)
        view.addItem(.separator())
        add("Toggle Sidebar", .sidebar, key: "s", to: view)
        add("Toggle Extensions", .extensions, key: "e", flags: [.command, .option], to: view)
        add("Toggle Tray", .tray, key: "t", flags: [.command, .option], to: view)
        add("Toggle Side Chat", .sideChat, key: "l", flags: [.command, .shift], to: view)
        add("Summarize Page", .summarize, to: view)
        add("Reload", .reload, key: "r", to: view)
        add("Reload Without Cache", .reloadFromOrigin, key: "r", flags: [.command, .shift], to: view)
        add("Reading View", .reader, key: "r", flags: [.command, .option], to: view)
        view.addItem(.separator())
        add("Zoom In", .zoomIn, key: "+", to: view)
        add("Zoom Out", .zoomOut, key: "-", to: view)
        add("Actual Size", .actualSize, key: "0", to: view)
        view.addItem(.separator())
        system(
            "Enter Full Screen", #selector(NSWindow.toggleFullScreen(_:)), key: "f", flags: [.command, .control],
            to: view)

        appendMenu("History", submenu: history, to: main)
        add("Back", .back, key: "[", to: history)
        add("Forward", .forward, key: "]", to: history)
        add("Show History", .history, key: "y", to: history)
        add("Reopen Closed Tab", .reopenTab, key: "t", flags: [.command, .shift], to: history)
        add("Reopen Last Closed Window", .reopenWindow, key: "n", flags: [.command, .option, .shift], to: history)

        appendMenu("Bookmarks", submenu: bookmarks, to: main)
        bookmarks.delegate = self
        rebuildBookmarks()
        let tabs = appendMenu("Tab", to: main)
        add("Next Tab", .nextTab, key: "\t", flags: .control, to: tabs)
        add("Previous Tab", .previousTab, key: "\t", flags: [.control, .shift], to: tabs)
        add("Pin or Unpin Tab", .pin, to: tabs)
        add("Duplicate Tab", .duplicate, to: tabs)
        add("Downloads", .downloads, key: "j", flags: [.command, .shift], to: tabs)
        appendMenu("Profiles", submenu: profiles, to: main)
        profiles.delegate = self
        rebuildProfiles()
        configureDevelop()

        let window = appendMenu("Window", to: main)
        system("Minimize", #selector(NSWindow.performMiniaturize(_:)), key: "m", to: window)
        system("Zoom", #selector(NSWindow.performZoom(_:)), to: window)
        window.addItem(.separator())
        system("Bring All to Front", #selector(NSApplication.arrangeInFront(_:)), target: NSApp, to: window)
        NSApp.windowsMenu = window
        let help = appendMenu("Help", to: main)
        add("Report a Bug…", .report, to: help)
        add("loaf Help", .help, to: help)
        NSApp.helpMenu = help
        LowercaseMenus.normalize(main)
        mainMenu = main
        baseItems = main.items
        applicationMenuTitleObservation = app.observe(\.title, options: [.new]) { [weak self] _, _ in
            Task { @MainActor [weak self] in self?.scheduleRefresh() }
        }

        restoreMainMenu()
        mainMenuObservation = NSApp.observe(\.mainMenu, options: [.new]) { [weak self] _, _ in

            Task { @MainActor [weak self] in self?.scheduleRefresh() }
        }
        NotificationCenter.default.publisher(for: NSMenu.didRemoveItemNotification, object: main)
            .receive(on: RunLoop.main).sink { [weak self] _ in self?.scheduleRefresh() }.store(in: &observations)
        NotificationCenter.default.publisher(for: NSApplication.willUpdateNotification)
            .sink { [weak self] _ in
                self?.restoreMainMenu()
            }.store(in: &observations)
        for publisher in [
            coordinator.application.objectWillChange.eraseToAnyPublisher(),
            coordinator.application.resources.objectWillChange.eraseToAnyPublisher(),
            coordinator.objectWillChange.eraseToAnyPublisher(),
        ] {
            publisher.sink { [weak self] in self?.scheduleRefresh() }.store(in: &observations)
        }
        for name in [
            NSWindow.didBecomeKeyNotification, NSControl.textDidBeginEditingNotification,
            NSText.didBeginEditingNotification, NSApplication.didBecomeActiveNotification,
        ] {
            NotificationCenter.default.publisher(for: name).receive(on: RunLoop.main).sink { [weak self] _ in
                DispatchQueue.main.async {
                    self?.restoreMainMenu()
                    self?.editingMenu?.update()
                    self?.refreshCommands()
                }
            }.store(in: &observations)
        }
        LowercaseMenus.normalize(main)
    }

    private func scheduleRefresh() {
        guard !refreshPending else { return }
        refreshPending = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.refreshPending = false
            self.restoreMainMenu()
            self.refreshCommands()
        }
    }

    @discardableResult private func appendMenu(_ title: String, submenu: NSMenu? = nil, to parent: NSMenu) -> NSMenu {
        let menu = submenu ?? NSMenu(title: title.lowercased(with: Locale.current))
        menu.title = title.lowercased(with: Locale.current)
        menu.delegate = self
        let item = NSMenuItem(title: title.lowercased(with: Locale.current), action: nil, keyEquivalent: "")
        item.submenu = menu
        parent.addItem(item)
        return menu
    }

    @discardableResult private func add(
        _ title: String, _ command: Command, key: String = "", flags: NSEvent.ModifierFlags = .command, to menu: NSMenu
    ) -> NSMenuItem {
        let equivalent = flags.contains(.shift) ? key.uppercased() : key
        let item = NSMenuItem(
            title: title.lowercased(with: Locale.current), action: #selector(run(_:)), keyEquivalent: equivalent)
        item.keyEquivalentModifierMask = flags
        item.target = self
        item.representedObject = command.rawValue
        item.isEnabled = validateMenuItem(item)
        menu.addItem(item)
        return item
    }

    @discardableResult private func system(
        _ title: String, _ action: Selector, key: String = "", flags: NSEvent.ModifierFlags = .command,
        target: AnyObject? = nil, to menu: NSMenu
    ) -> NSMenuItem {
        let equivalent = flags.contains(.shift) ? key.uppercased() : key
        let item = NSMenuItem(title: title.lowercased(with: Locale.current), action: action, keyEquivalent: equivalent)
        item.keyEquivalentModifierMask = flags
        item.target = target
        menu.addItem(item)
        return item
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        if menu === bookmarks { rebuildBookmarks() }
        if menu === history { rebuildHistory() }
        if menu === profiles { rebuildProfiles() }
        if menu === userAgents { rebuildUserAgents() }
        if menu !== bookmarks && menu !== history {
            for item in menu.items where item.action == #selector(openFavorite(_:)) {
                loadPageIcon(item)
            }
        }
        refreshCommands(in: menu)
        LowercaseMenus.normalize(menu)
    }

    private func refreshCommands(in menu: NSMenu? = nil) {
        guard let menu = menu ?? mainMenu else { return }
        for item in menu.items {
            if item.target === self {
                if item.representedObject as? String == Command.gameMode.rawValue {
                    item.image = InterfaceIcons.image(.gameMode, size: 16)
                }
                if item.representedObject as? String == Command.powerSaver.rawValue {
                    item.image = InterfaceIcons.image(.powerSaver, size: 16)
                }
                if item.representedObject as? String == Command.sideChat.rawValue {
                    item.isHidden = coordinator.application.preferences.aiFeaturesEnabled == false
                    item.keyEquivalent = item.isHidden ? "" : "l"
                }
                if item.representedObject as? String == Command.summarize.rawValue {
                    item.isHidden = coordinator.application.preferences.aiFeaturesEnabled == false
                }
                let enabled = validateMenuItem(item)
                if item.isEnabled != enabled { item.isEnabled = enabled }
            }
            if let submenu = item.submenu { refreshCommands(in: submenu) }
        }
    }

    private func rebuildBookmarks() {
        bookmarks.removeAllItems()
        add("Save Bookmark…", .bookmark, key: "d", to: bookmarks)
        add("Show Favorites", .favorites, key: "b", flags: [.command, .shift], to: bookmarks)
        if let store, !store.profile.favorites.isEmpty {
            bookmarks.addItem(.separator())
            bookmarks.addItem(.sectionHeader(title: "saved bookmarks"))
            for favorite in store.profile.favorites.prefix(12) {
                addPage(favorite.title, address: favorite.address, to: bookmarks, bookmark: favorite)
            }
        }
    }

    private func addPage(
        _ title: String, address: String, to menu: NSMenu, fetchIcon: Bool = true, bookmark: Favorite? = nil
    ) {
        let url = URL(string: address)
        let label = title.isEmpty ? BrowserAddress.suggestionLabel(url) : title
        let item = NSMenuItem(title: label, action: #selector(openFavorite(_:)), keyEquivalent: "")
        item.target = self
        if let bookmark, let store {
            item.representedObject = BookmarkTarget(
                profileID: store.selectedProfileID, bookmarkID: bookmark.id, address: address)
        } else {
            item.representedObject = address
        }
        let font = NSFont.menuFont(ofSize: 13)
        let maximum: CGFloat = 280
        var visible = label
        if (visible as NSString).size(withAttributes: [.font: font]).width > maximum {
            var lower = 0
            var upper = label.count
            while lower < upper {
                let middle = (lower + upper + 1) / 2
                let proposed = String(label.prefix(middle)) + "…"
                if (proposed as NSString).size(withAttributes: [.font: font]).width <= maximum {
                    lower = middle
                } else {
                    upper = middle - 1
                }
            }
            visible = String(label.prefix(lower)) + "…"
        }
        item.title = visible
        item.identifier = NSUserInterfaceItemIdentifier("loaf.page")

        if #available(macOS 27.0, *) { item.preferredImageVisibility = .visible }
        item.toolTip = label + "\n" + address
        menu.addItem(item)
        guard let store, let url else { return }
        let privateID = store.profile.privateMode ? store.selectedProfileID : nil
        item.image =
            store.application.favicons.cachedImage(for: url, privateID: privateID).map(Self.menuIcon)
            ?? NSImage(systemSymbolName: "globe", accessibilityDescription: nil)
        if fetchIcon { loadPageIcon(item) }
    }
    static func menuIcon(_ image: NSImage) -> NSImage {
        NSImage(size: NSSize(width: 16, height: 16), flipped: false) { rect in
            NSBezierPath(roundedRect: rect, xRadius: 3.2, yRadius: 3.2).addClip()
            let factor = min(rect.width / max(1, image.size.width), rect.height / max(1, image.size.height))
            let size = NSSize(width: image.size.width * factor, height: image.size.height * factor)
            image.draw(
                in: NSRect(
                    x: rect.midX - size.width / 2, y: rect.midY - size.height / 2,
                    width: size.width, height: size.height))
            return true
        }
    }
    private func loadPageIcon(_ item: NSMenuItem) {
        guard let store,
            let address = item.representedObject as? String ?? (item.representedObject as? BookmarkTarget)?.address,
            let url = URL(string: address)
        else { return }
        let profileID = store.selectedProfileID
        let privateID = store.profile.privateMode ? profileID : nil
        if let cached = store.application.favicons.cachedImage(for: url, privateID: privateID) {
            item.image = Self.menuIcon(cached)
            return
        }
        Task { @MainActor [weak item, weak store] in
            guard let store else { return }
            let service = store.application.favicons
            let saved = await service.storedImage(for: url, privateID: privateID)
            if let item, store.selectedProfileID == profileID, let saved {
                item.image = Self.menuIcon(saved)
                return
            }
            let image = await service.image(for: url, privateID: privateID, quick: true)
            guard let item, store.selectedProfileID == profileID, let image else { return }
            item.image = Self.menuIcon(image)
        }
    }
    private func rebuildHistory() {
        history.removeAllItems()
        history.addItem(.sectionHeader(title: "navigation"))
        add("Back", .back, key: "[", to: history)
        add("Forward", .forward, key: "]", to: history)
        add("Show History", .history, key: "y", to: history)
        history.addItem(.separator())
        add("Reopen Closed Tab", .reopenTab, key: "t", flags: [.command, .shift], to: history)
        add("Reopen Last Closed Window", .reopenWindow, key: "n", flags: [.command, .option, .shift], to: history)
        guard let store, !store.profile.privateMode else { return }
        let sections = HistoryMenuSections(
            visits: store.profile.history, currentSession: store.application.browsingSessionID)
        if !sections.recent.isEmpty {
            history.addItem(.separator())
            history.addItem(.sectionHeader(title: "recent pages"))
            for visit in sections.recent { addPage(visit.title, address: visit.address, to: history) }
        }
        let olderSections: [(String, [HistoryMenuSections.Group])] = [
            ("previous sessions", sections.sessions), ("previous days", sections.days),
            ("previous weeks", sections.weeks),
        ]
        if olderSections.contains(where: { !$0.1.isEmpty }) { history.addItem(.separator()) }
        for (title, groups) in olderSections {
            guard !groups.isEmpty else { continue }
            let parent = appendMenu(title, to: history)
            for group in groups {
                let submenu = appendMenu(group.title, to: parent)
                var seen = Set<String>()
                for visit in group.visits.filter({ seen.insert($0.address).inserted }).prefix(30) {
                    addPage(visit.title, address: visit.address, to: submenu, fetchIcon: false)
                }
            }
        }
    }
    private func rebuildProfiles() {
        profiles.removeAllItems()
        add(
            "Previous Profile", .previousProfile, key: String(UnicodeScalar(NSLeftArrowFunctionKey)!),
            flags: [.command, .option], to: profiles)
        add(
            "Next Profile", .nextProfile, key: String(UnicodeScalar(NSRightArrowFunctionKey)!),
            flags: [.command, .option], to: profiles)
        profiles.addItem(.separator())
        profiles.addItem(.sectionHeader(title: "profiles"))
        for (index, profile) in coordinator.application.profiles.enumerated() {
            let item = system(
                profile.name, #selector(switchProfile(_:)), key: index < 9 ? String(index + 1) : "",
                flags: [.command, .option], target: self, to: profiles)
            item.title = profile.name
            item.representedObject = profile.id
            item.identifier = NSUserInterfaceItemIdentifier("loaf.profile")
            item.state = store?.selectedProfileID == profile.id ? .on : .off
            let window = system(
                "New Window · " + profile.name, #selector(newProfileWindow(_:)), target: self, to: profiles)
            window.title = "new window · " + profile.name
            window.representedObject = profile.id
            window.identifier = NSUserInterfaceItemIdentifier("loaf.profileWindow")
        }
        profiles.addItem(.separator())
        add("Edit Profile…", .editProfile, to: profiles)
        add("New Profile…", .addProfile, to: profiles)
    }

    private func configureDevelop() {
        add("Show Web Inspector", .inspector, key: "i", flags: [.command, .option], to: develop)
        add("Show Inspector Inline", .inlineInspector, to: develop)
        add("Show Inspector in Separate Window", .detachedInspector, to: develop)
        add("View Page Source", .source, key: "u", flags: [.command, .option], to: develop)
        appendMenu("User Agent", submenu: userAgents, to: develop)
        userAgents.delegate = self
        rebuildUserAgents()
        developItem.submenu = develop
    }

    private func restoreMainMenu() {
        guard !restoringMainMenu, let main = mainMenu else { return }
        restoringMainMenu = true
        defer { restoringMainMenu = false }

        var expected = baseItems
        if coordinator.application.preferences.developerMenu == true {

            let index = expected.firstIndex { $0.submenu === NSApp.windowsMenu } ?? expected.count
            expected.insert(developItem, at: index)
        }
        if main.items.map(ObjectIdentifier.init) != expected.map(ObjectIdentifier.init) {
            for (index, item) in expected.enumerated() {
                if index < main.numberOfItems, main.item(at: index) === item { continue }
                item.menu?.removeItem(item)
                main.insertItem(item, at: min(index, main.numberOfItems))
            }
            while main.numberOfItems > expected.count { main.removeItem(at: main.numberOfItems - 1) }
        }
        if let app = baseItems.first {
            if app.submenu !== applicationMenu { app.submenu = applicationMenu }
            if app.title != "loaf" { app.title = "loaf" }
            if app.submenu?.title != "loaf" { app.submenu?.title = "loaf" }
        }
        if NSApp.mainMenu !== main { NSApp.mainMenu = main }
        if let services = baseItems.first?.submenu?.items.first(where: { $0.title.lowercased() == "services" })?
            .submenu,
            NSApp.servicesMenu !== services
        {
            NSApp.servicesMenu = services
        }
        if let window = baseItems.first(where: { $0.title.lowercased() == "window" })?.submenu,
            NSApp.windowsMenu !== window
        {
            NSApp.windowsMenu = window
        }
        if let help = baseItems.first(where: { $0.title.lowercased() == "help" })?.submenu,
            NSApp.helpMenu !== help
        {
            NSApp.helpMenu = help
        }
        LowercaseMenus.normalize(main)
    }

    private func rebuildUserAgents() {
        userAgents.removeAllItems()
        for mode in UserAgentMode.allCases {
            let item = system(mode.title, #selector(changeUserAgent(_:)), target: self, to: userAgents)
            item.representedObject = mode.rawValue
            item.state = store?.currentUserAgentMode == mode ? .on : .off
        }
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        if item.action == #selector(openFavorite(_:)) || item.action == #selector(switchProfile(_:))
            || item.action == #selector(newProfileWindow(_:)) || item.action == #selector(changeUserAgent(_:))
        {
            return !coordinator.application.onboardingVisible
        }
        guard let raw = item.representedObject as? String, let command = Command(rawValue: raw) else { return true }
        switch command {
        case .about: return true
        case .updates: return SoftwareUpdateManager.shared.canCheckForUpdates
        default: break
        }
        guard !coordinator.application.onboardingVisible else { return false }
        switch command {
        case .gameMode:
            item.state = coordinator.application.preferences.gameMode == true ? .on : .off
            return true
        case .powerSaver:
            let application = coordinator.application
            item.isHidden = !application.resources.hasInternalBattery
            item.state = application.preferences.gameMode != true && application.resources.saverEnabled ? .on : .off
            let automatic = application.resources.automaticSaverRequested && application.preferences.gameMode != true
            item.title = automatic ? "power saver (automatic)" : "power saver"
            item.toolTip =
                application.preferences.gameMode == true
                ? "off while game mode is on."
                : automatic ? "controlled by macOS Low Power Mode or your battery threshold." : nil
            LowercaseMenus.normalize(item)
            return application.resources.hasInternalBattery && application.preferences.gameMode != true && !automatic
        case .copyURL: return store?.selectedTab?.url != nil
        case .save: return store?.selectedTab?.url != nil && store?.selectedTab?.loading == false
        case .sideChat: return store?.canShowSideChat == true
        case .summarize: return store?.canSummarizePage == true
        case .bookmark, .duplicate: return store?.selectedTab?.url != nil
        case .reload, .reloadFromOrigin: return store?.selectedTab?.canReload == true
        case .back: return store?.selectedTab?.canGoBack == true
        case .forward: return store?.selectedTab?.canGoForward == true
        case .reopenWindow: return coordinator.canReopenClosedWindow
        case .previousProfile: return store != nil && store?.profiles.first?.id != store?.selectedProfileID
        case .nextProfile: return store != nil && store?.profiles.last?.id != store?.selectedProfileID
        case .addProfile: return coordinator.application.profiles.count < 8
        case .newWindow, .newTab, .newPrivateWindow, .location, .wonderbarCommands, .report, .help, .closeTab,
            .defaultBrowser:
            return true
        default: return store != nil
        }
    }

    @objc private func openFavorite(_ item: NSMenuItem) {
        guard validateMenuItem(item), let store else { return }
        if let target = item.representedObject as? BookmarkTarget {
            guard store.selectedProfileID == target.profileID,
                let bookmark = store.profile.favorites.first(where: { $0.id == target.bookmarkID })
            else { return }
            _ = store.openBookmark(bookmark, inNewTab: true)
        } else if let address = item.representedObject as? String {
            store.navigate(address, inNewTab: true)
        }
    }
    @objc private func switchProfile(_ item: NSMenuItem) {
        guard validateMenuItem(item), let id = item.representedObject as? UUID else { return }
        store?.switchProfile(id)
    }
    @objc private func newProfileWindow(_ item: NSMenuItem) {
        guard validateMenuItem(item), let id = item.representedObject as? UUID else { return }
        coordinator.newWindow(profileID: id)
    }
    @objc private func changeUserAgent(_ item: NSMenuItem) {
        guard validateMenuItem(item), let raw = item.representedObject as? String,
            let mode = UserAgentMode(rawValue: raw)
        else { return }
        if mode == .custom { store?.editCustomUserAgent() } else { store?.setUserAgent(mode) }
    }

    @objc private func run(_ item: NSMenuItem) {
        guard validateMenuItem(item), let raw = item.representedObject as? String, let command = Command(rawValue: raw)
        else { return }
        switch command {
        case .about: coordinator.showAbout()
        case .updates: SoftwareUpdateManager.shared.checkForUpdates()
        case .settings: if let store { coordinator.showSettings(for: store) }
        case .defaultBrowser:
            Task {
                do { try await DefaultBrowser.makeDefault() } catch { NSApp.presentError(error) }
            }
        case .newWindow: coordinator.newWindow()
        case .newTab: _ = coordinator.activateBrowser()?.newTab()
        case .newPrivateWindow: coordinator.newPrivateWindow()
        case .closeTab: coordinator.closeKeyWindowTab()
        case .save: store?.selectedTab?.savePage()
        case .printPage: store?.selectedTab?.printPage()
        case .find:
            store?.findVisible = true
            store?.findFocusID = UUID()
        case .copyURL: coordinator.commandState?.copyCurrentAddress()
        case .location: coordinator.activateBrowser()?.openOmnibar()
        case .wonderbarCommands: coordinator.activateBrowser()?.openOmnibar(query: "> ")
        case .sidebar: store?.sidebarVisible.toggle()
        case .extensions: store?.toggleExtensions()
        case .tray: store?.toggleTray()
        case .sideChat: store?.toggleSideChat()
        case .summarize: store?.summarizePage()
        case .reload: store?.selectedTab?.reload()
        case .reloadFromOrigin: store?.selectedTab?.reloadFromOrigin()
        case .gameMode:
            coordinator.application.preferences.gameMode = coordinator.application.preferences.gameMode != true
            coordinator.application.persistSoon()
        case .powerSaver:
            coordinator.application.preferences.powerSaver = coordinator.application.preferences.powerSaver != true
            coordinator.application.persistSoon()
        case .reader: if let tab = store?.selectedTab { Task { await tab.toggleReader() } }
        case .zoomIn: if let tab = store?.selectedTab { store?.setPageZoom(tab.webView.pageZoom + 0.1) }
        case .zoomOut: if let tab = store?.selectedTab { store?.setPageZoom(tab.webView.pageZoom - 0.1) }
        case .actualSize: store?.resetPageZoom()
        case .back: store?.selectedTab?.webView.goBack()
        case .forward: store?.selectedTab?.webView.goForward()
        case .history: store?.showPage(.history)
        case .reopenTab: store?.reopenTab()
        case .reopenWindow: coordinator.reopenLastClosedWindow()
        case .bookmark: if let tab = store?.selectedTab { store?.editBookmark(tab: tab) }
        case .favorites: store?.showPage(.favorites)
        case .nextTab: store?.cycleTab(1)
        case .previousTab: store?.cycleTab(-1)
        case .pin:
            if let store, let tab = store.selectedTab {
                if tab.pinned {
                    store.removePin(tab)
                    store.tabChanged(tab)
                } else {
                    store.setPinPresentation(tab, row: true)
                }
            }
        case .duplicate: if let url = store?.selectedTab?.url { _ = store?.newTab(url: url, showOmnibar: false) }
        case .downloads: store?.showPage(.downloads)
        case .previousProfile: store?.swipeProfile(-1)
        case .nextProfile: store?.swipeProfile(1)
        case .editProfile: store?.editingProfileID = store?.selectedProfileID
        case .addProfile:
            store?.addProfile(name: "untitled", emoji: "🌱")
            store?.editingProfileID = store?.selectedProfileID
        case .inspector: store?.selectedTab?.inspect()
        case .inlineInspector: store?.selectedTab?.inspect(mode: .inline)
        case .detachedInspector: store?.selectedTab?.inspect(mode: .detached)
        case .source: store?.selectedTab?.showSource()
        case .report: openHelp(BrowserBrand.reportBug)
        case .help: openHelp(BrowserBrand.website)
        }
    }
    private func openHelp(_ url: URL) {
        if let state = coordinator.activateBrowser() {
            _ = state.newTab(url: url, showOmnibar: false)
        } else {
            coordinator.newWindow(url: url)
        }
    }
}
