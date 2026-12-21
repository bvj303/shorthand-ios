import UIKit

enum MicrophoneEvent {
    case started(sampleRate: Double, getUserMediaMs: Double)
    case info(String)
    case healthy
    case unhealthy
    case samples([Float])
    case interrupted(String)
    case stopped
    case failed(String)
    case processTerminated
}

@MainActor
protocol Microphone: AnyObject {
    var onEvent: ((MicrophoneEvent) -> Void)? { get set }
    func isHosted(in host: UIView) -> Bool
    func move(to host: UIView)
    func start()
    func stop()
    func tearDown()
}

enum AudioLevel {
    /// Loudness from 0 (quiet room) to 1 (loud speech).
    static func normalized(_ samples: [Float]) -> Float {
        guard !samples.isEmpty else { return 0 }
        let meanSquare = samples.reduce(0) { $0 + $1 * $1 } / Float(samples.count)
        guard meanSquare > 0 else { return 0 }
        let decibels = 10 * log10(meanSquare)
        return min(max((decibels + 55) / 40, 0), 1)
    }
}
