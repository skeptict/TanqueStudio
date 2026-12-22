//
//  PageExport.swift
//  TanqueStudio
//
//  Page Layout, Phase 1a: screen export of composed pages.
//
//  Planner (main actor): turns pages into value snapshots (`ComposedCanvas`).
//  Controller: asks for a folder, then composes and writes one file at a time
//  in a detached, cancellable task, so a whole book never sits in memory.
//  Sheet: scope, layout, spread handling and file type.
//
//  Kept apart from StoryExportController, which writes bytes it already holds;
//  page exports are too big to render up front.
//

import SwiftUI
import SwiftData
import AppKit

// MARK: - Options

enum PageExportScope: String, CaseIterable, Identifiable {
    case page, spread, chapter, book
    var id: String { rawValue }
    var label: String {
        switch self {
        case .page: return "Page"
        case .spread: return "Spread"
        case .chapter: return "Chapter"
        case .book: return "Book"
        }
    }
}

enum PageExportLayout: String, CaseIterable, Identifiable {
    /// One file per page; a spread template follows `splitSpreads`.
    case pages
    /// Facing pages side by side (page 1 alone, on the right).
    case spreads
    /// Each chapter's pages stacked in one column, cut between panels.
    case scroll
    /// Every panel on its own.
    case panels
    var id: String { rawValue }
    var label: String {
        switch self {
        case .pages: return "Pages"
        case .spreads: return "Facing spreads"
        case .scroll: return "Vertical scroll"
        case .panels: return "Panel by panel"
        }
    }
}

enum PageExportFileType: String, CaseIterable, Identifiable {
    case png, pdf
    /// Clean art plus lettering and strings as data (see `LetteringPackage`).
    case package
    var id: String { rawValue }
    var label: String { self == .package ? "Lettering package" : rawValue.uppercased() }
}

struct PageExportOptions: Equatable {
    var scope: PageExportScope = .chapter
    var layout: PageExportLayout = .pages
    var splitSpreads = false
    var fileType: PageExportFileType = .png
    var includeLettering = true
    /// Language codes to draw the lettering in; empty = the source language.
    var languages: Set<String> = []
}

// MARK: - Planner

@MainActor
enum PageExportPlanner {

    /// A canvas for one page. Names are "ch01-p03" (or "ch01-p02-03" for a spread).
    static func canvas(for page: StoryPage, format: BookFormat, chapterNumber: Int,
                       numbers: [UUID: ClosedRange<Int>], includeLettering: Bool = true,
                       language: LetteringLanguage? = nil, context: ModelContext) -> ComposedCanvas? {
        guard let geo = PageLayoutController.geometry(for: page, format: format) else { return nil }
        let range = numbers[page.id] ?? 1...1
        let stem = String(format: "ch%02d-p%02d", chapterNumber, range.lowerBound)
            + (range.count > 1 ? String(format: "-%02d", range.upperBound) : "")
        let project = page.chapter?.project
        var panels: [ComposedPanel] = []
        for item in geo.panelRects {
            guard let panel = page.panel(forSlot: item.panel.id) else { continue }
            var composed = ComposedPanel(rect: item.rect, imagePath: nil, crop: .full,
                                         name: "\(stem)-\(item.panel.id)")
            if let take = PageLayoutController.take(for: panel, project: project, language: language,
                                                         clean: !includeLettering, context: context) {
                composed.imagePath = take.filePath
                composed.crop = PageLayoutController.effectiveCrop(panel, take: take, panelRatio: item.ratio)
            }
            panels.append(composed)
        }
        let border = format.borderWidth <= 0 ? 0 : (geo.isScroll ? format.borderWidth : format.borderWidth / 72)
        let lettering = includeLettering
            ? LetteringController.compose(page, geometry: geo, style: .decode(project?.letteringStyleJSON),
                                          language: language, panelName: { "\(stem)-\($0)" })
            : []
        return ComposedCanvas(name: stem, size: geo.trimSize, scale: geo.screenScale,
                              pdfPointsPerUnit: geo.isScroll ? 1 : 72, borderWidth: border,
                              panels: panels, foldX: geo.foldX, lettering: lettering)
    }

    /// Two single pages side by side.
    static func facing(_ left: ComposedCanvas, _ right: ComposedCanvas, name: String) -> ComposedCanvas {
        var out = left
        out.name = name
        out.size = CGSize(width: left.size.width + right.size.width, height: max(left.size.height, right.size.height))
        out.panels = left.panels + right.panels.map { p in
            var q = p
            q.rect = p.rect.offsetBy(dx: left.size.width, dy: 0)
            return q
        }
        out.lettering = left.lettering + right.lettering.map { $0.offsetBy(dx: left.size.width, dy: 0) }
        out.foldX = left.size.width
        return out
    }

    /// Pages stacked in one column with the format's scroll gap between them.
    static func column(_ canvases: [ComposedCanvas], gap: CGFloat, name: String) -> ComposedCanvas? {
        guard var out = canvases.first else { return nil }
        out.name = name
        out.panels = []
        out.lettering = []
        out.foldX = nil
        var y: CGFloat = 0
        for (i, c) in canvases.enumerated() {
            if i > 0 { y += gap }
            out.panels += c.panels.map { p in
                var q = p
                q.rect = p.rect.offsetBy(dx: 0, dy: y)
                return q
            }
            out.lettering += c.lettering.map { $0.offsetBy(dx: 0, dy: y) }
            y += c.size.height
        }
        out.size = CGSize(width: out.size.width, height: y)
        return out
    }

    /// One chapter's share of an export.
    struct Section {
        let number: Int
        let pages: [StoryPage]
        let numbers: [UUID: ClosedRange<Int>]
    }

    static func sections(_ options: PageExportOptions, project: StoryProject, chapter: StoryChapter,
                         page: StoryPage?) -> [Section] {
        (options.scope == .book ? project.sortedChapters : [chapter]).map { ch in
            let all = ch.sortedPages
            let numbers = PageLayoutController.pageNumbers(all)
            let pages: [StoryPage]
            switch options.scope {
            case .page: pages = page.map { [$0] } ?? []
            case .spread: pages = page.map { facingPair(of: $0, in: all, numbers: numbers) } ?? []
            case .chapter, .book: pages = all
            }
            return Section(number: (project.sortedChapters.firstIndex { $0.id == ch.id } ?? 0) + 1,
                           pages: pages, numbers: numbers)
        }
    }

    /// The canvases an export writes, in order. The source language alone goes
    /// straight into the export folder; otherwise each language gets its own.
    static func plan(_ options: PageExportOptions, project: StoryProject, chapter: StoryChapter,
                     page: StoryPage?, context: ModelContext) -> [ComposedCanvas] {
        let source = project.letteringSourceLanguage
        let translated = options.includeLettering
            ? project.letteringLanguages.filter { options.languages.contains($0.code) } : []
        guard !translated.isEmpty else {
            return plan(options, language: nil, project: project, chapter: chapter, page: page, context: context)
        }
        let languages: [LetteringLanguage?] = (options.languages.contains(source) ? [nil] : []) + translated
        return languages.flatMap { language in
            plan(options, language: language, project: project, chapter: chapter, page: page, context: context).map {
                var canvas = $0
                canvas.folder = language?.code ?? source
                return canvas
            }
        }
    }

    private static func plan(_ options: PageExportOptions, language: LetteringLanguage?, project: StoryProject,
                             chapter: StoryChapter, page: StoryPage?, context: ModelContext) -> [ComposedCanvas] {
        let format = BookFormat.decode(project.bookFormatJSON)
        var out: [ComposedCanvas] = []

        for section in sections(options, project: project, chapter: chapter, page: page) {
            let chapterNumber = section.number, pages = section.pages, numbers = section.numbers
            let canvases = pages.compactMap {
                canvas(for: $0, format: format, chapterNumber: chapterNumber, numbers: numbers,
                       includeLettering: options.includeLettering, language: language, context: context)
            }

            switch options.layout {
            case .pages:
                out += canvases
            case .spreads:
                out += pairUp(canvases, pages: pages, numbers: numbers, chapterNumber: chapterNumber)
            case .scroll:
                let name = String(format: "ch%02d-scroll", chapterNumber)
                if let col = column(canvases, gap: CGFloat(format.scrollGap), name: name) {
                    let ranges = PageCompositor.scrollSegments(height: col.size.height, panels: col.panels.map(\.rect)
                        + col.lettering.map(LetteringRenderer.paintedRect))
                    out += ranges.enumerated().map { i, r in
                        PageCompositor.segment(col, r, name: ranges.count == 1 ? name : "\(name)-\(i + 1)")
                    }
                }
            case .panels:
                for c in canvases {
                    out += c.panels.filter { $0.imagePath != nil }.map { PageCompositor.panelCanvas($0, from: c) }
                }
            }
        }
        return out
    }

    /// What needs a look before publishing, a line per language.
    static func warnings(_ canvases: [ComposedCanvas]) -> [String] {
        var folders: [String] = []
        for folder in canvases.compactMap(\.folder) where !folders.contains(folder) { folders.append(folder) }
        return folders.compactMap { folder in
            var seen = Set<UUID>()
            var tooLong: [String] = [], untranslated = 0, outOfDate = 0
            for canvas in canvases where canvas.folder == folder {
                for item in canvas.lettering where seen.insert(item.id).inserted {
                    if item.status.contains(.doesNotFit) { tooLong.append("\(canvas.name) “\(item.text.prefix(24))”") }
                    if item.status.contains(.untranslated) { untranslated += 1 }
                    if item.status.contains(.outOfDate) { outOfDate += 1 }
                }
            }
            var parts: [String] = []
            if untranslated > 0 { parts.append("\(untranslated) not translated, showing the original") }
            if outOfDate > 0 { parts.append("\(outOfDate) out of date") }
            if !tooLong.isEmpty {
                parts.append("\(tooLong.count) too long: " + tooLong.prefix(3).joined(separator: ", ")
                             + (tooLong.count > 3 ? ", …" : ""))
            }
            return parts.isEmpty ? nil : "\(LetteringLanguage(code: folder).name): " + parts.joined(separator: "; ") + "."
        }
    }

    /// `page` and the page facing it (a spread template faces nothing).
    private static func facingPair(of page: StoryPage, in pages: [StoryPage],
                                   numbers: [UUID: ClosedRange<Int>]) -> [StoryPage] {
        guard !page.isSpread, let n = numbers[page.id]?.lowerBound else { return [page] }
        let partnerNumber = n % 2 == 0 ? n + 1 : n - 1
        guard let partner = pages.first(where: { !$0.isSpread && numbers[$0.id]?.lowerBound == partnerNumber })
        else { return [page] }
        return n % 2 == 0 ? [page, partner] : [partner, page]
    }

    /// Even (left) pages joined with the odd page after them.
    private static func pairUp(_ canvases: [ComposedCanvas], pages: [StoryPage],
                               numbers: [UUID: ClosedRange<Int>], chapterNumber: Int) -> [ComposedCanvas] {
        var out: [ComposedCanvas] = []
        var i = 0
        while i < canvases.count {
            let page = pages[i]
            let n = numbers[page.id]?.lowerBound ?? 1
            if !page.isSpread, n % 2 == 0, i + 1 < canvases.count, !pages[i + 1].isSpread {
                let name = String(format: "ch%02d-p%02d-%02d", chapterNumber, n, n + 1)
                out.append(facing(canvases[i], canvases[i + 1], name: name))
                i += 2
            } else {
                out.append(canvases[i])
                i += 1
            }
        }
        return out
    }
}

// MARK: - Controller

@MainActor
@Observable
final class PageExportController {
    var isExporting = false
    var progress = ""
    var summary: String?

    private var task: Task<Void, Never>?

    func export(_ canvases: [ComposedCanvas], files: [ExportFile] = [], options: PageExportOptions, bookName: String) {
        guard !isExporting else { return }
        summary = nil
        guard !canvases.isEmpty else {
            summary = "Nothing to export: no pages in this scope."
            return
        }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Export Here"
        panel.message = "Choose a folder for the exported pages"
        panel.begin { [weak self] response in
            guard response == .OK, let folder = panel.url else { return }
            Task { @MainActor in self?.run(canvases, files: files, options: options, bookName: bookName, folder: folder) }
        }
    }

    func cancel() { task?.cancel() }

    /// Until the running export ends.
    func finished() async { await task?.value }

    func run(_ canvases: [ComposedCanvas], files: [ExportFile], options: PageExportOptions, bookName: String, folder: URL) {
        isExporting = true
        progress = "Starting…"
        let split = options.splitSpreads && options.layout == .pages && options.fileType != .package
        let fileType = options.fileType
        let warnings = PageExportPlanner.warnings(canvases)
        let read: PageCompositor.Reader = { path in
            await MainActor.run { try? ImageFolderAccess.readData(at: URL(fileURLWithPath: path)) }
        }
        let report: @Sendable (String) -> Void = { [weak self] text in
            guard let owner = self else { return }
            Task { @MainActor in owner.progress = text }
        }
        task = Task { [weak self] in
            let accessed = folder.startAccessingSecurityScopedResource()
            defer { if accessed { folder.stopAccessingSecurityScopedResource() } }
            // A detached task doesn't inherit cancellation; pass Stop through by hand.
            let work = Task.detached(priority: .userInitiated) { () -> (files: [String], error: String?) in
                var written: [String] = []
                func write(_ data: Data?, _ name: String) -> String? {
                    guard let data else { return "Could not compose \(name)." }
                    do {
                        let url = folder.appendingPathComponent(name)
                        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                                withIntermediateDirectories: true)
                        try data.write(to: url)
                        written.append(name)
                        return nil
                    } catch { return error.localizedDescription }
                }
                if fileType == .pdf {
                    // One PDF per language.
                    var groups: [(folder: String?, canvases: [ComposedCanvas])] = []
                    for canvas in canvases {
                        if let last = groups.indices.last, groups[last].folder == canvas.folder {
                            groups[last].canvases.append(canvas)
                        } else { groups.append((canvas.folder, [canvas])) }
                    }
                    for group in groups {
                        if Task.isCancelled { break }
                        let name = group.canvases.count == 1 ? group.canvases[0].name : bookName
                        guard let data = await PageCompositor.pdf(group.canvases, read: read) else {
                            return (written, Task.isCancelled ? nil : "Could not make the PDF.")
                        }
                        if let e = write(data, (group.folder.map { "\($0)/" } ?? "") + "\(name).pdf") { return (written, e) }
                    }
                    return (written, nil)
                }
                for file in files {
                    if let e = write(file.data, file.path) { return (written, e) }
                }
                for (i, canvas) in canvases.enumerated() {
                    if Task.isCancelled { break }
                    report("\(i + 1) of \(canvases.count): \(canvas.name)")
                    guard let image = await PageCompositor.bitmap(canvas, read: read) else {
                        return (written, "Could not compose \(canvas.name).")
                    }
                    let parts = split ? PageCompositor.split(image, canvas: canvas) : [image]
                    for (j, part) in parts.enumerated() {
                        let name = (canvas.folder.map { "\($0)/" } ?? "") + canvas.name
                            + (parts.count == 1 ? "" : (j == 0 ? "-L" : "-R"))
                        let size = "\(part.width)x\(part.height)"
                        if let e = write(PageCompositor.png(part), "\(name).png") { return (written, e) }
                        written[written.count - 1] += " (\(size))"
                    }
                }
                return (written, nil)
            }
            let result = await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }
            guard let self else { return }

            isExporting = false
            progress = ""
            let list = result.files.prefix(6).joined(separator: ", ") + (result.files.count > 6 ? ", …" : "")
            if let error = result.error {
                summary = "Export stopped after \(result.files.count) file(s): \(error)"
            } else if Task.isCancelled {
                summary = "Cancelled. \(result.files.count) file(s) written."
            } else {
                summary = "Wrote \(result.files.count) file(s) to \(folder.lastPathComponent): \(list)"
                    + warnings.map { "\n" + $0 }.joined()
            }
        }
    }
}

// MARK: - Sheet

struct PageExportSheet: View {
    let project: StoryProject
    let chapter: StoryChapter
    let page: StoryPage?
    /// The language on the canvas; nil = the source.
    var startLanguage: String?

    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @State private var options = PageExportOptions()
    /// Rebuilt only when an option changes: fitting many balloons in many
    /// languages is too slow to repeat on every redraw.
    @State private var canvases: [ComposedCanvas] = []
    @State private var controller = PageExportController()

    private var format: BookFormat { BookFormat.decode(project.bookFormatJSON) }

    private var layouts: [PageExportLayout] {
        format.isScroll ? [.scroll, .panels] : [.pages, .spreads, .panels]
    }

    private var bookName: String {
        (project.name.isEmpty ? "Pages" : project.name).replacingOccurrences(of: "/", with: "-")
    }

    private var isPackage: Bool { options.fileType == .package }

    private func rebuild() {
        canvases = isPackage
            ? package().canvases
            : PageExportPlanner.plan(options, project: project, chapter: chapter, page: page, context: modelContext)
    }

    private func package() -> LetteringPackage.Contents {
        LetteringPackage.build(options, project: project, chapter: chapter, page: page,
                               root: "\(bookName) lettering", context: modelContext)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: TanqueDS.Spacing.lg) {
            HStack(spacing: 8) {
                Image(systemName: "square.and.arrow.up")
                    .foregroundStyle(TanqueDS.Color.brass)
                Text("Export Pages").tanqueSectionLabel()
                Spacer()
                Text(format.preset.displayName)
                    .font(TanqueDS.Font.bodySmall)
                    .foregroundStyle(TanqueDS.Color.textSecondary)
            }

            row("Scope") {
                TanqueSegmented(selection: $options.scope, options: PageExportScope.allCases.map { ($0, $0.label) })
            }
            if !isPackage {
                row("Layout") {
                    TanqueSegmented(selection: $options.layout, options: layouts.map { ($0, $0.label) })
                }
            }
            if !isPackage && options.layout == .pages && !format.isScroll {
                row("Spread pages") {
                    TanqueSegmented(selection: $options.splitSpreads,
                                    options: [(false, "One wide image"), (true, "Split at the fold")])
                }
            }
            row("File") {
                TanqueSegmented(selection: $options.fileType, options: PageExportFileType.allCases.map { ($0, $0.label) })
            }

            if !isPackage {
                row("Lettering") {
                    Toggle("Include lettering", isOn: $options.includeLettering)
                        .toggleStyle(.checkbox)
                        .font(TanqueDS.Font.bodySmall)
                }
            }
            if !project.letteringLanguages.isEmpty && (isPackage || options.includeLettering) {
                row("Languages") { languagePicker }
            }

            Text(describe(canvases))
                .font(TanqueDS.Font.bodySmall)
                .foregroundStyle(TanqueDS.Color.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            let warnings = PageExportPlanner.warnings(canvases)
            if !warnings.isEmpty && controller.summary == nil {
                Label(warnings.joined(separator: "\n"), systemImage: "exclamationmark.triangle.fill")
                    .font(TanqueDS.Font.bodySmall)
                    .foregroundStyle(TanqueDS.Color.brass)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if controller.isExporting {
                HStack {
                    ProgressView().controlSize(.small)
                    Text(controller.progress)
                        .font(TanqueDS.Font.bodySmall)
                        .foregroundStyle(TanqueDS.Color.textSecondary)
                    Spacer()
                    Button("Stop") { controller.cancel() }
                }
            }
            if let summary = controller.summary {
                Text(summary)
                    .font(TanqueDS.Font.bodySmall)
                    .foregroundStyle(TanqueDS.Color.brass)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 0)
            HStack {
                Spacer()
                Button("Close") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Export…") {
                    controller.export(canvases, files: isPackage ? package().files : [], options: options, bookName: bookName)
                }
                .keyboardShortcut(.defaultAction)
                .tint(TanqueDS.Color.brass)
                .disabled(controller.isExporting || canvases.isEmpty)
            }
        }
        .padding(TanqueDS.Spacing.lg)
        .frame(width: 560, height: 520)
        .background(TanqueDS.Color.surface1)
        // System controls take their colours from the scheme, not from
        // TanqueDS; this sheet is painted dark, so tell them.
        .environment(\.colorScheme, .dark)
        .onAppear {
            if format.isScroll { options.layout = .scroll }
            options.languages = [startLanguage ?? project.letteringSourceLanguage]
            rebuild()
        }
        .onChange(of: options) { rebuild() }
    }

    /// The last language stays ticked: an export needs one. A package always
    /// carries the source.
    private var languagePicker: some View {
        let source = LetteringLanguage(code: project.letteringSourceLanguage)
        return ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 118), alignment: .leading)], alignment: .leading, spacing: 4) {
                ForEach([source] + project.letteringLanguages) { language in
                    let on = options.languages.contains(language.code) || (isPackage && language.code == source.code)
                    Toggle(language.name, isOn: Binding(get: { on }, set: {
                        if $0 { options.languages.insert(language.code) } else { options.languages.remove(language.code) }
                    }))
                    .toggleStyle(.checkbox)
                    .disabled(isPackage ? language.code == source.code : on && options.languages.count == 1)
                }
            }
        }
        .font(TanqueDS.Font.bodySmall)
        .frame(height: project.letteringLanguages.count > 5 ? 66 : project.letteringLanguages.count > 2 ? 40 : 18)
    }

    private func row<Content: View>(_ label: String, @ViewBuilder _ content: () -> Content) -> some View {
        HStack {
            Text(label)
                .font(TanqueDS.Font.body)
                .foregroundStyle(TanqueDS.Color.textSecondary)
                .frame(width: 110, alignment: .leading)
            content()
            Spacer(minLength: 0)
        }
    }

    private func describe(_ canvases: [ComposedCanvas]) -> String {
        guard let first = canvases.first else { return "Nothing to export in this scope." }
        if isPackage {
            let languages = 1 + project.letteringLanguages.filter { options.languages.contains($0.code) }.count
            return "A folder with \(canvases.count) page\(canvases.count == 1 ? "" : "s") of clean art, lettering.json, and strings in \(languages) language\(languages == 1 ? "" : "s"), for a reader that draws the balloons itself."
        }
        let split = options.splitSpreads && options.layout == .pages
        let folders = Set(canvases.compactMap(\.folder)).count
        let files = options.fileType == .pdf ? max(1, folders) : canvases.reduce(0) { $0 + (split && $1.foldX != nil ? 2 : 1) }
        let sizes = Set(canvases.map { "\($0.pixelSize.w) × \($0.pixelSize.h)" })
        let sizeText = sizes.count == 1 ? "\(sizes.first!) px" : "\(sizes.count) sizes, first \(first.pixelSize.w) × \(first.pixelSize.h) px"
        let kind = options.fileType == .pdf
            ? "\(files) PDF\(files == 1 ? "" : "s"), \(canvases.count) page\(canvases.count == 1 ? "" : "s") at trim size"
            : "\(files) PNG file\(files == 1 ? "" : "s")"
        let place = folders > 0 ? ", in a folder per language" : ""
        return "\(kind)\(place). \(options.fileType == .pdf ? "Pixels at screen scale: " : "")\(sizeText)."
    }
}
