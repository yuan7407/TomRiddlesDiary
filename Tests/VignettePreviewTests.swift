//
//  VignettePreviewTests.swift
//  测试目标：把 10 个小画真的渲染成图（计划 V1/V3，2026-12-15，决策 99）：每个小画按 App 里的大小、走和他写字同一条
//  手绘化（`StrokePipeline`，参考尺度 = 字高）画在纸上；外加一张「一段回应 + 边上的小画」在 Duo 内屏对开上的合成图。
//  断言图上有墨；设了 `PREVIEW_DIR` 就写 C-01-雨.png … C-10-坩埚.png 与 C-reply-with-vignette.png 给用户看。
//
//  测得到：每个小画都画出了墨、合成图里小画真的在回应边上。测不到：一眼认不认得出、逐笔长出来好不好看——
//  那只能人看 PNG 和真机（同 `ReplayRenderTests` 文件头说的边界）。PNG 写在 git 忽略的运行目录里，不入库。
//
import SwiftUI
@testable import TomRiddlesDiary
import XCTest

nonisolated final class VignettePreviewTests: XCTestCase {
    private let inner = SpreadGeometry(bounds: PageRegion(left: 0, top: 0, width: 951, height: 669),
                                       fold: PageRegion(left: 455.5, top: 0, width: 40, height: 669))

    private struct Pixels {
        let gray: [UInt8]
        var dark: Int { gray.count { $0 < 120 } }
    }

    @MainActor
    private func render<V: View>(_ view: V, size: CGSize, scale: Double, name: String) throws -> Pixels {
        // 白底：透明底换成灰度时会被当成黑墨。
        let renderer = ImageRenderer(content: view.frame(width: size.width, height: size.height, alignment: .topLeading).background(.white))
        renderer.scale = scale
        let image = try XCTUnwrap(renderer.uiImage, "ImageRenderer 没给出图")
        if let folder = ProcessInfo.processInfo.environment["PREVIEW_DIR"] {
            try XCTUnwrap(image.pngData()).write(to: URL(fileURLWithPath: folder).appendingPathComponent(name))
        }
        let cg = try XCTUnwrap(image.cgImage)
        var gray = [UInt8](repeating: 0, count: cg.width * cg.height)
        let context = try XCTUnwrap(CGContext(data: &gray, width: cg.width, height: cg.height, bitsPerComponent: 8,
                                              bytesPerRow: cg.width, space: CGColorSpaceCreateDeviceGray(),
                                              bitmapInfo: CGImageAlphaInfo.none.rawValue))
        context.draw(cg, in: CGRect(x: 0, y: 0, width: cg.width, height: cg.height))
        return Pixels(gray: gray)
    }

    /// 每个小画单独一张：按一段 15 字回应的字号（内屏）算出 App 里的方框大小，放大 5 倍渲染看清笔画。
    @MainActor
    func testEachVignette() throws {
        let catalog = try VignetteCatalog.bundled()
        let glyph = ReplyComposer.baseGlyphSize(characterCount: 15) * PaperLook.pointsPerPrototypeUnit
        let side = glyph * VignetteLook.sizeInGlyphs
        let margin = glyph * VignetteLook.gapInGlyphs
        let size = CGSize(width: side + 2 * margin, height: side + 2 * margin)
        let paper = SpreadGeometry(bounds: PageRegion(left: 0, top: 0, width: size.width, height: size.height), fold: nil)
        for (index, label) in catalog.labels.enumerated() {
            let drawing = try XCTUnwrap(catalog.drawing(for: label))
            let box = PageRegion(left: margin, top: margin, width: side, height: side)
            let sequence = StrokePipeline().process(
                drawing.polylines(in: box, spacing: side * VignetteLook.drawingSpacingRatio),
                // 和 `ReplyComposer.finish` 一样：手感量以这段字的字高为尺（决策 25）。
                configuration: HandwritingFeel.humanizerConfiguration(referenceScale: glyph),
                seed: HandwritingFeel.defaultSeed
            )
            let view = ZStack(alignment: .topLeading) {
                PaperBackground(spread: paper)
                HandwritingReplayView(sequence: sequence, playback: .finished)
            }
            let name = String(format: "C-%02d-%@.png", index + 1, label)
            let pixels = try render(view, size: size, scale: 5, name: name)
            XCTAssertGreaterThan(pixels.dark, 300, "「\(label)」没有画出墨")
        }
    }

    /// 合成图：你在左页写了「今天又下雨了」（已被纸喝下去），他在右页回一句，边上画一朵下雨的云。
    @MainActor
    func testReplyWithVignetteOnTheSpread() throws {
        let columns = try XCTUnwrap(ReplyComposer.facingColumns(spread: inner, safeTop: 0, safeBottom: 34, safeTrailing: 84))
        let map = PageInkMap(page: inner.bounds, resolution: PageInkMap.Resolution(
            glyphHeight: HandwritingFeel.referenceGlyphHeightInPoints, lineSpacingRatio: PageAppearance.lineSpacingRatio
        ))
        let reply = try ReplyComposer.forSoul().composeAcrossSpine(
            "雨落在哪儿？窗外，还是你心里？", facing: PageRegion(left: 90, top: 180, width: 260, height: 60),
            columns: columns, on: map, seed: HandwritingFeel.defaultSeed,
            vignette: try XCTUnwrap(try VignetteCatalog.bundled().drawing(for: "雨"))
        )
        XCTAssertNotNil(reply.vignetteRegion, "空的右页上应该放得下小画")
        let view = ZStack(alignment: .topLeading) {
            PaperBackground(spread: inner)
            PageFurniture(spread: inner, leafNumber: 3, dateLine: "十二月十五日　星期二",
                          safe: EdgeInsets(top: 0, leading: 0, bottom: 34, trailing: 84))
            HandwritingReplayView(sequence: reply.sequence, playback: .finished)
        }
        let pixels = try render(view, size: CGSize(width: 951, height: 669), scale: 2, name: "C-reply-with-vignette.png")
        XCTAssertGreaterThan(pixels.dark, 1_000, "纸上应该有他的字和小画")
    }
}
