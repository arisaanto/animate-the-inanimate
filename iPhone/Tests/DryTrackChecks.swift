import AVFoundation

// Build 69: the clean voice track is a tap on the ordinary submix, which is muted (volume 0) in what you hear.
// Checks, offline on the Mac, that the tap still receives the full signal while the main output stays silent.
let rate = 22_050.0
let mono = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1)!
let stereo = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2)!
let engine = AVAudioEngine()
let player = AVAudioPlayerNode()
let bus = AVAudioMixerNode()
try! engine.enableManualRenderingMode(.offline, format: stereo, maximumFrameCount: 4096)
engine.attach(player); engine.attach(bus)
engine.connect(player, to: bus, fromBus: 0, toBus: 0, format: mono)
engine.connect(bus, to: engine.mainMixerNode, fromBus: 0, toBus: 1, format: mono)
let tone = AVAudioPCMBuffer(pcmFormat: mono, frameCapacity: AVAudioFrameCount(rate))!
tone.frameLength = tone.frameCapacity
for n in 0..<Int(tone.frameLength) { tone.floatChannelData![0][n] = 0.3 * sin(2 * .pi * 440 * Float(n) / Float(rate)) }
player.volume = 0.5
bus.volume = 0
let lock = NSLock()
var tapped = 0.0, tapCount = 0
bus.installTap(onBus: 0, bufferSize: 1024, format: nil) { buffer, _ in
    lock.lock(); defer { lock.unlock() }
    for n in 0..<Int(buffer.frameLength) { let v = Double(buffer.floatChannelData![0][n]); tapped += v * v }
    tapCount += Int(buffer.frameLength)
}
try! engine.start()
player.scheduleBuffer(tone)
player.play()
let out = AVAudioPCMBuffer(pcmFormat: stereo, frameCapacity: 4096)!
var heard = 0.0, frames = 0
while frames < Int(rate * 0.8) {
    guard (try? engine.renderOffline(4096, to: out)) == .success else { break }
    for c in 0..<2 { for n in 0..<Int(out.frameLength) { let v = Double(out.floatChannelData![c][n]); heard += v * v } }
    frames += Int(out.frameLength)
}
Thread.sleep(forTimeInterval: 0.3)
lock.lock()
let tapRMS = tapCount > 0 ? (tapped / Double(tapCount)).squareRoot() : 0
lock.unlock()
let heardRMS = frames > 0 ? (heard / Double(2 * frames)).squareRoot() : 0
let expected = 0.3 * 0.5 / 2.0.squareRoot()
print(String(format: "dry tap RMS %.4f (expected %.4f, player volume applied), heard RMS %.6f, tapped frames %d", tapRMS, expected, heardRMS, tapCount))
guard tapCount > 0 else { print("FAIL: the tap on a muted submix received nothing"); exit(1) }
guard abs(tapRMS - expected) < 0.02 else { print("FAIL: dry tap level is not the ordinary level"); exit(1) }
guard heardRMS < 1e-4 else { print("FAIL: the muted submix is audible in the main output"); exit(1) }
print("dry track checks passed")
