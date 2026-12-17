//
//  DTProjectExportSheet.swift
//  TanqueStudio
//
//  Progress, then summary, for exporting whole project databases.
//

import SwiftUI
import AppKit

struct DTProjectExportSheet: View {
    let run: DTProjectBrowserViewModel.ProjectExportRun
    let onCancel: () -> Void
    let onDone: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if run.finished { summary } else { progress }
        }
        .padding(20)
        .frame(width: run.finished ? 560 : 420)
        .background(DashboardDS.surf1)
    }

    // MARK: Progress

    private var progress: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Exporting Projects")
                .font(.headline)
                .foregroundStyle(DashboardDS.text)
            VStack(alignment: .leading, spacing: 4) {
                Text(run.currentName.isEmpty ? "Starting…" : run.currentName)
                    .font(TanqueDS.Font.monoSemiBold(12))
                    .foregroundStyle(DashboardDS.text)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text("\(max(run.index, 1)) of \(run.total)")
                    .font(TanqueDS.Font.mono(11))
                    .foregroundStyle(DashboardDS.muted)
            }
            ProgressView(value: Double(run.results.count), total: Double(max(run.total, 1)))
                .tint(DashboardDS.brass)
            HStack {
                if run.cancelRequested {
                    Text("Stopping after this file…")
                        .font(TanqueDS.Font.mono(10.5))
                        .foregroundStyle(DashboardDS.muted)
                }
                Spacer()
                Button("Cancel", action: onCancel)
                    .buttonStyle(DashboardGhostButtonStyle())
                    .fixedSize()
                    .disabled(run.cancelRequested)
                    .keyboardShortcut(.cancelAction)
            }
        }
    }

    // MARK: Summary

    private var failures: Int { run.results.filter { $0.error != nil }.count }

    private var summary: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(failures == 0 ? "Export Complete" : "Export Finished with Problems")
                    .font(.headline)
                    .foregroundStyle(DashboardDS.text)
                Text("\(run.results.count - failures) of \(run.results.count) OK · \(run.folder.lastPathComponent)")
                    .font(TanqueDS.Font.mono(11))
                    .foregroundStyle(DashboardDS.muted)
            }

            ScrollView {
                VStack(spacing: 0) {
                    header
                    ForEach(run.results) { row($0) }
                }
            }
            .frame(maxHeight: 320)
            .background(DashboardDS.surf2, in: RoundedRectangle(cornerRadius: 7))

            HStack(spacing: 8) {
                Button("Show in Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting([run.folder])
                }
                .buttonStyle(DashboardGhostButtonStyle())
                .fixedSize()
                Spacer()
                Button("Done", action: onDone)
                    .buttonStyle(DashboardPrimaryButtonStyle())
                    .fixedSize()
                    .keyboardShortcut(.defaultAction)
            }
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Text("Project").frame(maxWidth: .infinity, alignment: .leading)
            Text("Original").frame(width: 76, alignment: .trailing)
            Text("Exported").frame(width: 76, alignment: .trailing)
            Text("Result").frame(width: 150, alignment: .leading)
        }
        .font(TanqueDS.Font.monoSemiBold(10))
        .foregroundStyle(DashboardDS.muted)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
    }

    private func row(_ r: DTProjectExportResult) -> some View {
        HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text(r.projectName)
                    .lineLimit(1)
                    .truncationMode(.middle)
                if let renamed = r.exportedFileName {
                    Text("as \(renamed)")
                        .font(TanqueDS.Font.mono(9.5))
                        .foregroundStyle(DashboardDS.muted)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Text(DTProjectBrowserViewModel.formatFileSize(r.originalBytes))
                .frame(width: 76, alignment: .trailing)
            Text(r.exportedBytes.map(DTProjectBrowserViewModel.formatFileSize) ?? "—")
                .frame(width: 76, alignment: .trailing)
            Group {
                if let error = r.error {
                    Text(error)
                        .foregroundStyle(DashboardDS.orange)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                } else {
                    Text(r.usedTempCopy ? "OK (via temp copy)" : "OK")
                        .foregroundStyle(DashboardDS.brass)
                }
            }
            .frame(width: 150, alignment: .leading)
        }
        .font(TanqueDS.Font.mono(11))
        .foregroundStyle(DashboardDS.text)
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .overlay(alignment: .top) {
            Rectangle().fill(DashboardDS.border).frame(height: 1)
        }
    }
}
