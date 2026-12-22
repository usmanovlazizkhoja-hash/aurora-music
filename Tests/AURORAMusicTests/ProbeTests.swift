import AVFoundation
import XCTest
@testable import AURORAMusic

@MainActor
final class ProbeTests: XCTestCase {
    func bend(_ s: [Float]) -> (Float, Int) {
        var best: (Float, Int) = (0, 0)
        for i in 2..<s.count { let b = abs(s[i] - 2 * s[i-1] + s[i-2]); if b > best.0 { best = (b, i) } }
        return best
    }

    func probe(_ name: String, _ action: (AVAudioPlayerNode, AVAudioMixerNode) -> Void) throws {
        let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2)!
        let engine = AVAudioEngine()
        try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 512)
        let player = AVAudioPlayerNode(), mixer = AVAudioMixerNode()
        engine.attach(player); engine.attach(mixer)
        engine.connect(player, to: mixer, format: format)
        engine.connect(mixer, to: engine.mainMixerNode, format: format)
        try engine.start()
        let b = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 48_000)!
        b.frameLength = 48_000
        for f in 0..<48_000 { for c in 0..<2 { b.floatChannelData![c][f] = Float(0.3 * sin(2 * .pi * 100 * Double(f) / 48_000)) } }
        player.scheduleBuffer(b, completionHandler: nil); player.play()
        let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 512)!
        var all: [Float] = []
        for i in 0..<40 {
            if i == 10 { action(player, mixer) }
            _ = try engine.renderOffline(512, to: out)
            all += UnsafeBufferPointer(start: out.floatChannelData![0], count: Int(out.frameLength))
        }
        let silentFrom = (all.lastIndex { abs($0) > 0.0005 } ?? 0) - 5120
        print("MEASURED probe \(name): bend \(bend(all)), silent after \(silentFrom) frames")
    }

    func testProbe() throws {
        try probe("player.volume") { p, _ in p.volume = 0 }
        try probe("mixer.outputVolume") { _, m in m.outputVolume = 0 }
        try probe("stop") { p, _ in p.stop() }
        try probe("mixer AU ramp") { _, m in
            let params = m.auAudioUnit.parameterTree?.allParameters ?? []
            print("MEASURED params", params.map { "\($0.identifier)@\($0.address) ramp=\($0.flags.contains(.flag_CanRamp))" })
            if let v = params.first(where: { $0.displayName.lowercased().contains("volume") }) {
                m.auAudioUnit.scheduleParameterBlock(AUEventSampleTimeImmediate, 480, v.address, 0)
            }
        }
    }

    func tone(_ url: URL, _ f: Double) throws {
        try writeWAV(to: url, seconds: 20) { Float(0.3 * sin(2 * .pi * f * $0)) }
    }

    func testChainLatency() throws {
        let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2)!
        for useChain in [false, true] {
            let engine = AVAudioEngine()
            try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 512)
            let player = AVAudioPlayerNode(), mixer = AVAudioMixerNode(), chain = EffectsChain()
            engine.attach(player); engine.attach(mixer); chain.attach(to: engine)
            engine.connect(player, to: mixer, format: format)
            if useChain { chain.connect(mixer, in: engine, format: format); chain.setRate(1); chain.apply(AudioSettings()) }
            else { engine.connect(mixer, to: engine.mainMixerNode, format: format) }
            try engine.start()
            let b = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 48_000)!
            b.frameLength = 48_000
            for f in 0..<48_000 { for c in 0..<2 { b.floatChannelData![c][f] = 0.3 } }
            player.scheduleBuffer(b, completionHandler: nil); player.play()
            let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 512)!
            var env = ""
            for i in 0..<40 {
                if i == 10 { player.volume = 0 }
                _ = try engine.renderOffline(512, to: out)
                let s = UnsafeBufferPointer(start: out.floatChannelData![0], count: Int(out.frameLength))
                env += String(format: "%.3f ", s.last ?? -1)
            }
            print("MEASURED chain \(useChain): \(env)")
        }
    }

    func testOperations() async throws {
        let dir = URL.temporaryDirectory
        let a = dir.appending(path: "pa.wav"), b = dir.appending(path: "pb.wav"), r = dir.appending(path: "pr.wav")
        try tone(a, 100); try tone(b, 130)
        try writeWAV(to: r, seconds: 60) { Float($0 * 0.01) }
        func t(_ u: URL) -> PlayableTrack { PlayableTrack(id: UUID(), title: u.path, artist: "", album: u.path, fileURL: u, duration: 20) }
        let ops: [(String, (AudioGraphEngine) async throws -> Void)] = [
            ("load", { e in e.pause(); try await e.load(t(b)); _ = e.play() }),
            ("seek", { e in e.seek(to: 7.3) }),
            ("pause", { e in e.pause() }),
            ("pause-resume", { e in e.pause(); try await Task.sleep(for: .milliseconds(200)); _ = e.play() }),
        ]
        for (name, op) in ops {
            let e = AudioGraphEngine()
            try await e.load(t(a)); _ = e.play()
            let rec = OutputRecorder(e)
            try await Task.sleep(for: .milliseconds(733))
            let at = rec.samples.count
            try await op(e)
            try await Task.sleep(for: .milliseconds(500))
            let s = rec.stop().samples
            var env = ""
            for k in stride(from: at - 960, to: min(s.count - 240, at + 14_400), by: 240) {
                env += "\(k):" + String(format: "%.2f ", s[k..<(k + 240)].map { abs($0) }.max() ?? 0)
            }
            print("MEASURED env \(name) hw \(rec.sampleRate) \(env)")
            e.stop()
        }
        let e = AudioGraphEngine()
        try await e.load(t(r)); e.seek(to: 20); _ = e.play()
        try await Task.sleep(for: .milliseconds(500))
        e.pause()
        let p = e.currentTime
        e.engine.stop()
        try await Task.sleep(for: .milliseconds(300))
        let p2 = e.currentTime
        let clock = ContinuousClock.now
        _ = e.play()
        let rec = OutputRecorder(e)
        for _ in 0..<8 {
            try await Task.sleep(for: .milliseconds(100))
            let s = rec.samples
            print("MEASURED resume: before \(p) \(p2), clock \(ContinuousClock.now - clock), now \(e.currentTime), tapped \(s.count), last \((s.last ?? 0) * 100), biggest step \(zip(s, s.dropFirst()).map { abs($0 - $1) }.max() ?? 0)")
        }
        e.stop()
    }
}
