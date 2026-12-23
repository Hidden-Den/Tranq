import SwiftUI

/// Размеры окошка диктовки. Панель шире и выше окошка: запас нужен тени и подписи правила.
enum OverlayMetrics {
    static let panelSize = CGSize(width: 460, height: 120)
    static let framePadding: CGFloat = 4
    static let bodyHeight: CGFloat = 40
    static let bodyWidth: CGFloat = 236
    static let height: CGFloat = bodyHeight + framePadding * 2
    static let frameRadius: CGFloat = 16
    static let bodyRadius: CGFloat = UIRadius.md
    static let ruleMaxWidth: CGFloat = 108
    static let waveHeight: CGFloat = 20
    /// Полос рядом со словом «Распознавание».
    static let processingBars = 22
}

/// Окошко диктовки собрано как главное окно: рамка цвета окна, внутри подложка.
/// Получает только состояние, поэтому каждое можно нарисовать без записи голоса.
struct OverlayView: View {
    let content: OverlayContent
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 0) {
            if !content.rule.isEmpty {
                Text(content.rule)
                    .font(.ui(.footnote, weight: .medium))
                    .foregroundColor(.uiMidGray)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: OverlayMetrics.ruleMaxWidth)
                    .fixedSize(horizontal: true, vertical: false)
                    .padding(.leading, 9)
                    .padding(.trailing, 11)
            }
            row
                .padding(.leading, 12)
                .padding(.trailing, 14)
                .frame(width: OverlayMetrics.bodyWidth, height: OverlayMetrics.bodyHeight)
                .background(shape(OverlayMetrics.bodyRadius).fill(Color.uiPanel))
                .overlay(shape(OverlayMetrics.bodyRadius).strokeBorder(Color.uiHairline, lineWidth: 1))
        }
        .padding(OverlayMetrics.framePadding)
        .background(
            shape(OverlayMetrics.frameRadius)
                .fill(Color.uiWindow)
                .shadow(color: .black.opacity(0.18), radius: 14, y: 8)
                .shadow(color: .black.opacity(0.12), radius: 1.5, y: 1)
        )
        .overlay(shape(OverlayMetrics.frameRadius).strokeBorder(Color.uiHairline, lineWidth: 1))
        .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: content)
        .accessibilityElement(children: .combine)
    }

    private func shape(_ radius: CGFloat) -> RoundedRectangle {
        RoundedRectangle(cornerRadius: radius, style: .continuous)
    }

    @ViewBuilder
    private var row: some View {
        switch content.phase {
        case .recording:
            RecordingRow(reduceMotion: reduceMotion)
        case .recognizing:
            ProcessingRow(text: String(localized: "Overlay.Recognizing"), reduceMotion: reduceMotion)
        case .cleaning:
            ProcessingRow(text: String(localized: "Обработка"), reduceMotion: reduceMotion)
        case .editing:
            ProcessingRow(text: String(localized: "Правка"), reduceMotion: reduceMotion)
        case .result(let result):
            // Имя правила обычно и есть имя приложения: дважды одно и то же не пишется
            ResultRow(result: result, showsApp: content.rule.isEmpty)
        }
    }
}

/// Волна и секунды. Отдельное представление, чтобы обновления уровня
/// 20 раз в секунду не перерисовывали всё окошко.
private struct RecordingRow: View {
    @ObservedObject var meter = RecordingMeter.shared
    let reduceMotion: Bool
    @State private var dimmed = false

    var body: some View {
        HStack(spacing: 10) {
            Circle()
                .fill(Color.uiInk)
                .frame(width: 8, height: 8)
                .opacity(dimmed ? 0.3 : 1)
                .frame(width: 16)
                .onAppear {
                    guard !reduceMotion else { return }
                    withAnimation(.easeInOut(duration: 1.4).repeatForever(autoreverses: true)) { dimmed = true }
                }
            VoiceWave(samples: meter.samples) { _ in 0.75 }
                .animation(reduceMotion ? nil : .easeOut(duration: 0.1), value: meter.samples)
                .accessibilityHidden(true)
            Spacer(minLength: 0)
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text("\(meter.elapsedSeconds)")
                    .monospacedDigit()
                    .foregroundColor(.uiInk)
                Text(String(localized: "с"))
                    .foregroundColor(.uiMidGray)
            }
            .font(.ui(.body, weight: .medium))
            .fixedSize()
        }
    }
}

/// Волна голоса остаётся на месте, по ней бежит блик.
private struct ProcessingRow: View {
    @ObservedObject var meter = RecordingMeter.shared
    let text: String
    let reduceMotion: Bool

    private static let period = 1.6

    var body: some View {
        HStack(spacing: 10) {
            TimelineView(.animation(paused: reduceMotion)) { timeline in
                let time = timeline.date.timeIntervalSinceReferenceDate
                VoiceWave(samples: Array(meter.samples.suffix(OverlayMetrics.processingBars))) { index in
                    reduceMotion ? 0.5 : Self.glint(at: time - Double(index) * 0.045)
                }
            }
            .accessibilityHidden(true)
            Spacer(minLength: 0)
            Text(text)
                .font(.ui(.body, weight: .medium))
                .foregroundColor(.uiInk)
                .lineLimit(1)
                .fixedSize()
        }
    }

    /// Полоса вспыхивает за первые 60 процентов периода и гаснет до его конца.
    static func glint(at time: Double) -> Double {
        let phase = (time / period) - (time / period).rounded(.down)
        guard phase < 0.6 else { return 0.22 }
        return 0.22 + 0.73 * sin(phase / 0.6 * .pi)
    }
}

/// Полосы уровня одного цвета, разницу несёт высота.
private struct VoiceWave: View {
    let samples: [Float]
    let opacity: (Int) -> Double

    var body: some View {
        HStack(spacing: 2) {
            ForEach(samples.indices, id: \.self) { index in
                RoundedRectangle(cornerRadius: 1)
                    .fill(Color.uiInk)
                    .frame(width: 2, height: max(3, CGFloat(samples[index]) * OverlayMetrics.waveHeight))
                    .opacity(opacity(index))
            }
        }
        .frame(height: OverlayMetrics.waveHeight)
        .fixedSize()
    }
}

private struct ResultRow: View {
    let result: OverlayResult
    let showsApp: Bool

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .medium))
                .foregroundColor(tint)
                .frame(width: 16, height: 16)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 0) {
                Text(result.title)
                    .font(.ui(.body, weight: .medium))
                    .foregroundColor(.uiInk)
                    .lineLimit(1)
                if let detail = result.detail {
                    Text(detail)
                        .font(.ui(.caption))
                        .foregroundColor(.uiMidGray)
                        .lineLimit(1)
                }
            }
            .layoutPriority(1)
            Spacer(minLength: 0)
            if showsApp, let appName = result.appName {
                Text(appName)
                    .font(.ui(.footnote))
                    .foregroundColor(.uiMidGray)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
        }
    }

    private var icon: String {
        switch result.kind {
        case .success: return "checkmark"
        case .clipboard: return "doc.on.doc"
        case .warning: return "exclamationmark.triangle"
        case .failure: return "exclamationmark.circle"
        case .cancelled: return "xmark"
        }
    }

    private var tint: Color {
        switch result.kind {
        case .success: return .uiSuccessText
        case .clipboard, .cancelled: return .uiMidGray
        case .warning: return .dynamic(light: "#C26A00", dark: "#F59E0B")
        case .failure: return .uiEmber
        }
    }
}
