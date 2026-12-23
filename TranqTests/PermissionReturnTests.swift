import Testing
import Foundation
@testable import Tranq

@MainActor
@Suite(.serialized)
struct PermissionReturnTests {
    private final class State { var granted = false; var open = true; var returns = 0; var checks = 0 }

    private func make(_ state: State, attempts: Int = 100) -> PermissionReturn {
        PermissionReturn(interval: 0.01, attempts: attempts, isWindowOpen: { state.open }, bringBack: { state.returns += 1 })
    }

    private func wait(_ condition: () -> Bool) async throws {
        for _ in 0..<200 where !condition() { try await Task.sleep(for: .milliseconds(10)) }
    }

    @Test func windowReturnsOnceAccessIsGranted() async throws {
        let state = State(), back = make(state)
        back.wait(for: { state.checks += 1; return state.granted })
        try await wait { state.checks > 2 }
        #expect(state.returns == 0)
        state.granted = true
        try await wait { state.returns > 0 }
        try await Task.sleep(for: .milliseconds(60))
        #expect(state.returns == 1)
    }

    @Test func closedWindowStaysClosed() async throws {
        let state = State(), back = make(state)
        state.open = false
        state.granted = true
        var granted = false
        back.wait(for: { state.granted }, onGranted: { granted = true })
        try await wait { granted }
        #expect(granted)
        #expect(state.returns == 0)
    }

    @Test func waitingEndsByItself() async throws {
        let state = State(), back = make(state, attempts: 3)
        back.wait(for: { state.checks += 1; return false })
        try await wait { state.checks >= 3 }
        try await Task.sleep(for: .milliseconds(80))
        #expect(state.checks == 3)
    }
}
