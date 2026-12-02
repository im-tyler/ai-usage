import AppKit
import SwiftUI

// MARK: - Menu bar label

struct MenuBarLabel: View {
    @ObservedObject var store: ProviderStore

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: iconName)
            if let worst = store.worst {
                Text("\(worst.provider.id.shortCode) \(Int(worst.window.percent.rounded()))%")
                    .monospacedDigit()
            } else if store.isLoadingAny {
                Text("...")
            } else {
                Text("AI")
            }
        }
        .help(helpText)
        .accessibilityLabel("AI provider usage")
    }

    private var iconName: String {
        if store.worst == nil,
           store.states.contains(where: { $0.isEnabled && $0.error != nil }) {
            return "exclamationmark.triangle"
        }
        return "gauge.medium"
    }

    private var helpText: String {
        let summaries = store.visibleStates.compactMap { state -> String? in
            guard let snapshot = state.snapshot, !snapshot.windows.isEmpty else { return nil }
            return "\(state.id.displayName): \(Int(snapshot.maxPercent.rounded()))%"
        }
        return summaries.isEmpty ? "AI usage" : summaries.joined(separator: " | ")
    }
}

// MARK: - Popover

struct MenuContent: View {
    @ObservedObject var store: ProviderStore
    @State private var showingSettings = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            Divider()

            if showingSettings {
                SettingsView(store: store) {
                    showingSettings = false
                }
            } else if store.visibleStates.isEmpty {
                OnboardingView(store: store) {
                    showingSettings = true
                }
            } else {
                providerList
            }

            Divider()
            footer
        }
        .padding(14)
        .frame(width: 364)
        .onAppear {
            Task { await store.refreshIfStale() }
        }
    }

    private var header: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 2) {
                Text("AI Usage")
                    .font(.system(size: 13, weight: .semibold))
                Text(subtitle)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
            }
            Spacer()

            Button {
                showingSettings.toggle()
            } label: {
                Image(systemName: "gearshape")
            }
            .buttonStyle(.borderless)
            .help("Settings")

            Button {
                Task { await store.refresh() }
            } label: {
                Image(systemName: "arrow.clockwise")
            }
            .buttonStyle(.borderless)
            .help("Refresh all providers")
            .disabled(store.isLoadingAny || store.states.allSatisfy { !$0.isEnabled })
        }
    }

    private var subtitle: String {
        if showingSettings { return "Settings" }
        let count = store.enabledProviderCount
        if count == 0 { return "No providers connected" }
        return "\(count) provider\(count == 1 ? "" : "s") · every \(store.refreshMinutes) min"
    }

    private var providerList: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 11) {
                ForEach(store.visibleStates) { state in
                    ProviderCard(state: state)
                    if state.id != store.visibleStates.last?.id {
                        Divider()
                    }
                }
            }
            .padding(.vertical, 1)
        }
        .frame(height: listHeight)
    }

    private var listHeight: CGFloat {
        let height = store.visibleStates.reduce(CGFloat(0)) { total, state in
            let windowCount = max(1, state.snapshot?.windows.count ?? 1)
            let windowsHeight = CGFloat(windowCount) * 30
            let errorHeight: CGFloat = state.error == nil ? 0 : 24
            let cardHeight: CGFloat = 26 + 11
            return total + cardHeight + windowsHeight + errorHeight
        }
        return min(max(height, 84), 540)
    }

    private var footer: some View {
        HStack(spacing: 10) {
            if let lastUpdated = store.lastUpdated {
                (Text("Updated ") + Text(lastUpdated, style: .relative))
                    .font(.system(size: 9.5))
                    .foregroundStyle(.tertiary)
            } else {
                Text("Not checked yet")
                    .font(.system(size: 9.5))
                    .foregroundStyle(.tertiary)
            }
            Spacer()
            Button {
                NSApplication.shared.terminate(nil)
            } label: {
                Image(systemName: "power")
            }
            .buttonStyle(.borderless)
            .help("Quit AI Usage")
        }
    }
}

// MARK: - Provider card

struct ProviderCard: View {
    let state: ProviderState

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                Image(systemName: state.id.symbol)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .frame(width: 14)
                Text(state.id.displayName)
                    .font(.system(size: 11.5, weight: .semibold))
                if let plan = state.snapshot?.plan {
                    PlanBadge(text: plan)
                }
                Spacer()
                if state.isLoading {
                    ProgressView()
                        .controlSize(.mini)
                }
            }

            if let snapshot = state.snapshot {
                ForEach(snapshot.windows) { window in
                    QuotaRow(window: window)
                }
            } else if state.isLoading {
                Text("Checking...")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }

            if let error = state.error {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 9.5))
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

struct PlanBadge: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 8.5, weight: .medium))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 5)
            .padding(.vertical, 1.5)
            .background(Color.primary.opacity(0.06))
            .clipShape(Capsule())
    }
}

// MARK: - Quota row

struct QuotaRow: View {
    let window: UsageWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(window.title)
                    .font(.system(size: 10.5, weight: .medium))
                Spacer()
                Text("\(Int(window.percent.rounded()))%")
                    .font(.system(size: 10.5, weight: .semibold))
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
            .frame(height: 6)

            HStack(alignment: .firstTextBaseline) {
                Text(window.detail)
                    .font(.system(size: 9))
                    .foregroundStyle(.secondary)
                Spacer()
                if let reset = window.resetLabel {
                    Text(reset)
                        .font(.system(size: 9))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .opacity(window.disabled ? 0.45 : 1)
    }

    private var tint: Color {
        if window.disabled { return .gray }
        switch window.percent {
        case ..<60: return .green
        case ..<85: return .orange
        default: return .red
        }
    }
}

// MARK: - Onboarding

struct OnboardingView: View {
    @ObservedObject var store: ProviderStore
    let onOpenSettings: () -> Void
    @State private var key = ""
    @State private var error: String?
    @State private var isSaving = false
    @FocusState private var isFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Connect a provider")
                    .font(.system(size: 12.5, weight: .semibold))
                Spacer()
                Button("Manage", action: onOpenSettings)
                    .font(.system(size: 9.5))
            }
            Text("Claude Code, Codex, Antigravity and Grok Build are detected automatically from their CLI logins.")
                .font(.system(size: 10.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            VStack(alignment: .leading, spacing: 5) {
                ForEach(ProviderID.allCases.filter { $0 != .zai }) { id in
                    HStack(spacing: 6) {
                        Image(systemName: id.symbol)
                            .font(.system(size: 9.5))
                            .foregroundStyle(.secondary)
                            .frame(width: 14)
                        Text(id.displayName)
                            .font(.system(size: 10))
                        Spacer()
                        Text(store.state(for: id)?.isAvailable == true ? "Detected" : id.signInHint)
                            .font(.system(size: 8.5))
                            .foregroundStyle(store.state(for: id)?.isAvailable == true ? .green : .secondary)
                            .lineLimit(1)
                    }
                }
            }

            Divider()

            Text("Z.ai API key")
                .font(.system(size: 10.5, weight: .medium))
            SecureField("Paste your Z.ai API key", text: $key)
                .textFieldStyle(.roundedBorder)
                .focused($isFocused)
                .onSubmit(save)

            if let error {
                Text(error)
                    .font(.system(size: 9.5))
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack {
                Link("Get an API key", destination: URL(string: "https://z.ai/manage-apikey/apikey-list")!)
                    .font(.system(size: 9.5))
                Spacer()
                Button(isSaving ? "Checking..." : "Save & check", action: save)
                    .keyboardShortcut(.defaultAction)
                    .disabled(isSaving || key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }

            Text("Keys are stored locally in Application Support, readable only by you.")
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
            let failure = await store.saveZaiKey(key)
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
    @ObservedObject var store: ProviderStore
    let onClose: () -> Void

    @State private var key = ""
    @State private var keyError: String?
    @State private var keySaved = false
    @State private var isSavingKey = false
    @State private var loginError: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 11) {
                HStack {
                    Text("Settings")
                        .font(.system(size: 12.5, weight: .semibold))
                    Spacer()
                    Button("Done", action: onClose)
                        .keyboardShortcut(.cancelAction)
                }

                Text("Providers")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(.secondary)

                ForEach(ProviderID.allCases) { id in
                    providerRow(id)
                }

                Divider()

                Text(store.hasZaiKey ? "Replace Z.ai API key" : "Z.ai API key")
                    .font(.system(size: 10.5, weight: .medium))
                SecureField(store.hasZaiKey ? "Paste a new key" : "Paste your Z.ai API key", text: $key)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(saveKey)

                if let keyError {
                    Text(keyError)
                        .font(.system(size: 9.5))
                        .foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                } else if keySaved {
                    Text("Key verified.")
                        .font(.system(size: 9.5))
                        .foregroundStyle(.green)
                }

                HStack {
                    if store.hasZaiKey {
                        Button("Remove key") {
                            store.removeZaiKey()
                            key = ""
                            keyError = nil
                            keySaved = false
                        }
                        .font(.system(size: 9.5))
                    }
                    Spacer()
                    Button(isSavingKey ? "Checking..." : "Save & check") {
                        saveKey()
                    }
                    .disabled(isSavingKey || key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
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
                        .font(.system(size: 9.5))
                        .foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.vertical, 1)
        }
        .frame(maxHeight: 510)
    }

    private func providerRow(_ id: ProviderID) -> some View {
        let state = store.state(for: id)
        return HStack(spacing: 6) {
            Image(systemName: id.symbol)
                .font(.system(size: 9.5))
                .foregroundStyle(.secondary)
                .frame(width: 14)
            VStack(alignment: .leading, spacing: 1) {
                Text(id.displayName)
                    .font(.system(size: 10.5))
                Text(statusText(for: id, state: state))
                    .font(.system(size: 8.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
            Toggle("", isOn: Binding(
                get: { state?.isEnabled ?? false },
                set: { store.setProviderEnabled(id, $0) }
            ))
            .labelsHidden()
            .toggleStyle(.switch)
            .controlSize(.mini)
        }
    }

    private func statusText(for id: ProviderID, state: ProviderState?) -> String {
        if id == .zai {
            return store.hasZaiKey ? "API key saved" : "Needs an API key"
        }
        if state?.isAvailable == true {
            if let plan = state?.snapshot?.plan { return "Detected · \(plan)" }
            return "Detected"
        }
        return "Not detected · \(id.signInHint)"
    }

    private func saveKey() {
        guard !isSavingKey else { return }
        isSavingKey = true
        keyError = nil
        keySaved = false
        Task {
            let failure = await store.saveZaiKey(key)
            isSavingKey = false
            if let failure {
                keyError = failure
            } else {
                key = ""
                keySaved = true
            }
        }
    }
}
