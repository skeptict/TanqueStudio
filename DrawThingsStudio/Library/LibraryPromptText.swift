import Foundation

// The text half of the Library's NSFW prompt check: finding where a Takeout prompt's
// negative half starts, and the word list that settles the obvious prompts.

/// Splits the prompt text of a Google Takeout image, which holds `prompt-negative` glued
/// together with a bare dash and nothing to tell it from the dash in "close-up".
///
/// It learns from images whose own metadata keeps the two apart. Measured on 703 Takeout
/// texts whose Draw Things original is also in the library, each left out of the evidence
/// used on it: 631 right, 25 wrong (all of them a negative it missed, never one it made
/// up), 47 unsure. Splitting at the first dash got 206 wrong, at the last 99.
nonisolated struct LibraryPromptSplitter {
    enum Result: Equatable {
        /// The prompt without its negative half (the whole text if it has none).
        case prompt(String)
        case unsure
    }

    private let prompts: Set<String>
    private let negatives: Set<String>
    /// How much more often a word is seen in negatives than in prompts (log ratio).
    private let weights: [String: Double]
    private let unseenWeight: Double
    /// The best split must beat the next best by this much.
    static let margin = 4.0

    init(known: [(prompt: String, negative: String)]) {
        prompts = Set(known.map { Self.trim($0.prompt) }.filter { !$0.isEmpty })
        negatives = Set(known.map { Self.trim($0.negative) }.filter { !$0.isEmpty })
        var inPrompts: [String: Int] = [:], inNegatives: [String: Int] = [:]
        for p in prompts { for w in Set(Self.words(Array(p.utf8)).map(\.word)) { inPrompts[w, default: 0] += 1 } }
        for n in negatives { for w in Set(Self.words(Array(n.utf8)).map(\.word)) { inNegatives[w, default: 0] += 1 } }
        let np = Double(prompts.count + 2), nn = Double(negatives.count + 2)
        func weight(_ n: Int, _ p: Int) -> Double {
            max(-3, min(3, log((Double(n) + 0.5) / nn) - log((Double(p) + 0.5) / np)))
        }
        var w: [String: Double] = [:]
        for word in Set(inPrompts.keys).union(inNegatives.keys) {
            w[word] = weight(inNegatives[word] ?? 0, inPrompts[word] ?? 0)
        }
        weights = w
        unseenWeight = weight(0, 0)
    }

    func split(_ raw: String) -> Result {
        let text = Self.trim(raw)
        let bytes = Array(text.utf8)
        let dashes = bytes.indices.filter { bytes[$0] == UInt8(ascii: "-") }
        guard !dashes.isEmpty else { return .prompt(text) }
        func head(_ i: Int) -> String { Self.trim(String(decoding: bytes[..<i], as: UTF8.self)) }
        func tail(_ i: Int) -> String { Self.trim(String(decoding: bytes[(i + 1)...], as: UTF8.self)) }

        if let i = dashes.first(where: { negatives.contains(tail($0)) }) { return .prompt(head(i)) }
        if let i = dashes.first(where: { prompts.contains(head($0)) }) { return .prompt(head(i)) }

        // Score every dash by how negative-like the words after it are; no split scores 0.
        let words = Self.words(bytes)
        var scored: [(score: Double, at: Int?)] = [(0, nil)]
        var total = 0.0, next = words.count - 1
        for i in dashes.reversed() {
            while next >= 0, words[next].start > i { total += weights[words[next].word] ?? unseenWeight; next -= 1 }
            scored.append((total, i))
        }
        scored.sort { $0.score != $1.score ? $0.score > $1.score : ($0.at ?? .max) < ($1.at ?? .max) }
        let best = scored[0]
        let bestTail = best.at.map(tail) ?? ""
        let second = scored.dropFirst().first { ($0.at.map(tail) ?? "") != bestTail }
        if let second, best.score - second.score < Self.margin { return .unsure }
        return .prompt(best.at.map(head) ?? text)
    }

    private static func trim(_ s: String) -> String { s.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// Lowercased runs of a–z and 0–9, with where each starts. Bytes, not Characters:
    /// this runs over tens of thousands of long prompts.
    static func words(_ bytes: [UInt8]) -> [(word: String, start: Int)] {
        var out: [(String, Int)] = [], current: [UInt8] = [], start = 0
        for (i, b) in bytes.enumerated() {
            let lower = (65...90).contains(b) ? b + 32 : b
            if (97...122).contains(lower) || (48...57).contains(lower) {
                if current.isEmpty { start = i }
                current.append(lower)
            } else if !current.isEmpty {
                out.append((String(decoding: current, as: UTF8.self), start)); current.removeAll(keepingCapacity: true)
            }
        }
        if !current.isEmpty { out.append((String(decoding: current, as: UTF8.self), start)) }
        return out
    }
}

/// The words that settle a prompt without asking a model. Finding none doesn't make a
/// prompt safe; the model decides those.
nonisolated enum LibraryPromptWords {
    /// Enough on their own to call an image "maybe".
    private static let clear: Set<String> = [
        "nsfw", "nude", "nudes", "nudity", "naked", "topless", "bottomless", "nipple", "nipples", "areola", "areolas",
        "breasts", "boob", "boobs", "tits", "cleavage", "lingerie", "panties", "bikini", "bikinis", "swimsuit", "swimwear",
        "underwear", "genital", "genitals", "vagina", "pussy", "penis", "erotic", "erotica", "porn", "pornographic",
        "sexual", "seductive", "boudoir", "orgasm", "masturbating", "masturbates", "masturbation", "fetish",
        "bdsm", "hentai",
    ]
    /// Too often innocent to decide on ("sheer cliff", "cock" the bird, "same sex", a "sexy" knight in full armour).
    private static let doubtful: Set<String> = ["ass", "cock", "sheer", "sex", "sexy", "bra", "breast", "thong", "bondage", "buttocks"]
    private static let negations: Set<String> = ["no", "not", "non", "without", "never", "avoid", "zero"]

    /// The first clear word, unless a "no" or "without" comes just before it.
    static func clearWord(in text: String) -> String? {
        let words = LibraryPromptSplitter.words(Array(text.utf8)).map(\.word)
        for (i, w) in words.enumerated() where clear.contains(w) || (w == "see" && words.dropFirst(i + 1).first == "through") {
            if words[max(0, i - 3)..<i].contains(where: negations.contains) { continue }
            return w == "see" ? "see-through" : w
        }
        return nil
    }

    static func hasAnyWord(in text: String) -> Bool {
        LibraryPromptSplitter.words(Array(text.utf8)).contains { clear.contains($0.word) || doubtful.contains($0.word) }
    }
}
