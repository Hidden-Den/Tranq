import SwiftUI

/// Раздел «Обработка»: где чистить текст, чем и по какой инструкции.
struct ProcessingSection: View {
    @ObservedObject var settings = VoiceIntelligenceSettings.shared
    @State private var showingPrompt = false

    var body: some View {
        SettingsPage(section: .processing) {
            SettingsGroup {
                SettingsRow("Где обрабатывать", subtitle: "Убирает паразиты и повторы") {
                    UISegmented(selection: $settings.engine, expands: false, segments: VoiceEngine.allCases.map {
                        UISegment(text: Text($0.title), value: $0)
                    })
                }
            }
            switch settings.engine {
            case .airGapped: LocalModelGroup()
            case .external: ServiceGroup()
            }
            SettingsGroup {
                SettingsRow("Инструкция модели", subtitle: "Как чистить текст") {
                    UIOutlineButton(title: "Открыть") { showingPrompt = true }
                }
            }
        }
        .sheet(isPresented: $showingPrompt) { PromptSheet() }
    }
}

private struct LocalModelGroup: View {
    @ObservedObject var settings = VoiceIntelligenceSettings.shared
    @ObservedObject var store = SLMModelStore.shared

    var body: some View {
        SettingsGroup("Модель на Mac") {
            SettingsRow("Модель") {
                UIDropdownPicker(selection: $settings.localModel, options: SLMModelStore.catalog.map {
                    .init(SLMRecommendation.pickerLabel(for: $0), value: $0.id)
                }, width: 240)
            }
            if let model = store.model(named: settings.localModel) {
                SettingsDivider()
                ModelFileRow(sizeMB: model.sizeMB, subtitle: LocalizedStringKey(model.description), state: state(of: model),
                             onDownload: { store.startDownload(model: model) },
                             onCancel: { store.cancelDownload() },
                             onDelete: { store.delete(model: model) })
            }
        }
    }

    private func state(of model: SLMModel) -> ModelFileRow.FileState {
        if store.downloadingID == model.id { return .downloading(progress: store.downloadProgress, status: store.downloadStatus) }
        return store.isModelDownloaded(model) ? .installed(canDelete: true) : .missing
    }
}

/// Поля сервиса. Значения живут в `AIProviderStore`, поэтому переживают переключение на Mac и обратно.
private struct ServiceGroup: View {
    @ObservedObject var store = AIProviderStore.shared
    @State private var showingUsage = false

    var body: some View {
        SettingsGroup("Сервис") {
            SettingsRow("Провайдер", subtitle: "Текст уходит прямо туда") {
                UIDropdownPicker(selection: Binding(
                    get: { store.providerID },
                    set: { store.select($0) }
                ), options: AIProviderPresets.all.map { .init(LocalizedStringKey($0.name), value: $0.id) }, width: SettingsMetrics.menuWidth)
            }
            SettingsDivider()
            SettingsField(title: "Адрес", text: $store.baseURL,
                          placeholder: store.providerID == "corporate" ? "https://gateway.company.ru/v1" : (store.currentPreset?.baseURL ?? ""))
            SettingsDivider()
            SettingsField(title: "Ключ", text: $store.apiKey, placeholder: "sk-…", isSecure: true)
            SettingsDivider()
            SettingsField(title: "Модель", text: $store.model, placeholder: store.currentPreset?.defaultModel ?? "")
            SettingsDivider()
            SettingsRow(title: Text("Связь"), subtitle: store.testResult.map { Text($0) },
                        subtitleColor: store.testOK ? .uiSuccessText : .uiEmber) {
                if store.isTesting { ProgressView().controlSize(.small) }
                UIOutlineButton(title: "Проверить") { store.testConnection() }
                    .disabled(store.isTesting)
            }
            SettingsDivider()
            SettingsRow("Расход", subtitle: "Запросы и токены") {
                UIOutlineButton(title: "Открыть") { showingUsage = true }
            }
        }
        .sheet(isPresented: $showingUsage) { UsageSheet() }
    }
}

/// Инструкция модели. Правка сохраняется сразу, отдельной кнопки нет.
struct PromptSheet: View {
    @ObservedObject var settings = VoiceIntelligenceSettings.shared

    var body: some View {
        SettingsSheet(title: "Инструкция модели", width: 640) {
            UIOutlineButton(title: "По умолчанию") {
                settings.customSystemPrompt = VoiceIntelligenceSettings.defaultCustomPrompt
            }
            .disabled(settings.customSystemPrompt == VoiceIntelligenceSettings.defaultCustomPrompt)
        } content: {
            TextEditor(text: $settings.customSystemPrompt)
                .font(.ui(.footnote, design: .monospaced))
                .foregroundColor(.uiInk)
                .lineSpacing(3)
                .scrollContentBackground(.hidden)
                .padding(10)
                .frame(height: 340)
                .controlOutline()
                .accessibilityLabel(Text("Инструкция модели"))
        }
    }
}
