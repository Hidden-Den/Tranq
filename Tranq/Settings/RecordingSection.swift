import SwiftUI
import AppKit

/// Раздел «Запись»: клавиша, что видно и слышно во время записи, куда попадает текст.
struct RecordingSection: View {
    @ObservedObject var preferences = AppPreferences.shared
    @ObservedObject var permissions = PermissionManager.shared
    @ObservedObject var hotKey = HotKeySettings.shared

    var body: some View {
        SettingsPage(section: .recording) {
            keyGroup
            duringGroup
            insertionGroup
        }
        // Права могли выдать в системных настройках: состояние доступа обновляется при возврате в приложение
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            permissions.refreshPermissions()
        }
        // Захват держит монитор клавиш: в другом разделе он ловил бы набор текста
        .onDisappear { hotKey.endCapture() }
    }

    private var keyGroup: some View {
        SettingsGroup("Клавиша") {
            SettingsRow(title: Text("Диктовка"), subtitle: keyHint?.text, subtitleColor: keyHint?.isWarning == true ? .uiWarn : .uiMute) {
                UIKeycap(hotKey.isCapturing ? "…" : hotKey.hotKeyName)
                if hotKey.isConfigured && !hotKey.isCapturing {
                    UIOutlineButton(title: "Сбросить") { hotKey.clear() }
                }
                UIOutlineButton(title: hotKey.isCapturing ? "Отмена" : (hotKey.isConfigured ? "Изменить" : "Назначить")) {
                    if hotKey.isCapturing { hotKey.endCapture() } else { hotKey.beginCapture() }
                }
            }
            SettingsDivider()
            SettingsRow("Режим", subtitle: "Держать клавишу или нажимать") {
                UISegmented(selection: $hotKey.mode, expands: false, segments: [
                    UISegment(text: Text("HotKey.ModePushToTalk"), value: HotKeyMode.pushToTalk),
                    UISegment(text: Text("HotKey.ModeToggle"), value: HotKeyMode.toggle)
                ])
            }
            SettingsDivider()
            SettingsRow("Отмена") { UIKeycap("Esc") }
        }
    }

    /// Подсказка под клавишей: почему не вышло или что нажать сейчас.
    private var keyHint: (text: Text, isWarning: Bool)? {
        if let warning = hotKey.warningMessage { return (Text(warning), true) }
        if hotKey.isCapturing { return (Text("HotKey.Capture"), false) }
        if hotKey.isTaken { return (Text("HotKey.Taken"), true) }
        return hotKey.isConfigured ? nil : (Text("Клавиша не назначена"), false)
    }

    private var duringGroup: some View {
        SettingsGroup("Во время записи") {
            SettingsRow("Окно диктовки") {
                UISegmented(selection: $preferences.overlayPosition, expands: false, segments: [
                    UISegment(text: Text("Сверху"), value: OverlayPosition.top),
                    UISegment(text: Text("Снизу"), value: OverlayPosition.bottom)
                ])
            }
            SettingsDivider()
            SettingsToggle("Рамка", subtitle: "Вокруг окна, куда диктуете", isOn: $preferences.windowHighlightEnabled)
            SettingsDivider()
            SettingsRow(title: Text("Цвет рамки"), subtitle: Text(preferences.highlightColor.title)) {
                HighlightColorPicker(selection: $preferences.highlightColor)
            }
            .disabled(!preferences.windowHighlightEnabled)
            .opacity(preferences.windowHighlightEnabled ? 1 : 0.4)
            SettingsDivider()
            SettingsToggle("Звуки", subtitle: "Начало, конец, ошибки", isOn: $preferences.soundEnabled)
        }
    }

    private var insertionGroup: some View {
        SettingsGroup("Вставка") {
            if permissions.isAccessibilityGranted {
                SettingsToggle("Вставлять под курсор", subtitle: "Иначе текст только копируется", isOn: $preferences.autoPasteEnabled)
            } else {
                SettingsRow("Вставлять под курсор", subtitle: "Нужен Универсальный доступ", subtitleColor: .uiWarn) {
                    UIOutlineButton(title: "Разрешить") { permissions.requestAccessibilityPermission() }
                }
            }
            SettingsDivider()
            SettingsRow("Вернуть сказанное", subtitle: "Из окна Tranq, без обработки") {
                HStack(spacing: 4) {
                    ForEach(["⌥", "⌘", "Z"], id: \.self) { UIKeycap($0) }
                }
                .accessibilityElement(children: .combine)
            }
            SettingsDivider()
            SettingsToggle("Открывать запись", subtitle: "Показывать новую запись в истории", isOn: $preferences.autoOpenNoteEnabled)
        }
    }
}
