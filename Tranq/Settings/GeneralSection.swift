import SwiftUI

/// Раздел «Общие»: вид и запуск приложения, версия и журнал.
struct GeneralSection: View {
    @ObservedObject var preferences = AppPreferences.shared
    @ObservedObject var language = LanguageSettings.shared
    @ObservedObject var theme = ThemeSettings.shared
    @State private var showingAbout = false
    @State private var showingLogs = false

    private var version: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
    }

    var body: some View {
        SettingsPage(section: .general) {
            SettingsGroup("Приложение") {
                SettingsRow("Тема") {
                    UISegmented(selection: Binding(get: { theme.current }, set: { theme.select($0) }), expands: false, segments: [
                        UISegment(text: Text("Система"), value: AppTheme.system),
                        UISegment(text: Text("Тёмная"), value: AppTheme.dark),
                        UISegment(text: Text("Светлая"), value: AppTheme.light)
                    ])
                }
                SettingsDivider()
                SettingsRow("Язык", subtitle: "Tranq перезапустится") {
                    UIDropdownPicker(selection: Binding(get: { language.current }, set: { language.select($0) }), options: [
                        .init("Система", value: AppLanguage.system),
                        .init("Русский", value: AppLanguage.ru),
                        .init("English", value: AppLanguage.en)
                    ], width: 140)
                }
                SettingsDivider()
                SettingsToggle("Запуск при входе", isOn: $preferences.launchAtLoginEnabled)
                SettingsDivider()
                SettingsToggle("Значок в Dock", isOn: $preferences.showsDockIcon)
            }
            SettingsGroup("О программе") {
                SettingsRow(title: Text(verbatim: "Tranq \(version)")) {
                    UIOutlineButton(title: "Подробнее") { showingAbout = true }
                }
                .sheet(isPresented: $showingAbout) { AboutView() }
                SettingsDivider()
                SettingsRow("Журнал", subtitle: "Для разбора ошибок") {
                    UIOutlineButton(title: "Открыть") { showingLogs = true }
                }
                .sheet(isPresented: $showingLogs) { LogsView() }
            }
        }
    }
}
