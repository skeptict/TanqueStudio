import SwiftUI

// MARK: - Settings chrome
//
// Settings used to paint itself in the dark `TanqueDS` palette while being hosted
// inside the Dashboard's light shell. Every control SwiftUI draws for itself —
// text-field placeholders, unstyled buttons, pickers — resolves its colours from
// the environment's colour scheme, which was light, so they came out dark-on-dark
// and effectively invisible. The fix is to stop fighting the environment: this
// screen is now on the same paper palette as everything else, which makes the
// system chrome legible for free and removes a dark island from a light app.

/// Section heading on paper. `tanqueSectionLabel()` uses the dark palette's muted
/// grey, which is near-invisible here.
struct SettingsSectionLabel: ViewModifier {
    func body(content: Content) -> some View {
        content
            .font(TanqueDS.Font.sectionLabel)
            .foregroundStyle(DashboardDS.muted)
            .kerning(0.8)
            .textCase(.uppercase)
    }
}

extension View {
    func settingsSectionLabel() -> some View { modifier(SettingsSectionLabel()) }
}

/// Ghost button sized to its label.
///
/// `DashboardGhostButtonStyle` sets `maxWidth: .infinity` because it is built for
/// full-width cards; these sit inline beside fields and text, where stretching
/// would push everything else off the row.
struct SettingsButtonStyle: ButtonStyle {
    var prominent = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(TanqueDS.Font.monoSemiBold(11))
            .foregroundStyle(prominent ? DashboardDS.onBrass : DashboardDS.muted2)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background {
                if prominent {
                    RoundedRectangle(cornerRadius: 6).fill(DashboardDS.brass)
                } else {
                    RoundedRectangle(cornerRadius: 6).strokeBorder(DashboardDS.border2, lineWidth: 1)
                }
            }
            .opacity(configuration.isPressed ? 0.6 : 1)
    }
}

struct SettingsView: View {
    @State private var settings = AppSettings.shared
    @State private var connectionStatus: ConnectionStatus = .idle
    @State private var llmStatus: LLMStatus = .idle
    @State private var showDTHostHistory = false
    @State private var showLLMHostHistory = false
    @State private var showYuE2HostHistory = false
    @State private var yue2Status: YuE2TestStatus = .idle
    @State private var yue2TestTask: Task<Void, Never>?
    @State private var revealSharedSecret = false
    @State private var newPresetName = ""
    @State private var newLLMPresetName = ""
    @State private var connectionTestTask: Task<Void, Never>?
    @State private var llmTestTask: Task<Void, Never>?
    @State private var showAcknowledgements = false
    @State private var clearing: ClearTarget?
    @State private var clearResults: [ClearTarget: String] = [:]
    @ObservedObject private var updater = AppUpdater.shared

    private var updatesLastCheckedText: String {
        guard let date = updater.lastUpdateCheckDate else { return "Not checked yet" }
        return "Last checked \(date.formatted(date: .abbreviated, time: .shortened))"
    }

    enum ConnectionStatus { case idle, testing, success, secretRequired, failure }

    enum YuE2TestStatus {
        case idle, testing
        case success(String, ready: Bool)   // summary; false when the models are missing
        case failure(String)
        var isTesting: Bool { if case .testing = self { return true }; return false }
    }

    /// What Diagnostics can clear.
    private enum ClearTarget {
        case requestLog, renderHistory

        var title: String {
            self == .requestLog ? "Clear Request Log?" : "Clear Render History?"
        }
        var message: String {
            switch self {
            case .requestLog:
                return "This deletes the record of every request sent to Draw Things, prompts included. This cannot be undone."
            case .renderHistory:
                return "This deletes every finished render's entry in the Ledger, with its prompt, settings and small preview. Images saved in your gallery are kept. This cannot be undone."
            }
        }
    }

    enum LLMStatus {
        case idle, testing
        case success(Int)   // model count
        case failure(String)
        var isTesting: Bool { if case .testing = self { return true }; return false }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: TanqueDS.Spacing.lg) {

                // MARK: Draw Things Connection
                VStack(alignment: .leading, spacing: TanqueDS.Spacing.sm) {
                    Text("DRAW THINGS CONNECTION").settingsSectionLabel()
                    VStack(spacing: 0) {
                        HStack(spacing: TanqueDS.Spacing.xs) {
                            TextField("Host", text: $settings.dtHost)
                                .textFieldStyle(.plain)
                                .font(TanqueDS.Font.body)
                                .foregroundStyle(DashboardDS.text)
                                .onSubmit { settings.addDTHost(settings.dtHost) }
                            Button { showDTHostHistory.toggle() } label: {
                                Image(systemName: "chevron.down").font(.caption)
                                    .foregroundStyle(DashboardDS.muted2)
                            }
                            .buttonStyle(.borderless)
                            .help("Recent hosts")
                            .popover(isPresented: $showDTHostHistory, arrowEdge: .bottom) {
                                hostHistoryPopover(
                                    history: settings.dtHostHistory,
                                    onSelect: { host in settings.dtHost = host; showDTHostHistory = false },
                                    onDelete: { host in settings.dtHostHistory.removeAll { $0 == host } },
                                    onClear: { settings.dtHostHistory = []; showDTHostHistory = false }
                                )
                            }
                        }
                        .padding(.horizontal, TanqueDS.Spacing.md)
                        .padding(.vertical, TanqueDS.Spacing.sm)
                        .background(DashboardDS.surf1)

                        Rectangle().fill(DashboardDS.border).frame(height: 1)

                        HStack {
                            Text("Port")
                                .font(TanqueDS.Font.body)
                                .foregroundStyle(DashboardDS.muted2)
                            Spacer()
                            TextField("Port", value: $settings.dtPort, format: .number)
                                .textFieldStyle(.plain)
                                .font(TanqueDS.Font.bodyMedium)
                                .foregroundStyle(DashboardDS.text)
                                .multilineTextAlignment(.trailing)
                                .frame(width: 80)
                        }
                        .padding(.horizontal, TanqueDS.Spacing.md)
                        .padding(.vertical, TanqueDS.Spacing.sm)
                        .background(DashboardDS.surf1)

                        Rectangle().fill(DashboardDS.border).frame(height: 1)

                        HStack(spacing: TanqueDS.Spacing.xs) {
                            Group {
                                if revealSharedSecret {
                                    TextField("Shared Secret", text: $settings.dtSharedSecret)
                                } else {
                                    SecureField("Shared Secret", text: $settings.dtSharedSecret)
                                }
                            }
                            .textFieldStyle(.plain)
                            .font(TanqueDS.Font.body)
                            .foregroundStyle(DashboardDS.text)
                            Button { revealSharedSecret.toggle() } label: {
                                Image(systemName: revealSharedSecret ? "eye.slash" : "eye").font(.caption)
                                    .foregroundStyle(DashboardDS.muted2)
                            }
                            .buttonStyle(.borderless)
                            .help(revealSharedSecret ? "Hide shared secret" : "Show shared secret")
                        }
                        .padding(.horizontal, TanqueDS.Spacing.md)
                        .padding(.vertical, TanqueDS.Spacing.sm)
                        .background(DashboardDS.surf1)

                        Text("Spaces are ignored.")
                            .font(TanqueDS.Font.bodySmall)
                            .foregroundStyle(DashboardDS.muted)
                            .padding(.horizontal, TanqueDS.Spacing.md)
                            .padding(.bottom, TanqueDS.Spacing.sm)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(DashboardDS.surf1)

                        Rectangle().fill(DashboardDS.border).frame(height: 1)

                        HStack {
                            Button(action: testConnection) {
                                Label("Test Connection", systemImage: "network")
                                    .font(TanqueDS.Font.body)
                            }
                            .buttonStyle(SettingsButtonStyle())
                            .disabled(connectionStatus == .testing)
                            .help("Check the gRPC connection to Draw Things and load the model inventory.")
                            if connectionStatus == .testing {
                                Button("Cancel") { connectionTestTask?.cancel() }
                                    .buttonStyle(SettingsButtonStyle())
                                    .font(TanqueDS.Font.body)
                                    .buttonStyle(.borderless)
                                    .foregroundStyle(DashboardDS.muted2)
                            }
                            Spacer()
                            switch connectionStatus {
                            case .idle:    EmptyView()
                            case .testing: ProgressView().scaleEffect(0.7)
                            case .success:
                                Label("Connected", systemImage: "checkmark.circle.fill")
                                    .font(TanqueDS.Font.body)
                                    .foregroundStyle(DashboardDS.green)
                            case .secretRequired:
                                Label("Secret required", systemImage: "key.fill")
                                    .font(TanqueDS.Font.body)
                                    .foregroundStyle(DashboardDS.muted)
                                    .help("Reached Draw Things, but it requires a shared secret that's missing or incorrect.")
                            case .failure:
                                Label("Failed", systemImage: "xmark.circle.fill")
                                    .font(TanqueDS.Font.body)
                                    .foregroundStyle(DashboardDS.muted)
                            }
                        }
                        .padding(.horizontal, TanqueDS.Spacing.md)
                        .padding(.vertical, TanqueDS.Spacing.sm)
                        .background(DashboardDS.surf1)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: TanqueDS.Layout.panelCornerRadius))
                    .overlay(RoundedRectangle(cornerRadius: TanqueDS.Layout.panelCornerRadius)
                        .strokeBorder(DashboardDS.border, lineWidth: 1))
                }

                // MARK: Draw Things Server Presets
                serverPresetsSection

                // MARK: LLM Assist
                VStack(alignment: .leading, spacing: TanqueDS.Spacing.sm) {
                    Text("LLM ASSIST").settingsSectionLabel()
                    VStack(spacing: 0) {
                        HStack {
                            Text("Provider")
                                .font(TanqueDS.Font.body)
                                .foregroundStyle(DashboardDS.muted2)
                            Spacer()
                            Picker("", selection: $settings.llmProvider) {
                                ForEach(LLMProvider.allCases, id: \.self) { p in
                                    Text(p.displayName).tag(p)
                                }
                            }
                            .labelsHidden()
                            .pickerStyle(.menu)
                        }
                        .padding(.horizontal, TanqueDS.Spacing.md)
                        .padding(.vertical, TanqueDS.Spacing.sm)
                        .background(DashboardDS.surf1)

                        Rectangle().fill(DashboardDS.border).frame(height: 1)

                        HStack(spacing: TanqueDS.Spacing.xs) {
                            TextField(settings.llmProvider.defaultBaseURL, text: $settings.llmBaseURL)
                                .textFieldStyle(.plain)
                                .font(TanqueDS.Font.body)
                                .foregroundStyle(DashboardDS.text)
                                .help("Leave blank to use the provider default URL")
                                .onSubmit { settings.addLLMHost(settings.llmBaseURL) }
                            Button { showLLMHostHistory.toggle() } label: {
                                Image(systemName: "chevron.down").font(.caption)
                                    .foregroundStyle(DashboardDS.muted2)
                            }
                            .buttonStyle(.borderless)
                            .help("Recent hosts")
                            .popover(isPresented: $showLLMHostHistory, arrowEdge: .bottom) {
                                hostHistoryPopover(
                                    history: settings.llmHostHistory,
                                    onSelect: { host in settings.llmBaseURL = host; showLLMHostHistory = false },
                                    onDelete: { host in settings.llmHostHistory.removeAll { $0 == host } },
                                    onClear: { settings.llmHostHistory = []; showLLMHostHistory = false }
                                )
                            }
                        }
                        .padding(.horizontal, TanqueDS.Spacing.md)
                        .padding(.vertical, TanqueDS.Spacing.sm)
                        .background(DashboardDS.surf1)

                        Rectangle().fill(DashboardDS.border).frame(height: 1)

                        SecureField("API key or token (Jan, Msty Nexus)", text: $settings.llmAPIKey)
                            .textFieldStyle(.plain)
                            .font(TanqueDS.Font.body)
                            .foregroundStyle(DashboardDS.text)
                            .help("Sent as a Bearer token. Required by Jan, by Msty Nexus (which issues its own local tokens), and by Splash when it was started with --api-key.")
                            .padding(.horizontal, TanqueDS.Spacing.md)
                            .padding(.vertical, TanqueDS.Spacing.sm)
                            .background(DashboardDS.surf1)

                        Rectangle().fill(DashboardDS.border).frame(height: 1)

                        HStack {
                            Button(action: testLLMConnection) {
                                Label("Test Connection", systemImage: "network")
                                    .font(TanqueDS.Font.body)
                            }
                            .disabled(llmStatus.isTesting)
                            .help("Check the LLM provider and list its available models.")
                            if llmStatus.isTesting {
                                Button("Cancel") { llmTestTask?.cancel() }
                                    .buttonStyle(SettingsButtonStyle())
                                    .font(TanqueDS.Font.body)
                                    .buttonStyle(.borderless)
                                    .foregroundStyle(DashboardDS.muted2)
                            }
                            Spacer()
                            switch llmStatus {
                            case .idle:    EmptyView()
                            case .testing: ProgressView().scaleEffect(0.7)
                            case .success(let count):
                                if settings.llmProvider == .jan && count == 0 {
                                    Label("Connected (enter model name manually)", systemImage: "checkmark.circle.fill")
                                        .foregroundStyle(DashboardDS.green)
                                        .font(TanqueDS.Font.bodySmall)
                                } else {
                                    Label("\(count) model\(count == 1 ? "" : "s")", systemImage: "checkmark.circle.fill")
                                        .foregroundStyle(DashboardDS.green)
                                        .font(TanqueDS.Font.body)
                                }
                            case .failure(let msg):
                                Label(msg, systemImage: "xmark.circle.fill")
                                    .foregroundStyle(DashboardDS.muted)
                                    .font(TanqueDS.Font.body)
                                    .lineLimit(2)
                            }
                        }
                        .padding(.horizontal, TanqueDS.Spacing.md)
                        .padding(.vertical, TanqueDS.Spacing.sm)
                        .background(DashboardDS.surf1)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: TanqueDS.Layout.panelCornerRadius))
                    .overlay(RoundedRectangle(cornerRadius: TanqueDS.Layout.panelCornerRadius)
                        .strokeBorder(DashboardDS.border, lineWidth: 1))
                }

                // MARK: LLM Presets
                llmPresetsSection

                // MARK: Audio
                VStack(alignment: .leading, spacing: TanqueDS.Spacing.sm) {
                    Text("AUDIO").settingsSectionLabel()
                    VStack(spacing: 0) {
                        HStack(spacing: TanqueDS.Spacing.xs) {
                            Text("YuE2 Studio")
                                .font(TanqueDS.Font.body)
                                .foregroundStyle(DashboardDS.muted2)
                            TextField(YuE2Client.defaultAddress, text: $settings.yue2BaseURL)
                                .textFieldStyle(.plain)
                                .font(TanqueDS.Font.body)
                                .foregroundStyle(DashboardDS.text)
                                .help("Where YuE2 Studio runs, for Score this clip. Leave blank for this Mac.")
                                .onSubmit { settings.addYuE2Host(settings.yue2BaseURL) }
                            Button { showYuE2HostHistory.toggle() } label: {
                                Image(systemName: "chevron.down").font(.caption)
                                    .foregroundStyle(DashboardDS.muted2)
                            }
                            .buttonStyle(.borderless)
                            .help("Recent addresses")
                            .popover(isPresented: $showYuE2HostHistory, arrowEdge: .bottom) {
                                hostHistoryPopover(
                                    history: settings.yue2HostHistory,
                                    onSelect: { host in settings.yue2BaseURL = host; showYuE2HostHistory = false },
                                    onDelete: { host in settings.yue2HostHistory.removeAll { $0 == host } },
                                    onClear: { settings.yue2HostHistory = []; showYuE2HostHistory = false }
                                )
                            }
                        }
                        .padding(.horizontal, TanqueDS.Spacing.md)
                        .padding(.vertical, TanqueDS.Spacing.sm)
                        .background(DashboardDS.surf1)

                        Rectangle().fill(DashboardDS.border).frame(height: 1)

                        HStack {
                            Button(action: testYuE2Connection) {
                                Label("Test", systemImage: "music.note")
                                    .font(TanqueDS.Font.body)
                            }
                            .disabled(yue2Status.isTesting)
                            .help("Ask YuE2 Studio whether it is running and has its models.")
                            if yue2Status.isTesting {
                                Button("Cancel") { yue2TestTask?.cancel() }
                                    .buttonStyle(SettingsButtonStyle())
                            }
                            Spacer()
                            switch yue2Status {
                            case .idle:    EmptyView()
                            case .testing: ProgressView().scaleEffect(0.7)
                            case .success(let summary, let ready):
                                Label(summary, systemImage: ready ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                                    .foregroundStyle(ready ? DashboardDS.green : DashboardDS.muted)
                                    .font(TanqueDS.Font.body)
                                    .lineLimit(2)
                            case .failure:
                                // Shown in full on its own row below: it carries the
                                // command that starts YuE2, which must not be truncated.
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundStyle(DashboardDS.muted)
                            }
                        }
                        .padding(.horizontal, TanqueDS.Spacing.md)
                        .padding(.vertical, TanqueDS.Spacing.sm)
                        .background(DashboardDS.surf1)

                        if case .failure(let msg) = yue2Status {
                            Text(msg)
                                .font(TanqueDS.Font.bodySmall)
                                .foregroundStyle(DashboardDS.muted2)
                                .fixedSize(horizontal: false, vertical: true)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, TanqueDS.Spacing.md)
                                .padding(.bottom, TanqueDS.Spacing.sm)
                                .background(DashboardDS.surf1)
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: TanqueDS.Layout.panelCornerRadius))
                    .overlay(RoundedRectangle(cornerRadius: TanqueDS.Layout.panelCornerRadius)
                        .strokeBorder(DashboardDS.border, lineWidth: 1))
                    Text("Scores for Score this clip. YuE2’s model weights are CC BY-NC 4.0: non-commercial use only.")
                        .font(TanqueDS.Font.bodySmall)
                        .foregroundStyle(DashboardDS.muted)
                }

                // MARK: Image Folder
                VStack(alignment: .leading, spacing: TanqueDS.Spacing.sm) {
                    Text("IMAGE FOLDER").settingsSectionLabel()
                    VStack(spacing: 0) {
                        HStack {
                            Text(settings.defaultImageFolder.isEmpty
                                 ? "Default (App Support/TanqueStudio/GeneratedImages)"
                                 : settings.defaultImageFolder)
                                .font(TanqueDS.Font.body)
                                .foregroundStyle(DashboardDS.muted2)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Spacer()
                            if !settings.defaultImageFolder.isEmpty {
                                Button("Reset to Default") {
                                    settings.defaultImageFolder = ""
                                    settings.defaultImageFolderBookmark = nil
                                }
                                .buttonStyle(SettingsButtonStyle())
                            }
                            Button("Browse…") { browseForFolder() }
                                .buttonStyle(SettingsButtonStyle(prominent: true))
                                .help("Choose where generated images are saved.")
                        }
                        .padding(.horizontal, TanqueDS.Spacing.md)
                        .padding(.vertical, TanqueDS.Spacing.sm)
                        .background(DashboardDS.surf1)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: TanqueDS.Layout.panelCornerRadius))
                    .overlay(RoundedRectangle(cornerRadius: TanqueDS.Layout.panelCornerRadius)
                        .strokeBorder(DashboardDS.border, lineWidth: 1))
                }

                // MARK: LLM Operations Folder
                VStack(alignment: .leading, spacing: TanqueDS.Spacing.sm) {
                    Text("LLM OPERATIONS FOLDER").settingsSectionLabel()
                    VStack(spacing: 0) {
                        HStack {
                            Text(settings.llmOperationsFolder.isEmpty
                                 ? "Default (App Support/TanqueStudio/LLMOperations)"
                                 : settings.llmOperationsFolder)
                                .font(TanqueDS.Font.body)
                                .foregroundStyle(DashboardDS.muted2)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Spacer()
                            if !settings.llmOperationsFolder.isEmpty {
                                Button("Reset to Default") {
                                    settings.llmOperationsFolder = ""
                                    settings.llmOperationsFolderBookmark = nil
                                    NotificationCenter.default.post(name: .tanqueLLMOperationsFolderChanged, object: nil)
                                }
                                .buttonStyle(SettingsButtonStyle())
                            }
                            Button("Browse…") { browseForLLMOperationsFolder() }
                                .buttonStyle(SettingsButtonStyle(prominent: true))
                                .help("Choose the folder that holds your LLM operation (.md) files.")
                        }
                        .padding(.horizontal, TanqueDS.Spacing.md)
                        .padding(.vertical, TanqueDS.Spacing.sm)
                        .background(DashboardDS.surf1)

                        Rectangle().fill(DashboardDS.border).frame(height: 1)

                        Text("Markdown operation files (.md) load from this folder. Choose a synced or shared folder to use the same operations across machines. Built-in defaults are seeded into an empty folder.")
                            .font(TanqueDS.Font.bodySmall)
                            .foregroundStyle(DashboardDS.muted)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, TanqueDS.Spacing.md)
                            .padding(.vertical, TanqueDS.Spacing.sm)
                            .background(DashboardDS.surf1)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: TanqueDS.Layout.panelCornerRadius))
                    .overlay(RoundedRectangle(cornerRadius: TanqueDS.Layout.panelCornerRadius)
                        .strokeBorder(DashboardDS.border, lineWidth: 1))
                }

                // MARK: Generation
                VStack(alignment: .leading, spacing: TanqueDS.Spacing.sm) {
                    Text("GENERATION").settingsSectionLabel()
                    VStack(spacing: 0) {
                        HStack {
                            Text("Auto-save generated images")
                                .font(TanqueDS.Font.body)
                                .foregroundStyle(DashboardDS.muted2)
                            Spacer()
                            // The native checkbox ignores `.tint()` on this theme and
                            // renders system blue; DashboardDS draws its own for that
                            // exact reason.
                            Toggle("", isOn: $settings.autoSaveGenerated)
                                .labelsHidden()
                                .toggleStyle(.dashboardCheckbox)
                        }
                        .padding(.horizontal, TanqueDS.Spacing.md)
                        .padding(.vertical, TanqueDS.Spacing.sm)
                        .background(DashboardDS.surf1)

                        Rectangle().fill(DashboardDS.border).frame(height: 1)

                        Text("Images are saved automatically after each generation. Turn off to save manually from the Actions tab.")
                            .font(TanqueDS.Font.bodySmall)
                            .foregroundStyle(DashboardDS.muted)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, TanqueDS.Spacing.md)
                            .padding(.vertical, TanqueDS.Spacing.sm)
                            .background(DashboardDS.surf1)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: TanqueDS.Layout.panelCornerRadius))
                    .overlay(RoundedRectangle(cornerRadius: TanqueDS.Layout.panelCornerRadius)
                        .strokeBorder(DashboardDS.border, lineWidth: 1))
                }

                // MARK: Story Studio
                VStack(alignment: .leading, spacing: TanqueDS.Spacing.sm) {
                    Text("STORY STUDIO").settingsSectionLabel()
                    VStack(spacing: 0) {
                        HStack {
                            Text("New project default config")
                                .font(TanqueDS.Font.body)
                                .foregroundStyle(DashboardDS.muted2)
                            Spacer()
                            let savedConfigNames = StoryFlowStorage.shared.loadVariables()
                                .filter { $0.type == .config }
                                .map(\.name)
                                .sorted()
                            Picker("", selection: $settings.storyStudioDefaultConfigName) {
                                Text("Built-in (Krea 2 Turbo)").tag("")
                                ForEach(savedConfigNames, id: \.self) { name in
                                    Text(name).tag(name)
                                }
                            }
                            .labelsHidden()
                            .pickerStyle(.menu)
                        }
                        .padding(.horizontal, TanqueDS.Spacing.md)
                        .padding(.vertical, TanqueDS.Spacing.sm)
                        .background(DashboardDS.surf1)

                        Rectangle().fill(DashboardDS.border).frame(height: 1)

                        Text("The config every new Story Studio project's Base Config starts from. Copied in once — editing this later never changes existing projects.")
                            .font(TanqueDS.Font.bodySmall)
                            .foregroundStyle(DashboardDS.muted)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, TanqueDS.Spacing.md)
                            .padding(.vertical, TanqueDS.Spacing.sm)
                            .background(DashboardDS.surf1)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: TanqueDS.Layout.panelCornerRadius))
                    .overlay(RoundedRectangle(cornerRadius: TanqueDS.Layout.panelCornerRadius)
                        .strokeBorder(DashboardDS.border, lineWidth: 1))
                }

                // MARK: Updates
                VStack(alignment: .leading, spacing: TanqueDS.Spacing.sm) {
                    Text("UPDATES").settingsSectionLabel()
                    VStack(spacing: 0) {
                        HStack {
                            Text("Check for updates automatically")
                                .font(TanqueDS.Font.body)
                                .foregroundStyle(DashboardDS.muted2)
                            Spacer()
                            Toggle("", isOn: $updater.automaticallyChecksForUpdates)
                                .labelsHidden()
                                .toggleStyle(.dashboardCheckbox)
                        }
                        .padding(.horizontal, TanqueDS.Spacing.md)
                        .padding(.vertical, TanqueDS.Spacing.sm)
                        .background(DashboardDS.surf1)

                        Rectangle().fill(DashboardDS.border).frame(height: 1)

                        HStack {
                            Text("Download and install updates automatically")
                                .font(TanqueDS.Font.body)
                                .foregroundStyle(DashboardDS.muted2)
                            Spacer()
                            Toggle("", isOn: $updater.automaticallyDownloadsUpdates)
                                .labelsHidden()
                                .toggleStyle(.dashboardCheckbox)
                        }
                        .disabled(!updater.automaticallyChecksForUpdates)
                        .opacity(updater.automaticallyChecksForUpdates ? 1 : 0.5)
                        .padding(.horizontal, TanqueDS.Spacing.md)
                        .padding(.vertical, TanqueDS.Spacing.sm)
                        .background(DashboardDS.surf1)

                        Rectangle().fill(DashboardDS.border).frame(height: 1)

                        HStack {
                            Text(updatesLastCheckedText)
                                .font(TanqueDS.Font.bodySmall)
                                .foregroundStyle(DashboardDS.muted)
                            Spacer()
                            Button("Check Now") { updater.checkForUpdates() }
                                .buttonStyle(SettingsButtonStyle())
                                .disabled(!updater.canCheckForUpdates)
                        }
                        .padding(.horizontal, TanqueDS.Spacing.md)
                        .padding(.vertical, TanqueDS.Spacing.sm)
                        .background(DashboardDS.surf1)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: TanqueDS.Layout.panelCornerRadius))
                    .overlay(RoundedRectangle(cornerRadius: TanqueDS.Layout.panelCornerRadius)
                        .strokeBorder(DashboardDS.border, lineWidth: 1))
                }

                // MARK: Diagnostics
                // RequestLogger has always written this file and has always had an
                // openLog() — it just had no caller anywhere, so the log was
                // effectively unreachable. It lives inside the app's sandbox
                // container, which nothing outside the app can browse to, so this
                // button is the only practical way to read it.
                VStack(alignment: .leading, spacing: TanqueDS.Spacing.sm) {
                    Text("DIAGNOSTICS").settingsSectionLabel()
                    VStack(spacing: 0) {
                        HStack {
                            Text("Request log")
                                .font(TanqueDS.Font.body)
                                .foregroundStyle(DashboardDS.muted2)
                            Spacer()
                            clearResult(.requestLog)
                            Button("Open\u{2026}") { RequestLogger.shared.openLog() }
                                .buttonStyle(SettingsButtonStyle())
                                .help("Opens the request log in your default text editor.")
                            Button("Clear\u{2026}") { clearing = .requestLog }
                                .buttonStyle(SettingsButtonStyle())
                                .accessibilityLabel("Clear Request Log")
                        }
                        .padding(.horizontal, TanqueDS.Spacing.md)
                        .padding(.vertical, TanqueDS.Spacing.sm)
                        .background(DashboardDS.surf1)

                        Rectangle().fill(DashboardDS.border).frame(height: 1)

                        HStack {
                            Text("Render history")
                                .font(TanqueDS.Font.body)
                                .foregroundStyle(DashboardDS.muted2)
                            Spacer()
                            clearResult(.renderHistory)
                            Button("Clear\u{2026}") { clearing = .renderHistory }
                                .buttonStyle(SettingsButtonStyle())
                                .accessibilityLabel("Clear Render History")
                                .help("Clears the list in Labs \u{2192} Ledger.")
                        }
                        .padding(.horizontal, TanqueDS.Spacing.md)
                        .padding(.vertical, TanqueDS.Spacing.sm)
                        .background(DashboardDS.surf1)

                        Rectangle().fill(DashboardDS.border).frame(height: 1)

                        Text("The request log has every request sent to Draw Things, with the exact parameters used. Useful when a render doesn't match the settings you chose. Render history is the list in Labs \u{2192} Ledger. Both keep your prompts on this Mac.")
                            .font(TanqueDS.Font.bodySmall)
                            .foregroundStyle(DashboardDS.muted)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, TanqueDS.Spacing.md)
                            .padding(.vertical, TanqueDS.Spacing.sm)
                            .background(DashboardDS.surf1)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: TanqueDS.Layout.panelCornerRadius))
                    .overlay(RoundedRectangle(cornerRadius: TanqueDS.Layout.panelCornerRadius)
                        .strokeBorder(DashboardDS.border, lineWidth: 1))
                    .alert(clearing?.title ?? "", isPresented: Binding(
                        get: { clearing != nil }, set: { if !$0 { clearing = nil } }
                    ), presenting: clearing) { target in
                        Button("Cancel", role: .cancel) {}
                        Button("Clear", role: .destructive) { clear(target) }
                    } message: { target in
                        Text(target.message)
                    }
                }

                // MARK: About
                VStack(alignment: .leading, spacing: TanqueDS.Spacing.sm) {
                    Text("ABOUT").settingsSectionLabel()
                    VStack(spacing: 0) {
                        HStack {
                            Text("Third-party licenses")
                                .font(TanqueDS.Font.body)
                                .foregroundStyle(DashboardDS.muted2)
                            Spacer()
                            Button("View\u{2026}") { showAcknowledgements = true }
                                .buttonStyle(SettingsButtonStyle())
                        }
                        .padding(.horizontal, TanqueDS.Spacing.md)
                        .padding(.vertical, TanqueDS.Spacing.sm)
                        .background(DashboardDS.surf1)

                        Rectangle().fill(DashboardDS.border).frame(height: 1)

                        Text("Tanque Studio is MIT licensed and is an independent app, not made by or affiliated with Draw Things. It is built on Sparkle, gRPC Swift, the DT-gRPC-Swift-Client library and other open-source projects, whose licenses and notices are listed here.")
                            .font(TanqueDS.Font.bodySmall)
                            .foregroundStyle(DashboardDS.muted)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, TanqueDS.Spacing.md)
                            .padding(.vertical, TanqueDS.Spacing.sm)
                            .background(DashboardDS.surf1)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: TanqueDS.Layout.panelCornerRadius))
                    .overlay(RoundedRectangle(cornerRadius: TanqueDS.Layout.panelCornerRadius)
                        .strokeBorder(DashboardDS.border, lineWidth: 1))
                    .sheet(isPresented: $showAcknowledgements) {
                        AcknowledgementsView()
                    }
                }

                // MARK: Appearance
                VStack(alignment: .leading, spacing: TanqueDS.Spacing.sm) {
                    Text("APPEARANCE").settingsSectionLabel()
                    VStack(spacing: 0) {
                        HStack {
                            Text("Screen transitions")
                                .font(TanqueDS.Font.body)
                                .foregroundStyle(DashboardDS.muted2)
                            Spacer()
                            Picker("", selection: $settings.screenTransition) {
                                ForEach(ScreenTransitionStyle.allCases) { style in
                                    Text(style.displayName).tag(style)
                                }
                            }
                            .labelsHidden()
                            .pickerStyle(.menu)
                        }
                        .padding(.horizontal, TanqueDS.Spacing.md)
                        .padding(.vertical, TanqueDS.Spacing.sm)
                        .background(DashboardDS.surf1)

                        Rectangle().fill(DashboardDS.border).frame(height: 1)

                        Text("How screens animate between the Dashboard and its sections. Slide and Push become a fade when Reduce Motion is on.")
                            .font(TanqueDS.Font.bodySmall)
                            .foregroundStyle(DashboardDS.muted)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, TanqueDS.Spacing.md)
                            .padding(.vertical, TanqueDS.Spacing.sm)
                            .background(DashboardDS.surf1)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: TanqueDS.Layout.panelCornerRadius))
                    .overlay(RoundedRectangle(cornerRadius: TanqueDS.Layout.panelCornerRadius)
                        .strokeBorder(DashboardDS.border, lineWidth: 1))
                }
            }
            .padding(TanqueDS.Spacing.xl)
            .frame(width: 480)
        }
        .background(DashboardDS.bg)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .tint(DashboardDS.brass)
        // THE BUG THIS FIXES. This used to be `.preferredColorScheme(.dark)`, left
        // over from when Settings painted itself in the dark palette. The controls
        // SwiftUI draws for itself — text-field placeholders, pickers, steppers —
        // take their colours from the environment's scheme rather than from any
        // `.foregroundStyle` we set, so they followed it and vanished against the
        // paper cards.
        //
        // It also behaved differently in the view's two hosts, which is why it was
        // easy to miss: as a child of the Dashboard's light window it was ignored,
        // but the ⌘, Settings scene is a window root, where it applied. So the
        // screen could look correct in one place and broken in the other.
        //
        // Light is now unconditionally right, because this view no longer adapts —
        // it is paper in both hosts.
        //
        // KNOWN COSMETIC GAP in the ⌘, window only: the scene paints its own
        // container background in the gutters either side of the 480pt column, and
        // it stays system white rather than paper. `ignoresSafeArea` on the
        // background does not reach it. Everything inside the column is correct,
        // and the Dashboard page — the surface people actually use — is unaffected.
        .environment(\.colorScheme, .light)
    }

    // MARK: - Server presets

    private var serverPresetsSection: some View {
        VStack(alignment: .leading, spacing: TanqueDS.Spacing.sm) {
            Text("SERVER PRESETS").settingsSectionLabel()
            VStack(spacing: 0) {
                let activeID = settings.activeDTServerPreset?.id
                ForEach(settings.dtServerPresets) { preset in
                    HStack(spacing: TanqueDS.Spacing.sm) {
                        Image(systemName: preset.id == activeID ? "checkmark.circle.fill" : "circle")
                            .font(.caption)
                            .foregroundStyle(preset.id == activeID ? DashboardDS.green : DashboardDS.muted)
                            .help(preset.id == activeID ? "In use" : "Not in use")
                        VStack(alignment: .leading, spacing: 2) {
                            TextField("Name", text: presetNameBinding(for: preset.id))
                                .textFieldStyle(.plain)
                                .font(TanqueDS.Font.bodyMedium)
                                .foregroundStyle(DashboardDS.text)
                            Text(preset.address)
                                .font(TanqueDS.Font.bodySmall)
                                .foregroundStyle(DashboardDS.muted2)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        if !preset.sharedSecret.isEmpty {
                            Image(systemName: "key.fill")
                                .font(.caption2)
                                .foregroundStyle(DashboardDS.muted)
                                .help("Has a shared secret")
                        }
                        Spacer()
                        Button(preset.id == activeID ? "Reconnect" : "Use") { settings.applyDTServerPreset(preset) }
                            .buttonStyle(SettingsButtonStyle())
                            .font(TanqueDS.Font.body)
                            .help(preset.id == activeID
                                  ? "Reconnect to \(preset.address) and reload its models"
                                  : "Connect to \(preset.address)")
                        Button {
                            settings.dtServerPresets.removeAll { $0.id == preset.id }
                        } label: {
                            Image(systemName: "trash").font(.caption)
                                .foregroundStyle(DashboardDS.muted2)
                        }
                        .buttonStyle(.borderless)
                        .help("Delete this preset")
                    }
                    .padding(.horizontal, TanqueDS.Spacing.md)
                    .padding(.vertical, TanqueDS.Spacing.sm)
                    .background(DashboardDS.surf1)
                    Rectangle().fill(DashboardDS.border).frame(height: 1)
                }

                HStack(spacing: TanqueDS.Spacing.xs) {
                    TextField("Preset name, e.g. DT+ cloud", text: $newPresetName)
                        .textFieldStyle(.plain)
                        .font(TanqueDS.Font.body)
                        .foregroundStyle(DashboardDS.text)
                        .onSubmit(saveCurrentAsPreset)
                    Button(action: saveCurrentAsPreset) {
                        Label("Save as Preset", systemImage: "plus")
                            .font(TanqueDS.Font.body)
                    }
                    .buttonStyle(SettingsButtonStyle())
                    .disabled(newPresetName.trimmingCharacters(in: .whitespaces).isEmpty
                              || settings.dtHost.trimmingCharacters(in: .whitespaces).isEmpty)
                    .help("Save the host, port and shared secret above as a preset. Reusing a name updates that preset.")
                }
                .padding(.horizontal, TanqueDS.Spacing.md)
                .padding(.vertical, TanqueDS.Spacing.sm)
                .background(DashboardDS.surf1)

                Text("Switch servers from the connection status in the top bar. To change a preset, edit the fields above and save under the same name.")
                    .font(TanqueDS.Font.bodySmall)
                    .foregroundStyle(DashboardDS.muted)
                    .padding(.horizontal, TanqueDS.Spacing.md)
                    .padding(.bottom, TanqueDS.Spacing.sm)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(DashboardDS.surf1)
            }
            .clipShape(RoundedRectangle(cornerRadius: TanqueDS.Layout.panelCornerRadius))
            .overlay(RoundedRectangle(cornerRadius: TanqueDS.Layout.panelCornerRadius)
                .strokeBorder(DashboardDS.border, lineWidth: 1))
        }
    }

    /// Binds a preset's name by id, never by index — an index binding crashes when
    /// the list shrinks under it (deleting a preset while its field is focused).
    private func presetNameBinding(for id: UUID) -> Binding<String> {
        Binding(
            get: { settings.dtServerPresets.first { $0.id == id }?.name ?? "" },
            set: { newValue in
                guard let i = settings.dtServerPresets.firstIndex(where: { $0.id == id }) else { return }
                settings.dtServerPresets[i].name = newValue
            }
        )
    }

    // MARK: - LLM presets

    private var llmPresetsSection: some View {
        VStack(alignment: .leading, spacing: TanqueDS.Spacing.sm) {
            Text("LLM PRESETS").settingsSectionLabel()
            VStack(spacing: 0) {
                let activeID = settings.activeLLMPreset?.id
                ForEach(settings.llmPresets) { preset in
                    HStack(spacing: TanqueDS.Spacing.sm) {
                        Image(systemName: preset.id == activeID ? "checkmark.circle.fill" : "circle")
                            .font(.caption)
                            .foregroundStyle(preset.id == activeID ? DashboardDS.green : DashboardDS.muted)
                            .help(preset.id == activeID ? "In use" : "Not in use")
                        VStack(alignment: .leading, spacing: 2) {
                            TextField("Name", text: llmPresetNameBinding(for: preset.id))
                                .textFieldStyle(.plain)
                                .font(TanqueDS.Font.bodyMedium)
                                .foregroundStyle(DashboardDS.text)
                            Text(preset.summary)
                                .font(TanqueDS.Font.bodySmall)
                                .foregroundStyle(DashboardDS.muted2)
                                .lineLimit(1)
                                .truncationMode(.tail)
                            if !preset.modelName.isEmpty {
                                Text(preset.modelName)
                                    .font(TanqueDS.Font.bodySmall)
                                    .foregroundStyle(DashboardDS.muted)
                                    .lineLimit(1)
                                    .truncationMode(.tail)
                            }
                        }
                        if !preset.apiKey.isEmpty {
                            Image(systemName: "key.fill")
                                .font(.caption2)
                                .foregroundStyle(DashboardDS.muted)
                                .help("Has an API key")
                        }
                        Spacer()
                        Button(preset.id == activeID ? "Reload" : "Use") {
                            settings.applyLLMPreset(preset)
                            llmStatus = .idle
                        }
                        .buttonStyle(SettingsButtonStyle())
                        .font(TanqueDS.Font.body)
                        .help(preset.id == activeID
                              ? "Apply this preset again, model included, and reload its models"
                              : "Use \(preset.summary)")
                        Button {
                            settings.llmPresets.removeAll { $0.id == preset.id }
                        } label: {
                            Image(systemName: "trash").font(.caption)
                                .foregroundStyle(DashboardDS.muted2)
                        }
                        .buttonStyle(.borderless)
                        .help("Delete this preset")
                    }
                    .padding(.horizontal, TanqueDS.Spacing.md)
                    .padding(.vertical, TanqueDS.Spacing.sm)
                    .background(DashboardDS.surf1)
                    Rectangle().fill(DashboardDS.border).frame(height: 1)
                }

                HStack(spacing: TanqueDS.Spacing.xs) {
                    TextField("Preset name, e.g. M4 Splash", text: $newLLMPresetName)
                        .textFieldStyle(.plain)
                        .font(TanqueDS.Font.body)
                        .foregroundStyle(DashboardDS.text)
                        .onSubmit(saveCurrentLLMAsPreset)
                    Button(action: saveCurrentLLMAsPreset) {
                        Label("Save as Preset", systemImage: "plus")
                            .font(TanqueDS.Font.body)
                    }
                    .buttonStyle(SettingsButtonStyle())
                    .disabled(newLLMPresetName.trimmingCharacters(in: .whitespaces).isEmpty)
                    .help("Save the provider, URL and key above, plus the model selected in Assist, as a preset. Reusing a name updates that preset.")
                }
                .padding(.horizontal, TanqueDS.Spacing.md)
                .padding(.vertical, TanqueDS.Spacing.sm)
                .background(DashboardDS.surf1)

                Text(settings.llmModelName.isEmpty
                     ? "Switch presets from the MODEL row in Assist and Compose. No model is selected yet, so a preset saved now keeps whatever model is selected when you use it."
                     : "Switch presets from the MODEL row in Assist and Compose. Saving includes the selected model, \(settings.llmModelName).")
                    .font(TanqueDS.Font.bodySmall)
                    .foregroundStyle(DashboardDS.muted)
                    .padding(.horizontal, TanqueDS.Spacing.md)
                    .padding(.bottom, TanqueDS.Spacing.sm)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(DashboardDS.surf1)
            }
            .clipShape(RoundedRectangle(cornerRadius: TanqueDS.Layout.panelCornerRadius))
            .overlay(RoundedRectangle(cornerRadius: TanqueDS.Layout.panelCornerRadius)
                .strokeBorder(DashboardDS.border, lineWidth: 1))
        }
    }

    /// By id, never by index — see `presetNameBinding(for:)`.
    private func llmPresetNameBinding(for id: UUID) -> Binding<String> {
        Binding(
            get: { settings.llmPresets.first { $0.id == id }?.name ?? "" },
            set: { newValue in
                guard let i = settings.llmPresets.firstIndex(where: { $0.id == id }) else { return }
                settings.llmPresets[i].name = newValue
            }
        )
    }

    private func saveCurrentLLMAsPreset() {
        guard settings.saveCurrentLLMSettingsAsPreset(named: newLLMPresetName) != nil else { return }
        newLLMPresetName = ""
    }

    private func saveCurrentAsPreset() {
        guard settings.saveCurrentDTConnectionAsPreset(named: newPresetName) != nil else { return }
        newPresetName = ""
    }

    private func testConnection() {
        connectionStatus = .testing
        let host = settings.dtHost
        let port = settings.dtPort
        let secret = settings.dtSharedSecretOrNil
        connectionTestTask = Task { @MainActor in
            // withTaskCancellationHandler's onCancel fires the instant
            // .cancel() is called, regardless of whether checkConnectionHealth()
            // itself ever checks Task.isCancelled (it doesn't — grpc-swift isn't
            // cancellation-aware mid-call). A prior attempt raced this against a
            // 100ms Task.isCancelled poll inside a nested withTaskGroup, which in
            // testing never actually resolved early — onCancel is the API this
            // problem calls for, not manual polling.
            await withTaskCancellationHandler {
                let client = DrawThingsGRPCClient(host: host, port: port, sharedSecret: secret)
                let health = await client.checkConnectionHealth()
                // The real call may still complete after cancellation (its
                // result just arrives late) — onCancel already set .idle by
                // then, so don't let a late result clobber it.
                guard !Task.isCancelled else { return }
                switch health {
                case .connected:
                    connectionStatus = .success
                    settings.addDTHost(host)
                    NotificationCenter.default.post(name: .tanqueDTConnectionVerified, object: nil)
                case .secretMissing:
                    connectionStatus = .secretRequired
                case .failed:
                    connectionStatus = .failure
                }
            } onCancel: {
                Task { @MainActor in connectionStatus = .idle }
            }
        }
    }

    private func testLLMConnection() {
        llmStatus = .testing
        let baseURL = settings.llmEffectiveBaseURL
        let enteredURL = settings.llmBaseURL
        let provider = settings.llmProvider
        let apiKey = settings.llmAPIKey
        llmTestTask = Task { @MainActor in
            await withTaskCancellationHandler {
                do {
                    let models = try await LLMService.fetchModels(baseURL: baseURL, provider: provider, apiKey: apiKey)
                    guard !Task.isCancelled else { return }
                    llmStatus = .success(models.count)
                    settings.addLLMHost(enteredURL)
                } catch {
                    guard !Task.isCancelled else { return }
                    llmStatus = .failure(error.localizedDescription)
                }
            } onCancel: {
                Task { @MainActor in llmStatus = .idle }
            }
        }
    }

    private func testYuE2Connection() {
        guard let url = YuE2Client.url(from: settings.yue2BaseURL) else {
            yue2Status = .failure("That isn’t an address YuE2 Studio can be reached at.")
            return
        }
        yue2Status = .testing
        let entered = settings.yue2BaseURL
        yue2TestTask = Task { @MainActor in
            do {
                let status = try await YuE2Client(baseURL: url).status()
                guard !Task.isCancelled else { return }
                yue2Status = .success(status.summary, ready: status.models.present)
                settings.addYuE2Host(entered)
            } catch {
                guard !Task.isCancelled else { yue2Status = .idle; return }
                yue2Status = .failure(error.localizedDescription)
            }
            if Task.isCancelled { yue2Status = .idle }
        }
    }

    @ViewBuilder
    private func hostHistoryPopover(
        history: [String],
        onSelect: @escaping (String) -> Void,
        onDelete: @escaping (String) -> Void,
        onClear: @escaping () -> Void
    ) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if history.isEmpty {
                Text("No history")
                    .foregroundStyle(.secondary)
                    .padding()
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(history, id: \.self) { host in
                            HStack {
                                Button(host) { onSelect(host) }
                                    .buttonStyle(.borderless)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                Button { onDelete(host) } label: {
                                    Image(systemName: "minus.circle")
                                        .foregroundStyle(.red)
                                }
                                .buttonStyle(.borderless)
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            Divider()
                        }
                    }
                }
                .frame(maxHeight: 220)
                Divider()
                Button("Clear history", action: onClear)
                    .buttonStyle(.borderless)
                    .foregroundStyle(.secondary)
                    .padding(10)
            }
        }
        .frame(minWidth: 260)
    }

    @ViewBuilder
    private func clearResult(_ target: ClearTarget) -> some View {
        if let result = clearResults[target] {
            Text(result)
                .font(TanqueDS.Font.bodySmall)
                .foregroundStyle(DashboardDS.muted)
        }
    }

    private func clear(_ target: ClearTarget) {
        Task {
            do {
                switch target {
                case .requestLog:
                    try await RequestLogger.shared.clearLog()
                    clearResults[target] = "Cleared"
                case .renderHistory:
                    try await RenderLedger.shared.clear()
                    clearResults[target] = "Cleared"
                }
            } catch {
                clearResults[target] = "Couldn't clear: \(error.localizedDescription)"
            }
        }
    }

    /// Non-blocking folder chooser. `begin` runs without blocking the run loop,
    /// avoiding the hung-app/hidden-modal behavior that `runModal()` can cause.
    private func chooseFolder(_ onPick: @escaping (URL) -> Void) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Select Folder"
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            onPick(url)
        }
    }

    private func browseForFolder() {
        chooseFolder { url in
            let bm = try? url.bookmarkData(options: .withSecurityScope)
            settings.defaultImageFolder = url.path
            settings.defaultImageFolderBookmark = bm
            if let bm { settings.addImageFolderBookmark(bm) }
        }
    }

    private func browseForLLMOperationsFolder() {
        chooseFolder { url in
            settings.llmOperationsFolder = url.path
            settings.llmOperationsFolderBookmark = try? url.bookmarkData(options: .withSecurityScope)
            NotificationCenter.default.post(name: .tanqueLLMOperationsFolderChanged, object: nil)
        }
    }
}
