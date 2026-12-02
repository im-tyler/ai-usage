import AppKit
import SwiftUI

// MARK: - Menu bar label

struct MenuBarLabel: View {
    @ObservedObject var store: UsageStore

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: iconName)
            if let percent = store.snapshot?.sessionPercent {
                Text("\(Int(percent.rounded()))%")
                    .monospacedDigit()
            } else {
                Text("Z.ai")
            }
        }
        .help(helpText)
        .accessibilityLabel("Z.ai coding plan usage")
    }

    private var iconName: String {
        if store.errorMessage != nil && store.snapshot == nil {
            return "exclamationmark.triangle"
        }
        return "gauge.medium"
    }

    private var helpText: String {
        guard store.hasKey else { return "Z.ai usage - add your API key" }
        if let percent = store.snapshot?.sessionPercent {
            return "Z.ai coding plan - 5-hour window at \(Int(percent.rounded()))%"
        }
        return "Z.ai coding plan usage"
    }
}

// MARK: - Popover

struct MenuContent: View {
    @ObservedObject var store: UsageStore
    @State private var showingSettings = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            Divider()
            if !store.hasKey {
                SetupView(store: store)
            } else if showingSettings {
                SettingsView(store: store) {
                    showingSettings = false
                }
            } else {
                usageContent
            }
            Divider()
            footer
        }
        .padding(14)
        .frame(width: 344)
        .onAppear {
            Task { await store.refreshIfStale() }
        }
    }

    private var header: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Z.ai Coding Plan")
                    .font(.system(size: 13, weight: .semibold))
                Text(subtitle)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button {
                Task { await store.refresh() }
            } label: {
                Image(systemName: "arrow.clockwise")
            }
            .buttonStyle(.borderless)
            .help("Refresh now")
            .disabled(store.isLoading || !store.hasKey)

            Button {
                showingSettings.toggle()
            } label: {
                Image(systemName: "gearshape")
            }
            .buttonStyle(.borderless)
            .help("Settings")
            .disabled(!store.hasKey)
        }
    }

    private var subtitle: String {
        if let plan = store.snapshot?.planLabel {
            return "\(plan) plan"
        }
        return store.hasKey ? "Coding plan usage" : "Not connected"
    }

    @ViewBuilder
    private var usageContent: some View {
        if let snapshot = store.snapshot {
            VStack(alignment: .leading, spacing: 11) {
                ForEach(snapshot.windows) { window in
                    QuotaRow(window: window)
                }
                if let error = store.errorMessage {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .font(.system(size: 10))
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        } else if store.isLoading {
            HStack(spacing: 8) {
                ProgressView()
                    .controlSize(.small)
                Text("Checking usage...")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .center)
            .padding(.vertical, 14)
        } else if let error = store.errorMessage {
            VStack(alignment: .leading, spacing: 8) {
                Label("Couldn't load usage", systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 12, weight: .medium))
                Text(error)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Try again") {
                    Task { await store.refresh() }
                }
                .font(.system(size: 11))
            }
            .padding(.vertical, 2)
        } else {
            Text("No data yet.")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
        }
    }

    private var footer: some View {
        HStack(spacing: 10) {
            if let lastUpdated = store.lastUpdated, store.hasKey {
                (Text("Updated ") + Text(lastUpdated, style: .relative))
                    .font(.system(size: 9.5))
                    .foregroundStyle(.tertiary)
            } else if store.hasKey {
                Text("Not checked yet")
                    .font(.system(size: 9.5))
                    .foregroundStyle(.tertiary)
            }
            Spacer()
            Button {
                if let url = URL(string: "https://z.ai/manage-apikey/coding-plan/personal/usage") {
                    NSWorkspace.shared.open(url)
                }
            } label: {
                Image(systemName: "safari")
            }
            .buttonStyle(.borderless)
            .help("Open the Z.ai usage page")

            Button {
                NSApplication.shared.terminate(nil)
            } label: {
                Image(systemName: "power")
            }
            .buttonStyle(.borderless)
            .help("Quit Z.ai Usage")
        }
    }
}

// MARK: - Quota row

struct QuotaRow: View {
    let window: UsageWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(window.title)
                    .font(.system(size: 11.5, weight: .medium))
                Spacer()
                Text("\(Int(window.percent.rounded()))%")
                    .font(.system(size: 11.5, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(tint)
            }

            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.primary.opacity(0.08))
                    Capsule()
                        .fill(tint.gradient)
                        .frame(width: max(4, geometry.size.width * window.percent / 100))
                }
            }
            .frame(height: 7)

            HStack(alignment: .firstTextBaseline) {
                Text(window.detail)
                    .font(.system(size: 9.5))
                    .foregroundStyle(.secondary)
                Spacer()
                if let reset = window.resetLabel {
                    Text(reset)
                        .font(.system(size: 9.5))
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private var tint: Color {
        switch window.percent {
        case ..<60: return .green
        case ..<85: return .orange
        default: return .red
        }
    }
}

// MARK: - Setup

struct SetupView: View {
    @ObservedObject var store: UsageStore
    @State private var key = ""
    @State private var error: String?
    @State private var isSaving = false
    @FocusState private var isFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text("Connect your coding plan")
                .font(.system(size: 12.5, weight: .semibold))
            Text("Paste your Z.ai API key. This reads the same quota the usage page shows.")
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            SecureField("API key", text: $key)
                .textFieldStyle(.roundedBorder)
                .focused($isFocused)
                .onSubmit(save)

            if let error {
                Text(error)
                    .font(.system(size: 10))
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack {
                Link("Get an API key", destination: URL(string: "https://z.ai/manage-apikey/apikey-list")!)
                    .font(.system(size: 10))
                Spacer()
                Button(isSaving ? "Checking..." : "Save & check", action: save)
                    .keyboardShortcut(.defaultAction)
                    .disabled(isSaving || key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }

            Text("Stored locally in Application Support, readable only by you.")
                .font(.system(size: 9))
                .foregroundStyle(.tertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .onAppear { isFocused = true }
    }

    private func save() {
        guard !isSaving else { return }
        isSaving = true
        error = nil
        Task {
            let failure = await store.saveKey(key)
            isSaving = false
            if let failure {
                error = failure
            } else {
                key = ""
            }
        }
    }
}

// MARK: - Settings

struct SettingsView: View {
    @ObservedObject var store: UsageStore
    let onClose: () -> Void

    @State private var key = ""
    @State private var error: String?
    @State private var isSaving = false
    @State private var loginError: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack {
                Text("Settings")
                    .font(.system(size: 12.5, weight: .semibold))
                Spacer()
                Button("Done", action: onClose)
                    .keyboardShortcut(.cancelAction)
            }

            VStack(alignment: .leading, spacing: 5) {
                Text(store.hasKey ? "Replace API key" : "API key")
                    .font(.system(size: 10.5, weight: .medium))
                SecureField("Paste a new key", text: $key)
                    .textFieldStyle(.roundedBorder)
                HStack(alignment: .top) {
                    if let error {
                        Text(error)
                            .font(.system(size: 10))
                            .foregroundStyle(.red)
                            .lineLimit(3)
                    }
                    Spacer()
                    Button(isSaving ? "Checking..." : "Save") {
                        save()
                    }
                    .disabled(isSaving || key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }

            Divider()

            HStack {
                Text("Refresh every")
                    .font(.system(size: 11))
                Spacer()
                Picker("", selection: Binding(
                    get: { store.refreshMinutes },
                    set: { store.setRefreshMinutes($0) }
                )) {
                    ForEach([1, 5, 10, 15, 30, 60], id: \.self) { minutes in
                        Text("\(minutes) min").tag(minutes)
                    }
                }
                .labelsHidden()
                .frame(width: 92)
            }

            Toggle("Launch at login", isOn: Binding(
                get: { store.launchAtLogin },
                set: { enabled in
                    loginError = store.setLaunchAtLogin(enabled)
                }
            ))
            .font(.system(size: 11))

            if let loginError {
                Text(loginError)
                    .font(.system(size: 10))
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack {
                Spacer()
                Button("Remove API key", role: .destructive) {
                    store.removeKey()
                    onClose()
                }
                .font(.system(size: 10))
            }
        }
    }

    private func save() {
        guard !isSaving else { return }
        isSaving = true
        error = nil
        Task {
            let failure = await store.saveKey(key)
            isSaving = false
            if let failure {
                error = failure
            } else {
                key = ""
                onClose()
            }
        }
    }
}
