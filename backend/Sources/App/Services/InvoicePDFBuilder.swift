import Foundation
import Vapor

#if canImport(AppKit)
import AppKit
#endif

enum InvoicePDFBuilder {
    struct LessonRow {
        var subject: String
        var classCode: String
        var dateLabel: String
        var startTime: String
        var endTime: String
        var originalPrice: Double
        var price: Double
        var discountLabel: String
    }

    struct ClassGroup {
        var subject: String
        var classCode: String
        var discountLabel: String
        var lessons: [LessonRow]
        var sumOriginal: Double
        var sumNet: Double
    }

    struct InvoiceData {
        var transactionId: Int
        var studentId: Int
        var studentName: String
        var dueDate: String?
        var payDate: String?
        var invoiceDate: String?
        var payStatus: Int
        var payType: Int?
        var cheque: String?
        var receiptRef: String?
        var issuedBy: String
        var minus: Double
        var finalPrice: Double
        var net: Double
        var remarks: String?
        var groups: [ClassGroup]
    }

#if canImport(AppKit)
    // A5 landscape (points), matching fluentreports paper("A5").landscape(true)
    private static let pageW: CGFloat = 595
    private static let pageH: CGFloat = 420
    private static let margin: CGFloat = 20
    private static let contentBottom: CGFloat = 36

    private enum TextAlign {
        case left, center, right
    }

    private final class PageState {
        var ctx: CGContext
        var y: CGFloat = 68
        var pageIndex = 0

        init(ctx: CGContext) {
            self.ctx = ctx
        }

        func needsBreak(_ extra: CGFloat = 12) -> Bool {
            pageY(fromTop: y + extra) < contentBottom
        }
    }

    static func buildPDF(data: InvoiceData) throws -> Data {
        let pdfData = NSMutableData()
        var mediaBox = CGRect(x: 0, y: 0, width: pageW, height: pageH)
        guard let consumer = CGDataConsumer(data: pdfData as CFMutableData),
              let ctx = CGContext(consumer: consumer, mediaBox: &mediaBox, nil)
        else {
            throw Abort(.internalServerError, reason: "Failed to create PDF context")
        }

        let graphics = NSGraphicsContext(cgContext: ctx, flipped: false)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = graphics

        var state = PageState(ctx: ctx)
        beginPage(&state, ctx: ctx)

        drawHeader(data: data, state: &state, ctx: ctx)
        drawTableHeader(state: &state, ctx: ctx)

        for group in data.groups {
            drawGroup(group, data: data, state: &state, ctx: ctx)
        }

        drawSummary(data: data, state: &state, ctx: ctx)

        NSGraphicsContext.restoreGraphicsState()
        ctx.closePDF()

        guard pdfData.length > 0 else {
            throw Abort(.internalServerError, reason: "Failed to generate invoice PDF")
        }
        return pdfData as Data
    }

    // MARK: - Layout

    private static func pageY(fromTop offset: CGFloat) -> CGFloat {
        pageH - margin - offset
    }

    private static func beginPage(_ state: inout PageState, ctx: CGContext) {
        if state.pageIndex > 0 {
            ctx.endPDFPage()
        }
        ctx.beginPDFPage(nil)
        state.pageIndex += 1
        state.y = state.pageIndex == 1 ? 68 : 40
    }

    private static func ensureSpace(_ extra: CGFloat, data: InvoiceData, state: inout PageState, ctx: CGContext) {
        if state.needsBreak(extra) {
            beginPage(&state, ctx: ctx)
            if state.pageIndex > 1 {
                drawTableHeader(state: &state, ctx: ctx)
            }
        }
    }

    private static func drawHeader(data: InvoiceData, state: inout PageState, ctx: CGContext) {
        let bold14 = NSFont.boldSystemFont(ofSize: 14)
        let bold12 = NSFont.boldSystemFont(ofSize: 12)
        let bold9 = NSFont.boldSystemFont(ofSize: 9)
        let normal9 = NSFont.systemFont(ofSize: 9)
        let cjk9 = NSFont(name: "PingFang HK", size: 9)
            ?? NSFont(name: "Arial Unicode MS", size: 9)
            ?? normal9

        let isInvoice = data.payStatus == 0

        if (isInvoice) {
            strokeRect(x: margin, top: 10, w: 90, h: 40, lineWidth: 1)
            strokeRect(x: margin + 2, top: 12, w: 86, h: 36, lineWidth: 1)
            // English above Chinese, tight gap (same as legacy ark).
            draw("Invoice", atX: margin + 44, top: 20, font: bold12, align: .center)
            draw("學費發票", atX: margin + 44, top: 32, font: cjk9, align: .center)
        } else {
            let boxX = pageW - margin - 110
            strokeRect(x: boxX, top: 10, w: 110, h: 40, lineWidth: 1)
            strokeRect(x: boxX + 2, top: 12, w: 106, h: 36, lineWidth: 1)
            draw("Official Receipt", atX: boxX + 55, top: 20, font: bold9, align: .center)
            draw("正式收據", atX: boxX + 55, top: 30, font: cjk9, align: .center)
        }

        draw("Ark Education Limited", atX: pageW / 2, top: 30, font: bold14, align: .center)
        draw(
            "G/F, No. 5 Junction Road, Kowloon City (Tel: 9223-4233)",
            atX: pageW / 2,
            top: 42,
            font: normal9,
            align: .center
        )
        draw("九龍城聯合道5號地下(電話：9223-4233)", atX: pageW / 2, top: 52, font: cjk9, align: .center)

        let receiptNo: String = {
            if let ref = data.receiptRef?.trimmingCharacters(in: .whitespacesAndNewlines), !ref.isEmpty {
                return ref
            }
            return String(data.transactionId)
        }()
        let label1 = isInvoice
            ? "Invoice Number : \(data.transactionId)"
            : "Receipt Number : \(receiptNo)"
        let lblDate = isInvoice ? "Due Date : \(data.dueDate ?? "")" : ""
        let lblName = isInvoice
            ? "To : \(data.studentName)"
            : "Received From : \(data.studentName)"
        let lblStaff = isInvoice
            ? "Issued By : \(data.issuedBy)"
            : "Received By : \(data.issuedBy)"

        let headerDate: String = {
            if let pay = data.payDate, !pay.isEmpty { return pay }
            if let inv = data.invoiceDate, !inv.isEmpty { return inv }
            return ""
        }()
        let dateLabel = "Date : \(headerDate)"

        var y = state.y
        drawBand(top: y, cols: [(dateLabel, 230, nil), (lblDate, 210, nil), (label1, 120, nil)], font: normal9)
        y += 12
        drawBand(top: y, cols: [(lblName, 230, nil), ("Student Number : \(data.studentId)", 210, nil), (lblStaff, 120, nil)], font: normal9)
        y += 12

        if !isInvoice {
            let method = data.payType == 0 ? "Payment Method : Cheque" : "Payment Method : Cash"
            let cheque = data.payType == 0 ? "Cheque Number : \(data.cheque ?? "")" : ""
            drawBand(top: y, cols: [(method, 230, nil), (cheque, 210, nil), ("", 120, nil)], font: normal9)
            y += 12
        }

        y += 6
        drawLine(top: y)
        state.y = y + 10
    }

    private static func drawTableHeader(state: inout PageState, ctx: CGContext) {
        let bold9 = NSFont.boldSystemFont(ofSize: 9)
        var y = state.y
        drawBand(
            top: y,
            cols: [
                ("Subject", 80, nil),
                ("Class", 80, nil),
                ("Date", 100, .center),
                ("Time", 80, .center),
                ("Price", 80, .right),
                ("Discount", 60, .right),
                ("Net", 80, .right),
            ],
            font: bold9
        )
        y += 12
        drawLine(top: y)
        state.y = y + 8
    }

    private static func drawGroup(_ group: ClassGroup, data: InvoiceData, state: inout PageState, ctx: CGContext) {
        let normal9 = NSFont.systemFont(ofSize: 9)
        ensureSpace(40, data: data, state: &state, ctx: ctx)

        drawBand(
            top: state.y,
            cols: [(group.subject, 80, nil), (group.classCode, 80, nil)],
            font: normal9
        )
        state.y += 11

        for lesson in group.lessons {
            ensureSpace(14, data: data, state: &state, ctx: ctx)
            let time = "\(lesson.startTime) - \(lesson.endTime)"
            drawBand(
                top: state.y,
                cols: [
                    ("", 160, nil),
                    (lesson.dateLabel, 100, .center),
                    (time, 80, .center),
                ],
                font: normal9
            )
            state.y += 11
        }

        ensureSpace(16, data: data, state: &state, ctx: ctx)
        drawBand(
            top: state.y,
            cols: [
                ("", 340, nil),
                (formatMoney(group.sumOriginal), 80, .right),
                (group.discountLabel, 60, .right),
                (formatMoney(group.sumNet), 80, .right),
            ],
            font: normal9
        )
        state.y += 11
        drawLine(top: state.y, thickness: 0.5)
        state.y += 6
    }

    private static func drawSummary(data: InvoiceData, state: inout PageState, ctx: CGContext) {
        let normal9 = NSFont.systemFont(ofSize: 9)
        ensureSpace(50, data: data, state: &state, ctx: ctx)
        state.y += 4

        if data.minus != 0 {
            drawBand(
                top: state.y,
                cols: [
                    ("", 340, nil),
                    ("", 80, nil),
                    ("Original", 60, .right),
                    (formatMoney(data.finalPrice), 80, .right),
                ],
                font: normal9
            )
            state.y += 11
            let minusLabel = data.minus < 0 ? "Plus" : "Minus"
            let minusVal = data.minus < 0 ? -data.minus : data.minus
            drawBand(
                top: state.y,
                cols: [
                    (data.remarks ?? "", 420, nil),
                    (minusLabel, 60, .right),
                    (formatMoney(minusVal), 80, .right),
                ],
                font: normal9
            )
            state.y += 11
        }

        drawLine(top: state.y, thickness: 2)
        state.y += 10
        drawBand(
            top: state.y,
            cols: [
                ("", 420, nil),
                ("Total :", 60, .right),
                (formatMoney(data.net), 80, .right),
            ],
            font: normal9
        )
        state.y += 10
        drawLine(top: state.y)
        draw("Thank You for Choosing us!", atX: pageW - margin, top: state.y + 14, font: normal9, align: .right)
    }

    // MARK: - Primitives

    private static func draw(
        _ text: String,
        atX x: CGFloat,
        top: CGFloat,
        font: NSFont,
        align: TextAlign = .left
    ) {
        let attrs: [NSAttributedString.Key: Any] = [.font: font]
        let str = text as NSString
        let size = str.size(withAttributes: attrs)
        var drawX = x
        switch align {
        case .left:
            break
        case .center:
            drawX = x - size.width / 2
        case .right:
            drawX = x - size.width
        }
        str.draw(at: NSPoint(x: drawX, y: pageY(fromTop: top) - size.height), withAttributes: attrs)
    }

    private static func drawBand(
        top: CGFloat,
        cols: [(String, CGFloat, TextAlign?)],
        font: NSFont
    ) {
        var x = margin
        for col in cols {
            let align = col.2 ?? .left
            let anchor: CGFloat
            switch align {
            case .left:
                anchor = x
            case .center:
                anchor = x + col.1 / 2
            case .right:
                anchor = x + col.1
            }
            draw(col.0, atX: anchor, top: top, font: font, align: align)
            x += col.1
        }
    }

    private static func drawLine(top: CGFloat, thickness: CGFloat = 1) {
        let path = NSBezierPath()
        path.move(to: NSPoint(x: margin, y: pageY(fromTop: top)))
        path.line(to: NSPoint(x: pageW - margin, y: pageY(fromTop: top)))
        path.lineWidth = thickness
        NSColor.black.setStroke()
        path.stroke()
    }

    private static func strokeRect(x: CGFloat, top: CGFloat, w: CGFloat, h: CGFloat, lineWidth: CGFloat) {
        let rect = NSRect(x: x, y: pageY(fromTop: top + h), width: w, height: h)
        let path = NSBezierPath(rect: rect)
        path.lineWidth = lineWidth
        NSColor.black.setStroke()
        path.stroke()
    }

#else
    static func buildPDF(data: InvoiceData) throws -> Data {
        throw Abort(
            .internalServerError,
            reason: "Native InvoicePDFBuilder requires macOS; use Node LegacyInvoicePDFService on Linux"
        )
    }
#endif

    /// Same as legacy ark `addzero`.
    static func formatMoney(_ value: Double) -> String {
        let rounded = (value * 100).rounded() / 100
        var text = "$\(rounded)"
        if !text.contains(".") {
            text += ".0"
        }
        return text
    }

    static func groupRows(_ rows: [LessonRow]) -> [ClassGroup] {
        var groups: [ClassGroup] = []
        var currentCode: String?
        var bucket: [LessonRow] = []

        func flush() {
            guard let code = currentCode, !bucket.isEmpty else { return }
            let first = bucket[0]
            let sumO = bucket.reduce(0.0) { $0 + $1.originalPrice }
            let sumP = bucket.reduce(0.0) { $0 + $1.price }
            groups.append(
                ClassGroup(
                    subject: first.subject,
                    classCode: code,
                    discountLabel: first.discountLabel,
                    lessons: bucket,
                    sumOriginal: sumO,
                    sumNet: sumP
                )
            )
            bucket = []
        }

        for row in rows {
            if row.classCode != currentCode {
                flush()
                currentCode = row.classCode
            }
            bucket.append(row)
        }
        flush()
        return groups
    }
}
