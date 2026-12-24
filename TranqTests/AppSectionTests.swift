import Testing
import Foundation
import AppKit
@testable import Tranq

/// Разделы бокового меню и перевод значений, сохранённых до 3.10.
struct AppSectionTests {
    @Test func sidebarOrder() {
        #expect(AppSectionGroup.allCases.map(\.sections) == [
            [.history, .dictionary], [.recording, .editing, .tone], [.recognition, .processing], [.privacy, .agents, .general]
        ])
    }

    /// Раздел, забытый в группах, нельзя было бы открыть.
    @Test func everySectionIsInMenuOnce() {
        let shown = AppSectionGroup.allCases.flatMap(\.sections)
        #expect(shown.count == AppSection.allCases.count)
        #expect(Set(shown) == Set(AppSection.allCases))
    }

    @Test func onlyFirstGroupHasNoTitle() {
        #expect(AppSectionGroup.allCases.filter { $0.title == nil } == [.main])
    }

    @Test(arguments: AppSection.allCases) func sectionHasTitleAndIcon(section: AppSection) {
        #expect(!section.title.isEmpty)
        #expect(NSImage(systemSymbolName: section.icon, accessibilityDescription: nil) != nil)
        #expect(AppSection.from(raw: section.rawValue) == section)
    }

    @Test(arguments: [
        ("dictation", AppSection.recording), ("recognition", .recognition), ("processing", .processing),
        ("provider", .processing), ("app", .general), ("data", .privacy)
    ]) func oldValueOpensNewSection(raw: String, section: AppSection) {
        #expect(AppSection.from(raw: raw) == section)
    }

    @Test func unknownValueOpensHistory() {
        #expect(AppSection.from(raw: nil) == .history)
        #expect(AppSection.from(raw: "") == .history)
        #expect(AppSection.from(raw: "какой-то-будущий-раздел") == .history)
    }

    /// Три колонки помещаются в наименьшее окно, и на запись остаётся место для её кнопок.
    @Test func threeColumnsFitSmallestWindow() {
        for sidebar in [ContentView.sidebarDefaultWidth, ContentView.sidebarMaxWidth] {
            let panel = WindowMetrics.minWidth - CGFloat(sidebar) - ContentView.panelInset
            #expect(panel - HistoryView.listWidth(in: panel) >= 390)
        }
    }

    @Test func savedSidebarWidthStaysInBounds() {
        #expect(ContentView.clampedSidebarWidth(320) == ContentView.sidebarMaxWidth)
        #expect(ContentView.clampedSidebarWidth(100) == ContentView.sidebarMinWidth)
        #expect(ContentView.clampedSidebarWidth(200) == 200)
    }
}

/// Тексты нового окна и меню есть в обоих языках.
struct WindowLocalizationTests {
    private static let keys = [
        "Запись", "Правка", "Тон", "Распознавание", "Обработка", "Приватность", "Агенты", "Общие", "Голос", "Модели", "Программа",
        "Клавиша", "Во время записи", "Вставка", "Рамка", "Окно диктовки", "Вставлять под курсор", "Вернуть сказанное", "Открывать запись",
        "Исправить или написать", "Без выделения появится новый текст", "Вместе с клавишей диктовки", "Пример", "Выделено", "Язык и модель", "Работает без сети",
        "Где обрабатывать", "На этом Mac", "Сервис", "Адрес", "Ключ", "Связь", "Расход", "Доступы macOS", "Замок", "Копия",
        "Подключение", "Читать историю", "Значок в Dock", "Журнал", "Все приложения", "Остальные", "Не скачана", "%lld МБ на диске",
        "Последняя запись", "Вставить ещё раз", "Скопировать", "Вставить без обработки", "Открыть Tranq", "Завершить",
        "Закончить запись", "Отменить", "Отпереть историю…", "Разрешить микрофон…", "Разрешить вставку…", "вчера, %@", "· исправлено", "· новый текст"
    ]

    @Test func everyStringIsTranslated() throws {
        let path = try #require(Bundle.main.path(forResource: "en", ofType: "lproj"))
        let english = try #require(Bundle(path: path))
        for key in Self.keys {
            let value = english.localizedString(forKey: key, value: "", table: nil)
            #expect(!value.isEmpty && value != key, "нет перевода: \(key)")
            #expect(!(key + value).contains { "()[]{}".contains($0) }, "скобки: \(key)")
        }
    }
}

extension SharedSettingsSuites {
    /// Настройки, которые новое окно меняет по-своему.
    @MainActor @Suite struct WindowSettingsTests {
        /// Повторный выбор того же сервиса не стирает введённый адрес и модель.
        @Test func reselectingProviderKeepsFields() {
            let store = AIProviderStore.shared
            let before = (store.providerID, store.baseURL, store.model)
            defer { (store.providerID, store.baseURL, store.model) = before }
            store.select("corporate")
            store.baseURL = "https://gateway.example/v1"
            store.model = "своя-модель"
            store.select("corporate")
            #expect(store.baseURL == "https://gateway.example/v1")
            #expect(store.model == "своя-модель")
            store.select("openai")
            #expect(store.baseURL == "https://api.openai.com/v1")
        }

        /// Поля сервиса скрыты, пока обработка идёт на Mac, но не теряются.
        @Test func switchingEngineKeepsServiceFields() {
            let store = AIProviderStore.shared, settings = VoiceIntelligenceSettings.shared
            let before = (store.providerID, store.baseURL, store.model, settings.engine)
            defer { (store.providerID, store.baseURL, store.model, settings.engine) = before }
            settings.engine = .external
            store.select("corporate")
            store.baseURL = "https://gateway.example/v1"
            settings.engine = .airGapped
            settings.engine = .external
            #expect(store.providerID == "corporate")
            #expect(store.baseURL == "https://gateway.example/v1")
        }

        @Test func editingSwitchRemembersKey() {
            let preferences = AppPreferences.shared
            let before = preferences.editModifier
            defer { preferences.editModifier = before }
            preferences.editModifier = .control
            preferences.setEditing(enabled: false)
            #expect(preferences.editModifier == .off)
            preferences.setEditing(enabled: true)
            #expect(preferences.editModifier == .control)
        }

        /// Строка перевёрнута, сохранённое значение прежнее.
        @Test func dockSwitchKeepsStoredMeaning() {
            let preferences = AppPreferences.shared
            let before = preferences.hideInDock
            defer { preferences.hideInDock = before }
            preferences.showsDockIcon = false
            #expect(preferences.hideInDock)
            preferences.showsDockIcon = true
            #expect(!preferences.hideInDock)
        }
    }
}
