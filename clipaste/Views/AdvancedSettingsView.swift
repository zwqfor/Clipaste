import AppKit
import SwiftUI

struct AdvancedSettingsView: View {
    @EnvironmentObject private var viewModel: SettingsViewModel
    @AppStorage("appAccentColor") private var appAccentColor: AppAccentColor = .defaultValue
    @AppStorage("enable_smart_groups") private var isSmartGroupsEnabled: Bool = true

    var body: some View {
        Form {
            coreInteractionSection
            interfaceSection
            migrationSection
        }
        .settingsPageChrome()
    }
}

// MARK: - Section 1: Interaction & Behavior

private extension AdvancedSettingsView {
    var coreInteractionSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 6) {
                Toggle(isOn: $viewModel.autoPasteToActiveApp) {
                    Text("Auto-Paste to Active App on Single Click")
                }
                if viewModel.autoPasteToActiveApp {
                    Button("Open Accessibility Settings…", action: viewModel.openAccessibilitySettings)
                        .buttonStyle(.plain)
                        .tint(appAccentColor.color)
                        .font(.subheadline)
                        .foregroundStyle(appAccentColor.color)
                        .padding(.leading, 2)
                }
            }

            Toggle(isOn: $viewModel.moveToTopAfterPaste) {
                Text("Move Item to Top After Pasting")
            }

            Toggle(isOn: $viewModel.clearSearchOnPanelActivation) {
                Text("Clear Search When Opening Clipboard History")
            }

            Toggle(isOn: $viewModel.requireCmdToDelete) {
                Text("Require Cmd+Backspace to Delete")
            }

            Picker("Default Text Format", selection: $viewModel.pasteTextFormat) {
                ForEach(PasteTextFormat.allCases) { format in
                    Text(format.localizedTitle).tag(format)
                }
            }
        } header: {
            SettingsSectionHeader(title: "Interaction & Behavior")
        }
    }
}

// MARK: - Section 2: Interface

private extension AdvancedSettingsView {
    var interfaceSection: some View {
        Section {
            Toggle(isOn: $isSmartGroupsEnabled) {
                Text("Show Smart Groups")
            }
        } header: {
            SettingsSectionHeader(title: "Interface")
        } footer: {
            SettingsSectionFooter {
                Text("Display preset category tabs like Text, Links, and Images in the navigation bar.")
            }
        }
    }
}

// MARK: - Section 3: Migration Assistant

private extension AdvancedSettingsView {
    var migrationSection: some View {
        Section {
            MigrationView()
        } header: {
            SettingsSectionHeader(title: "Migration Assistant")
        }
    }
}

#Preview {
    AdvancedSettingsView()
        .environmentObject(SettingsViewModel())
}
