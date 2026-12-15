//
//  PensieveSuction.swift
//  模块：Features/Pensieve（冥想盆，计划 Q2，2026-12-15）
//
//  文件职责：点开冥想盆时的吸入动画——纸朝盆的位置缩小、转、糊，银雾从盆口往外散，最后铺满整屏。
//  关回时同一条动画倒着走。
//
//  为什么做成一个 `progress` 参数的修饰器：动画的每一刻都由 0…1 的一个数决定，SwiftUI 在两端之间插值
//  （`Animatable`）；同一个修饰器给定 progress 就能单独渲染一帧，预览测试（`PensievePreviewTests`）直接渲染 0 / 0.35 / 0.7 / 1
//  四个关键帧给用户看，不需要跑动画。
//
//  银雾用银色、带糊的粗线画，像气体也像液体（用户原话）；全部数值在 `PensieveLook`，未经验证。
//
import SwiftUI

struct PensieveSuction: ViewModifier, Animatable {
    /// 0 = 纸原样，1 = 全吸进盆里、银雾铺满。
    var progress: Double
    /// 盆口在屏幕上的位置（比例）。纸朝它缩，银雾从它散。
    let anchor: UnitPoint

    nonisolated var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    func body(content: Content) -> some View {
        let look = PensieveLook.self
        let p = min(1, max(0, progress))
        content
            .scaleEffect(1 - (1 - look.suctionMinimumScale) * p, anchor: anchor)
            .rotationEffect(.degrees(look.suctionTurnDegrees * p), anchor: anchor)
            .blur(radius: look.suctionBlur * p)
            .overlay {
                if p > 0 { PensieveMist(progress: p, anchor: anchor) }
            }
    }
}

/// 银雾：从盆口往外散的几缕，加上一层越来越浓的银色。
struct PensieveMist: View {
    let progress: Double
    let anchor: UnitPoint

    var body: some View {
        let look = PensieveLook.self
        let tint = look.silver
        // 铺满的那一层不糊：糊了屏幕四边会透出一圈底色。只有几缕是糊的。
        Color(.sRGB, red: tint.red, green: tint.green, blue: tint.blue, opacity: look.mistFillAlpha * progress * progress)
            .overlay { wisps.blur(radius: look.mistBlur) }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    private var wisps: some View {
        Canvas { context, size in
            let look = PensieveLook.self
            let tint = look.silver
            func silver(_ alpha: Double) -> Color {
                Color(.sRGB, red: tint.red, green: tint.green, blue: tint.blue, opacity: alpha)
            }

            let origin = CGPoint(x: anchor.x * size.width, y: anchor.y * size.height)
            let diagonal = hypot(size.width, size.height)
            var random = SeededRandomNumberGenerator(seed: look.mistSeed)
            for _ in 0 ..< look.mistWisps {
                // 盆在左下角：几缕往右上那一扇散开（-90°…0°，屏幕坐标 y 朝下）。
                let angle = -Double.random(in: 0 ... (.pi / 2), using: &random)
                let reach = diagonal * look.mistReach * progress * Double.random(in: look.mistShortestReach ... 1, using: &random)
                let sway = Double.random(in: -look.mistSway ... look.mistSway, using: &random)
                let end = CGPoint(x: origin.x + cos(angle) * reach, y: origin.y + sin(angle) * reach)
                // 弯一点：控制点在中点旁边，偏离方向与长度成比例。
                let control = CGPoint(x: (origin.x + end.x) * 0.5 - sin(angle) * reach * sway,
                                      y: (origin.y + end.y) * 0.5 + cos(angle) * reach * sway)
                var path = Path()
                path.move(to: origin)
                path.addQuadCurve(to: end, control: control)
                context.stroke(path, with: .color(silver(look.mistAlpha * (1 - progress * (1 - look.mistWispAlphaAtFull)))),
                               style: StrokeStyle(lineWidth: look.mistLineWidth * (look.mistStartWidth + progress), lineCap: .round))
            }
        }
    }
}
