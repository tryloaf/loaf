import AppKit
import SwiftUI

@MainActor final class PointerHoverTracker {
    static let shared = PointerHoverTracker()
    private final class Target {
        weak var view: NSView?
        var changed: (Bool) -> Void
        var inside = false
        private var initialized = false
        init(view: NSView, changed: @escaping (Bool) -> Void) {
            self.view = view
            self.changed = changed
        }
        func update(_ value: Bool, force: Bool = false) {
            guard force || !initialized || inside != value else { return }
            initialized = true
            inside = value
            changed(value)
        }
    }
    private var targets: [ObjectIdentifier: Target] = [:]
    private var retiredTargets: [Target] = []
    private var timer: Timer?
    private var monitor: Any?
    private var observers: [NSObjectProtocol] = []
    private var trackingMenus = Set<ObjectIdentifier>()
    private var samplePending = false
    var pointerLocation: () -> NSPoint = { NSEvent.mouseLocation }
    var isSampling: Bool { timer != nil }

    private init() {
        monitor = NSEvent.addLocalMonitorForEvents(matching: [
            .mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged, .scrollWheel,
        ]) { [weak self] event in
            MainActor.assumeIsolated { self?.sample() }
            return event
        }
        for name in [
            NSApplication.didBecomeActiveNotification, NSApplication.willResignActiveNotification,
            NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification,
            NSWindow.didMiniaturizeNotification, NSWindow.didDeminiaturizeNotification, NSWindow.willCloseNotification,
        ] {
            observers.append(
                NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated {
                        if name == NSApplication.didBecomeActiveNotification
                            || name == NSApplication.willResignActiveNotification
                        {
                            self?.trackingMenus.removeAll()
                        }
                        self?.scheduleSample()
                    }
                })
        }
        for name in [NSMenu.didBeginTrackingNotification, NSMenu.didEndTrackingNotification] {
            observers.append(
                NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                    MainActor.assumeIsolated {
                        guard let self, let menu = note.object as? NSMenu else { return }
                        if name == NSMenu.didBeginTrackingNotification {
                            self.trackingMenus.insert(ObjectIdentifier(menu))
                        } else {
                            self.trackingMenus.remove(ObjectIdentifier(menu))
                        }
                        self.scheduleSample()
                    }
                })
        }
    }
    func observe(_ view: NSView, changed: @escaping (Bool) -> Void) {
        let id = ObjectIdentifier(view)
        if let target = targets[id] {
            target.changed = changed
        } else {
            targets[id] = Target(view: view, changed: changed)
        }
        scheduleSample()
    }
    func remove(_ view: NSView) {
        guard let target = targets.removeValue(forKey: ObjectIdentifier(view)) else { return }
        retiredTargets.append(target)
        scheduleSample()
    }
    func scheduleSample() {
        guard !samplePending else { return }
        samplePending = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.samplePending = false
            self.sample()
        }
    }
    private func eligible(_ window: NSWindow) -> Bool {
        guard NSApp.isActive, trackingMenus.isEmpty, window.isVisible, !window.isMiniaturized else { return false }
        var owner: NSWindow? = window
        while let current = owner {
            if current.isKeyWindow { return true }
            owner = current.parent
        }
        return false
    }
    private func contains(_ view: NSView, point: NSPoint, frontWindow: Int) -> Bool {
        guard let window = view.window, window.windowNumber == frontWindow, eligible(window),
            !view.isHiddenOrHasHiddenAncestor,
            view.alphaValue > 0.01
        else { return false }
        let local = view.convert(window.convertPoint(fromScreen: point), from: nil)
        return view.bounds.intersection(view.visibleRect).contains(local)
    }
    func refresh(_ view: NSView) { scheduleSample() }
    func sample() {
        let retired = retiredTargets
        retiredTargets = []
        for target in retired { target.update(false) }
        let point = pointerLocation()
        let frontWindow =
            NSWindow.windowNumbers(options: [])?.compactMap {
                NSApp.window(withWindowNumber: $0.intValue)
            }.first {
                $0.isVisible && !$0.isMiniaturized && !$0.ignoresMouseEvents && $0.frame.contains(point)
            }?.windowNumber ?? -1
        var hasVisibleTargets = false
        var updates: [(Target, Bool)] = []
        for (id, target) in Array(targets) {
            guard let view = target.view else {
                targets.removeValue(forKey: id)
                continue
            }
            if let window = view.window, eligible(window) { hasVisibleTargets = true }
            updates.append((target, contains(view, point: point, frontWindow: frontWindow)))
        }
        for (target, inside) in updates where !inside { target.update(false) }
        for (target, inside) in updates where inside { target.update(true, force: !retired.isEmpty) }
        if hasVisibleTargets, timer == nil {
            let tick = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.sample() }
            }
            tick.tolerance = 0.006
            RunLoop.main.add(tick, forMode: .common)
            timer = tick
        } else if !hasVisibleTargets {
            timer?.invalidate()
            timer = nil
        }
    }
}

class PointerHoverView: NSView {
    var changed: ((Bool) -> Void)?
    private var tracking: NSTrackingArea?
    override init(frame: NSRect) {
        super.init(frame: frame)
        clipsToBounds = true
    }
    required init?(coder: NSCoder) {
        super.init(coder: coder)
        clipsToBounds = true
    }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    func hoverDidChange(_ inside: Bool) { changed?(inside) }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            PointerHoverTracker.shared.remove(self)
        } else {
            PointerHoverTracker.shared.observe(self) { [weak self] in self?.hoverDidChange($0) }
        }
    }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if tracking == nil {
            let area = NSTrackingArea(
                rect: .zero, options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: self)
            addTrackingArea(area)
            tracking = area
        }
        PointerHoverTracker.shared.scheduleSample()
    }
    override func mouseEntered(with event: NSEvent) { PointerHoverTracker.shared.refresh(self) }
    override func mouseExited(with event: NSEvent) { PointerHoverTracker.shared.refresh(self) }
    override func layout() {
        super.layout()
        PointerHoverTracker.shared.scheduleSample()
    }
}

private struct PointerHoverAnchor: NSViewRepresentable {
    let changed: (Bool) -> Void
    func makeNSView(context: Context) -> PointerHoverView { PointerHoverView() }
    func updateNSView(_ view: PointerHoverView, context: Context) {
        view.changed = changed
        PointerHoverTracker.shared.scheduleSample()
    }
    static func dismantleNSView(_ view: PointerHoverView, coordinator: ()) { PointerHoverTracker.shared.remove(view) }
}
extension View {
    func pointerHover(_ changed: @escaping (Bool) -> Void) -> some View {
        background(PointerHoverAnchor(changed: changed).accessibilityHidden(true))
    }
}
