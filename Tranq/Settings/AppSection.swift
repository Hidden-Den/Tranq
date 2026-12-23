import Foundation

/// Разделы окна. Все десять лежат в одном боковом меню, второго списка нет.
enum AppSection: String, CaseIterable, Identifiable {
    case history, dictionary
    case recording, editing, tone
    case recognition, processing
    case privacy, agents, general

    var id: String { rawValue }

    /// Ключ и в `UserDefaults`, и в `@AppStorage` бокового меню. До 3.10 под ним лежал раздел настроек.
    static let storageKey = "settings.section"

    var title: String {
        switch self {
        case .history: return String(localized: "История")
        case .dictionary: return String(localized: "Словарь")
        case .recording: return String(localized: "Запись")
        case .editing: return String(localized: "Правка")
        case .tone: return String(localized: "Тон")
        case .recognition: return String(localized: "Распознавание")
        case .processing: return String(localized: "Обработка")
        case .privacy: return String(localized: "Приватность")
        case .agents: return String(localized: "Агенты")
        case .general: return String(localized: "Общие")
        }
    }

    var icon: String {
        switch self {
        case .history: return "clock"
        case .dictionary: return "character.book.closed"
        case .recording: return "mic"
        case .editing: return "pencil"
        case .tone: return "text.alignleft"
        case .recognition: return "waveform"
        case .processing: return "wand.and.stars"
        case .privacy: return "lock"
        case .agents: return "point.3.connected.trianglepath.dotted"
        case .general: return "gearshape"
        }
    }

    /// Единственное место, где сохранённая строка превращается в раздел. Названия разделов до 3.10
    /// переводятся на новые, неизвестное или пустое значение открывает «Историю».
    static func from(raw: String?) -> AppSection {
        switch raw {
        case "dictation": return .recording
        case "provider": return .processing
        case "app": return .general
        case "data": return .privacy
        default: return raw.flatMap(AppSection.init(rawValue:)) ?? .history
        }
    }
}

/// Группа бокового меню. У первой названия нет.
enum AppSectionGroup: CaseIterable, Identifiable {
    case main, voice, models, app

    var id: Self { self }

    var title: String? {
        switch self {
        case .main: return nil
        case .voice: return String(localized: "Голос")
        case .models: return String(localized: "Модели")
        case .app: return String(localized: "Программа")
        }
    }

    var sections: [AppSection] {
        switch self {
        case .main: return [.history, .dictionary]
        case .voice: return [.recording, .editing, .tone]
        case .models: return [.recognition, .processing]
        case .app: return [.privacy, .agents, .general]
        }
    }
}
