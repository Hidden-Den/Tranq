import AppKit
import SwiftUI

/// Контроллер главного окна приложения.
/// Обеспечивает фоновую работу без закрытия процесса, скрытие в трей/строку статуса
/// и корректное восстановление окна при клике на иконку в Dock или строке меню.
final class MainWindowController: NSObject, NSWindowDelegate, ObservableObject {
    static let shared = MainWindowController()
    
    private(set) var mainWindow: NSWindow?
    private weak var originalDelegate: NSWindowDelegate?
    @Published var isWindowVisible: Bool = true

    /// Создаёт главное окно заново. После запуска при входе в систему окна нет вовсе:
    /// 22.12.2026 «Развернуть Tranq» четыре раза не сработало, помог только перезапуск.
    /// Действие отдаёт сцена строки меню, она живёт всегда.
    var openWindow: (() -> Void)?
    /// Что сделать, когда создаваемое окно появится: экран ещё не подписан на уведомления.
    private var onWindowReady: (() -> Void)?
    /// Окно уже создаётся: повторный вызов не открывает второе.
    private var isCreatingWindow = false

    /// Окно видно человеку сейчас. В отличие от `isWindowVisible`, который гаснет только при закрытии,
    /// учитывает свёрнутое окно и приложение, скрытое через ⌘H. Читается в момент запроса.
    var isMainWindowOnScreen: Bool {
        WindowPresence.isOnScreen(
            isVisible: mainWindow?.isVisible,
            isMiniaturized: mainWindow?.isMiniaturized ?? false,
            appIsHidden: NSApp.isHidden
        )
    }
    
    override init() {
        super.init()
    }
    
    /// Регистрирует главное окно приложения и подключает перехват закрытия.
    func register(window: NSWindow) {
        guard !(window is NSPanel),
              window.styleMask.contains(.titled),
              !window.className.contains("StatusBar") else { return }
        
        window.isReleasedWhenClosed = false
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.titlebarSeparatorStyle = .none
        window.styleMask.insert(.fullSizeContentView)
        window.isMovableByWindowBackground = true
        let isDark = (ThemeSettings.shared.current.nsAppearance ?? NSApp.effectiveAppearance).bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        window.backgroundColor = isDark ? .black : NSColor(hex: "#f1f1f2")
        
        if self.mainWindow !== window {
            self.mainWindow = window
            self.isWindowVisible = window.isVisible
            
            if window.delegate !== self {
                self.originalDelegate = window.delegate
                window.delegate = self
            }
        }

        if isCreatingWindow {
            isCreatingWindow = false
            let action = onWindowReady
            onWindowReady = nil
            // Новое окно выводится наверх тем же путём, что и готовое
            showMainWindow(then: action)
        }
    }
    
    /// Разворачивает главное окно на передний план и делает его активным. Если окна нет, создаёт его.
    /// `then` выполняется, когда окно на месте.
    func showMainWindow(then action: (() -> Void)? = nil) {
        DispatchQueue.main.async {
            NSApp.activate(ignoringOtherApps: true)
            
            let targetWindow: NSWindow? = {
                if let w = self.mainWindow { return w }
                if let w = NSApp.windows.first(where: {
                    !($0 is NSPanel) &&
                    $0.styleMask.contains(.titled) &&
                    !$0.className.contains("StatusBar")
                }) {
                    self.register(window: w)
                    return w
                }
                return nil
            }()
            
            guard let window = targetWindow else {
                guard let openWindow = self.openWindow else {
                    AppLogger.shared.error("Window", "Главное окно приложения не найдено")
                    return
                }
                // Повторный вызов без действия не стирает отложенный переход в настройки
                if let action { self.onWindowReady = action }
                guard !self.isCreatingWindow else { return }
                self.isCreatingWindow = true
                AppLogger.shared.info("Window", "Главного окна нет, создаётся новое")
                openWindow()
                // Окно не появилось: следующий вызов попробует снова
                DispatchQueue.main.asyncAfter(deadline: .now() + 3) { self.isCreatingWindow = false }
                return
            }
            
            if window.isMiniaturized {
                window.deminiaturize(nil)
            }
            
            window.setIsVisible(true)
            window.makeKeyAndOrderFront(nil)
            window.orderFrontRegardless()
            self.isWindowVisible = true
            action?()
        }
    }
    
    /// Скрывает главное окно без завершения работы приложения.
    func hideMainWindow() {
        if Thread.isMainThread {
            self.mainWindow?.orderOut(nil)
            self.isWindowVisible = false
        } else {
            DispatchQueue.main.async { [weak self] in
                self?.mainWindow?.orderOut(nil)
                self?.isWindowVisible = false
            }
        }
    }
    
    // MARK: - NSWindowDelegate
    
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if sender === mainWindow {
            hideMainWindow()
            return false
        }
        return originalDelegate?.windowShouldClose?(sender) ?? true
    }
    
    func windowDidBecomeKey(_ notification: Notification) {
        if let window = notification.object as? NSWindow, window === mainWindow {
            DispatchQueue.main.async {
                self.isWindowVisible = true
            }
        }
        originalDelegate?.windowDidBecomeKey?(notification)
    }
    
    func windowDidResignKey(_ notification: Notification) {
        originalDelegate?.windowDidResignKey?(notification)
    }
    
    override func responds(to aSelector: Selector!) -> Bool {
        if aSelector == #selector(windowShouldClose(_:)) ||
           aSelector == #selector(windowDidBecomeKey(_:)) ||
           aSelector == #selector(windowDidResignKey(_:)) {
            return true
        }
        if super.responds(to: aSelector) {
            return true
        }
        return originalDelegate?.responds(to: aSelector) ?? false
    }
    
    override func forwardingTarget(for aSelector: Selector!) -> Any? {
        if originalDelegate?.responds(to: aSelector) == true {
            return originalDelegate
        }
        return super.forwardingTarget(for: aSelector)
    }
}

/// Вспомогательное NSView для надежной фиксации окна без лишних циклов перерисовки SwiftUI.
final class WindowDetectorView: NSView {
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let window = self.window {
            MainWindowController.shared.register(window: window)
        }
    }
}

/// SwiftUI ViewModifier / Background для автоматической привязки NSWindow к MainWindowController.
struct WindowAccessor: NSViewRepresentable {
    func makeNSView(context: Context) -> WindowDetectorView {
        WindowDetectorView()
    }
    
    func updateNSView(_ nsView: WindowDetectorView, context: Context) {}
}
