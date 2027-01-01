#if DEBUG
import AppKit
import HalfstopCore
import SwiftUI

/// Draws the real panel with simulated lights into a file, without showing a window. The README's picture is made with:
///
///     swift run Halfstop --picture docs/images/panel.png
///
/// A second word chooses another state, and a third, `dark`, the dark appearance.
@MainActor enum PanelPicture {
    private enum Scene: String {
        case lights, white, colour, empty, adding, declined, lost, search, call, offer, unconfirmed, remove
        case saving, replacing, deleting
    }

    static func writeIfAsked() -> Bool {
        let arguments = CommandLine.arguments
        guard let option = arguments.firstIndex(of: "--picture"), arguments.count > option + 1 else { return false }
        let words = arguments[(option + 2)...]
        let scene = words.first.flatMap(Scene.init) ?? .lights
        NSApplication.shared.setActivationPolicy(.prohibited)
        NSApplication.shared.appearance = NSAppearance(named: words.contains("dark") ? .darkAqua : .aqua)
        do {
            try picture(of: scene).write(to: URL(filePath: arguments[option + 1]))
        } catch {
            FileHandle.standardError.write(Data("Halfstop: the picture could not be written\n".utf8))
            exit(1)
        }
        return true
    }

    /// Has its controls drawn in colour, as they are while the panel is in use. AppKit offers no public way to ask for it.
    private final class WindowInUse: NSWindow {
        @objc(hasKeyAppearance) var hasKeyAppearance: Bool { true }
    }

    private static func picture(of scene: Scene) throws -> Data {
        let clock = SimulatedClock()
        let lights = Simulation.lights()
        let radio = SimulatedRadio(scene == .search ? [] : lights, scheduler: clock,
                                   access: scene == .declined ? .declined : .allowed)
        let cameras = SimulatedCameras([Camera(id: CameraID("1"), name: "FaceTime HD Camera"),
                                        Camera(id: CameraID("2"), name: "Desk camera")])
        let controller = LightController(radio: radio, cameras: cameras, login: SimulatedLoginItem(), scheduler: clock,
                                         store: MemoryStore())
        controller.hasShortcut = true
        controller.panelOpened()
        if scene != .offer { controller.perform(.declineLoginOffer) }
        if scene != .empty { controller.perform(.addLight) }
        clock.advance(milliseconds: 100)
        if scene == .search { clock.advance(milliseconds: 10_000) }
        if [.lights, .white, .colour, .lost, .call, .offer, .unconfirmed, .remove,
            .saving, .replacing, .deleting].contains(scene) {
            for (light, name) in zip(lights, ["Left", "Right"]) {
                controller.rename(light.id, to: name)
                controller.perform(.add(light.id))
                clock.advance(milliseconds: 100)
            }
            controller.perform(.finishAdding)
            controller.setSwitch(.light(lights[1].id), on: true)
            controller.change(ControlID(.light(lights[0].id), .brightness), to: 45)
            controller.change(ControlID(.light(lights[1].id), .brightness), to: 20)
            controller.change(ControlID(.light(lights[1].id), .warmth), to: 4300)
            if scene == .lights || scene == .colour { controller.choose(.light(lights[1].id), .colour) }
            if scene == .colour { controller.choose(.all, .colour) }
            clock.advance(milliseconds: 1000)
        }
        if ![.white, .offer].contains(scene) { save(controller, "Morning Calls") }
        if scene == .deleting { save(controller, "Evening") }
        if scene == .lost || scene == .saving || scene == .replacing {
            radio.move(lights[1], inRange: false)
            clock.advance(milliseconds: 10_000)
        }
        if scene == .unconfirmed {
            lights[1].loses = { _ in true }
            controller.setSwitch(.light(lights[1].id), on: false)
            clock.advance(milliseconds: 2000)
        }
        if scene == .remove { controller.perform(.askToRemove(lights[1].id)) }
        if scene == .saving || scene == .replacing { controller.perform(.askToSaveScene) }
        if scene == .saving { controller.setSwitch(.all, on: false) }
        if scene == .replacing { controller.nameScene("morning calls") }
        if scene == .deleting { controller.perform(.askToDeleteScene("Morning Calls")) }
        if scene == .call {
            cameras.use()
            clock.advance(milliseconds: 1000)
        }
        return try draw(PanelModel(controller))
    }

    private static func save(_ controller: LightController, _ name: String) {
        controller.perform(.askToSaveScene)
        controller.nameScene(name)
        controller.perform(.saveScene)
    }

    private static func draw(_ model: PanelModel) throws -> Data {
        let panel = PanelView(model: model, tallest: .infinity)  // all of it, whatever this Mac's screen holds
        let view = NSHostingView(rootView: panel.background(Color(nsColor: .windowBackgroundColor)))
        let window = WindowInUse(contentRect: NSRect(x: 0, y: 0, width: 300, height: 100), styleMask: .borderless,
                              backing: .buffered, defer: true)
        window.contentView = view
        for _ in 0..<5 {
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.1))
            window.setContentSize(view.fittingSize)
        }
        let size = view.bounds.size
        guard let image = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2), bitsPerSample: 8,
            samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0,
            bitsPerPixel: 0) else { throw CocoaError(.fileWriteUnknown) }
        image.size = size
        view.cacheDisplay(in: view.bounds, to: image)
        guard let data = image.representation(using: .png, properties: [:]) else { throw CocoaError(.fileWriteUnknown) }
        return data
    }
}
#endif
