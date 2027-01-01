import AppKit
import HalfstopCore
import SwiftUI

/// The one window in which the user measures what each light does. Closing it ends a measurement.
@MainActor final class MeasuringWindow: NSObject, NSWindowDelegate {
    var model: PanelModel?
    private var window: NSWindow?

    /// Opens it, or brings it to the front.
    func show() {
        guard let model else { return }
        if window == nil {
            let content = NSHostingController(rootView: MeasuringView(model: model))
            content.sizingOptions = .preferredContentSize
            let window = ClosingWindow(contentViewController: content)
            window.styleMask = [.titled, .closable]
            window.title = model.measuring?.title ?? ""
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.setContentSize(content.view.fittingSize)  // or it would centre a window that has no size yet
            window.center()
            self.window = window
        }
        NSApplication.shared.activate()
        window?.makeKeyAndOrderFront(nil)
    }

    /// The window grows downwards when the results come. They, and the buttons below them, stay on the screen.
    func windowDidResize(_ notification: Notification) {
        guard let window, let screen = window.screen?.visibleFrame, window.frame.minY < screen.minY else { return }
        window.setFrameOrigin(NSPoint(x: window.frame.minX, y: screen.minY))
    }

    func windowWillClose(_ notification: Notification) {
        window?.contentViewController = nil  // or the closed window would go on speaking
        window = nil
        model?.controller.measuringWindowClosed()
    }

    /// Closes with Escape and Command-W, as the application has no menu that would do it.
    private final class ClosingWindow: NSWindow {
        override func cancelOperation(_ sender: Any?) { performClose(sender) }

        override func performKeyEquivalent(with event: NSEvent) -> Bool {
            if super.performKeyEquivalent(with: event) { return true }
            guard event.modifierFlags.intersection([.command, .control, .option, .shift]) == .command,
                  event.charactersIgnoringModifiers == "w" else { return false }
            performClose(nil)
            return true
        }
    }
}

/// Draws the window. What it shows and says comes from the library.
struct MeasuringView: View {
    let model: PanelModel

    var body: some View {
        VStack(spacing: 0) {
            if let state = model.measuring {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) { content(state) }
                        .padding(20)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .scrollBounceBehavior(.basedOnSize)
                .frame(maxHeight: PanelView.tallest(leaving: 110))
                .fixedSize(horizontal: false, vertical: true)
                buttons(state).padding([.horizontal, .bottom], 20)
            }
        }
        .frame(width: 400)
        .onChange(of: model.measuring?.spoken) { _, spoken in
            guard let spoken else { return }
            var announcement = AttributedString(spoken)
            announcement.accessibilitySpeechAnnouncementPriority = .high
            AccessibilityNotification.Announcement(announcement).post()
        }
    }

    @ViewBuilder private func content(_ state: MeasuringState) -> some View {
        if let note = state.cameraNote { Label(note, systemImage: "video.fill").font(.headline) }
        if let progress = state.progress {
            BodyText(progress.text)
            ProgressView(value: progress.done).accessibilityHidden(true)
        }
        if let problem = state.problem { BodyText(problem) }
        ForEach(state.results) { EffectView(row: $0) }
        if let note = state.resultsNote { QuietText(note) }
        if let obstacle = state.obstacle {
            BodyText(obstacle.text)
            if let button = obstacle.button { PanelButton(button, model.controller) }
        }
        ForEach(state.explanation, id: \.self) { BodyText($0) }
        ForEach(state.notes, id: \.self) { BodyText($0) }
        if let cameras = state.cameras {
            Picker(cameras.title, selection: Binding { cameras.chosen } set: { model.controller.measure(with: $0) }) {
                ForEach(cameras.options) { Text($0.name).tag($0.id) }
            }
        }
    }

    private func buttons(_ state: MeasuringState) -> some View {
        HStack {
            Spacer()
            if let cancel = state.cancel { PanelButton(cancel, model.controller).keyboardShortcut(.cancelAction) }
            if let start = state.start { PanelButton(start, model.controller).keyboardShortcut(.defaultAction) }
        }
    }
}

private struct EffectView: View {
    let row: EffectRow

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(row.name).font(.headline)
            BodyText(row.text)
            ForEach(row.sides, id: \.title) { side in
                HStack {
                    Text(side.title).frame(width: 90, alignment: .leading)
                    if let share = side.share { ProgressView(value: share) } else { Spacer() }
                    Text(side.valueText).monospacedDigit().frame(minWidth: 40, alignment: .trailing)
                }
                .font(.callout)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(row.spoken)
    }
}
