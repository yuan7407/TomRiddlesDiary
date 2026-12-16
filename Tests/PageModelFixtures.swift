//
//  PageModelFixtures.swift
//  模块：Tests（页面模型层测试共用的夹具）
//
//  文件职责：给要走完「落笔 → 成页 → 问魂 → 写上纸」这条链的测试提供同一套假识别器、快触发器、
//  按折线造笔迹、轮询等待、装好页面尺寸的模型。
//
//  为什么新建而不是改 `OracleLoopTests` 的私有夹具（2026-12-15，R4 起）：B（涂鸦）、D（冥想盆）、C（小画）
//  三块都要用，各抄一份迟早不一致；而 OracleLoopTests 等旧测试的私有夹具一动就会和并行分支冲突，所以原样留着。
//  收在 `PageModelFixtures` 名下，不和各测试类里同名的私有类型撞名。
//  2026-12-16 合进上架就绪：没同意时一个请求都不发，这里造的模型一律带已同意的内存记忆。
//
import Foundation
import PencilKit
@testable import TomRiddlesDiary
import XCTest

nonisolated enum PageModelFixtures {
    /// 固定返回一句话的假识别器。真识别器读不出合成笔画，用它才能走到问魂那一环。
    struct StubReader: HandwritingReading {
        let text: String?
        func recognize(_ drawing: PKDrawing) async -> HandwritingRecognition {
            HandwritingRecognition(
                text: text,
                availability: RecognitionAvailability(
                    requested: [Locale.Language(identifier: "zh-Hans")],
                    active: [Locale.Language(identifier: "zh-Hans")],
                    unavailable: [],
                    systemProvidesRecognition: true
                )
            )
        }
    }

    /// 可书写区域。和 OracleLoopTests 同一块，回应落点断言按它算。
    static let pageArea = PageRegion(left: 40, top: 40, width: 900, height: 1_100)

    /// 快到几乎立刻成页的触发器，免得测试等真实阈值。
    static var fastTrigger: PageCommitTrigger {
        PageCommitTrigger(configuration: PageCommitConfiguration(
            pauseMultiplier: 2,
            shortestWait: 0.4,
            longestWait: 0.6,
            terminalPunctuationRatio: 1,
            hoverGrace: 0,
            hintFraction: 0.5
        ))
    }

    /// 装好页面尺寸的模型。记忆只在内存里、已经同意（`SoulMemory.consentedForTesting()`：开场同意之后才问魂，2026-12-16 合进上架就绪）。
    @MainActor
    static func makeModel(oracle: OracleProvider?, recognizedText: String? = "今天写了一点东西。") -> DiaryPageModel {
        let model = DiaryPageModel(recognizer: StubReader(text: recognizedText), trigger: fastTrigger, oracle: oracle,
                                   memory: .consentedForTesting())
        model.pageAreaChanged(pageArea)
        return model
    }

    /// 按折线造笔迹（页面点）。每一笔的点按 0.01 秒一个排时间，上一笔写完再隔 0.15 秒落下一笔——
    /// 造法照 `OracleLoopTests.makeDrawing`：成页按落笔时刻切轮次，所以每一笔要有递增的创建时刻。
    static func makeDrawing(polylines: [Polyline], start: Date = Date()) -> PKDrawing {
        var begins: [Date] = []
        var clock = start
        for line in polylines {
            begins.append(clock)
            clock = clock.addingTimeInterval(Double(line.points.count) * 0.01 + 0.15)
        }
        return PKDrawing(strokes: polylines.enumerated().map { index, line in
            let points = line.points.enumerated().map { step, point in
                PKStrokePoint(
                    location: CGPoint(x: point.x, y: point.y),
                    timeOffset: Double(step) * 0.01,
                    size: CGSize(width: 3, height: 3),
                    opacity: 1,
                    force: 0,
                    azimuth: 0,
                    altitude: .pi / 2
                )
            }
            return PKStroke(
                ink: PKInk(.pen, color: .black),
                path: PKStrokePath(controlPoints: points, creationDate: begins[index])
            )
        })
    }

    /// 几道横线，代替「写了几个字」。
    static func makeDrawing(strokeCount: Int = 3) -> PKDrawing {
        makeDrawing(polylines: (0 ..< strokeCount).map { index in
            Polyline(points: (0 ... 8).map { step in
                Point2D(x: 60 + Double(step) / 8 * 60, y: 100 + Double(index) * 40)
            })
        })
    }

    /// 一团云在下雨（R4 用户真机画的那种）：云是四道向上拱的弧 + 一道底边（5 笔），下面 12 道斜雨线，共 17 笔。
    /// 页面点，云宽约 250。弧按 3° 一个点、雨线按 12 段采样，够 PencilKit 画出平滑的线。
    static var cloudAndRain: [Polyline] {
        let baseline = 320.0
        // （圆心 x，半径）：中间两道高、两边低，像一团积云的顶。
        let bumps: [(Double, Double)] = [(212, 36), (268, 52), (332, 46), (388, 34)]
        let cloud = bumps.map { center, radius in
            Polyline(points: stride(from: 180.0, through: 360.0, by: 3).map { degrees in
                let angle = degrees * .pi / 180
                return Point2D(x: center + radius * cos(angle), y: baseline + radius * sin(angle))
            })
        }
        let bottom = Polyline(points: (0 ... 12).map { Point2D(x: 176 + Double($0) / 12 * 246, y: baseline) })
        let rain = (0 ..< 3).flatMap { row in
            (0 ..< 4).map { column in
                let x = 200 + Double(column) * 60 + Double(row) * 15
                let y = 345 + Double(row) * 50
                return Polyline(points: (0 ... 12).map { step in
                    let t = Double(step) / 12
                    return Point2D(x: x - 12 * t, y: y + 35 * t)
                })
            }
        }
        return cloud + [bottom] + rain
    }

    /// 轮询等条件成立。超时即失败——挂住不动和判断错一样要暴露。
    @MainActor
    static func waitUntil(_ what: String, timeout: TimeInterval = 4, _ condition: @MainActor () -> Bool) async {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return }
            try? await Task.sleep(for: .milliseconds(20))
        }
        XCTFail("等不到：\(what)")
    }
}
