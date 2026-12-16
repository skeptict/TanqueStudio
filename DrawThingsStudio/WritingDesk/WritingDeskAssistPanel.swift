import SwiftUI

/// The side-panel way of using Assist at the Writing Desk: pick an operation,
/// edit what it reads, run it, then print the answer on the sheet, save it or
/// send it on.
struct WritingDeskAssistPanel: View {
    @Bindable var assist: WritingDeskAssist
    /// The sheet's text, to fill the input from.
    let sheet: String
    let onPrint: (String) -> Void
    let onSave: (String) -> Void
    let onSendToGenerate: (String) -> Void
    let onSendToStyleBrowser: (String) -> Void

    private var controller: AssistController { assist.controller }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                section("OPERATION") {
                    Picker("", selection: Binding(
                        get: { assist.currentOperation?.id ?? "" },
                        set: { controller.selectedOperationID = $0; controller.clearOutcome() })) {
                        ForEach(assist.operations) { Text($0.name).tag($0.id) }
                    }
                    .labelsHidden()
                }

                section("READS") {
                    TextEditor(text: Bindable(controller).inputText)
                        .font(TanqueDS.Font.mono(11.5))
                        .foregroundStyle(DashboardDS.text)
                        .scrollContentBackground(.hidden)
                        .frame(minHeight: 90, maxHeight: 160)
                        .padding(6)
                        .background(DashboardDS.surf1, in: RoundedRectangle(cornerRadius: 6))
                        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(DashboardDS.border, lineWidth: 1))
                        .tanqueTextActions(Bindable(controller).inputText, tint: DashboardDS.muted)
                    Button("Fill from the sheet (\(assist.inputScope.label.lowercased()))") { fillFromSheet() }
                        .buttonStyle(DashboardGhostButtonStyle()).fixedSize()
                }

                HStack(spacing: 8) {
                    if controller.isProcessing {
                        ProgressView().controlSize(.small)
                        Button("Stop") { controller.stop() }
                            .buttonStyle(DashboardGhostButtonStyle()).fixedSize()
                    } else {
                        Button("Run") { run() }
                            .buttonStyle(DashboardPrimaryButtonStyle()).fixedSize()
                            .disabled(controller.inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }

                if let error = controller.errorText {
                    Text(error)
                        .font(TanqueDS.Font.mono(11))
                        .foregroundStyle(DashboardDS.brass)
                        .textSelection(.enabled)
                }

                if let result = controller.resultText {
                    section("RESULT") {
                        Text(result)
                            .font(TanqueDS.Font.mono(11.5))
                            .foregroundStyle(DashboardDS.text)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(8)
                            .background(DashboardDS.surf1, in: RoundedRectangle(cornerRadius: 6))
                            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(DashboardDS.border2, lineWidth: 1))
                            .textSelection(.enabled)
                    }
                }

                section(controller.resultText == nil ? "USE WHAT IT READS" : "USE THE RESULT") {
                    let prompt = (controller.resultText ?? controller.inputText)
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    VStack(alignment: .leading, spacing: 6) {
                        if controller.resultText != nil {
                            Button("Print on the sheet") { onPrint(prompt) }
                                .buttonStyle(DashboardPrimaryButtonStyle()).fixedSize()
                        }
                        Button("Save prompt") { onSave(prompt) }
                            .buttonStyle(DashboardGhostButtonStyle()).fixedSize()
                        Button("Send to Generate") { onSendToGenerate(prompt) }
                            .buttonStyle(DashboardGhostButtonStyle()).fixedSize()
                        Button("Send to Style Browser") { onSendToStyleBrowser(prompt) }
                            .buttonStyle(DashboardGhostButtonStyle()).fixedSize()
                            .help("Opens a new Style Browser set with this as its subject.")
                        if controller.resultText != nil {
                            Button("Discard result") { controller.clearOutcome() }
                                .buttonStyle(DashboardGhostButtonStyle()).fixedSize()
                        }
                    }
                    .disabled(prompt.isEmpty)
                }
            }
            .padding(14)
        }
        .frame(width: 300)
        .background(DashboardDS.surf1.opacity(0.6))
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(DashboardDS.border2, lineWidth: 1))
        .onAppear {
            assist.loadOperations()
            if controller.inputText.isEmpty { fillFromSheet() }
        }
    }

    private func section<Content: View>(_ title: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(TanqueDS.Font.monoSemiBold(9.5))
                .tracking(0.6)
                .foregroundStyle(DashboardDS.muted)
            content()
        }
    }

    private func fillFromSheet() {
        controller.inputText = WritingDeskAssist.input(from: sheet, scope: assist.inputScope)
    }

    private func run() {
        if let problem = assist.run(input: controller.inputText) {
            controller.errorText = problem
        }
    }
}
