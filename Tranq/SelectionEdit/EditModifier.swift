import Foundation
import CoreGraphics
import Carbon

/// Модификатор, который вместе с клавишей диктовки включает правку выделенного.
enum EditModifier: String, CaseIterable {
    case off, shift, option, control, command

    /// Названия клавиш одинаковы на обоих языках.
    var title: String {
        switch self {
        case .off: return ""
        case .shift: return "⇧ Shift"
        case .option: return "⌥ Option"
        case .control: return "⌃ Control"
        case .command: return "⌘ Command"
        }
    }

    var flag: CGEventFlags {
        switch self {
        case .off: return []
        case .shift: return .maskShift
        case .option: return .maskAlternate
        case .control: return .maskControl
        case .command: return .maskCommand
        }
    }

    var carbonFlag: UInt32 {
        switch self {
        case .off: return 0
        case .shift: return UInt32(shiftKey)
        case .option: return UInt32(optionKey)
        case .control: return UInt32(controlKey)
        case .command: return UInt32(cmdKey)
        }
    }

    /// Занят ли модификатор самой клавишей диктовки: тогда отличить правку от диктовки нельзя.
    func conflicts(with trigger: HotKeyTrigger) -> Bool {
        switch trigger {
        case .none: return false
        case .combination(_, let modifiers): return modifiers & carbonFlag != 0
        case .singleModifier(let key):
            switch key {
            case .fn: return false
            case .leftShift, .rightShift: return self == .shift
            case .leftOption, .rightOption: return self == .option
            case .leftControl, .rightControl: return self == .control
            case .leftCommand, .rightCommand: return self == .command
            }
        }
    }

    static func available(for trigger: HotKeyTrigger) -> [EditModifier] {
        allCases.filter { $0 != .off && !$0.conflicts(with: trigger) }
    }

    /// Что действует на самом деле: занятый клавишей диктовки модификатор уступает первому свободному.
    static func effective(_ chosen: EditModifier, for trigger: HotKeyTrigger) -> EditModifier {
        guard chosen != .off, chosen.conflicts(with: trigger) else { return chosen }
        return available(for: trigger).first ?? .off
    }
}
