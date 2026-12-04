import SwiftUI
import CameraCore

/// The custom setups C1 to C3, the first thing on the Shoot tab: a whole shooting setup saved once and brought back
/// later, the way a camera's mode dial keeps C1 to C3. Each slot is a tile; its picker recalls it, saves the camera
/// as it is now into it, renames it or clears it.
struct CustomSetupTiles: View {
    let model: CameraModel

    var body: some View {
        SettingsTileSection(.setups, columns: CameraSetups.count) {
            ForEach(0..<CameraSetups.count, id: \.self) { slot in
                SetupSlotTile(model: model, slot: slot)
            }
        }
    }
}

/// One slot: its code over the setup's name, or Empty. A tap opens its picker with what it holds and what to do
/// with it; Recall takes the setup and goes back to the camera.
private struct SetupSlotTile: View {
    let model: CameraModel
    let slot: Int

    @Environment(SettingsMenuState.self) private var menu
    @State private var naming = SetupNaming()

    /// Room for a name that still leaves "C1 · " and the name readable in a menu row.
    private static let maxNameLength = 30

    var body: some View {
        let setup = model.settings.setups[slot]
        let item = SettingsItem.setup(slot)
        let isOpen = menu.isOpen(item)
        let code = "C\(slot + 1)"
        let name = setup.map { $0.name.isEmpty ? "Saved" : $0.name } ?? "Empty"

        Button {
            menu.toggle(item)
        } label: {
            SettingsTileFace(item: item, label: code, value: name, tone: setup == nil ? .off : .plain, isActive: isOpen)
        }
        .buttonStyle(TilePressStyle())
        .id(item)
        .accessibilityLabel(code)
        .accessibilityValue(setup.map { "\(name). \($0.summary)" } ?? "Empty")
        .accessibilityHint(isOpen ? "Hides recall and save." : "Shows recall and save.")
        .settingsRevealFocus(item)
        // The picker's buttons, for VoiceOver's actions rotor too.
        .accessibilityActions {
            if setup != nil {
                Button("Recall") { recall() }
            }
            Button("Save current setup here") {
                SetupActions.save(model: model, slot: slot, keeping: setup?.name, naming: naming)
            }
            if let setup {
                Button("Rename") { naming.begin(name: setup.name, justSaved: false) }
                Button("Clear") { SetupActions.clear(model: model, slot: slot) }
            }
        }
        .alert("Name for \(code)", isPresented: Bindable(naming).isPresented) {
            TextField("Name", text: Binding(get: { naming.draft },
                                            set: { naming.draft = String($0.prefix(Self.maxNameLength)) }))
            Button("Save") {
                model.renameSetup(slot: slot, to: naming.draft.trimmingCharacters(in: .whitespacesAndNewlines))
            }
            Button(naming.justSaved ? "Not now" : "Cancel", role: .cancel) {}
        } message: {
            Text(naming.justSaved
                 ? "Saved to \(code). Name it, or leave it as \(code)."
                 : "Leave it empty to call it \(code).")
        }

        if isOpen {
            SettingsTilePanel(item: item) {
                Text(setup?.summary ?? "Empty. Save the camera as it is now to bring it back later.")
                    .font(.footnote)
                    .foregroundStyle(Theme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                if let setup {
                    // Two by two, or one under another where the words need the width.
                    ViewThatFits(in: .horizontal) {
                        VStack(spacing: 8) {
                            HStack(spacing: 8) {
                                recallButton
                                saveButton(keeping: setup.name)
                            }
                            HStack(spacing: 8) {
                                renameButton(setup)
                                clearButton
                            }
                        }
                        VStack(spacing: 8) {
                            recallButton
                            saveButton(keeping: setup.name)
                            renameButton(setup)
                            clearButton
                        }
                    }
                } else {
                    SettingsPanelButton("Save here", role: .prominent) {
                        SetupActions.save(model: model, slot: slot, keeping: nil, naming: naming)
                    }
                }
            }
        }
    }

    private var recallButton: some View {
        SettingsPanelButton("Recall", role: .prominent) { recall() }
    }

    private func saveButton(keeping name: String) -> some View {
        SettingsPanelButton("Save here") {
            SetupActions.save(model: model, slot: slot, keeping: name, naming: naming)
        }
    }

    private func renameButton(_ setup: CameraSetup) -> some View {
        SettingsPanelButton("Rename") { naming.begin(name: setup.name, justSaved: false) }
    }

    private var clearButton: some View {
        SettingsPanelButton("Clear", role: .destructive) { SetupActions.clear(model: model, slot: slot) }
    }

    private func recall() {
        model.recallSetup(slot: slot)
        // Back to the camera either way: its toast names the setup, or says why it has to wait.
        model.isSettingsPresented = false
    }
}

/// What a slot's picker does, in one place so its buttons and VoiceOver's actions behave the same.
@MainActor
private enum SetupActions {
    /// A slot that has a name keeps it, so saving over Milky Way updates Milky Way. A slot that was empty asks for
    /// one, as a fresh setup has none.
    static func save(model: CameraModel, slot: Int, keeping name: String?, naming: SetupNaming) {
        model.saveSetup(slot: slot, name: name)
        Haptics.tap()
        if name == nil {
            naming.begin(name: "", justSaved: true)
        }
    }

    static func clear(model: CameraModel, slot: Int) {
        model.clearSetup(slot: slot)
        Haptics.tap()
    }
}

/// The name being typed for one slot. A reference, so the slot's picker and its actions open the same alert.
@MainActor
@Observable
private final class SetupNaming {
    var isPresented = false
    var draft = ""
    /// The slot was empty and has just been saved, so the alert says so and its dismissal keeps the setup.
    var justSaved = false

    func begin(name: String, justSaved: Bool) {
        draft = name
        self.justSaved = justSaved
        isPresented = true
    }
}
