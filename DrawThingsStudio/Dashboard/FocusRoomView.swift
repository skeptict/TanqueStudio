import SwiftUI
import SwiftData
import AppKit

// MARK: - Focus Room: full-bleed canvas + filmstrip + accordion drawer

struct FocusRoomView: View {
    @Bindable var vm: GenerateViewModel
    let assist: AssistController
    let modelContext: ModelContext
    let onSelectImage: (TSImage) -> Void
    /// Opens the Compare board on the images ⌘-clicked in the filmstrip, in the order chosen.
    var onCompare: ([TSImage]) -> Void = { _ in }
    @State private var imageToDelete: TSImage?
    /// The filmstrip images ⌘-clicked for Compare, in the order chosen.
    @State private var compareSelection: [UUID] = []
    @State private var talk = TalkController.shared

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                canvas
                filmstrip
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            FocusRoomDrawer(vm: vm, assist: assist, modelContext: modelContext)
        }
    }

    // MARK: Canvas

    @State private var isDropTargeted = false
    @State private var canvasScale: CGFloat = 1.0
    @State private var canvasOffset: CGSize = .zero

    private var canvas: some View {
        ZStack {
            Color(hex: "#e2d8c0")
            Canvas { context, size in
                let spacing: CGFloat = 26
                var x: CGFloat = 0
                while x < size.width {
                    var y: CGFloat = 0
                    while y < size.height {
                        context.fill(Path(ellipseIn: CGRect(x: x, y: y, width: 1, height: 1)),
                                      with: .color(DashboardDS.text.opacity(0.06)))
                        y += spacing
                    }
                    x += spacing
                }
            }

            // Color draw works on a blank canvas too; paint/crop need an image.
            // Reuses GenerateView's ZoomableEditSurface/InpaintLayer/CropLayer/
            // ColorDrawLayer directly (made non-private on main, 950175c) rather
            // than reimplementing the gesture/coordinate math — same reuse
            // pattern Command Deck used (fd1f3ee).
            if vm.canvasMode == .colorDraw {
                ColorDrawLayer(vm: vm, baseImage: vm.generatedImage,
                               canvasScale: $canvasScale, canvasOffset: $canvasOffset)
            } else if let image = vm.generatedImage {
                if vm.canvasMode == .paint {
                    InpaintLayer(vm: vm, image: image, canvasScale: $canvasScale, canvasOffset: $canvasOffset)
                } else if vm.canvasMode == .crop {
                    CropLayer(vm: vm, image: image, canvasScale: $canvasScale, canvasOffset: $canvasOffset)
                } else {
                    viewModeCanvas
                }
            } else if vm.isGenerating {
                // First-ever generate: no image yet, but still show imageFrame's
                // progress overlay rather than the empty state (matches the
                // original vm.generatedImage == nil && !vm.isGenerating gate).
                imageFrame
            } else {
                VStack(spacing: 12) {
                    Image(systemName: "photo")
                        .font(.system(size: 40))
                        .foregroundStyle(DashboardDS.muted)
                    Text("No image yet")
                        .font(.system(size: 14))
                        .foregroundStyle(DashboardDS.muted2)
                    Text("Generate, or pick from the filmstrip below")
                        .font(TanqueDS.Font.mono(10.5))
                        .foregroundStyle(DashboardDS.muted)
                }
            }

            // Always on top so its dismiss button is never occluded, mirrors
            // GenerateView's errorBanner — neither this fork nor Command Deck
            // surfaced vm.errorMessage anywhere until now.
            if let error = vm.errorMessage {
                CanvasErrorBanner(message: error) { vm.errorMessage = nil }
            }

            // Frame scrubber — a video series is selected (view mode only).
            if vm.canvasMode == .view && vm.isSeriesActive && !vm.isGenerating {
                SeriesScrubberView(vm: vm, style: .dashboard)
            }

            // Mode switcher + per-mode control bars sit above everything else.
            canvasModeToolbar
            // Talk to the studio: view mode only, so it never sits on an edit mode's
            // own controls at the canvas foot. A proposal waits there meanwhile.
            if talk.isOpen && vm.canvasMode == .view {
                VStack {
                    Spacer()
                    StudioTalkBar(vm: vm, modelContext: modelContext,
                                  onClose: { talk.isOpen = false })
                        // Clears the frame scrubber when a series is showing.
                        .padding(.bottom, vm.isSeriesActive && !vm.isGenerating ? 76 : 16)
                }
            }
            if vm.canvasMode == .paint { paintControls }
            if vm.canvasMode == .crop { cropControls }
            if vm.canvasMode == .colorDraw { colorDrawControls }
        }
        .canvasDoesNotSizeWindow()
        .contentShape(Rectangle())
        .overlay {
            if isDropTargeted {
                RoundedRectangle(cornerRadius: 16)
                    .strokeBorder(DashboardDS.brass, style: StrokeStyle(lineWidth: 2, dash: [6]))
                    .padding(24)
            }
        }
        // Matches GenerateView's center-canvas drop behavior: drop any PNG/JPG
        // anywhere on the canvas to import it and read its embedded metadata.
        .dropDestination(for: URL.self) { urls, _ in
            guard let url = urls.first else { return false }
            let ext = url.pathExtension.lowercased()
            guard ext == "png" || ext == "jpg" || ext == "jpeg" else { return false }
            vm.handleDroppedImageURL(url)
            return true
        } isTargeted: { isDropTargeted = $0 }
        .onChange(of: vm.generatedImage) { _, _ in
            resetCanvasView(animated: false)
            vm.exitEditMode()
        }
        .onChange(of: vm.errorMessage) { _, newError in
            if newError != nil {
                resetCanvasView(animated: false)
                vm.exitEditMode()
            }
        }
    }

    // MARK: View-mode pan/zoom

    // The edit layers get pan/zoom from ZoomableEditSurface, where plain drag
    // must keep painting/selecting (pan is ⌥-drag there). View mode has no
    // paint action, so plain drag pans directly. The gestures are shared with
    // the browsers' large views (ZoomPanGestures); the frame here stays Generate's.
    private var viewModeCanvas: some View {
        imageFrame
            .modifier(ZoomPanGestures(scale: $canvasScale, offset: $canvasOffset))
    }

    private func resetCanvasView(animated: Bool) {
        if animated {
            withAnimation(.easeOut(duration: 0.15)) {
                canvasScale = 1.0
                canvasOffset = .zero
            }
        } else {
            canvasScale = 1.0
            canvasOffset = .zero
        }
    }

    // MARK: Edit-mode toolbar (Paint / Crop / Color Draw)

    private var canvasModeToolbar: some View {
        VStack {
            HStack {
                Spacer()
                talkButton
                    .padding(4)
                    .dashboardSurface(cornerRadius: 10)
                    .padding(.top, 16)
                HStack(spacing: 2) {
                    modeButton(.view, system: "hand.draw", help: "View — pinch to zoom, drag to pan, double-click to reset")
                    modeButton(.paint, system: "paintbrush.pointed", help: "Paint a mask to inpaint — \u{2325}-drag to pan, \u{2318}Z to undo strokes")
                    modeButton(.crop, system: "crop", help: "Crop a region — drag to select, \u{2325}-drag to pan")
                    modeButton(.colorDraw, system: "paintpalette", help: "Color draw — paint on image or blank canvas, then send to an edit model. \u{2325}-drag to pan, \u{2318}Z to undo")
                }
                .padding(4)
                .dashboardSurface(cornerRadius: 10)
                .padding(.trailing, 16)
                .padding(.top, 16)
            }
            Spacer()
        }
    }

    /// Opens Talk to the studio (⌘L), leaving an edit mode for it; closes it again.
    private var talkButton: some View {
        Button {
            if talk.isOpen && vm.canvasMode == .view {
                talk.isOpen = false
            } else {
                if vm.canvasMode != .view { vm.exitEditMode() }
                talk.isOpen = true
            }
        } label: {
            Image(systemName: "text.bubble")
                .font(.system(size: 13, weight: .medium))
                .frame(width: 30, height: 26)
                .background(talk.isOpen ? DashboardDS.brass.opacity(0.85) : Color.clear,
                            in: RoundedRectangle(cornerRadius: 6))
                .contentShape(RoundedRectangle(cornerRadius: 6))
                .foregroundStyle(talk.isOpen ? DashboardDS.onBrass : DashboardDS.muted2)
        }
        .buttonStyle(.plain)
        .keyboardShortcut("l", modifiers: .command)
        .help("Talk to the studio (\u{2318}L) \u{2014} say a change, see it before anything renders")
        .accessibilityLabel(talk.isOpen ? "Close Talk to the studio" : "Talk to the studio")
    }

    private func modeButton(_ mode: GenerateViewModel.CanvasMode, system: String, help: String) -> some View {
        let needsImage = mode == .paint || mode == .crop
        let unavailable = needsImage && vm.generatedImage == nil
        return Button {
            switch mode {
            case .paint:     vm.enterPaintMode()
            case .crop:      vm.enterCropMode()
            case .colorDraw: vm.enterColorDrawMode()
            case .view:      vm.exitEditMode()
            }
        } label: {
            Image(systemName: system)
                .font(.system(size: 13, weight: .medium))
                .frame(width: 30, height: 26)
                .background(vm.canvasMode == mode ? DashboardDS.brass.opacity(0.85) : Color.clear,
                            in: RoundedRectangle(cornerRadius: 6))
                // Inactive buttons paint Color.clear, which isn't hit-testable.
                .contentShape(RoundedRectangle(cornerRadius: 6))
                .foregroundStyle(vm.canvasMode == mode ? DashboardDS.onBrass : DashboardDS.muted2)
        }
        .buttonStyle(.plain)
        .disabled(unavailable)
        .opacity(unavailable ? 0.35 : 1)
        .help(help)
    }

    private var paintControls: some View {
        VStack {
            Spacer()
            VStack(spacing: 10) {
                HStack(spacing: 12) {
                    Image(systemName: "paintbrush.pointed").font(.caption).foregroundStyle(DashboardDS.muted2)
                    Slider(value: $vm.brushSize, in: 10...200).frame(width: 140).tint(DashboardDS.brass)
                    Text("\(Int(vm.brushSize))pt")
                        .font(TanqueDS.Font.mono(11)).foregroundStyle(DashboardDS.muted2)
                        .frame(width: 38, alignment: .leading)
                    Divider().frame(height: 18)
                    Button { vm.brushErase.toggle() } label: {
                        Label("Erase", systemImage: "eraser")
                            .font(.caption)
                            .foregroundStyle(vm.brushErase ? DashboardDS.brass : DashboardDS.muted2)
                    }
                    .buttonStyle(.plain)
                    Divider().frame(height: 18)
                    Button { vm.undoStroke() } label: {
                        Image(systemName: "arrow.uturn.backward").font(.caption)
                    }
                    .buttonStyle(.plain)
                    .disabled(!vm.canUndoStroke)
                    .keyboardShortcut("z", modifiers: .command)
                    .help("Undo stroke")
                    Button { vm.redoStroke() } label: {
                        Image(systemName: "arrow.uturn.forward").font(.caption)
                    }
                    .buttonStyle(.plain)
                    .disabled(!vm.canRedoStroke)
                    .keyboardShortcut("z", modifiers: [.command, .shift])
                    .help("Redo stroke")
                    Button { vm.clearMask() } label: {
                        Label("Clear", systemImage: "trash").font(.caption)
                    }
                    .buttonStyle(.plain)
                    .disabled(vm.maskStrokes.isEmpty)
                }
                .foregroundStyle(DashboardDS.muted2)

                // How the inpaint meets the rest of the picture. Both have always
                // been sent to Draw Things — at 1.5 and 0, with no way to change
                // them — and they are what decides whether a repair blends or shows
                // its outline. Ranges are Draw Things' own (0…25, −100…1000); the
                // slider covers the useful part of the outset range.
                HStack(spacing: 12) {
                    Image(systemName: "circle.dashed").font(.caption).foregroundStyle(DashboardDS.muted2)
                    Text("Edge").font(TanqueDS.Font.mono(11)).foregroundStyle(DashboardDS.muted2)
                    Slider(value: $vm.config.maskBlur, in: 0...25).frame(width: 110).tint(DashboardDS.brass)
                    Text(String(format: "%.1f", vm.config.maskBlur))
                        .font(TanqueDS.Font.mono(11)).foregroundStyle(DashboardDS.muted2)
                        .frame(width: 30, alignment: .leading)
                        .help("Mask Blur — feathers the join between the repair and the original. 0 is a hard edge.")
                    Divider().frame(height: 18)
                    Text("Grow").font(TanqueDS.Font.mono(11)).foregroundStyle(DashboardDS.muted2)
                    Slider(value: Binding(
                        get: { Double(vm.config.maskBlurOutset) },
                        set: { vm.config.maskBlurOutset = Int($0.rounded()) }
                    ), in: -32...32, step: 1).frame(width: 110).tint(DashboardDS.brass)
                    Text("\(vm.config.maskBlurOutset)")
                        .font(TanqueDS.Font.mono(11)).foregroundStyle(DashboardDS.muted2)
                        .frame(width: 26, alignment: .leading)
                        .help("Mask Blur Outset — positive pushes the repaired area outward into the surrounding image, negative pulls it in. Each step is one 3×3 pass.")
                    if vm.config.maskBlur != 1.5 || vm.config.maskBlurOutset != 0 {
                        Button {
                            vm.config.maskBlur = 1.5
                            vm.config.maskBlurOutset = 0
                        } label: {
                            Image(systemName: "arrow.counterclockwise").font(.caption)
                        }
                        .buttonStyle(.plain)
                        .help("Back to Draw Things' defaults (1.5 / 0)")
                    }
                }
                .foregroundStyle(DashboardDS.muted2)

                HStack(spacing: 10) {
                    Button {
                        vm.generateInpaint(in: modelContext)
                    } label: {
                        Label("Generate (inpaint)", systemImage: "wand.and.stars")
                            .font(.callout.weight(.medium))
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(DashboardDS.brass)
                    .disabled(!vm.hasMask || vm.isGenerating)
                    Button("Done") { vm.exitEditMode() }
                        .buttonStyle(.bordered)
                }
            }
            .padding(12)
            .dashboardSurface(cornerRadius: 12)
            .padding(.bottom, 16)
        }
    }

    private var cropControls: some View {
        VStack {
            Spacer()
            HStack(spacing: 10) {
                Text(vm.hasCrop ? "Drag to adjust the region" : "Drag to select a region")
                    .font(.caption)
                    .foregroundStyle(DashboardDS.muted2)
                Divider().frame(height: 18)
                Button {
                    vm.cropToImg2img()
                } label: {
                    Label("Use as img2img", systemImage: "photo.on.rectangle.angled")
                        .font(.callout.weight(.medium))
                }
                .buttonStyle(.borderedProminent)
                .tint(DashboardDS.brass)
                .disabled(!vm.hasCrop)
                Button {
                    vm.saveCrop(in: modelContext)
                } label: {
                    Label("Save crop", systemImage: "square.and.arrow.down").font(.callout)
                }
                .buttonStyle(.bordered)
                .disabled(!vm.hasCrop)
                Button("Done") { vm.exitEditMode() }
                    .buttonStyle(.bordered)
            }
            .padding(12)
            .dashboardSurface(cornerRadius: 12)
            .padding(.bottom, 16)
        }
    }

    private var colorDrawControls: some View {
        VStack {
            Spacer()
            VStack(spacing: 10) {
                HStack(spacing: 8) {
                    Text("Color").font(.caption).foregroundStyle(DashboardDS.muted2)
                    let presets: [(Color, String)] = [
                        (.red, "Red"), (.orange, "Orange"), (.yellow, "Yellow"),
                        (.green, "Green"), (.blue, "Blue"), (.purple, "Purple"),
                        (.pink, "Pink"), (.white, "White"), (.black, "Black")
                    ]
                    ForEach(presets, id: \.1) { color, name in
                        Circle()
                            .fill(color)
                            .frame(width: 22, height: 22)
                            .overlay(Circle().strokeBorder(Color.black, lineWidth: 2)
                                .opacity(vm.selectedDrawColor == color ? 1 : 0))
                            .overlay(Circle().strokeBorder(Color.gray.opacity(0.4), lineWidth: 0.5))
                            .onTapGesture { vm.selectedDrawColor = color }
                            .help(name)
                    }
                    Divider().frame(height: 20)
                    ColorPicker("Custom", selection: $vm.selectedDrawColor)
                        .labelsHidden()
                        .frame(width: 26, height: 26)
                        .help("Pick a custom color")
                }
                HStack(spacing: 12) {
                    Image(systemName: "paintbrush").font(.caption).foregroundStyle(DashboardDS.muted2)
                    Slider(value: $vm.drawBrushSize, in: 5...200).frame(width: 130).tint(DashboardDS.brass)
                    Text("\(Int(vm.drawBrushSize))pt")
                        .font(TanqueDS.Font.mono(11)).foregroundStyle(DashboardDS.muted2)
                        .frame(width: 38, alignment: .leading)
                    Divider().frame(height: 18)
                    Button { vm.undoColorStroke() } label: {
                        Image(systemName: "arrow.uturn.backward").font(.caption)
                    }
                    .buttonStyle(.plain)
                    .disabled(!vm.canUndoColorStroke)
                    .keyboardShortcut("z", modifiers: .command)
                    .help("Undo stroke")
                    Button { vm.redoColorStroke() } label: {
                        Image(systemName: "arrow.uturn.forward").font(.caption)
                    }
                    .buttonStyle(.plain)
                    .disabled(!vm.canRedoColorStroke)
                    .keyboardShortcut("z", modifiers: [.command, .shift])
                    .help("Redo stroke")
                    Button { vm.clearColorStrokes() } label: {
                        Label("Clear", systemImage: "trash").font(.caption)
                    }
                    .buttonStyle(.plain)
                    .disabled(vm.colorStrokes.isEmpty)
                }
                .foregroundStyle(DashboardDS.muted2)
                HStack(spacing: 10) {
                    Button {
                        vm.flattenColorDrawToImg2img()
                    } label: {
                        Label("Send to img2img", systemImage: "photo.on.rectangle.angled")
                            .font(.callout.weight(.medium))
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(DashboardDS.brass)
                    .help("Flatten drawing onto base and set as img2img source — use with Qwen Image Edit, FLUX.1 Fill, etc.")
                    Button {
                        vm.flattenColorDrawToCanvas(in: modelContext)
                    } label: {
                        Label("Save to canvas", systemImage: "square.and.arrow.down").font(.callout)
                    }
                    .buttonStyle(.bordered)
                    .help("Flatten and replace the canvas image")
                    Button("Done") { vm.exitEditMode() }
                        .buttonStyle(.bordered)
                }
            }
            .padding(12)
            .dashboardSurface(cornerRadius: 12)
            .padding(.bottom, 16)
        }
    }

    private var imageFrame: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 14)
                .fill(LinearGradient(colors: [Color(hex: "#cbb98f"), DashboardDS.brass],
                                      startPoint: .topLeading, endPoint: .bottomTrailing))
            if let nsImage = vm.generatedImage {
                Image(nsImage: nsImage)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 14))
                    .scaleEffect(canvasScale)
                    .offset(canvasOffset)
            }
            if vm.isGenerating {
                VStack(spacing: 8) {
                    ProgressView(value: vm.progress.fraction)
                        .progressViewStyle(.linear)
                        .tint(DashboardDS.onBrass)
                        .frame(width: 150)
                }
                .padding(20)
                .background(.black.opacity(0.15), in: RoundedRectangle(cornerRadius: 10))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(32)
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(
            vm.isGenerating ? DashboardDS.brassDim : DashboardDS.border, lineWidth: 2))
        .shadow(color: vm.isGenerating ? DashboardDS.brass.opacity(0.18) : .black.opacity(0.15),
                radius: vm.isGenerating ? 50 : 20, y: vm.isGenerating ? 0 : 4)
        .animation(.easeInOut(duration: 0.3), value: vm.isGenerating)
    }

    // MARK: Filmstrip

    @Query(sort: \TSImage.createdAt, order: .reverse) private var savedImages: [TSImage]
    @State private var seriesToDelete: [TSImage]?

    /// Scanned on demand when the user asks to prune, never during `body` — the
    /// check stats every row's file, which is far too expensive to re-run on
    /// each redraw. Holding the scanned rows also means the confirmation and the
    /// deletion act on exactly the same set.
    @State private var imagesMissingFiles: [TSImage] = []
    @State private var showMaintenance = false
    @State private var showClearAllConfirm = false

    /// One strip cell: a plain image, or a video frame series collapsed into
    /// one cell. Mirrors GalleryStripView's GalleryEntry/buildEntries exactly —
    /// this fork's filmstrip never grouped video frames at all before.
    private enum FilmstripEntry: Identifiable {
        case single(TSImage)
        case series([TSImage])

        var id: UUID {
            switch self {
            case .single(let image): return image.id
            case .series(let frames): return frames[0].batchID ?? frames[0].id
            }
        }
    }

    private func buildEntries(_ images: [TSImage]) -> [FilmstripEntry] {
        var framesByBatch: [UUID: [TSImage]] = [:]
        for image in images {
            if let batchID = image.batchID, isVideoFrame(image) {
                framesByBatch[batchID, default: []].append(image)
            }
        }
        var entries: [FilmstripEntry] = []
        var emitted: Set<UUID> = []
        for image in images {
            if let batchID = image.batchID, let frames = framesByBatch[batchID], frames.count > 1 {
                if !emitted.contains(batchID) {
                    emitted.insert(batchID)
                    entries.append(.series(frames.sorted { ($0.batchIndex ?? 0) < ($1.batchIndex ?? 0) }))
                }
            } else {
                entries.append(.single(image))
            }
        }
        return entries
    }

    private func isVideoFrame(_ image: TSImage) -> Bool {
        guard let json = image.configJSON, json.contains("\"numFrames\"") else { return false }
        guard let meta = ImageStorageManager.decodeConfigJSON(json), let numFrames = meta.numFrames else { return false }
        return numFrames > 1
    }

    private var filmstrip: some View {
        let entries = buildEntries(Array(savedImages.prefix(60)))
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                if entries.isEmpty {
                    Text("No generations yet")
                        .font(TanqueDS.Font.mono(11))
                        .foregroundStyle(DashboardDS.muted)
                }
                ForEach(entries) { entry in
                    filmstripCell(entry)
                }
            }
            .padding(.leading, 14)
            // Room for the pinned maintenance button, so the last cell can
            // scroll clear of it instead of sitting underneath.
            .padding(.trailing, 46)
        }
        .frame(height: 100)
        .background(DashboardDS.surf1)
        .overlay(alignment: .top) {
            Rectangle().fill(DashboardDS.border).frame(height: 1)
        }
        .overlay(alignment: .topTrailing) {
            HStack(spacing: 6) {
                if compareSelection.count >= 2 { compareButton }
                filmstripMenu
            }
        }
        // Mirrors GalleryStripView's delete confirmations.
        .confirmationDialog(
            "Delete Image",
            isPresented: Binding(
                get: { imageToDelete != nil },
                set: { if !$0 { imageToDelete = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("Delete", role: .destructive) {
                if let img = imageToDelete { deleteImage(img) }
                imageToDelete = nil
            }
            Button("Cancel", role: .cancel) { imageToDelete = nil }
        } message: {
            Text("This image will be removed from the gallery and deleted from disk.")
        }
        .confirmationDialog(
            "Delete Video Series",
            isPresented: Binding(
                get: { seriesToDelete != nil },
                set: { if !$0 { seriesToDelete = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("Delete \(seriesToDelete?.count ?? 0) Frames", role: .destructive) {
                if let frames = seriesToDelete { vm.deleteSeries(frames, in: modelContext) }
                seriesToDelete = nil
            }
            Button("Cancel", role: .cancel) { seriesToDelete = nil }
        } message: {
            Text("All frames of this video series will be removed from the gallery and deleted from disk.")
        }
        // A `Menu` was tried here first and would not render at all inside this
        // overlay; a plain Button does.
        .confirmationDialog(
            "Gallery Maintenance", isPresented: $showMaintenance, titleVisibility: .visible
        ) {
            if !imagesMissingFiles.isEmpty {
                Button("Remove \(imagesMissingFiles.count) Missing \(imagesMissingFiles.count == 1 ? "Entry" : "Entries")",
                       role: .destructive) { removeMissingFiles() }
            }
            if !savedImages.isEmpty {
                // Deliberately NOT destructive here, and it only opens a second
                // dialog. Emptying the whole gallery sat one mis-click away from
                // Cancel in the first version of this menu, and that is exactly
                // how it got triggered by accident.
                Button("Delete All \(savedImages.count) \(savedImages.count == 1 ? "Image" : "Images")\u{2026}") {
                    // Deferred: SwiftUI will not present a second dialog while
                    // the first is still dismissing.
                    DispatchQueue.main.async { showClearAllConfirm = true }
                }
            }
            Button("Cancel", role: .cancel) { imagesMissingFiles = [] }
        } message: {
            Text(maintenanceMessage)
        }
        .confirmationDialog(
            "Delete every image?", isPresented: $showClearAllConfirm, titleVisibility: .visible
        ) {
            Button("Delete \(savedImages.count) \(savedImages.count == 1 ? "Image" : "Images") and Their Files",
                   role: .destructive) { clearAllImages() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This removes all \(savedImages.count) gallery entries and deletes the image files from disk. It cannot be undone. Story Studio projects and the Render Queue are not affected.")
        }
    }

    private var maintenanceMessage: String {
        if savedImages.isEmpty { return "The gallery is empty." }
        let missing = imagesMissingFiles.count
        let missingLine = missing == 0
            ? "Every entry still has its file on disk."
            : "\(missing) \(missing == 1 ? "entry points" : "entries point") at a file that is no longer on disk — deleting images outside the app leaves the entries behind, because the gallery stores its own thumbnails. Removing them touches nothing on disk."
        return missingLine
            + "\n\nDeleting all images also deletes their files. Story Studio projects and the Render Queue are not affected."
    }

    /// Strip-level maintenance. Deliberately not in the per-image context menu —
    /// these act on the whole gallery, not the cell you right-clicked. The
    /// missing-file scan runs here, on an explicit click, never in `body`: it
    /// stats every row and would be far too expensive on each redraw.
    private func toggleCompare(_ image: TSImage) {
        if let i = compareSelection.firstIndex(of: image.id) {
            compareSelection.remove(at: i)
        } else if compareSelection.count < CompareSession.maxImages {
            compareSelection.append(image.id)
        } else {
            vm.transientWarning = "Compare takes up to \(CompareSession.maxImages) images"
        }
    }

    private var compareButton: some View {
        Button {
            let byID = Dictionary(savedImages.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            let chosen = compareSelection.compactMap { byID[$0] }
            compareSelection = []
            onCompare(chosen)
        } label: {
            Text("Compare \(compareSelection.count)")
                .font(TanqueDS.Font.mono(11, weight: .semibold))
                .foregroundStyle(DashboardDS.onBrass)
                .padding(.horizontal, 10)
                .frame(height: 22)
                .background(DashboardDS.brass, in: RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(.plain)
        .padding(.top, 8)
        .help("Open the \(compareSelection.count) chosen images side by side")
    }

    private var filmstripMenu: some View {
        Button {
            imagesMissingFiles = savedImages.filter(fileIsDefinitelyMissing)
            showMaintenance = true
        } label: {
            Text("\u{22EF}")
                .font(TanqueDS.Font.monoSemiBold(15))
                .foregroundStyle(DashboardDS.muted2)
                .frame(width: 28, height: 22)
                .background(DashboardDS.surf2, in: RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6)
                    .strokeBorder(DashboardDS.border2, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .padding(.top, 8)
        .padding(.trailing, 10)
        .help("Gallery maintenance")
    }

    /// Whether this entry's file is *verifiably* gone.
    ///
    /// A bare `FileManager.fileExists` is not enough: this app is sandboxed, and
    /// the gallery folder is usually outside its container (`~/Desktop/…`), so
    /// an unscoped check reports "missing" for files that are sitting right
    /// there. Acting on that would delete rows for perfectly good images.
    ///
    /// So a row counts as missing only on a *definitive* negative — checked
    /// under a live security-scoped grant, or inside the container where no
    /// grant is needed. When neither applies the answer is unknowable, and the
    /// row is left alone: never delete what could not be verified.
    private func fileIsDefinitelyMissing(_ image: TSImage) -> Bool {
        let path = image.filePath
        let url = URL(fileURLWithPath: path)
        if let existsUnderGrant = ImageFolderAccess.withScopedFolder(containing: url, body: {
            FileManager.default.fileExists(atPath: path)
        }) {
            return !existsUnderGrant
        }
        if path.hasPrefix(NSHomeDirectory() + "/") {
            return !FileManager.default.fileExists(atPath: path)
        }
        return false
    }

    /// Deletes a file, taking security-scoped access first when the path needs
    /// it. Without this the delete silently no-ops for anything outside the
    /// container — the row vanishes while the file stays on disk.
    private func removeFile(at path: String) {
        let url = URL(fileURLWithPath: path)
        let removedUnderGrant = ImageFolderAccess.withScopedFolder(containing: url) { () -> Bool in
            (try? FileManager.default.removeItem(at: url)) != nil
        }
        if removedUnderGrant == nil {
            try? FileManager.default.removeItem(at: url)
        }
    }

    /// Drops rows whose backing file is gone. The scan already happened when the
    /// menu item was chosen, so this deletes exactly what the dialog counted.
    private func removeMissingFiles() {
        guard !imagesMissingFiles.isEmpty else { return }
        let doomed = Set(imagesMissingFiles.map(\.id))
        if let selected = vm.selectedGalleryID, doomed.contains(selected) {
            vm.selectedGalleryID = nil
            vm.clearSeriesSelection()
        }
        imagesMissingFiles.forEach { modelContext.delete($0) }
        try? modelContext.save()
        imagesMissingFiles = []
    }

    /// Empties the gallery: every row and its file. `savedImages` is the whole
    /// @Query, not the 60 the strip displays, so this really does clear all.
    private func clearAllImages() {
        vm.selectedGalleryID = nil
        vm.clearSeriesSelection()
        for image in savedImages {
            removeFile(at: image.filePath)
            modelContext.delete(image)
        }
        try? modelContext.save()
        imagesMissingFiles = []
    }

    @ViewBuilder
    private func filmstripCell(_ entry: FilmstripEntry) -> some View {
        switch entry {
        case .single(let image):
            let selected = vm.selectedGalleryID == image.id
            Button {
                // ⌘-click chooses images for Compare; a plain click shows one, as before,
                // and lets go of the Compare choice.
                if NSEvent.modifierFlags.contains(.command) {
                    toggleCompare(image)
                    return
                }
                compareSelection = []
                vm.clearSeriesSelection()
                onSelectImage(image)
            } label: {
                filmstripThumbnail(image, selected: selected,
                                   compareIndex: compareSelection.firstIndex(of: image.id))
            }
            .buttonStyle(.plain)
            .help("\(image.source == .generated ? "Generated" : "Imported") \(image.createdAt.formatted(date: .abbreviated, time: .shortened)) \u{00B7} \u{2318}-click to choose for Compare")
            .contextMenu {
                Button("Reveal in Finder") {
                    NSWorkspace.shared.selectFile(image.filePath, inFileViewerRootedAtPath: "")
                }
                Button("Copy to Clipboard") { copyToClipboard(image) }
                Button("Extract Palette") { extractPalette(image) }
                Divider()
                Button("Delete", role: .destructive) { imageToDelete = image }
            }
        case .series(let frames):
            let selected = frames.contains { $0.id == vm.selectedGalleryID }
            Button { vm.selectSeries(frames) } label: {
                filmstripThumbnail(frames[0], selected: selected, seriesCount: frames.count)
            }
            .buttonStyle(.plain)
            .help("Video series \u{2014} \(frames.count) frames. Click to open the scrubber; right-click to export or delete.")
            .contextMenu {
                Button("Export Frames\u{2026}") { vm.exportSeriesFrames(frames) }
                Button("Export Movie\u{2026}") { vm.exportSeriesMovie(frames) }
                Divider()
                Button("Reveal in Finder") {
                    NSWorkspace.shared.selectFile(frames[0].filePath, inFileViewerRootedAtPath: "")
                }
                Divider()
                Button("Delete Series (\(frames.count) frames)", role: .destructive) { seriesToDelete = frames }
            }
        }
    }

    private func filmstripThumbnail(_ image: TSImage, selected: Bool, seriesCount: Int? = nil,
                                    compareIndex: Int? = nil) -> some View {
        ZStack(alignment: .bottom) {
            RoundedRectangle(cornerRadius: 8)
                .fill(LinearGradient(colors: [DashboardDS.surf3, DashboardDS.surf2],
                                      startPoint: .topLeading, endPoint: .bottomTrailing))
            if let data = image.thumbnailData, let thumb = NSImage(data: data) {
                Image(nsImage: thumb).resizable().aspectRatio(contentMode: .fill)
            }
        }
        .frame(width: 76, height: 76)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8)
            .strokeBorder(selected || compareIndex != nil ? DashboardDS.brass : DashboardDS.border,
                          lineWidth: selected || compareIndex != nil ? 2 : 1))
        .overlay(alignment: .topTrailing) {
            if let compareIndex {
                Text("\(compareIndex + 1)")
                    .font(TanqueDS.Font.mono(9, weight: .semibold))
                    .foregroundStyle(DashboardDS.onBrass)
                    .frame(minWidth: 16, minHeight: 16)
                    .background(DashboardDS.brass, in: Circle())
                    .padding(3)
                    .accessibilityLabel("Chosen for Compare, \(compareIndex + 1)")
            }
        }
        .overlay(alignment: .topLeading) {
            if let count = seriesCount {
                Label("\(count)", systemImage: "play.fill")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.white)
                    .labelStyle(.titleAndIcon)
                    .padding(.horizontal, 4)
                    .padding(.vertical, 1)
                    .background(Color.black.opacity(0.65))
                    .clipShape(RoundedRectangle(cornerRadius: 3))
                    .padding(3)
            }
        }
    }

    // Mirrors GalleryStripView's private copyToClipboard(_:)/deleteImage(_:).
    private func extractPalette(_ tsImage: TSImage) {
        guard let data = try? ImageFolderAccess.readData(at: URL(fileURLWithPath: tsImage.filePath)),
              let image = NSImage(data: data) else { return }
        NotificationCenter.default.post(name: .tanqueExtractPalette, object: image)
    }

    private func copyToClipboard(_ tsImage: TSImage) {
        let url = URL(fileURLWithPath: tsImage.filePath)
        guard let data = try? ImageFolderAccess.readData(at: url),
              let image = NSImage(data: data),
              let tiff = image.tiffRepresentation else { return }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setData(tiff, forType: .tiff)
    }

    private func deleteImage(_ tsImage: TSImage) {
        if tsImage.id == vm.selectedGalleryID { vm.selectedGalleryID = nil }
        // Was an unscoped remove, which silently did nothing for the usual case
        // of a gallery folder outside the sandbox container.
        removeFile(at: tsImage.filePath)
        modelContext.delete(tsImage)
        try? modelContext.save()
    }
}

extension View {
    /// Fills the space offered, and reports a minimum size of zero.
    ///
    /// The main window takes its minimum size from its content
    /// (`.windowResizability(.contentMinSize)`), so anything on the canvas that grows as
    /// its width shrinks (wrapping text in the error banner or the Talk bar) can push the
    /// window past the screen. On the Intel iMac, a missing image's error did exactly that.
    /// The canvas never needs a minimum of its own: it fills what the side columns leave.
    func canvasDoesNotSizeWindow() -> some View {
        frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
    }
}

/// The canvas's error message, at the top of the Focus Room.
///
/// Its height must not depend on the width it is offered. The main window uses
/// `.windowResizability(.contentMinSize)`, so this view's *minimum* height becomes the
/// window's. Text set to grow vertically (`fixedSize(horizontal: false, vertical: true)`)
/// reports one character per line at a near-zero width: a missing file's path measured
/// 2,640 points tall, and on the Intel iMac the window grew past the bottom of the
/// screen. Three lines, cut in the middle, keep it near 80 points at any width; the
/// tooltip carries the whole message.
struct CanvasErrorBanner: View {
    let message: String
    let onDismiss: () -> Void

    /// Lines shown before the middle of the message is cut.
    static let maxLines = 3

    var body: some View {
        VStack {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(DashboardDS.orange)
                Text(message)
                    .font(TanqueDS.Font.mono(11.5))
                    .foregroundStyle(DashboardDS.text)
                    .lineLimit(Self.maxLines)
                    .truncationMode(.middle)
                    .help(message)
                Spacer(minLength: 8)
                Button(action: onDismiss) {
                    Image(systemName: "xmark").font(.caption)
                }
                .buttonStyle(.plain)
                .foregroundStyle(DashboardDS.muted2)
                .accessibilityLabel("Dismiss error")
            }
            .padding(12)
            .frame(maxWidth: 420)
            .background(DashboardDS.surf1, in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(DashboardDS.border2, lineWidth: 1))
            .shadow(color: .black.opacity(0.1), radius: 8, y: 3)
            .padding()
            Spacer()
        }
    }
}
