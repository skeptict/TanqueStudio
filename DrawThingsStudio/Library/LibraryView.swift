import SwiftUI

/// Labs → Library: browse and search image folders by their generation metadata.
/// Browse, search, mark images to keep or delete, and move the ones marked for
/// deletion to a Cull folder (never deleted by the app). Group images into projects,
/// manual or smart (a saved search). No characters or tags yet.
struct LibraryView: View {
    @Bindable var store: LibraryStore = .shared
    let generateVM: GenerateViewModel
    let onNavigateToGenerate: () -> Void
    /// The large view over the folders and grid; the detail panel stays beside it.
    @State private var largeViewOpen = false
    @State private var largeImage: LibraryLargeView.LoadedImage?
    @State private var gridWidth: CGFloat = 0
    @State private var showPromptCheck = false
    @FocusState private var gridFocused: Bool
    /// X / P / U mark, N / M / S tag: the same in the grid and the large view.
    static let reviewKeys = "xXpPuUnNmMsS"

    var body: some View {
        HStack(spacing: 0) {
            HStack(spacing: 0) {
                LibrarySidebar(store: store) { showPromptCheck = true }
                    .frame(width: 250)
                Divider().overlay(DashboardDS.border)
                VStack(spacing: 0) {
                    LibraryToolbar(store: store)
                    Divider().overlay(DashboardDS.border)
                    if let p = store.currentProject {
                        LibraryProjectHeader(store: store, project: p)
                        Divider().overlay(DashboardDS.border)
                    }
                    LibraryGrid(store: store, generateVM: generateVM, width: $gridWidth, focused: $gridFocused,
                                largeViewOpen: largeViewOpen, onOpenLarge: openLargeView)
                }
            }
            // Covered by the large view: still laid out, so paging scrolls the grid
            // underneath, but out of reach of clicks, Tab and VoiceOver.
            .disabled(largeViewOpen)
            .accessibilityHidden(largeViewOpen)
            .overlay {
                if largeViewOpen {
                    LibraryLargeView(store: store, loaded: $largeImage, columns: LibraryGrid.columnCount(width: gridWidth),
                                     onClose: closeLargeView)
                }
            }
            Divider().overlay(DashboardDS.border)
            // Always there, even with nothing selected: if the first click of a
            // double-click opened it, the grid would reflow and the second click would
            // land on another image, or on one of this panel's buttons.
            Group {
                if store.selectedIDs.count > 1 {
                    LibrarySelectionPanel(store: store, generateVM: generateVM)
                } else if let d = store.detail {
                    LibraryDetailPanel(store: store, detail: d, generateVM: generateVM, largeViewOpen: largeViewOpen,
                                       largeImage: largeImage?.id == d.item.id ? largeImage?.image : nil,
                                       onOpenLarge: { openLargeView(d.item.id) }) {
                        if store.loadIntoGenerate(d, vm: generateVM) { onNavigateToGenerate() }
                    }
                } else {
                    Text("Click an image to see its settings.\nDouble-click it, or press Space, to view it large.")
                        .font(TanqueDS.Font.mono(10.5))
                        .foregroundStyle(DashboardDS.muted)
                        .multilineTextAlignment(.center)
                        .padding(16)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(width: 330)
        }
        .background(DashboardDS.bg)
        .modifier(LibraryProjectDialogs(store: store))
        .onAppear { store.refreshRoots() }
        .sheet(isPresented: $showPromptCheck) { LibraryPromptCheckView(store: store, check: .shared) }
        // Taken out of the project, or no longer matched: nothing left to show large.
        .onChange(of: store.selectedID) { _, id in
            if id == nil, largeViewOpen { closeLargeView() }
        }
    }

    private func openLargeView(_ id: Int64) {
        store.click(id, modifiers: [])   // one image: paging moves a single selection
        largeViewOpen = true
    }

    private func closeLargeView() {
        largeViewOpen = false
        largeImage = nil
        // Next turn: the grid is still disabled under the large view in this one, and a
        // disabled view can't take focus.
        Task { @MainActor in gridFocused = true }
    }
}

// MARK: - Sidebar: folders and filters

private struct LibrarySidebar: View {
    @Bindable var store: LibraryStore
    let onCheckPrompts: () -> Void
    private let promptCheck = LibraryPromptChecker.shared

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                folders
                LibraryProjectsSection(store: store)
                if let scan = store.scan { scanCard(scan) }
                if promptCheck.isWorking { promptCheckCard }
                if let msg = store.lastMessage {
                    Text(msg)
                        .font(TanqueDS.Font.mono(10.5))
                        .foregroundStyle(DashboardDS.muted2)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }
                filters
                cullSection
            }
            .padding(16)
        }
        .scrollIndicators(.never)
    }

    private var folders: some View {
        VStack(alignment: .leading, spacing: 6) {
            DashboardCardLabel(text: "Folders")
            rootRow(name: "All folders", detail: "\(store.roots.reduce(0) { $0 + $1.imageCount }.formatted()) images",
                    online: true, selected: store.query.rootID == nil && store.currentProject == nil) {
                if store.currentProject != nil { store.query = LibraryIndex.Query(sort: store.query.sort) }
                store.query.rootID = nil
            }
            ForEach(store.roots) { root in
                rootRow(name: root.name, detail: root.online ? "\(root.imageCount.formatted()) images"
                                                              : "Offline · \(root.imageCount.formatted()) indexed",
                        online: root.online, selected: store.query.rootID == root.id && store.currentProject == nil) {
                    if store.currentProject != nil { store.query = LibraryIndex.Query(sort: store.query.sort) }
                    store.query.rootID = root.id
                }
                .help(root.path)
                .contextMenu {
                    Button("Scan for changes") { store.startScan(rootID: root.id) }
                        .disabled(store.scan != nil || !root.online)
                    Button("Remove from Library") { store.removeRoot(root.id) }
                }
            }
            if let id = store.query.rootID, let root = store.roots.first(where: { $0.id == id }), store.scan == nil {
                HStack(spacing: 6) {
                    Button { store.startScan(rootID: id) } label: { Label("Scan for changes", systemImage: "arrow.clockwise") }
                        .buttonStyle(DashboardGhostButtonStyle())
                        .disabled(!root.online)
                    Button { store.removeRoot(id) } label: { Text("Remove") }
                        .buttonStyle(DashboardGhostButtonStyle())
                        .fixedSize()
                        .help("Remove this folder from the Library. Only the index entries go; the images are not touched.")
                }
                .padding(.top, 4)
            }
            Button { store.addRootViaPanel() } label: { Label("Add folder…", systemImage: "plus") }
                .buttonStyle(DashboardGhostButtonStyle())
            if store.roots.isEmpty {
                Text("Add a folder of images, e.g. a Draw Things output folder on the T9. Files stay where they are and are never changed.")
                    .font(TanqueDS.Font.mono(10.5))
                    .foregroundStyle(DashboardDS.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func rootRow(name: String, detail: String, online: Bool, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: online ? "folder" : "externaldrive.badge.xmark")
                    .foregroundStyle(online ? DashboardDS.muted2 : DashboardDS.orange)
                    .frame(width: 16)
                VStack(alignment: .leading, spacing: 1) {
                    Text(name).font(TanqueDS.Font.monoSemiBold(11.5)).foregroundStyle(DashboardDS.text).lineLimit(1)
                    Text(detail).font(TanqueDS.Font.mono(10)).foregroundStyle(DashboardDS.muted)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8).padding(.vertical, 6)
            .background(selected ? DashboardDS.brassSubtle : .clear, in: RoundedRectangle(cornerRadius: 7))
            .contentShape(RoundedRectangle(cornerRadius: 7))
        }
        .buttonStyle(.plain)
    }

    private func scanCard(_ scan: LibraryStore.ScanProgress) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                ProgressView().controlSize(.small)
                Text(scan.phase).font(TanqueDS.Font.monoSemiBold(11)).foregroundStyle(DashboardDS.text)
            }
            Text("\(scan.found.formatted()) found · \(scan.read.formatted()) read · \(scan.skipped.formatted()) unchanged")
                .font(TanqueDS.Font.mono(10)).foregroundStyle(DashboardDS.muted2)
            let secs = Date().timeIntervalSince(scan.startedAt)
            if secs > 2, scan.read > 0 {
                Text("\(Int(Double(scan.read) / secs)) files/s").font(TanqueDS.Font.mono(10)).foregroundStyle(DashboardDS.muted)
            }
            Button("Stop") { store.cancelScan() }
                .buttonStyle(DashboardGhostButtonStyle())
        }
        .padding(10)
        .background(DashboardDS.surf1, in: RoundedRectangle(cornerRadius: 9))
        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(DashboardDS.border, lineWidth: 1))
    }

    private var promptCheckCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                ProgressView().controlSize(.small)
                Text(promptCheck.recheck == nil ? "Checking prompts" : "Checking again").font(TanqueDS.Font.monoSemiBold(11)).foregroundStyle(DashboardDS.text)
            }
            Text("\(promptCheck.progress.done.formatted()) of \(promptCheck.progress.total.formatted())")
                .font(TanqueDS.Font.mono(10)).foregroundStyle(DashboardDS.muted2)
            HStack(spacing: 6) {
                Button("Pause") { promptCheck.pause() }.buttonStyle(DashboardGhostButtonStyle())
                Button("Open") { onCheckPrompts() }.buttonStyle(DashboardGhostButtonStyle())
            }
        }
        .padding(10)
        .background(DashboardDS.surf1, in: RoundedRectangle(cornerRadius: 9))
        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(DashboardDS.border, lineWidth: 1))
    }

    private var filters: some View {
        VStack(alignment: .leading, spacing: 12) {
            DashboardCardLabel(text: "Filters")
            facetMenu(title: "Model", selection: $store.query.model, facets: store.models)
            facetMenu(title: "LoRA", selection: $store.query.lora, facets: store.loras)
            VStack(alignment: .leading, spacing: 4) {
                Text("Minimum size").font(TanqueDS.Font.mono(10.5)).foregroundStyle(DashboardDS.muted2)
                Menu {
                    Button("Any") { store.query.minSide = nil }
                    Divider()
                    ForEach([512, 768, 1024, 1536], id: \.self) { px in
                        Button("\(px) px short side") { store.query.minSide = px }
                    }
                } label: {
                    Text(store.query.minSide.map { "\($0) px short side" } ?? "Any").lineLimit(1)
                }
                .menuStyle(.borderlessButton)
                .font(TanqueDS.Font.mono(11))
                .padding(.horizontal, 8).padding(.vertical, 5)
                .background(DashboardDS.surf1, in: RoundedRectangle(cornerRadius: 7))
                .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(DashboardDS.border2, lineWidth: 1))
            }
            markMenu
            ratingMenu
            checkRow("Has a copy elsewhere", isOn: $store.query.onlyCopies)
                .help("Images whose prompt, seed, model, size and settings match another image. One copy of each group is never listed, so marking everything here for deletion still keeps one.")
            if store.query.onlyCopies && store.copiesNeedRescan > 0 {
                Text("\(store.copiesNeedRescan.formatted()) images were indexed by an earlier build. Use Scan for changes on each folder so they can be matched.")
                    .font(TanqueDS.Font.mono(9.5)).foregroundStyle(DashboardDS.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            dateRow(title: "From", date: $store.query.from)
            dateRow(title: "Before", date: $store.query.to)
            checkRow("Only images with a prompt", isOn: $store.query.onlyWithPrompt)
            if store.query != LibraryIndex.Query(rootID: store.query.rootID, sort: store.query.sort, projectID: store.query.projectID)
                || store.query.projectID != nil {
                Button("Clear filters") {
                    store.query = LibraryIndex.Query(rootID: store.query.rootID, sort: store.query.sort, projectID: store.query.projectID)
                }
                .buttonStyle(DashboardGhostButtonStyle())
                bulkActions
            }
        }
        .confirmationDialog(bulkConfirmTitle, isPresented: $confirmBulkReject) {
            Button("Mark \(store.total.formatted()) for deletion", role: .destructive) { store.setFlagOnAllShown(.rejected) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Only marks them in the Library. No files are moved or deleted, and you can clear the marks again.")
        }
        .confirmationDialog(bulkRatingTitle, isPresented: Binding(get: { bulkRating != nil }, set: { if !$0 { bulkRating = nil } })) {
            if let r = bulkRating {
                Button(r == .unchecked ? "Clear Tags" : "Tag as \(r.title)") { store.setRatingOnAllShown(r) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Replaces any NSFW tag they already have, and can't be undone in one step. The image files aren't changed.")
        }
    }

    private var bulkRatingTitle: String {
        guard let r = bulkRating else { return "" }
        return r == .unchecked ? "Clear the NSFW tag on all \(store.total.formatted()) images shown?"
            : "Tag all \(store.total.formatted()) images shown as “\(r.title)”?"
    }

    @State private var bulkRating: LibraryIndex.Rating?
    @State private var confirmBulkReject = false
    @State private var cullPlan: LibraryStore.CullPlan?

    // MARK: Cull

    @ViewBuilder private var cullSection: some View {
        let batches = store.roots.flatMap { root in (store.cullBatches[root.id] ?? []).map { (root, $0) } }
        if store.rejectedCount > 0 || !batches.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                DashboardCardLabel(text: "Cull")
                if store.rejectedCount > 0 {
                    Button {
                        Task { cullPlan = await store.cullPlan() }
                    } label: {
                        Label("Move \(store.rejectedCount.formatted()) marked to Cull…", systemImage: "tray.and.arrow.down")
                    }
                    .buttonStyle(DashboardGhostButtonStyle())
                    .disabled(store.moving || store.scan != nil)
                    .help("Moves every image marked for deletion into a Tanque Cull folder inside its Library folder. Nothing is deleted; you can restore them.")
                }
                if store.moving {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.small)
                        Text("Moving files…").font(TanqueDS.Font.mono(10.5)).foregroundStyle(DashboardDS.muted2)
                    }
                }
                ForEach(batches, id: \.1.id) { root, batch in
                    batchRow(root: root, batch: batch)
                }
                if !batches.isEmpty {
                    Text("Delete a Cull folder in Finder once you're sure. Until then the space isn't freed.")
                        .font(TanqueDS.Font.mono(9.5)).foregroundStyle(DashboardDS.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .confirmationDialog(cullTitle, isPresented: Binding(get: { cullPlan != nil }, set: { if !$0 { cullPlan = nil } })) {
                if let p = cullPlan, p.count > 0 {
                    Button("Move \(p.count.formatted()) to Cull") { store.cullRejected() }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text(cullMessage)
            }
        }
    }

    private var cullTitle: String {
        guard let p = cullPlan else { return "" }
        return p.count == 0 ? "No marked images on a connected drive"
            : "Move \(p.count.formatted()) \(p.count == 1 ? "image" : "images") to Tanque Cull?"
    }

    private var cullMessage: String {
        guard let p = cullPlan else { return "" }
        var lines: [String] = []
        if p.count > 0 {
            let size = ByteCountFormatter.string(fromByteCount: p.bytes, countStyle: .file)
            lines.append("\(p.count.formatted()) \(p.count == 1 ? "file" : "files"), \(size), from \(p.folders.formatted()) \(p.folders == 1 ? "folder" : "folders").")
            lines.append("They move into “Tanque Cull” inside \(p.roots == 1 ? "their Library folder" : "each Library folder"), keeping their paths. Nothing is deleted, and Restore puts them back.")
            lines.append("No space is freed until you delete the Cull folder yourself in Finder.")
        }
        if p.hiddenCount > 0 {
            lines.append("This includes \(p.hiddenCount.formatted()) NSFW \(p.hiddenCount == 1 ? "image that is" : "images that are") hidden right now.")
        }
        if p.offlineCount > 0 {
            lines.append(p.offlineCount == 1 ? "1 marked image is on a drive that isn't connected and stays where it is."
                         : "\(p.offlineCount.formatted()) marked images are on a drive that isn't connected and stay where they are.")
        }
        return lines.joined(separator: "\n\n")
    }

    private func batchRow(root: LibraryStore.RootState, batch: LibraryCull.Batch) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(batch.created.formatted(date: .abbreviated, time: .shortened))
                .font(TanqueDS.Font.monoSemiBold(11)).foregroundStyle(DashboardDS.text)
            Text("\(root.name) · \(batch.present.formatted()) \(batch.present == 1 ? "file" : "files") · \(ByteCountFormatter.string(fromByteCount: batch.presentBytes, countStyle: .file))")
                .font(TanqueDS.Font.mono(10)).foregroundStyle(DashboardDS.muted2)
                .lineLimit(1).truncationMode(.middle)
            HStack(spacing: 6) {
                Button("Restore") { store.restore(batch, rootID: root.id) }
                    .buttonStyle(DashboardGhostButtonStyle())
                    .disabled(store.moving || batch.present == 0)
                    .help("Moves these files back to where they were. Files whose place is taken stay in the Cull folder.")
                // An icon, not "Show in Finder": the words wrapped onto two lines in the
                // 250-pt sidebar.
                Button { store.revealInFinder(batch) } label: { Image(systemName: "folder") }
                    .buttonStyle(DashboardGhostButtonStyle())
                    .fixedSize()
                    .help("Show in Finder")
                    .accessibilityLabel("Show in Finder")
            }
        }
        .padding(8)
        .background(DashboardDS.surf1, in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(DashboardDS.border, lineWidth: 1))
    }
    private var bulkConfirmTitle: String { "Mark all \(store.total.formatted()) images shown for deletion?" }

    private static func markLabel(_ f: LibraryIndex.Query.FlagFilter) -> String {
        switch f {
        case .any: return "Any"
        case .picked: return "To keep"
        case .rejected: return "To delete"
        case .unflagged: return "Not marked"
        }
    }

    private var markMenu: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Marked").font(TanqueDS.Font.mono(10.5)).foregroundStyle(DashboardDS.muted2)
            Menu {
                ForEach(LibraryIndex.Query.FlagFilter.allCases, id: \.self) { f in
                    Button(f == .rejected ? "To delete (\(store.rejectedCount.formatted()))" : Self.markLabel(f)) {
                        store.query.flag = f
                    }
                }
            } label: {
                Text(store.query.flag == .rejected ? "To delete (\(store.rejectedCount.formatted()))" : Self.markLabel(store.query.flag))
                    .lineLimit(1)
            }
            .menuStyle(.borderlessButton)
            .font(TanqueDS.Font.mono(11))
            .padding(.horizontal, 8).padding(.vertical, 5)
            .background(DashboardDS.surf1, in: RoundedRectangle(cornerRadius: 7))
            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(DashboardDS.border2, lineWidth: 1))
            Text("X marks to delete · P to keep · U clears\nSpace or double-click views large")
                .font(TanqueDS.Font.mono(9.5)).foregroundStyle(DashboardDS.muted)
        }
    }

    private var ratingMenu: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("NSFW tag").font(TanqueDS.Font.mono(10.5)).foregroundStyle(DashboardDS.muted2)
            Menu {
                Button("Any") { store.query.rating = nil }
                Divider()
                ForEach(LibraryIndex.Rating.allCases, id: \.self) { r in Button(r.title) { store.query.rating = r } }
            } label: {
                Text(store.query.rating?.title ?? "Any").lineLimit(1)
            }
            .menuStyle(.borderlessButton)
            .font(TanqueDS.Font.mono(11))
            .padding(.horizontal, 8).padding(.vertical, 5)
            .background(DashboardDS.surf1, in: RoundedRectangle(cornerRadius: 7))
            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(DashboardDS.border2, lineWidth: 1))
            Text("N tags NSFW · M maybe · S safe")
                .font(TanqueDS.Font.mono(9.5)).foregroundStyle(DashboardDS.muted)
            Button("Check prompts…") { onCheckPrompts() }
                .buttonStyle(DashboardGhostButtonStyle())
                .disabled(store.roots.isEmpty)
                .help("Finds potentially NSFW images from their saved prompts, using a model on this Mac or your own network.")
        }
    }

    /// Acts on everything the current filters match. Only offered once something is
    /// filtered, so the whole library can't be marked by accident.
    @ViewBuilder private var bulkActions: some View {
        if store.total > 0 {
            VStack(alignment: .leading, spacing: 6) {
                Button("Mark all \(store.total.formatted()) for deletion") { confirmBulkReject = true }
                    .buttonStyle(DashboardGhostButtonStyle())
                Button("Clear marks on all \(store.total.formatted())") { store.setFlagOnAllShown(.none) }
                    .buttonStyle(DashboardGhostButtonStyle())
                Menu {
                    ForEach(LibraryIndex.Rating.allCases.reversed(), id: \.self) { r in
                        Button(r == .unchecked ? "Clear Tag" : r.title) { bulkRating = r }
                    }
                } label: {
                    Text("Tag all \(store.total.formatted()) as")
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .font(TanqueDS.Font.mono(11))
                let targets = store.projects.filter { !$0.isSmart && $0.id != store.query.projectID }
                Menu {
                    ForEach(targets) { p in Button(p.name) { store.addAllShown(toProject: p.id) } }
                    if !targets.isEmpty { Divider() }
                    Button("New Project…") { store.namePrompt = .newProject(adding: []) }
                } label: {
                    Text("Add all \(store.total.formatted()) to project")
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .font(TanqueDS.Font.mono(11))
                .help("Adds every image the current search matches, not only the ones loaded so far.")
            }
        }
    }

    private func facetMenu(title: String, selection: Binding<String?>, facets: [LibraryIndex.Facet]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(TanqueDS.Font.mono(10.5)).foregroundStyle(DashboardDS.muted2)
            Menu {
                Button("Any") { selection.wrappedValue = nil }
                Divider()
                ForEach(facets.prefix(300)) { f in
                    Button("\(f.name)  (\(f.count.formatted()))") { selection.wrappedValue = f.name }
                }
            } label: {
                Text(selection.wrappedValue ?? "Any").lineLimit(1).truncationMode(.middle)
            }
            .menuStyle(.borderlessButton)
            .font(TanqueDS.Font.mono(11))
            .padding(.horizontal, 8).padding(.vertical, 5)
            .background(DashboardDS.surf1, in: RoundedRectangle(cornerRadius: 7))
            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(DashboardDS.border2, lineWidth: 1))
            .disabled(facets.isEmpty)
            // The picked name is cut in the middle when long; hovering shows it whole.
            .help(selection.wrappedValue ?? "")
        }
    }

    /// `DashboardCheckboxToggleStyle` draws only the box, never the label, so the
    /// label sits beside it and is clickable too.
    private func checkRow(_ title: String, isOn: Binding<Bool>) -> some View {
        HStack(spacing: 7) {
            Toggle(title, isOn: isOn).labelsHidden().toggleStyle(.dashboardCheckbox)
            Text(title)
                .font(TanqueDS.Font.mono(10.5))
                .foregroundStyle(DashboardDS.muted2)
                .onTapGesture { isOn.wrappedValue.toggle() }
        }
    }

    private func dateRow(title: String, date: Binding<Date?>) -> some View {
        HStack {
            checkRow(title, isOn: Binding(get: { date.wrappedValue != nil },
                                          set: { date.wrappedValue = $0 ? Calendar.current.startOfDay(for: Date()) : nil }))
            Spacer()
            if let d = date.wrappedValue {
                DatePicker("", selection: Binding(get: { d }, set: { date.wrappedValue = $0 }), displayedComponents: .date)
                    .labelsHidden()
                    .datePickerStyle(.field)
            }
        }
    }
}

// MARK: - Toolbar: search + count + sort

private struct LibraryToolbar: View {
    @Bindable var store: LibraryStore

    var body: some View {
        HStack(spacing: 12) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(DashboardDS.muted)
                TextField("", text: $store.query.text,
                          prompt: Text("Search prompts, models, LoRAs, file names").foregroundStyle(DashboardDS.muted))
                    .textFieldStyle(.plain)
                    .font(TanqueDS.Font.body)
                    .foregroundStyle(DashboardDS.text)
                if !store.query.text.isEmpty {
                    Button { store.query.text = "" } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.plain).foregroundStyle(DashboardDS.muted)
                }
            }
            .padding(.horizontal, 10).padding(.vertical, 7)
            .background(DashboardDS.surf1, in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(DashboardDS.border2, lineWidth: 1))

            Text("\(store.total.formatted()) images")
                .font(TanqueDS.Font.mono(11))
                .foregroundStyle(DashboardDS.muted2)
                .fixedSize()
            if !store.lastRatingChange.isEmpty {
                Button("Undo tag") { store.undoRating() }
                    .buttonStyle(DashboardGhostButtonStyle())
                    .fixedSize()
                    .help("Puts back the tag the last tagged images had before")
            }
            Button { store.hidesSensitive.toggle() } label: {
                Label(store.hidesSensitive ? "\(store.hiddenCount.formatted()) hidden" : "NSFW shown",
                      systemImage: store.hidesSensitive ? "eye.slash" : "eye")
            }
            .buttonStyle(DashboardGhostButtonStyle())
            .fixedSize()
            .help(store.hidesSensitive ? "Images tagged NSFW or maybe are hidden across the Library. Click to show them."
                                       : "Click to hide images tagged NSFW or maybe across the Library.")
            .accessibilityLabel(store.hidesSensitive ? "Show NSFW images, \(store.hiddenCount) hidden" : "Hide NSFW images")
            // The Labs tab-bar pill, not `.segmented`, which takes the system accent colour.
            HStack(spacing: 2) {
                ForEach(LibraryIndex.Query.Sort.allCases, id: \.self) { sort in
                    let active = store.query.sort == sort
                    Button { store.query.sort = sort } label: {
                        Text(sort.rawValue)
                            .padding(.horizontal, 10).padding(.vertical, 4)
                            .background(active ? DashboardDS.brass : .clear, in: RoundedRectangle(cornerRadius: 5))
                            .contentShape(RoundedRectangle(cornerRadius: 5))
                    }
                    .buttonStyle(.plain)
                    .font(TanqueDS.Font.mono(11))
                    .foregroundStyle(active ? DashboardDS.onBrass : DashboardDS.muted2)
                    .accessibilityAddTraits(active ? .isSelected : [])
                }
            }
            .padding(3)
            .background(DashboardDS.surf1, in: RoundedRectangle(cornerRadius: 7))
            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(DashboardDS.border, lineWidth: 1))
            .fixedSize()
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
    }
}

// MARK: - Grid

private struct LibraryGrid: View {
    @Bindable var store: LibraryStore
    let generateVM: GenerateViewModel
    @Binding var width: CGFloat
    var focused: FocusState<Bool>.Binding
    let largeViewOpen: Bool
    let onOpenLarge: (Int64) -> Void
    private static let minimumCellWidth: CGFloat = 150
    private static let cellSpacing: CGFloat = 8
    private let columns = [GridItem(.adaptive(minimum: minimumCellWidth, maximum: 220), spacing: cellSpacing)]

    /// As many columns as the adaptive grid chooses at this width.
    static func columnCount(width: CGFloat) -> Int {
        StyleGridNavigation.columnCount(forWidth: width, minimumCardWidth: minimumCellWidth, spacing: cellSpacing)
    }

    var body: some View {
        if store.items.isEmpty {
            VStack(spacing: 8) {
                Image(systemName: "photo.on.rectangle.angled").font(.system(size: 28)).foregroundStyle(DashboardDS.muted)
                Text(store.roots.isEmpty ? "No folders yet" : (store.scan != nil ? "Indexing…" : "No images match"))
                    .font(TanqueDS.Font.monoSemiBold(12)).foregroundStyle(DashboardDS.muted2)
                if store.roots.isEmpty { HelpTopicLink(title: "Learn more…", topic: HelpTopicID.library) }
                if store.hiddenCount > 0 {
                    Text("\(store.hiddenCount.formatted()) hidden because \(store.hiddenCount == 1 ? "it's" : "they're") tagged NSFW or maybe.")
                        .font(TanqueDS.Font.mono(10.5)).foregroundStyle(DashboardDS.muted)
                    Button("Show NSFW images") { store.hidesSensitive = false }
                        .buttonStyle(DashboardGhostButtonStyle()).fixedSize()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVGrid(columns: columns, spacing: Self.cellSpacing) {
                        ForEach(store.items) { item in
                            // A Button, not onTapGesture: it's reachable by VoiceOver and
                            // keyboard, and by the accessibility press used to test it.
                            Button { clicked(item) } label: {
                                LibraryCell(store: store, item: item, selected: store.selectedIDs.contains(item.id))
                            }
                            .buttonStyle(.plain)
                            .contextMenu { cellMenu(item) }
                            .accessibilityLabel((item.relativePath as NSString).lastPathComponent)
                            .accessibilityAction(named: "View Large") { onOpenLarge(item.id) }
                            .id(item.id)
                            .onAppear { store.loadMoreIfNeeded(current: item) }
                        }
                    }
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
                    .padding(12)
                }
                .onChange(of: store.query) { _, _ in
                    if let first = store.items.first { proxy.scrollTo(first.id, anchor: .top) }
                }
                // Keep the selection in view as the arrow keys (or the large view) move it.
                .onChange(of: store.selectedID) { _, id in
                    if let id { proxy.scrollTo(id) }
                }
                // Back from the large view: the grid may have reflowed (the window was
                // resized meanwhile), so bring the selection into view again.
                .onChange(of: largeViewOpen) { _, open in
                    if !open, let id = store.selectedID { proxy.scrollTo(id) }
                }
            }
            .focusable()
            .focused(focused)
            .focusEffectDisabled()
            .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow]) { press in
                store.moveSelection(.init(press.key), columns: Self.columnCount(width: width))
                return .handled
            }
            .onKeyPress(keys: [.return, .space]) { _ in
                // Not with several selected: opening one would drop the rest.
                guard let id = store.selectedID, store.selectedIDs.count == 1 else { return .ignored }
                onOpenLarge(id)
                return .handled
            }
            .onKeyPress(.escape) { store.selectedID = nil; return .handled }
            .onKeyPress(characters: CharacterSet(charactersIn: LibraryView.reviewKeys + "aA")) { press in
                let key = press.characters.lowercased()
                if key == "a" {
                    guard press.modifiers.contains(.command) else { return .ignored }
                    store.selectAllLoaded(); return .handled
                }
                guard press.modifiers.isDisjoint(with: [.command, .control, .option]) else { return .ignored }
                return store.markSelection(key: key) ? .handled : .ignored
            }
        }
    }

    /// A click selects, so Shift-click ranges and the X / P / U keys keep working; a
    /// double-click opens the image large.
    private func clicked(_ item: LibraryIndex.Item) {
        let event = NSApp.currentEvent
        let modifiers = event?.modifierFlags ?? NSEvent.modifierFlags
        focused.wrappedValue = true
        // `clickCount` raises for anything but a mouse event (an accessibility press).
        if event?.type == .leftMouseUp, event?.clickCount == 2, modifiers.isDisjoint(with: [.command, .shift]) {
            onOpenLarge(item.id)
        } else {
            store.click(item.id, modifiers: modifiers)
        }
    }

    /// Right-click acts on the selection if the cell is part of it, else on that cell.
    @ViewBuilder private func cellMenu(_ item: LibraryIndex.Item) -> some View {
        let ids = store.selectedIDs.contains(item.id) ? store.orderedSelection : [item.id]
        let noun = ids.count == 1 ? "" : " \(ids.count.formatted())"
        if ids.count == 1 {
            Button("View Large") { onOpenLarge(item.id) }
            Divider()
        }
        Menu("Tag\(noun)") {
            ForEach(LibraryIndex.Rating.allCases.reversed(), id: \.self) { r in
                Button(r == .unchecked ? "Clear Tag" : r.title) { store.setRating(r, ids: ids) }
            }
        }
        Menu("Add\(noun) to Project") { LibraryAddToProjectItems(store: store, ids: ids) }
        if let p = store.currentProject, !p.isSmart {
            Button("Remove\(noun) from “\(p.name)”") { store.remove(ids, fromProject: p.id) }
            if ids.count == 1 { Button("Use as Project Cover") { store.setCover(projectID: p.id, imageID: item.id) } }
        }
        Divider()
        Button("Add\(noun) to Generate Moodboard") { store.addToMoodboard(ids, vm: generateVM) }
        Button("Copy\(noun) to Folder…") { store.copyToFolder(ids: ids) }
        if ids.count == 1 {
            Button("Reveal in Finder") { store.revealInFinder(item) }.disabled(!store.isOnline(item))
        }
    }
}

private struct LibraryCell: View {
    let store: LibraryStore
    let item: LibraryIndex.Item
    let selected: Bool
    @State private var image: NSImage?

    var body: some View {
        // The square comes first and the image fills it as an overlay: a scaledToFill
        // image *inside* a ZStack reported its own (non-square) size, so wide and tall
        // renders spilled over their neighbours. See the browser-cell-geometry note.
        DashboardDS.surf2
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                if let image {
                    Image(nsImage: image).resizable().scaledToFill()
                } else {
                    Image(systemName: "photo").foregroundStyle(DashboardDS.muted)
                }
            }
            .clipped()
        .overlay {
            if item.flag == .rejected { Color.black.opacity(0.45) }
        }
        .overlay(alignment: .bottom) {
            LibraryTileStrip(item: item, showsUnchecked: store.query.rating != nil)
        }
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .overlay {
            // Inside the selection ring, so a selected image still shows its mark.
            if item.flag != .none {
                RoundedRectangle(cornerRadius: selected ? 3 : 6)
                    .strokeBorder(item.flag == .rejected ? DashboardDS.red : DashboardDS.green, lineWidth: 3)
                    .padding(selected ? 3 : 0)
            }
        }
        .overlay {
            if selected || item.flag == .none {
                RoundedRectangle(cornerRadius: 6)
                    .strokeBorder(selected ? DashboardDS.brass : DashboardDS.border, lineWidth: selected ? 3 : 1)
            }
        }
        .contentShape(Rectangle())
        .task(id: item.id) {
            image = store.thumbnails.cached(item.id)
            if image == nil {
                image = await store.thumbnails.load(id: item.id, source: store.isOnline(item) ? store.fileURL(for: item) : nil)
            }
        }
    }
}

// MARK: - Detail

private struct LibraryDetailPanel: View {
    let store: LibraryStore
    let detail: LibraryIndex.Detail
    let generateVM: GenerateViewModel
    /// The picture is already on screen, so the panel leaves its own preview out.
    let largeViewOpen: Bool
    let largeImage: NSImage?
    let onOpenLarge: () -> Void
    let onLoad: () -> Void
    @State private var preview: NSImage?
    private var paletteSource: NSImage? { largeImage ?? preview }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if !largeViewOpen {
                    Button(action: onOpenLarge) {
                        ZStack {
                            DashboardDS.surf2
                            if let preview {
                                Image(nsImage: preview).resizable().scaledToFit()
                            } else {
                                ProgressView().controlSize(.small)
                            }
                        }
                        .frame(maxWidth: .infinity)
                        .frame(height: 300)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                        .contentShape(RoundedRectangle(cornerRadius: 8))
                    }
                    .buttonStyle(.plain)
                    .help("View large (Space, or double-click the image in the grid)")
                    .accessibilityLabel("View Large")
                }

                HStack(spacing: 8) {
                    Button("Load into Generate", action: onLoad)
                        .buttonStyle(DashboardPrimaryButtonStyle())
                        .disabled(!store.isOnline(detail.item))
                    Button { store.revealInFinder(detail.item) } label: { Image(systemName: "folder") }
                        .buttonStyle(DashboardGhostButtonStyle())
                        .fixedSize()
                        .help("Reveal in Finder")
                        .disabled(!store.isOnline(detail.item))
                    Button {
                        if let paletteSource { NotificationCenter.default.post(name: .tanqueExtractPalette, object: paletteSource) }
                    } label: { Image(systemName: "paintpalette") }
                        .buttonStyle(DashboardGhostButtonStyle())
                        .fixedSize()
                        .help("Extract Palette: this image's main colours and the closest Wada palette")
                        .accessibilityLabel("Extract Palette")
                        .disabled(paletteSource == nil)
                    Button { store.selectedID = nil } label: { Image(systemName: "xmark") }
                        .buttonStyle(DashboardGhostButtonStyle())
                        .fixedSize()
                        .help("Close")
                }
                HStack(spacing: 8) {
                    flagButton(.rejected, title: "Delete", key: "X", color: DashboardDS.red)
                    flagButton(.picked, title: "Keep", key: "P", color: DashboardDS.green)
                    if detail.item.flag != .none {
                        Button("Clear") { store.setFlag(.none, id: detail.item.id) }
                            .buttonStyle(.plain)
                            .font(TanqueDS.Font.mono(10.5))
                            .foregroundStyle(DashboardDS.muted2)
                    }
                }
                LibraryRatingButtons(current: detail.item.rating) { store.setRating($0, ids: [detail.item.id]) }
                if detail.ratingSource == .prompt, detail.item.rating != .unchecked {
                    Text("Tagged from the prompt, not the picture.").font(TanqueDS.Font.mono(10)).foregroundStyle(DashboardDS.muted)
                }
                projectsRow
                if let kept = detail.keptCopy, store.hidesSensitive, kept.rating.isSensitive {
                    Text("Copy of a hidden image kept elsewhere.").font(TanqueDS.Font.mono(10)).foregroundStyle(DashboardDS.muted)
                } else if let kept = detail.keptCopy {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Copy of an image kept elsewhere:").font(TanqueDS.Font.mono(10)).foregroundStyle(DashboardDS.muted)
                        Button((store.roots.first { $0.id == kept.rootID }?.name ?? "") + "/" + kept.relativePath) {
                            store.selectedID = kept.id
                        }
                        .buttonStyle(.plain)
                        .font(TanqueDS.Font.mono(10.5))
                        .foregroundStyle(DashboardDS.brass)
                        .lineLimit(2).truncationMode(.middle)
                        .help("Show the kept copy")
                    }
                }
                if !store.isOnline(detail.item) {
                    Text("This image's drive is offline.").font(TanqueDS.Font.mono(10.5)).foregroundStyle(DashboardDS.orange)
                }

                if let p = detail.prompt { textBlock("Prompt", p, copyable: true) }
                if let n = detail.negativePrompt { textBlock("Negative", n, copyable: false) }
                grid
                if !detail.loras.isEmpty { textBlock("LoRAs", detail.loras.joined(separator: "\n"), copyable: false) }
                textBlock("File", detail.item.relativePath, copyable: false)
                Text(sourceNote).font(TanqueDS.Font.mono(10)).foregroundStyle(DashboardDS.muted)
            }
            .padding(16)
        }
        .task(id: PreviewKey(id: detail.item.id, largeViewOpen: largeViewOpen)) {
            preview = store.thumbnails.cached(detail.item.id)
            guard !largeViewOpen, store.isOnline(detail.item), let url = store.fileURL(for: detail.item) else { return }
            let big = await Task.detached(priority: .userInitiated) {
                LibraryThumbnails.makeThumbnail(url, maxPixel: 1200)
            }.value
            if let big { preview = NSImage(cgImage: big, size: NSSize(width: big.width, height: big.height)) }
        }
    }

    private struct PreviewKey: Equatable { let id: Int64; let largeViewOpen: Bool }

    /// Which projects the image is in, and the project actions for it.
    private var projectsRow: some View {
        let names = detail.projectIDs.compactMap { id in store.projects.first { $0.id == id }?.name }
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Menu { LibraryAddToProjectItems(store: store, ids: [detail.item.id]) } label: {
                    Label("Add to Project", systemImage: "square.stack")
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .font(TanqueDS.Font.mono(11))
                Button { store.addToMoodboard([detail.item.id], vm: generateVM) } label: { Image(systemName: "rectangle.stack.badge.plus") }
                    .buttonStyle(DashboardGhostButtonStyle())
                    .fixedSize()
                    .help("Add to Generate's moodboard")
                    .accessibilityLabel("Add to Generate moodboard")
                    .disabled(!store.isOnline(detail.item))
            }
            if !names.isEmpty {
                Text("In: " + names.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }.joined(separator: ", "))
                    .font(TanqueDS.Font.mono(10.5)).foregroundStyle(DashboardDS.muted2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let p = store.currentProject, !p.isSmart {
                HStack(spacing: 6) {
                    Button("Remove from project") { store.remove([detail.item.id], fromProject: p.id) }
                        .buttonStyle(DashboardGhostButtonStyle()).fixedSize()
                        .help("Takes it out of “\(p.name)” only. The file isn't touched.")
                    if p.coverID != detail.item.id {
                        Button("Use as cover") { store.setCover(projectID: p.id, imageID: detail.item.id) }
                            .buttonStyle(DashboardGhostButtonStyle()).fixedSize()
                    }
                }
            }
        }
    }

    /// Toggles: pressing the active flag clears it.
    private func flagButton(_ flag: LibraryIndex.Flag, title: String, key: String, color: Color) -> some View {
        let active = detail.item.flag == flag
        return Button { store.setFlag(active ? .none : flag, id: detail.item.id) } label: {
            Label(active ? (flag == .rejected ? "Marked to delete" : "Marked to keep") : title,
                  systemImage: flag == .rejected ? "xmark" : "checkmark")
                .font(TanqueDS.Font.mono(11))
                .padding(.horizontal, 10).padding(.vertical, 5)
                .foregroundStyle(active ? .white : color)
                .background(active ? color : .clear, in: RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(color, lineWidth: 1))
                .contentShape(RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(.plain)
        .help("\(title) (\(key))")
    }

    private var sourceNote: String {
        switch detail.source {
        case .png: return "Settings from the image's Draw Things metadata."
        case .takeoutSidecar: return "Settings from the Google Takeout .json beside the image."
        case .none: return "No generation settings found in this file."
        }
    }

    private var grid: some View {
        let rows: [(String, String?)] = [
            ("Model", detail.item.model),
            ("Size", detail.item.width.flatMap { w in detail.item.height.map { "\(w) × \($0)" } }),
            ("Sampler", detail.sampler),
            ("Steps", detail.steps.map(String.init)),
            ("Guidance", detail.guidance.map { String(format: "%.1f", $0) }),
            ("Seed", detail.seed.map(String.init)),
            ("Date", Date(timeIntervalSince1970: detail.item.taken).formatted(date: .abbreviated, time: .shortened)),
            ("File size", ByteCountFormatter.string(fromByteCount: detail.fileSize, countStyle: .file)),
        ]
        return VStack(alignment: .leading, spacing: 6) {
            ForEach(rows.filter { $0.1 != nil }, id: \.0) { row in
                HStack(alignment: .firstTextBaseline) {
                    Text(row.0).font(TanqueDS.Font.mono(10.5)).foregroundStyle(DashboardDS.muted).frame(width: 70, alignment: .leading)
                    Text(row.1 ?? "").font(TanqueDS.Font.mono(11)).foregroundStyle(DashboardDS.text).textSelection(.enabled)
                }
            }
        }
    }

    private func textBlock(_ label: String, _ value: String, copyable: Bool) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                DashboardCardLabel(text: label)
                Spacer()
                if copyable {
                    Button("Copy") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(value, forType: .string)
                    }
                    .buttonStyle(.plain)
                    .font(TanqueDS.Font.mono(10))
                    .foregroundStyle(DashboardDS.brass)
                }
            }
            Text(value)
                .font(TanqueDS.Font.mono(11))
                .foregroundStyle(DashboardDS.text)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
