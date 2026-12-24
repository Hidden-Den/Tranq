import Testing
import AppKit
@testable import Tranq

@Suite("Звуки")
struct AppSoundsTests {
    private func peak(_ samples: [Double]) -> Double { samples.map(abs).max() ?? 0 }

    @Test("Каждый звук слышен, не перегружен и кончается тишиной", arguments: AppSound.allCases)
    func levels(_ sound: AppSound) {
        let samples = sound.samples()
        #expect(peak(samples) > 0.05)
        #expect(peak(samples) < 0.6)
        #expect(abs(samples.first ?? 1) < 0.001)
        #expect(abs(samples.last ?? 1) < 0.001)
    }

    @Test("Звуки не ниже того, что передают динамики ноутбука", arguments: AppSound.allCases)
    func audibleOnLaptop(_ sound: AppSound) {
        #expect(sound.drops.allSatisfy { min($0.from, $0.to) >= 290 })
    }

    @Test("Старт попадает в микрофон, поэтому он короче четверти секунды и тише «готово»")
    func startIsDiscreet() {
        let start = AppSound.start.samples()
        #expect(Double(start.count) / AppSound.sampleRate < 0.25)
        #expect(peak(start) < peak(AppSound.success.samples()) * 0.8)
    }

    @Test("Ни один звук не звенит: через 0,15 секунды после удара он почти стих", arguments: AppSound.allCases)
    func noRinging(_ sound: AppSound) {
        let samples = sound.samples()
        let last = sound.drops.map(\.at).max() ?? 0
        let tail = samples.dropFirst(Int((last + 0.15) * AppSound.sampleRate))
        #expect(peak(Array(tail)) < peak(samples) * 0.1)
    }

    @Test("Система открывает каждый звук, длительность совпадает", arguments: AppSound.allCases)
    func playable(_ sound: AppSound) throws {
        let player = try #require(NSSound(data: sound.wav()))
        #expect(abs(player.duration - Double(sound.samples().count) / AppSound.sampleRate) < 0.01)
    }
}
