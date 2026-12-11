import SwiftUI

/// Labs → Library: browse and search image folders by their generation metadata.
/// Prototype scope (Ned, 2026-12-10): browse and search only — no projects,
/// characters, tags or culling yet.
struct LibraryView: View {
    @Bindable var store: LibraryStore = .shared
    let generateVM: GenerateViewModel
    let onNavigateToGenerate: () -> Void

    var body: some View {
        HStack(spacing: 0) {
            LibrarySidebar(store: store)
                .frame(width: 250)
            Divider().overlay(DashboardDS.border)
            VStack(spacing: 0) {
                LibraryToolbar(store: store)
                Divider().overlay(DashboardDS.border)
                LibraryGrid(store: store)
            }
            if let d = store.detail {
                Divider().overlay(DashboardDS.border)
                LibraryDetailPanel(store: store, detail: d) {
                    if store.loadIntoGenerate(d, vm: generateVM) { onNavigateToGenerate() }
                }
                .frame(width: 330)
            }
        }
        .background(DashboardDS.bg)
        .onAppear { store.refreshRoots() }
    }
}

// MARK: - Sidebar: folders and filters

private struct LibrarySidebar: View {
    @Bindable var store: LibraryStore

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                folders
                if let scan = store.scan { scanCard(scan) }
                if let msg = store.lastMessage {
                    Text(msg)
                        .font(TanqueDS.Font.mono(10.5))
                        .foregroundStyle(DashboardDS.muted2)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }
                filters
            }
            .padding(16)
        }
        .scrollIndicators(.never)
    }

    private var folders: some View {
        VStack(alignment: .leading, spacing: 6) {
            DashboardCardLabel(text: "Folders")
            rootRow(name: "All folders", detail: "\(store.roots.reduce(0) { $0 + $1.imageCount }.formatted()) images",
                    online: true, selected: store.query.rootID == nil) { store.query.rootID = nil }
            ForEach(store.roots) { root in
                rootRow(name: root.name, detail: root.online ? "\(root.imageCount.formatted()) images"
                                                              : "Offline · \(root.imageCount.formatted()) indexed",
                        online: root.online, selected: store.query.rootID == root.id) { store.query.rootID = root.id }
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
            if store.query != LibraryIndex.Query(rootID: store.query.rootID) {
                Button("Clear filters") {
                    store.query = LibraryIndex.Query(rootID: store.query.rootID, sort: store.query.sort)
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
    }

    @State private var confirmBulkReject = false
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
            Text("X marks to delete · P to keep · U clears")
                .font(TanqueDS.Font.mono(9.5)).foregroundStyle(DashboardDS.muted)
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
    private let columns = [GridItem(.adaptive(minimum: 150, maximum: 220), spacing: 8)]

    var body: some View {
        if store.items.isEmpty {
            VStack(spacing: 8) {
                Image(systemName: "photo.on.rectangle.angled").font(.system(size: 28)).foregroundStyle(DashboardDS.muted)
                Text(store.roots.isEmpty ? "No folders yet" : (store.scan != nil ? "Indexing…" : "No images match"))
                    .font(TanqueDS.Font.monoSemiBold(12)).foregroundStyle(DashboardDS.muted2)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVGrid(columns: columns, spacing: 8) {
                        ForEach(store.items) { item in
                            // A Button, not onTapGesture: it's reachable by VoiceOver and
                            // keyboard, and by the accessibility press used to test it.
                            Button { store.selectedID = item.id } label: {
                                LibraryCell(store: store, item: item, selected: store.selectedID == item.id)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel((item.relativePath as NSString).lastPathComponent)
                            .id(item.id)
                            .onAppear { store.loadMoreIfNeeded(current: item) }
                        }
                    }
                    .padding(12)
                }
                .onChange(of: store.query) { _, _ in
                    if let first = store.items.first { proxy.scrollTo(first.id, anchor: .top) }
                }
            }
            .focusable()
            .focusEffectDisabled()
            .onKeyPress(.leftArrow) { step(-1) }
            .onKeyPress(.rightArrow) { step(1) }
            .onKeyPress(.escape) { store.selectedID = nil; return .handled }
            .onKeyPress(characters: CharacterSet(charactersIn: "xXpPuU")) { press in
                guard let sel = store.selectedID else { return .ignored }
                switch press.characters.lowercased() {
                case "x": store.setFlag(.rejected, id: sel)
                case "p": store.setFlag(.picked, id: sel)
                default: store.setFlag(.none, id: sel)
                }
                return step(1)   // Lightroom-style: flag, then move on
            }
        }
    }

    private func step(_ delta: Int) -> KeyPress.Result {
        guard let sel = store.selectedID, let i = store.items.firstIndex(where: { $0.id == sel }) else {
            store.selectedID = store.items.first?.id; return .handled
        }
        let j = min(max(i + delta, 0), store.items.count - 1)
        store.selectedID = store.items[j].id
        store.loadMoreIfNeeded(current: store.items[j])
        return .handled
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
        .overlay(alignment: .bottomLeading) {
            if !item.hasPrompt {
                Text("no metadata")
                    .font(TanqueDS.Font.mono(9))
                    .padding(.horizontal, 5).padding(.vertical, 2)
                    .background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 4))
                    .foregroundStyle(.white)
                    .padding(5)
            }
        }
        .overlay {
            if item.flag == .rejected { Color.black.opacity(0.45) }
        }
        .overlay(alignment: .topTrailing) {
            if item.flag != .none {
                Image(systemName: item.flag == .rejected ? "xmark" : "checkmark")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 22, height: 22)
                    .background(item.flag == .rejected ? DashboardDS.red : DashboardDS.green, in: Circle())
                    .padding(6)
                    .accessibilityLabel(item.flag == .rejected ? "Marked for deletion" : "Marked to keep")
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(selected ? DashboardDS.brass : DashboardDS.border, lineWidth: selected ? 3 : 1))
        .contentShape(Rectangle())
        .help(item.relativePath)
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
    let onLoad: () -> Void
    @State private var preview: NSImage?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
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

                HStack(spacing: 8) {
                    Button("Load into Generate", action: onLoad)
                        .buttonStyle(DashboardPrimaryButtonStyle())
                        .disabled(!store.isOnline(detail.item))
                    Button { store.revealInFinder(detail.item) } label: { Image(systemName: "folder") }
                        .buttonStyle(DashboardGhostButtonStyle())
                        .fixedSize()
                        .help("Reveal in Finder")
                        .disabled(!store.isOnline(detail.item))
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
                if let kept = detail.keptCopy {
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
        .task(id: detail.item.id) {
            preview = store.thumbnails.cached(detail.item.id)
            guard store.isOnline(detail.item), let url = store.fileURL(for: detail.item) else { return }
            let big = await Task.detached(priority: .userInitiated) {
                LibraryThumbnails.makeThumbnail(url, maxPixel: 1200)
            }.value
            if let big { preview = NSImage(cgImage: big, size: NSSize(width: big.width, height: big.height)) }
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
