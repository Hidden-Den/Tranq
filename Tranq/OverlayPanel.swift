import SwiftUI
import AppKit
import Combine

/// Панель окошка вместе с запасом на тень выходит за край экрана, и AppKit сдвинул бы её обратно.
private final class OverlayPanel: NSPanel {
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

/// Показывает окошко диктовки на экране: место, появление и исчезание. Только с главного потока.
final class OverlayPanelManager: OverlayPresenting {
    static let shared = OverlayPanelManager()

    private static let fadeDuration = 0.22
    /// На столько окошко сдвигается при появлении: сверху выезжает вниз, снизу вверх.
    private static let slide: CGFloat = 8

    private var panel: NSPanel?
    private var isShown = false
    /// Растёт при каждом показе и скрытии: запоздавший `orderOut` не уберёт показанное заново окошко.
    private var generation = 0
    private var subscriptions: Set<AnyCancellable> = []

    private init() {
        NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
            .sink { [weak self] _ in self?.relocate() }
            .store(in: &subscriptions)
        // Новое значение публикуется до записи в свойство, поэтому пересчёт на следующем обороте
        AppPreferences.shared.$overlayPosition.dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.relocate() }
            .store(in: &subscriptions)
    }

    func show() {
        guard !isShown else {
            // Новая запись поверх прошлого итога: человек мог перейти на другой экран
            panel?.appearance = NSApp.effectiveAppearance
            relocate()
            panel?.orderFrontRegardless()
            return
        }
        // Экранов может не быть, пока мониторы переключаются: тогда окошко не считается показанным
        guard let origin = panelOrigin() else { return }
        isShown = true
        generation += 1
        let panel = existingOrNewPanel()
        // Тема могла смениться, пока панель жила скрытой.
        panel.appearance = NSApp.effectiveAppearance

        let shift = slideOffset()
        panel.alphaValue = 0
        panel.setFrameOrigin(NSPoint(x: origin.x, y: origin.y + shift))
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = Self.fadeDuration
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().alphaValue = 1
            panel.animator().setFrameOrigin(origin)
        }
    }

    func hide() {
        guard isShown, let panel else { return }
        isShown = false
        generation += 1
        let hiddenAt = generation
        let shift = slideOffset()
        let origin = panel.frame.origin
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = Self.fadeDuration
            context.timingFunction = CAMediaTimingFunction(name: .easeIn)
            panel.animator().alphaValue = 0
            panel.animator().setFrameOrigin(NSPoint(x: origin.x, y: origin.y + shift))
        }) { [weak self] in
            guard self?.generation == hiddenAt else { return }
            panel.orderOut(nil)
        }
    }

    func relocate() {
        guard isShown, let panel, let origin = panelOrigin() else { return }
        // Через аниматор: прямой сдвиг не отменяет идущее появление, и оно вернуло бы окошко на прежнее место
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0
            panel.animator().setFrameOrigin(origin)
        }
    }

    func keepFront() {
        guard isShown, let panel, !panel.isVisible else { return }
        panel.orderFrontRegardless()
    }

    private func slideOffset() -> CGFloat {
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { return 0 }
        return AppPreferences.shared.overlayPosition == .top ? Self.slide : -Self.slide
    }

    private func panelOrigin() -> NSPoint? {
        let window = MainActor.assumeIsolated { WindowHighlightManager.focusedWindowRect() }
        let screens = NSScreen.screens
        let index = OverlayPlacement.screenIndex(for: window, among: screens.map(\.frame))
        guard let screen = index.map({ screens[$0] }) ?? NSScreen.main ?? screens.first else { return nil }
        let hud = OverlayPlacement.hudRect(
            size: CGSize(width: OverlayMetrics.panelSize.width, height: OverlayMetrics.height),
            position: AppPreferences.shared.overlayPosition,
            screen: ScreenGeometry(frame: screen.frame, visibleFrame: screen.visibleFrame, notchHeight: screen.safeAreaInsets.top),
            window: index == nil ? nil : window
        )
        return NSPoint(x: hud.minX, y: hud.midY - OverlayMetrics.panelSize.height / 2)
    }

    private func existingOrNewPanel() -> NSPanel {
        if let panel { return panel }
        let panel = OverlayPanel(
            contentRect: NSRect(origin: .zero, size: OverlayMetrics.panelSize),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.level = .screenSaver
        panel.isFloatingPanel = true
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]

        let hostingView = NSHostingView(rootView: OverlayPanelContent(overlay: .shared))
        hostingView.wantsLayer = true
        hostingView.layer?.backgroundColor = NSColor.clear.cgColor
        hostingView.layer?.isOpaque = false
        panel.contentView = hostingView
        self.panel = panel
        return panel
    }
}

private struct OverlayPanelContent: View {
    @ObservedObject var overlay: DictationOverlay

    var body: some View {
        OverlayView(content: overlay.content)
            .frame(width: OverlayMetrics.panelSize.width, height: OverlayMetrics.panelSize.height)
    }
}
