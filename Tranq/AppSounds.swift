import AppKit

/// Звуки Tranq: короткие округлые капли без звона, синтезируются в коде без аудиофайлов.
enum AppSound: CaseIterable {
    case start, success, cancel, copy, delete, warning

    struct Drop {
        /// Частота в начале и та, к которой она соскальзывает, Гц.
        let from: Double
        let to: Double
        /// Начало от старта звука, секунды.
        var at = 0.0
        /// За это время капля стихает в e раз, секунды.
        let decay: Double
    }

    static let sampleRate = 48_000.0
    private static let attack = 0.01
    private static let fadeOut = 0.015

    var drops: [Drop] {
        switch self {
        case .start: [Drop(from: 320, to: 400, decay: 0.032)]
        case .success: [Drop(from: 400, to: 330, decay: 0.042)]
        case .cancel: [Drop(from: 340, to: 300, decay: 0.034)]
        case .copy: [Drop(from: 420, to: 440, decay: 0.02)]
        case .delete: [Drop(from: 380, to: 290, decay: 0.045)]
        case .warning: [Drop(from: 330, to: 310, decay: 0.032), Drop(from: 330, to: 310, at: 0.13, decay: 0.036)]
        }
    }

    /// Самое громкое место звука. Старт тише: микрофон уже пишет.
    private var peak: Double {
        switch self {
        case .start: 0.160
        case .success: 0.223
        case .cancel: 0.203
        case .copy: 0.174
        case .delete: 0.196
        case .warning: 0.245
        }
    }

    /// Моно, от −1 до 1.
    func samples() -> [Double] {
        let duration = drops.map { $0.at + $0.decay * 6 + 0.02 }.max() ?? 0
        let count = Int((duration * Self.sampleRate).rounded(.up))
        var output = [Double](repeating: 0, count: count)
        for drop in drops {
            var phase = 0.0
            let first = Int(drop.at * Self.sampleRate)
            for index in first..<count {
                let time = Double(index - first) / Self.sampleRate
                let frequency = drop.to + (drop.from - drop.to) * exp(-time / (drop.decay * 1.2))
                phase += 2 * .pi * frequency / Self.sampleRate
                let attack = time < Self.attack ? 0.5 - 0.5 * cos(.pi * time / Self.attack) : 1
                output[index] += sin(phase) * attack * exp(-time / drop.decay)
            }
        }
        let fade = min(count, Int(Self.fadeOut * Self.sampleRate))
        for index in 0..<fade { output[count - 1 - index] *= Double(index) / Double(fade) }
        let loudest = output.map(abs).max() ?? 1
        return output.map { $0 / loudest * peak }
    }

    /// WAV, 16 бит, моно.
    func wav() -> Data {
        let samples = samples()
        var data = Data()
        func append<T: FixedWidthInteger>(_ value: T) {
            withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
        }
        let rate = UInt32(Self.sampleRate)
        let size = UInt32(samples.count * 2)
        data.append(contentsOf: "RIFF".utf8)
        append(36 + size)
        data.append(contentsOf: "WAVEfmt ".utf8)
        append(UInt32(16))
        append(UInt16(1))
        append(UInt16(1))
        append(rate)
        append(rate * 2)
        append(UInt16(2))
        append(UInt16(16))
        data.append(contentsOf: "data".utf8)
        append(size)
        for sample in samples { append(Int16(max(-1, min(1, sample)) * 32_767)) }
        return data
    }
}

/// Играет звуки по одному: новый обрывает прошлый.
final class AppSoundPlayer {
    static let shared = AppSoundPlayer()

    private var players: [AppSound: NSSound] = [:]

    func play(_ sound: AppSound) {
        guard AppPreferences.shared.soundEnabled else { return }
        players.values.forEach { $0.stop() }
        if players[sound] == nil { players[sound] = NSSound(data: sound.wav()) }
        players[sound]?.play()
    }
}
