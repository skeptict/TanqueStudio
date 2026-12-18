//
//  ScoreFitter.swift
//  TanqueStudio
//
//  Score this clip (Docs/yue2-score-clip-spec.md): turns a score into the one
//  soundtrack `VideoAssembler` muxes, mixing in the clip's own Draw Things audio
//  when the user asks for it.
//
//  Everything here works on 48 kHz stereo float buffers. The score sources
//  produce that rate already; Draw Things' track is decoded and, when its rate
//  or channel count differs, converted with AVAudioConverter, never assumed.
//

import Foundation
import AVFoundation

nonisolated enum ScoreFitterError: LocalizedError {
    case undecodable
    case conversionFailed

    var errorDescription: String? {
        switch self {
        case .undecodable:      "The clip’s Draw Things audio couldn’t be read."
        case .conversionFailed: "The clip’s Draw Things audio couldn’t be converted to 48 kHz stereo."
        }
    }
}

nonisolated enum ScoreFitter {

    static let sampleRate = 48_000.0

    /// Two channels at `sampleRate`, the same length.
    struct Stereo: Equatable {
        var left: [Float]
        var right: [Float]
        var count: Int { left.count }

        init(left: [Float], right: [Float]) {
            precondition(left.count == right.count)
            self.left = left
            self.right = right
        }

        init(mono: [Float]) {
            self.init(left: mono, right: mono)
        }
    }

    // MARK: — Decode

    /// Decodes a WAV (any rate, channel count or sample format AVAudioFile reads)
    /// to 48 kHz stereo. Mono is copied to both sides; more than two channels
    /// keep the first two.
    static func decode(wav: Data) throws -> Stereo {
        // AVAudioFile only reads files. The temp folder is inside the container,
        // so the sandbox can't eat it, as it has eaten .wavs on the render path.
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("score-\(UUID().uuidString).wav")
        try wav.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }

        let file: AVAudioFile
        do { file = try AVAudioFile(forReading: url) } catch { throw ScoreFitterError.undecodable }
        let source = file.processingFormat
        guard file.length > 0,
              let input = AVAudioPCMBuffer(pcmFormat: source, frameCapacity: AVAudioFrameCount(file.length)),
              let chunk = AVAudioPCMBuffer(pcmFormat: source, frameCapacity: 8192)
        else { throw ScoreFitterError.undecodable }
        // Read until the file says it's done. One `read(into:)` into a buffer
        // the size of the whole file is NOT enough: on a 16,000-frame Float32
        // WAV it returned 15,360 and reported success, silently cutting the end.
        while file.framePosition < file.length {
            do { try file.read(into: chunk) } catch { throw ScoreFitterError.undecodable }
            let n = Int(chunk.frameLength)
            guard n > 0 else { break }
            let at = Int(input.frameLength)
            for c in 0..<Int(source.channelCount) {
                (input.floatChannelData![c] + at).update(from: chunk.floatChannelData![c], count: n)
            }
            input.frameLength += AVAudioFrameCount(n)
        }
        guard input.frameLength > 0 else { throw ScoreFitterError.undecodable }

        let target = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 2)!
        if source.sampleRate == target.sampleRate {
            let left = samples(input, channel: 0)
            let right = source.channelCount > 1 ? samples(input, channel: 1) : left
            return Stereo(left: left, right: right)
        }
        return try convert(input, to: target)
    }

    private static func samples(_ buffer: AVAudioPCMBuffer, channel: Int) -> [Float] {
        guard let data = buffer.floatChannelData else { return [] }
        return Array(UnsafeBufferPointer(start: data[channel], count: Int(buffer.frameLength)))
    }

    /// Resamples to `target`, calling the converter until it reports the end of
    /// the stream rather than trusting one call to fill a pre-sized buffer.
    private static func convert(_ input: AVAudioPCMBuffer, to target: AVAudioFormat) throws -> Stereo {
        guard let converter = AVAudioConverter(from: input.format, to: target),
              let chunk = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: 8192) else {
            throw ScoreFitterError.conversionFailed
        }
        // Mono to stereo: copy the one channel to both sides rather than
        // putting it on the left only.
        if input.format.channelCount == 1 { converter.channelMap = [0, 0] }
        var left: [Float] = [], right: [Float] = []
        var fed = false
        while true {
            var error: NSError?
            let status = converter.convert(to: chunk, error: &error) { _, outStatus in
                if fed { outStatus.pointee = .endOfStream; return nil }
                fed = true
                outStatus.pointee = .haveData
                return input
            }
            guard status != .error, error == nil else { throw ScoreFitterError.conversionFailed }
            left += samples(chunk, channel: 0)
            right += samples(chunk, channel: 1)
            if status == .endOfStream || chunk.frameLength == 0 { break }
        }
        return Stereo(left: left, right: right)
    }

    // MARK: — Excerpt

    /// `duration` seconds of `song` from `start`, faded in and out, for a
    /// YuE2 score: songs run far longer than a clip, so the clip gets a cut.
    ///
    /// A start past the point where a full excerpt still fits moves back to
    /// that point; a song shorter than the clip is padded with silence. Each
    /// fade is at most half the excerpt, so a short clip still fades both ways.
    static func excerpt(of song: Stereo, start: Double, duration: Double,
                        fadeIn: Double = 0.5, fadeOut: Double = 0.5) -> Stereo {
        let length = max(0, Int((duration * sampleRate).rounded()))
        let latest = max(0, song.count - length)
        let from = min(max(0, Int((start * sampleRate).rounded())), latest)
        let available = min(length, song.count - from)
        var left = [Float](repeating: 0, count: length)
        var right = [Float](repeating: 0, count: length)
        if available > 0 {
            left.replaceSubrange(0..<available, with: song.left[from..<(from + available)])
            right.replaceSubrange(0..<available, with: song.right[from..<(from + available)])
        }
        let fadeInSamples = min(Int(fadeIn * sampleRate), length / 2)
        let fadeOutSamples = min(Int(fadeOut * sampleRate), length / 2)
        for i in 0..<fadeInSamples {
            let gain = Float(i) / Float(fadeInSamples)
            left[i] *= gain; right[i] *= gain
        }
        for i in 0..<fadeOutSamples {
            let gain = Float(i) / Float(fadeOutSamples)
            left[length - 1 - i] *= gain; right[length - 1 - i] *= gain
        }
        return Stereo(left: left, right: right)
    }

    /// The start actually used for `start`, in seconds (see `excerpt`).
    static func excerptStart(songSeconds: Double, start: Double, duration: Double) -> Double {
        min(max(0, start), max(0, songSeconds - duration))
    }

    // MARK: — Mix

    /// The score, plus Draw Things' audio at `level` (0…1).
    ///
    /// At 0 the score simply replaces the clip's audio. Above 0 the two are
    /// summed with Draw Things' side scaled by `level` (callers level-match it
    /// first, see `matchGain`). If the sum peaks past ±1, the whole mix is scaled
    /// down to fit rather than clipped. The result is always the score's length,
    /// which is the clip's: Draw Things' track is cut or padded with silence to
    /// fit (LTX's runs a few ms short).
    static func mix(score: Stereo, drawThings: Stereo?, level: Float) -> Stereo {
        guard let drawThings, level > 0 else { return score }
        var out = score
        let n = min(score.count, drawThings.count)
        var peak: Float = 0
        for i in 0..<score.count {
            if i < n {
                out.left[i] += drawThings.left[i] * level
                out.right[i] += drawThings.right[i] * level
            }
            peak = max(peak, abs(out.left[i]), abs(out.right[i]))
        }
        if peak > 1 {
            let scale = 1 / peak
            for i in 0..<out.count {
                out.left[i] *= scale
                out.right[i] *= scale
            }
        }
        return out
    }

    /// Below this RMS a track is treated as silence and never boosted: matching
    /// it would only raise its noise floor.
    static let silenceRMS: Float = 0.001
    /// The most `matchGain` will boost Draw Things' audio: +20 dB.
    static let maxMatchGain: Float = 10

    /// The gain that brings Draw Things' audio to the score's loudness (RMS over
    /// the length they share), so the slider means the same thing on every clip:
    /// 100% is as loud as the score, whatever level Draw Things rendered at.
    /// Measured 2026-12-18: an LTX clip at RMS 0.021 under a loop at 0.10 sat
    /// ~21 dB down at 40% without this. Boost is capped at `maxMatchGain`; a
    /// near-silent clip (or score) gets 1.
    static func matchGain(score: Stereo, drawThings: Stereo) -> Float {
        let n = min(score.count, drawThings.count)
        let scoreRMS = rms(score, count: n), drawThingsRMS = rms(drawThings, count: n)
        guard scoreRMS >= silenceRMS, drawThingsRMS >= silenceRMS else { return 1 }
        return min(scoreRMS / drawThingsRMS, maxMatchGain)
    }

    /// RMS over both channels of the first `count` frames.
    static func rms(_ stereo: Stereo, count: Int) -> Float {
        guard count > 0 else { return 0 }
        var sum: Double = 0
        for i in 0..<count {
            sum += Double(stereo.left[i] * stereo.left[i]) + Double(stereo.right[i] * stereo.right[i])
        }
        return Float((sum / Double(2 * count)).squareRoot())
    }

    // MARK: — Encode

    /// 16-bit PCM stereo WAV, the form `VideoAssembler` muxes.
    static func track(_ stereo: Stereo) -> VideoAssembler.Audio {
        let channels = 2
        let byteCount = 44 + stereo.count * channels * 2
        var data = Data(capacity: byteCount)
        func str(_ s: String) { data.append(contentsOf: s.utf8) }
        func u16(_ v: Int) { withUnsafeBytes(of: UInt16(v).littleEndian) { data.append(contentsOf: $0) } }
        func u32(_ v: Int) { withUnsafeBytes(of: UInt32(v).littleEndian) { data.append(contentsOf: $0) } }
        let rate = Int(sampleRate)
        str("RIFF"); u32(byteCount - 8); str("WAVE")
        str("fmt "); u32(16); u16(1); u16(channels)
        u32(rate); u32(rate * channels * 2); u16(channels * 2); u16(16)
        str("data"); u32(stereo.count * channels * 2)
        for i in 0..<stereo.count {
            for s in [stereo.left[i], stereo.right[i]] {
                let v = Int16(max(-1, min(1, s)) * 32767)
                withUnsafeBytes(of: v.littleEndian) { data.append(contentsOf: $0) }
            }
        }
        return VideoAssembler.Audio(wav: data, channels: channels, sampleRate: sampleRate)
    }

    // MARK: — Metadata

    /// Adds the score's record to a movie's metadata comment under `"score"`.
    ///
    /// A series' comment is its first frame's config, a JSON object, so the
    /// record goes in as one more key and the config stays readable as before.
    /// A comment that isn't a JSON object is kept whole under `"config"`.
    static func comment(_ existing: String?, adding record: [String: Any]) -> String? {
        var root: [String: Any] = [:]
        if let existing, !existing.isEmpty {
            if let object = (try? JSONSerialization.jsonObject(with: Data(existing.utf8))) as? [String: Any] {
                root = object
            } else {
                root["config"] = existing
            }
        }
        root["score"] = record
        guard let data = try? JSONSerialization.data(withJSONObject: root, options: [.sortedKeys]) else {
            return existing
        }
        return String(decoding: data, as: UTF8.self)
    }
}
