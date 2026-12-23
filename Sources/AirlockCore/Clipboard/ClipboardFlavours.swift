import Foundation

/// Which of the forms an app put on the clipboard the history keeps, beside
/// the words or instead of re-saving a picture (review WID-11).
///
/// A copy from Pages, Word, Excel or a web page offers the same thing several
/// ways at once: plain words, RTF, HTML. The history used to keep the plain
/// words only, so a bold heading, a linked phrase or a block of spreadsheet
/// cells came back from it as bare text. And every picture was decoded and
/// saved again as a PNG, so an animated GIF came back still.
///
/// Pure, and handed a reader rather than a pasteboard, so the choice is
/// testable without touching the one the person is using.
public enum ClipboardFlavours {
    /// The formatting kept beside copied words, most useful first. RTF is
    /// what Mail, Pages, Notes and Word paste from and is usually the
    /// smallest; HTML is what browsers, Google Docs and spreadsheets read
    /// (it carries table cells); RTFD is RTF with its pictures.
    public static let formattingTypes = [
        "public.rtf",
        "public.html",
        "com.apple.flat-rtfd",
    ]

    /// The formatting to keep, within `cap` bytes in all.
    ///
    /// Taken in `formattingTypes` order while it fits, so a page whose HTML
    /// is too big still keeps its RTF. Past the cap a form is left out, never
    /// cut: half an HTML table pastes as something broken.
    public static func formatting(among types: [String], cap: Int = ClipboardLimits.maximumTextBytes,
                                  read: (String) -> Data?) -> [String: Data] {
        var kept: [String: Data] = [:]
        var room = cap
        for type in formattingTypes where types.contains(type) {
            guard let data = read(type), !data.isEmpty, data.count <= room else { continue }
            kept[type] = data
            room -= data.count
        }
        return kept
    }

    /// One form of a picture on the clipboard, and what the history does with it.
    public struct Picture: Equatable, Sendable {
        /// The pasteboard type to read.
        public let type: String
        /// The saved file's extension, which is also how the type is found
        /// again when the row is picked (`pasteboardType(forFile:)`).
        public let fileExtension: String
        /// Saved exactly as it came, with no decoding. False only for TIFF,
        /// which is an unpacked bitmap and becomes a PNG (off the main thread).
        public let keepsBytes: Bool
    }

    /// The form of a picture to keep, or nil when none is offered.
    ///
    /// GIF first, because it may move and nothing else here does. Then PNG,
    /// which is already what would be saved. JPEG is turned into PNG like
    /// TIFF: kept as JPEG it would paste nowhere that only reads PNG or TIFF.
    public static func picture(among types: [String]) -> Picture? {
        if types.contains("com.compuserve.gif") {
            return Picture(type: "com.compuserve.gif", fileExtension: "gif", keepsBytes: true)
        }
        if types.contains("public.png") {
            return Picture(type: "public.png", fileExtension: "png", keepsBytes: true)
        }
        if types.contains("public.tiff") {
            return Picture(type: "public.tiff", fileExtension: "png", keepsBytes: false)
        }
        if types.contains("public.jpeg") {
            return Picture(type: "public.jpeg", fileExtension: "png", keepsBytes: false)
        }
        return nil
    }

    /// The pasteboard type a saved picture goes back as, from its name.
    public static func pasteboardType(forFile file: String) -> String {
        switch (file as NSString).pathExtension.lowercased() {
        case "gif": return "com.compuserve.gif"
        case "jpg", "jpeg": return "public.jpeg"
        case "tiff", "tif": return "public.tiff"
        default: return "public.png"
        }
    }
}
