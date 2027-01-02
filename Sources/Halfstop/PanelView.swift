import HalfstopCore
import SwiftUI

/// Draws the panel. What it shows and says comes from the library.
struct PanelView: View {
    let model: PanelModel
    var tallest = PanelView.tallest(leaving: 80)
    @State private var contentHeight: CGFloat = 0
    /// The button that has the keyboard, where a question has put it. For the field of a name it is the one that saves it.
    @FocusState private var focus: PanelAction?

    private var panel: PanelState { model.panel }
    private var controller: LightController { model.controller }

    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { scroll in
                ScrollView {
                    content
                        .padding(14)
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
                }
                .scrollBounceBehavior(.basedOnSize)
                .frame(height: min(contentHeight, tallest))
                .onChange(of: lightsWhileAdding) {
                    guard let now = $1, now > $0 ?? -1 else { return }
                    scroll.scrollTo(Self.search, anchor: .top)
                }
            }
            Divider()
            HStack {
                PanelButton(panel.addButton, controller).focused($focus, equals: panel.addButton.action)
                Spacer()
                PanelButton(panel.quitButton, controller).keyboardShortcut("q")
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
        }
        .frame(width: 300)
        .onChange(of: Asking(panel)) {
            guard let next = $1.focus(after: $0) else { return }
            // Once it is drawn. Set at once, the field would not get the keyboard after a name was typed and dropped.
            DispatchQueue.main.async { focus = next }
        }
    }

    private static let search = "search"

    /// How many lights there are, from the moment the user begins to add some. When that begins, or the number rises, the
    /// search is brought into view. A search that Bluetooth interrupts has not ended, so its return does not scroll.
    private var lightsWhileAdding: Int? {
        panel.search != nil || !panel.addButton.isEnabled ? panel.lights.count : nil
    }

    /// Many lights scroll instead of running off the screen.
    static func tallest(leaving rest: CGFloat) -> CGFloat { max(200, (NSScreen.main?.visibleFrame.height ?? 800) - rest) }

    private var content: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let note = panel.simulationNote { QuietText(note) }
            ForEach(Array(panel.notices.enumerated()), id: \.offset) { _, notice in
                VStack(alignment: .leading, spacing: 8) {
                    BodyText(notice.text)
                    if let button = notice.button { PanelButton(button, controller) }
                }
            }
            if let welcome = panel.welcome { BodyText(welcome) }
            if let all = panel.all {
                LightView(row: all, controller: controller, focus: $focus)
                Divider()
            }
            ForEach(panel.lights) { LightView(row: $0, controller: controller, focus: $focus) }
            if let confirming = panel.confirming { QuietText(confirming) }
            if let measure = panel.measure { PanelButton(measure, controller) }
            if let scenes = panel.scenes {
                Divider()
                ScenesView(scenes: scenes, controller: controller, focus: $focus)
            }
            if let search = panel.search {
                if !panel.lights.isEmpty { Divider() }
                SearchView(search: search, controller: controller).id(Self.search)
            }
            if let calls = panel.calls {
                Divider()
                CallsView(calls: calls, controller: controller)
            }
            if let login = panel.login {
                Divider()
                LoginView(login: login, controller: controller)
            }
            if let shortcut = panel.shortcut { QuietText(shortcut) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// What the user is asked, to put the keyboard where they go on.
private struct Asking: Equatable {
    /// The safe answer, or the name of a scene that is being saved.
    private var first: PanelAction?
    /// The button that led to the question.
    private var asker: PanelAction?
    /// The buttons that lead to questions, those of the lights and those of the scenes, each with the one to go on with
    /// after the last.
    private let askers: [[PanelAction]]

    init(_ panel: PanelState) {
        askers = [panel.lights.compactMap(\.remove?.action) + [panel.addButton.action],
                  (panel.scenes.map { $0.scenes.map(\.delete.action) + [$0.save.action] }) ?? []]
        if let light = panel.lights.first(where: { $0.removal != nil }) {
            (first, asker) = (light.removal?.cancel.action, light.remove?.action)
        } else if let scene = panel.scenes?.scenes.first(where: { $0.deletion != nil }) {
            (first, asker) = (scene.deletion?.cancel.action, scene.delete.action)
        } else if let scenes = panel.scenes, let naming = scenes.naming {
            (first, asker) = (naming.save.action, scenes.save.action)
        }
    }

    /// Once it is answered, the button that led to it, or the next one if that is gone.
    func focus(after old: Asking) -> PanelAction? {
        guard first != old.first else { return nil }
        if let first { return first }
        guard let asker = old.asker else { return nil }
        for (before, now) in zip(old.askers, askers) {
            if now.contains(asker) { return asker }
            if let index = before.firstIndex(of: asker) { return now.dropFirst(index).first }
        }
        return nil
    }
}

private struct LightView: View {
    let row: LightRow
    let controller: LightController
    let focus: FocusState<PanelAction?>.Binding

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle(isOn: Binding { row.power.isOn } set: { controller.setSwitch(row.power.target, on: $0) }) {
                Text(row.name)
                    .font(.headline)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .toggleStyle(.switch)
            .controlSize(.small)
            .disabled(!row.power.isEnabled)
            .accessibilityLabel(row.power.spokenName)
            .accessibilityValue(row.power.spokenValue)
            if let remove = row.remove {
                // Always there, so that nothing below it moves when the words come and go.
                HStack(alignment: .firstTextBaseline) {
                    if let status = row.status { QuietText(status).accessibilityLabel(row.spokenStatus ?? status) }
                    Spacer(minLength: 8)
                    PanelButton(remove, controller)
                        .buttonStyle(.borderless)
                        .font(.caption)
                        .focused(focus, equals: remove.action)
                }
            }
            if let removal = row.removal {
                BodyText(removal.text)
                HStack {
                    PanelButton(removal.cancel, controller)
                        .keyboardShortcut(.defaultAction)
                        .focused(focus, equals: removal.cancel.action)
                    PanelButton(removal.remove, controller)
                }
            }
            SliderView(slider: row.brightness, match: row.match, controller: controller)
            ChoiceView(choice: row.choice, controller: controller)
            ForEach(row.details, id: \.control) { SliderView(slider: $0, controller: controller) }
        }
    }
}

private struct ChoiceView: View {
    let choice: ChoiceState
    let controller: LightController

    var body: some View {
        Picker(choice.spokenName, selection: Binding { choice.chosen } set: { mode in
            if let mode { controller.choose(choice.target, mode) }
        }) {
            ForEach(LightSetting.Mode.allCases, id: \.self) { Text($0.title).tag(Optional($0)) }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .controlSize(.small)
        .disabled(!choice.isEnabled)
        .accessibilityLabel(choice.spokenName)
        .accessibilityValue(choice.spokenValue)
    }
}

private struct SliderView: View {
    let slider: SliderState
    var match: ButtonState?
    let controller: LightController

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(slider.title).accessibilityHidden(true)
                if let match {
                    // Keeps its place while it is not offered, so that nothing moves when it is.
                    PanelButton(match, controller)
                        .controlSize(.mini)
                        .opacity(match.isEnabled ? 1 : 0)
                        .accessibilityHidden(!match.isEnabled)
                }
                Spacer()
                Text(slider.valueText).foregroundStyle(.secondary).monospacedDigit().accessibilityHidden(true)
            }
            .font(.callout)
            HStack(spacing: 6) {
                end(slider.lowEnd)
                Slider(value: Binding { slider.value } set: { controller.change(slider.control, to: slider.stop(movingTo: $0)) },
                       in: slider.range) { isDragging in
                    if isDragging { controller.beginDrag(slider.control) } else { controller.endDrag(slider.control) }
                }
                .controlSize(.small)
                .tint(slider.strip == nil ? nil : .clear)
                .accessibilityLabel(slider.spokenName)
                .accessibilityValue(slider.spokenValue)
                end(slider.highEnd)
            }
            strip
        }
        .disabled(!slider.isEnabled)
    }

    @ViewBuilder private var strip: some View {
        if let strip = slider.strip {
            LinearGradient(colors: colours(of: strip), startPoint: .leading, endPoint: .trailing)
                .frame(height: 5)
                .clipShape(.capsule)
                .overlay { Capsule().strokeBorder(.separator, lineWidth: 0.5) }
                .opacity(slider.isEnabled ? 1 : 0.4)
                .padding(.horizontal, 9)  // where the middle of the knob can go
                .accessibilityHidden(true)
        }
    }

    private func colours(of strip: SliderState.Strip) -> [Color] {
        switch strip {
        case .rainbow: (0...12).map { Color(hue: Double($0) / 12, saturation: 1, brightness: 1) }
        case .whiteTo(let hue): [.white, Color(hue: hue / 360, saturation: 1, brightness: 1)]
        }
    }

    @ViewBuilder private func end(_ text: String?) -> some View {
        if let text { Text(text).font(.caption).foregroundStyle(.secondary).accessibilityHidden(true) }
    }
}

private struct SearchView: View {
    let search: SearchSection
    let controller: LightController

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(search.title).font(.headline)
                Spacer()
                if search.isLooking { ProgressView().controlSize(.small).accessibilityHidden(true) }
            }
            if let text = search.text { BodyText(text) }
            ForEach(search.offers) { offer in
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        TextField(offer.spokenFieldName, text: Binding { offer.name } set: { controller.rename(offer.id, to: $0) },
                                  prompt: Text(offer.suggestedName))
                            .labelsHidden()
                            .textFieldStyle(.roundedBorder)
                            .accessibilityLabel(offer.spokenFieldName)
                        PanelButton(offer.flash, controller)
                        PanelButton(offer.add, controller)
                    }
                    if let note = offer.note { BodyText(note) }
                }
            }
        }
    }
}

private struct CallsView: View {
    let calls: CallsSection
    let controller: LightController
    @State private var showsCameras = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle(isOn: Binding { calls.isAutomatic } set: { controller.setAutomatic($0) }) {
                Text(calls.title).font(.headline).frame(maxWidth: .infinity, alignment: .leading)
            }
            .toggleStyle(.switch)
            .controlSize(.small)
            .accessibilityLabel(calls.title)
            .accessibilityValue(calls.spokenValue)
            QuietText(calls.explanation)
            DisclosureGroup(calls.camerasTitle, isExpanded: $showsCameras) {
                VStack(alignment: .leading, spacing: 6) {
                    if let text = calls.noCameras { QuietText(text) }
                    ForEach(calls.cameras) { camera in
                        Toggle(isOn: Binding { camera.isSelected } set: { controller.select(camera.id, $0) }) {
                            Text(camera.name).fixedSize(horizontal: false, vertical: true)
                            if let note = camera.note { QuietText(note) }
                        }
                        .toggleStyle(.checkbox)
                        .accessibilityLabel(camera.spokenName)
                        .accessibilityValue(camera.spokenValue)
                    }
                }
                .padding(.top, 4)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .font(.callout)
            BodyText(calls.setting.text)
            ForEach(Array(calls.setting.notes.enumerated()), id: \.offset) { QuietText($1) }
            HStack {
                PanelButton(calls.setting.keep, controller)
                if let button = calls.setting.useDefault { PanelButton(button, controller) }
            }
            if let button = calls.pretendCall { PanelButton(button, controller) }
            if let text = calls.onForCall { BodyText(text) }
        }
    }
}

private struct LoginView: View {
    let login: LoginSection
    let controller: LightController

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle(isOn: Binding { login.isOn } set: { controller.setOpensAfterLogin($0) }) {
                Text(login.title).font(.headline).frame(maxWidth: .infinity, alignment: .leading)
            }
            .toggleStyle(.switch)
            .controlSize(.small)
            .accessibilityLabel(login.title)
            .accessibilityValue(login.spokenValue)
            if let notice = login.notice {
                BodyText(notice.text)
                if let button = notice.button { PanelButton(button, controller) }
            }
            if let offer = login.offer {
                BodyText(offer.text)
                HStack {
                    PanelButton(offer.accept, controller)
                    PanelButton(offer.decline, controller)
                }
            }
        }
    }
}

struct PanelButton: View {
    let button: ButtonState
    let controller: LightController

    init(_ button: ButtonState, _ controller: LightController) {
        self.button = button
        self.controller = controller
    }

    var body: some View {
        Button(button.title) { controller.perform(button.action) }
            .disabled(!button.isEnabled)
            .accessibilityLabel(button.spokenName)
            .accessibilityValue(button.spokenValue ?? "")
    }
}

struct QuietText: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}

struct BodyText: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text).font(.callout).fixedSize(horizontal: false, vertical: true)
    }
}
