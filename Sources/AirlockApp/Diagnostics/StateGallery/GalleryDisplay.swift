import SwiftUI
import AirlockCore

/// The Mac's display settings (V), review D5: a few states that show the
/// change best, drawn again under Increase Contrast and under Differentiate
/// Without Colour. The same views as their own rows, so a picture here cannot
/// drift from what the screen does.
///
/// Reduce Transparency is not here: the gallery draws every panel on black
/// already, and what it changes is the panel's ground (glass becomes Black).
/// Reduce Motion is in the Motion rows (N).
@MainActor
enum GalleryDisplay {
    static let area = "Display settings"

    static var states: [GalleryState] {
        let source = Dictionary(StateGallery.plain.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let contrast = DisplayPreferences(increaseContrast: true)
        let noColour = DisplayPreferences(differentiateWithoutColor: true)
        let rows: [(id: String, from: String, name: String, display: DisplayPreferences)] = [
            ("V1", "A38", "Increase Contrast: the request card's faint lines take the second grey", contrast),
            ("V2", "X1", "Increase Contrast: Settings, card edges and switches outlined", contrast),
            ("V3", "W27", "Increase Contrast: the calendar's times and edges", contrast),
            ("V4", "X1", "Without colour: the page dots are a dot (on) or a ring (off)", noColour),
            ("V5", "I4", "Without colour: a finished agent's cloud carries a tick", noColour),
            ("V6", "W26", "Without colour: today is a ring, the picked day a filled circle", noColour),
        ]
        return rows.compactMap { row in
            guard let original = source[row.from] else { return nil }
            var state = original.copy(id: row.id, area: area, name: "\(row.name) (as \(row.from))")
            state.display = row.display
            return state
        }
    }
}

extension GalleryState {
    /// The same drawing under another row.
    func copy(id: String, area: String, name: String) -> GalleryState {
        var copy = GalleryState(id, area, name, ground: ground, width: width) { draw() }
        copy.leading = leading
        copy.settles = settles
        return copy
    }
}
