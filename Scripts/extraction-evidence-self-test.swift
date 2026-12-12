import AppKit
import CoreText
import Foundation

/// Exercise the real PDFKit, Vision and text extraction paths on generated files.
enum ExtractionEvidenceSelfTest {
    private struct Failure: Error, CustomStringConvertible {
        let description: String
        init(_ description: String) { self.description = description }
    }

    static func run() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let report = root.appendingPathComponent("packet.pdf")
        let sentence = "The research team recorded distribution and probability during its field visit."
        try makePDF(report, sentence: sentence, pages: 24, raster: false)
        let pdf = await ContentExtractor.extract(from: report)
        let match = AcademicSubjectClassifier.classify(source: report, content: pdf)
        guard pdf.signals.contains(where: { $0.contains("分层抽样") }),
              pdf.text.contains("distribution"), pdf.summary.contains("probability"),
              !pdf.summary.contains("抽样"), !pdf.text.contains("抽样"),
              match?.folderName != "统计", match?.evidence.contains("抽样") != true else {
            throw Failure("A representative-page extraction note leaked into the content or subject evidence")
        }

        let textFile = root.appendingPathComponent("minutes.txt")
        let body = String(repeating: "The team visited the workshop and compared its delivery routes. ", count: 650)
        try (body + "END OF NOTES").write(to: textFile, atomically: true, encoding: .utf8)
        let text = await ContentExtractor.extract(from: textFile)
        guard text.signals.contains(where: { $0.contains("分层抽样") }),
              text.text.contains("END OF NOTES"), !text.text.contains("抽样"), !text.summary.contains("抽样") else {
            throw Failure("Long-file sample delimiters must not inject subject vocabulary")
        }
        try "技术信号：这堂课讨论分层抽样、概率和假设检验。".write(to: textFile, atomically: true, encoding: .utf8)
        let authored = await ContentExtractor.extract(from: textFile)
        guard authored.text.contains("技术信号："), authored.summary.contains("分层抽样") else {
            throw Failure("Words written by the author must survive even when they resemble extraction notes")
        }

        let short = "AP Physics C Mechanics homework 4: force, energy and momentum."
        try short.write(to: textFile, atomically: true, encoding: .utf8)
        let plain = await ContentExtractor.extract(from: textFile)
        guard plain.text == short, plain.signals == ["可读文本"] else {
            throw Failure("A short text file must reach classification exactly once, without thumbnail OCR")
        }
        let utf16 = "地理课堂笔记，观察水循环与喀斯特地貌。"
        try utf16.write(to: textFile, atomically: true, encoding: .utf16)
        let chinese = await ContentExtractor.extract(from: textFile)
        guard chinese.text == utf16 else { throw Failure("UTF-16 text must preserve every character") }

        let scan = root.appendingPathComponent("scan.pdf")
        try makePDF(scan, sentence: "Statistics lesson: sampling probability and variance.", pages: 1, raster: true)
        let ocr = await ContentExtractor.extract(from: scan)
        let subject = AcademicSubjectClassifier.classify(source: scan, content: ocr)
        guard ocr.signals.contains(where: { $0.contains("扫描件OCR") }),
              ocr.text.localizedCaseInsensitiveContains("sampling"), subject?.folderName == "统计",
              subject?.evidence.contains("sampling") == true, !ocr.summary.contains("扫描件OCR") else {
            throw Failure("Genuine OCR sampling evidence must still classify the statistics lesson")
        }
    }

    private static func makePDF(_ url: URL, sentence: String, pages: Int, raster: Bool) throws {
        var box = CGRect(x: 0, y: 0, width: 1400, height: 600)
        guard let pdf = CGContext(url as CFURL, mediaBox: &box, nil) else { throw Failure("Cannot create PDF") }
        let font = CTFontCreateWithName("Helvetica" as CFString, 32, nil)
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: sentence, attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): font
        ]))
        for _ in 0..<pages {
            pdf.beginPDFPage(nil)
            if raster {
                guard let pixels = CGContext(data: nil, width: Int(box.width), height: Int(box.height),
                    bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { throw Failure("Cannot create raster") }
                pixels.setFillColor(gray: 1, alpha: 1)
                pixels.fill(box)
                pixels.setFillColor(gray: 0, alpha: 1)
                pixels.textPosition = CGPoint(x: 34, y: 350)
                CTLineDraw(line, pixels)
                guard let image = pixels.makeImage() else { throw Failure("Cannot render text fixture") }
                pdf.draw(image, in: box)
            } else {
                pdf.textPosition = CGPoint(x: 34, y: 350)
                CTLineDraw(line, pdf)
            }
            pdf.endPDFPage()
        }
        pdf.closePDF()
    }
}
