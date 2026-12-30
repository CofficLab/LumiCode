//
//  LineFragmentRenderer+LongLineSlice.swift
//  EditorTextView
//

import AppKit
import CoreText

extension LineFragmentRenderer {
    private static let maxSliceWidth: CGFloat = 32_768
    private static let maxSliceCharacters = 16_384

    func visibleSubrange(
        of range: NSRange,
        ctLine: CTLine,
        position: CGPoint,
        visibleRect: CGRect?
    ) -> (NSRange, Int) {
        guard CTLineGetStringRange(ctLine).length > CTLineGlyphCache.minCachedLineLength else {
            return (range, 0)
        }
        let rect = (visibleRect?.minX.isFinite == true && visibleRect?.width.isFinite == true) ? visibleRect : nil
        let rawLeft = (rect?.minX ?? position.x) - position.x - 40
        let rawRight = (rect?.maxX ?? (position.x + 2_000)) - position.x + 40
        let leftX = max(0, rawLeft.isFinite ? rawLeft : 0)
        let finiteRight = rawRight.isFinite ? rawRight : leftX
        let rightX = min(max(leftX, finiteRight), leftX + Self.maxSliceWidth)

        guard let bounds = CTLineGlyphCache.shared.relativeBounds(in: ctLine, leftX: leftX, rightX: rightX) else {
            return (NSRange(location: range.location, length: 0), 0)
        }
        let relativeStart = min(max(0, bounds.start), range.length)
        let relativeEnd = min(max(relativeStart, bounds.end), relativeStart + Self.maxSliceCharacters, range.length)
        return (NSRange(location: range.location + relativeStart, length: relativeEnd - relativeStart), relativeStart)
    }

    func drawTextContent(forDrawingContext drawing: InvisibleDrawingContext, baseline: CGFloat) {
        let context = drawing.context
        if CTLineGetStringRange(drawing.ctLine).length > CTLineGlyphCache.minCachedLineLength {
            drawBoundedTextContent(forDrawingContext: drawing, baseline: baseline)
            return
        }
        context.textPosition = CGPoint(x: drawing.position.x, y: baseline).pixelAligned
        CTLineDraw(drawing.ctLine, context)
        drawInvisibles(forDrawingContext: drawing)
    }

    private func drawBoundedTextContent(forDrawingContext drawing: InvisibleDrawingContext, baseline: CGFloat) {
        guard let textStorage else { return }
        let context = drawing.context
        let ctLine = drawing.ctLine
        let ctRange = CTLineGetStringRange(ctLine)
        let lineRange = NSRange(
            start: drawing.lineFragment.documentRange.location + drawing.contentOffset,
            end: drawing.lineFragment.documentRange.max
        )
        let (docRange, sliceOffset) = visibleSubrange(
            of: lineRange,
            ctLine: ctLine,
            position: drawing.position,
            visibleRect: drawing.visibleRect
        )
        let storageLength = (textStorage.string as NSString).length
        let clampedDocRange = docRange.clamped(to: storageLength)
        guard clampedDocRange.length > 0 else { return }

        let subLine = CTLineCreateWithAttributedString(textStorage.attributedSubstring(from: clampedDocRange))
        let xOffset = CTLineGlyphCache.shared.xOffset(forStringIndex: ctRange.location + sliceOffset, in: ctLine) ?? 0
        context.textPosition = CGPoint(x: drawing.position.x + xOffset, y: baseline).pixelAligned
        CTLineDraw(subLine, context)

        var subContext = drawing
        subContext.precomputedRange = clampedDocRange
        subContext.charOffsets = makeCharOffsets(
            ctLine: ctLine,
            ctRange: ctRange,
            from: sliceOffset,
            length: clampedDocRange.length
        )
        drawInvisibles(forDrawingContext: subContext)
    }

    private func makeCharOffsets(
        ctLine: CTLine,
        ctRange: CFRange,
        from sliceOffset: Int,
        length: Int
    ) -> [Int: CGFloat] {
        let low = max(0, sliceOffset - 1)
        let high = min(ctRange.length, sliceOffset + length + 1)
        guard low <= high else { return [:] }
        var offsets: [Int: CGFloat] = [:]
        offsets.reserveCapacity(high - low + 1)
        for relative in low...high {
            let ctIndex = ctRange.location + relative
            offsets[ctIndex] = CTLineGlyphCache.shared.xOffset(forStringIndex: ctIndex, in: ctLine) ?? 0
        }
        return offsets
    }
}
