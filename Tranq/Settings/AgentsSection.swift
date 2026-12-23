import SwiftUI

/// Раздел «Агенты»: что нейронка может делать со словарём и диктовками и как её подключить.
/// Полный доступ и историю нельзя включить без подтверждения: флаг ставится только после согласия.
/// Эти два выключателя видны только при включённом доступе: пока дверь закрыта, они ничего не решают.
struct AgentsSection: View {
    @ObservedObject var access = MCPAccess.shared

    /// Выключатель с предупреждением, который человек пытается включить, пока не подтвердит.
    @State private var confirming: RiskyAccess?
    /// Какому клиенту показан конфиг.
    @State private var configClient: ConfigClient = .json

    /// JSON `mcpServers` читают Claude Code, Antigravity, Gemini CLI и Cursor, Codex добавляется командой.
    private enum ConfigClient {
        case json, codex

        var hint: LocalizedStringKey {
            switch self {
            case .json: return "Вставьте в настройки клиента"
            case .codex: return "Вставьте в терминал"
            }
        }

        func text(binaryURL: URL) -> String {
            switch self {
            case .json: return MCPConfigSnippet.text(binaryURL: binaryURL)
            case .codex: return MCPConfigSnippet.codexCommand(binaryURL: binaryURL)
            }
        }
    }

    private enum RiskyAccess {
        case fullAccess, history

        var title: LocalizedStringKey {
            switch self {
            case .fullAccess: return "Включить полный доступ?"
            case .history: return "Включить доступ к истории?"
            }
        }

        var message: LocalizedStringKey {
            switch self {
            case .fullAccess:
                return "Нейронка сможет удалить из словаря любое слово, даже добавленное вами вручную. Такие слова не вернуть."
            case .history:
                return "Диктовки уйдут в стороннюю модель вместе со всем, что в них есть, например письмами, заметками и рабочими записями."
            }
        }
    }

    var body: some View {
        SettingsPage(section: .agents) {
            SettingsGroup {
                SettingsToggle("Словарь", subtitle: "Читать и добавлять слова", isOn: $access.enabled)
                if access.enabled {
                    SettingsDivider()
                    SettingsToggle("Полный доступ", subtitle: "Удалять слова, выключать наборы", isOn: fullAccessBinding)
                    SettingsDivider()
                    SettingsToggle("Диктовки", subtitle: "Читать историю", isOn: historyBinding)
                }
            }
            if access.enabled, let executable = Bundle.main.executableURL {
                SettingsGroup("Подключение") { configBlock(binaryURL: executable) }
            }
        }
        .alert(
            confirming?.title ?? "",
            isPresented: Binding(get: { confirming != nil }, set: { if !$0 { confirming = nil } }),
            presenting: confirming
        ) { risk in
            Button("Включить", role: .destructive) { grant(risk) }
            Button("Отмена", role: .cancel) {}
        } message: { risk in
            Text(risk.message)
        }
    }

    // MARK: Строки

    /// Включение только после подтверждения: выключатель сам остаётся выключенным, пока флаг не поставлен.
    /// Выключение подтверждения не просит.
    private var fullAccessBinding: Binding<Bool> {
        Binding(
            get: { access.fullAccess },
            set: { on in
                if on { confirming = .fullAccess } else { access.fullAccess = false }
            }
        )
    }

    private var historyBinding: Binding<Bool> {
        Binding(
            get: { access.historyAccess },
            set: { on in
                if on { confirming = .history } else { access.historyAccess = false }
            }
        )
    }

    private func grant(_ risk: RiskyAccess) {
        confirming = nil
        // Пока висело подтверждение, доступ могли выключить: тогда ничего не выдаём.
        guard access.enabled else { return }
        switch risk {
        case .fullAccess: access.fullAccess = true
        case .history: access.historyAccess = true
        }
    }

    // MARK: Конфиг

    /// Текст конфига и одна кнопка копирования. Кнопка сама на пару секунд показывает, что скопировано.
    /// Переключатель выбирает клиента, и кнопка копирует то, что показано.
    private func configBlock(binaryURL: URL) -> some View {
        let text = configClient.text(binaryURL: binaryURL)
        return VStack(alignment: .leading, spacing: 0) {
            SettingsRow("Конфиг", subtitle: configClient.hint) {
                UISegmented(selection: $configClient, expands: false, segments: [
                    UISegment(text: Text(verbatim: "JSON"), value: ConfigClient.json),
                    UISegment(text: Text(verbatim: "Codex"), value: ConfigClient.codex)
                ])
                CopyFeedbackButton(textToCopy: text)
            }
            Text(verbatim: text)
                .font(.ui(.footnote, design: .monospaced))
                .foregroundColor(.uiInk)
                .lineSpacing(3)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
                .background(RoundedRectangle(cornerRadius: UIRadius.sm).fill(Color.uiCanvas))
                .overlay(RoundedRectangle(cornerRadius: UIRadius.sm).stroke(Color.uiHairline, lineWidth: 1))
                .padding(.horizontal, SettingsMetrics.rowPadding)
                .padding(.top, 4)
                .padding(.bottom, 12)
        }
    }
}
