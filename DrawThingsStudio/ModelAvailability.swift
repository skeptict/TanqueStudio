//
//  ModelAvailability.swift
//  TanqueStudio
//
//  One answer to "is this model in Draw Things' list", for every surface that asks.
//

import Foundation

/// Whether Draw Things' reported inventory contains a model.
///
/// ## ⚠️ Absence means "cannot confirm", not "will fail"
///
/// Draw Things' model list is its own **file inventory** (`EchoReply.files`, see
/// `DrawThingsGRPCClient.fetchModels`), and **Bridge Mode renders models that are
/// not on disk.** Measured 2026-09-07: `krea_2_turbo_q8p.ckpt` is absent from one
/// lab server's list of 524 and rendered there in 23.2 s; so is every LTX
/// checkpoint. Both are in daily use.
///
/// So **every caller must warn, never block.** A hard refusal in `generateInpaint`
/// survived until 2026-09-09, when it rejected a Qwen Edit model that renders fine
/// from Generate one panel over (`1bbf577`). Don't reintroduce one without a way to
/// ask Draw Things what it can actually serve.
///
/// This lives on its own rather than inside a feature's file because every surface
/// that renders asks the question — Generate, inpaint, the metadata applier, the
/// Render Queue, and since 2026-10-30 StoryFlow and Story Studio (through
/// `StoryFlowEngine`) and the Style Browser — and each inline copy had to
/// independently remember the empty-list rule below.
enum ModelAvailability {

    /// ⚠️ **An empty `known` means the inventory could not be fetched, not that
    /// nothing is installed.** Treating that as "every model is unavailable" would
    /// turn an unreachable Draw Things into a wall of warnings about every job —
    /// a connection problem wearing the wrong error. This guard is the load-bearing
    /// part of the whole check, and the reason it is worth having in one place.
    ///
    /// An empty `model` is likewise not this function's complaint to make; callers
    /// that care already refuse it earlier with "Select a model first."
    static func isAvailable(_ model: String, in known: [DrawThingsModel]) -> Bool {
        guard !known.isEmpty else { return true }
        let name = model.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return true }
        return known.contains { $0.filename == name || $0.name == name }
    }

    // MARK: - Where a model is

    /// Where a model can be found. Names a place, never a promise: DT+ needs Bridge Mode on
    /// in Draw Things, and nothing on the wire says whether it is.
    enum Place: Equatable, CaseIterable {
        case server
        case dtPlus
        case neither
        /// Not on the server, and DT+ couldn't be checked.
        case notOnServer
        /// The server couldn't be checked, and DT+ doesn't settle it.
        case unknown

        /// For a recipe or a job. Nil when there is nothing sure to say.
        var label: String? {
            switch self {
            case .server:      return "On this server"
            case .dtPlus:      return "On DT+"
            case .neither:     return "Not found on either"
            case .notOnServer: return "Not on this server"
            case .unknown:     return nil
            }
        }

        /// A menu group's title, which has no tooltip to explain itself with.
        var groupTitle: String {
            switch self {
            case .dtPlus:  return "On DT+ (needs Bridge Mode)"
            case .neither: return "Not found on this server or DT+"
            default:       return label ?? "Other"
            }
        }

        var help: String {
            switch self {
            case .server:      return "The connected Draw Things has this model."
            case .dtPlus:      return "This server doesn\u{2019}t have the model, but Draw Things\u{2019} cloud does. It renders correctly only if Bridge Mode is on in Draw Things. Tanque Studio can\u{2019}t see that setting."
            case .neither:     return "Neither this server nor DT+ lists the model. Draw Things may render with a different one and say nothing."
            case .notOnServer: return "This server doesn\u{2019}t list the model, and DT+\u{2019}s list couldn\u{2019}t be checked."
            case .unknown:     return ""
            }
        }

        /// Worth a warning color, as against a condition worth stating.
        var isDoubtful: Bool { self == .neither || self == .notOnServer }
    }

    static func place(of model: String, onServer known: [DrawThingsModel],
                      dtPlus: Set<String> = DTPlusCatalog.shared.files) -> Place {
        let name = model.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return .unknown }
        if !known.isEmpty, isAvailable(name, in: known) { return .server }
        if dtPlus.contains(name) { return .dtPlus }
        if known.isEmpty { return .unknown }
        return dtPlus.isEmpty ? .notOnServer : .neither
    }

    /// The same, for the server in use now, from the last list it gave.
    static func placeOnCurrentServer(of model: String?) -> Place {
        guard let model else { return .unknown }
        let settings = AppSettings.shared
        return place(of: model, onServer: RenderLedger.shared.modelList(host: settings.dtHost, port: settings.dtPort))
    }

    // MARK: - Notices

    /// True when every one of `models` is on DT+, so the notice is a condition, not a doubt.
    static func onlyNeedsBridge(_ models: [String], dtPlus: Set<String> = DTPlusCatalog.shared.files) -> Bool {
        !models.isEmpty && models.allSatisfy { dtPlus.contains($0.trimmingCharacters(in: .whitespaces)) }
    }

    /// One line for a model the server doesn't list.
    static func shortNotice(for model: String, dtPlus: Set<String> = DTPlusCatalog.shared.files) -> String {
        if onlyNeedsBridge([model], dtPlus: dtPlus) {
            return "\u{201C}\(model)\u{201D} isn\u{2019}t on this server. DT+ has it, if Bridge Mode is on in Draw Things."
        }
        return dtPlus.isEmpty
            ? "\u{201C}\(model)\u{201D} isn\u{2019}t on this server. DT+ couldn\u{2019}t be checked."
            : "\u{201C}\(model)\u{201D} isn\u{2019}t on this server or on DT+. Draw Things may use a different model."
    }

    /// The notice for a surface that renders with models the server doesn't list. Names
    /// them, because the whole failure is not knowing which one Draw Things quietly swapped
    /// out, and says plainly when the answer depends on Bridge Mode.
    ///
    /// - Parameter outputs: what this surface saves, in the plural ("these renders").
    static func unlistedWarning(for models: [String], outputs: String,
                                dtPlus: Set<String> = DTPlusCatalog.shared.files) -> String {
        let bridged = models.filter { onlyNeedsBridge([$0], dtPlus: dtPlus) }
        let doubtful = models.filter { !bridged.contains($0) }
        let mislabelled = "says nothing, and \(outputs) are saved labelled with a model that was never used."
        var parts: [String] = []
        if !doubtful.isEmpty {
            let it = doubtful.count == 1 ? "it" : "them"
            parts.append(dtPlus.isEmpty
                ? "\(subject(doubtful)) in Draw Things' model list. Bridge Mode may still fetch \(it) — but if it "
                    + "can't, Draw Things renders with a different model and " + mislabelled
                : "\(subject(doubtful)) on this server or on DT+. Draw Things may render with a different model. "
                    + "If it does, it " + mislabelled)
        }
        if !bridged.isEmpty {
            let it = bridged.count == 1 ? "it" : "them"
            parts.append("\(subject(bridged)) on this server. DT+ has \(it), if Bridge Mode is on in Draw Things. "
                       + "If it's off, Draw Things renders with a different model and " + mislabelled)
        }
        return parts.joined(separator: " ")
    }

    private static func subject(_ models: [String]) -> String {
        let names = models.map { "“\($0)”" }.joined(separator: ", ")
        return models.count == 1 ? "Model \(names) isn't" : "Models \(names) aren't"
    }
}
