//
//  DTExportFormatAccessory.swift
//  TanqueStudio
//
//  The image-format choice at the bottom of the Project Browser's export panels.
//
//  An accessory on the panel rather than a field in the app, because every image
//  export already ends in one of these panels — Export All/Selected, Export
//  Series and Export This Frame — so the choice sits where the files are named.
//  Persisted: someone who wants full-size PNGs wants them every time.
//

import AppKit
import SwiftUI

struct DTExportFormatAccessory: View {
    @AppStorage(DTImageExportFormat.storageKey) private var format: DTImageExportFormat = .jpeg
    var onChange: (DTImageExportFormat) -> Void = { _ in }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Picker("Save images as:", selection: $format) {
                ForEach(DTImageExportFormat.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.radioGroup)
            .horizontalRadioGroupLayout()
            Text(format.detail)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .frame(width: 520, alignment: .leading)
        .onChange(of: format) { _, new in onChange(new) }
    }
}

extension NSSavePanel {
    /// Shows the image-format choice under the panel. `onChange` hears every change,
    /// so a save panel can keep its file extension in step.
    func addImageFormatChooser(onChange: @escaping (DTImageExportFormat) -> Void = { _ in }) {
        let host = NSHostingView(rootView: DTExportFormatAccessory(onChange: onChange))
        host.frame.size = host.fittingSize
        accessoryView = host
        if let open = self as? NSOpenPanel { open.isAccessoryViewDisclosed = true }
    }
}
