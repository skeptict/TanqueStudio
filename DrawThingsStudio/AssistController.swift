//
//  AssistController.swift
//  TanqueStudio
//
//  Assist's state and its running request. Owned by DashboardRootView, like
//  StyleBrowserController, so a run started in Generate keeps going — and its
//  result or error is still there — after leaving Generate. The Assist section
//  is a DisclosureGroup, so collapsing it used to throw a run away too.
//

import AppKit
import Foundation

@MainActor
@Observable
final class AssistController {

    /// What one run sends. Snapshotted when Run is pressed, so changing the canvas
    /// or the model mid-run can't change what the request was.
    struct Request {
        let systemPrompt: String
        let input: String
        let model: String
        let baseURL: String
        let provider: LLMProvider
        let apiKey: String
        let images: [NSImage]
    }

    private(set) var operations: [LLMOperation] = []
    var selectedOperationID: String?
    var inputText = ""
    var resultText: String?
    var errorText: String?
    /// The user's override of the operation's default image source. Reset when the
    /// operation changes, so each one opens on the source its author intended.
    var imageSourceOverride: LLMImageSource?
    private(set) var isProcessing = false
    /// Set by the ⌘K bar: open the Assist section on the selected operation
    /// without running it (the ✨ button's trigger runs the first operation).
    /// The Generate drawer expands the section and clears this.
    var revealRequested = false

    /// The input has been filled at least once. Re-entering Generate must not
    /// overwrite what the user typed with the prompt again.
    @ObservationIgnored private(set) var didFillInput = false
    @ObservationIgnored private var runTask: Task<Void, Never>?
    /// Bumped per run and on Stop, so a request that comes back late can't
    /// overwrite a newer run's result.
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private let send: (Request) async throws -> String

    init(send: @escaping (Request) async throws -> String = AssistController.liveSend) {
        self.send = send
    }

    static func liveSend(_ request: Request) async throws -> String {
        try await LLMService.runOperation(
            systemPrompt: request.systemPrompt,
            input: request.input,
            model: request.model,
            baseURL: request.baseURL,
            provider: request.provider,
            apiKey: request.apiKey,
            images: request.images)
    }

    var currentOperation: LLMOperation? {
        operations.first { $0.id == selectedOperationID } ?? operations.first
    }

    func loadOperationsIfNeeded() {
        if operations.isEmpty { reloadOperations() }
    }

    func reloadOperations() {
        operations = LLMOperationLoader.loadAll()
        if !operations.contains(where: { $0.id == selectedOperationID }) {
            selectedOperationID = operations.first?.id
        }
    }

    /// Fills the input from the prompt the current operation starts from.
    func fillInput(metadataPrompt: String?, prompt: String) {
        didFillInput = true
        guard let op = currentOperation else { return }
        guard op.usesCurrentPrompt else { inputText = ""; return }
        // The selected image's metadata prompt wins over the generation prompt —
        // they are intentionally separate in v2.
        let meta = metadataPrompt ?? ""
        inputText = meta.isEmpty ? prompt : meta
    }

    /// A finished result or error goes; a run in progress is left to finish.
    func clearOutcome() {
        guard !isProcessing else { return }
        resultText = nil
        errorText = nil
    }

    @discardableResult
    func run(_ request: Request) -> Task<Void, Never>? {
        guard !isProcessing else { return nil }
        generation += 1
        let run = generation
        isProcessing = true
        errorText = nil
        resultText = nil

        let task = Task { [weak self, send] in
            let outcome: Result<String, Error>
            do { outcome = .success(try await send(request)) } catch { outcome = .failure(error) }
            guard let self, self.generation == run else { return }
            switch outcome {
            case .success(let text): self.resultText = text
            case .failure(let error):
                // Stop isn't a failure.
                if !(error is CancellationError || Task.isCancelled || (error as? URLError)?.code == .cancelled) {
                    self.errorText = error.localizedDescription
                }
            }
            self.isProcessing = false
            self.runTask = nil
        }
        runTask = task
        return task
    }

    /// Cancels the request in flight. Shows nothing afterwards, not an error.
    func stop() {
        guard isProcessing else { return }
        generation += 1
        runTask?.cancel()
        runTask = nil
        isProcessing = false
    }
}
