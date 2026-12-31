import SwiftUI

// Labs → Library, phase 2a: projects (manual and smart), the multi-selection panel and
// the "Add to Project" menu they share. See Docs/library-plan.md, "Phase 2a".

// MARK: - Sidebar section

struct LibraryProjectsSection: View {
    @Bindable var store: LibraryStore

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            DashboardCardLabel(text: "Projects")
            ForEach(store.projects) { p in
                row(p)
                    .contextMenu {
                        Button("Rename…") { store.namePrompt = .rename(p.id, current: p.name) }
                        if p.isSmart {
                            Button("Update to Current Filters") { store.updateSmartProject(p.id) }
                                .disabled(store.query.projectID != nil)
                        } else {
                            Button("Copy All to Folder…") { copyAll(p) }
                        }
                        Divider()
                        Button("Delete Project…", role: .destructive) { store.projectToDelete = p }
                    }
            }
            HStack(spacing: 6) {
                Button { store.namePrompt = .newProject(adding: []) } label: { Label("New project…", systemImage: "plus") }
                    .buttonStyle(DashboardGhostButtonStyle())
                    .fixedSize()
                if filtersActive {
                    Button { store.namePrompt = .smartProject } label: { Image(systemName: "line.3.horizontal.decrease.circle") }
                        .buttonStyle(DashboardGhostButtonStyle())
                        .fixedSize()
                        .help("Save the current search and filters as a smart project")
                        .accessibilityLabel("Save filters as smart project")
                }
            }
            if store.projects.isEmpty {
                Text("Group images into projects. Select images (Cmd- or Shift-click for several) and use Add to Project, or save a search as a smart project.")
                    .font(TanqueDS.Font.mono(10.5))
                    .foregroundStyle(DashboardDS.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// A saved search is only worth offering once something is filtered.
    private var filtersActive: Bool {
        store.query.projectID == nil && store.query != LibraryIndex.Query(sort: store.query.sort)
    }

    private func copyAll(_ p: LibraryIndex.Project) {
        store.show(p)
        store.copyToFolder(ids: nil)
    }

    private func row(_ p: LibraryIndex.Project) -> some View {
        let selected = store.isShowing(p)
        return Button { store.show(p) } label: {
            HStack(spacing: 8) {
                LibraryCoverThumb(store: store, imageID: p.coverID, smart: p.isSmart)
                VStack(alignment: .leading, spacing: 1) {
                    Text(p.name).font(TanqueDS.Font.monoSemiBold(11.5)).foregroundStyle(DashboardDS.text).lineLimit(1)
                    Text(p.isSmart ? "Smart · \(p.count.formatted()) match" : "\(p.count.formatted()) \(p.count == 1 ? "image" : "images")")
                        .font(TanqueDS.Font.mono(10)).foregroundStyle(DashboardDS.muted)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 6).padding(.vertical, 5)
            .background(selected ? DashboardDS.brassSubtle : .clear, in: RoundedRectangle(cornerRadius: 7))
            .contentShape(RoundedRectangle(cornerRadius: 7))
        }
        .buttonStyle(.plain)
        .help(p.notes.isEmpty ? p.name : p.notes)
        .accessibilityLabel(p.name)
    }
}

/// The cover image, or a symbol when there's none yet.
struct LibraryCoverThumb: View {
    let store: LibraryStore
    let imageID: Int64?
    let smart: Bool
    var size: CGFloat = 30
    @State private var image: NSImage?

    var body: some View {
        DashboardDS.surf2
            .frame(width: size, height: size)
            .overlay {
                if let image {
                    Image(nsImage: image).resizable().scaledToFill()
                } else {
                    Image(systemName: smart ? "line.3.horizontal.decrease.circle" : "square.stack")
                        .font(.system(size: 12)).foregroundStyle(DashboardDS.muted2)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 5))
            .overlay(alignment: .bottomTrailing) {
                if smart && image != nil {
                    Image(systemName: "line.3.horizontal.decrease.circle.fill")
                        .font(.system(size: 10)).foregroundStyle(DashboardDS.brass)
                        .background(Circle().fill(DashboardDS.bg))
                        .offset(x: 3, y: 3)
                }
            }
            .task(id: imageID) {
                guard let id = imageID else { image = nil; return }
                image = store.thumbnails.cached(id)
                if image == nil { image = await store.thumbnail(id: id) }
            }
    }
}

// MARK: - Header above the grid when a project is shown

struct LibraryProjectHeader: View {
    @Bindable var store: LibraryStore
    let project: LibraryIndex.Project
    @State private var notes = ""
    @State private var saveTask: Task<Void, Never>?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: project.isSmart ? "line.3.horizontal.decrease.circle" : "square.stack")
                    .foregroundStyle(DashboardDS.brass)
                Text(project.name).font(TanqueDS.Font.monoSemiBold(13)).foregroundStyle(DashboardDS.text).lineLimit(1)
                if project.isSmart {
                    Text("smart · the filters are its rule").font(TanqueDS.Font.mono(10)).foregroundStyle(DashboardDS.muted)
                }
                Spacer()
                Button { store.copyToFolder(ids: nil) } label: { Label("Copy all to folder…", systemImage: "square.and.arrow.up.on.square") }
                    .buttonStyle(DashboardGhostButtonStyle())
                    .fixedSize()
                    .disabled(store.total == 0 || store.moving)
                    .help("Copies every image in this project to a folder you choose. The originals stay where they are.")
                Button { store.query = LibraryIndex.Query(sort: store.query.sort) } label: { Image(systemName: "xmark") }
                    .buttonStyle(DashboardGhostButtonStyle())
                    .fixedSize()
                    .help("Back to all images")
                    .accessibilityLabel("Close project")
            }
            TextField("", text: $notes, prompt: Text("Notes for this project").foregroundStyle(DashboardDS.muted), axis: .vertical)
                .textFieldStyle(.plain)
                .font(TanqueDS.Font.mono(11))
                .foregroundStyle(DashboardDS.text)
                .lineLimit(1...4)
                .onChange(of: notes) { _, new in
                    guard new != project.notes else { return }
                    saveTask?.cancel()
                    let id = project.id
                    saveTask = Task {
                        try? await Task.sleep(for: .milliseconds(500))
                        guard !Task.isCancelled else { return }
                        store.setNotes(new, projectID: id)
                    }
                }
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
        .background(DashboardDS.surf1)
        .onAppear { notes = project.notes }
        .onChange(of: project.id) { _, _ in notes = project.notes }
    }
}

// MARK: - Add to Project menu

/// Menu items adding `ids` to a manual project, plus "New Project…".
struct LibraryAddToProjectItems: View {
    let store: LibraryStore
    let ids: [Int64]

    var body: some View {
        let manual = store.projects.filter { !$0.isSmart }
        ForEach(manual) { p in
            Button(p.name) { store.add(ids, toProject: p.id) }
                .disabled(store.query.projectID == p.id)
        }
        if !manual.isEmpty { Divider() }
        Button("New Project…") { store.namePrompt = .newProject(adding: ids) }
    }
}

// MARK: - Panel for several selected images

struct LibrarySelectionPanel: View {
    @Bindable var store: LibraryStore
    let generateVM: GenerateViewModel

    var body: some View {
        let ids = store.orderedSelection
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("\(ids.count.formatted()) selected").font(TanqueDS.Font.monoSemiBold(13)).foregroundStyle(DashboardDS.text)
                    Spacer()
                    Button { store.selectedID = nil } label: { Image(systemName: "xmark") }
                        .buttonStyle(DashboardGhostButtonStyle())
                        .fixedSize()
                        .help("Clear the selection")
                        .accessibilityLabel("Clear selection")
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 56), spacing: 4)], spacing: 4) {
                    ForEach(ids.prefix(24), id: \.self) { id in
                        LibraryCoverThumb(store: store, imageID: id, smart: false, size: 56)
                    }
                }
                if ids.count > 24 {
                    Text("and \((ids.count - 24).formatted()) more").font(TanqueDS.Font.mono(10)).foregroundStyle(DashboardDS.muted)
                }

                DashboardCardLabel(text: "Project")
                Menu { LibraryAddToProjectItems(store: store, ids: ids) } label: {
                    Label("Add \(ids.count.formatted()) to Project", systemImage: "square.stack")
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                if let p = store.currentProject, !p.isSmart {
                    Button { store.remove(ids, fromProject: p.id) } label: {
                        Label("Remove \(ids.count.formatted()) from “\(p.name)”", systemImage: "minus.circle")
                    }
                    .buttonStyle(DashboardGhostButtonStyle())
                    .help("Takes them out of this project only. The files aren't touched.")
                }

                DashboardCardLabel(text: "Send")
                Button { store.addToMoodboard(ids, vm: generateVM) } label: {
                    Label("Add to Generate moodboard", systemImage: "rectangle.stack.badge.plus")
                }
                .buttonStyle(DashboardGhostButtonStyle())
                .help("Adds up to \(LibraryStore.moodboardLimit) of them to Generate's moodboard.")
                Button { store.copyToFolder(ids: ids) } label: { Label("Copy to folder…", systemImage: "square.and.arrow.up.on.square") }
                    .buttonStyle(DashboardGhostButtonStyle())
                    .disabled(store.moving)
                    .help("Copies the files to a folder you choose. The originals stay where they are.")

                DashboardCardLabel(text: "Mark")
                HStack(spacing: 8) {
                    Button("Delete (X)") { store.setFlag(.rejected, ids: ids) }
                        .buttonStyle(DashboardGhostButtonStyle()).fixedSize()
                    Button("Keep (P)") { store.setFlag(.picked, ids: ids) }
                        .buttonStyle(DashboardGhostButtonStyle()).fixedSize()
                    Button("Clear (U)") { store.setFlag(.none, ids: ids) }
                        .buttonStyle(DashboardGhostButtonStyle()).fixedSize()
                }
                DashboardCardLabel(text: "NSFW tag")
                let tags = store.selectionRatings
                LibraryRatingButtons(current: tags.count == 1 ? tags[0].rating : nil) { store.setRating($0, ids: ids) }
                if tags.count > 1 {
                    Text(tags.map { "\($0.count.formatted()) \($0.rating.title)" }.joined(separator: " · "))
                        .font(TanqueDS.Font.mono(10.5)).foregroundStyle(DashboardDS.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Text("Cmd-click adds or removes one image, Shift-click selects a range, Cmd-A selects everything loaded.")
                    .font(TanqueDS.Font.mono(9.5)).foregroundStyle(DashboardDS.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(16)
        }
    }
}

// MARK: - Name prompt + delete confirmation

struct LibraryProjectDialogs: ViewModifier {
    @Bindable var store: LibraryStore
    @State private var draft = ""
    /// Presents the alert only after `draft` is filled in: an alert's text field takes its
    /// value when it appears, so presenting straight off `namePrompt` showed Rename empty.
    @State private var showing = false

    func body(content: Content) -> some View {
        content
            .alert(title, isPresented: Binding(get: { showing }, set: { if !$0 { showing = false; store.namePrompt = nil } })) {
                TextField("Name", text: $draft)
                Button(confirmLabel) { commit() }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text(message)
            }
            .onChange(of: store.namePrompt) { _, new in
                if case .rename(_, let current) = new { draft = current } else { draft = "" }
                // Next turn of the run loop, so the alert is built after `draft` has landed.
                if new != nil { DispatchQueue.main.async { showing = true } } else { showing = false }
            }
            .confirmationDialog(deleteTitle, isPresented: Binding(get: { store.projectToDelete != nil },
                                                                   set: { if !$0 { store.projectToDelete = nil } })) {
                if let p = store.projectToDelete {
                    Button("Delete Project", role: .destructive) { store.deleteProject(p.id) }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Only the project goes. Its images stay in the Library and on disk.")
            }
    }

    private var deleteTitle: String { "Delete “\(store.projectToDelete?.name ?? "")”?" }

    private var title: String {
        switch store.namePrompt {
        case .newProject: return "New Project"
        case .smartProject: return "Save as Smart Project"
        case .rename: return "Rename Project"
        case nil: return ""
        }
    }

    private var confirmLabel: String {
        switch store.namePrompt {
        case .rename: return "Rename"
        case .smartProject: return "Save"
        default: return "Create"
        }
    }

    private var message: String {
        switch store.namePrompt {
        case .newProject(let ids) where !ids.isEmpty:
            return "The \(ids.count.formatted()) selected \(ids.count == 1 ? "image goes" : "images go") into it."
        case .smartProject: return "Picking it later puts the current search and filters back."
        default: return ""
        }
    }

    private func commit() {
        switch store.namePrompt {
        case .newProject(let ids): store.createProject(named: draft, adding: ids)
        case .smartProject: store.saveSmartProject(named: draft)
        case .rename(let id, _): store.renameProject(id, to: draft)
        case nil: break
        }
    }
}
