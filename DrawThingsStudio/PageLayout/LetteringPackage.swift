//
//  LetteringPackage.swift
//  TanqueStudio
//
//  Everything a reader app or web page needs to draw the lettering itself, in
//  any language: clean art, lettering.json, and a strings file per language.
//  Positions are pixels of the page's art file, y down.
//

import Foundation
import SwiftData

nonisolated struct LetteringPackageFile: Codable, Sendable {
    struct Point: Codable, Sendable { var x, y: Double }
    struct Rect: Codable, Sendable { var x, y, width, height: Double }

    /// How a balloon comes out in one language after fitting.
    struct Fitted: Codable, Sendable {
        var width, height, fontSize: Double
        var font: String
        var fallbackFonts: [String]
        /// False = drawn as small and wide as allowed, and still too long.
        var fits: Bool
        /// False = no translation; show the source text.
        var translated: Bool
    }

    struct Balloon: Codable, Sendable {
        /// Key into the strings files.
        var textID: String
        /// speech, thought, caption or soundEffect.
        var kind: String
        var speaker: String?
        /// Nil = on the page, not in a panel.
        var panel: String?
        var readingOrder, layerOrder: Int
        var center: Point
        /// Nil for captions and sound effects.
        var tail: Point?
        /// Degrees, clockwise.
        var rotation: Double
        /// leading, center or trailing, from the side the language starts on.
        var alignment: String
        var uppercase: Bool
        var fill, outline, textColor: String
        var outlineWidth: Double
        /// By language code, the source language included.
        var languages: [String: Fitted]
    }

    struct Panel: Codable, Sendable {
        var id: String
        var rect: Rect
    }

    struct Page: Codable, Sendable {
        var name: String
        /// Path inside the package.
        var art: String
        var width, height: Int
        var chapter: Int
        var firstPage, lastPage: Int
        var panels: [Panel]
        var balloons: [Balloon]
    }

    var format = "tanque-lettering-package"
    var version = 1
    var project: String
    var sourceLanguage: String
    /// Every language in the package, the source first.
    var languages: [String]
    /// Path to a language's strings file, by code.
    var strings: [String: String]
    var pages: [Page]
}

/// A file an export writes besides the images.
nonisolated struct ExportFile: Sendable {
    /// Relative to the export folder.
    var path: String
    var data: Data
}

@MainActor
enum LetteringPackage {

    struct Contents {
        /// Art with no lettering.
        var canvases: [ComposedCanvas]
        var files: [ExportFile]
    }

    /// The source language is always included, chosen or not.
    static func build(_ options: PageExportOptions, project: StoryProject, chapter: StoryChapter, page: StoryPage?,
                      root: String, context: ModelContext) -> Contents {
        let format = BookFormat.decode(project.bookFormatJSON)
        let style = LetteringStyle.decode(project.letteringStyleJSON)
        let source = LetteringLanguage(code: project.letteringSourceLanguage)
        let languages = [source] + project.letteringLanguages.filter { options.languages.contains($0.code) }

        var canvases: [ComposedCanvas] = []
        var pages: [LetteringPackageFile.Page] = []
        var lines: [LetteringStrings.Line] = []
        for section in PageExportPlanner.sections(options, project: project, chapter: chapter, page: page) {
            for page in section.pages {
                guard let geo = PageLayoutController.geometry(for: page, format: format),
                      var canvas = PageExportPlanner.canvas(for: page, format: format, chapterNumber: section.number,
                                                            numbers: section.numbers, includeLettering: false,
                                                            context: context) else { continue }
                canvas.folder = "\(root)/art"
                canvases.append(canvas)
                lines += LetteringStrings.lines(project, chapter: page.chapter, page: page)
                let range = section.numbers[page.id] ?? 1...1
                pages.append(.init(
                    name: canvas.name, art: "art/\(canvas.name).png",
                    width: canvas.pixelSize.w, height: canvas.pixelSize.h,
                    chapter: section.number, firstPage: range.lowerBound, lastPage: range.upperBound,
                    panels: geo.panelRects.map { panel in
                        let s = Double(canvas.scale), r = panel.rect
                        return .init(id: panel.panel.id, rect: .init(x: r.minX * s, y: r.minY * s,
                                                                     width: r.width * s, height: r.height * s))
                    },
                    balloons: page.readingLettering.map {
                        balloon($0, on: page, geometry: geo, style: style, languages: languages, scale: canvas.scale)
                    }))
            }
        }

        let paths = Dictionary(uniqueKeysWithValues: languages.map { ($0.code, "strings/\($0.code).json") })
        let manifest = LetteringPackageFile(project: project.name, sourceLanguage: source.code,
                                            languages: languages.map(\.code), strings: paths, pages: pages)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        var files: [ExportFile] = []
        if let data = try? encoder.encode(manifest) { files.append(.init(path: "\(root)/lettering.json", data: data)) }
        for language in languages {
            if let data = LetteringStrings.file(language, project: project, lines: lines).data, let path = paths[language.code] {
                files.append(.init(path: "\(root)/\(path)", data: data))
            }
        }
        return Contents(canvases: canvases, files: files)
    }

    private static func balloon(_ item: LetteringItem, on page: StoryPage, geometry: PageGeometry, style: LetteringStyle,
                                languages: [LetteringLanguage], scale: CGFloat) -> LetteringPackageFile.Balloon {
        let base = LetteringController.compose(item, on: page, geometry: geometry, style: style)
        let pixelsPerPoint = Double(base.unitsPerPoint * scale)
        func pixels(_ p: CGPoint) -> LetteringPackageFile.Point { .init(x: Double(p.x * scale), y: Double(p.y * scale)) }
        var fitted: [String: LetteringPackageFile.Fitted] = [:]
        for language in languages {
            let c = LetteringController.compose(item, on: page, geometry: geometry, style: style, language: language)
            let size = LetteringRenderer.layout(c).size
            fitted[language.code] = .init(
                width: Double(size.width) * pixelsPerPoint, height: Double(size.height) * pixelsPerPoint,
                fontSize: Double(c.fontSize) * pixelsPerPoint, font: c.fontName, fallbackFonts: c.fallbackFonts,
                fits: !c.status.contains(.doesNotFit), translated: !c.status.contains(.untranslated))
        }
        return .init(
            textID: item.textID.uuidString, kind: item.kind.rawValue, speaker: item.speaker.isEmpty ? nil : item.speaker,
            panel: LetteringController.slot(of: item, on: page), readingOrder: item.readingOrder, layerOrder: item.layerOrder,
            center: pixels(base.center), tail: item.kind.hasTail ? pixels(base.tail) : nil,
            rotation: item.rotation, alignment: base.alignment.rawValue, uppercase: item.uppercase ?? style.uppercase,
            fill: base.fillHex, outline: base.strokeHex, textColor: base.textHex,
            outlineWidth: Double(base.outlineWidth) * pixelsPerPoint, languages: fitted)
    }
}
