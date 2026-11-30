import AppKit
import ObjectiveC.runtime

@MainActor enum NativeControlHooks {
    static func matches(_ type: AnyClass, _ selector: Selector, arguments: [String], result: String = "v") -> Bool {
        guard let method = class_getInstanceMethod(type, selector),
            method_getNumberOfArguments(method) == arguments.count
        else { return false }
        let returned = method_copyReturnType(method)
        defer { free(returned) }
        guard String(cString: returned) == result else { return false }
        for (index, expected) in arguments.enumerated() {
            guard let value = method_copyArgumentType(method, UInt32(index)) else { return false }
            let actual = String(cString: value)
            free(value)
            guard actual == expected || expected == "B" && actual == "c" else { return false }
        }
        return true
    }
    static func exchange(_ type: AnyClass, _ original: Selector, _ replacement: Selector) {
        guard let old = class_getInstanceMethod(type, original), let new = class_getInstanceMethod(type, replacement)
        else { return }
        if class_addMethod(type, original, method_getImplementation(new), method_getTypeEncoding(new)) {
            class_replaceMethod(type, replacement, method_getImplementation(old), method_getTypeEncoding(old))
        } else {
            method_exchangeImplementations(old, new)
        }
    }
}

@MainActor enum SelectedValuePickerSizing {
    private static var installed = false
    static func install() {
        guard !installed else { return }
        installed = true
        NativeControlHooks.exchange(
            NSPopUpButton.self, #selector(getter: NSView.intrinsicContentSize),
            #selector(NSPopUpButton.loaf_intrinsicContentSize))
        NativeControlHooks.exchange(
            NSPopUpButtonCell.self, #selector(getter: NSCell.cellSize), #selector(NSPopUpButtonCell.loaf_cellSize))
        NativeControlHooks.exchange(
            NSPopUpButton.self, #selector(NSPopUpButton.select(_:)), #selector(NSPopUpButton.loaf_select(_:)))
        NativeControlHooks.exchange(
            NSPopUpButton.self, #selector(NSPopUpButton.selectItem(at:)), #selector(NSPopUpButton.loaf_selectItem(at:)))
    }
    static func width(_ original: CGFloat, cell: NSPopUpButtonCell) -> CGFloat {
        guard !cell.pullsDown, let selected = cell.selectedItem, !cell.itemArray.isEmpty else { return original }
        let font = cell.font ?? NSFont.systemFont(ofSize: NSFont.systemFontSize(for: cell.controlSize))
        func width(_ item: NSMenuItem) -> CGFloat {
            let text = item.attributedTitle ?? NSAttributedString(string: item.title, attributes: [.font: font])
            return ceil(text.size().width) + (item.image == nil ? 0 : 20)
        }
        let longest = cell.itemArray.filter { !$0.isSeparatorItem }.map(width).max() ?? 0
        let chrome = max(24, original - longest)
        return min(260, max(chrome, width(selected) + chrome))
    }
}

extension NSPopUpButton {
    @objc fileprivate func loaf_intrinsicContentSize() -> NSSize {
        var size = loaf_intrinsicContentSize()
        if let cell = cell as? NSPopUpButtonCell {
            size.width = SelectedValuePickerSizing.width(size.width, cell: cell)
        }
        return size
    }
    @objc fileprivate func loaf_select(_ item: NSMenuItem?) {
        loaf_select(item)
        invalidateIntrinsicContentSize()
    }
    @objc fileprivate func loaf_selectItem(at index: Int) {
        loaf_selectItem(at: index)
        invalidateIntrinsicContentSize()
    }
}
extension NSPopUpButtonCell {
    @objc fileprivate func loaf_cellSize() -> NSSize {
        var size = loaf_cellSize()
        size.width = SelectedValuePickerSizing.width(size.width, cell: self)
        return size
    }
}
