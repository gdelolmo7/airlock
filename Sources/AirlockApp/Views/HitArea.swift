import SwiftUI

extension View {
    /// Grows where a small control can be clicked to at least `minimum`
    /// points a side, without moving anything: the view takes the bigger
    /// frame and gives the extra back to the layout with negative padding,
    /// so the drawing and its neighbours stay exactly where they were
    /// (review A11Y-13: 24 points is the smallest target WCAG asks for, and
    /// the smallest ones here were the ones that discard something).
    ///
    /// `drawn` is the control's own frame, the one this replaces.
    func hitArea(drawn: CGSize, minimum: CGFloat = 24) -> some View {
        let width = max(drawn.width, minimum), height = max(drawn.height, minimum)
        return frame(width: width, height: height)
            .contentShape(Rectangle())
            .padding(.horizontal, -(width - drawn.width) / 2)
            .padding(.vertical, -(height - drawn.height) / 2)
    }
}
