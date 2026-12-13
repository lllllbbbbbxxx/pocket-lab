import LabCore
import Foundation

@main struct Smoke {
    @MainActor static func main() async throws {
        let mock = MockTransport(automaticallyGenerateIMU: false)
        let adapter = StickS3Adapter(descriptor: mock.device, transport: mock)
        let registry = DeviceRegistry()
        try registry.register(adapter)
        try await adapter.connect()
        let runner = CreationRunner(registry: registry)
        try await runner.start(CreationTemplates.shakeStopwatch(targetID: mock.device.id))
        func shake() {
            mock.emitIMU(ax: 0, ay: 0, az: 1)
            mock.emitIMU(ax: 1, ay: 0, az: 1)
        }
        func waitFor(_ count: Int) async throws {
            for _ in 0..<150 {
                if runner.completedExecutionCount == count { return }
                try await Task.sleep(for: .milliseconds(100))
            }
            fatalError("Trigger did not complete")
        }
        print("iOS simulator", ProcessInfo.processInfo.operatingSystemVersionString)
        shake()
        try await waitFor(1)
        precondition(runner.context.isTiming)
        let initial = mock.displayedText
        try await Task.sleep(for: .seconds(1))
        precondition(mock.displayedText != initial)
        print("running", initial, mock.displayedText)
        shake()
        try await waitFor(2)
        let frozen = mock.displayedText
        let elapsed = runner.context.elapsedTime
        try await Task.sleep(for: .seconds(1))
        precondition(!runner.context.isTiming && mock.displayedText == frozen && elapsed >= 1)
        print("paused", frozen)
        shake()
        try await waitFor(3)
        precondition(runner.context.isTiming && runner.context.elapsedTime < elapsed)
        print("restarted", mock.displayedText)
        runner.stop()
        try await Task.sleep(for: .milliseconds(500))
        precondition(mock.imuStream == nil && !runner.context.isTiming)
        print("STOPWATCH SIMULATOR PASS")
    }
}
