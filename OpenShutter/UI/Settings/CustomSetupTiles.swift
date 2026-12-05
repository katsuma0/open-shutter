import SwiftUI
import CameraCore

/// The custom setups C1 to C3, the first thing on the Shoot tab: a whole shooting setup saved once and brought back
/// later, the way a camera's mode dial keeps C1 to C3. Each slot is a tile; its picker uses it, saves the camera as it
/// is now into it, names it and clears it, all in place.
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
/// with it; Use takes the setup and goes back to the camera, as the Q menu's Use does.
private struct SetupSlotTile: View {
    let model: CameraModel
    let slot: Int

    @Environment(SettingsMenuState.self) private var menu
    /// The name typed but not saved yet; nil shows the saved name.
    @State private var nameDraft: String?
    @FocusState private var isNaming: Bool
    /// Saved, on the save button, for a moment after a save. Kept here rather than in the picker, so it lasts through
    /// the picker's change from an empty slot to a full one.
    @State private var savedBeat: Task<Void, Never>?
    /// Clear asks once: a tap arms it for a few seconds, and only a tap while it is armed clears.
    @State private var armedClear: Task<Void, Never>?
    /// Save here over a full slot asks once the same way, since the setup it replaces may have taken a while to set.
    @State private var armedReplace: Task<Void, Never>?

    /// Room for a name that still leaves "C1 · " and the name readable in a menu row.
    private static let maxNameLength = 30

    private var item: SettingsItem { .setup(slot) }
    private var code: String { "C\(slot + 1)" }

    var body: some View {
        let setup = model.settings.setups[slot]
        let isOpen = menu.isOpen(item)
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
        .accessibilityHint(isOpen ? "Hides use and save." : "Shows use and save.")
        .settingsRevealFocus(item)
        // The picker's steps, for VoiceOver's actions rotor too. Save here and Clear act at once here: choosing one
        // from the rotor is already deliberate.
        .accessibilityActions {
            if setup != nil {
                Button("Use") { use() }
            }
            Button("Save here") { save() }
            if setup != nil {
                Button("Rename") { rename() }
                Button("Clear") { clear() }
            }
        }

        if isOpen {
            SettingsTilePanel(item: item) {
                // One view for either picker, so its beats end when the picker goes, not as an empty slot fills.
                VStack(alignment: .leading, spacing: 12) {
                    if let setup {
                        Text(setup.summary)
                            .font(.footnote)
                            .foregroundStyle(Theme.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                        nameField(saved: setup.name)
                        // In a row, or one under another where the words need the width.
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: 8) {
                                useButton
                                // Save here and Clear keep the width their questions need and Use takes the rest, so
                                // a question never shrinks as it asks, as it would in an equal third of the row.
                                replaceButton.fixedSize(horizontal: true, vertical: false)
                                clearButton.fixedSize(horizontal: true, vertical: false)
                            }
                            VStack(spacing: 8) {
                                useButton
                                replaceButton
                                clearButton
                            }
                        }
                    } else {
                        saveButton
                    }
                }
                .onDisappear(perform: endBeats)
            }
        }
    }

    /// The setup's name, typed in place, with the code in gray until one is typed. It is saved when typing ends,
    /// never per key, since each save writes the settings.
    private func nameField(saved: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            // The field says Name to VoiceOver itself.
            Text("Name")
                .tileLabel()
                .accessibilityHidden(true)
            TextField("Name", text: Binding(get: { nameDraft ?? saved },
                                            set: { nameDraft = String($0.prefix(Self.maxNameLength)) }),
                      prompt: Text(code))
                .font(Theme.Tile.choiceFont)
                .submitLabel(.done)
                .focused($isNaming)
                .onSubmit(commitName)
                .padding(.horizontal, 14)
                .frame(minHeight: 40)
                .background(Theme.Tile.trackFill, in: Capsule())
                .onChange(of: isNaming) { _, naming in
                    if !naming { commitName() }
                }
                // Closing the picker or Settings with the keyboard still up keeps what was typed.
                .onDisappear(perform: commitName)
        }
    }

    private var useButton: some View {
        SettingsPanelButton("Use", role: .prominent, action: use)
    }

    /// Alone in an empty slot's picker, where saving loses nothing, so it saves on the first tap.
    private var saveButton: some View {
        SettingsPanelButton(savedBeat == nil ? "Save here" : "Saved", role: .prominent, action: save)
    }

    /// Save here beside Use in a full slot's picker. White until it is armed, then the question in red, measured for
    /// the question as Clear is.
    private var replaceButton: some View {
        let armed = armedReplace != nil
        let title = armed ? "Replace \(code)?" : savedBeat == nil ? "Save here" : "Saved"
        return SettingsPanelButton(title, role: armed ? .destructive : .standard, reserving: "Replace \(code)?",
                                   action: tapReplace)
            .accessibilityHint(armed ? "" : "Asks before it replaces.")
    }

    /// White until it is armed, then the question in red. Measured for the question, so the row never drops to a
    /// column as it asks.
    private var clearButton: some View {
        let armed = armedClear != nil
        return SettingsPanelButton(armed ? "Clear \(code)?" : "Clear", role: armed ? .destructive : .standard,
                                   reserving: "Clear \(code)?", action: tapClear)
            .accessibilityHint(armed ? "" : "Asks before it clears.")
    }

    /// Takes the setup and goes back to the camera, whose toast names it or says why it has to wait.
    private func use() {
        // A name typed without Done goes in first, so the toast names the setup by it.
        commitName()
        model.recallSetup(slot: slot)
        model.isSettingsPresented = false
    }

    /// Saves the camera as it is now into the slot, which keeps its name, and says Saved on the button for a moment.
    private func save() {
        disarmClear()
        disarmReplace()
        SetupActions.save(model: model, slot: slot)
        savedBeat?.cancel()
        savedBeat = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(1500))
            guard !Task.isCancelled else { return }
            savedBeat = nil
        }
    }

    /// The picker's Clear: the first tap turns it into "Clear C1?" for three seconds, and only a tap then clears, so
    /// a named setup never goes on one stray tap.
    private func tapClear() {
        guard armedClear == nil else {
            clear()
            return
        }
        disarmReplace()
        Haptics.tick()
        armedClear = Task { @MainActor in
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled else { return }
            armedClear = nil
        }
        // VoiceOver stays on the button, which doesn't read out its new words by itself.
        AccessibilityNotification.Announcement("Clear \(code)?").post()
    }

    /// The full slot's Save here: the first tap turns it into "Replace C1?" for three seconds, and only a tap then
    /// saves over the setup.
    private func tapReplace() {
        guard armedReplace == nil else {
            save()
            return
        }
        // A tap during Saved asks again rather than saving twice.
        savedBeat?.cancel()
        savedBeat = nil
        disarmClear()
        Haptics.tick()
        armedReplace = Task { @MainActor in
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled else { return }
            armedReplace = nil
        }
        AccessibilityNotification.Announcement("Replace \(code)?").post()
    }

    private func clear() {
        endBeats()
        SetupActions.clear(model: model, slot: slot)
    }

    /// VoiceOver's action for naming the setup: the picker opens if it is shut, and the name field takes the keyboard
    /// once it is there.
    private func rename() {
        if !menu.isOpen(item) { menu.toggle(item) }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(350))
            isNaming = true
        }
    }

    /// The typed name, saved on Done, on Use, when the field lets go and when it goes. Spaces at either end are
    /// dropped, and an empty name leaves the slot called by its code.
    private func commitName() {
        guard let typed = nameDraft else { return }
        nameDraft = nil
        model.renameSetup(slot: slot, to: typed)
    }

    private func disarmClear() {
        armedClear?.cancel()
        armedClear = nil
    }

    private func disarmReplace() {
        armedReplace?.cancel()
        armedReplace = nil
    }

    /// The picker has gone, and its beats with it, so it opens next time on Save here and Clear.
    private func endBeats() {
        savedBeat?.cancel()
        savedBeat = nil
        disarmClear()
        disarmReplace()
    }
}

/// What a slot's picker does, in one place so its buttons and VoiceOver's actions behave the same. Each one eases the
/// picker between an empty slot and a full one while the tile's name rolls.
@MainActor
private enum SetupActions {
    /// A slot saved over keeps its name, so saving over Milky Way updates Milky Way. A new one goes by its code until
    /// it is given a name.
    static func save(model: CameraModel, slot: Int) {
        withAnimation(Theme.Motion.grow) { model.saveSetup(slot: slot) }
        Haptics.tap()
    }

    static func clear(model: CameraModel, slot: Int) {
        withAnimation(Theme.Motion.grow) { model.clearSetup(slot: slot) }
        Haptics.tap()
    }
}
