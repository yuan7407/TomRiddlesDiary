//
//  UnitDrawing.swift
//  模块：Handwriting（纯逻辑：只依赖 Foundation / CoreGraphics）
//
//  文件职责：一幅「按笔顺写好的小画」的数据格式与放置（2026-12-15，计划 Q2 冥想盆图标；V 组的小画复用同一格式）。
//
//  格式：`{"strokes": [[[x, y], [x, y], …], …]}`——每一笔是一串点，坐标在 0…1 的方框里，y 朝下（与页面坐标一致）。
//  笔的顺序就是画的顺序：它和 `PencilStrokeReader` 读出的折线是同一种东西，以后可以换成真人在 App 里画一遍录下的笔。
//
//  为什么越界在解码时就报错：数据是手写的坐标，写错一个数（1.2 写成 12）放到页面上就飞出方框，
//  而那种错误在图上很难一眼看出来自哪一笔。解码时报错，测试当场就红。
//
//  为什么放进方框时要加密（`StrokePathSmoothing.densified`）：手写的坐标很稀（一道弧十来个点），
//  直接交给手绘化会画成折线；加密成平滑曲线后，手抖和压感才像在写一道弧。
//
import Foundation

nonisolated struct UnitDrawing: Decodable, Equatable, Sendable {
    /// 每一笔的点（0…1 方框，y 朝下）。
    let strokes: [[Point2D]]

    enum Failure: Error, Equatable {
        /// 第几笔第几个点不是 [x, y] 两个数，或者落在 0…1 外面。
        case badPoint(stroke: Int, point: Int)
        /// 有一笔一个点都没有。
        case emptyStroke(Int)
    }

    private enum CodingKeys: String, CodingKey { case strokes }

    init(strokes: [[Point2D]]) throws {
        for (s, stroke) in strokes.enumerated() {
            guard !stroke.isEmpty else { throw Failure.emptyStroke(s) }
            for (p, point) in stroke.enumerated() where !(0 ... 1).contains(point.x) || !(0 ... 1).contains(point.y) {
                throw Failure.badPoint(stroke: s, point: p)
            }
        }
        self.strokes = strokes
    }

    init(from decoder: Decoder) throws {
        let raw = try decoder.container(keyedBy: CodingKeys.self).decode([[[Double]]].self, forKey: .strokes)
        var strokes: [[Point2D]] = []
        for (s, stroke) in raw.enumerated() {
            var points: [Point2D] = []
            for (p, pair) in stroke.enumerated() {
                guard pair.count == 2 else { throw Failure.badPoint(stroke: s, point: p) }
                points.append(Point2D(x: pair[0], y: pair[1]))
            }
            strokes.append(points)
        }
        try self.init(strokes: strokes)
    }

    /// 等比放进页面上的方框（取短边，居中），并加密成平滑曲线。
    /// - Parameter spacing: 加密后相邻点的间距（页面点），必须为正。
    func polylines(in box: PageRegion, spacing: Double) -> [Polyline] {
        let side = min(box.width, box.height)
        // 居中：取中点的 0.5 是比例运算，不是经验值。
        let left = box.left + (box.width - side) * 0.5
        let top = box.top + (box.height - side) * 0.5
        return strokes.map { stroke in
            let placed = stroke.map { Point2D(x: left + $0.x * side, y: top + $0.y * side) }
            return Polyline(points: StrokePathSmoothing.densified(placed, targetSpacing: spacing))
        }
    }
}
