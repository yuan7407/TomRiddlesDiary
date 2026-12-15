//
//  ConsentMark.swift
//  模块：Oracle（只依赖 Foundation；`scripts/repo_check.sh` 守住它不依赖 UI）
//
//  文件职责：看出用户在纸上画的是不是一个勾（开场同意，审核准则 5.1.2(i)，2026-12-15 上架就绪新建）。
//  判出五种：勾、叉、线、圈、别的。只有勾算同意。
//
//  为什么按形状判、不靠手写识别：
//  · 同意之前什么都不许发出手机，而手机自己的识别对一个符号没有把握（「✓」常被认成 v、√ 或什么都不是）；
//  · 勾的几何很简单：一个最低点，左边一条短臂、右边一条长臂，两臂都往上。几何判法可测、可解释。
//
//  为什么放在 Oracle 而不是 Features：同类的形状判别 `WritingManner`（点 / 线 / 圈 / 乱划）就在这里，
//  同一种首尾距离比的判法，同一层 Foundation-only 约束。不改 `WritingManner` 本身：它判的是
//  「这一轮是不是没写字」，问题不同；而且直线、圈的比例门槛直接复用它的两个算法常数，同一件事只有一份定义。
//
//  坐标约定：页面坐标，y 向下（屏幕越低 y 越大）。经验阈值全在 `ConsentSettings.mark`。
//
import Foundation
/// 勾的判别门槛。取值在 `ConsentSettings.mark`（经验值，单位与来源写在那里）。
nonisolated struct ConsentMarkThresholds: Equatable, Sendable {
    /// 整个记号的外接框长边至少多长（字高的倍数）。更小的只是点了一下。
    let minimumSpanGlyphHeights: Double
    /// 两笔画成的勾：第一笔终点到第二笔起点多近（字高的倍数）才算接上。
    let joinGapGlyphHeights: Double
    /// 拐点（最低点）按弧长占全笔的比例，要落在这个区间里：太靠前或太靠后都不是两条臂。
    let vertexMinArcShare: Double
    let vertexMaxArcShare: Double
    /// 每条臂的端点至少比拐点高出这条臂长的多少（比例）：两臂都得往上。
    let armMinRiseShare: Double
    /// 两条臂的夹角范围（度）。
    let vertexMinAngleDegrees: Double
    let vertexMaxAngleDegrees: Double
    /// 右臂至少是左臂的多少倍（比例）：勾是左短右长。
    let rightArmMinRatio: Double
    /// 每条臂的直线度：端点连线长 ÷ 这条臂的墨迹长，至少多少（比例）。
    let armMinStraightness: Double
}
nonisolated enum ConsentMark {
    enum Shape: Equatable, Sendable { case check, cross, line, loop, other }
    /// 判这一轮画的是什么。
    ///
    /// - Parameters:
    ///   - strokes: 这一轮的笔画（页面坐标，按书写顺序）。
    ///   - glyphHeight: 魂的字高（页面点）。长度门槛以它为尺，理由同 `WritingManner.observe`：
    ///     用户自己的字多大估不准，不拿它当尺。
    /// - Returns: 只有 `.check` 算同意。空的、太小的、看不出形状的一律 `.other`。
    static func classify(_ strokes: [Polyline], glyphHeight: Double, thresholds t: ConsentMarkThresholds) -> Shape {
        // ① 去掉空笔（少于两个点的连一段都没有，量不出方向）。
        let strokes = strokes.filter { $0.points.count >= 2 }
        guard glyphHeight > 0, !strokes.isEmpty else { return .other }
        let all = strokes.flatMap(\.points)
        let width = (all.map(\.x).max() ?? 0) - (all.map(\.x).min() ?? 0)
        let height = (all.map(\.y).max() ?? 0) - (all.map(\.y).min() ?? 0)
        // 点一下、或者小到看不出形状：不算任何记号，更不能算同意。
        guard max(width, height) >= t.minimumSpanGlyphHeights * glyphHeight else { return .other }

        let joinGap = t.joinGapGlyphHeights * glyphHeight
        let stroke: Polyline
        if strokes.count >= 2 {
            // ② 两笔及以上：交叉就是叉。两笔画成的勾在拐点处常有一点交叠（第二笔起笔略压过第一笔的收笔），
            // 交点同时贴着第一笔终点和第二笔起点（在接上的距离之内）时不算叉。
            if crosses(strokes, joinGap: joinGap) { return .cross }
            // 恰好两笔、首尾接上：当成一笔继续判（两笔画成的勾）。别的多笔记号不认。
            guard strokes.count == 2, let end = strokes[0].points.last, let start = strokes[1].points.first,
                  end.distance(to: start) < joinGap else { return .other }
            stroke = Polyline(points: strokes[0].points + strokes[1].points)
        } else {
            stroke = strokes[0]
        }

        // ③ 单笔：首尾几乎重合是圈，首尾距离几乎等于墨迹长是线（横、竖、斜都是线）。
        // 圈不另设长度门槛：①已经保证它至少有半个字高那么大。
        guard let first = stroke.points.first, let last = stroke.points.last else { return .other }
        let inkLength = stroke.length
        guard inkLength > 0 else { return .other }
        let closure = first.distance(to: last) / inkLength
        if closure < WritingMannerThresholds.closedLoopRatio { return .loop }
        if closure > WritingMannerThresholds.straightLineRatio { return .line }

        // ④ 勾。
        return isCheck(stroke, thresholds: t) ? .check : .other
    }

    // MARK: 勾

    private static func isCheck(_ stroke: Polyline, thresholds t: ConsentMarkThresholds) -> Bool {
        var points = stroke.points
        // 允许从右往左画：把点序反过来，后面就只用判「从左往右」这一种。
        if let first = points.first, let last = points.last, last.x < first.x { points.reverse() }
        // 拐点 = 屏幕上最低的点（y 向下，所以是 y 最大）。并列时 `max(by:)` 取第一个。
        guard let vertexIndex = points.indices.max(by: { points[$0].y < points[$1].y }),
              vertexIndex > 0, vertexIndex < points.count - 1 else { return false }
        let start = points[0], vertex = points[vertexIndex], end = points[points.count - 1]

        // 拐点按弧长不在两端：一头一尾都得有一条臂。
        let leftArc = Polyline(points: Array(points[...vertexIndex])).length
        let rightArc = Polyline(points: Array(points[vertexIndex...])).length
        let total = leftArc + rightArc
        guard total > 0 else { return false }
        let share = leftArc / total
        guard share >= t.vertexMinArcShare, share <= t.vertexMaxArcShare else { return false }

        // 起点在拐点左边、终点在拐点右边。
        guard start.x < vertex.x, end.x > vertex.x else { return false }

        // 两端都比拐点高出一截：两臂都往上（V 形，不是 L 或横着的 Z）。
        let leftArm = start.distance(to: vertex), rightArm = end.distance(to: vertex)
        guard leftArm > 0, rightArm > 0,
              vertex.y - start.y >= t.armMinRiseShare * leftArm,
              vertex.y - end.y >= t.armMinRiseShare * rightArm else { return false }

        // 两臂夹角：太尖像一道来回的线，太平像一道横线。
        let dot = (start.x - vertex.x) * (end.x - vertex.x) + (start.y - vertex.y) * (end.y - vertex.y)
        let cosine = min(1, max(-1, dot / (leftArm * rightArm)))
        let degrees = acos(cosine) * 180 / .pi   // 弧度换角度：算法定义的常数
        guard degrees >= t.vertexMinAngleDegrees, degrees <= t.vertexMaxAngleDegrees else { return false }

        // 左短右长，而且每条臂大致是直的（不是绕了一圈回来的拐点）。
        guard rightArm >= t.rightArmMinRatio * leftArm,
              leftArm / leftArc >= t.armMinStraightness,
              rightArm / rightArc >= t.armMinStraightness else { return false }
        return true
    }

    // MARK: 叉

    /// 任意两笔有没有线段真的相交（严格相交：只碰到端点不算）。
    private static func crosses(_ strokes: [Polyline], joinGap: Double) -> Bool {
        for i in strokes.indices {
            for j in strokes.indices where j > i {
                let a = strokes[i].points, b = strokes[j].points
                // 只有前后相接的两笔（i 的终点、j 的起点）才可能是两笔画成的勾。
                let joint: (Point2D, Point2D)? = j == i + 1 ? (a[a.count - 1], b[0]) : nil
                for (p1, p2) in zip(a, a.dropFirst()) {
                    for (q1, q2) in zip(b, b.dropFirst()) {
                        guard let hit = intersection(p1, p2, q1, q2) else { continue }
                        if let joint, hit.distance(to: joint.0) < joinGap, hit.distance(to: joint.1) < joinGap { continue }
                        return true
                    }
                }
            }
        }
        return false
    }

    /// 两条线段的严格交点；不相交（含只碰端点、平行、共线）返回 nil。标准的叉积判法。
    private static func intersection(_ p1: Point2D, _ p2: Point2D, _ q1: Point2D, _ q2: Point2D) -> Point2D? {
        func cross(_ o: Point2D, _ a: Point2D, _ b: Point2D) -> Double {
            (a.x - o.x) * (b.y - o.y) - (a.y - o.y) * (b.x - o.x)
        }
        let d1 = cross(q1, q2, p1), d2 = cross(q1, q2, p2)
        let d3 = cross(p1, p2, q1), d4 = cross(p1, p2, q2)
        guard d1 * d2 < 0, d3 * d4 < 0 else { return nil }
        let fraction = d1 / (d1 - d2)
        return Point2D.interpolate(from: p1, to: p2, fraction: fraction)
    }
}
