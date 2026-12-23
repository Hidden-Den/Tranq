import SwiftUI
import AppKit
import Combine

class AppDelegate: NSObject, NSApplicationDelegate {
    /// Сон Mac, видимость окна и таймер замка истории.
    private var historyLockMonitor: HistoryLockSystemMonitor?
    /// Подписки на состояние замка: доступ нейронок к истории и правило лога.
    private var lockBindings: [AnyCancellable] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        AppPreferences.shared.applyActivationPolicy()
        // Замок встаёт до первой диктовки: хранилище и журнал сразу пишут конверты
        let historyLock = HistoryLockCoordinator.shared
        historyLockMonitor = HistoryLockSystemMonitor(coordinator: historyLock)
        // Первое значение применяется сразу, а сокет двери открывается ниже: ни один запрос
        // и ни одна строка лога не увидят замок без правил.
        let lockStates = historyLock.$state.eraseToAnyPublisher()
        // Пока читаются конверты после разблокировки, `dictations` закрыт: список ещё пуст, и ответ был бы ложным.
        let mcpStates = historyLock.$state
            .combineLatest(HistoryStore.shared.$isReadingNotes) { state, reading in
                state == .unlocked && reading ? HistoryLockState.locked : state
            }
            .eraseToAnyPublisher()
        lockBindings = [
            MCPAccess.shared.bindHistoryLock(to: mcpStates),
            AppLogger.shared.bindTranscriptRedaction(to: lockStates),
        ]
        let mic = PermissionManager.shared.isMicGranted
        let ax = PermissionManager.shared.isAccessibilityGranted
        AppLogger.shared.info("App", "Запуск Tranq",
                              details: "версия \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"), микрофон: \(mic), доступ AX: \(ax)")
        let hotKey = NativeHotKeyManager.shared
        hotKey.isExternalRecordingActive = {
            AudioCapture.shared.isRecording
        }
        hotKey.onEditModifierPressed = {
            // Вторым модификатор нажимают в начале записи; при остановке превращать уже нечего
            if AudioCapture.shared.isRecording { AudioCapture.shared.startEditing() }
        }
        hotKey.onHotKeyPressed = {
            if hotKey.isEditPress, !AudioCapture.shared.isRecording {
                AudioCapture.shared.startEditing()
            } else if hotKey.mode == .pushToTalk {
                if !AudioCapture.shared.isRecording {
                    AudioCapture.shared.startRecording()
                }
            } else {
                AudioCapture.shared.toggleRecording()
            }
        }
        hotKey.onHotKeyReleased = {
            if hotKey.mode == .pushToTalk { AudioCapture.shared.cancelPendingEdit() }
            if hotKey.mode == .pushToTalk, AudioCapture.shared.isRecording {
                AudioCapture.shared.stopRecording()
            }
        }
        hotKey.register()

        // Словарь создаётся на главном потоке при запуске: загрузка и сборка индекса
        // успевают до первой диктовки, а не выполняются на очереди конвейера посреди неё
        if !AppEnvironment.isRunningTests {
            SpellCommonWordChecker.shared.warmUp()
            _ = DictionaryStore.shared
            // Сокет двери живёт всё время работы приложения: отказы при выключенном доступе выдаёт сама дверь
            MCPSocketServer.shared.start(door: MCPDoor(
                dictionary: DictionaryStore.shared,
                history: HistoryStore.shared,
                access: MCPAccess.shared,
                language: DictionaryScreenLogic.currentUILanguage
            ))
        }

        DispatchQueue.main.async {
            if let window = NSApp.windows.first(where: {
                !($0 is NSPanel) &&
                $0.styleMask.contains(.titled) &&
                !$0.className.contains("StatusBar")
            }) {
                MainWindowController.shared.register(window: window)
            }
            // Начальная видимость окна: замок считает окно скрытым, пока не узнает иное
            MainActor.assumeIsolated { self.historyLockMonitor?.start() }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        // Убирает файл сокета, чтобы следующий запуск и клиенты не видели мёртвый сокет
        MCPSocketServer.shared.stop()
        // Правка и заметка последних долей секунды ещё ждут записи
        HistoryStore.shared.flush()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            MainWindowController.shared.showMainWindow()
        }
        return true
    }
}

/// Значок в строке меню. Есть всё время работы приложения, поэтому отсюда берётся действие,
/// которое создаёт главное окно, когда его нет.
private struct MenuBarLabel: View {
    static let mainWindowID = "main"

    let isRecording: Bool
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Group {
            if isRecording {
                Image(systemName: "record.circle.fill")
            } else {
                Image(nsImage: BrandAssets.menuBarMark())
            }
        }
        .onAppear {
            MainWindowController.shared.openWindow = { openWindow(id: Self.mainWindowID) }
        }
    }
}

@main
struct TranqApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    @ObservedObject var audioCapture = AudioCapture.shared
    @ObservedObject var theme = ThemeSettings.shared
    @ObservedObject var hotKeySettings = HotKeySettings.shared
    @ObservedObject var preferences = AppPreferences.shared

    init() {
        BrandFonts.registerAll()
        LanguageSettings.shared.apply()
        ThemeSettings.shared.apply()
        // Под тестами уборка тронула бы настоящие данные пользователя
        if !AppEnvironment.isRunningTests {
            Task.detached(priority: .utility) {
                LegacyCleanup.run()
                SLMModelStore.shared.removeRetiredModels()
            }
        }
    }
    
    var body: some Scene {
        WindowGroup(id: MenuBarLabel.mainWindowID) {
            ContentView()
                .preferredColorScheme(theme.current.colorScheme)
                .ignoresSafeArea()
                .frame(minWidth: WindowMetrics.minWidth, minHeight: WindowMetrics.minHeight)
        }
        .windowStyle(.hiddenTitleBar)
        
        .commands {
            CommandGroup(replacing: .sidebar) {
                Button("Боковое меню") {
                    NotificationCenter.default.post(name: NSNotification.Name("ToggleSidebar"), object: nil)
                }
                .keyboardShortcut("\\", modifiers: .command)
            }
            CommandGroup(replacing: .appInfo) {
                Button("О программе") {
                    NSApp.activate(ignoringOtherApps: true)
                    NotificationCenter.default.post(name: NSNotification.Name("OpenAboutModal"), object: nil)
                }
            }

            CommandGroup(replacing: .newItem) {}

            CommandGroup(replacing: .appSettings) {
                Button("Настройки…") {
                    MainWindowController.shared.showMainWindow {
                        NotificationCenter.default.post(name: NSNotification.Name("OpenSettingsTab"), object: nil)
                    }
                }
                .keyboardShortcut(",", modifiers: .command)
            }

            CommandGroup(after: .pasteboard) {
                Button(String(localized: "Вставить оригинал речи")) {
                    TranscriptJournal.shared.pasteOriginal { _ in }
                }
                .keyboardShortcut("z", modifiers: [.command, .option])
            }
        }

        .defaultSize(width: 990, height: 710)
        
        MenuBarExtra {
            Picker("Режим", selection: $hotKeySettings.mode) {
                ForEach(HotKeyMode.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()

            Divider()

            Toggle("Звуки", isOn: $preferences.soundEnabled)

            Divider()

            Button("Развернуть Tranq") {
                MainWindowController.shared.showMainWindow()
            }
            
            Button("Настройки…") {
                MainWindowController.shared.showMainWindow {
                    NotificationCenter.default.post(name: NSNotification.Name("OpenSettingsTab"), object: nil)
                }
            }
            
            Divider()
            
            Button("Завершить") {
                NSApplication.shared.terminate(nil)
            }
        } label: {
            MenuBarLabel(isRecording: audioCapture.isRecording)
        }
    }
}
