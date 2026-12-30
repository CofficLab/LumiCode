import AppKit
import CoreText
import XCTest
@testable import EditorTextView

@MainActor
final class InvisibleCharacterLongLineTests: XCTestCase {
    private final class CountingSpaceDelegate: InvisibleCharactersDelegate {
        var triggerCharacters: Set<UInt16> { [32] }
        var callCount = 0
        func invisibleStyleShouldClearCache() -> Bool { false }
        func invisibleStyle(for character: UInt16, at range: NSRange, lineRange: NSRange) -> InvisibleCharacterStyle? {
            callCount += 1
            return .replace(replacementCharacter: "·", color: NSColor.gray, font: NSFont.systemFont(ofSize: 12))
        }
    }

    private func makeLongLine() throws -> (LineFragment, NSTextStorage) {
        let length = 467_719
        let unit = "[{\"u\":\"/en/courses/\",\"t\":\"Cloudflare course\",\"d\":\"Learn networking\"},"
        var text = ""
        text.reserveCapacity(length + unit.count)
        while text.utf16.count < length {
            text += unit
        }
        text = (text as NSString).substring(to: length)
        let spaceCount = (text as NSString).components(separatedBy: " ").count - 1
        XCTAssertGreaterThan(spaceCount, 12_000)

        let mutable = NSMutableAttributedString(
            string: text,
            attributes: [.foregroundColor: NSColor.labelColor]
        )
        var loc = 0
        var colorIdx = 0
        let palette: [NSColor] = [.systemBlue, .systemOrange, .systemGreen, .labelColor]
        while loc + 20 < length {
            mutable.addAttribute(
                .foregroundColor,
                value: palette[colorIdx % palette.count],
                range: NSRange(location: loc, length: 20)
            )
            loc += 40
            colorIdx += 1
        }
        let storage = NSTextStorage(attributedString: mutable)
        let line = TextLine()
        line.prepareForDisplay(
            displayData: TextLine.DisplayData(
                maxWidth: .greatestFiniteMagnitude,
                lineHeightMultiplier: 1.0,
                estimatedLineHeight: 16.0
            ),
            range: NSRange(location: 0, length: length),
            stringRef: storage,
            markedRanges: nil,
            attachments: []
        )
        let fragment = try XCTUnwrap(line.lineFragments.first).data
        fragment.documentRange = NSRange(location: 0, length: length)
        return (fragment, storage)
    }

    private func drawPass(
        _ renderer: LineFragmentRenderer,
        fragment: LineFragment,
        context: CGContext,
        visibleRect: NSRect
    ) {
        context.saveGState()
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        renderer.draw(lineFragment: fragment, in: context, yPos: 0, visibleRect: visibleRect)
        NSGraphicsContext.restoreGraphicsState()
        context.restoreGState()
    }

    func testSpaceReplacementOnlyProcessesVisibleRange() throws {
        let (fragment, storage) = try makeLongLine()
        let delegate = CountingSpaceDelegate()
        let renderer = LineFragmentRenderer(textStorage: storage, invisibleCharacterDelegate: delegate)
        guard let context = CGContext(
            data: nil,
            width: 1200,
            height: 32,
            bitsPerComponent: 8,
            bytesPerRow: 1200 * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return XCTFail("Failed to create context")
        }
        let startRect = NSRect(x: 0, y: 0, width: 1200, height: 32)
        drawPass(renderer, fragment: fragment, context: context, visibleRect: startRect)

        delegate.callCount = 0
        let start = Date()
        for _ in 0..<5 {
            drawPass(renderer, fragment: fragment, context: context, visibleRect: startRect)
        }
        let avgElapsed = Date().timeIntervalSince(start) / 5.0
        let perDrawCalls = delegate.callCount / 5
        XCTAssertGreaterThan(perDrawCalls, 0, "visible spaces must still be processed")
        XCTAssertLessThan(perDrawCalls, 2_000, "expected bounded invisibleStyle calls, got \(perDrawCalls)")
        XCTAssertLessThan(avgElapsed, 0.2, "visible-only space draw took \(avgElapsed)s per pass")
    }

    func testScrolledAndOffscreenVisibleRectsAreBounded() throws {
        let (fragment, storage) = try makeLongLine()
        let delegate = CountingSpaceDelegate()
        let renderer = LineFragmentRenderer(textStorage: storage, invisibleCharacterDelegate: delegate)
        guard let context = CGContext(
            data: nil,
            width: 1200,
            height: 32,
            bitsPerComponent: 8,
            bytesPerRow: 1200 * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return XCTFail("Failed to create context")
        }

        let midX = fragment.width * 0.5
        drawPass(
            renderer,
            fragment: fragment,
            context: context,
            visibleRect: NSRect(x: midX, y: 0, width: 1200, height: 32)
        )
        let midCalls = delegate.callCount
        XCTAssertGreaterThan(midCalls, 0, "mid-line visible spaces should be processed when scrolled")
        XCTAssertLessThan(midCalls, 2_000)

        delegate.callCount = 0
        drawPass(
            renderer,
            fragment: fragment,
            context: context,
            visibleRect: NSRect(x: fragment.width + 10_000, y: 0, width: 1200, height: 32)
        )
        XCTAssertEqual(delegate.callCount, 0, "rect past end of fragment should draw no invisible runs")
    }
}
