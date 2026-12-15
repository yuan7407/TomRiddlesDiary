//
//  BookPosture.swift
//  模块：Spread（「对开」的纯逻辑层，只依赖 Foundation）
//
//  文件职责：这本日记现在是哪种拿法——合着、半合着、摊平。
//
//  为什么姿态就是模式（决策 20：纸上零按钮）：
//  折叠屏多出来的那个自由度，正好可以顶替掉界面上本来要有的模式切换。
//  · 摊平：写。两页都是纸。
//  · 半合着拿在手里：读。往回翻旧页，这时不成页、不提交。
//  · 合上：句号。还没交出去的那句话立刻交出去（比任何「发送」按钮都自然），
//    他可以在合着的本子里接着写；再打开，回应已经在那儿了。
//
//  真机上优先用系统报告的状态（iOS 27.1 的 `DeviceHinge.Status`），那一步映射在界面层
//  （`Features/Book/HingeReader`）。这里的按角度分类只是后备：
//  拿不到状态、只拿得到角度时用；它带回差，免得停在临界角度时来回跳。
//

import Foundation

nonisolated struct BookPostureThresholds: Equatable, Sendable {
    let closedBelowDegrees: Double
    let flatAboveDegrees: Double
    /// 回差。已经处在某个姿态时，要多越过这么多度才算离开它。
    let hysteresisDegrees: Double

    init(closedBelowDegrees: Double, flatAboveDegrees: Double, hysteresisDegrees: Double) {
        precondition(closedBelowDegrees >= 0 && flatAboveDegrees <= 180, "Posture thresholds must lie within 0...180")
        precondition(hysteresisDegrees >= 0, "Hysteresis cannot be negative")
        precondition(
            closedBelowDegrees + hysteresisDegrees < flatAboveDegrees - hysteresisDegrees,
            "Closed and flat bands overlap once hysteresis is applied"
        )
        self.closedBelowDegrees = closedBelowDegrees
        self.flatAboveDegrees = flatAboveDegrees
        self.hysteresisDegrees = hysteresisDegrees
    }
}

nonisolated enum BookPosture: Equatable, Sendable {
    /// 合上：句号。
    case closed
    /// 半合着：翻看。
    case ajar
    /// 摊平：书写。
    case flat

    /// 这个姿态下，停笔之后可不可以成页。半合着不行：那是在翻旧页，这时把半句话交出去是误触发。
    /// 合上时可以：外屏翻开封面以后照样在外屏上写（计划 S6，2026-11-18 起外屏能写字）。
    var allowsCommitAfterPause: Bool { self != .ajar }

    /// 进入这个姿态的那一刻，要不要把还没交出去的字立刻交出去。只有合上时要。
    var commitsPendingWritingOnEntry: Bool { self == .closed }

    /// 没有合页的设备（普通 iPhone、iPad 兼容模式、iOS 27.1 之前的系统）的姿态。
    ///
    /// 为什么是「合上」而不是「摊平」：这类设备只有一块单页屏，和 Duo 合上时的外屏一样——
    /// 封面盖着、从右往左滑开（用户 2026-11-19：滑动翻开保留给 iPad / 单屏 iPhone）、单页写字。
    /// 当成「摊平」有两处错：横着拿时 `SpreadGeometry.resolve` 会在屏幕正中推断出一道不存在的折缝；
    /// 竖着拿时开场要等对开两栏，而单页屏永远算不出两栏，开场与同意书就永远不出现。
    /// 「合上」的另外两个效果在这里不会误触发：湿墨印痕与「合上即成页」都只在从别的姿态**变成**合上时发生，
    /// 而没有合页的设备姿态只报一次、之后不变。
    static let withoutHinge: BookPosture = .closed

    /// 按合页角度分类。`previous` 是上一次的姿态，用来做回差；第一次没有就传 nil。
    static func classify(
        angleDegrees: Double,
        previous: BookPosture?,
        thresholds: BookPostureThresholds
    ) -> BookPosture {
        guard angleDegrees.isFinite else { return previous ?? .flat }
        let slack = thresholds.hysteresisDegrees
        // 已经合着的，要张开得比门槛再多一点才算打开；已经摊平的同理。
        let closedLimit = thresholds.closedBelowDegrees + (previous == .closed ? slack : 0)
        let flatLimit = thresholds.flatAboveDegrees - (previous == .flat ? slack : 0)
        if angleDegrees < closedLimit { return .closed }
        if angleDegrees > flatLimit { return .flat }
        return .ajar
    }
}
