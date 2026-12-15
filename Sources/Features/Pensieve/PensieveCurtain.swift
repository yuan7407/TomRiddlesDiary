//
//  PensieveCurtain.swift
//  模块：Features/Pensieve（冥想盆，计划 Q2/Q3，2026-12-15）
//
//  文件职责：冥想盆开着还是关着——四个状态与两个动作。纯数据，可测。
//
//  为什么要有「正在开 / 正在关」两个中间状态：吸入动画要跑 0.9 秒，这中间再点一下按钮，
//  如果直接反向，纸会一半吸进去一半吐出来、翻看页闪一下。过渡中点按钮一律不理，动画跑完（`transitionFinished`）才算到位。
//  过渡中纸也不接手势（界面盖一层挡住），免得吸到一半落了一笔墨。
//
import Foundation

nonisolated struct PensieveCurtain: Equatable, Sendable {
    enum State: Equatable, Sendable { case closed, opening, open, closing }

    private(set) var state: State = .closed

    /// 点了一下盆。开着就关、关着就开；正在过渡时不理。
    /// - Returns: 有没有开始一次过渡（界面据此起动画）。
    @discardableResult
    mutating func toggle() -> Bool {
        switch state {
        case .closed: state = .opening
        case .open: state = .closing
        case .opening, .closing: return false
        }
        return true
    }

    /// 动画跑完了。
    mutating func transitionFinished() {
        switch state {
        case .opening: state = .open
        case .closing: state = .closed
        case .open, .closed: break
        }
    }

    /// 吸入动画这一刻该朝哪个进度走：0 = 纸，1 = 全吸进盆里。
    var suctionTarget: Double { state == .opening || state == .open ? 1 : 0 }
    /// 翻看页显不显示：只在完全打开时。
    var showsPages: Bool { state == .open }
    /// 纸能不能写：只有完全关上时能。
    var paperIsReachable: Bool { state == .closed }
}
