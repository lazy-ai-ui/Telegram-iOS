import Foundation
import UIKit
import CoreText
import AsyncDisplayKit
import Display
import ImageBlur
import TelegramPresentationData

/// Where the teleprompter's black surface stands in a full-screen layout, collapsed and expanded.
///
/// An app cannot draw inside the Dynamic Island, so the collapsed surface matches the cutout the device profile reports
/// and only looks like the island. Without an island in the layout the surface drops in from above the top edge.
struct ChatTeleprompterIslandGeometry: Equatable {
    let collapsedFrame: CGRect
    let expandedFrame: CGRect
    /// How much of the expanded surface's top the hardware cutout covers: nothing readable goes there.
    let contentTopInset: CGFloat
    /// Height of the script column from the top of the surface; extra height below it stays clear around the buttons.
    let scriptHeight: CGFloat
    let startsFromIsland: Bool

    init(layout: ContainerViewLayout) {
        let sideInset: CGFloat = 12.0
        // Reading zone and line positions stay fixed below the cutout; the added height goes into the bottom of the
        // surface (186pt total on iPhone 18 Pro, per Figma 4:22).
        let scriptHeightBelowTop: CGFloat = 133.0
        let extraBottomHeight: CGFloat = 16.0

        if layout.deviceMetrics.hasDynamicIsland, layout.size.width < layout.size.height, let cutoutFrame = layout.deviceMetrics.cutoutFrame, abs(cutoutFrame.midX - layout.size.width * 0.5) < 1.0 {
            self.collapsedFrame = cutoutFrame
            self.contentTopInset = cutoutFrame.height
            self.scriptHeight = cutoutFrame.height + scriptHeightBelowTop
            let height = ceil(self.scriptHeight + extraBottomHeight)
            self.expandedFrame = CGRect(x: sideInset, y: cutoutFrame.minY, width: layout.size.width - sideInset * 2.0, height: height)
            self.startsFromIsland = true
        } else {
            let topInset = max(layout.statusBarHeight ?? 0.0, layout.safeInsets.top) + 4.0
            let contentTopInset: CGFloat = 12.0
            let scriptHeight = contentTopInset + scriptHeightBelowTop
            let height = scriptHeight + extraBottomHeight
            let bandInsets = layout.sideInsets(forBandFrom: topInset, to: topInset + height)
            let width = min(layout.size.width - bandInsets.left - bandInsets.right - sideInset * 2.0, 430.0)
            let x = bandInsets.left + floorToScreenPixels((layout.size.width - bandInsets.left - bandInsets.right - width) * 0.5)
            self.expandedFrame = CGRect(x: x, y: topInset, width: width, height: height)
            // Far enough above the edge for the shadow to leave the screen too.
            self.collapsedFrame = CGRect(x: x, y: -height - 40.0, width: width, height: height)
            self.contentTopInset = contentTopInset
            self.scriptHeight = scriptHeight
            self.startsFromIsland = false
        }
    }
}

private let teleprompterLineHeight: CGFloat = 24.0
private let teleprompterButtonHeight: CGFloat = 28.0
private let teleprompterSpeedButtonWidth: CGFloat = 46.0
/// Equal 20pt inset from both the side and bottom edges (Figma 4:22; intentionally tighter than corner concentricity).
private let teleprompterButtonInset: CGFloat = 20.0
/// Keeps the 218pt script column on a 378pt-wide island (Figma 4:24), well clear of both bottom-corner buttons.
private let teleprompterTextSideInset: CGFloat = 80.0
private let teleprompterPointsPerSecond: CGFloat = 28.0
private let teleprompterSettleDelay: Double = 0.6

/// A damped spring that starts after `delay`, with the closed-form timing of a `CASpringAnimation` (mass 1, from rest).
struct ChatTeleprompterSpring {
    let response: Double
    let dampingRatio: Double
    let delay: Double

    /// The fraction of the way from start to end at `t` seconds after it starts (above 1 while it overshoots).
    func progress(at t: Double) -> Double {
        let angularFrequency = 2.0 * Double.pi / self.response
        let decay = self.dampingRatio * angularFrequency
        let dampedFrequency = angularFrequency * (1.0 - self.dampingRatio * self.dampingRatio).squareRoot()
        return 1.0 - exp(-decay * t) * (cos(dampedFrequency * t) + decay / dampedFrequency * sin(dampedFrequency * t))
    }

    /// When it first reaches `fraction` of the way.
    func time(toReach fraction: Double) -> Double {
        var t = 0.0
        while t < 2.0 && self.progress(at: t) < fraction {
            t += 0.001
        }
        return t
    }

    /// When it stays within 0.4% of its end: half a point over the surface's height.
    var settlingTime: Double {
        var t = 2.0
        while t > 0.0 && abs(self.progress(at: t) - 1.0) < 0.004 {
            t -= 0.001
        }
        return t
    }
}

/// Opening: wider first, then taller, each with a slight bounce (2.8% of the way at this damping).
private let teleprompterExpandWidthSpring = ChatTeleprompterSpring(response: 0.42, dampingRatio: 0.75, delay: 0.0)
private let teleprompterExpandHeightSpring = ChatTeleprompterSpring(response: 0.5, dampingRatio: 0.75, delay: 0.05)
/// Closing, after the script has faded: the same in reverse, shorter first, then narrower.
private let teleprompterCollapseHeightSpring = ChatTeleprompterSpring(response: 0.42, dampingRatio: 0.75, delay: 0.08)
private let teleprompterCollapseWidthSpring = ChatTeleprompterSpring(response: 0.5, dampingRatio: 0.75, delay: 0.13)
/// The script appears once the surface's height is this far open, rising from this far below its place.
private let teleprompterTextAppearFraction: Double = 0.6
private let teleprompterTextAppearOffset: CGFloat = 5.0
private let teleprompterTextDisappearDuration: Double = 0.1

/// Adds `animation` to start `delay` seconds after the transaction it is added in commits. A delay set as an absolute
/// `beginTime` counts from the call instead, and is used up while the main thread is held before the commit: the camera
/// screen presented together with the surface holds it for a few hundred milliseconds. A group without a `beginTime`
/// starts at the commit, and its child's `beginTime` is relative to it.
func teleprompterAddAnimation(_ animation: CAAnimation, to layer: CALayer, key: String, delay: Double) {
    let durationFactor = UIView.animationDurationFactor()
    guard delay > 0.0 else {
        animation.speed = Float(1.0 / durationFactor)
        layer.add(animation, forKey: key)
        return
    }
    animation.beginTime = delay
    animation.fillMode = .backwards
    animation.speed = 1.0
    let group = CAAnimationGroup()
    group.animations = [animation]
    group.duration = delay + animation.duration
    group.speed = Float(1.0 / durationFactor)
    group.timingFunction = CAMediaTimingFunction(name: .linear)
    layer.add(group, forKey: key)
}
private let teleprompterExpandedCornerRadius: CGFloat = 40.0
private let teleprompterBitmapMargin: CGFloat = 8.0
private let teleprompterGlyphMargin: CGFloat = 6.0
private let teleprompterInitialGlyphPoolSize: Int = 48
private let teleprompterAbsorbingSlotCount: Int = 2
private let teleprompterMaxGlyphDelay: CGFloat = 0.35
private let teleprompterMaxGlyphRotation: CGFloat = 25.0 * .pi / 180.0

/// The script, wrapped into visual lines that are drawn once each; once a line crosses the top of the reading zone,
/// its individual glyphs peel off along quadratic Bézier arcs into the Dynamic Island (vacuum effect).
private final class ChatTeleprompterTextView: UIView {
    private final class GlyphAsset {
        let size: CGSize
        let centerOffsetX: CGFloat
        let centerOffsetY: CGFloat
        let delay: CGFloat
        let sideNorm: CGFloat
        let sharpImage: CGImage
        let blurImage: CGImage

        init(size: CGSize, centerOffsetX: CGFloat, centerOffsetY: CGFloat, delay: CGFloat, sideNorm: CGFloat, sharpImage: CGImage, blurImage: CGImage) {
            self.size = size
            self.centerOffsetX = centerOffsetX
            self.centerOffsetY = centerOffsetY
            self.delay = delay
            self.sideNorm = sideNorm
            self.sharpImage = sharpImage
            self.blurImage = blurImage
        }
    }

    private final class LineAsset {
        let bitmapSize: CGSize
        let sharpImage: CGImage
        let line: CTLine
        let textOriginX: CGFloat
        let textOriginY: CGFloat
        let halfLineWidth: CGFloat
        private var cachedGlyphs: [GlyphAsset]?
        private var isPrewarmingGlyphs: Bool = false

        init(bitmapSize: CGSize, sharpImage: CGImage, line: CTLine, textOriginX: CGFloat, textOriginY: CGFloat, halfLineWidth: CGFloat) {
            self.bitmapSize = bitmapSize
            self.sharpImage = sharpImage
            self.line = line
            self.textOriginX = textOriginX
            self.textOriginY = textOriginY
            self.halfLineWidth = halfLineWidth
        }

        /// Pre-rasterizes glyphs on a background queue while the line is still in the reading zone, avoiding a main-thread
        /// frame hitch when the line crosses the top boundary.
        func prewarmGlyphsIfNeeded() {
            guard self.cachedGlyphs == nil, !self.isPrewarmingGlyphs else {
                return
            }
            self.isPrewarmingGlyphs = true
            let line = self.line
            let bitmapSize = self.bitmapSize
            let textOriginX = self.textOriginX
            let textOriginY = self.textOriginY
            let halfLineWidth = self.halfLineWidth
            let screenScale = UIScreenScale
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                let built = Self.buildGlyphs(
                    line: line,
                    bitmapSize: bitmapSize,
                    textOriginX: textOriginX,
                    textOriginY: textOriginY,
                    halfLineWidth: halfLineWidth,
                    screenScale: screenScale
                )
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.cachedGlyphs == nil else {
                        return
                    }
                    self.cachedGlyphs = built
                }
            }
        }

        /// Returns cached per-glyph bitmaps (or rasterizes synchronously as fallback during fast manual scrubbing).
        func glyphs() -> [GlyphAsset] {
            if let existing = self.cachedGlyphs {
                return existing
            }
            let built = Self.buildGlyphs(
                line: self.line,
                bitmapSize: self.bitmapSize,
                textOriginX: self.textOriginX,
                textOriginY: self.textOriginY,
                halfLineWidth: self.halfLineWidth,
                screenScale: UIScreenScale
            )
            self.cachedGlyphs = built
            return built
        }

        private static func buildGlyphs(
            line: CTLine,
            bitmapSize: CGSize,
            textOriginX: CGFloat,
            textOriginY: CGFloat,
            halfLineWidth: CGFloat,
            screenScale: CGFloat
        ) -> [GlyphAsset] {
            let runs = (CTLineGetGlyphRuns(line) as? [CTRun]) ?? []
            let blurRadius = max(1.0, (3.0 * screenScale).rounded())
            let halfBitmapW = bitmapSize.width * 0.5
            let halfBitmapH = bitmapSize.height * 0.5
            let denomHalfWidth = max(1.0, halfLineWidth)

            var result: [GlyphAsset] = []
            for run in runs {
                let glyphCount = CTRunGetGlyphCount(run)
                if glyphCount <= 0 {
                    continue
                }
                let attributes = CTRunGetAttributes(run) as NSDictionary
                guard let fontValue = attributes[kCTFontAttributeName as String] else {
                    continue
                }
                let runFont = fontValue as! CTFont

                var glyphs = Array(repeating: CGGlyph(0), count: glyphCount)
                var positions = Array(repeating: CGPoint(), count: glyphCount)
                var bboxes = Array(repeating: CGRect(), count: glyphCount)
                CTRunGetGlyphs(run, CFRange(location: 0, length: glyphCount), &glyphs)
                CTRunGetPositions(run, CFRange(location: 0, length: glyphCount), &positions)
                CTFontGetBoundingRectsForGlyphs(runFont, .default, glyphs, &bboxes, glyphCount)

                for i in 0 ..< glyphCount {
                    let bbox = bboxes[i]
                    if bbox.width < 0.25 || bbox.height < 0.25 {
                        continue
                    }
                    let pos = positions[i]
                    let glyphW = ceil(bbox.width) + teleprompterGlyphMargin * 2.0
                    let glyphH = ceil(bbox.height) + teleprompterGlyphMargin * 2.0
                    let glyphSize = CGSize(width: glyphW, height: glyphH)

                    let drawOriginX = glyphW * 0.5 - (bbox.minX + bbox.width * 0.5) - pos.x
                    let drawOriginY = glyphH * 0.5 + (bbox.minY + bbox.maxY) * 0.5 + pos.y

                    guard let sharpUIImage = generateImage(glyphSize, scale: screenScale, rotatedContext: { size, context in
                        context.clear(CGRect(origin: CGPoint(), size: size))
                        context.textMatrix = CGAffineTransform(scaleX: 1.0, y: -1.0)
                        context.textPosition = CGPoint(x: drawOriginX, y: drawOriginY)
                        CTRunDraw(run, context, CFRange(location: i, length: 1))
                    }), let sharpCGImage = sharpUIImage.cgImage else {
                        continue
                    }

                    let blurCGImage = blurredImage(sharpUIImage, radius: blurRadius)?.cgImage ?? sharpCGImage
                    let centerXInBitmap = textOriginX + pos.x + bbox.minX + bbox.width * 0.5
                    let centerYInBitmap = textOriginY - pos.y - (bbox.minY + bbox.maxY) * 0.5
                    let offsetX = centerXInBitmap - halfBitmapW
                    let offsetY = centerYInBitmap - halfBitmapH

                    let distNorm = min(1.0, abs(offsetX) / denomHalfWidth)
                    let delay = teleprompterMaxGlyphDelay * distNorm
                    // Left of center (offsetX < 0) tilts clockwise (+); right of center (offsetX > 0) tilts counter-clockwise (-).
                    let sideNorm = max(-1.0, min(1.0, -offsetX / denomHalfWidth))

                    result.append(GlyphAsset(
                        size: glyphSize,
                        centerOffsetX: offsetX,
                        centerOffsetY: offsetY,
                        delay: delay,
                        sideNorm: sideNorm,
                        sharpImage: sharpCGImage,
                        blurImage: blurCGImage
                    ))
                }
            }

            return result
        }
    }

    private final class PooledGlyphLayer {
        let rootLayer = CALayer()
        let sharpLayer = CALayer()
        let blurLayer = CALayer()

        init() {
            self.sharpLayer.contentsScale = UIScreenScale
            self.blurLayer.contentsScale = UIScreenScale
            self.rootLayer.addSublayer(self.sharpLayer)
            self.rootLayer.addSublayer(self.blurLayer)
            self.rootLayer.isHidden = true
        }
    }

    private final class AbsorbingLineSlot {
        let containerLayer = CALayer()
        private(set) var glyphLayers: [PooledGlyphLayer]
        var lineIndex: Int?

        init(initialPoolSize: Int) {
            var layers: [PooledGlyphLayer] = []
            layers.reserveCapacity(initialPoolSize)
            for _ in 0 ..< initialPoolSize {
                let item = PooledGlyphLayer()
                layers.append(item)
                self.containerLayer.addSublayer(item.rootLayer)
            }
            self.glyphLayers = layers
            self.containerLayer.isHidden = true
        }

        func ensureCapacity(_ count: Int) {
            while self.glyphLayers.count < count {
                let item = PooledGlyphLayer()
                self.glyphLayers.append(item)
                self.containerLayer.addSublayer(item.rootLayer)
            }
        }

        func resetBinding() {
            self.lineIndex = nil
            self.containerLayer.isHidden = true
        }
    }

    private let text: String
    private let maskLayer = CAGradientLayer()
    private let linesLayer = CALayer()
    /// Soft radial black darkening right beneath the Dynamic Island, matching DynamicIslandBlurNode's gradient cover.
    private let islandDarkenLayer = CALayer()

    private var lines: [CTLine] = []
    private var lineAssets: [Int: LineAsset] = [:]
    private var readingLineLayers: [Int: CALayer] = [:]
    private let absorbingSlots: [AbsorbingLineSlot]

    private var linesWidth: CGFloat?
    private var topInset: CGFloat = 0.0
    private var startsFromIsland: Bool = true

    private(set) var offset: CGFloat = 0.0

    init(text: String) {
        self.text = text

        var slots: [AbsorbingLineSlot] = []
        slots.reserveCapacity(teleprompterAbsorbingSlotCount)
        for _ in 0 ..< teleprompterAbsorbingSlotCount {
            slots.append(AbsorbingLineSlot(initialPoolSize: teleprompterInitialGlyphPoolSize))
        }
        self.absorbingSlots = slots

        super.init(frame: CGRect())

        self.isUserInteractionEnabled = false
        self.layer.addSublayer(self.linesLayer)
        for slot in self.absorbingSlots {
            self.linesLayer.addSublayer(slot.containerLayer)
        }

        self.islandDarkenLayer.contentsScale = UIScreenScale
        self.islandDarkenLayer.contents = Self.makeIslandDarkenImage()?.cgImage
        self.layer.addSublayer(self.islandDarkenLayer)

        self.maskLayer.colors = [
            UIColor(white: 1.0, alpha: 0.0).cgColor,
            UIColor(white: 1.0, alpha: 1.0).cgColor,
            UIColor(white: 1.0, alpha: 1.0).cgColor,
            UIColor(white: 1.0, alpha: 0.0).cgColor
        ]
        self.layer.mask = self.maskLayer
    }

    required init?(coder: NSCoder) {
        preconditionFailure()
    }

    /// Mirrors DynamicIslandBlurNode.gradientNode: radial black falloff centred below the island so glyphs darken into
    /// pure #000000 right as they enter the hardware cutout, without touching the active reading line below.
    private static func makeIslandDarkenImage() -> UIImage? {
        return generateImage(CGSize(width: 140.0, height: 64.0), rotatedContext: { size, context in
            let bounds = CGRect(origin: .zero, size: size)
            context.clear(bounds)

            var locations: [CGFloat] = [0.0, 0.78, 1.0]
            let colors: [CGColor] = [
                UIColor(rgb: 0x000000, alpha: 0.0).cgColor,
                UIColor(rgb: 0x000000, alpha: 0.0).cgColor,
                UIColor(rgb: 0x000000, alpha: 0.85).cgColor
            ]
            let colorSpace = CGColorSpaceCreateDeviceRGB()
            if let gradient = CGGradient(colorsSpace: colorSpace, colors: colors as CFArray, locations: &locations) {
                let center = CGPoint(x: size.width * 0.5, y: size.height + 26.0)
                context.drawRadialGradient(gradient, startCenter: center, startRadius: 0.0, endCenter: center, endRadius: 86.0, options: .drawsAfterEndLocation)
            }
        })
    }

    /// Top boundary of the reading zone: at or below this Y, lines sit completely flat and crisp.
    private var firstLineY: CGFloat {
        return self.topInset + 36.0
    }

    /// Bottom edge of the hardware Dynamic Island: glyphs finish vanishing as the line reaches here.
    private var islandBottomY: CGFloat {
        return self.topInset
    }

    var maximumOffset: CGFloat {
        return CGFloat(max(0, self.lines.count - 1)) * teleprompterLineHeight
    }

    func updateLayout(size: CGSize, topInset: CGFloat, fadeBottomY: CGFloat, startsFromIsland: Bool) {
        self.topInset = topInset
        self.startsFromIsland = startsFromIsland

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        self.linesLayer.frame = CGRect(origin: CGPoint(), size: size)
        self.maskLayer.frame = CGRect(origin: CGPoint(), size: size)
        let height = max(1.0, size.height)
        // Bottom fade reaches alpha 0 strictly above the bottom button row so text never clips between × and 1×.
        let fadeEnd = min(height, max(self.firstLineY + 12.0, fadeBottomY))
        let fadeStart = max(self.firstLineY + 8.0, fadeEnd - 24.0)
        if startsFromIsland {
            // Let flying glyphs converge to a point right below the Dynamic Island cutout before the top safety fade clips them.
            self.maskLayer.locations = [
                NSNumber(value: Double(max(0.0, (topInset - 14.0) / height))),
                NSNumber(value: Double(max(0.0, (topInset - 4.0) / height))),
                NSNumber(value: Double(fadeStart / height)),
                NSNumber(value: Double(fadeEnd / height))
            ]
            let darkenWidth: CGFloat = 140.0
            let darkenHeight: CGFloat = min(50.0, topInset + 14.0)
            self.islandDarkenLayer.isHidden = false
            self.islandDarkenLayer.frame = CGRect(x: floorToScreenPixels((size.width - darkenWidth) * 0.5), y: 0.0, width: darkenWidth, height: darkenHeight)
        } else {
            self.maskLayer.locations = [
                NSNumber(value: Double((topInset - 4.0) / height)),
                NSNumber(value: Double((topInset + 12.0) / height)),
                NSNumber(value: Double(fadeStart / height)),
                NSNumber(value: Double(fadeEnd / height))
            ]
            self.islandDarkenLayer.isHidden = true
        }
        CATransaction.commit()

        let width = max(1.0, size.width - teleprompterTextSideInset * 2.0)
        if self.linesWidth != width {
            self.linesWidth = width
            self.lines = self.makeLines(width: width)
            for (_, layer) in self.readingLineLayers {
                layer.removeFromSuperlayer()
            }
            self.readingLineLayers.removeAll()
            self.lineAssets.removeAll()
            for slot in self.absorbingSlots {
                slot.resetBinding()
            }
        }
        self.updateOffset(self.offset)
    }

    private func makeLines(width: CGFloat) -> [CTLine] {
        let attributedText = NSAttributedString(string: self.text, attributes: [
            NSAttributedString.Key.font: Font.medium(18.0),
            NSAttributedString.Key.foregroundColor: UIColor.white
        ])
        let string = attributedText.string as NSString
        let typesetter = CTTypesetterCreateWithAttributedString(attributedText)

        var lines: [CTLine] = []
        var index = 0
        while index < string.length {
            let count = max(1, CTTypesetterSuggestLineBreak(typesetter, index, Double(width)))
            lines.append(CTTypesetterCreateLine(typesetter, CFRange(location: index, length: count)))
            index += count
        }
        return lines
    }

    private func lineAsset(index: Int, width: CGFloat) -> LineAsset? {
        if let existing = self.lineAssets[index] {
            return existing
        }
        let line = self.lines[index]
        let bitmapSize = CGSize(width: width + teleprompterBitmapMargin * 2.0, height: teleprompterLineHeight + teleprompterBitmapMargin * 2.0)

        var ascent: CGFloat = 0.0
        var descent: CGFloat = 0.0
        let lineWidth = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, nil)) - CGFloat(CTLineGetTrailingWhitespaceWidth(line))
        let textOriginX = floorToScreenPixels((bitmapSize.width - lineWidth) * 0.5)
        let textOriginY = floorToScreenPixels((bitmapSize.height + ascent - descent) * 0.5)

        guard let sharpUIImage = generateImage(bitmapSize, rotatedContext: { size, context in
            context.clear(CGRect(origin: CGPoint(), size: size))
            context.textMatrix = CGAffineTransform(scaleX: 1.0, y: -1.0)
            context.textPosition = CGPoint(x: textOriginX, y: textOriginY)
            CTLineDraw(line, context)
        }), let sharpCGImage = sharpUIImage.cgImage else {
            return nil
        }

        let asset = LineAsset(
            bitmapSize: bitmapSize,
            sharpImage: sharpCGImage,
            line: line,
            textOriginX: textOriginX,
            textOriginY: textOriginY,
            halfLineWidth: max(1.0, lineWidth * 0.5)
        )
        self.lineAssets[index] = asset
        if self.startsFromIsland && !UIAccessibility.isReduceMotionEnabled {
            asset.prewarmGlyphsIfNeeded()
        }
        return asset
    }

    private func readingLayer(index: Int, asset: LineAsset) -> CALayer {
        if let existing = self.readingLineLayers[index] {
            return existing
        }
        let layer = CALayer()
        layer.contents = asset.sharpImage
        layer.contentsScale = UIScreenScale
        layer.bounds = CGRect(origin: CGPoint(), size: asset.bitmapSize)
        self.linesLayer.addSublayer(layer)
        self.readingLineLayers[index] = layer
        return layer
    }

    private func applyAbsorbingSlot(_ slot: AbsorbingLineSlot, index: Int, asset: LineAsset, progress p: CGFloat) {
        let glyphs = asset.glyphs()
        slot.ensureCapacity(glyphs.count)
        slot.containerLayer.isHidden = false
        slot.containerLayer.frame = self.bounds

        if slot.lineIndex != index {
            slot.lineIndex = index
            for i in 0 ..< slot.glyphLayers.count {
                let item = slot.glyphLayers[i]
                if i < glyphs.count {
                    let glyph = glyphs[i]
                    let bounds = CGRect(origin: CGPoint(), size: glyph.size)
                    item.rootLayer.isHidden = false
                    item.rootLayer.bounds = bounds
                    item.sharpLayer.frame = bounds
                    item.blurLayer.frame = bounds
                    item.sharpLayer.contents = glyph.sharpImage
                    item.blurLayer.contents = glyph.blurImage
                } else {
                    item.rootLayer.isHidden = true
                }
            }
        }

        let viewCenterX = self.bounds.width * 0.5
        let firstLineY = self.firstLineY
        let absorptionSpan = max(1.0, firstLineY - self.islandBottomY)
        let targetPoint = CGPoint(x: viewCenterX, y: max(4.0, self.topInset - 1.0))
        let invActiveSpan = 1.0 / (1.0 - teleprompterMaxGlyphDelay)

        for i in 0 ..< glyphs.count {
            let glyph = glyphs[i]
            let item = slot.glyphLayers[i]

            let startX = viewCenterX + glyph.centerOffsetX
            let scrollY = firstLineY - absorptionSpan * p + glyph.centerOffsetY
            let q = max(0.0, min(1.0, (p - glyph.delay) * invActiveSpan))

            if q <= 0.0 {
                // Waiting for the center-outward suction wave: ride the scroll naturally so spacing to the next line holds.
                item.rootLayer.position = CGPoint(x: startX, y: scrollY)
                item.rootLayer.transform = CATransform3DIdentity
                item.rootLayer.opacity = 1.0
                item.sharpLayer.opacity = 1.0
                item.blurLayer.opacity = 0.0
                continue
            }

            // Cubic ease-in vertical suction + stronger X convergence along the quadratic Bézier arc so all glyphs
            // visibly funnel into a single point right under the hardware Dynamic Island center before fading out.
            let e = q * q * q
            let oneMinusE = 1.0 - e
            let eX = pow(q, 1.85)
            let oneMinusEX = 1.0 - eX

            let p0 = CGPoint(x: startX, y: scrollY)
            // Control point sits above the glyph and slightly closer to the island center for an upward-inward arc.
            let p1 = CGPoint(
                x: p0.x + (targetPoint.x - p0.x) * 0.32,
                y: targetPoint.y + (p0.y - targetPoint.y) * 0.22
            )

            let posX = oneMinusEX * oneMinusEX * p0.x + 2.0 * oneMinusEX * eX * p1.x + eX * eX * targetPoint.x
            let posY = oneMinusE * oneMinusE * p0.y + 2.0 * oneMinusE * e * p1.y + e * e * targetPoint.y

            let scale = 1.0 - 0.8 * e
            let rotation = glyph.sideNorm * teleprompterMaxGlyphRotation * e

            // Alpha fades 1 → 0 in the last third of q, combined with DynamicIslandBlurNode-style darkening near the island.
            let alpha: CGFloat
            if q > 0.72 {
                let tail = (q - 0.72) / 0.28
                let smoothTail = tail * tail * (3.0 - 2.0 * tail)
                alpha = 1.0 - smoothTail
            } else {
                alpha = 1.0
            }
            let islandDarken = min(1.0, max(0.0, (q - 0.5) * 1.4))
            let combinedOpacity = max(0.0, alpha * (1.0 - islandDarken * 0.45))

            let blurT = Float(pow(q, 1.3))

            item.rootLayer.position = CGPoint(x: posX, y: posY)
            var transform = CGAffineTransform(rotationAngle: rotation)
            transform = transform.scaledBy(x: scale, y: scale)
            item.rootLayer.transform = CATransform3DMakeAffineTransform(transform)
            item.rootLayer.opacity = Float(combinedOpacity)
            item.sharpLayer.opacity = 1.0 - blurT
            item.blurLayer.opacity = blurT
        }
    }

    func updateOffset(_ offset: CGFloat) {
        self.offset = max(0.0, min(self.maximumOffset, offset))

        guard let width = self.linesWidth, !self.lines.isEmpty else {
            return
        }

        let firstLineY = self.firstLineY
        let islandBottomY = self.islandBottomY
        let absorptionZoneHeight = max(1.0, firstLineY - islandBottomY)
        let visibleMinY = islandBottomY
        let visibleMaxY = self.bounds.height + teleprompterLineHeight

        let minIndex = max(0, Int(((visibleMinY - firstLineY + self.offset) / teleprompterLineHeight).rounded(.down)))
        let maxIndex = min(self.lines.count - 1, Int(((visibleMaxY - firstLineY + self.offset) / teleprompterLineHeight).rounded(.up)))

        let useIslandAbsorption = self.startsFromIsland && !UIAccessibility.isReduceMotionEnabled

        CATransaction.begin()
        CATransaction.setDisableActions(true)

        for (index, layer) in self.readingLineLayers where index < minIndex || index > maxIndex {
            layer.removeFromSuperlayer()
            self.readingLineLayers.removeValue(forKey: index)
        }

        var absorbingQueue: [(index: Int, asset: LineAsset, y: CGFloat, progress: CGFloat)] = []

        if minIndex <= maxIndex {
            for index in minIndex ... maxIndex {
                let y = firstLineY + CGFloat(index) * teleprompterLineHeight - self.offset
                if y <= islandBottomY {
                    self.readingLineLayers[index]?.isHidden = true
                    continue
                }

                guard let asset = self.lineAsset(index: index, width: width) else {
                    continue
                }

                if y < firstLineY {
                    let p = max(0.0, min(1.0, (firstLineY - y) / absorptionZoneHeight))
                    if useIslandAbsorption && absorbingQueue.count < self.absorbingSlots.count {
                        self.readingLineLayers[index]?.isHidden = true
                        absorbingQueue.append((index: index, asset: asset, y: y, progress: p))
                    } else {
                        // Reduce Motion (or non-island fallback): simple fade out with zero distortion.
                        let layer = self.readingLayer(index: index, asset: asset)
                        let eased = p * p * (3.0 - 2.0 * p)
                        layer.isHidden = false
                        layer.position = CGPoint(x: self.bounds.width * 0.5, y: y)
                        layer.opacity = Float(1.0 - eased)
                        layer.transform = CATransform3DIdentity
                    }
                } else {
                    // Active reading line and everything below: completely flat and untouched.
                    let layer = self.readingLayer(index: index, asset: asset)
                    layer.isHidden = false
                    layer.position = CGPoint(x: self.bounds.width * 0.5, y: y)
                    layer.opacity = 1.0
                    layer.transform = CATransform3DIdentity
                }
            }
        }

        // Reuse slots attached to the same line index across frames so contentsRect/images stay bound without churn.
        var assignedSlotIndices = Set<Int>()
        var remainingItems: [(index: Int, asset: LineAsset, y: CGFloat, progress: CGFloat)] = []

        for item in absorbingQueue {
            if let existingSlotIndex = self.absorbingSlots.indices.first(where: { !assignedSlotIndices.contains($0) && self.absorbingSlots[$0].lineIndex == item.index }) {
                assignedSlotIndices.insert(existingSlotIndex)
                self.applyAbsorbingSlot(self.absorbingSlots[existingSlotIndex], index: item.index, asset: item.asset, progress: item.progress)
            } else {
                remainingItems.append(item)
            }
        }

        for item in remainingItems {
            if let freeSlotIndex = self.absorbingSlots.indices.first(where: { !assignedSlotIndices.contains($0) }) {
                assignedSlotIndices.insert(freeSlotIndex)
                self.applyAbsorbingSlot(self.absorbingSlots[freeSlotIndex], index: item.index, asset: item.asset, progress: item.progress)
            }
        }

        for slotIndex in self.absorbingSlots.indices where !assignedSlotIndices.contains(slotIndex) {
            self.absorbingSlots[slotIndex].containerLayer.isHidden = true
        }

        CATransaction.commit()
    }
}

/// The teleprompter: a black surface that grows out of the Dynamic Island and scrolls a script up into it.
final class ChatTeleprompterIslandNode: ASDisplayNode {
    private let shadowView: UIView
    private let surfaceView: UIView
    private let contentView: UIView
    private let gestureView: UIView
    private let textView: ChatTeleprompterTextView
    private let pauseIndicatorView: UIImageView
    private let closeButton: HighlightTrackingButtonNode
    private let speedButton: HighlightTrackingButtonNode

    private var geometry: ChatTeleprompterIslandGeometry?
    private(set) var isExpanded: Bool = false

    /// The expanded surface covers the status bar's row, which must be hidden meanwhile.
    var coversStatusBar: Bool {
        return self.geometry?.startsFromIsland ?? false
    }

    private var displayLink: SharedDisplayLinkDriver.Link?
    private var isPaused: Bool = false
    private var isDragging: Bool = false
    private var scrollStartTimestamp: Double = 0.0
    private var pendingScrollStartDelay: Double?
    private var speedFactor: CGFloat = 1.0
    /// 0 stopped, 1 at full speed: eased, so that pausing and resuming never jerk the text.
    private var motionFraction: CGFloat = 0.0

    private var impactFeedback: HapticFeedback?

    var closePressed: (() -> Void)?

    init(text: String, strings: PresentationStrings) {
        self.shadowView = UIView()
        self.surfaceView = UIView()
        self.contentView = UIView()
        self.gestureView = UIView()
        self.textView = ChatTeleprompterTextView(text: text)
        self.pauseIndicatorView = UIImageView()
        self.closeButton = HighlightTrackingButtonNode()
        self.speedButton = HighlightTrackingButtonNode()

        super.init()

        self.shadowView.isUserInteractionEnabled = false
        self.shadowView.backgroundColor = .black
        self.shadowView.layer.cornerCurve = .continuous
        self.shadowView.layer.shadowColor = UIColor.black.cgColor
        self.shadowView.layer.shadowOpacity = 0.0
        self.shadowView.layer.shadowRadius = 16.0
        self.shadowView.layer.shadowOffset = CGSize(width: 0.0, height: 4.0)

        // Assigned backgrounds: a layer that renders nothing receives no real touches.
        self.surfaceView.backgroundColor = .black
        self.surfaceView.layer.cornerCurve = .continuous
        self.surfaceView.clipsToBounds = true
        self.gestureView.backgroundColor = .black

        self.contentView.alpha = 0.0

        let buttonColor = UIColor(white: 1.0, alpha: 0.14)

        self.pauseIndicatorView.alpha = 0.0
        self.pauseIndicatorView.isUserInteractionEnabled = false
        self.pauseIndicatorView.image = generateImage(CGSize(width: teleprompterSpeedButtonWidth, height: teleprompterButtonHeight), rotatedContext: { size, context in
            context.clear(CGRect(origin: CGPoint(), size: size))
            context.setFillColor(buttonColor.cgColor)
            context.addPath(UIBezierPath(roundedRect: CGRect(origin: CGPoint(), size: size), cornerRadius: size.height * 0.5).cgPath)
            context.fillPath()
            context.setFillColor(UIColor(white: 1.0, alpha: 0.85).cgColor)
            let barWidth: CGFloat = 2.6
            let barHeight: CGFloat = 10.5
            let barGap: CGFloat = 3.2
            let startX = (size.width - (barWidth * 2.0 + barGap)) * 0.5
            let startY = (size.height - barHeight) * 0.5
            for x in [startX, startX + barWidth + barGap] {
                context.addPath(UIBezierPath(roundedRect: CGRect(x: x, y: startY, width: barWidth, height: barHeight), cornerRadius: 1.2).cgPath)
            }
            context.fillPath()
        })

        self.closeButton.setImage(generateImage(CGSize(width: teleprompterButtonHeight, height: teleprompterButtonHeight), rotatedContext: { size, context in
            context.clear(CGRect(origin: CGPoint(), size: size))
            context.setFillColor(buttonColor.cgColor)
            context.fillEllipse(in: CGRect(origin: CGPoint(), size: size))
            context.setStrokeColor(UIColor(white: 1.0, alpha: 0.8).cgColor)
            context.setLineWidth(1.66)
            context.setLineCap(.round)
            context.move(to: CGPoint(x: 10.0, y: 10.0))
            context.addLine(to: CGPoint(x: 18.0, y: 18.0))
            context.move(to: CGPoint(x: 18.0, y: 10.0))
            context.addLine(to: CGPoint(x: 10.0, y: 18.0))
            context.strokePath()
        }), for: [])
        self.closeButton.accessibilityLabel = strings.Common_Close
        self.closeButton.hitTestSlop = UIEdgeInsets(top: -8.0, left: -8.0, bottom: -8.0, right: -8.0)

        self.speedButton.setBackgroundImage(generateStretchableFilledCircleImage(diameter: teleprompterButtonHeight, color: buttonColor), for: [])
        self.speedButton.hitTestSlop = UIEdgeInsets(top: -8.0, left: -8.0, bottom: -8.0, right: -8.0)
        self.updateSpeedTitle()

        for button in [self.closeButton, self.speedButton] {
            button.highligthedChanged = { [weak button] highlighted in
                guard let button else {
                    return
                }
                if highlighted {
                    button.layer.removeAnimation(forKey: "opacity")
                    button.alpha = 0.4
                } else {
                    button.alpha = 1.0
                    button.layer.animateAlpha(from: 0.4, to: 1.0, duration: 0.2)
                }
            }
        }
        self.closeButton.addTarget(self, action: #selector(self.closeButtonPressed), forControlEvents: .touchUpInside)
        self.speedButton.addTarget(self, action: #selector(self.speedButtonPressed), forControlEvents: .touchUpInside)
    }

    deinit {
        self.displayLink?.invalidate()
    }

    override func didLoad() {
        super.didLoad()

        self.view.addSubview(self.shadowView)
        self.view.addSubview(self.surfaceView)
        self.surfaceView.addSubview(self.contentView)
        self.contentView.addSubview(self.gestureView)
        self.contentView.addSubview(self.textView)
        self.contentView.addSubview(self.pauseIndicatorView)
        self.contentView.addSubview(self.closeButton.view)
        self.contentView.addSubview(self.speedButton.view)

        self.gestureView.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(self.tapGesture(_:))))
        let panRecognizer = UIPanGestureRecognizer(target: self, action: #selector(self.panGesture(_:)))
        panRecognizer.maximumNumberOfTouches = 1
        self.gestureView.addGestureRecognizer(panRecognizer)
    }

    /// Only the surface takes touches; everything else on the screen stays with the recording controls.
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard self.isExpanded, self.surfaceView.frame.contains(point) else {
            return nil
        }
        return super.hitTest(point, with: event)
    }

    func updateLayout(layout: ContainerViewLayout, transition: ContainedViewLayoutTransition) {
        let geometry = ChatTeleprompterIslandGeometry(layout: layout)
        if self.geometry == geometry {
            return
        }
        self.geometry = geometry

        self.applySurfaceFrame(geometry: geometry, transition: transition)

        // Laid out at its expanded size once; the surface's morph only clips it.
        let contentSize = geometry.expandedFrame.size
        let scriptSize = CGSize(width: contentSize.width, height: geometry.scriptHeight)
        let buttonY = contentSize.height - teleprompterButtonInset - teleprompterButtonHeight
        self.contentView.bounds = CGRect(origin: CGPoint(), size: contentSize)
        self.gestureView.frame = CGRect(origin: CGPoint(), size: contentSize)
        self.textView.frame = CGRect(origin: CGPoint(), size: scriptSize)
        self.textView.updateLayout(size: scriptSize, topInset: geometry.contentTopInset, fadeBottomY: buttonY - 4.0, startsFromIsland: geometry.startsFromIsland)

        let speedButtonFrame = CGRect(x: contentSize.width - teleprompterButtonInset - teleprompterSpeedButtonWidth, y: buttonY, width: teleprompterSpeedButtonWidth, height: teleprompterButtonHeight)
        self.closeButton.frame = CGRect(x: teleprompterButtonInset, y: buttonY, width: teleprompterButtonHeight, height: teleprompterButtonHeight)
        self.speedButton.frame = speedButtonFrame
        self.pauseIndicatorView.frame = speedButtonFrame
    }

    private func surfaceCornerRadius(geometry: ChatTeleprompterIslandGeometry) -> CGFloat {
        if !self.isExpanded && geometry.startsFromIsland {
            return geometry.collapsedFrame.height * 0.5
        }
        return teleprompterExpandedCornerRadius
    }

    private func applySurfaceFrame(geometry: ChatTeleprompterIslandGeometry, transition: ContainedViewLayoutTransition) {
        let frame = self.isExpanded ? geometry.expandedFrame : geometry.collapsedFrame
        let cornerRadius = self.surfaceCornerRadius(geometry: geometry)
        for view in [self.shadowView, self.surfaceView] {
            transition.updateFrame(view: view, frame: frame)
            transition.updateCornerRadius(layer: view.layer, cornerRadius: cornerRadius)
        }
        // The content hangs from the surface's top edge, centered, at every size of the surface.
        transition.updatePosition(layer: self.contentView.layer, position: CGPoint(x: frame.width * 0.5, y: geometry.expandedFrame.height * 0.5))
    }

    /// Grows out of the island, wider first and then taller, with a slight bounce; the script fades in once the
    /// surface is most of the way open and starts scrolling once it has settled.
    func expand() {
        guard !self.isExpanded, let geometry = self.geometry else {
            return
        }
        self.isExpanded = true

        let widthSpring = teleprompterExpandWidthSpring
        let heightSpring = teleprompterExpandHeightSpring
        self.morph(geometry: geometry, widthSpring: widthSpring, heightSpring: heightSpring, cutAtArrival: false, completion: nil)
        self.animateShadowOpacity(to: 0.25, duration: 0.3)

        let textDelay = heightSpring.delay + heightSpring.time(toReach: teleprompterTextAppearFraction)
        let contentLayer = self.contentView.layer
        let contentAlpha = CGFloat(contentLayer.presentation()?.opacity ?? 0.0)
        contentLayer.removeAnimation(forKey: "opacity")
        self.contentView.alpha = 1.0
        let fadeIn = CABasicAnimation(keyPath: "opacity")
        fadeIn.fromValue = contentAlpha as NSNumber
        fadeIn.toValue = 1.0 as NSNumber
        fadeIn.duration = 0.2
        fadeIn.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        teleprompterAddAnimation(fadeIn, to: contentLayer, key: "opacity", delay: textDelay)
        let rise = CABasicAnimation(keyPath: "position.y")
        rise.fromValue = teleprompterTextAppearOffset as NSNumber
        rise.toValue = 0.0 as NSNumber
        rise.duration = 0.28
        rise.isAdditive = true
        rise.timingFunction = CAMediaTimingFunction(name: .easeOut)
        teleprompterAddAnimation(rise, to: contentLayer, key: "teleprompterRise", delay: textDelay)

        self.motionFraction = 0.0
        // Counted from the first frame drawn after this call, as the animations above are: the screen presented with the
        // surface can hold the main thread for a few hundred milliseconds before the transaction commits.
        self.scrollStartTimestamp = .greatestFiniteMagnitude
        self.pendingScrollStartDelay = heightSpring.delay + heightSpring.settlingTime + teleprompterSettleDelay
        let displayLink = SharedDisplayLinkDriver.shared.add(framesPerSecond: .max, { [weak self] duration in
            self?.advance(duration: duration)
        })
        self.displayLink = displayLink
    }

    /// Returns into the island: the script fades out first, then the surface springs back, shorter first and then
    /// narrower. The script's position is kept, so a later `expand` continues from it.
    func collapse(completion: @escaping () -> Void) {
        guard self.isExpanded, let geometry = self.geometry else {
            completion()
            return
        }
        self.isExpanded = false
        self.displayLink?.invalidate()
        self.displayLink = nil

        let contentAlpha = CGFloat(self.contentView.layer.presentation()?.opacity ?? self.contentView.layer.opacity)
        self.contentView.alpha = 0.0
        self.contentView.layer.animateAlpha(from: contentAlpha, to: 0.0, duration: teleprompterTextDisappearDuration)

        self.animateShadowOpacity(to: 0.0, duration: 0.25)
        // Each axis stops when it first reaches the island: its bounce would be smaller than the island and hidden by it.
        self.morph(geometry: geometry, widthSpring: teleprompterCollapseWidthSpring, heightSpring: teleprompterCollapseHeightSpring, cutAtArrival: true, completion: { [weak self] in
            guard let self, !self.isExpanded else {
                return
            }
            completion()
        })
    }

    private func animateShadowOpacity(to opacity: Float, duration: Double) {
        let layer = self.shadowView.layer
        let previousOpacity = layer.presentation()?.shadowOpacity ?? layer.shadowOpacity
        layer.shadowOpacity = opacity
        layer.animate(from: previousOpacity as NSNumber, to: opacity as NSNumber, keyPath: "shadowOpacity", timingFunction: CAMediaTimingFunctionName.easeInEaseOut.rawValue, duration: duration)
    }

    /// Springs the surface to its current state from wherever it is drawn now: its width and horizontal position on one
    /// spring, its height, vertical position and corners on another. The top edge stays where it is, since the
    /// vertical position moves by half the height.
    private func morph(geometry: ChatTeleprompterIslandGeometry, widthSpring: ChatTeleprompterSpring, heightSpring: ChatTeleprompterSpring, cutAtArrival: Bool, completion: (() -> Void)?) {
        struct Values {
            let position: CGPoint
            let size: CGSize
            let cornerRadius: CGFloat

            init(layer: CALayer) {
                self.position = layer.position
                self.size = layer.bounds.size
                self.cornerRadius = layer.cornerRadius
            }
        }

        let surfaceLayers = [self.shadowView.layer, self.surfaceView.layer]
        let previousValues = surfaceLayers.map { Values(layer: $0.presentation() ?? $0) }
        let contentLayer = self.contentView.layer
        let previousContentPosition = (contentLayer.presentation() ?? contentLayer).position

        self.applySurfaceFrame(geometry: geometry, transition: .immediate)

        func animate(layer: CALayer, keyPath: String, from: CGFloat, to: CGFloat, spring: ChatTeleprompterSpring) {
            let angularFrequency = 2.0 * Double.pi / spring.response
            let animation = CASpringAnimation(keyPath: keyPath)
            animation.mass = 1.0
            animation.stiffness = CGFloat(angularFrequency * angularFrequency)
            animation.damping = CGFloat(2.0 * spring.dampingRatio * angularFrequency)
            animation.duration = cutAtArrival ? spring.time(toReach: 1.0) : animation.settlingDuration
            animation.fromValue = from as NSNumber
            animation.toValue = to as NSNumber
            teleprompterAddAnimation(animation, to: layer, key: keyPath, delay: spring.delay)
        }

        CATransaction.begin()
        if let completion {
            CATransaction.setCompletionBlock(completion)
        }
        for (layer, previous) in zip(surfaceLayers, previousValues) {
            layer.removeAnimation(forKey: "position")
            layer.removeAnimation(forKey: "bounds")
            let current = Values(layer: layer)
            animate(layer: layer, keyPath: "bounds.size.width", from: previous.size.width, to: current.size.width, spring: widthSpring)
            animate(layer: layer, keyPath: "position.x", from: previous.position.x, to: current.position.x, spring: widthSpring)
            animate(layer: layer, keyPath: "bounds.size.height", from: previous.size.height, to: current.size.height, spring: heightSpring)
            animate(layer: layer, keyPath: "position.y", from: previous.position.y, to: current.position.y, spring: heightSpring)
            animate(layer: layer, keyPath: "cornerRadius", from: previous.cornerRadius, to: current.cornerRadius, spring: heightSpring)
        }
        contentLayer.removeAnimation(forKey: "position")
        animate(layer: contentLayer, keyPath: "position.x", from: previousContentPosition.x, to: contentLayer.position.x, spring: widthSpring)
        animate(layer: contentLayer, keyPath: "position.y", from: previousContentPosition.y, to: contentLayer.position.y, spring: heightSpring)
        CATransaction.commit()
    }

    private func advance(duration: CGFloat) {
        if let pendingScrollStartDelay = self.pendingScrollStartDelay {
            self.pendingScrollStartDelay = nil
            self.scrollStartTimestamp = CACurrentMediaTime() + pendingScrollStartDelay * UIView.animationDurationFactor()
        }
        let isMoving = !self.isPaused && !self.isDragging && CACurrentMediaTime() >= self.scrollStartTimestamp
        if self.isDragging {
            self.motionFraction = 0.0
            return
        }

        // A late frame must not make the text leap.
        let duration = min(duration, 1.0 / 20.0)
        let target: CGFloat = isMoving ? 1.0 : 0.0
        self.motionFraction += (target - self.motionFraction) * min(1.0, duration * 7.0)
        if !isMoving && self.motionFraction < 0.01 {
            self.motionFraction = 0.0
            return
        }
        if self.textView.offset < self.textView.maximumOffset {
            self.textView.updateOffset(self.textView.offset + teleprompterPointsPerSecond * self.speedFactor * self.motionFraction * duration)
        }
    }

    private func impact(_ style: ImpactHapticFeedbackStyle) {
        let feedback: HapticFeedback
        if let current = self.impactFeedback {
            feedback = current
        } else {
            feedback = HapticFeedback()
            self.impactFeedback = feedback
        }
        feedback.impact(style)
    }

    @objc private func tapGesture(_ recognizer: UITapGestureRecognizer) {
        guard case .ended = recognizer.state else {
            return
        }
        self.setPaused(!self.isPaused)
    }

    private func setPaused(_ paused: Bool) {
        self.isPaused = paused
        self.impact(.light)

        self.speedButton.isUserInteractionEnabled = !paused

        let targetTextAlpha: CGFloat = paused ? 0.5 : 1.0
        let previousTextAlpha = CGFloat(self.textView.layer.presentation()?.opacity ?? self.textView.layer.opacity)
        self.textView.layer.removeAnimation(forKey: "opacity")
        self.textView.alpha = targetTextAlpha
        self.textView.layer.animateAlpha(from: previousTextAlpha, to: targetTextAlpha, duration: 0.2)

        let targetPauseAlpha: CGFloat = paused ? 1.0 : 0.0
        let previousPauseAlpha = CGFloat(self.pauseIndicatorView.layer.presentation()?.opacity ?? self.pauseIndicatorView.layer.opacity)
        self.pauseIndicatorView.layer.removeAnimation(forKey: "opacity")
        self.pauseIndicatorView.alpha = targetPauseAlpha
        self.pauseIndicatorView.layer.animateAlpha(from: previousPauseAlpha, to: targetPauseAlpha, duration: 0.2)

        let targetSpeedAlpha: CGFloat = paused ? 0.0 : 1.0
        let previousSpeedAlpha = CGFloat(self.speedButton.layer.presentation()?.opacity ?? self.speedButton.layer.opacity)
        self.speedButton.layer.removeAnimation(forKey: "opacity")
        self.speedButton.alpha = targetSpeedAlpha
        self.speedButton.layer.animateAlpha(from: previousSpeedAlpha, to: targetSpeedAlpha, duration: 0.2)
    }

    @objc private func panGesture(_ recognizer: UIPanGestureRecognizer) {
        switch recognizer.state {
        case .began:
            self.isDragging = true
            recognizer.setTranslation(CGPoint(), in: self.gestureView)
        case .changed:
            let translation = recognizer.translation(in: self.gestureView)
            recognizer.setTranslation(CGPoint(), in: self.gestureView)
            self.textView.updateOffset(self.textView.offset - translation.y)
        case .ended, .cancelled, .failed:
            self.isDragging = false
        default:
            break
        }
    }

    @objc private func closeButtonPressed() {
        self.closePressed?()
    }

    @objc private func speedButtonPressed() {
        self.speedFactor = self.speedFactor == 1.0 ? 1.5 : 1.0
        self.updateSpeedTitle()
        self.impact(.light)
    }

    private func updateSpeedTitle() {
        self.speedButton.setTitle(self.speedFactor == 1.0 ? "1×" : "1.5×", with: Font.semibold(13.0), with: UIColor(white: 1.0, alpha: 0.8), for: [])
    }
}
