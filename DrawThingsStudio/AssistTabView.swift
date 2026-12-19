import SwiftUI
import AppKit
import SwiftData
import TipKit

// MARK: - Assist
//
// The LLM-assist surface. Hosted by the Focus Room drawer's "Assist" section
// (DashboardFocusPanels). Extracted from GenerateRightPanel.swift when the
// unreachable classic right panel around it was removed.

// MARK: - Assist Tab

struct AssistTabView: View {
    @Bindable var vm: GenerateViewModel
    /// Owned by DashboardRootView, so a run outlives this view: leaving Generate or
    /// collapsing the Assist section no longer throws it away.
    @Bindable var assist: AssistController
    @Environment(\.modelContext) private var modelContext
    let canvasScale: CGFloat
    let canvasOffset: CGSize
    let canvasSize: CGSize

    private var currentOp: LLMOperation? { assist.currentOperation }

    /// The shared LLM model setting — the same one Compose's picker writes, so it is
    /// read live rather than copied in on appear.
    private var modelName: Binding<String> {
        Binding(get: { AppSettings.shared.llmModelName },
                set: { AppSettings.shared.llmModelName = $0 })
    }

    // MARK: — Image source

    private var activeImageSource: LLMImageSource {
        assist.imageSourceOverride ?? currentOp?.imageSource ?? .canvas
    }

    /// The images the current source resolves to, in the order they'd be sent.
    private func images(for source: LLMImageSource) -> [NSImage] {
        switch source {
        case .canvas:      return [vm.generatedImage].compactMap { $0 }
        case .sourceImage: return [vm.sourceImage].compactMap { $0 }
        case .moodboard:   return vm.moodboardEntries.map(\.image)
        }
    }

    /// What Run will actually send. Falls back through the other sources when the
    /// chosen one is empty — on a cold start the canvas is nil, and silently
    /// disabling Run with no explanation is worse than quietly using the image
    /// the user does have. The thumbnail label shows which one won.
    private var resolvedImages: [NSImage] {
        let chosen = images(for: activeImageSource)
        if !chosen.isEmpty { return chosen }
        for fallback in [LLMImageSource.canvas, .sourceImage, .moodboard]
        where fallback != activeImageSource {
            let images = images(for: fallback)
            if !images.isEmpty { return images }
        }
        return []
    }

    /// The source `resolvedImages` actually came from, for labelling.
    private var effectiveImageSource: LLMImageSource? {
        if !images(for: activeImageSource).isEmpty { return activeImageSource }
        return [LLMImageSource.canvas, .sourceImage, .moodboard]
            .first { $0 != activeImageSource && !images(for: $0).isEmpty }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {

                // — Operation picker
                operationPicker

                // — Image source (image operations only)
                if currentOp?.usesImage == true {
                    imageSection
                }

                // — Input field
                inputSection

                // — Result preview (shown after run)
                if let result = assist.resultText {
                    resultPreview(result)
                }

                // — Run button (hidden while result is pending)
                if assist.resultText == nil {
                    runButton
                }

                // — Error
                if let error = assist.errorText {
                    HStack(alignment: .top, spacing: 6) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundStyle(.orange)
                        Text(error)
                            .font(.caption)
                    }
                }

                Divider()

                // — Send to generator
                sendSection

                Divider()

                // — Model override
                LLMModelPicker(modelName: modelName)

                // — Footer links
                footerLinks
            }
            .padding(12)
        }
        .onAppear {
            assist.loadOperationsIfNeeded()
            // Only the first time: coming back to Generate keeps what was typed.
            if !assist.didFillInput { refreshInput() }
            checkPendingTrigger()
        }
        .onReceive(NotificationCenter.default.publisher(for: .tanqueLLMOperationsFolderChanged)) { _ in
            assist.reloadOperations()
        }
        .onChange(of: vm.pendingLLMTrigger) { _, pending in
            if pending { checkPendingTrigger() }
        }
        .onChange(of: assist.selectedOperationID) { _, _ in
            refreshInput()
            // Drop the override so the new operation opens on its own default
            // source rather than inheriting the last one's.
            assist.imageSourceOverride = nil
            assist.clearOutcome()
        }
        .onChange(of: vm.selectedGalleryID) { _, _ in
            refreshInput()
            assist.clearOutcome()
        }
    }

    // MARK: — Operation picker

    private var operationPicker: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("OPERATION")
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(.secondary)

            HStack(spacing: 6) {
                Picker("", selection: Binding(
                    get: { currentOp?.id ?? "" },
                    set: { assist.selectedOperationID = $0 }
                )) {
                    let builtIns = assist.operations.filter(\.isBuiltIn)
                    let userOps  = assist.operations.filter { !$0.isBuiltIn }

                    if !builtIns.isEmpty {
                        Section("Built-in") {
                            ForEach(builtIns) { op in
                                Text(op.name).tag(op.id)
                            }
                        }
                    }
                    if !userOps.isEmpty {
                        Section("My Operations") {
                            ForEach(userOps) { op in
                                Text(op.name).tag(op.id)
                            }
                        }
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .frame(maxWidth: .infinity)
                .disabled(assist.isProcessing)
                .help(assist.isProcessing ? "Stop the running operation to pick another." : "The LLM operation Run sends.")

                // Built-in / user badge
                if let op = currentOp {
                    Text(op.isBuiltIn ? "BUILT-IN" : "MINE")
                        .font(.system(size: 8, weight: .bold))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(op.isBuiltIn
                            ? Color.blue.opacity(0.15)
                            : Color.green.opacity(0.15))
                        .foregroundStyle(op.isBuiltIn ? .blue : .green)
                        .clipShape(RoundedRectangle(cornerRadius: 4))
                }
            }

            // Description (input_hint from frontmatter)
            if let hint = currentOp?.inputHint, !hint.isEmpty {
                Text(hint)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .italic()
                    .padding(.horizontal, 6)
                    .padding(.vertical, 4)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.secondary.opacity(0.05))
                    .clipShape(RoundedRectangle(cornerRadius: 5))
            }
        }
    }

    // MARK: — Image source

    private var imageSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("IMAGE")
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(.secondary)

            HStack(spacing: 8) {
                imageThumbnail

                VStack(alignment: .leading, spacing: 3) {
                    Picker("", selection: Binding(
                        get: { activeImageSource },
                        set: { assist.imageSourceOverride = $0 }
                    )) {
                        ForEach(LLMImageSource.allCases, id: \.self) { source in
                            Text(source.displayName).tag(source)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)

                    Text(imageStatusText)
                        .font(.system(size: 9))
                        .foregroundStyle(resolvedImages.isEmpty ? .orange : .secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Text("Needs a vision-capable model (llava, qwen2.5-vl, gemma3…). A text-only model will answer without looking at the image.")
                .font(.system(size: 9))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder
    private var imageThumbnail: some View {
        let size: CGFloat = 52
        ZStack {
            RoundedRectangle(cornerRadius: 6)
                .fill(Color.secondary.opacity(0.08))
            if let first = resolvedImages.first {
                Image(nsImage: first)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            } else {
                Image(systemName: "photo")
                    .font(.system(size: 16))
                    .foregroundStyle(.tertiary)
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .overlay(
            RoundedRectangle(cornerRadius: 6)
                .strokeBorder(Color.secondary.opacity(0.2), lineWidth: 1)
        )
        // Count badge for a multi-image send, so "Moodboard (all)" doesn't look
        // like it is only sending the one picture in the thumbnail.
        .overlay(alignment: .bottomTrailing) {
            if resolvedImages.count > 1 {
                Text("\(resolvedImages.count)")
                    .font(.system(size: 8, weight: .bold))
                    .padding(.horizontal, 4)
                    .padding(.vertical, 1)
                    .background(Color.black.opacity(0.65))
                    .foregroundStyle(.white)
                    .clipShape(Capsule())
                    .padding(3)
            }
        }
    }

    private var imageStatusText: String {
        guard let effective = effectiveImageSource else {
            return "No image available — generate one, load one, or add to the moodboard."
        }
        let count = resolvedImages.count
        let noun = count == 1 ? "1 image" : "\(count) images"
        return effective == activeImageSource
            ? "Sending \(noun)."
            : "\(activeImageSource.displayName) is empty — sending \(noun) from \(effective.displayName)."
    }

    // MARK: — Input

    private var inputSection: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 4) {
                Text(currentOp?.usesImage == true ? "NOTES (OPTIONAL)"
                     : currentOp?.usesCurrentPrompt == false ? "CONCEPT" : "INPUT")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                TextBoxActions(text: $assist.inputText, tint: .secondary)
            }
            TextEditor(text: $assist.inputText)
                .font(.caption)
                .frame(minHeight: 72, maxHeight: 120)
                .scrollContentBackground(.hidden)
                .background(Color.secondary.opacity(0.06))
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .overlay(
                    RoundedRectangle(cornerRadius: 6)
                        .strokeBorder(Color.secondary.opacity(0.2), lineWidth: 1)
                )
        }
    }

    // MARK: — Result preview

    private func resultPreview(_ result: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("RESULT")
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(Color.green)

            Text(result)
                .font(.caption)
                .foregroundStyle(.primary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(8)
                .background(Color.green.opacity(0.06))
                .overlay(
                    RoundedRectangle(cornerRadius: 6)
                        .strokeBorder(Color.green.opacity(0.25), lineWidth: 1)
                )
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .textSelection(.enabled)

            // Primary action
            Button {
                vm.prompt = result
                assist.resultText = nil
                vm.generate(in: modelContext)
            } label: {
                Label("Apply & Generate", systemImage: "paintbrush.fill")
                    .font(.callout.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
            }
            .buttonStyle(.borderedProminent)

            // Secondary actions
            HStack(spacing: 6) {
                Button {
                    vm.prompt = result
                    assist.resultText = nil
                } label: {
                    Text("Apply Prompt")
                        .font(.caption.weight(.medium))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 5)
                }
                .buttonStyle(.bordered)

                Button {
                    assist.clearOutcome()
                } label: {
                    Text("Discard")
                        .font(.caption)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 5)
                }
                .buttonStyle(.bordered)
            }
        }
    }

    // MARK: — Send section

    private var sendSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("SEND TO GENERATOR")
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(.secondary)

            let promptToSend = assist.resultText ?? assist.inputText

            HStack(spacing: 6) {
                Button {
                    vm.prompt = promptToSend
                } label: {
                    Text("Prompt")
                        .font(.caption.weight(.medium))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 5)
                }
                .buttonStyle(.bordered)
                .disabled(promptToSend.trimmingCharacters(in: .whitespaces).isEmpty)

                Button {
                    proposeImageConfig(title: "Send Config", prompt: nil)
                } label: {
                    Text("Config")
                        .font(.caption.weight(.medium))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 5)
                }
                .buttonStyle(.bordered)
                .disabled(vm.currentMetadata == nil)

                Button {
                    proposeImageConfig(title: "Send Both", prompt: promptToSend)
                } label: {
                    Text("Both")
                        .font(.caption.weight(.medium))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 5)
                }
                .buttonStyle(.bordered)
                .disabled(promptToSend.trimmingCharacters(in: .whitespaces).isEmpty
                          || vm.currentMetadata == nil)
            }

            Button {
                vm.sourceImage = croppedCanvasImage(image: vm.generatedImage, canvasScale: canvasScale, canvasOffset: canvasOffset, canvasSize: canvasSize)
            } label: {
                Label("Use as img2img Source", systemImage: "photo.on.rectangle.angled")
                    .font(.caption.weight(.medium))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 5)
            }
            .buttonStyle(.bordered)
            .disabled(vm.generatedImage == nil)
        }
    }

    /// Config and Both: the displayed image's settings go through the recipe drawer's
    /// change list, as the drawer's Send Config does, with Undo after Replace. Both's
    /// prompt (Assist's result) goes in only once the settings do, so Cancel leaves
    /// everything as it was, and Undo takes it back out with the settings. Neither touches the img2img source; they never did.
    private func proposeImageConfig(title: String, prompt: String?) {
        guard let meta = vm.currentMetadata else { return }
        RecipeSession.shared.propose(
            title: title,
            proposed: RecipeState.fromImage(meta, current: RecipeSession.state(of: vm)),
            provenance: "From the displayed image\u{2019}s metadata", vm: vm,
            note: prompt == nil
                ? "The prompt and the img2img source stay as they are."
                : "The prompt comes from Assist; the img2img source stays as it is.",
            matchesMessage: prompt == nil ? "Config already matches" : "Config already matches \u{00B7} prompt sent",
            replacesPromptOrSource: prompt != nil,
            afterApply: { if let prompt { vm.prompt = prompt } })
    }

    // MARK: — Run button

    @ViewBuilder
    private var runButton: some View {
        if assist.isProcessing {
            HStack(spacing: 6) {
                HStack(spacing: 6) {
                    ProgressView().scaleEffect(0.7).frame(width: 14, height: 14)
                    Text("Running…")
                        .font(.callout.weight(.semibold))
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 7)

                Button { assist.stop() } label: {
                    Label("Stop", systemImage: "stop.fill")
                        .font(.callout.weight(.semibold))
                        .padding(.vertical, 7)
                        .padding(.horizontal, 4)
                }
                .buttonStyle(.bordered)
                .help("Cancel the request. It keeps running if you only leave Generate.")
            }
        } else {
            Button { runCurrentOperation() } label: {
                HStack(spacing: 6) {
                    Image(systemName: "wand.and.stars")
                    Text("Run")
                        .font(.callout.weight(.semibold))
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 7)
            }
            .buttonStyle(.borderedProminent)
            .disabled(!canRun)
        }
    }

    /// An image operation runs on the picture alone — its text input is optional
    /// notes, so the usual non-empty-input requirement would wrongly block it.
    private var canRun: Bool {
        guard let op = currentOp,
              !modelName.wrappedValue.trimmingCharacters(in: .whitespaces).isEmpty else { return false }
        if op.usesImage { return !resolvedImages.isEmpty }
        return !assist.inputText.trimmingCharacters(in: .whitespaces).isEmpty
    }

    // MARK: — Footer

    private var footerLinks: some View {
        HStack {
            Button {
                ImageFolderAccess.revealInFinder(
                    LLMOperationLoader.userOperationsFolder(),
                    bookmark: AppSettings.shared.llmOperationsFolderBookmark)
            } label: {
                Label("Open Operations Folder", systemImage: "folder")
                    .font(.caption)
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)

            Spacer()

            Button {
                NotificationCenter.default.post(name: .tanqueNavigateToSettings, object: nil)
            } label: {
                Label("LLM Settings", systemImage: "gearshape")
                    .font(.caption)
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
        }
    }

    // MARK: — Logic

    private func refreshInput() {
        assist.fillInput(metadataPrompt: vm.currentMetadata?.prompt, prompt: vm.prompt)
    }

    /// The ✨ button. Ignored while a run is going — that one keeps its result.
    private func checkPendingTrigger() {
        guard vm.pendingLLMTrigger else { return }
        vm.pendingLLMTrigger = false
        guard !assist.isProcessing else { return }
        assist.loadOperationsIfNeeded()
        assist.selectedOperationID = assist.operations.first?.id
        refreshInput()
        runCurrentOperation()
    }

    private func runCurrentOperation() {
        guard let op = currentOp, canRun else { return }
        assist.run(.init(
            systemPrompt: op.systemPrompt,
            input: assist.inputText.trimmingCharacters(in: .whitespaces),
            model: modelName.wrappedValue.trimmingCharacters(in: .whitespaces),
            baseURL: AppSettings.shared.llmEffectiveBaseURL,
            provider: AppSettings.shared.llmProvider,
            apiKey: AppSettings.shared.llmAPIKey,
            images: op.usesImage ? resolvedImages : []))
    }
}

// MARK: - Action Button

// MARK: - Crop helper

/// Returns the visible crop of `image` based on the current canvas zoom state,
/// or the full image when at 1× scale. Returns nil if image is nil.
fileprivate func croppedCanvasImage(image: NSImage?,
                                    canvasScale: CGFloat,
                                    canvasOffset: CGSize,
                                    canvasSize: CGSize) -> NSImage? {
    guard let image else { return nil }
    guard canvasScale > 1.05 else { return image }

    guard let cgImage = image.cgImage(forProposedRect: nil,
                                       context: nil, hints: nil) else { return image }
    let imageSize = CGSize(width: cgImage.width, height: cgImage.height)
    let canvasW = canvasSize.width
    let canvasH = canvasSize.height
    guard canvasW > 0, canvasH > 0 else { return image }

    let paddedW = canvasW - 32
    let paddedH = canvasH - 32
    let imageAspect = imageSize.width / imageSize.height
    let canvasAspect = paddedW / paddedH

    let fittedW: CGFloat
    let fittedH: CGFloat
    if imageAspect > canvasAspect {
        fittedW = paddedW
        fittedH = paddedW / imageAspect
    } else {
        fittedH = paddedH
        fittedW = paddedH * imageAspect
    }

    let fittedOriginX = (canvasW - fittedW) / 2
    let fittedOriginY = (canvasH - fittedH) / 2

    let visibleW = canvasW / canvasScale
    let visibleH = canvasH / canvasScale
    let centerX = canvasW / 2
    let centerY = canvasH / 2
    let visibleOriginX = centerX - visibleW / 2 - canvasOffset.width  / canvasScale
    let visibleOriginY = centerY - visibleH / 2 + canvasOffset.height / canvasScale

    let clipX    = max(visibleOriginX, fittedOriginX)
    let clipY    = max(visibleOriginY, fittedOriginY)
    let clipMaxX = min(visibleOriginX + visibleW, fittedOriginX + fittedW)
    let clipMaxY = min(visibleOriginY + visibleH, fittedOriginY + fittedH)
    guard clipMaxX > clipX, clipMaxY > clipY else { return image }

    let scaleX = imageSize.width  / fittedW
    let scaleY = imageSize.height / fittedH
    let cropX  = (clipX - fittedOriginX) * scaleX
    let cropY  = (clipY - fittedOriginY) * scaleY
    let cropW  = (clipMaxX - clipX) * scaleX
    let cropH  = (clipMaxY - clipY) * scaleY

    // Flip Y: AppKit origin is bottom-left, SwiftUI is top-left
    let flippedCropY = imageSize.height - cropY - cropH
    let cropRect = CGRect(x: cropX, y: flippedCropY, width: cropW, height: cropH)

    guard let cropped = cgImage.cropping(to: cropRect) else { return image }
    let scale = image.size.width > 0 ? CGFloat(cgImage.width) / image.size.width : 1.0
    return NSImage(cgImage: cropped,
                   size: CGSize(width: cropW / scale, height: cropH / scale))
}
