import AppKit
import ObjectiveC.runtime

@MainActor enum SearchableContextMenus {
    private static var installed = false
    private static var controllerKey: UInt8 = 0
    private static var trackingObserver: NSObjectProtocol?
    private static var enabled: () -> Bool = { false }

    static func configure(enabled: @escaping () -> Bool) { self.enabled = enabled }
    static func install() {
        guard !installed else { return }
        installed = true
        trackingObserver = NotificationCenter.default.addObserver(
            forName: NSMenu.didEndTrackingNotification, object: nil, queue: .main
        ) { notification in
            guard let menu = notification.object as? NSMenu else { return }
            MainActor.assumeIsolated { finish(menu) }
        }

        for (name, replacement, arguments) in [
            (
                "_popUpContextMenu:withEvent:forView:withFont:async:completionBlock:",
                #selector(NSMenu.loaf_context(_:event:view:font:asynchronous:completion:)),
                ["@", ":", "@", "@", "@", "@", "B", "@?"]
            ),
            (
                "_popUpContextMenu:withEvent:forView:withFont:completionBlock:",
                #selector(NSMenu.loaf_context(_:event:view:font:completion:)), ["@", ":", "@", "@", "@", "@", "@?"]
            ),
            (
                "_popUpContextMenu:withEvent:forView:withFont:", #selector(NSMenu.loaf_context(_:event:view:font:)),
                ["@", ":", "@", "@", "@", "@"]
            ),
        ] {
            let selector = NSSelectorFromString(name)
            if NativeControlHooks.matches(NSMenu.self, selector, arguments: arguments) {
                NativeControlHooks.exchange(NSMenu.self, selector, replacement)
            }
        }
        NativeControlHooks.exchange(
            NSMenu.self, #selector(NSMenu.popUp(positioning:at:in:)), #selector(NSMenu.loaf_popUp(positioning:at:in:)))
        if let meta = object_getClass(NSMenu.self) {
            NativeControlHooks.exchange(
                meta, #selector(NSMenu.popUpContextMenu(_:with:for:)),
                #selector(NSMenu.loaf_popUpContextMenu(_:with:for:)))
            NativeControlHooks.exchange(
                meta, NSSelectorFromString("popUpContextMenu:withEvent:forView:withFont:"),
                #selector(NSMenu.loaf_popUpContextMenu(_:with:for:withFont:)))
        }
    }
    static func prepare(_ menu: NSMenu, for event: NSEvent?) {
        guard let event else { return }
        guard
            [.rightMouseDown, .rightMouseUp, .keyDown].contains(event.type)
                || event.type == .leftMouseDown && event.modifierFlags.contains(.control)
        else { return }
        _ = prepare(menu)
    }
    static var isContextEvent: Bool {
        guard let event = NSApp.currentEvent else { return false }
        return event.type == .rightMouseDown || event.type == .rightMouseUp
            || event.type == .leftMouseDown && event.modifierFlags.contains(.control)
    }
    static func canPrepare(_ menu: NSMenu) -> Bool {
        guard enabled(), menu.supermenu == nil, menu !== NSApp.mainMenu, !menu.items.isEmpty else {
            return false
        }
        return !menu.items.contains { $0.identifier?.rawValue == "loaf.applicationMenu" }
    }
    static func prepare(_ menu: NSMenu) -> MenuSearchController? {
        guard canPrepare(menu) else { return nil }
        if let current = objc_getAssociatedObject(menu, &controllerKey) as? MenuSearchController { return current }
        menu.update()
        let controller = MenuSearchController(menu: menu)
        guard controller.firstAction != nil else { return nil }
        objc_setAssociatedObject(menu, &controllerKey, controller, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        controller.insertSearch()
        return controller
    }
    static func controller(for menu: NSMenu) -> MenuSearchController? {
        objc_getAssociatedObject(menu, &controllerKey) as? MenuSearchController
    }
    static func finish(_ menu: NSMenu) {
        (objc_getAssociatedObject(menu, &controllerKey) as? MenuSearchController)?.restore()
        objc_setAssociatedObject(menu, &controllerKey, nil, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
    }
}

@MainActor final class MenuSearchController: NSObject, NSSearchFieldDelegate {
    private weak var menu: NSMenu?
    private struct SavedItem {
        let item: NSMenuItem
        let hidden: Bool
        let attributedTitle: NSAttributedString?
        let target: AnyObject?
    }
    private var saved: [ObjectIdentifier: [SavedItem]] = [:]
    private var autoenabling: [(NSMenu, Bool)] = []
    private var originalFonts: [(NSMenu, NSFont)] = []
    private let searchItem = NSMenuItem(title: "search actions", action: nil, keyEquivalent: "")
    private let emptyItem = NSMenuItem(title: "no matching actions", action: nil, keyEquivalent: "")
    let field = NSSearchField(frame: NSRect(x: 28, y: 1, width: 150, height: 26))
    private let header = MenuSearchHeader(frame: NSRect(x: 0, y: 0, width: 216, height: 34))
    var firstAction: NSMenuItem? {
        menu?.items.first {
            !$0.isHidden && !$0.isSeparatorItem && $0 !== searchItem && $0 !== emptyItem && $0.view == nil
        }
    }
    private var keyboardItem: NSMenuItem?

    init(menu: NSMenu) {
        self.menu = menu
        super.init()
        snapshot(menu, depth: 0)
        for (menu, _) in autoenabling {
            menu.autoenablesItems = false
            menu.font = .systemFont(ofSize: 14)
        }
        searchItem.target = self
        searchItem.action = #selector(focusSearch(_:))
        searchItem.isEnabled = true
        field.placeholderString = "search actions…"
        field.controlSize = .regular
        field.font = .systemFont(ofSize: 13)
        field.isEditable = true
        field.isSelectable = true
        field.isBordered = false
        field.isBezeled = false
        field.drawsBackground = false
        // Menu tracking can edit the entire control bounds. Keep the glyphs
        // outside those bounds so neither presentation path overlaps the text.
        if let cell = field.cell as? NSSearchFieldCell {
            cell.searchButtonCell = nil
            cell.cancelButtonCell = nil
        }
        field.focusRingType = .none
        field.sendsSearchStringImmediately = true
        field.sendsWholeSearchString = false
        field.delegate = self
        field.setAccessibilityLabel("search context menu actions")
        header.pill.addSubview(field)
        field.autoresizingMask = [.width]
        header.autoresizingMask = [.width]
        header.field = field
        header.clearButton.target = self
        header.clearButton.action = #selector(clearSearch(_:))
        searchItem.view = header
        searchItem.identifier = .init("loaf.menuSearch")
        emptyItem.isEnabled = false
        emptyItem.isHidden = true
    }
    private func snapshot(_ menu: NSMenu, depth: Int) {
        guard depth < 12, saved.count < 100 else { return }
        autoenabling.append((menu, menu.autoenablesItems))
        originalFonts.append((menu, menu.font))
        saved[ObjectIdentifier(menu)] = menu.items.map {
            SavedItem(
                item: $0, hidden: $0.isHidden, attributedTitle: $0.attributedTitle, target: $0.target as AnyObject?)
        }
        for item in menu.items {
            if let submenu = item.submenu {
                submenu.update()
                snapshot(submenu, depth: depth + 1)
            }
        }
    }
    @objc private func focusSearch(_ sender: Any?) { field.window?.makeFirstResponder(field) }
    @objc private func clearSearch(_ sender: Any?) {
        field.stringValue = ""
        filter("")
        focusSearch(sender)
        clearEditorBackground()
    }
    func insertSearch() {
        guard let menu else { return }
        menu.insertItem(searchItem, at: 0)
        menu.addItem(emptyItem)
    }
    func controlTextDidBeginEditing(_ obj: Notification) { clearEditorBackground() }
    func controlTextDidChange(_ obj: Notification) { filter(field.stringValue) }
    private func clearEditorBackground() {
        // Menu tracking gives the field an opaque shared editor by default.
        field.currentEditor()?.drawsBackground = false
        field.currentEditor()?.backgroundColor = .clear
    }
    func filter(_ query: String) {
        guard let menu else { return }
        header.clearButton.isHidden = query.isEmpty
        resetKeyboardItem()
        let terms = query.split(whereSeparator: \.isWhitespace).map(String.init)
        emptyItem.isHidden = filter(menu, terms: terms, path: "", inherited: false) > 0
        menu.update()
    }
    @discardableResult private func filter(_ menu: NSMenu, terms: [String], path: String, inherited: Bool) -> Int {
        let items = saved[ObjectIdentifier(menu)] ?? []
        var count = 0
        for record in items where !record.item.isSeparatorItem {
            let item = record.item
            let name = path + " " + item.title
            let matches = inherited || terms.allSatisfy { name.localizedStandardContains($0) }
            let children = item.submenu.map { filter($0, terms: terms, path: name, inherited: matches) } ?? 0
            item.isHidden = record.hidden || !(matches || children > 0)
            if !item.isHidden { count += 1 }
        }
        var preceding = false
        for (index, record) in items.enumerated() {
            if record.item.isSeparatorItem {
                let following = items.dropFirst(index + 1).contains { !$0.item.isSeparatorItem && !$0.item.isHidden }
                record.item.isHidden = record.hidden || !preceding || !following
                if !record.item.isHidden { preceding = false }
            } else if !record.item.isHidden {
                preceding = true
            }
        }
        return count
    }
    private func actions(_ menu: NSMenu) -> [NSMenuItem] {
        menu.items.flatMap { item -> [NSMenuItem] in
            guard !item.isHidden, !item.isSeparatorItem, item !== searchItem, item !== emptyItem, item.isEnabled else {
                return []
            }
            if let submenu = item.submenu { return actions(submenu) }
            return item.action == nil ? [] : [item]
        }
    }
    func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
        guard let menu else { return false }
        if command == #selector(NSResponder.cancelOperation(_:)) {
            if !field.stringValue.isEmpty {
                field.stringValue = ""
                filter("")
            } else {
                menu.cancelTracking()
            }
            return true
        }
        let results = actions(menu)
        if command == #selector(NSResponder.insertNewline(_:)) {
            if let item = keyboardItem ?? results.first, let parent = item.menu {
                parent.performActionForItem(at: parent.index(of: item))
                menu.cancelTracking()
            }
            return true
        }
        if command == #selector(NSResponder.moveDown(_:)) || command == #selector(NSResponder.moveUp(_:)) {
            guard !results.isEmpty else { return true }
            let offset = command == #selector(NSResponder.moveDown(_:)) ? 1 : -1
            let index =
                keyboardItem.flatMap { item in results.firstIndex { $0 === item } } ?? (offset > 0 ? -1 : results.count)
            resetKeyboardItem()
            let item = results[min(results.count - 1, max(0, index + offset))]
            keyboardItem = item
            let title = NSMutableAttributedString(
                attributedString: item.attributedTitle ?? NSAttributedString(string: item.title))
            title.addAttributes(
                [
                    .foregroundColor: NSColor.controlAccentColor,
                    .font: NSFont.systemFont(ofSize: menu.font.pointSize, weight: .semibold),
                ], range: NSRange(location: 0, length: title.length))
            item.attributedTitle = title
            NSAccessibility.post(
                element: field, notification: .announcementRequested,
                userInfo: [.announcement: item.title, .priority: NSAccessibilityPriorityLevel.medium.rawValue])
            return true
        }
        return false
    }
    private func resetKeyboardItem() {
        if let item = keyboardItem, let original = saved.values.flatMap({ $0 }).first(where: { $0.item === item }) {
            item.attributedTitle = original.attributedTitle
        }
        keyboardItem = nil
    }
    func restore() {
        resetKeyboardItem()
        for values in saved.values { for record in values { record.item.isHidden = record.hidden } }
        for (menu, value) in autoenabling { menu.autoenablesItems = value }
        for (menu, font) in originalFonts { menu.font = font }
        if let menu {
            for item in [searchItem, emptyItem] where item.menu === menu { menu.removeItem(item) }
        }
    }
}

@MainActor private final class MenuSearchHeader: NSView {
    let pill = NSView(frame: .zero)
    let clearButton = NSButton(title: "", target: nil, action: nil)
    private let searchIcon = NSImageView(frame: .zero)
    weak var field: NSSearchField?
    private var focusTimer: Timer?
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        pill.wantsLayer = true
        pill.layer?.cornerRadius = 8
        pill.layer?.cornerCurve = .continuous
        pill.layer?.masksToBounds = true
        addSubview(pill)
        searchIcon.image = NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: nil)
        searchIcon.contentTintColor = .secondaryLabelColor
        searchIcon.setAccessibilityElement(false)
        pill.addSubview(searchIcon)
        clearButton.image = NSImage(systemSymbolName: "xmark.circle.fill", accessibilityDescription: nil)
        clearButton.isBordered = false
        clearButton.contentTintColor = .secondaryLabelColor
        clearButton.focusRingType = .none
        clearButton.isHidden = true
        clearButton.setAccessibilityLabel("clear search")
        pill.addSubview(clearButton)
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(refreshMaterial),
            name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
    }
    required init?(coder: NSCoder) { nil }
    override var wantsUpdateLayer: Bool { true }
    override func layout() {
        super.layout()
        pill.frame = bounds.insetBy(dx: 5, dy: 3)
        searchIcon.frame = NSRect(x: 10, y: 7, width: 14, height: 14)
        field?.frame = NSRect(x: 30, y: 1, width: max(0, pill.bounds.width - 56), height: 26)
        clearButton.frame = NSRect(x: pill.bounds.width - 24, y: 4, width: 20, height: 20)
    }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        focusTimer?.invalidate()
        focusTimer = nil
        guard window != nil else { return }
        // The view is attached before AppKit finishes setting up menu tracking.
        // Focus on its next tracking turn without making the menu window key.
        let timer = Timer(timeInterval: 0, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let field = self.field, let window = self.window else { return }
                window.makeFirstResponder(field)
                // Menu tracking configures the editor again after the cell does.
                field.currentEditor()?.drawsBackground = false
                field.currentEditor()?.backgroundColor = .clear
                self.focusTimer = nil
            }
        }
        focusTimer = timer
        RunLoop.main.add(timer, forMode: .eventTracking)
        RunLoop.main.add(timer, forMode: .common)
    }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        refreshMaterial()
    }
    @objc private func refreshMaterial() { needsDisplay = true }
    override func updateLayer() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let reduceTransparency = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
            pill.layer?.backgroundColor =
                (reduceTransparency ? NSColor.controlBackgroundColor : NSColor.labelColor.withAlphaComponent(0.075))
                .cgColor
        }
    }
}

extension NSMenu {
    @objc fileprivate func loaf_context(
        _ menu: NSMenu, event: NSEvent?, view: NSView?, font: NSFont?, asynchronous: Bool, completion: AnyObject?
    ) {
        SearchableContextMenus.prepare(menu, for: event)
        loaf_context(
            menu, event: event, view: view, font: font,
            asynchronous: asynchronous, completion: completion)
    }
    @objc fileprivate func loaf_context(
        _ menu: NSMenu, event: NSEvent?, view: NSView?, font: NSFont?, completion: AnyObject?
    ) {
        SearchableContextMenus.prepare(menu, for: event)
        loaf_context(
            menu, event: event, view: view, font: font,
            completion: completion)
    }
    @objc fileprivate func loaf_context(_ menu: NSMenu, event: NSEvent?, view: NSView?, font: NSFont?) {
        SearchableContextMenus.prepare(menu, for: event)
        loaf_context(menu, event: event, view: view, font: font)
    }
    @objc fileprivate func loaf_popUp(positioning item: NSMenuItem?, at point: NSPoint, in view: NSView?) -> Bool {
        guard item == nil, SearchableContextMenus.isContextEvent, SearchableContextMenus.prepare(self) != nil
        else {
            return loaf_popUp(positioning: item, at: point, in: view)
        }
        defer { SearchableContextMenus.finish(self) }
        return loaf_popUp(positioning: item, at: point, in: view)
    }
    @objc fileprivate class func loaf_popUpContextMenu(_ menu: NSMenu, with event: NSEvent, for view: NSView) {
        SearchableContextMenus.prepare(menu, for: event)
        loaf_popUpContextMenu(menu, with: event, for: view)
    }
    @objc fileprivate class func loaf_popUpContextMenu(
        _ menu: NSMenu, with event: NSEvent, for view: NSView, withFont font: NSFont?
    ) {
        SearchableContextMenus.prepare(menu, for: event)
        loaf_popUpContextMenu(menu, with: event, for: view, withFont: font)
    }
}
