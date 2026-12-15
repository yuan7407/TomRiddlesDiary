//
//  ConsentMarkTests.swift
//  模块：Tests（开场同意的勾，上架就绪）
//
//  文件职责：守住「只有勾算同意」。2026-12-15 新建。
//  画错了判成勾，等于用户没同意却被当成同意了（审核准则 5.1.2(i) 要的就是明确同意）；
//  勾判不出来，用户画了也没用。两头都要守。
//
//  笔迹是合成的：按几个拐点连成折线、每 0.05 个字高取一个点，坐标单位是字高（`HandwritingFeel.referenceGlyphHeightInPoints`），
//  y 向下（和页面坐标一样）。真人笔迹的门槛还没验证，见 `ConsentSettings.mark`。
//
import Foundation
@testable import TomRiddlesDiary
import XCTest

nonisolated final class ConsentMarkTests: XCTestCase {
    private let glyph = HandwritingFeel.referenceGlyphHeightInPoints

    /// 按拐点（字高为单位，原点在页面 (100, 100)）连成一笔。
    private func stroke(_ corners: [(Double, Double)], scale: Double = 1) -> Polyline {
        let points = corners.map { Point2D(x: 100 + $0.0 * glyph * scale, y: 100 + $0.1 * glyph * scale) }
        var sampled: [Point2D] = []
        for (a, b) in zip(points, points.dropFirst()) {
            let steps = max(1, Int((a.distance(to: b) / (0.05 * glyph)).rounded(.up)))
            for step in 0 ..< steps { sampled.append(Point2D.interpolate(from: a, to: b, fraction: Double(step) / Double(steps))) }
        }
        if let last = points.last { sampled.append(last) }
        return Polyline(points: sampled)
    }

    private func classify(_ strokes: [Polyline]) -> ConsentMark.Shape {
        ConsentMark.classify(strokes, glyphHeight: glyph, thresholds: ConsentSettings.mark)
    }

    /// 标准的勾：短左臂往右下，长右臂往右上。
    private let check: [(Double, Double)] = [(0, 0.5), (0.4, 1.0), (1.3, -0.3)]

    func testStandardCheckIsACheck() {
        XCTAssertEqual(classify([stroke(check)]), .check)
    }

    func testCheckDrawnRightToLeftIsACheck() {
        XCTAssertEqual(classify([stroke(Array(check.reversed()))]), .check)
    }

    /// 两笔画成：第一笔画到拐点，第二笔从拐点旁边起笔往右上。
    func testTwoStrokeCheckIsACheck() {
        let left = stroke([(0, 0.5), (0.4, 1.0)])
        let right = stroke([(0.45, 1.0), (1.3, -0.3)])
        XCTAssertEqual(classify([left, right]), .check)
    }

    /// 两笔画成、第二笔起笔略压过第一笔的收笔（拐点处交叠一点）：仍是勾，不是叉。
    func testTwoStrokeCheckOverlappingAtTheVertexIsStillACheck() {
        let left = stroke([(0, 0.5), (0.45, 1.05)])
        let right = stroke([(0.38, 1.04), (1.3, -0.3)])
        XCTAssertEqual(classify([left, right]), .check)
    }

    func testCrossIsACross() {
        XCTAssertEqual(classify([stroke([(0, 0), (1, 1)]), stroke([(1, 0), (0, 1)])]), .cross)
    }

    func testHorizontalLineIsALine() {
        XCTAssertEqual(classify([stroke([(0, 0.5), (1.5, 0.5)])]), .line)
    }

    /// 斜着划一道也是线，不是勾（只有一条臂）。
    func testSlantedLineIsALine() {
        XCTAssertEqual(classify([stroke([(0, 1), (1.2, -0.2)])]), .line)
    }

    func testClosedLoopIsALoop() {
        let corners = (0 ... 36).map { k -> (Double, Double) in
            let angle = Double(k) / 36 * 2 * .pi
            return (0.6 + 0.6 * cos(angle), 0.6 + 0.6 * sin(angle))
        }
        XCTAssertEqual(classify([stroke(corners)]), .loop)
    }

    /// 一笔写的 N：最低点就是起笔那一点，没有左臂。
    func testLetterNIsNotACheck() {
        XCTAssertEqual(classify([stroke([(0, 1), (0, 0), (0.8, 1), (0.8, 0)])]), .other)
    }

    func testScribbleIsNotACheck() {
        let zigzag: [(Double, Double)] = [(0, 0), (1, 0.2), (0.1, 0.4), (0.9, 0.5), (0.2, 0.8), (1, 1.1), (0.3, 1.3)]
        XCTAssertEqual(classify([stroke(zigzag)]), .other)
    }

    /// 三笔、互不相交（例如写了「三」）：不认。
    func testSeveralSeparateStrokesAreNotACheck() {
        let strokes = (0 ..< 3).map { row in stroke([(0, Double(row) * 0.5), (1, Double(row) * 0.5)]) }
        XCTAssertEqual(classify(strokes), .other)
    }

    /// 比半个字高还小的勾：只是点了一下或蹭了一下，不能算同意。
    func testTinyCheckIsNotACheck() {
        XCTAssertEqual(classify([stroke(check, scale: 0.3)]), .other)
    }

    func testEmptyAndSinglePointStrokesAreNotACheck() {
        XCTAssertEqual(classify([]), .other)
        XCTAssertEqual(classify([Polyline(points: [Point2D(x: 100, y: 100)])]), .other)
    }

    /// 左右两臂一样长、两端齐平的 V：**判成勾**。
    /// 按现在的门槛：右臂 ÷ 左臂 = 1 ≥ 0.8，拐点在弧长一半处（10%–60% 之内），夹角约 53°（25°–130° 之内），
    /// 两端都比拐点高出整条臂长的约 89%（≥ 25%）。很多人的勾就是这么画的，刻意放过；
    /// 而在同意书下面画一个 V 除了表示同意也没有别的意思。
    func testSymmetricVIsAcceptedAsACheck() {
        XCTAssertEqual(classify([stroke([(0, 0), (0.5, 1), (1, 0)])]), .check)
    }

    /// 反着的勾（左长右短）不认：右臂不到左臂的 0.8 倍。
    func testMirroredCheckIsNotACheck() {
        XCTAssertEqual(classify([stroke([(0, -0.3), (0.9, 1.0), (1.3, 0.5)])]), .other)
    }
}
