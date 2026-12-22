import AVFoundation
import XCTest

/// Control: Apple's engine and player alone, one buffer, no code of the app.
final class ControlTests: XCTestCase {
    final class Box: @unchecked Sendable { let lock = NSLock(); var s: [Float] = [] }
    func testBarePlayer() async throws {
        async let a: Void = run(false)
        async let b: Void = run(true)
        _ = try await (a, b)
    }

    func run(_ pitch: Bool) async throws {
        do {
            let engine = AVAudioEngine(), player = AVAudioPlayerNode(), tp = AVAudioUnitTimePitch()
            let f = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 2)!
            engine.attach(player); engine.attach(tp); tp.bypass = true
            if pitch { engine.connect(player, to: tp, format: f); engine.connect(tp, to: engine.mainMixerNode, format: f) }
            else { engine.connect(player, to: engine.mainMixerNode, format: f) }
            let b = AVAudioPCMBuffer(pcmFormat: f, frameCapacity: 9 * 44_100)!
            b.frameLength = b.frameCapacity
            for i in 0..<Int(b.frameLength) { for c in 0..<2 { b.floatChannelData![c][i] = Float(0.3 * sin(2 * .pi * 100 * Double(i) / 44_100)) } }
            let box = Box()
            engine.mainMixerNode.installTap(onBus: 0, bufferSize: 4096, format: nil) { buf, _ in
                box.lock.lock(); box.s += UnsafeBufferPointer(start: buf.floatChannelData![0], count: Int(buf.frameLength)); box.lock.unlock()
            }
            try engine.start()
            player.scheduleBuffer(b, completionHandler: nil); player.play()
            try await Task.sleep(for: .seconds(9.6))
            engine.stop()
            let s = box.s
            var clicks = 0, last = -10_000
            for i in 2..<s.count where abs(s[i] - 2 * s[i-1] + s[i-2]) > 0.006 { if i - last > 480 { clicks += 1 }; last = i }
            print("MEASURED control \(Date.now.timeIntervalSince1970) timePitch \(pitch): \(clicks) clicks in 9 s")
        }
    }
}
