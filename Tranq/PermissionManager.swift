import SwiftUI
import AVFoundation
import AppKit

/// Возвращает окно Tranq вперёд, когда доступ выдан. Без значка в Dock программа для macOS фоновая:
/// после системного запроса фокус к ней не возвращается, и через `⌘Tab` её не найти.
/// Только с главного потока.
final class PermissionReturn {
    private let interval: TimeInterval
    private let attempts: Int
    private let isWindowOpen: () -> Bool
    private let bringBack: () -> Void
    private var timer: Timer?

    init(interval: TimeInterval = 1, attempts: Int = 180,
         isWindowOpen: @escaping () -> Bool = { MainWindowController.shared.isMainWindowOnScreen },
         bringBack: @escaping () -> Void = { MainWindowController.shared.showMainWindow() }) {
        self.interval = interval
        self.attempts = attempts
        self.isWindowOpen = isWindowOpen
        self.bringBack = bringBack
    }

    /// Ждёт доступа, который выдают в системных настройках: о нём macOS не сообщает.
    /// Новое ожидание заменяет прежнее, через три минуты оно прекращается само.
    func wait(for isGranted: @escaping () -> Bool, onGranted: @escaping () -> Void = {}) {
        timer?.invalidate()
        var left = attempts
        timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] timer in
            left -= 1
            let granted = isGranted()
            if granted || left <= 0 { timer.invalidate() }
            guard granted else { return }
            onGranted()
            self?.now()
        }
    }

    /// Закрытое окно само не открывается.
    func now() {
        if isWindowOpen() { bringBack() }
    }
}

/// Чего не хватает диктовке прямо сейчас. Одна проверка на строку в окне и пункт меню.
/// `nil`, когда всё в порядке: постоянная надпись «готов» ничего не сообщает и только занимает место.
enum PermissionIssue: Equatable {
    case microphone
    case accessibility

    /// Доступ к вставке нужен, только если авто-вставка включена.
    static func current(isMicGranted: Bool, isAccessibilityGranted: Bool, autoPaste: Bool) -> PermissionIssue? {
        if !isMicGranted { return .microphone }
        if autoPaste && !isAccessibilityGranted { return .accessibility }
        return nil
    }

    var title: LocalizedStringKey {
        switch self {
        case .microphone: return "Нет доступа к микрофону"
        case .accessibility: return "Нет универсального доступа"
        }
    }

    func resolve() {
        switch self {
        case .microphone: PermissionManager.shared.resolveMicPermission()
        case .accessibility: PermissionManager.shared.requestAccessibilityPermission()
        }
    }
}

class PermissionManager: ObservableObject {
    static let shared = PermissionManager()
    
    @Published var isMicGranted: Bool = false
    @Published var isAccessibilityGranted: Bool = false
    
    @Published var onboardingCompleted: Bool = AppEnvironment.defaults.bool(forKey: "onboardingCompleted") {
        didSet {
            AppEnvironment.defaults.set(onboardingCompleted, forKey: "onboardingCompleted")
        }
    }
    
    private let windowReturn = PermissionReturn()

    var canContinue: Bool {
        return isMicGranted
    }
    
    init() {
        checkPermissions()
        if !isMicGranted {
            onboardingCompleted = false
        }
    }
    
    func checkPermissions() {
        let micStatus = AVCaptureDevice.authorizationStatus(for: .audio)
        self.isMicGranted = (micStatus == .authorized)
        self.isAccessibilityGranted = AXIsProcessTrusted()
    }

    // Асинхронная проверка — не блокирует главный поток системным IPC
    // (AXIsProcessTrusted может дёргать TCC-демон). Для didBecomeActive и таймера.
    func refreshPermissions() {
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let mic = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
            let ax = AXIsProcessTrusted()
            DispatchQueue.main.async {
                guard let self else { return }
                self.isMicGranted = mic
                self.isAccessibilityGranted = ax
            }
        }
    }
    
    func requestMicPermission() {
        AVCaptureDevice.requestAccess(for: .audio) { granted in
            DispatchQueue.main.async {
                self.isMicGranted = granted
                // И после отказа: иначе окно с объяснением остаётся позади
                self.windowReturn.now()
            }
        }
    }
    
    /// Запрашивает микрофон, а если в доступе уже отказано, открывает системные настройки:
    /// повторный запрос macOS молча отклонит, и пользователь останется без объяснения.
    func resolveMicPermission() {
        guard AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined else {
            checkPermissions()
            if !isMicGranted,
               let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone") {
                NSWorkspace.shared.open(url)
                windowReturn.wait(for: { AVCaptureDevice.authorizationStatus(for: .audio) == .authorized }) { [weak self] in self?.checkPermissions() }
            }
            return
        }
        requestMicPermission()
    }

    func requestAccessibilityPermission() {
        if AXIsProcessTrusted() {
            DispatchQueue.main.async {
                self.isAccessibilityGranted = true
            }
            return
        }
        
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true]
        let isTrusted = AXIsProcessTrustedWithOptions(options as CFDictionary)
        if isTrusted {
            DispatchQueue.main.async {
                self.isAccessibilityGranted = true
            }
            return
        }
        
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
        windowReturn.wait(for: { AXIsProcessTrusted() }) { [weak self] in self?.checkPermissions() }
    }
    
    func completeOnboarding() {
        DispatchQueue.main.async {
            self.onboardingCompleted = true
        }
    }
}
