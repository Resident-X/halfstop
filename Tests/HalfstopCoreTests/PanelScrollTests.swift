import AppKit
@testable import Halfstop
@testable import HalfstopCore
import SwiftUI
import Testing

/// What the user sees of the panel while adding lights, without scrolling. One at a time, as each has a window.
@MainActor @Suite(.serialized) struct PanelScrollTests {
    /// What the panel leaves for the part that scrolls on a screen with 725 points of usable height, on a small one,
    /// and at the least.
    private nonisolated static let laptop: CGFloat = 725 - 80, small: CGFloat = 300, lowest: CGFloat = 200

    // REQ-LIGHT-ADD.C1: each light that is found is seen with its name, Flash and Add, until the last one is added. That
    // holds for another light, and for the first ones, which make the panel outgrow the screen as they are added. There is
    // room for about five at once.
    @Test(arguments: [2, 0], [laptop, small])
    func foundLightsAreInView(added: Int, height: CGFloat) async throws {
        let panel = try await DrawnPanel(added: added, height: height)
        try await panel.after { $0.app.perform(.addLight) }
        #expect(panel.isInView(Texts.looking))
        for count in 1...5 {
            try await panel.findNext()
            #expect(panel.offers.count == count)
            #expect(panel.offers.joined().allSatisfy(panel.isInView))
        }
        for left in (0...4).reversed() {
            try await panel.after { $0.app.perform(.add($0.offers[0].id)) }
            #expect(panel.offers.count == left)
            #expect(panel.offers.joined().allSatisfy(panel.isInView))
        }
    }

    // REQ-LIGHT-ADD.C1: no button slides away under the pointer, and no name that is being typed, when more are found.
    @Test(arguments: [laptop, small]) func aFoundLightMovesNoOther(height: CGFloat) async throws {
        let panel = try await DrawnPanel(added: 2, height: height)
        try await panel.after { $0.app.perform(.addLight) }
        try await panel.findNext()
        try await panel.typeName("Lef")
        let offered = panel.offers[0], before = offered.map { panel.places[$0] }
        #expect(offered.allSatisfy(panel.isInView))
        for _ in 1...2 {
            try await panel.findNext()
            #expect(offered.map { panel.places[$0] } == before)
            #expect(panel.typed == "Lef")
        }
    }

    // REQ-LIGHT-ADD.C1: a user who has scrolled elsewhere, or to the end, is left there when a light is found: only what is
    // below the search moves down, to make room. Opening the panel again does not scroll it either.
    @Test(arguments: [100, .infinity]) func aFoundLightDoesNotScroll(from height: CGFloat) async throws {
        let panel = try await DrawnPanel(added: 2, height: Self.laptop)
        try await panel.after { $0.app.perform(.addLight) }
        try await panel.findNext()
        try await panel.scroll(to: height)
        let before = panel.places, offer = try #require(before[panel.offers[0][0]])
        let above = before.filter { $0.value.maxY <= offer.maxY }
        #expect(above[Texts.allLights] != nil)
        try await panel.findNext()
        #expect(panel.places.filter { above[$0.key] != nil } == above)
        for below in [Texts.automatic, Texts.opensAfterLogin] {
            #expect(try #require(panel.places[below]).minY > #require(before[below]).minY)
        }
        let found = panel.places
        try await panel.after { $0.app.panelClosed() }
        try await panel.after { $0.app.panelOpened() }
        #expect(panel.places == found)
    }

    // REQ-LIGHT-ADD.C1: opened again, the panel no longer says that no new light was found. A user who was at its end is at
    // its new end, and not at the search. Only in the lowest panel there is are these two places apart.
    @Test(arguments: [laptop, lowest]) func aShorterPanelShowsItsEndWhenItOpensAgain(height: CGFloat) async throws {
        let panel = try await DrawnPanel(added: 2, height: height)
        try await panel.after { $0.app.perform(.addLight) }
        try await panel.after { $0.wait(Int(Limits.finding * 1000)) }
        #expect(panel.places[Texts.nothingFound] != nil)
        try await panel.scroll(to: .infinity)
        let last = Texts.opensAfterLogin, before = panel.places[last], longer = panel.height
        #expect(panel.isInView(last))
        try await panel.after { $0.app.panelClosed() }
        try await panel.after { $0.app.panelOpened() }
        #expect(panel.height < longer)
        #expect(panel.places[last] == before)
    }

    // REQ-LIGHT-ADD.C1: nor does Bluetooth scroll the panel when it is back, which lets a search that had begun go on by
    // itself.
    @Test(arguments: [true, false]) func theReturnOfBluetoothDoesNotScroll(isAdding: Bool) async throws {
        let panel = try await DrawnPanel(added: 2, height: Self.laptop)
        if isAdding { try await panel.after { $0.app.perform(.addLight) } }
        try await panel.scroll(to: 100)
        let before = panel.places
        try await panel.after { $0.radio.change(to: .off) }
        #expect(panel.places[Texts.looking] == nil)
        try await panel.after { $0.radio.change(to: .ready) }
        #expect((panel.places[Texts.looking] != nil) == isAdding)
        #expect(panel.places == before)
    }

    // REQ-LIGHT-ADD.C1: nor does a light that the user removes while the search goes on.
    @Test func aRemovedLightDoesNotScroll() async throws {
        let panel = try await DrawnPanel(added: 3, height: Self.small)
        try await panel.after { $0.app.perform(.addLight) }
        let lights = panel.bench.panel.lights, ask = try #require(lights[2].remove)
        try await panel.after { $0.app.perform(ask.action) }
        let question = try #require(panel.bench.panel.lights[2].removal)
        try await panel.scroll(to: 100)
        let first = lights[0].brightness.spokenName, before = panel.places[first]
        #expect(panel.isInView(first))
        try await panel.after { $0.app.perform(question.remove.action) }
        #expect(panel.places[lights[2].power.spokenName] == nil)
        #expect(panel.places[first] == before)
    }

    // REQ-LIGHT-ADD.C1: a panel is not scrolled while all that it shows just fits. One point less, and it is, by that point.
    @Test func aPanelThatFitsIsNotScrolled() async throws {
        func addLights(height: CGFloat) async throws -> [(height: CGFloat, scrolled: CGFloat)] {
            let panel = try await DrawnPanel(added: 2, height: height)
            var seen: [(height: CGFloat, scrolled: CGFloat)] = []
            func see(_ step: () async throws -> Void) async throws {
                try await step()
                seen.append((panel.height, panel.scrolled))
            }
            try await see { try await panel.after { $0.app.perform(.addLight) } }
            for _ in 1...2 { try await see(panel.findNext) }
            for _ in 1...2 { try await see { try await panel.after { $0.app.perform(.add($0.offers[0].id)) } } }
            return seen
        }
        let all = try #require(try await addLights(height: .infinity).map(\.height).max())
        #expect(try await addLights(height: all).allSatisfy { $0.scrolled == 0 })
        #expect(try await addLights(height: all - 1).map(\.scrolled) == [0, 0, 0, 0, 1])
    }
}

/// The application's own panel with simulated lights, drawn in a window that is never shown. What is in it is found by the
/// name that a screen reader says.
@MainActor private final class DrawnPanel {
    let bench: Bench
    /// Where everything is, measured from the top left of the part that scrolls.
    private(set) var places: [String: CGRect] = [:]
    private var waiting: [SimulatedLight]
    private let view: NSHostingView<PanelView>
    private let window: NSWindow

    /// Five more lights than those added can be found.
    init(added: Int, height: CGFloat) async throws {
        let lights = (1...added + 5).map { SimulatedLight("\($0)", isInRange: $0 <= added) }
        let managed = lights.prefix(added).map { ManagedLight(id: $0.id, name: "Lamp \($0.id.value)") }
        bench = try Bench(lights, added: managed)
        waiting = Array(lights.dropFirst(added))
        view = NSHostingView(rootView: PanelView(model: PanelModel(bench.app), tallest: height))
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 100), styleMask: .borderless, backing: .buffered,
                          defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = view
        // SwiftUI names what it draws only once somebody asks, as a screen reader does.
        NSApplication.shared.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: true as NSNumber,
                                     with: "AXEnhancedUserInterface")
        try await after { $0.app.panelOpened() }
    }

    /// The name field, Flash and Add of each light that is offered.
    var offers: [[String]] { bench.offers.map { [$0.spokenFieldName, $0.flash.spokenName, $0.add.spokenName] } }
    /// How high all that the panel shows is, and how far it is scrolled.
    var height: CGFloat { scroller.documentView?.frame.height ?? 0 }
    var scrolled: CGFloat { scroller.contentView.bounds.minY }
    /// The name in the field that has the keyboard.
    var typed: String? { (window.firstResponder as? NSTextView)?.string }

    func isInView(_ name: String) -> Bool {
        places[name].map { CGRect(origin: .zero, size: scroller.contentView.bounds.size).contains($0) } ?? false
    }

    func findNext() async throws {
        let light = waiting.removeFirst()
        try await after { $0.radio.move(light, inRange: true) }
    }

    /// Scrolls that far, or to the end.
    func scroll(to wanted: CGFloat) async throws {
        let end = height - scroller.contentView.bounds.height
        try await after { _ in scroller.documentView?.scroll(NSPoint(x: 0, y: min(wanted, end))) }
        #expect(scrolled == min(wanted, end))
    }

    /// Types over the name of the only light that is offered.
    func typeName(_ name: String) async throws {
        let fields = Self.all(NSTextField.self, in: view).filter(\.isEditable)
        let field = try #require(fields.first)
        try await after { _ in
            window.makeFirstResponder(field)
            let old = NSRange(0..<field.stringValue.utf16.count)
            (window.firstResponder as? NSTextView)?.insertText(name, replacementRange: old)
        }
        #expect(bench.offers.map(\.name) == [name])
    }

    /// Does something, and waits until it is drawn and nothing moves any more.
    func after(_ act: (Bench) throws -> Void) async throws {
        try act(bench)
        bench.wait(1000)
        var restful = 0
        for _ in 0..<1000 {
            try await Task.sleep(for: .milliseconds(5))
            window.setContentSize(view.fittingSize)
            view.layoutSubtreeIfNeeded()
            let now = readPlaces()
            restful = now == places && isDrawn ? restful + 1 : 0
            places = now
            if restful == 5 { return }
        }
        Issue.record("the panel did not come to rest")
    }

    private var scroller: NSScrollView { Self.all(NSScrollView.self, in: view)[0] }

    private static func all<V: NSView>(_ kind: V.Type, in view: NSView) -> [V] {
        (view as? V).map { [$0] } ?? view.subviews.flatMap { all(kind, in: $0) }
    }

    /// Whether the lights, the search and the offers of this moment are drawn, and nothing that the search said before.
    private var isDrawn: Bool {
        let search = bench.panel.search, said = [search?.title, search?.text].compactMap(\.self)
        return (bench.panel.lights.map(\.power.spokenName) + offers.joined() + said).allSatisfy { places[$0] != nil }
            && [Texts.looking, Texts.found, Texts.nothingFound].allSatisfy { said.contains($0) || places[$0] == nil }
    }

    private func readPlaces() -> [String: CGRect] {
        let clip = scroller.contentView, visible = window.convertToScreen(clip.convert(clip.bounds, to: nil))
        var places: [String: CGRect] = [:]
        func read(_ element: NSObject) {
            func value(_ key: String) -> Any? {
                element.responds(to: NSSelectorFromString(key)) ? element.value(forKey: key) : nil
            }
            if let frame = (value("accessibilityFrame") as? NSValue)?.rectValue {
                let corner = CGPoint(x: frame.minX - visible.minX, y: visible.maxY - frame.maxY)
                for case let name as String in [value("accessibilityLabel"), value("accessibilityValue")]
                where places[name] == nil {
                    places[name] = CGRect(origin: corner, size: frame.size)
                }
            }
            for case let child as NSObject in value("accessibilityChildren") as? [Any] ?? [] { read(child) }
        }
        read(view)
        return places
    }
}
