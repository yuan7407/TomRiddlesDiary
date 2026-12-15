//
//  PensieveButton.swift
//  模块：Features/Pensieve（冥想盆，计划 Q2，2026-12-15，决策 96：「纸上零按钮」的用户例外）
//
//  文件职责：左下角的冥想盆按钮——一只浅浅的石盆，里面几缕银白，像液体又像气体（用户原话）。
//
//  ── 为什么用他的笔画，而不是一张图片 ──
//  用户要「全部手绘、与纸上的墨一致」。盆的轮廓存成按笔顺的点（`Sources/Resources/Pensieve.json`，格式见 `UnitDrawing`），
//  走和他写字同一条手绘化（`StrokePipeline`）再用 `HandwritingReplayView(.finished)` 画——同一支笔、同一种墨。
//  银色几缕不是墨，用银色细线另画（`PensieveLook.silver`）。
//
//  ── 为什么不和书写冲突 ──
//  按钮整个落在左下角的页边距里（`PensieveLook.buttonFrame`），不和可书写区域、他的两栏、左页页码相交（`PensieveTests` 守着）。
//  它在画布之上，点在它上面的那一下由按钮接住，不会落墨。
//
//  资源读不出来是打包错误：DEBUG 里直接停住；Release 里如实印一个「冥想盆」三个字的按钮，仍然点得开，不装作有图。
//
import SwiftUI

/// 盆与银色几缕两幅小画。
nonisolated struct PensieveDrawings: Decodable, Equatable, Sendable {
    let basin: UnitDrawing
    let memory: UnitDrawing

    static func bundled(in bundle: Bundle = .main) throws -> PensieveDrawings {
        guard let url = bundle.url(forResource: "Pensieve", withExtension: "json") else {
            throw CocoaError(.fileNoSuchFile)
        }
        return try JSONDecoder().decode(PensieveDrawings.self, from: Data(contentsOf: url))
    }

    /// 包里的那一份。只读一次。
    static let loaded: Result<PensieveDrawings, Error> = Result { try bundled() }
}

/// 冥想盆的样子（按钮里画它，关回时也是同一个）。
struct PensieveIcon: View {
    let side: Double

    /// 手绘化过的盆与放好的银色几缕。同一个边长只算一次：按钮随纸上的每次变化重画，手绘化没必要跟着重跑。
    private struct Art {
        let basin: StrokeSequence
        let memory: [Polyline]
    }

    private static var cache: [Double: Art] = [:]

    private static func art(side: Double, drawings: PensieveDrawings) -> Art {
        if let cached = cache[side] { return cached }
        let box = PageRegion(left: 0, top: 0, width: side, height: side)
        let spacing = side * PensieveLook.drawingSpacingRatio
        let basin = StrokePipeline().process(
            drawings.basin.polylines(in: box, spacing: spacing),
            // 手感量都是「字高的比例」（决策 25）：盆有一个字那么大，就按它的边长当字高。
            configuration: HandwritingFeel.humanizerConfiguration(referenceScale: side),
            seed: HandwritingFeel.defaultSeed
        )
        let art = Art(basin: basin, memory: drawings.memory.polylines(in: box, spacing: spacing))
        cache[side] = art
        return art
    }

    var body: some View {
        switch PensieveDrawings.loaded {
        case .success(let drawings):
            // 放大来画、再缩回（线才不会糊成一团，见 `PensieveLook.iconDrawScale`）。
            let drawn = side * PensieveLook.iconDrawScale
            let art = Self.art(side: drawn, drawings: drawings)
            ZStack {
                Canvas { context, _ in
                    let tint = PensieveLook.silver
                    let color = Color(.sRGB, red: tint.red, green: tint.green, blue: tint.blue, opacity: PensieveLook.silverAlpha)
                    for line in art.memory {
                        guard let first = line.points.first else { continue }
                        var path = Path()
                        path.move(to: CGPoint(x: first.x, y: first.y))
                        for point in line.points.dropFirst() { path.addLine(to: CGPoint(x: point.x, y: point.y)) }
                        context.stroke(path, with: .color(color),
                                       style: StrokeStyle(lineWidth: PensieveLook.silverLineWidth * PensieveLook.iconDrawScale,
                                                          lineCap: .round, lineJoin: .round))
                    }
                }
                HandwritingReplayView(sequence: art.basin, playback: .finished)
            }
            .frame(width: drawn, height: drawn)
            .scaleEffect(1 / PensieveLook.iconDrawScale)
            .frame(width: side, height: side)
            .accessibilityHidden(true)
        case .failure:
            PrintedNotice(text: PensieveLook.accessibilityLabel)
                .fixedSize()
                .onAppear { assertionFailure("── 冥想盆 ── 包里读不出 Pensieve.json") }
        }
    }
}

/// 左下角的按钮。点一下开，开着再点一下关。
struct PensieveButton: View {
    let side: Double
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            PensieveIcon(side: side)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .frame(width: side, height: side)
        .accessibilityLabel(PensieveLook.accessibilityLabel)
    }
}
