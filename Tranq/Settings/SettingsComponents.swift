import SwiftUI

// MARK: - Страница

enum SettingsMetrics {
    static let maxWidth: CGFloat = 704
    static let sidePadding: CGFloat = 32
    static let rowPadding: CGFloat = 16
    static let rowHeight: CGFloat = 48
    static let controlHeight: CGFloat = 30
    static let menuWidth: CGFloat = 220
}

/// Страница раздела: название, действия справа от него и группы строк под общей прокруткой.
struct SettingsPage<Actions: View, Content: View>: View {
    let section: AppSection
    @ViewBuilder var actions: () -> Actions
    @ViewBuilder var content: () -> Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                HStack(spacing: 8) {
                    Text(section.title)
                        .font(.ui(.title, weight: .semibold))
                        .foregroundColor(.uiInk)
                        .lineLimit(1)
                        .layoutPriority(1)
                        .accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 8)
                    actions()
                }
                .frame(minHeight: 32)
                content()
            }
            .padding(.horizontal, SettingsMetrics.sidePadding)
            .padding(.top, 28)
            .padding(.bottom, 40)
            .frame(maxWidth: SettingsMetrics.maxWidth)
            .frame(maxWidth: .infinity)
        }
    }
}

extension SettingsPage where Actions == EmptyView {
    init(section: AppSection, @ViewBuilder content: @escaping () -> Content) {
        self.init(section: section, actions: { EmptyView() }, content: content)
    }
}

// MARK: - Группа и строка

/// Строки на общей подложке, над ней название группы.
struct SettingsGroup<Content: View>: View {
    var title: LocalizedStringKey?
    @ViewBuilder var content: () -> Content

    init(_ title: LocalizedStringKey? = nil, @ViewBuilder content: @escaping () -> Content) {
        self.title = title
        self.content = content
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let title {
                Text(title)
                    .font(.ui(.footnote, weight: .semibold))
                    .foregroundColor(.uiMute)
                    .accessibilityAddTraits(.isHeader)
            }
            VStack(alignment: .leading, spacing: 0) { content() }
                .padding(.vertical, 4)
                .frame(maxWidth: .infinity, alignment: .leading)
                .dictionarySectionBox()
        }
    }
}

struct SettingsDivider: View {
    var body: some View {
        Rectangle()
            .fill(Color.uiHairline)
            .frame(height: 1)
            .padding(.horizontal, SettingsMetrics.rowPadding)
    }
}

/// Строка: название, пояснение под ним и управление справа.
struct SettingsRow<Control: View>: View {
    let title: Text
    var subtitle: Text?
    var subtitleColor: Color = .uiMute
    @ViewBuilder var control: () -> Control

    init(title: Text, subtitle: Text? = nil, subtitleColor: Color = .uiMute, @ViewBuilder control: @escaping () -> Control) {
        self.title = title
        self.subtitle = subtitle
        self.subtitleColor = subtitleColor
        self.control = control
    }

    init(_ title: LocalizedStringKey, subtitle: LocalizedStringKey? = nil, subtitleColor: Color = .uiMute,
         @ViewBuilder control: @escaping () -> Control) {
        self.init(title: Text(title), subtitle: subtitle.map { Text($0) }, subtitleColor: subtitleColor, control: control)
    }

    var body: some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                title
                    .font(.ui(.body, weight: .medium))
                    .foregroundColor(.uiInk)
                    .lineLimit(1)
                if let subtitle {
                    subtitle
                        .font(.ui(.footnote))
                        .foregroundColor(subtitleColor)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
            HStack(spacing: 8) { control() }
        }
        .padding(.horizontal, SettingsMetrics.rowPadding)
        .padding(.vertical, 6)
        .frame(minHeight: SettingsMetrics.rowHeight)
    }
}

/// Строка с выключателем. Название строки читает и VoiceOver.
struct SettingsToggle: View {
    let title: LocalizedStringKey
    var subtitle: LocalizedStringKey?
    @Binding var isOn: Bool

    init(_ title: LocalizedStringKey, subtitle: LocalizedStringKey? = nil, isOn: Binding<Bool>) {
        self.title = title
        self.subtitle = subtitle
        _isOn = isOn
    }

    var body: some View {
        SettingsRow(title, subtitle: subtitle) {
            Toggle(title, isOn: $isOn).labelsHidden().toggleStyle(.ink)
        }
    }
}

// MARK: - Управление

/// Выключатель без цвета: включённый чёрный в светлой теме и белый в тёмной.
struct InkToggleStyle: ToggleStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        let isOn = configuration.isOn
        let track = RoundedRectangle(cornerRadius: 11, style: .circular)
        // Название уже стоит в строке слева, здесь оно только для VoiceOver
        return Button { configuration.isOn.toggle() } label: {
            ZStack(alignment: isOn ? .trailing : .leading) {
                if isOn { track.fill(Color.uiInk) } else { track.strokeBorder(Color.uiControl, lineWidth: 1) }
                Circle().fill(isOn ? Color.uiPanel : .uiControl).frame(width: 16, height: 16).padding(3)
            }
            .frame(width: 38, height: 22)
            .contentShape(track)
            .animation(.easeOut(duration: 0.12), value: isOn)
        }
        .buttonStyle(.plain)
        .opacity(isEnabled ? 1 : 0.4)
        .accessibilityRepresentation {
            Toggle(isOn: configuration.$isOn) { configuration.label }
        }
    }
}

extension ToggleStyle where Self == InkToggleStyle {
    static var ink: InkToggleStyle { InkToggleStyle() }
}

/// Клавиша, как она нарисована на клавиатуре.
struct UIKeycap: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(verbatim: text)
            .font(.ui(.footnote, weight: .medium))
            .foregroundColor(.uiInk)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 8)
            .frame(minWidth: 24, minHeight: 24)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.uiCanvas))
            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Color.uiHairline, lineWidth: 1))
    }
}

/// Поле ввода в строке настроек.
struct SettingsField: View {
    let title: LocalizedStringKey
    @Binding var text: String
    var placeholder = ""
    var isSecure = false

    var body: some View {
        SettingsRow(title) {
            Group {
                if isSecure {
                    SecureField(placeholder, text: $text)
                } else {
                    TextField(placeholder, text: $text)
                }
            }
            .textFieldStyle(.plain)
            .font(.ui(.body))
            .foregroundColor(.uiInk)
            .padding(.horizontal, 12)
            .frame(minHeight: SettingsMetrics.controlHeight)
            .frame(maxWidth: 300)
            .controlOutline()
            .accessibilityLabel(Text(title))
        }
    }
}

extension View {
    /// Фон и рамка поля ввода: рамка заметнее обычной линии.
    func controlOutline() -> some View {
        self
            .background(RoundedRectangle(cornerRadius: UIRadius.sm, style: .continuous).fill(Color.uiCanvas))
            .overlay(RoundedRectangle(cornerRadius: UIRadius.sm, style: .continuous).strokeBorder(Color.uiControl, lineWidth: 1))
    }
}

/// Состояние цветной точкой и словом.
struct SettingsStatus: View {
    let title: LocalizedStringKey
    var isGood = true

    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(isGood ? Color.uiSuccess : .uiAmber).frame(width: 6, height: 6)
            Text(title)
                .font(.ui(.footnote, weight: .medium))
                .foregroundColor(isGood ? .uiSuccessText : .uiMute)
                .lineLimit(1)
        }
        .fixedSize()
    }
}

/// Файл модели: размер, загрузка, отмена и удаление. Общая строка распознавания и обработки.
struct ModelFileRow: View {
    enum FileState: Equatable {
        case missing
        case downloading(progress: Double, status: String)
        case installed(canDelete: Bool)
    }

    let sizeMB: Int
    let subtitle: LocalizedStringKey
    let state: FileState
    var onDownload: () -> Void = {}
    var onCancel: () -> Void = {}
    var onDelete: () -> Void = {}

    private var isInstalled: Bool { if case .installed = state { return true } else { return false } }

    var body: some View {
        SettingsRow(title: isInstalled ? Text("\(sizeMB) МБ на диске") : Text("\(sizeMB) МБ"), subtitle: Text(subtitle)) {
            switch state {
            case .missing:
                SettingsStatus(title: "Не скачана", isGood: false)
                UIOutlineButton(title: "Скачать", action: onDownload)
            case .downloading(let progress, let status):
                VStack(alignment: .trailing, spacing: 4) {
                    ProgressView(value: progress)
                    Text(LocalizedStringKey(status))
                        .font(.ui(.micro))
                        .foregroundColor(.uiMute)
                        .monospacedDigit()
                        .lineLimit(1)
                }
                .frame(width: 170)
                UIOutlineButton(title: "Отмена", action: onCancel)
            case .installed(let canDelete):
                SettingsStatus(title: "RecognitionModel.Installed")
                if canDelete { UIOutlineButton(title: "Удалить", action: onDelete) }
            }
        }
    }
}

// MARK: - Лист

/// Отдельное окно поверх раздела: название, содержимое и «Готово».
struct SettingsSheet<Actions: View, Content: View>: View {
    let title: LocalizedStringKey
    var width: CGFloat = 520
    @ViewBuilder var actions: () -> Actions
    @ViewBuilder var content: () -> Content
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(title)
                .font(.ui(.headline, weight: .semibold))
                .foregroundColor(.uiInk)
            content()
            HStack(spacing: 8) {
                actions()
                Spacer()
                UIPrimaryButton(title: "Готово") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: width)
        .background(Color.uiPanel)
    }
}
