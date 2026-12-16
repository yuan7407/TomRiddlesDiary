//
//  WritingReminderTests.swift
//  模块：Tests（一天没写就提醒一次，上架就绪）
//
//  文件职责：守住通知的三条规则（用户 2026-12-15 拍板）。2026-12-15 新建。
//  · 只在画勾同意那一刻申请权限；平时写字、同意之前都不申请。
//  · 拒绝了就不再追问：之后既不申请也不排。
//  · 一天没写才提醒：只排一条、不重复，间隔 = `ReminderSettings.idleInterval`，永远同一个标识（新的替掉旧的）。
//
//  为什么用假的通知中心：测试不该弹系统权限弹窗、也不该在模拟器里留下真的待发通知；
//  要断言的是「问了几次、排了几次、排的参数」，假的把这些如实记下来。
//  最后一个用例驱动整个 `DiaryPageModel`（夹具照 `ConsentFlowTests`），守住「同意之前写多少轮都不申请」。
//
//  2026-12-16：协议删掉了没人调用的 `cancel(id:)`，假中心随之去掉对应的记录。
//  2026-12-16 第二轮复审：撤回同意之后写的轮次也把提醒往后推（一直在写的人不该收到「一天没写了」），也不申请权限。
//
import Foundation
import PencilKit
@testable import TomRiddlesDiary
import XCTest
nonisolated final class WritingReminderTests: XCTestCase {
    // MARK: 夹具
    /// 记下每次调用的假通知中心。`answer` 是用户在权限弹窗里会怎么选；选过之后权限就定下来。
    actor FakeReminderCenter: ReminderCenter {
        struct Scheduled: Equatable { let id: String; let body: String; let after: TimeInterval }
        private var state: ReminderPermission
        private let answer: Bool
        private(set) var requestCount = 0
        private(set) var scheduled: [Scheduled] = []
        init(_ state: ReminderPermission, answer: Bool = true) {
            self.state = state
            self.answer = answer
        }
        func permission() async -> ReminderPermission { state }
        func requestPermission() async throws -> Bool {
            requestCount += 1
            state = answer ? .allowed : .refused
            return answer
        }
        func schedule(id: String, body: String, after: TimeInterval) async throws {
            scheduled.append(Scheduled(id: id, body: body, after: after))
        }
    }
    // MARK: ① 还没问过 + 画勾同意 → 弹一次权限弹窗，允许了就排一条
    @MainActor
    func testConsentAsksOnceAndSchedulesOneReminderADayLater() async {
        let center = FakeReminderCenter(.undecided, answer: true)
        await WritingReminder(center: center).consentGiven()
        let requests = await center.requestCount
        let scheduled = await center.scheduled
        XCTAssertEqual(requests, 1)
        XCTAssertEqual(scheduled.count, 1)
        XCTAssertEqual(scheduled.first?.id, ReminderSettings.requestIdentifier)
        XCTAssertEqual(scheduled.first?.after, ReminderSettings.idleInterval)
        XCTAssertEqual(scheduled.first?.body, ReminderSettings.body)
        XCTAssertEqual(ReminderSettings.idleInterval, 24 * 60 * 60, "用户说的是「一天」")
        XCTAssertFalse(ReminderSettings.body.isEmpty)
    }
    /// 还没问过 + 画勾同意 + 用户在弹窗里拒绝 → 不排。
    @MainActor
    func testConsentButUserDeclinesSchedulesNothing() async {
        let center = FakeReminderCenter(.undecided, answer: false)
        await WritingReminder(center: center).consentGiven()
        let requests = await center.requestCount
        let scheduled = await center.scheduled
        XCTAssertEqual(requests, 1)
        XCTAssertTrue(scheduled.isEmpty)
    }
    // MARK: ② 拒绝过 → 不再追问，也不排
    @MainActor
    func testRefusedIsNeverAskedAgainNorScheduled() async {
        let center = FakeReminderCenter(.refused)
        let reminder = WritingReminder(center: center)
        await reminder.consentGiven()
        await reminder.userWrote()
        await reminder.userWrote()
        let requests = await center.requestCount
        let scheduled = await center.scheduled
        XCTAssertEqual(requests, 0, "拒绝过还在追问")
        XCTAssertTrue(scheduled.isEmpty, "拒绝过还在排提醒")
    }
    // MARK: ③ 写字时绝不申请权限（只在同意时申请）
    @MainActor
    func testWritingNeverAsksForPermission() async {
        let center = FakeReminderCenter(.undecided)
        await WritingReminder(center: center).userWrote()
        let requests = await center.requestCount
        let scheduled = await center.scheduled
        XCTAssertEqual(requests, 0)
        XCTAssertTrue(scheduled.isEmpty)
    }
    // MARK: ④ 允许了 → 每写完一轮重排，永远同一个标识（后一条替掉前一条）
    @MainActor
    func testEachRoundReschedulesTheSameSingleReminder() async {
        let center = FakeReminderCenter(.allowed)
        let reminder = WritingReminder(center: center)
        await reminder.userWrote()
        await reminder.userWrote()
        let requests = await center.requestCount
        let scheduled = await center.scheduled
        XCTAssertEqual(requests, 0, "已经允许了，不用再问")
        XCTAssertEqual(scheduled.count, 2)
        XCTAssertEqual(Set(scheduled.map(\.id)), [ReminderSettings.requestIdentifier], "必须是同一个标识，才会替掉旧的那条")
        XCTAssertTrue(scheduled.allSatisfy { $0.after == ReminderSettings.idleInterval })
    }
    // MARK: ⑤ 整个模型：同意之前写多少轮都不申请；画勾那一刻申请一次；拒绝之后再写也不问
    private var fastTrigger: PageCommitTrigger {
        PageCommitTrigger(configuration: PageCommitConfiguration(
            pauseMultiplier: 2, shortestWait: 0.4, longestWait: 0.6,
            terminalPunctuationRatio: 1, hoverGrace: 0, hintFraction: 0.5
        ))
    }
    private let glyph = HandwritingFeel.referenceGlyphHeightInPoints
    private func pkStroke(_ points: [CGPoint]) -> PKStroke {
        PKStroke(ink: PKInk(.pen, color: .black), path: PKStrokePath(
            controlPoints: points.enumerated().map { index, point in
                PKStrokePoint(location: point, timeOffset: Double(index) * 0.01, size: CGSize(width: 3, height: 3),
                              opacity: 1, force: 0, azimuth: 0, altitude: .pi / 2)
            },
            creationDate: Date()
        ))
    }
    /// 三道互不相交的短横：是字，不是勾。
    private func someWriting(row: CGFloat) -> [PKStroke] {
        (0 ..< 3).map { index in
            pkStroke((0 ... 8).map { CGPoint(x: 60 + CGFloat($0) * 8, y: 100 + row * 200 + CGFloat(index) * 40) })
        }
    }
    /// 一个勾（同 `ConsentFlowTests.checkMark`）：短左臂往右下，长右臂往右上。
    private func checkMark() -> [PKStroke] {
        let corners: [(Double, Double)] = [(0, 0.5), (0.4, 1.0), (1.3, -0.3)]
        var points: [CGPoint] = []
        for (a, b) in zip(corners, corners.dropFirst()) {
            for step in 0 ..< 12 {
                let t = Double(step) / 12
                points.append(CGPoint(x: 300 + (a.0 + (b.0 - a.0) * t) * glyph, y: 500 + (a.1 + (b.1 - a.1) * t) * glyph))
            }
        }
        points.append(CGPoint(x: 300 + 1.3 * glyph, y: 500 - 0.3 * glyph))
        return [pkStroke(points)]
    }
    @MainActor
    private func write(_ strokes: [PKStroke], on model: DiaryPageModel) {
        model.strokeBegan()
        model.strokeFinished(PKDrawing(strokes: model.book.current.drawing.strokes + strokes))
    }
    @MainActor
    private func waitUntil(_ what: String, timeout: TimeInterval = 4, _ condition: @MainActor () -> Bool) async {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return }
            try? await Task.sleep(for: .milliseconds(20))
        }
        XCTFail("等不到：\(what)")
    }
    @MainActor
    func testModelAsksOnlyAtTheCheckMarkAndNeverAfterARefusal() async {
        let center = FakeReminderCenter(.undecided, answer: false)
        let oracle = ConsentFlowTests.CountingOracle()
        let model = DiaryPageModel(
            recognizer: ConsentFlowTests.CountingReader(), trigger: fastTrigger,
            oracle: oracle, reminder: WritingReminder(center: center)
        )
        model.pageAreaChanged(PageRegion(left: 40, top: 40, width: 900, height: 1_100))
        // 同意之前写两轮：一次都不问。
        for row in 0 ..< 2 {
            write(someWriting(row: CGFloat(row)), on: model)
            await waitUntil("没同意，如实说") { model.phase == .soulSilent(.notConsented) }
            try? await Task.sleep(for: .milliseconds(50))
        }
        var requests = await center.requestCount
        XCTAssertEqual(requests, 0, "还没同意就申请了通知权限")
        // 画勾：这一刻申请一次（用户拒绝）。
        write(checkMark(), on: model)
        await waitUntil("画勾记下同意") { model.memory.hasSharingConsent }
        let deadline = Date().addingTimeInterval(2)
        while await center.requestCount == 0, Date() < deadline {
            try? await Task.sleep(for: .milliseconds(20))
        }
        requests = await center.requestCount
        XCTAssertEqual(requests, 1, "画勾那一刻应该申请一次通知权限")
        // 拒绝之后再写两轮（照常问魂）：不再问，也不排。
        for row in 0 ..< 2 {
            try? await Task.sleep(for: .milliseconds(50))
            write(someWriting(row: CGFloat(row + 2)), on: model)
            await waitUntil("同意之后这一轮问魂") { oracle.respondCount == row + 1 }
        }
        try? await Task.sleep(for: .milliseconds(300))
        requests = await center.requestCount
        let scheduled = await center.scheduled
        XCTAssertEqual(requests, 1, "拒绝之后又追问了")
        XCTAssertTrue(scheduled.isEmpty)
    }
    @MainActor
    func testWritingAfterRevokingStillPushesTheReminderBack() async {
        let center = FakeReminderCenter(.allowed)
        let model = DiaryPageModel(
            recognizer: ConsentFlowTests.CountingReader(), trigger: fastTrigger,
            oracle: ConsentFlowTests.CountingOracle(), memory: .consentedForTesting(), reminder: WritingReminder(center: center)
        )
        model.pageAreaChanged(PageRegion(left: 40, top: 40, width: 900, height: 1_100))
        write(someWriting(row: 0), on: model)
        await waitUntil("已同意，照常问魂") { model.phase == .replying }
        model.revokeSharingConsent()
        try? await Task.sleep(for: .milliseconds(50))
        write(someWriting(row: 1), on: model)
        await waitUntil("撤回后如实说没同意") { model.phase == .soulSilent(.notConsented) }
        let deadline = Date().addingTimeInterval(2)
        while await center.scheduled.count < 2, Date() < deadline {
            try? await Task.sleep(for: .milliseconds(20))
        }
        let scheduled = await center.scheduled
        let requests = await center.requestCount
        XCTAssertEqual(scheduled.count, 2, "撤回后写的这一轮没把提醒往后推：一直在写的人一天后会收到「一天没写了」")
        XCTAssertEqual(requests, 0, "推后提醒不该申请权限")
    }
}
