import Foundation
import CoreGraphics

/// Где стоит окошко диктовки.
enum OverlayPosition: String, CaseIterable {
    case top
    case bottom
}

/// То, что расчёту места нужно знать об экране.
struct ScreenGeometry: Equatable {
    let frame: CGRect
    /// Без строки меню и Dock.
    let visibleFrame: CGRect
    /// Высота выреза; ноль, если его нет.
    var notchHeight: CGFloat = 0
}

/// Расчёт места окошка в координатах AppKit: ось Y растёт вверх.
enum OverlayPlacement {
    static let topGap: CGFloat = 8
    static let bottomGap: CGFloat = 12

    /// Прямоугольник самого окошка, без запаса на тень. `window` — окно, куда пойдёт текст:
    /// `visibleFrame` в полном экране по-прежнему вычитает строку меню и Dock, которых там нет.
    static func hudRect(size: CGSize, position: OverlayPosition, screen: ScreenGeometry, window: CGRect?) -> CGRect {
        let isFullScreen = window.map { fillsScreen($0, screen) } ?? false
        let x = (screen.frame.midX - size.width / 2).rounded()
        let y: CGFloat
        switch position {
        case .top:
            let belowNotch = screen.frame.maxY - screen.notchHeight
            let edge = isFullScreen ? max(window?.maxY ?? 0, screen.visibleFrame.maxY) : screen.visibleFrame.maxY
            y = min(edge, belowNotch) - topGap - size.height
        case .bottom:
            y = (isFullScreen ? screen.frame.minY : screen.visibleFrame.minY) + bottomGap
        }
        return CGRect(origin: CGPoint(x: x, y: y), size: size)
    }

    /// Место окна с результатом правки: там же, где окошко диктовки. Если оно закрыло бы выделенный текст,
    /// встаёт над ним, а когда сверху тесно — под ним.
    static func cardRect(size: CGSize, position: OverlayPosition, screen: ScreenGeometry, window: CGRect?, selection: CGRect?) -> CGRect {
        let usual = hudRect(size: size, position: position, screen: screen, window: window)
        guard let selection, usual.intersects(selection) else { return usual }
        let area = screen.visibleFrame
        var moved = usual
        moved.origin.y = selection.maxY + topGap
        if moved.maxY <= area.maxY { return moved }
        moved.origin.y = selection.minY - topGap - size.height
        // Выделение на весь экран: закрыть его всё равно придётся
        return moved.minY >= area.minY ? moved : usual
    }

    /// Окно доходит до нижнего и боковых краёв экрана и не ниже строки меню.
    static func fillsScreen(_ window: CGRect, _ screen: ScreenGeometry) -> Bool {
        window.minX <= screen.frame.minX + 1 && window.maxX >= screen.frame.maxX - 1
            && window.minY <= screen.frame.minY + 1
            && window.maxY >= screen.visibleFrame.maxY - 1
    }

    /// Экран, на котором лежит большая часть окна. Пусто, если окно ни на одном: экран могли отключить.
    static func screenIndex(for window: CGRect?, among frames: [CGRect]) -> Int? {
        guard let window else { return nil }
        let areas = frames.map { frame -> CGFloat in
            let common = frame.intersection(window)
            return common.isNull ? 0 : common.width * common.height
        }
        guard let best = areas.max(), best > 0 else { return nil }
        return areas.firstIndex(of: best)
    }
}
