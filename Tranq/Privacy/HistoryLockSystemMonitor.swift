import AppKit
import Combine

/// Системные входы замка: сон Mac, блокировка экрана, видимость главного окна и редкий таймер.
/// Только переводит события macOS в вызовы `HistoryLockCoordinator`, правил здесь нет.
@MainActor
final class HistoryLockSystemMonitor {
    /// Как часто проверять пятнадцать минут без окна. Таймер идёт только при открытой истории.
    static let tickInterval: TimeInterval = 30

    private let coordinator: HistoryLockCoordinator
    private let windowOnScreen: () -> Bool
    private let screenLockName: Notification.Name
    private var screenLock: ScreenLockObserver?
    private var observers: [NSObjectProtocol] = []
    private var cancellables: Set<AnyCancellable> = []
    private var timer: Timer?

    /// `screenLockName` подменяется в тестах: настоящее уведомление заперло бы и рабочую Tranq.
    init(coordinator: HistoryLockCoordinator,
         screenLockName: Notification.Name = ScreenLockObserver.lockedName,
         windowOnScreen: @escaping () -> Bool = { MainWindowController.shared.isMainWindowOnScreen }) {
        self.coordinator = coordinator
        self.screenLockName = screenLockName
        self.windowOnScreen = windowOnScreen
    }

    /// Звать после регистрации главного окна: сразу сообщает начальную видимость.
    func start() {
        guard observers.isEmpty else { return }
        let workspace = NSWorkspace.shared.notificationCenter
        observers.append(workspace.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.coordinator.noteSystemWillSleep() }
        })
        observers.append(workspace.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.coordinator.noteSystemDidWake() }
        })

        // Быстрая смена пользователя: экран этого сеанса закрыт, Mac не спит.
        observers.append(workspace.addObserver(forName: NSWorkspace.sessionDidResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.coordinator.noteScreenLocked() }
        })
        screenLock = ScreenLockObserver(name: screenLockName) { [weak self] in
            Task { @MainActor in self?.coordinator.noteScreenLocked() }
        }

        // Любое из этих событий может сменить видимость окна; сама видимость читается заново.
        let center = NotificationCenter.default
        let visibilityEvents: [Notification.Name] = [
            NSWindow.didMiniaturizeNotification,
            NSWindow.didDeminiaturizeNotification,
            NSWindow.didChangeOcclusionStateNotification,
            NSWindow.didBecomeKeyNotification,
            NSWindow.willCloseNotification,
            NSApplication.didHideNotification,
            NSApplication.didUnhideNotification,
            NSApplication.didBecomeActiveNotification,
        ]
        for name in visibilityEvents {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.reportVisibility() }
            })
        }
        // Закрытие окна идёт через orderOut без уведомления: его видно по флагу контроллера.
        MainWindowController.shared.$isWindowVisible
            .sink { [weak self] _ in Task { @MainActor in self?.reportVisibility() } }
            .store(in: &cancellables)

        coordinator.$state
            .sink { [weak self] state in Task { @MainActor in self?.updateTimer(for: state) } }
            .store(in: &cancellables)

        reportVisibility()
    }

    private func reportVisibility() {
        coordinator.noteWindowVisibility(windowOnScreen())
    }

    private func updateTimer(for state: HistoryLockState) {
        if state == .unlocked {
            guard timer == nil else { return }
            timer = Timer.scheduledTimer(withTimeInterval: Self.tickInterval, repeats: true) { [weak self] _ in
                Task { @MainActor in
                    self?.reportVisibility()
                    self?.coordinator.tick()
                }
            }
        } else {
            timer?.invalidate()
            timer = nil
        }
    }
}

/// Блокировка экрана. Публичного уведомления у macOS нет, это приходит всем программам сеанса.
/// Доставка сразу: по умолчанию macOS придерживает такие уведомления, пока программа не впереди,
/// а Tranq почти всегда в фоне.
final class ScreenLockObserver: NSObject {
    static let lockedName = Notification.Name("com.apple.screenIsLocked")

    private let onLock: () -> Void

    init(name: Notification.Name = lockedName, onLock: @escaping () -> Void) {
        self.onLock = onLock
        super.init()
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(locked), name: name, object: nil, suspensionBehavior: .deliverImmediately)
    }

    deinit { DistributedNotificationCenter.default().removeObserver(self) }

    @objc private func locked() { onLock() }
}
