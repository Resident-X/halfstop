import HalfstopCore
import SwiftUI

/// The saved scenes, the naming of a new one, and the question before one is deleted.
struct ScenesView: View {
    let scenes: ScenesSection
    let controller: LightController
    let focus: FocusState<PanelAction?>.Binding

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(scenes.title).font(.headline)
                Spacer(minLength: 8)
                quiet(scenes.save)
            }
            if let text = scenes.explanation { QuietText(text) }
            if let naming = scenes.naming {
                VStack(alignment: .leading, spacing: 6) { self.naming(naming) }.padding(.bottom, 6)
            }
            ForEach(scenes.scenes) { scene in
                HStack(alignment: .firstTextBaseline) {
                    PanelButton(scene.choose, controller).lineLimit(1)
                    Spacer(minLength: 8)
                    quiet(scene.delete)
                }
                if let deletion = scene.deletion {
                    BodyText(deletion.text)
                    HStack {
                        PanelButton(deletion.cancel, controller)
                            .keyboardShortcut(.defaultAction)
                            .focused(focus, equals: deletion.cancel.action)
                        PanelButton(deletion.remove, controller)
                    }
                    .padding(.bottom, 6)
                }
            }
        }
    }

    private func quiet(_ button: ButtonState) -> some View {
        PanelButton(button, controller)
            .buttonStyle(.borderless)
            .font(.caption)
            .fixedSize()
            .focused(focus, equals: button.action)
    }

    @ViewBuilder private func naming(_ naming: SceneNaming) -> some View {
        TextField(naming.spokenFieldName, text: Binding { naming.name } set: { controller.nameScene($0) },
                  prompt: Text(naming.suggestedName))
            .labelsHidden()
            .textFieldStyle(.roundedBorder)
            .accessibilityLabel(naming.spokenFieldName)
            .focused(focus, equals: naming.save.action)
            .onSubmit { controller.perform(naming.save.action) }
        HStack {
            PanelButton(naming.save, controller)
            PanelButton(naming.cancel, controller)
        }
        ForEach(Array(naming.notes.enumerated()), id: \.offset) { QuietText($1) }
    }
}
