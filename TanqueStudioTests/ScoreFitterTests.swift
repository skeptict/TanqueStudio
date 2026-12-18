import XCTest
import AVFoundation
import AppKit
import TanqueLoopsCore
@testable import Tanque_Studio

/// Score this clip, phase 1: decoding the clip's Draw Things audio, mixing a
/// score with it, and the WAV the exporter muxes. The mux test reads the
/// written movie back rather than trusting the writer (see VideoAssemblerAudioTests).
final class ScoreFitterTests: XCTestCase {

    private var scratch: URL!

    override func setUpWithError() throws {
        scratch = FileManager.default.temporaryDirectory
            .appendingPathComponent("scorefit-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: scratch)
    }

    // MARK: — Fixtures

    /// A sine WAV written by AVAudioFile, in Float32, as Draw Things' audio is saved.
    private func sineWAV(rate: Double, channels: AVAudioChannelCount, seconds: Double,
                         hz: Double = 440, amplitude: Float = 0.5) throws -> Data {
        let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: channels)!
        let frames = AVAudioFrameCount(seconds * rate)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames)!
        buffer.frameLength = frames
        for c in 0..<Int(channels) {
            for i in 0..<Int(frames) {
                buffer.floatChannelData![c][i] = amplitude * Float(sin(2 * .pi * hz * Double(i) / rate))
            }
        }
        let url = scratch.appendingPathComponent("sine-\(UUID().uuidString).wav")
        // Scoped: AVAudioFile finalises the WAV header only when it is released,
        // so reading the file while it is still open reads an empty WAV.
        do {
            let file = try AVAudioFile(forWriting: url, settings: format.settings)
            try file.write(from: buffer)
        }
        return try Data(contentsOf: url)
    }

    private func constant(_ value: Float, count: Int) -> ScoreFitter.Stereo {
        ScoreFitter.Stereo(mono: [Float](repeating: value, count: count))
    }

    // MARK: — Mix

    func testMixAtZeroPercentIsTheScoreAlone() {
        let score = constant(0.3, count: 100)
        XCTAssertEqual(ScoreFitter.mix(score: score, drawThings: constant(0.5, count: 100), level: 0), score)
        XCTAssertEqual(ScoreFitter.mix(score: score, drawThings: nil, level: 0.4), score)
    }

    func testMixSumsWithGainOnDrawThingsSide() {
        let mixed = ScoreFitter.mix(score: constant(0.3, count: 10), drawThings: constant(0.5, count: 10), level: 0.4)
        XCTAssertEqual(mixed.left[3], 0.5, accuracy: 1e-6)
        XCTAssertEqual(mixed.right[9], 0.5, accuracy: 1e-6)
    }

    func testMixScalesDownInsteadOfClipping() {
        let cancel = ScoreFitter.mix(score: constant(0.9, count: 10), drawThings: constant(-0.9, count: 10), level: 1)
        XCTAssertEqual(cancel.left[0], 0, accuracy: 1e-6)
        // 0.9 + 0.9 = 1.8 everywhere: scaled to fit, not flattened at 1 with the shape lost.
        var score = constant(0.9, count: 10)
        score.left[5] = 0.45
        let loud = ScoreFitter.mix(score: score, drawThings: constant(0.9, count: 10), level: 1)
        XCTAssertEqual(loud.left.max()!, 1, accuracy: 1e-6)
        XCTAssertEqual(loud.left[5], 1.35 / 1.8, accuracy: 1e-6, "relative levels survive")
        let low = ScoreFitter.mix(score: constant(-0.9, count: 10), drawThings: constant(-0.9, count: 10), level: 1)
        XCTAssertEqual(low.right.min()!, -1, accuracy: 1e-6)
    }

    func testMatchGainBringsDrawThingsToTheScoreLoudness() {
        let gain = ScoreFitter.matchGain(score: constant(0.1, count: 100), drawThings: constant(0.02, count: 100))
        XCTAssertEqual(gain, 5, accuracy: 1e-4)
        // Louder Draw Things audio is brought down, too.
        XCTAssertEqual(ScoreFitter.matchGain(score: constant(0.1, count: 100), drawThings: constant(0.4, count: 100)),
                       0.25, accuracy: 1e-4)
    }

    func testMatchGainIsCappedAndLeavesSilenceAlone() {
        XCTAssertEqual(ScoreFitter.matchGain(score: constant(0.5, count: 100), drawThings: constant(0.002, count: 100)),
                       ScoreFitter.maxMatchGain)
        XCTAssertEqual(ScoreFitter.matchGain(score: constant(0.5, count: 100), drawThings: constant(0.0005, count: 100)), 1)
        XCTAssertEqual(ScoreFitter.matchGain(score: constant(0, count: 100), drawThings: constant(0.2, count: 100)), 1)
    }

    func testMatchGainMeasuresOnlyTheSharedLength() {
        var dt = constant(0.02, count: 200)
        for i in 100..<200 { dt.left[i] = 0.9; dt.right[i] = 0.9 }   // past the score's end
        XCTAssertEqual(ScoreFitter.matchGain(score: constant(0.1, count: 100), drawThings: dt), 5, accuracy: 1e-4)
    }

    func testMixKeepsTheScoreLengthWhateverDrawThingsLengthIs() {
        let score = constant(0.1, count: 100)
        let short = ScoreFitter.mix(score: score, drawThings: constant(0.2, count: 60), level: 1)
        XCTAssertEqual(short.count, 100)
        XCTAssertEqual(short.left[59], 0.3, accuracy: 1e-6)
        XCTAssertEqual(short.left[60], 0.1, accuracy: 1e-6, "past Draw Things' end only the score sounds")
        let long = ScoreFitter.mix(score: score, drawThings: constant(0.2, count: 300), level: 1)
        XCTAssertEqual(long.count, 100)
    }

    // MARK: — Decode

    func testDecodesA48kStereoFloatWAVUnchanged() throws {
        let wav = try sineWAV(rate: 48_000, channels: 2, seconds: 0.5)
        let stereo = try ScoreFitter.decode(wav: wav)
        XCTAssertEqual(stereo.count, 24_000)
        XCTAssertEqual(stereo.left[1_000], 0.5 * Float(sin(2 * .pi * 440 * 1_000 / 48_000.0)), accuracy: 1e-6)
        XCTAssertEqual(stereo.left, stereo.right)
    }

    func testARateAndChannelMismatchIsConvertedNotAssumed() throws {
        // 16 kHz mono: the library's old default, which once played LTX 3× too slow.
        let wav = try sineWAV(rate: 16_000, channels: 1, seconds: 1)
        let stereo = try ScoreFitter.decode(wav: wav)
        // Length tracks the true duration, so playback speed is right.
        XCTAssertEqual(Double(stereo.count), 48_000, accuracy: 48_000 * 0.01)
        // Pitch survives: count rising zero crossings in the middle 0.5 s.
        let mid = Array(stereo.left[12_000..<36_000])
        let rises = zip(mid, mid.dropFirst()).filter { $0 < 0 && $1 >= 0 }.count
        XCTAssertEqual(Double(rises), 220, accuracy: 3)
        // Mono goes to both sides, not just the left.
        XCTAssertEqual(stereo.left, stereo.right)
        XCTAssertGreaterThan(stereo.right.map(abs).max() ?? 0, 0.4)
    }

    func testGarbageIsRefused() {
        XCTAssertThrowsError(try ScoreFitter.decode(wav: Data("not audio at all".utf8)))
    }

    // MARK: — Encode and mux

    func testTrackIs16BitStereo48k() {
        let audio = ScoreFitter.track(constant(0.25, count: 480))
        XCTAssertEqual(audio.channels, 2)
        XCTAssertEqual(audio.sampleRate, 48_000)
        XCTAssertEqual(audio.wav.count, 44 + 480 * 4)
        let first = audio.wav.subdata(in: 44..<46).withUnsafeBytes { $0.load(as: Int16.self) }
        XCTAssertEqual(first, Int16(0.25 * 32767))
    }

    func testAScoredMovieCarriesAnAudioTrackOfTheClipLength() async throws {
        // 25 frames at 25 fps: a one-second clip, scored with a real loop.
        var frames: [URL] = []
        for i in 0..<25 {
            let image = NSImage(size: NSSize(width: 64, height: 32))
            image.lockFocus()
            NSColor(calibratedHue: CGFloat(i) / 25, saturation: 0.8, brightness: 0.8, alpha: 1).setFill()
            NSRect(x: 0, y: 0, width: 64, height: 32).fill()
            image.unlockFocus()
            let rep = NSBitmapImageRep(data: image.tiffRepresentation!)!
            let url = scratch.appendingPathComponent(String(format: "f%03d.png", i))
            try rep.representation(using: .png, properties: [:])!.write(to: url)
            frames.append(url)
        }
        let loop = ScoreFitter.Stereo(mono: LoopScoreSource.render(document: .demo, source: .chain, duration: 1))
        let audio = ScoreFitter.track(ScoreFitter.mix(score: loop, drawThings: nil, level: 0))
        let movie = scratch.appendingPathComponent("scored.mp4")
        try await VideoAssembler.assemble(frameURLs: frames, fps: 25, audio: audio, to: movie)

        let asset = AVURLAsset(url: movie)
        let tracks = try await asset.loadTracks(withMediaType: .audio)
        XCTAssertEqual(tracks.count, 1)
        let range = try await tracks[0].load(.timeRange)
        XCTAssertEqual(range.duration.seconds, 1, accuracy: 0.05)
    }

    // MARK: — Metadata

    func testTheRecordJoinsTheConfigWithoutDisturbingIt() throws {
        let config = #"{"model":"ltx_2.3.ckpt","seed":42,"c":"a lighthouse"}"#
        let comment = try XCTUnwrap(ScoreFitter.comment(config, adding: ["source": "tanqueloops", "bpm": 68]))
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(comment.utf8)) as? [String: Any])
        XCTAssertEqual(root["model"] as? String, "ltx_2.3.ckpt")
        XCTAssertEqual(root["seed"] as? Int, 42)
        XCTAssertEqual(root["c"] as? String, "a lighthouse")
        XCTAssertEqual((root["score"] as? [String: Any])?["bpm"] as? Int, 68)
    }

    func testANonJSONCommentIsKeptWhole() throws {
        let comment = try XCTUnwrap(ScoreFitter.comment("just text", adding: ["bpm": 90]))
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(comment.utf8)) as? [String: Any])
        XCTAssertEqual(root["config"] as? String, "just text")
        XCTAssertNotNil(root["score"])
        XCTAssertNotNil(ScoreFitter.comment(nil, adding: ["bpm": 90]))
    }

    func testTheLoopInTheMetadataReRendersTheSoundtrack() throws {
        let record = try LoopScoreSource.Record(document: .demo, source: .pattern(.B), startBar: 0).json()
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(record.utf8)) as? [String: Any])
        let comment = try XCTUnwrap(ScoreFitter.comment(#"{"seed":1}"#, adding: object))
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(comment.utf8)) as? [String: Any])
        let score = try JSONSerialization.data(withJSONObject: try XCTUnwrap(root["score"]))
        let back = try XCTUnwrap(LoopScoreSource.Record.from(json: String(decoding: score, as: UTF8.self)))
        XCTAssertEqual(back.loop, .demo)
        XCTAssertEqual(back.exportSource, .pattern(.B))
    }

    // MARK: — Excerpt (YuE2 scores)

    /// A "song" whose sample i is i itself, so an excerpt shows where it came from.
    private func ramp(seconds: Double) -> ScoreFitter.Stereo {
        let n = Int(seconds * ScoreFitter.sampleRate)
        let samples = (0..<n).map { Float($0) }
        return ScoreFitter.Stereo(left: samples, right: samples.map { -$0 })
    }

    func testAnExcerptIsTheClipsLengthFromTheStart() {
        let cut = ScoreFitter.excerpt(of: ramp(seconds: 47), start: 5, duration: 2, fadeIn: 0, fadeOut: 0)
        XCTAssertEqual(cut.count, 96_000)
        XCTAssertEqual(cut.left.first, 240_000)          // 5 s in
        XCTAssertEqual(cut.left.last, 335_999)
        XCTAssertEqual(cut.right.first, -240_000)        // channels stay apart
    }

    func testAnExcerptFadesInAndOut() {
        let flat = ScoreFitter.Stereo(mono: [Float](repeating: 1, count: 48_000 * 4))
        let cut = ScoreFitter.excerpt(of: flat, start: 0, duration: 2)
        XCTAssertEqual(cut.left[0], 0)
        XCTAssertEqual(cut.left[12_000], 0.5, accuracy: 0.001)   // halfway through the 0.5 s fade in
        XCTAssertEqual(cut.left[48_000], 1)                      // the middle is untouched
        XCTAssertEqual(cut.left[cut.count - 1], 0)
        XCTAssertEqual(cut.left[cut.count - 1 - 12_000], 0.5, accuracy: 0.001)
    }

    func testAFadeIsAtMostHalfAShortClip() {
        let flat = ScoreFitter.Stereo(mono: [Float](repeating: 1, count: 48_000))
        let cut = ScoreFitter.excerpt(of: flat, start: 0, duration: 0.4)   // two 0.5 s fades won't fit
        XCTAssertEqual(cut.count, 19_200)
        XCTAssertEqual(cut.left[9_599], 1, accuracy: 0.001)    // peak in the middle
        XCTAssertEqual(cut.left[0], 0)
        XCTAssertEqual(cut.left[cut.count - 1], 0)
    }

    func testAStartTooLateMovesBackSoTheExcerptIsFull() {
        let cut = ScoreFitter.excerpt(of: ramp(seconds: 10), start: 9.5, duration: 2, fadeIn: 0, fadeOut: 0)
        XCTAssertEqual(cut.count, 96_000)
        XCTAssertEqual(cut.left.last, 479_999)                  // ends on the song's last sample
        XCTAssertEqual(ScoreFitter.excerptStart(songSeconds: 10, start: 9.5, duration: 2), 8)
        XCTAssertEqual(ScoreFitter.excerptStart(songSeconds: 10, start: -3, duration: 2), 0)
    }

    func testASongShorterThanTheClipIsPaddedWithSilence() {
        let cut = ScoreFitter.excerpt(of: ramp(seconds: 1), start: 0, duration: 3, fadeIn: 0, fadeOut: 0)
        XCTAssertEqual(cut.count, 144_000)
        XCTAssertEqual(cut.left[47_999], 47_999)
        XCTAssertEqual(cut.left[48_000], 0)
        XCTAssertEqual(cut.left.last, 0)
    }

    func testA24BitFLACAsYuE2WritesItDecodesToItsLength() throws {
        // YuE2 Studio's songs are 48 kHz stereo FLAC from a 24-bit source.
        let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2)!
        let frames: AVAudioFrameCount = 48_000
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames)!
        buffer.frameLength = frames
        for i in 0..<Int(frames) {
            buffer.floatChannelData![0][i] = 0.5 * Float(sin(2 * .pi * 440 * Double(i) / 48_000))
            buffer.floatChannelData![1][i] = 0.25 * Float(sin(2 * .pi * 220 * Double(i) / 48_000))
        }
        let url = scratch.appendingPathComponent("song.flac")
        do {
            let settings: [String: Any] = [AVFormatIDKey: kAudioFormatFLAC, AVSampleRateKey: 48_000,
                                           AVNumberOfChannelsKey: 2, AVLinearPCMBitDepthKey: 24]
            let file = try AVAudioFile(forWriting: url, settings: settings)
            try file.write(from: buffer)
        }
        let song = try ScoreFitter.decode(wav: Data(contentsOf: url))
        XCTAssertEqual(song.count, 48_000)
        XCTAssertEqual(song.left.map(abs).max()!, 0.5, accuracy: 0.01)
        XCTAssertEqual(song.right.map(abs).max()!, 0.25, accuracy: 0.01)
    }
}
