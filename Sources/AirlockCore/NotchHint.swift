import Foundation
import CoreGraphics

/// Where the words of a notch hint go, and when they come (review WID-03).
///
/// macOS shows a tooltip only in the app in front, unless the window says
/// otherwise, and the notch is a panel that never makes Airlock the app in
/// front: while you work in another app, which is nearly always, a `.help`
/// in the notch shows nothing. The tab strip is icons only and their names
/// lived in tooltips, so did what Clear on the Shelf does, the whole text of
/// a clipboard copy and more. So the notch draws its own: the words in a
/// small dark label inside the panel, under what the pointer rests on.
///
/// The rules here; `notchHint` in the app draws them.
public enum HintPlacement {
    /// Between the control and its words.
    public static let gap: CGFloat = 5
    /// Kept clear at the panel's edges, where the notch shape rounds off.
    public static let margin: CGFloat = 10
    /// A long hint (a clipboard copy's whole text) wraps at this width.
    public static let maxWidth: CGFloat = 300

    /// The width the words may take in a panel this size.
    public static func widthOffered(in panel: CGRect) -> CGFloat {
        max(0, min(maxWidth, panel.width - 2 * margin))
    }

    /// The label's frame, in the panel's coordinates (y down): centred under
    /// the control; over it when there is no room below; never above
    /// `topInset`, the band beside the camera; never past the panel's sides.
    /// With room on neither side it takes the side with more and stays
    /// inside the panel, over the control if it must.
    public static func frame(of size: CGSize, for control: CGRect, in panel: CGRect,
                             topInset: CGFloat = 0) -> CGRect {
        let top = panel.minY + topInset
        let bottom = panel.maxY - margin
        let below = control.maxY + gap
        let above = control.minY - gap - size.height
        let y: CGFloat
        if below + size.height <= bottom {
            y = below
        } else if above >= top {
            y = above
        } else if bottom - control.maxY >= control.minY - top {
            y = max(top, bottom - size.height)
        } else {
            y = top
        }
        let lowest = panel.minX + margin
        let highest = panel.maxX - margin - size.width
        let x = max(lowest, min(control.midX - size.width / 2, highest))
        return CGRect(x: x, y: y, width: size.width, height: size.height)
    }
}

public enum HintTiming {
    /// How long the pointer rests before the words come: two seconds (the
    /// owner's call, 2026-12-21, after trying 0.6 s), so passing over the
    /// notch or pausing to aim shows nothing, and only a real pause asks.
    public static let rest: Duration = .seconds(2)
    /// A hint that ended this recently means the person is reading along a
    /// row, so the next one comes at once.
    public static let carriesOver: TimeInterval = 0.6

    /// `elapsed`: seconds since the last hint went, nil if none has shown.
    public static func delay(sinceLastHintEnded elapsed: TimeInterval?) -> Duration {
        guard let elapsed, elapsed < carriesOver else { return rest }
        return .zero
    }
}
