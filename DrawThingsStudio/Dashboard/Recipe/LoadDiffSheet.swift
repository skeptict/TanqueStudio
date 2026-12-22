//
//  LoadDiffSheet.swift
//  Tanque Studio
//
//  "This replaces N settings": what a load would change, before it changes anything.
//
//  The rows come from running the load's own projection on a copy, so what the sheet
//  lists is exactly what Replace does. Replace is the default button because the toast
//  that follows offers Undo.
//

import SwiftUI

/// The diff itself, without sheet chrome, so Choose Recipe… can show it inside its own
/// sheet instead of stacking a second one.
struct LoadDiffView: View {
    let title: String
    let rows: [RecipeDiffRow]
    var note: String? = nil
    let onCancel: () -> Void
    let onReplace: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(TanqueDS.Font.monoSemiBold(13))
                    .foregroundStyle(DashboardDS.text)
                Text("This replaces \(rows.count) setting\(rows.count == 1 ? "" : "s")")
                    .font(TanqueDS.Font.mono(11))
                    .foregroundStyle(DashboardDS.muted2)
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)

            ScrollView {
                Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 10, verticalSpacing: 7) {
                    ForEach(rows) { row in
                        GridRow {
                            Text(row.label)
                                .font(TanqueDS.Font.mono(11))
                                .foregroundStyle(DashboardDS.muted2)
                            Text(Self.breakable(row.old))
                                .font(TanqueDS.Font.mono(11))
                                .strikethrough(true, color: DashboardDS.muted)
                                .foregroundStyle(DashboardDS.muted)
                            Image(systemName: "arrow.right")
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(DashboardDS.muted)
                                .accessibilityHidden(true)
                            Text(Self.breakable(row.new))
                                .font(TanqueDS.Font.monoSemiBold(11))
                                .foregroundStyle(DashboardDS.text)
                        }
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("\(row.label): \(row.old), becomes \(row.new)")
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
            }
            .frame(maxHeight: 320)
            .fixedSize(horizontal: false, vertical: true)

            Text(footer)
                .font(TanqueDS.Font.mono(10.5))
                .foregroundStyle(DashboardDS.muted)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 8) {
                Spacer()
                Button("Cancel", action: onCancel)
                    .buttonStyle(DashboardGhostButtonStyle())
                    .fixedSize()
                    .keyboardShortcut(.cancelAction)
                Button("Replace \(rows.count)", action: onReplace)
                    .buttonStyle(DashboardPrimaryButtonStyle())
                    .keyboardShortcut(.defaultAction)
                    .accessibilityLabel("Replace \(rows.count) setting\(rows.count == 1 ? "" : "s")")
                    .accessibilityHint("Afterwards, Undo stays in the toast for \(RecipeSession.undoToastSeconds) seconds, then in the Edit menu")
            }
        }
    }

    private var footer: String {
        (note ?? "Prompt and canvas image stay as they are.") + " Everything not listed already matches."
    }

    /// Lets a long file name wrap after its underscores instead of mid-word
    /// ("krea2_textfusion_refu / sal…"). Display only: the row's VoiceOver label
    /// uses the plain text.
    static func breakable(_ value: String) -> String {
        value.replacingOccurrences(of: "_", with: "_\u{200B}")
    }
}

/// The drawer's diff sheet, for loads it starts itself.
struct LoadDiffSheet: View {
    let proposal: RecipeSession.Proposal
    let vm: GenerateViewModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        LoadDiffView(title: proposal.title, rows: proposal.rows, note: proposal.note,
                     onCancel: { RecipeSession.shared.pending = nil; dismiss() },
                     onReplace: { RecipeSession.shared.replace(with: proposal, vm: vm); dismiss() })
            .padding(20)
            .frame(width: 440)
            .background(DashboardDS.bg)
    }
}

/// "Replaced 7 settings · Undo", at the foot of the drawer.
struct RecipeToastView: View {
    let toast: RecipeSession.Toast
    let onUndo: () -> Void
    let onDismiss: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: toast.undoState == nil ? "checkmark.circle" : "arrow.uturn.backward.circle")
                .font(.system(size: 12))
                .foregroundStyle(DashboardDS.muted2)
                .accessibilityHidden(true)
            Text(toast.message)
                .font(TanqueDS.Font.mono(11))
                .foregroundStyle(DashboardDS.text)
            Spacer(minLength: 4)
            if toast.undoState != nil {
                Button("Undo", action: onUndo)
                    .buttonStyle(.dashboardPlain)
                    .font(TanqueDS.Font.monoSemiBold(11))
                    .foregroundStyle(DashboardDS.brass)
                    .padding(.horizontal, 4)
                    .help(toast.step == nil ? "" : "Also Edit \u{25B8} Undo (\u{2318}Z), after this goes")
                    .accessibilityHint((toast.undoSent == nil
                        ? "Puts back the settings from before the load."
                        : "Puts back the settings, prompt and img2img source from before.")
                        + (toast.step == nil ? "" : " Undo in the Edit menu does the same later."))
            }
            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(DashboardDS.muted)
                    .padding(4)
            }
            .buttonStyle(.dashboardPlain)
            .accessibilityLabel("Dismiss")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(DashboardDS.surf3, in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(DashboardDS.border2, lineWidth: 1))
        .padding(.horizontal, 16)
        .accessibilityElement(children: .contain)
    }
}
