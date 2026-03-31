import AVFoundation

final class AudioEngine {

    var onLevel: ((Float) -> Void)?
    var onBuffer: ((AVAudioPCMBuffer, AVAudioTime) -> Void)?

    private var engine: AVAudioEngine?
    private var audioFile: AVAudioFile?
    private var tempFileURL: URL?

    func start() {
        let engine = AVAudioEngine()
        self.engine = engine

        let inputNode = engine.inputNode
        let recordingFormat = inputNode.outputFormat(forBus: 0)

        // Create temp WAV file
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
            .appendingPathExtension("wav")
        self.tempFileURL = tempURL

        do {
            audioFile = try AVAudioFile(
                forWriting: tempURL,
                settings: recordingFormat.settings,
                commonFormat: recordingFormat.commonFormat,
                interleaved: recordingFormat.isInterleaved
            )
        } catch {
            print("[VoiceInput] Failed to create audio file: \(error)")
        }

        inputNode.installTap(onBus: 0, bufferSize: 1024, format: recordingFormat) { [weak self] buffer, time in
            guard let self = self else { return }

            let rms = self.computeRMS(buffer: buffer)
            self.onLevel?(rms)
            self.onBuffer?(buffer, time)

            // Write buffer to WAV file
            do {
                try self.audioFile?.write(from: buffer)
            } catch {
                print("[VoiceInput] Failed to write audio buffer: \(error)")
            }
        }

        do {
            try engine.start()
        } catch {
            print("[VoiceInput] Failed to start audio engine: \(error)")
        }
    }

    func stop() -> URL? {
        engine?.inputNode.removeTap(onBus: 0)
        engine?.stop()
        engine = nil

        // Close the audio file
        audioFile = nil

        let url = tempFileURL
        tempFileURL = nil
        return url
    }

    func computeRMS(buffer: AVAudioPCMBuffer) -> Float {
        guard let channelData = buffer.floatChannelData else { return 0 }
        let channelDataValue = channelData.pointee
        let frameLength = Int(buffer.frameLength)
        guard frameLength > 0 else { return 0 }

        var sum: Float = 0
        for i in 0..<frameLength {
            let sample = channelDataValue[i]
            sum += sample * sample
        }

        let meanSquare = sum / Float(frameLength)
        let rms = sqrtf(meanSquare)

        // Normalize: multiply by 3.0 and clamp to 1.0
        return min(rms * 3.0, 1.0)
    }
}
