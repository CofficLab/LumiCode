import AppKit
import CoreText
import XCTest
@testable import EditorSource
@testable import EditorTextView

@MainActor
final class MinimapLongLineTests: XCTestCase {
    private func makeStorage(length: Int, firstSegmentColors: Int = 32) -> NSTextStorage {
        let unit = "[{\"u\":\"/en/courses/\",\"t\":\"Cloudflare course\",\"d\":\"Learn networking\"},"
        var text = ""
        text.reserveCapacity(length + unit.count)
        while text.utf16.count < length {
            text += unit
        }
        text = (text as NSString).substring(to: length)
        let fullLength = (text as NSString).length
        let mutable = NSMutableAttributedString(
            string: text,
            attributes: [.foregroundColor: NSColor.labelColor]
        )
        let palette: [NSColor] = [.systemBlue, .systemOrange, .systemGreen, .systemPurple]
        for segment in 0..<firstSegmentColors {
            let location = segment * 8
            guard location + 8 <= fullLength else { break }
            mutable.addAttribute(
                .foregroundColor,
                value: palette[segment % palette.count],
                range: NSRange(location: location, length: 8)
            )
        }
        return NSTextStorage(attributedString: mutable)
    }

    private func makeColorRunsStorage(length: Int, segmentLength: Int) -> NSTextStorage {
        let storage = makeStorage(length: length, firstSegmentColors: 0)
        let palette: [NSColor] = [
            NSColor(red: 0.2, green: 0.5, blue: 0.9, alpha: 1.0),
            NSColor(red: 0.8, green: 0.4, blue: 0.3, alpha: 1.0),
            NSColor(red: 0.3, green: 0.7, blue: 0.4, alpha: 1.0),
            NSColor.labelColor
        ]
        let mutable = NSMutableAttributedString(attributedString: storage)
        var index = 0
        var colorIndex = 0
        while index < length {
            let segLen = min(segmentLength, length - index)
            mutable.addAttribute(
                .foregroundColor,
                value: palette[colorIndex % palette.count],
                range: NSRange(location: index, length: segLen)
            )
            index += segLen
            colorIndex += 1
        }
        return NSTextStorage(attributedString: mutable)
    }

    private func makeBitmapContext(width: Int, height: Int) -> CGContext? {
        CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )
    }

    private func bitmapHasOpaquePixel(_ context: CGContext) -> Bool {
        guard let data = context.data else { return false }
        let bytes = data.assumingMemoryBound(to: UInt8.self)
        let count = context.width * context.height
        return (0..<count).contains { bytes[$0 * 4 + 3] > 0 }
    }

    func testRendererProducesCompactFragmentsForHugeSingleLine() throws {
        let length = 467_719
        let storage = makeStorage(length: length, firstSegmentColors: 32)
        XCTAssertEqual(storage.length, length)
        XCTAssertFalse(storage.string.contains("\n"))

        let textView = TextView(string: storage.string, wrapLines: true, isEditable: false, isSelectable: true)
        textView.layoutManager.wrapLines = true
        let renderer = MinimapLineRenderer(textView: textView)
        let fullRange = NSRange(location: 0, length: length)

        for wrapWidth in [CGFloat.infinity, CGFloat.greatestFiniteMagnitude, CGFloat(1000), CGFloat(140)] {
            let textLine = TextLine()
            let start = Date()
            renderer.prepareForDisplay(
                textLine: textLine,
                displayData: TextLine.DisplayData(
                    maxWidth: wrapWidth,
                    lineHeightMultiplier: 1.0,
                    estimatedLineHeight: 3.0
                ),
                range: fullRange,
                stringRef: storage,
                markedRanges: nil,
                attachments: []
            )
            let elapsed = Date().timeIntervalSince(start)
            XCTAssertLessThan(elapsed, 1.0, "typesetting minimap preview took \(elapsed)s (width \(wrapWidth))")
            XCTAssertLessThanOrEqual(textLine.lineFragments.count, 2)
            XCTAssertLessThan(textLine.lineFragments.height, 20.0)
        }
    }

    func testFragmentViewCapsDrawingRunsAndDrawsVisibleRuns() throws {
        let fragmentLength = 12_000
        let storage = makeColorRunsStorage(length: fragmentLength, segmentLength: 40)
        let attributed = storage.attributedSubstring(from: NSRange(location: 0, length: fragmentLength))
        let ctTypesetter = CTTypesetterCreateWithAttributedString(attributed)
        let ctLine = CTTypesetterCreateLine(ctTypesetter, CFRange(location: 0, length: fragmentLength))

        let lineFragment = LineFragment(
            contents: [.init(data: .text(line: ctLine), width: CGFloat(fragmentLength) * 7.0)],
            width: CGFloat(fragmentLength) * 7.0,
            height: 16.0,
            descent: 3.0,
            lineHeightMultiplier: 1.0
        )
        lineFragment.documentRange = NSRange(location: 0, length: fragmentLength)

        let view = MinimapLineFragmentView(textStorage: storage)
        let renderer = LineFragmentRenderer(textStorage: storage, invisibleCharacterDelegate: nil)
        let startSet = Date()
        view.setLineFragment(lineFragment, fragmentRange: lineFragment.documentRange, renderer: renderer)
        let setElapsed = Date().timeIntervalSince(startSet)

        guard view.drawingRuns.count <= 256 else {
            XCTFail("Expected bounded drawingRuns (<=256) for minimap, got \(view.drawingRuns.count)")
            return
        }
        XCTAssertLessThan(setElapsed, 0.2, "setLineFragment took too long: \(setElapsed)s")

        let bitmapContext = try XCTUnwrap(makeBitmapContext(width: 140, height: 4))
        let fullDirty = NSRect(x: 0, y: 0, width: 140, height: 4)
        let startDraw = Date()
        for _ in 0..<20 {
            bitmapContext.clear(fullDirty)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: bitmapContext, flipped: true)
            view.draw(fullDirty)
            NSGraphicsContext.restoreGraphicsState()
        }
        let avgDraw = Date().timeIntervalSince(startDraw) / 20.0
        XCTAssertLessThan(avgDraw, 0.02, "minimap draw took too long: \(avgDraw)s")
        XCTAssertTrue(bitmapHasOpaquePixel(bitmapContext), "visible minimap runs should still be drawn")
    }

    func testNormalCodeLineMinimapStillRendersRuns() throws {
        let code = "func greet(name: String) { print(\"Hello, \\(name)!\") }\n"
        let storage = makeStorage(length: 0)
        storage.replaceCharacters(in: NSRange(location: 0, length: 0), with: code)
        storage.addAttribute(
            .foregroundColor,
            value: NSColor.labelColor,
            range: NSRange(location: 0, length: storage.length)
        )
        storage.addAttribute(
            .foregroundColor,
            value: NSColor.systemBlue,
            range: NSRange(location: 24, length: 15)
        )

        let textView = TextView(string: code, wrapLines: false, isEditable: false, isSelectable: true)
        let renderer = MinimapLineRenderer(textView: textView)
        let textLine = TextLine()
        let range = NSRange(location: 0, length: (code as NSString).length)
        renderer.prepareForDisplay(
            textLine: textLine,
            displayData: TextLine.DisplayData(
                maxWidth: textView.layoutManager.maxLineLayoutWidth,
                lineHeightMultiplier: 1.0,
                estimatedLineHeight: 3.0
            ),
            range: range,
            stringRef: storage,
            markedRanges: nil,
            attachments: []
        )

        XCTAssertGreaterThanOrEqual(textLine.lineFragments.count, 1)
        let fragmentPosition = try XCTUnwrap(textLine.lineFragments.first)
        let fragment = fragmentPosition.data
        fragment.documentRange = fragmentPosition.range.translate(location: range.location)

        let view = MinimapLineFragmentView(textStorage: storage)
        let lineFragmentRenderer = LineFragmentRenderer(textStorage: storage, invisibleCharacterDelegate: nil)
        view.setLineFragment(fragment, fragmentRange: fragment.documentRange, renderer: lineFragmentRenderer)
        XCTAssertFalse(view.drawingRuns.isEmpty)

        let bitmapContext = try XCTUnwrap(makeBitmapContext(width: 140, height: 4))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: bitmapContext, flipped: true)
        view.draw(NSRect(x: 0, y: 0, width: 140, height: 4))
        NSGraphicsContext.restoreGraphicsState()

        XCTAssertTrue(bitmapHasOpaquePixel(bitmapContext), "normal code line minimap should draw bubbles")
        XCTAssertEqual(renderer.characterXPosition(in: fragment, for: 10), 8 + 10 * 1.5, accuracy: 0.001)
    }

    private final class MinimapDelegateStub: TextLayoutManagerDelegate {
        var visibleRect: NSRect { NSRect(x: 0, y: 0, width: 140, height: 800) }
        func layoutManagerHeightDidUpdate(newHeight: CGFloat) {}
        func layoutManagerMaxWidthDidChange(newWidth: CGFloat) {}
        func layoutManagerTypingAttributes() -> [NSAttributedString.Key: Any] { [:] }
        func textViewportSize() -> CGSize { CGSize(width: 140, height: 800) }
        func layoutManagerYAdjustment(_ yAdjustment: CGFloat) {}
    }

    func testFullMinimapLayoutAndDrawPipelineForMinifiedJSON() throws {
        let length = 467_719
        let seed = makeColorRunsStorage(length: length, segmentLength: 6)
        let textView = TextView(string: seed.string, wrapLines: false, isEditable: false, isSelectable: true)
        let storage = try XCTUnwrap(textView.textStorage)
        storage.setAttributedString(seed)

        let container = NSView(frame: NSRect(x: 0, y: 0, width: 140, height: 800))
        let renderer = MinimapLineRenderer(textView: textView)
        let delegate = MinimapDelegateStub()
        let start = Date()
        let layoutManager = TextLayoutManager(
            textStorage: storage,
            lineHeightMultiplier: 1.0,
            wrapLines: true,
            textView: container,
            delegate: delegate,
            renderDelegate: renderer
        )
        _ = layoutManager.layoutLines(in: NSRect(x: 0, y: 0, width: 140, height: 800))

        let bitmapContext = try XCTUnwrap(makeBitmapContext(width: 140, height: 800))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: bitmapContext, flipped: true)
        for subview in container.subviews {
            subview.draw(subview.bounds)
        }
        NSGraphicsContext.restoreGraphicsState()
        let elapsed = Date().timeIntervalSince(start)

        let viewCount = container.subviews.count
        XCTAssertLessThan(viewCount, 50, "expected bounded fragment views, got \(viewCount)")
        XCTAssertLessThan(elapsed, 1.0, "full minimap layout+draw took \(elapsed)s")
    }
}
