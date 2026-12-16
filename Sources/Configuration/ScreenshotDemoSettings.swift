//
//  ScreenshotDemoSettings.swift
//  模块：Configuration（集中配置；只在 DEBUG 构建里存在）
//
//  文件职责：App Store 截图演示（启动参数 `-ScreenshotDemo <场景>`，见 `Features/Canvas/ScreenshotDemo.swift`）
//  用到的数值的唯一定义处。
//
//  为什么要有这个演示（2026-12-17 预提交批次）：上架截图要拍真 App 的几个时刻——空白页、你写的字、
//  他的回应写到一半、小画、冥想盆。模拟器上没法用手写字，DeepSeek 的 key 这几天又被拒，
//  所以演示把一份程序排出来的笔迹放上画布、换一个照剧本回话的假魂，之后走的全是 App 的真管道
//  （成页、喝字、排版、手绘化、逐笔重播、冥想盆排版）。
//
//  这些数**不是手感参数**，不影响 App 的任何正式行为：它们只决定演示里「你的字」写在哪、写多快，
//  以及截图停在哪一刻。全部是为截图定的起点，没有、也不需要真人依据；拍出来不好看就在这里改。
//  整个文件包在 `#if DEBUG` 里：Release 构建里没有它。
//
#if DEBUG
import Foundation

nonisolated enum ScreenshotDemoSettings {
    /// 你那行字的顶边离可书写区域顶边多远，按可书写区域的高算（比例）。
    /// 0.06：落在日期下面一点，下面留出大半页给他的回应和小画。截图里看位置，不合适就改。
    static let yourLineTopOfArea: Double = 0.06
    /// 演示笔迹的运笔速度（页面点 / 秒）。只用来给每个笔迹点配时间戳，好让成页判断读到一段像样的书写节奏。
    /// 160：一个 9 毫米左右的字一两秒写完的量级，未经测量。
    static let penSpeedPointsPerSecond: Double = 160
    /// 演示笔迹两笔之间抬笔多久（秒）。和上面同一个用途，量级估计，未经测量。
    static let penLiftSeconds: TimeInterval = 0.18
    /// 演示里的假魂「想」多久才回（秒）。和 `MockOracleProvider` 的 0.6 秒同一个理由：让等待那一下照样出现。
    static let thinkingTime: Duration = .milliseconds(600)
    /// 「回应写到一半」那一张，在回应写到整段时长的多少时截（比例）。0.6：大半句已经写出来、读得懂，后面还空着。
    static let midReplyFraction: Double = 0.6
    /// 封面滑走以后等多久才开始演（秒）：封面翻开的动画放完，纸完全露出来。
    static let coverSettleSeconds: Double = 1.5
    /// 写完以后，在墨干透（`BookFeel.inkDrying.dryingTime`）之外再多等多久才截（秒）：给最后一帧留个余量。
    static let afterDryingMarginSeconds: Double = 0.5
    /// 冥想盆点开以后等多久才截（秒）：吸入动画 0.9 秒，加上翻看页排版
    /// （Duo 模拟器上只有演示数据时打开要 5–6 秒，`MEMORY.md` 风险表「对话历史没有上限」）。
    static let pensieveSettleSeconds: Double = 8
    /// 截图脚本等的那个标记文件的名字（在 App 的 Documents 目录里）。场景演到该截的那一刻就写它。
    static let readyMarkerFileName = "screenshot-ready"
}
#endif
