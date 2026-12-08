import AVFoundation

@main
enum SpeechBufferChecks {
    static func main() throws {
        let mono = AVAudioFormat(standardFormatWithSampleRate: 22050, channels: 1)!
        let first = AVAudioPCMBuffer(pcmFormat: mono, frameCapacity: 200)!
        first.frameLength = 200
        let second = AVAudioPCMBuffer(pcmFormat: mono, frameCapacity: 300)!
        second.frameLength = 300
        first.floatChannelData![0].initialize(repeating: 0.2, count: 200)
        second.floatChannelData![0].initialize(repeating: -0.3, count: 300)
        let joined = try SpeechBufferRenderer.combine([first, second], format: mono)
        precondition(joined.frameLength == 500, "Speech chunks must retain their full duration")
        precondition(abs(joined.floatChannelData![0][199] - 0.2) < 0.0001)
        precondition(abs(joined.floatChannelData![0][200] + 0.3) < 0.0001,
                     "Speech chunk boundaries must preserve ordering and samples")

        // System voices can supply different rates and interleaved formats.
        let stereo = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 44100, channels: 2, interleaved: true)!
        let input = AVAudioPCMBuffer(pcmFormat: stereo, frameCapacity: 882)!
        input.frameLength = 882
        input.int16ChannelData![0].initialize(repeating: 4000, count: 1764)
        let converted = try SpeechBufferRenderer.combine([input], format: mono)
        precondition(converted.format == mono)
        precondition(abs(Int(converted.frameLength) - 441) < 10,
                     "Resampling must preserve speech duration")
        let middle = converted.floatChannelData![0][Int(converted.frameLength) / 2]
        precondition(middle.isFinite && middle > 0.08 && middle < 0.2,
                     "Stereo integer speech must produce a sensible mono amplitude")
        do {
            _ = try SpeechBufferRenderer.combine([], format: mono)
            fatalError("Empty speech must fail explicitly")
        } catch {
            precondition((error as NSError).domain == "SpeechBufferRenderer")
        }
        do {
            _ = try SpeechBufferRenderer.combine([first, input], format: mono)
            fatalError("Mixed-format chunks must fail explicitly")
        } catch {
            precondition((error as NSError).domain == "SpeechBufferRenderer")
        }
        print("Passed: speech chunk order, duration, stereo/int16 conversion, resampling, empty and mixed-format rejection.")
    }
}
