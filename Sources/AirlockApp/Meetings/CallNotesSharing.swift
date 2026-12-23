import AppKit
import AirlockCore
import UniformTypeIdentifiers

/// The ways a call's notes leave the Calls window (release F, row F1):
/// a Markdown file, a PDF laid out for reading and printing, Slack's own
/// text on the clipboard, or a new email.
enum CallNotesShare: CaseIterable, Sendable {
    case markdown, pdf, slack, email
}

/// Doing each of them. What is shared is worked out in Core
/// (`CallNotesExport`), from what the call's page shows; this only hands
/// it to a save panel, the clipboard or Mail.
@MainActor
enum CallNotesSharing {
    /// A save panel for the Markdown file, then the file.
    static func saveMarkdown(_ content: CallNotesExport.Content, record: MeetingRecord) {
        let data = Data(CallNotesExport.markdown(content).utf8)
        save(data, name: CallNotesExport.fileName(for: record, extension: "md"),
             type: UTType(filenameExtension: "md") ?? .plainText)
    }

    /// A save panel for the PDF, then the PDF.
    static func savePDF(_ content: CallNotesExport.Content, record: MeetingRecord) {
        save(pdf(content), name: CallNotesExport.fileName(for: record, extension: "pdf"), type: .pdf)
    }

    /// Slack's text on the clipboard, through the clipboard history like
    /// every copy Airlock makes (`AirlockCopy`).
    static func copyForSlack(_ content: CallNotesExport.Content) {
        AirlockCopy.put(CallNotesExport.slack(content))
    }

    /// A new message in the Mac's mail app, the notes as its body and the
    /// call's name as its subject, no address filled in. Through the Mac's
    /// sharing service; a mail link where that can't be used.
    static func email(_ content: CallNotesExport.Content) {
        let body = CallNotesExport.plainText(content)
        if let service = NSSharingService(named: .composeEmail), service.canPerform(withItems: [body]) {
            service.subject = content.title
            service.perform(withItems: [body])
            return
        }
        var link = URLComponents()
        link.scheme = "mailto"
        link.queryItems = [URLQueryItem(name: "subject", value: content.title), URLQueryItem(name: "body", value: body)]
        if let url = link.url, NSWorkspace.shared.open(url) { return }
        problem(String(localized: "Couldn't open a new email"),
                detail: String(localized: "Set up an account in Mail, then try again."))
    }

    private static func save(_ data: Data, name: String, type: UTType) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = name
        panel.allowedContentTypes = [type]
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        let write: (NSApplication.ModalResponse) -> Void = { response in
            guard response == .OK, let url = panel.url else { return }
            do {
                try data.write(to: url, options: .atomic)
            } catch {
                problem(String(localized: "Couldn't save the file"), detail: error.localizedDescription)
            }
        }
        if let window = NSApp.keyWindow {
            panel.beginSheetModal(for: window, completionHandler: write)
        } else {
            panel.begin(completionHandler: write)
        }
    }

    private static func problem(_ message: String, detail: String) {
        let alert = NSAlert()
        alert.messageText = message
        alert.informativeText = detail
        alert.alertStyle = .warning
        if let window = NSApp.keyWindow {
            alert.beginSheetModal(for: window)
        } else {
            alert.runModal()
        }
    }

    // MARK: PDF

    /// The page's margin, in points: about 2 cm.
    static let margin: CGFloat = 56

    /// `content` laid out on the Mac's paper size (A4 or Letter, as its
    /// printing is set), as many pages as it takes: the text is poured into
    /// one page-sized box after another, and each box is drawn on its page.
    static func pdf(_ content: CallNotesExport.Content) -> Data {
        let paper = NSPrintInfo.shared.paperSize
        let box = NSSize(width: paper.width - 2 * margin, height: paper.height - 2 * margin)
        let text = NSTextStorage(attributedString: CallNotesPrintText.text(of: content))
        let layout = NSLayoutManager()
        text.addLayoutManager(layout)
        var pages: [NSTextContainer] = []
        repeat {
            let page = NSTextContainer(size: box)
            page.lineFragmentPadding = 0
            layout.addTextContainer(page)
            layout.ensureLayout(for: page)
            pages.append(page)
            // A page that takes nothing would add pages forever.
            if layout.glyphRange(for: page).length == 0 { break }
        } while NSMaxRange(layout.glyphRange(for: pages[pages.count - 1])) < layout.numberOfGlyphs
            && pages.count < 2_000

        let data = NSMutableData()
        var media = CGRect(origin: .zero, size: paper)
        guard let consumer = CGDataConsumer(data: data as CFMutableData),
              let pdf = CGContext(consumer: consumer, mediaBox: &media,
                                  [kCGPDFContextTitle as String: content.title] as CFDictionary) else { return Data() }
        for page in pages {
            pdf.beginPDFPage(nil)
            pdf.saveGState()
            // Text is laid out top down; a PDF page counts from the bottom.
            pdf.translateBy(x: 0, y: paper.height)
            pdf.scaleBy(x: 1, y: -1)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: pdf, flipped: true)
            let glyphs = layout.glyphRange(for: page)
            let origin = NSPoint(x: margin, y: margin)
            layout.drawBackground(forGlyphRange: glyphs, at: origin)
            layout.drawGlyphs(forGlyphRange: glyphs, at: origin)
            NSGraphicsContext.restoreGraphicsState()
            pdf.restoreGState()
            pdf.endPDFPage()
        }
        pdf.closePDF()
        return data as Data
    }
}

/// The PDF's text: black on white for paper, whatever the Mac's look, with
/// the title large, the headings in bold and the to-dos as boxes.
@MainActor
enum CallNotesPrintText {
    private static let ink = NSColor.black
    private static let quiet = NSColor(white: 0.38, alpha: 1)

    static func text(of content: CallNotesExport.Content) -> NSAttributedString {
        let out = NSMutableAttributedString()
        func add(_ string: String, _ font: NSFont, _ colour: NSColor = ink, _ style: NSParagraphStyle) {
            out.append(NSAttributedString(string: string, attributes: [.font: font, .foregroundColor: colour,
                                                                     .paragraphStyle: style]))
        }
        func addRuns(_ markdown: String, size: CGFloat, colour: NSColor = ink, italic: Bool = false,
                     _ style: NSParagraphStyle) {
            for run in CallNotesExport.runs(markdown) {
                add(run.text, font(size, bold: run.bold, italic: italic || run.italic, code: run.code), colour, style)
            }
        }

        add(content.title + "\n", font(22, bold: true), ink, paragraph(after: 6))
        add(content.when + "\n", font(10.5), quiet, paragraph(after: 2))
        if let people = content.people { add(people + "\n", font(10.5), quiet, paragraph(after: 2)) }
        for notice in content.notices {
            addRuns(notice + "\n", size: 10.5, colour: quiet, italic: true, paragraph(before: 8))
        }
        if let noNotes = content.noNotes {
            add(noNotes + "\n", font(12.5, bold: true), ink, paragraph(before: 18))
        }
        for section in content.sections {
            if let heading = section.heading {
                add(heading + "\n", font(14, bold: true), ink, paragraph(before: 18, after: 6))
            }
            for line in section.lines {
                switch line {
                case .text(let text):
                    addRuns(text + "\n", size: 11.5, paragraph(after: 6, lineSpacing: 2))
                case .item(let text, let checked, let owner, let time):
                    let mark = checked.map { $0 ? "☑" : "☐" } ?? "•"
                    let style = paragraph(after: 4, lineSpacing: 1.5, hanging: 18)
                    add(mark + "\t", font(11.5), checked == nil ? quiet : ink, style)
                    addRuns(text, size: 11.5, style)
                    let tail = (owner.map { " — " + $0 } ?? "") + (time.map { "  ·  " + $0 } ?? "")
                    add(tail + "\n", font(10.5), quiet, style)
                case .topic(let title, let time):
                    add(title, font(12.5, bold: true), ink, paragraph(before: 10, after: 4))
                    add((time.map { "  ·  " + $0 } ?? "") + "\n", font(10.5), quiet, paragraph(before: 10, after: 4))
                }
            }
        }
        if !content.closing.isEmpty {
            for line in content.closing {
                addRuns(line + "\n", size: 9.5, colour: quiet, italic: true, paragraph(before: 18, lineSpacing: 1))
            }
        }
        if let transcript = content.transcript, !transcript.isEmpty {
            add(String(localized: "Transcript") + "\n", font(14, bold: true), ink, paragraph(before: 22, after: 8))
            for turn in transcript {
                switch turn {
                case .said(let who, let time, let text):
                    add(who, font(10.5, bold: true), ink, paragraph(before: 6))
                    add("  ·  " + time + "\n", font(10.5), quiet, paragraph(before: 6))
                    add(text + "\n", font(11), ink, paragraph(after: 4, lineSpacing: 1.5))
                case .mark(let text):
                    add(text + "\n", font(10.5, italic: true), quiet, paragraph(before: 6, after: 4))
                }
            }
        }
        return out
    }

    private static func font(_ size: CGFloat, bold: Bool = false, italic: Bool = false, code: Bool = false) -> NSFont {
        var font = code ? NSFont.monospacedSystemFont(ofSize: size - 1, weight: bold ? .semibold : .regular)
            : NSFont.systemFont(ofSize: size, weight: bold ? .semibold : .regular)
        if italic { font = NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask) }
        return font
    }

    private static func paragraph(before: CGFloat = 0, after: CGFloat = 0, lineSpacing: CGFloat = 0,
                                  hanging: CGFloat = 0) -> NSParagraphStyle {
        let style = NSMutableParagraphStyle()
        style.paragraphSpacingBefore = before
        style.paragraphSpacing = after
        style.lineSpacing = lineSpacing
        if hanging > 0 {
            style.headIndent = hanging
            style.tabStops = [NSTextTab(textAlignment: .left, location: hanging)]
            style.defaultTabInterval = hanging
        }
        return style
    }
}
