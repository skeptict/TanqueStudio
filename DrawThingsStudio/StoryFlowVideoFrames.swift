import Foundation

// MARK: - Video lengths by model

/// The clip lengths each video model accepts, for Video Frames and Frames by Dialog.
///
/// Raw values are the StoryFlow Editor's own names for these models. Frame rates aren't
/// here: `DrawThingsGenerationConfig.playbackFPS` is the only source of those.
enum StoryFlowVideoModel: String, CaseIterable {
    case wan, ltx, h3

    /// Nil for families with no known rule; their counts are left alone.
    init?(family: DrawThingsGenerationConfig.ModelFamily) {
        switch family {
        case .wan:     self = .wan
        case .ltx:     self = .ltx
        case .miniMax: self = .h3
        default:       return nil
        }
    }

    var label: String {
        switch self {
        case .wan: return "Wan"
        case .ltx: return "LTX"
        case .h3:  return "H3"
        }
    }

    /// Lengths are `step × n + offset`, plus a single frame.
    private var rule: (step: Int, offset: Int) {
        switch self {
        case .wan: return (4, 1)
        case .ltx: return (8, 1)
        case .h3:  return (17, 5)
        }
    }

    /// Where the Editor's slider ends. A guide for the slider only: longer counts are allowed.
    private var sliderMaximum: Int {
        switch self {
        case .wan: return 129
        case .ltx: return 1001
        case .h3:  return 362
        }
    }

    /// The lengths offered on the slider.
    var lengths: [Int] {
        [1] + stride(from: rule.offset + rule.step, through: sliderMaximum, by: rule.step)
    }

    func isValid(_ frames: Int) -> Bool { roundedUp(frames) == frames }

    /// The shortest valid length that is at least `frames`.
    func roundedUp(_ frames: Int) -> Int {
        guard frames > 1 else { return 1 }
        let (step, offset) = rule
        let steps = max(1, (frames - offset + step - 1) / step)
        return steps * step + offset
    }

    /// The valid lengths either side of one that doesn't fit.
    func nearest(to frames: Int) -> (below: Int, above: Int) {
        let above = roundedUp(frames)
        let below = above - rule.step
        return (below > rule.offset ? below : 1, above)
    }

    func seconds(_ frames: Int) -> Double { Double(frames) / Double(fps) }

    /// Asked of `playbackFPS` by family name, so there is no second table of rates.
    var fps: Int32 {
        DrawThingsGenerationConfig(model: self == .h3 ? "minimax_h3" : rawValue).playbackFPS
    }

    /// Why a count doesn't suit this model, or nil if it does.
    func problem(with frames: Int) -> String? {
        guard !isValid(frames) else { return nil }
        let near = nearest(to: frames)
        return "\(frames) isn\u{2019}t a length \(label) uses. The nearest are \(near.below) and \(near.above)."
    }
}

// MARK: - The frames instruction's value

/// A Video Frames value: a bare count in older projects, or a count with its model.
struct StoryFlowFramesValue: Equatable {
    var frames: Int
    var model: StoryFlowVideoModel?

    init(frames: Int, model: StoryFlowVideoModel? = nil) {
        self.frames = frames
        self.model = model
    }

    init?(rawJSON: String) {
        if let number = StoryFlowEngine.passthroughNumber(rawJSON) {
            guard let frames = Int(exactly: number.rounded(.towardZero)) else { return nil }
            self.init(frames: frames)
        } else if let object = StoryFlowEngine.passthroughObject(rawJSON),
                  let number = StoryFlowEngine.numberValue(object["frames"]),
                  let frames = Int(exactly: number.rounded(.towardZero)) {
            self.init(frames: frames,
                      model: (object["model"] as? String).flatMap { StoryFlowVideoModel(rawValue: $0.lowercased()) })
        } else {
            return nil
        }
    }
}

// MARK: - The folder instructions' values

/// A loop step's path, with the mode or start number newer Editors save beside it.
/// Older projects hold the path alone.
struct StoryFlowLoopValue: Equatable {
    var path: String
    var mode: StoryFlowWildMode = .loop
    /// This step's own start number. Nil in older projects, where the Loop carries it.
    var start: Int?

    init?(rawJSON: String) {
        if let object = StoryFlowEngine.passthroughObject(rawJSON) {
            guard let path = object["path"] as? String else { return nil }
            self.path = path
            mode = StoryFlowWildMode(rawValueOrFallback: (object["wild"] as? String ?? "").lowercased())
            // A missing, null or empty start counts from 0, as in the pipeline.
            if let value = object["start"], !(value is NSNull), value as? String != "" {
                guard let number = StoryFlowEngine.numberValue(value), let start = Int(exactly: number), start >= 0
                else { return nil }
                self.start = start
            } else {
                start = 0
            }
        } else {
            guard let data = rawJSON.data(using: .utf8),
                  case .string(let path)? = try? JSONDecoder().decode(StoryFlowItemValue.self, from: data)
            else { return nil }
            self.path = path
        }
    }
}
