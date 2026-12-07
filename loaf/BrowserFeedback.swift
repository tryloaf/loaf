import AppKit
import Combine
import CoreImage
import SwiftUI

struct BrowserNotice: Identifiable {
    enum Kind { case zoom, favorite, pointer, copied, status, info, popupBlocked }
    let id: UUID
    let kind: Kind
    let icon: LoafIcon
    let text: String
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil
    var prefersAddressBar: Bool {
        action == nil && (kind == .zoom || kind == .favorite || kind == .copied || kind == .status)
    }
    func floats(sidebarVisible: Bool, topBarVisible: Bool) -> Bool {
        !topBarVisible && (!prefersAddressBar || !sidebarVisible)
    }
    var numericValue: Double? {
        guard kind == .zoom else { return nil }
        return Double(text.filter { $0.isNumber || $0 == "." })
    }
}

@MainActor final class BrowserFeedback: ObservableObject {
    @Published private(set) var notice: BrowserNotice?
    private var expiry: Task<Void, Never>?
    func show(_ kind: BrowserNotice.Kind, icon: LoafIcon, text: String, duration: Duration = .seconds(2),
        actionTitle: String? = nil, action: (() -> Void)? = nil) {
        expiry?.cancel()
        let id = notice?.id ?? UUID()
        notice = BrowserNotice(id: id, kind: kind, icon: icon, text: text, actionTitle: actionTitle, action: action)
        expiry = Task { [weak self] in
            do { try await Task.sleep(for: duration) } catch { return }
            guard !Task.isCancelled, self?.notice?.id == id else { return }
            self?.notice = nil
        }
    }
    func performAction() {
        guard let action = notice?.action else { return }
        clear()
        action()
    }
    func handleShortcut(_ event: NSEvent) -> Bool {
        guard event.type == .keyDown, !event.isARepeat, event.keyCode == 40,
            event.modifierFlags.intersection([.command, .shift, .option, .control]) == [.command, .shift],
            notice?.kind == .popupBlocked, notice?.action != nil else { return false }
        performAction()
        return true
    }
    func clear() {
        expiry?.cancel()
        expiry = nil
        notice = nil
    }
    deinit { expiry?.cancel() }
}

struct AddressFeedback<Content: View>: View {
    @ObservedObject var feedback: BrowserFeedback
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let activate: () -> Void
    var horizontalInset: CGFloat = 8
    var includesFloatingNotices = false
    @ViewBuilder let content: () -> Content
    private var notice: BrowserNotice? {
        guard let notice = feedback.notice, includesFloatingNotices || notice.prefersAddressBar else { return nil }
        return notice
    }
    var body: some View {
        ZStack(alignment: .leading) {
            content().opacity(notice == nil ? 1 : 0)
                .blur(radius: reduceMotion || notice == nil ? 0 : 4)
                .offset(y: reduceMotion || notice == nil ? 0 : 8)
                .allowsHitTesting(notice == nil).accessibilityHidden(notice != nil)
                .animation(reduceMotion ? nil : .smooth(duration: 0.18), value: notice != nil)
            if let notice = notice {
                HStack(spacing: 6) {
                    Button(action: {
                        if notice.action != nil { feedback.performAction() } else { activate() }
                    }) {
                        HStack(spacing: 8) {
                            GolzheimIcon(icon: notice.icon, size: 12)
                            if let value = notice.numericValue {
                                HStack(spacing: 4) {
                                    Text("zoom ·")
                                    Text("\(Int(value))%").monospacedDigit()
                                        .contentTransition(reduceMotion ? .identity : .numericText(value: value))
                                        .animation(reduceMotion ? nil : .snappy(duration: 0.22), value: value)
                                }.font(.system(size: 12)).lineLimit(1)
                            } else {
                                Text(notice.text).font(.system(size: 12)).lineLimit(1)
                                    .contentTransition(reduceMotion ? .identity : .opacity)
                                    .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: notice.text)
                            }
                            Spacer(minLength: 0)
                            if let title = notice.actionTitle, notice.action != nil {
                                Text(title).font(.system(size: 11, weight: .medium)).fixedSize()
                            }
                        }.padding(.horizontal, horizontalInset).frame(maxWidth: .infinity, maxHeight: .infinity)
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain)
                        .accessibilityLabel(notice.text + (notice.actionTitle.map { ", " + $0 } ?? ", address bar"))
                    if !notice.prefersAddressBar {
                        Button {
                            feedback.clear()
                        } label: {
                            GolzheimIcon(icon: .close, size: 10)
                        }
                        .buttonStyle(.plain).padding(.trailing, horizontalInset).accessibilityLabel(
                            "dismiss notification")
                    }
                }.id(notice.id)
                    .transition(
                        reduceMotion
                            ? .opacity
                            : .asymmetric(
                                insertion: .modifier(
                                    active: AddressNoticeMotion(y: -8, blur: 4, opacity: 0),
                                    identity: AddressNoticeMotion(y: 0, blur: 0, opacity: 1)),
                                removal: .modifier(
                                    active: AddressNoticeMotion(y: -8, blur: 4, opacity: 0),
                                    identity: AddressNoticeMotion(y: 0, blur: 0, opacity: 1)))
                    )
            }
        }.clipped().animation(
            reduceMotion ? .easeOut(duration: 0.1) : .smooth(duration: 0.18), value: notice?.id)
    }
}

private struct AddressNoticeMotion: ViewModifier {
    let y: CGFloat
    let blur: CGFloat
    let opacity: Double
    func body(content: Content) -> some View {
        content.opacity(opacity).blur(radius: blur).offset(y: y)
    }
}

@MainActor enum LoafHaptics {
    static func perform(_ pattern: NSHapticFeedbackManager.FeedbackPattern = .alignment, enabled: Bool) {
        guard enabled, NSApp.isActive else { return }
        NSHapticFeedbackManager.defaultPerformer.perform(pattern, performanceTime: .now)
    }
}

struct BrowserNotificationToast: NSViewRepresentable {
    @AppStorage(InterfaceIcons.preferenceKey) private var iconStyle = "loaf"
    @ObservedObject var feedback: BrowserFeedback
    var enabled = true
    var sidebarVisible = false
    var topBarVisible = false
    var transparency: Double = 0
    var tint: Color = .accentColor
    var topInset: CGFloat = 12
    var trailingInset: CGFloat = 12
    @Environment(\.self) private var environment
    func makeNSView(context: Context) -> Container { Container() }
    func updateNSView(_ view: Container, context: Context) {
        _ = iconStyle
        view.configure(
            notice: enabled
                && feedback.notice?.floats(sidebarVisible: sidebarVisible, topBarVisible: topBarVisible) == true
                ? feedback.notice : nil,
            environment: environment, transparency: transparency, tint: NSColor(tint),
            topInset: topInset, trailingInset: trailingInset, dismiss: { feedback.clear() })
    }
    static func dismantleNSView(_ view: Container, coordinator: ()) { view.stopMotion() }

    final class Container: NSView {
        let host = BrowserNotificationCardView()
        let surface = NSView()
        private var shown = false
        private var text: String?
        private var topInset: CGFloat = 0
        private var trailingInset: CGFloat = 12
        private var reduceMotion = false
        private var pendingEntry = false
        private var pendingUpdate = false
        private var link: CADisplayLink?
        private var started: CFTimeInterval = 0
        private var duration: CFTimeInterval = 0.24
        private var offset: CGFloat = 0
        private var startOffset: CGFloat = 0
        private var targetOffset: CGFloat = 0
        private var startOpacity: CGFloat = 0
        private var targetOpacity: CGFloat = 1
        private var blur: CGFloat = 0
        private var startBlur: CGFloat = 0
        private var targetBlur: CGFloat = 0
        private lazy var motionFilter = CIFilter(name: "CIGaussianBlur")
        private final class TickTarget: NSObject {
            weak var view: Container?
            init(_ view: Container) { self.view = view }
            @objc func update(_ sender: CADisplayLink) {
                if let view { view.tick() } else { sender.invalidate() }
            }
        }
        override var isFlipped: Bool { true }
        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            layer?.masksToBounds = true
            surface.wantsLayer = true
            surface.isHidden = true
            surface.addSubview(host)
            addSubview(surface)
        }
        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
        func stopMotion() {
            link?.invalidate()
            link = nil
        }
        deinit { link?.invalidate() }
        func configure(
            notice: BrowserNotice?, environment: EnvironmentValues, transparency: Double = 0, tint: NSColor = .controlAccentColor,
            topInset: CGFloat, trailingInset: CGFloat, dismiss: @escaping () -> Void
        ) {
            self.topInset = topInset
            self.trailingInset = trailingInset
            reduceMotion = environment.accessibilityReduceMotion
            if let notice {
                pendingEntry = pendingEntry || !shown
                pendingUpdate = pendingUpdate || (shown && text != notice.text)
                shown = true
                text = notice.text
                host.configure(
                    notice: notice, dark: environment.colorScheme == .dark, transparency: transparency, tint: tint,
                    reduceTransparency: environment.accessibilityReduceTransparency, dismiss: dismiss)
                surface.isHidden = false
                needsLayout = true
            } else if shown {
                shown = false
                pendingEntry = false
                pendingUpdate = false
                animate(entering: false)
            }
        }
        override func layout() {
            super.layout()
            guard !surface.isHidden, shown else { return }
            let size = host.fittingSize
            surface.frame = NSRect(
                x: max(0, bounds.width - trailingInset - size.width),
                y: topInset + offset, width: size.width, height: size.height)
            host.frame = NSRect(origin: .zero, size: size)
            host.layoutSubtreeIfNeeded()
            if pendingEntry { animate(entering: true) } else if pendingUpdate { animate(entering: true, update: true) }
            pendingEntry = false
            pendingUpdate = false
        }
        private func animate(entering: Bool, update: Bool = false) {
            stopMotion()
            if entering {
                if update {
                    surface.alphaValue = 0.55
                    blur = reduceMotion ? 0 : 3
                } else if surface.alphaValue == 1 || surface.isHidden {
                    offset = reduceMotion ? 0 : -8
                    blur = reduceMotion ? 0 : 4
                    surface.alphaValue = 0
                }
            }
            startOffset = offset
            targetOffset = entering || reduceMotion ? 0 : -8
            startBlur = reduceMotion ? 0 : blur
            targetBlur = entering || reduceMotion ? 0 : 4
            startOpacity = surface.alphaValue
            targetOpacity = entering ? 1 : 0
            duration = reduceMotion ? 0.1 : entering ? 0.18 : 0.16
            started = CACurrentMediaTime()
            position(offset: offset, opacity: startOpacity, blur: startBlur)
            let link = displayLink(target: TickTarget(self), selector: #selector(TickTarget.update(_:)))
            self.link = link
            link.add(to: .main, forMode: .common)
        }
        private func position(offset: CGFloat, opacity: CGFloat, blur: CGFloat) {
            self.offset = offset
            self.blur = max(0, blur)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            surface.setFrameOrigin(NSPoint(x: surface.frame.minX, y: topInset + offset))
            surface.alphaValue = opacity
            if self.blur > 0, let motionFilter {
                surface.layerUsesCoreImageFilters = true
                motionFilter.setValue(self.blur, forKey: kCIInputRadiusKey)
                surface.contentFilters = [motionFilter]
            } else {
                surface.contentFilters = []
                surface.layerUsesCoreImageFilters = false
            }
            CATransaction.commit()
        }
        private func tick() {
            let progress = min(1, max(0, (CACurrentMediaTime() - started) / duration))
            let eased =
                progress >= 1 || reduceMotion
                ? progress : Spring.smooth(duration: duration).value(target: 1.0, time: progress * duration)
            let blurProgress = min(1, max(0, (CACurrentMediaTime() - started) / 0.1))
            let blurEased = 1 - pow(1 - blurProgress, 3)
            position(
                offset: reduceMotion ? 0 : startOffset + (targetOffset - startOffset) * eased,
                opacity: startOpacity + (targetOpacity - startOpacity) * eased,
                blur: reduceMotion ? 0 : startBlur + (targetBlur - startBlur) * blurEased)
            if progress >= 1 {
                stopMotion()
                if !shown {
                    surface.isHidden = true
                    surface.contentFilters = []
                    surface.layerUsesCoreImageFilters = false
                    host.clear()
                    text = nil
                }
            }
        }
        override func hitTest(_ point: NSPoint) -> NSView? {
            guard shown, !surface.isHidden else { return nil }
            let local = convert(point, from: superview)
            guard surface.frame.contains(local) else { return nil }
            let hit = super.hitTest(point)
            return hit === self ? nil : hit
        }
        override func setFrameSize(_ newSize: NSSize) {
            super.setFrameSize(newSize)
            needsLayout = true
        }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window == nil { stopMotion() }
        }
    }
}

final class BrowserNotificationCardView: NSView {
    let label = NSTextField(wrappingLabelWithString: "")
    let backdrop = NSVisualEffectView()
    let fill = NSView()
    private let icon = NSImageView()
    let dismissButton = NSButton()
    let actionButton = NSButton()
    private var dismiss: (() -> Void)?
    private var action: (() -> Void)?
    private var displayedText: String?
    private var displayedIcon: LoafIcon?
    private var displayedSystemIcons: Bool?
    private var measuredSize = NSSize.zero
    private var textWidth: CGFloat = 0
    private var textHeight: CGFloat = 0
    override var isFlipped: Bool { true }
    override var fittingSize: NSSize { measuredSize }
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = 12
        layer?.cornerCurve = .continuous
        layer?.borderWidth = 1
        layer?.shadowOpacity = 0.1
        layer?.shadowRadius = 8
        layer?.shadowOffset = CGSize(width: 0, height: -2)
        backdrop.material = .popover
        backdrop.blendingMode = .withinWindow
        backdrop.state = .active
        backdrop.wantsLayer = true
        backdrop.layer?.cornerRadius = 12
        backdrop.layer?.cornerCurve = .continuous
        backdrop.layer?.masksToBounds = true
        backdrop.setAccessibilityElement(false)
        fill.wantsLayer = true
        fill.layer?.cornerRadius = 12
        fill.layer?.cornerCurve = .continuous
        fill.setAccessibilityElement(false)
        addSubview(backdrop)
        addSubview(fill)
        label.isSelectable = false
        label.maximumNumberOfLines = 0
        label.cell?.wraps = true
        label.cell?.isScrollable = false
        label.cell?.lineBreakMode = .byWordWrapping
        icon.imageScaling = .scaleProportionallyUpOrDown
        icon.contentTintColor = .secondaryLabelColor
        icon.setAccessibilityElement(false)
        dismissButton.isBordered = false
        dismissButton.imagePosition = .imageOnly
        dismissButton.image =
            InterfaceIcons.image(.close, size: 9)
            ?? NSImage(systemSymbolName: "xmark", accessibilityDescription: nil)
        dismissButton.contentTintColor = .secondaryLabelColor
        dismissButton.focusRingType = .none
        dismissButton.target = self
        dismissButton.action = #selector(dismissNotice)
        dismissButton.setAccessibilityLabel("dismiss notification")
        addSubview(icon)
        addSubview(label)
        addSubview(dismissButton)
        actionButton.isBordered = false
        actionButton.font = .systemFont(ofSize: 12, weight: .medium)
        actionButton.alignment = .left
        actionButton.target = self
        actionButton.action = #selector(performNoticeAction)
        actionButton.isHidden = true
        addSubview(actionButton)
        setAccessibilityElement(false)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    func configure(
        notice: BrowserNotice, dark: Bool, transparency: Double = 0, tint: NSColor = .controlAccentColor,
        reduceTransparency: Bool = false, dismiss: @escaping () -> Void
    ) {
        self.dismiss = dismiss
        action = notice.action
        let measure = displayedText != notice.text || actionButton.isHidden != (action == nil)
        actionButton.isHidden = action == nil
        let actionTitle = (notice.actionTitle ?? "open") + "  ⇧⌘K"
        if actionButton.title != actionTitle { actionButton.title = actionTitle }
        actionButton.setAccessibilityLabel(notice.actionTitle ?? "open")
        actionButton.setAccessibilityHelp("Command-Shift-K")
        actionButton.contentTintColor = .labelColor
        let appearanceName: NSAppearance.Name = dark ? .darkAqua : .aqua
        if appearance?.name != appearanceName { appearance = NSAppearance(named: appearanceName) }
        if displayedIcon != notice.icon || displayedSystemIcons != InterfaceIcons.usesSystem {
            displayedIcon = notice.icon
            displayedSystemIcons = InterfaceIcons.usesSystem
            dismissButton.image = InterfaceIcons.image(.close, size: 9)
            icon.image =
                InterfaceIcons.image(notice.icon, size: 13)
                ?? NSImage(systemSymbolName: notice.icon.fallback, accessibilityDescription: nil)
        }
        if measure {
            displayedText = notice.text
            let paragraph = NSMutableParagraphStyle()
            paragraph.lineBreakMode = .byWordWrapping
            paragraph.lineSpacing = 2
            let text = NSAttributedString(
                string: notice.text,
                attributes: [
                    .font: NSFont.systemFont(ofSize: 12), .foregroundColor: NSColor.labelColor,
                    .paragraphStyle: paragraph,
                ])
            label.setAccessibilityLabel(notice.text)
            label.attributedStringValue = text

            textWidth = min(309, max(action == nil ? 1 : 180, ceil(text.size().width) + 4))
            let measured = text.boundingRect(
                with: NSSize(width: max(1, textWidth - 4), height: 100_000),
                options: [.usesLineFragmentOrigin, .usesFontLeading])
            let cellHeight =
                label.cell?.cellSize(
                    forBounds: NSRect(x: 0, y: 0, width: textWidth, height: 100_000)
                ).height ?? 0
            textHeight = ceil(max(measured.height, cellHeight))
            measuredSize = NSSize(width: 71 + textWidth, height: max(32, textHeight + 16 + (action == nil ? 0 : 27)))
            needsLayout = true
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let opacity = ProfileTransparency.opacity(max(0.65, transparency), reduceTransparency: reduceTransparency)
        backdrop.isHidden = opacity == 1
        let base = NSColor(white: dark ? 0.16 : 0.97, alpha: 1)
        let color = base.blended(withFraction: 0.06, of: tint) ?? base
        fill.layer?.backgroundColor = color.withAlphaComponent(opacity).cgColor
        layer?.borderColor = (dark ? NSColor.white : NSColor.black).withAlphaComponent(dark ? 0.12 : 0.07).cgColor
        CATransaction.commit()
    }
    func clear() {
        dismiss = nil
        action = nil
        actionButton.isHidden = true
        label.stringValue = ""
        displayedText = nil
        measuredSize = .zero
    }
    override func layout() {
        super.layout()
        backdrop.frame = bounds
        fill.frame = bounds
        icon.frame = NSRect(x: 12, y: 9, width: 15, height: 15)
        label.frame = NSRect(x: 35, y: 8, width: textWidth, height: textHeight)
        dismissButton.frame = NSRect(x: bounds.width - 28, y: 8, width: 16, height: 16)
        actionButton.frame = NSRect(x: 35, y: textHeight + 13, width: textWidth, height: 20)
        layer?.shadowPath = RoundedRectangle(cornerRadius: 12, style: .continuous).path(in: bounds).cgPath
    }
    @objc private func dismissNotice() { dismiss?() }
    @objc private func performNoticeAction() {
        let callback = action
        dismiss?()
        callback?()
    }
}
