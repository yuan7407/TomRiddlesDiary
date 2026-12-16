//
//  WritingReminder.swift
//  模块：Features/Reminder（一天没写就提醒一次的本地通知）
//
//  文件职责：决定什么时候申请通知权限、什么时候排那条「一天没写了」的提醒。2026-12-15 上架就绪新建。
//  系统通知中心藏在 `ReminderCenter` 协议后面：App 用 `SystemReminderCenter`（UNUserNotificationCenter），
//  测试用假的，测试从不碰系统通知。用的是系统本地通知，不需要服务器，也不发任何东西出手机。
//
//  规则（用户 2026-12-15 拍板）：
//  · 只在用户画勾同意之后申请权限（`consentGiven`），用系统官方的权限弹窗；同意之前、平时写字时都不申请。
//  · 用户拒绝了就不再追问：之后 `consentGiven`、`userWrote` 都什么也不做。想开，去系统设置里开。
//  · 每写完一轮（`userWrote`）把提醒重排到「从现在起 `ReminderSettings.idleInterval`」之后。
//    没同意的轮次（同意之前、撤回之后）也算写了（2026-12-16 第二轮复审）：重排只碰本机通知、没授权时什么都不做。
//
//  为什么只排一条、不重复（repeats: false）、永远同一个标识：一天没写提醒一次；用户不回来，也不天天追着发。
//  同一个标识让新排的替掉旧的，所以手机上最多只有一条待发提醒。这也符合审核准则 4.5.4 对通知的克制。
//
//  失败不重试、不弹东西：排不上、申请出错时 DEBUG 打一行（只打错误类型，不含任何日记内容），
//  因为提醒不是写日记的必需品，为它打扰用户得不偿失。
//
//  2026-12-16 集成复审：删掉没人调用的 `ReminderCenter.cancel(id:)`。撤回同意时不取消已排的提醒——
//  提醒只在本机响、不发任何东西出手机；撤回后要不要也停提醒是看得见的行为变化，留给用户定（隐私政策第 6 节已写明现状）。
//  将来真要取消（例如删除全部日记时），再按那时的需求加回来。
//
import Foundation
import UserNotifications
/// 通知权限此刻的状态（从系统的授权状态归并成三种）。
nonisolated enum ReminderPermission: Sendable {
    /// 还没问过。
    case undecided
    /// 允许了（含系统的临时授权）。
    case allowed
    /// 拒绝了：不再追问。
    case refused
}
/// 通知中心的最小接口。App 用 `SystemReminderCenter`，测试用假的。
nonisolated protocol ReminderCenter: Sendable {
    func permission() async -> ReminderPermission
    /// 弹系统的权限弹窗。返回用户是否允许。
    func requestPermission() async throws -> Bool
    /// 排一条在 `after` 秒后响、不重复的通知。同一个 `id` 会替掉之前那条。
    func schedule(id: String, body: String, after: TimeInterval) async throws
}
/// 系统的通知中心。每次调用时取 `UNUserNotificationCenter.current()`，不持有它（它不是 Sendable）。
nonisolated struct SystemReminderCenter: ReminderCenter {
    func permission() async -> ReminderPermission {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        switch settings.authorizationStatus {
        case .notDetermined: return .undecided
        case .authorized, .provisional, .ephemeral: return .allowed
        case .denied: return .refused
        @unknown default:
            // 系统将来新加的状态：当成「拒绝」，宁可不提醒也不追问。
            return .refused
        }
    }
    func requestPermission() async throws -> Bool {
        try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
    }
    func schedule(id: String, body: String, after: TimeInterval) async throws {
        let content = UNMutableNotificationContent()
        content.body = body
        content.sound = .default
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: after, repeats: false)
        try await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
    }
}
/// 一天没写就提醒一次。由 `DiaryPageModel` 在画勾同意时、每写完一轮时（不论这一轮发没发出去）调用。
@MainActor
final class WritingReminder {
    private let center: ReminderCenter
    private let interval: TimeInterval
    init(center: ReminderCenter, interval: TimeInterval = ReminderSettings.idleInterval) {
        self.center = center
        self.interval = interval
    }
    /// 用户刚刚画勾同意。还没问过才弹系统权限弹窗；允许了就排提醒；拒绝过就什么都不做（不再追问）。
    func consentGiven() async {
        switch await center.permission() {
        case .undecided:
            do {
                guard try await center.requestPermission() else {
                    #if DEBUG
                    print("── 提醒 ── 用户没允许通知，之后不再问")
                    #endif
                    return
                }
            } catch {
                #if DEBUG
                print("── 提醒 ── 申请通知权限出错：\(type(of: error))")
                #endif
                return
            }
            await reschedule()
        case .allowed:
            await reschedule()
        case .refused:
            #if DEBUG
            print("── 提醒 ── 通知已被拒绝，不再问")
            #endif
        }
    }
    /// 用户刚写完一轮（同意与否都算）。允许了通知才重排（替掉旧的那条）；**绝不在这里申请权限**。
    func userWrote() async {
        guard await center.permission() == .allowed else { return }
        await reschedule()
    }
    private func reschedule() async {
        do {
            try await center.schedule(id: ReminderSettings.requestIdentifier, body: ReminderSettings.body, after: interval)
        } catch {
            #if DEBUG
            print("── 提醒 ── 排提醒失败：\(type(of: error))")
            #endif
        }
    }
}
