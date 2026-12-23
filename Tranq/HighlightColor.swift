import SwiftUI

/// Цвет неоновой рамки вокруг чужого окна. Зелёного, янтарного и красного нет: это цвета результата.
enum HighlightColor: String, CaseIterable, Identifiable {
    case mono, ice, blue, lilac, pink, lime

    var id: String { rawValue }

    var title: String {
        switch self {
        case .mono: return String(localized: "Монохром")
        case .ice: return String(localized: "Лёд")
        case .blue: return String(localized: "Синий")
        case .lilac: return String(localized: "Сирень")
        case .pink: return String(localized: "Розовый")
        case .lime: return String(localized: "Салатовый")
        }
    }

    var line: Color {
        switch self {
        case .mono: return .dynamic(light: "#26262B", dark: "#F4F6FA")
        case .ice: return Color(hex: "#7FDCFF")
        case .blue: return Color(hex: "#6EA8FF")
        case .lilac: return Color(hex: "#C4B2FF")
        case .pink: return Color(hex: "#FFA8DC")
        case .lime: return Color(hex: "#CBFF6E")
        }
    }

    var glowNear: Color {
        switch self {
        case .mono: return .dynamic(light: "#26262B", dark: "#DFE6F0")
        case .ice: return Color(hex: "#4FCAFF")
        case .blue: return Color(hex: "#4D8DFF")
        case .lilac: return Color(hex: "#A78BFA")
        case .pink: return Color(hex: "#FF7AC8")
        case .lime: return Color(hex: "#B6F040")
        }
    }

    var glowFar: Color {
        switch self {
        case .mono: return .dynamic(light: "#4B4B55", dark: "#C3CEDD")
        case .ice: return Color(hex: "#22A7F0")
        case .blue: return Color(hex: "#2F6BFF")
        case .lilac: return Color(hex: "#8B5CF6")
        case .pink: return Color(hex: "#F050AE")
        case .lime: return Color(hex: "#9FE03A")
        }
    }
}

/// Кружки выбора цвета рамки. Единственное место внутри Tranq, где эти цвета видны.
struct HighlightColorPicker: View {
    @Binding var selection: HighlightColor

    var body: some View {
        HStack(spacing: 4) {
            ForEach(HighlightColor.allCases) { color in
                Button { selection = color } label: {
                    Circle()
                        .fill(color.line)
                        .overlay(Circle().strokeBorder(Color.uiInk.opacity(0.14), lineWidth: 1))
                        .frame(width: 18, height: 18)
                        .padding(3)
                        .overlay(Circle().strokeBorder(Color.uiInk, lineWidth: 1.5).opacity(selection == color ? 1 : 0))
                        .padding(1)
                        .contentShape(Circle())
                }
                .buttonStyle(TactileButtonStyle())
                .help(color.title)
                .accessibilityLabel(color.title)
                .accessibilityAddTraits(selection == color ? .isSelected : [])
            }
        }
    }
}
