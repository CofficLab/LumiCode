//
//  CTLineGlyphCache.swift
//  EditorTextView
//

import CoreText
import Foundation

private struct GlyphTable {
    let ctLine: CTLine
    let location: Int
    let length: Int
    let endX: CGFloat
    let xByIndex: [CGFloat]
    let glyphXs: [CGFloat]
    let relativeIndices: [Int]
    let isXMonotonic: Bool

    init?(ctLine: CTLine) {
        let stringRange = CTLineGetStringRange(ctLine)
        guard stringRange.length > 0 else { return nil }
        self.ctLine = ctLine
        location = stringRange.location
        length = stringRange.length
        endX = CGFloat(CTLineGetTypographicBounds(ctLine, nil, nil, nil))

        var positionsByIndex = [CGFloat](repeating: 0, count: stringRange.length)
        var orderedXs: [CGFloat] = []
        var indices: [Int] = []
        orderedXs.reserveCapacity(stringRange.length)
        indices.reserveCapacity(stringRange.length)
        var positions = [CGPoint](repeating: .zero, count: 256)
        var indicesBuffer = [Int](repeating: 0, count: 256)
        var monotonic = true
        var previousX = -CGFloat.greatestFiniteMagnitude

        let runs = CTLineGetGlyphRuns(ctLine)
        let runCount = CFArrayGetCount(runs)
        for runIndex in 0..<runCount {
            guard let rawRun = CFArrayGetValueAtIndex(runs, runIndex) else { continue }
            let run = unsafeBitCast(rawRun, to: CTRun.self)
            let glyphCount = CTRunGetGlyphCount(run)
            guard glyphCount > 0 else { continue }
            if positions.count < glyphCount {
                positions = [CGPoint](repeating: .zero, count: glyphCount)
                indicesBuffer = [Int](repeating: 0, count: glyphCount)
            }
            let range = CFRangeMake(0, glyphCount)
            CTRunGetPositions(run, range, &positions)
            CTRunGetStringIndices(run, range, &indicesBuffer)
            for glyphIndex in 0..<glyphCount {
                let posX = positions[glyphIndex].x
                if posX < previousX { monotonic = false }
                previousX = posX
                let relative = indicesBuffer[glyphIndex] - stringRange.location
                if relative >= 0, relative < stringRange.length {
                    positionsByIndex[relative] = posX
                }
                orderedXs.append(posX)
                indices.append(relative)
            }
        }
        xByIndex = positionsByIndex
        glyphXs = orderedXs
        relativeIndices = indices
        isXMonotonic = monotonic
    }

    func xOffset(relativeIndex: Int) -> CGFloat {
        if relativeIndex < 0 { return 0 }
        if relativeIndex >= length { return endX }
        return xByIndex[relativeIndex]
    }

    func relativeIndex(atLocalX localX: CGFloat) -> Int {
        guard !glyphXs.isEmpty, localX >= glyphXs[0] else { return 0 }
        guard localX < glyphXs[glyphXs.count - 1] else { return length }
        guard isXMonotonic else {
            var bestIndex = 0
            var bestX = -CGFloat.greatestFiniteMagnitude
            for ordinal in glyphXs.indices where glyphXs[ordinal] <= localX && glyphXs[ordinal] >= bestX {
                bestX = glyphXs[ordinal]
                bestIndex = relativeIndices[ordinal]
            }
            return bestIndex
        }
        var low = 0
        var high = glyphXs.count
        while low < high {
            let mid = (low + high) / 2
            if glyphXs[mid] <= localX {
                low = mid + 1
            } else {
                high = mid
            }
        }
        return relativeIndices[max(0, low - 1)]
    }

    func relativeBounds(leftX: CGFloat, rightX: CGFloat) -> (start: Int, end: Int)? {
        if isXMonotonic {
            let startOrdinal = lowerBound(for: leftX)
            let endOrdinal = upperBound(for: rightX)
            guard endOrdinal > startOrdinal else { return nil }
            return minMaxIndices(in: startOrdinal..<endOrdinal)
        }
        var minRel = Int.max
        var maxRel = -1
        for ordinal in glyphXs.indices where glyphXs[ordinal] >= leftX && glyphXs[ordinal] <= rightX {
            let rel = relativeIndices[ordinal]
            minRel = min(minRel, rel)
            maxRel = max(maxRel, rel)
        }
        guard maxRel >= minRel else { return nil }
        return (max(0, minRel), min(length, maxRel + 1))
    }

    private func lowerBound(for value: CGFloat) -> Int {
        var low = 0
        var high = glyphXs.count
        while low < high {
            let mid = (low + high) / 2
            if glyphXs[mid] < value { low = mid + 1 } else { high = mid }
        }
        return low
    }

    private func upperBound(for value: CGFloat) -> Int {
        var low = 0
        var high = glyphXs.count
        while low < high {
            let mid = (low + high) / 2
            if glyphXs[mid] <= value { low = mid + 1 } else { high = mid }
        }
        return low
    }

    private func minMaxIndices(in ordinals: Range<Int>) -> (Int, Int)? {
        var minRel = Int.max
        var maxRel = -1
        for ordinal in ordinals {
            let rel = relativeIndices[ordinal]
            minRel = min(minRel, rel)
            maxRel = max(maxRel, rel)
        }
        guard maxRel >= minRel else { return nil }
        return (max(0, minRel), min(length, maxRel + 1))
    }
}

final class CTLineGlyphCache {
    static let shared = CTLineGlyphCache()
    static let minCachedLineLength = 4_096

    private let lock = NSLock()
    private var tables: [ObjectIdentifier: GlyphTable] = [:]
    private var keysInOrder: [ObjectIdentifier] = []
    private let maxEntries = 3

    private init() {}

    func xOffset(forStringIndex stringIndex: Int, in ctLine: CTLine) -> CGFloat? {
        guard CTLineGetStringRange(ctLine).length > Self.minCachedLineLength else { return nil }
        guard let table = table(for: ctLine) else { return nil }
        return table.xOffset(relativeIndex: stringIndex - table.location)
    }

    func stringIndex(atX localX: CGFloat, in ctLine: CTLine) -> Int? {
        guard CTLineGetStringRange(ctLine).length > Self.minCachedLineLength else { return nil }
        guard let table = table(for: ctLine) else { return nil }
        return table.location + table.relativeIndex(atLocalX: localX)
    }

    func relativeBounds(in ctLine: CTLine, leftX: CGFloat, rightX: CGFloat) -> (start: Int, end: Int)? {
        guard let table = table(for: ctLine) else { return nil }
        return table.relativeBounds(leftX: leftX, rightX: rightX)
    }

    private func table(for ctLine: CTLine) -> GlyphTable? {
        lock.lock()
        defer { lock.unlock() }
        let key = ObjectIdentifier(ctLine)
        if let existing = tables[key], existing.ctLine === ctLine {
            return existing
        }
        guard let built = GlyphTable(ctLine: ctLine) else { return nil }
        if tables[key] == nil, tables.count >= maxEntries, let oldest = keysInOrder.first {
            keysInOrder.removeFirst()
            tables.removeValue(forKey: oldest)
        }
        tables[key] = built
        keysInOrder.append(key)
        return built
    }
}
