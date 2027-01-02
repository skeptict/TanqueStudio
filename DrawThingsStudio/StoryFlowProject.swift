import Foundation

// MARK: - StoryFlowProject
//
// Faithful Codable mirror of the StoryFlow Editor project format produced by
// [Save Project] in CutsceneArtist's StoryFlow Editor. Encode/decode is structural
// (no translation table) so the codec is lossless for all item types — including
// types TanqueStudio cannot yet execute.

//
// Fields Tanque Studio doesn't know are kept in `extra` and written back, so a file
// from a newer Editor survives being opened and saved here.

struct StoryFlowProject {
    var projectName: String
    var items: [StoryFlowItem]
    var promptTriggers: [String: String]
    var configShortcuts: [String: String]
    var poseJSONShortcuts: [String: String]
    var wildcardShortcuts: [String: String]
    /// Top-level fields other than the six above. A shortcut that isn't text also lands
    /// here, under its list's name.
    var extra: [String: StoryFlowItemValue] = [:]
}

struct StoryFlowItem: Equatable {
    var type: String
    var value: StoryFlowItemValue
    /// Fields other than `type` and `value`.
    var extra: [String: StoryFlowItemValue] = [:]
    /// True when the file had no `value` at all, so saving doesn't add one.
    var omitsValue = false
}

/// A JSON key known only at run time.
struct StoryFlowJSONKey: CodingKey {
    let stringValue: String
    var intValue: Int? { nil }
    init(_ string: String) { stringValue = string }
    init?(stringValue: String) { self.stringValue = stringValue }
    init?(intValue: Int) { nil }
}

extension StoryFlowProject: Codable {
    private static let shortcutLists = ["promptTriggers", "configShortcuts",
                                        "poseJSONShortcuts", "wildcardShortcuts"]

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: StoryFlowJSONKey.self)
        projectName = try c.decodeIfPresent(String.self, forKey: .init("projectName")) ?? ""
        items = try c.decode([StoryFlowItem].self, forKey: .init("items"))

        var extra: [String: StoryFlowItemValue] = [:]
        var lists: [String: [String: String]] = [:]
        for key in c.allKeys where key.stringValue != "projectName" && key.stringValue != "items" {
            let value = try c.decode(StoryFlowItemValue.self, forKey: key)
            guard Self.shortcutLists.contains(key.stringValue), case .object(let entries) = value else {
                extra[key.stringValue] = value
                continue
            }
            lists[key.stringValue] = entries.compactMapValues(\.stringValue)
            let notText = entries.filter { $0.value.stringValue == nil }
            if !notText.isEmpty { extra[key.stringValue] = .object(notText) }
        }
        promptTriggers = lists["promptTriggers"] ?? [:]
        configShortcuts = lists["configShortcuts"] ?? [:]
        poseJSONShortcuts = lists["poseJSONShortcuts"] ?? [:]
        wildcardShortcuts = lists["wildcardShortcuts"] ?? [:]
        self.extra = extra
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: StoryFlowJSONKey.self)
        try c.encode(projectName, forKey: .init("projectName"))
        try c.encode(items, forKey: .init("items"))
        let lists = ["promptTriggers": promptTriggers, "configShortcuts": configShortcuts,
                     "poseJSONShortcuts": poseJSONShortcuts, "wildcardShortcuts": wildcardShortcuts]
        for (name, list) in lists {
            let entries = list.mapValues(StoryFlowItemValue.string)
            switch extra[name] {
            case .object(let notText)?:
                try c.encode(notText.merging(entries) { _, text in text }, forKey: .init(name))
            case let other? where list.isEmpty:
                try c.encode(other, forKey: .init(name))
            default:
                try c.encode(entries, forKey: .init(name))
            }
        }
        for (name, value) in extra where !Self.shortcutLists.contains(name) {
            try c.encode(value, forKey: .init(name))
        }
    }
}

extension StoryFlowItem: Codable {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: StoryFlowJSONKey.self)
        type = try c.decode(String.self, forKey: .init("type"))
        omitsValue = !c.contains(.init("value"))
        value = omitsValue ? .null : try c.decode(StoryFlowItemValue.self, forKey: .init("value"))
        for key in c.allKeys where key.stringValue != "type" && key.stringValue != "value" {
            extra[key.stringValue] = try c.decode(StoryFlowItemValue.self, forKey: key)
        }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: StoryFlowJSONKey.self)
        try c.encode(type, forKey: .init("type"))
        if !omitsValue { try c.encode(value, forKey: .init("value")) }
        for (name, value) in extra { try c.encode(value, forKey: .init(name)) }
    }
}

// MARK: - Why a file won't open

enum StoryFlowProjectFileError: LocalizedError, Equatable {
    case unreadable(String)
    case notJSON
    case pipelineExport
    case noSteps
    case badStep(Int)
    case badProject

    var errorDescription: String? {
        switch self {
        case .unreadable(let why):
            return "The file couldn\u{2019}t be read. \(why)"
        case .notJSON:
            return "It isn\u{2019}t valid JSON, so it may be damaged or a different kind of file."
        case .pipelineExport:
            return "It\u{2019}s an exported pipeline, not a project. Open the file made with Save Project in the StoryFlow Editor."
        case .noSteps:
            return "It has no list of steps, so it isn\u{2019}t a StoryFlow project."
        case .badStep(let number):
            return "Step \(number) has no instruction type Tanque Studio can read."
        case .badProject:
            return "Its project details aren\u{2019}t in a form Tanque Studio can read."
        }
    }
}

/// Heterogeneous item value. In the editor format (see `readItemsFromDOM` in
/// StoryflowEditor_260723.html):
///   - flag items (`crop`, `canvasClear`, `loopEnd`, `approve`, …) → Bool `true`
///   - `frames`, `frames8`, `moodboardRemove`                      → Number
///   - everything else, INCLUDING object items whose value is
///     JSON-stringified by the editor's form builder                → String
///
/// Objects, arrays and null are accepted too, so a value in a newer shape doesn't stop
/// the whole file from opening.
///
/// The codec preserves the original JSON type exactly. Do NOT coerce between
/// them — re-encoding `frames` as `"1"` would produce a project the editor and
/// pipeline both mis-handle.
enum StoryFlowItemValue: Codable, Equatable {
    case string(String)
    case bool(Bool)
    case int(Int)
    case double(Double)
    case array([StoryFlowItemValue])
    case object([String: StoryFlowItemValue])
    case null

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        // Order matters. Bool first: JSON `true`/`false` decode as Bool, while
        // the string `"true"` correctly falls through to String. Int before
        // Double so a whole number re-encodes as `1`, not `1.0`.
        if c.decodeNil() {
            self = .null
        } else if let b = try? c.decode(Bool.self) {
            self = .bool(b)
        } else if let i = try? c.decode(Int.self) {
            self = .int(i)
        } else if let d = try? c.decode(Double.self) {
            self = .double(d)
        } else if let s = try? c.decode(String.self) {
            self = .string(s)
        } else if let a = try? c.decode([StoryFlowItemValue].self) {
            self = .array(a)
        } else {
            self = .object(try c.decode([String: StoryFlowItemValue].self))
        }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .bool(let b):   try c.encode(b)
        case .int(let i):    try c.encode(i)
        case .double(let d): try c.encode(d)
        case .string(let s): try c.encode(s)
        case .array(let a):  try c.encode(a)
        case .object(let o): try c.encode(o)
        case .null:          try c.encodeNil()
        }
    }

    /// The same value as `JSONSerialization` would have produced it.
    var foundationValue: Any {
        switch self {
        case .bool(let b):   return b
        case .int(let i):    return i
        case .double(let d): return d
        case .string(let s): return s
        case .array(let a):  return a.map(\.foundationValue)
        case .object(let o): return o.mapValues(\.foundationValue)
        case .null:          return NSNull()
        }
    }

    /// The object this value holds, stored either directly or as JSON text.
    var objectValue: [String: Any]? {
        switch self {
        case .object:
            return foundationValue as? [String: Any]
        case .string(let s):
            return s.data(using: .utf8)
                .flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]
        default:
            return nil
        }
    }

    var stringValue: String? {
        guard case .string(let s) = self else { return nil }
        return s
    }

    var boolValue: Bool? {
        guard case .bool(let b) = self else { return nil }
        return b
    }
}
