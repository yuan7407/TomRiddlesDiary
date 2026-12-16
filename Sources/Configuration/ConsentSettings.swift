//
//  ConsentSettings.swift
//  模块：Configuration（集中配置，被上层读取，不依赖 UI）
//
//  文件职责：开场同意（App Store 审核准则 5.1.2(i)）用到的全部值——勾的判别门槛、
//  「？」手写的同意书、同意书下面那行印刷体提示、隐私政策网址。2026-12-15 上架就绪新建。
//
//  为什么同意书由「？」亲手写、用户画勾同意（用户拍板）：和高级 App 给授权单独做一段动画同理，
//  在这本日记里最自然的就是他先写字说清楚，你在纸上回一个记号。系统弹窗只用于系统权限（通知）。
//
//  同意书必须说清四件事，一件都不能少：发什么（你写的字、笔迹的图、称呼、他记得的事、最近几轮对话）、
//  发给谁（DeepSeek，一家中国公司，提供大模型服务）、隐私政策在哪、画勾表示同意。
//  不写原著人名：身份要等用户问起才揭露。
//
//  文案跟随系统语言（中 / 英，`Localizable.xcstrings`）：手写的同意书交给排版器、印刷体交给 `Text(String)`，
//  两者都不会替你查翻译，所以在这里取本地化后的字符串。
//
import Foundation
nonisolated enum ConsentSettings {
    /// 勾的判别门槛（`ConsentMark.classify`）。单位：字高倍数 / 比例 / 度。
    ///
    /// **全部未经验证**：按合成笔迹定的起点（标准勾、反向勾、两笔勾都判对；叉、横线、圈、N、乱划都不误判，
    /// 见 `ConsentMarkTests`）。打算这样验：真机上让几个人各画 10 个勾、10 个叉、10 条横线、10 个圈，
    /// 核对误判，再调。
    static let mark = ConsentMarkThresholds(
        // 外接框长边至少半个字高（约 4.5 mm）：更小的是手指点了一下或蹭了一下。
        minimumSpanGlyphHeights: 0.5,
        // 两笔画成的勾，收笔到起笔相距不到 0.35 个字高（约 3 mm）算接上。
        joinGapGlyphHeights: 0.35,
        // 拐点按弧长落在全笔的 10%–60%：勾是左短右长，拐点靠前；太靠两端就没有那条臂。
        vertexMinArcShare: 0.1,
        vertexMaxArcShare: 0.6,
        // 每条臂的端点至少比拐点高出臂长的 25%：两臂都要往上。
        armMinRiseShare: 0.25,
        // 两臂夹角 25°–130°：更尖像一道来回描的线，更平像一道横线。
        vertexMinAngleDegrees: 25,
        vertexMaxAngleDegrees: 130,
        // 右臂至少是左臂的 0.8 倍：允许两臂差不多长的 V，不认左长右短（那是反着的勾）。
        rightArmMinRatio: 0.8,
        // 每条臂端点连线 ÷ 墨迹长 ≥ 0.75：臂大致是直的。
        armMinStraightness: 0.75
    )

    /// 「？」手写的同意书。中间的换行就是他写字时的分段。
    /// - Parameter bundle: 取哪种语言（测试传 en / zh-Hans 的 lproj，生产用主包、跟随系统语言）。
    static func noticeLines(bundle: Bundle = .main) -> String {
        String(localized: "开始之前，先说清楚：\n你写的字、这一页笔迹的图、你的称呼、我记得的事和最近几轮对话，会发给 DeepSeek（一家中国公司，提供大模型服务），用来读懂你、写回应。\n隐私政策印在下面。\n同意，就在纸上画一个勾。",
               bundle: bundle,
               comment: "开场同意书，由「？」手写：发什么、发给谁、隐私政策在哪、画勾表示同意。四件事都不能少；不写原著人名")
    }

    /// 同意书下面那行印刷体提示（系统说的话）。
    static let hint = String(localized: "画一个勾，表示同意。", comment: "开场同意书下面的印刷体提示")

    /// 隐私政策链接前面的字（后面接网址）。
    static let privacyPolicyLabel = String(localized: "隐私政策：", comment: "开场同意书下面，隐私政策网址前面的标签")

    /// 隐私政策网址：App 界面语言以 zh 开头给中文版，否则给英文版。
    ///
    /// 托管在海外后端 Worker 的 `/privacy`（2026-12-17 定，原先的 GitHub Pages 占位作废：仓库是 private）。
    /// 那一页按 `?lang=` 选语言，没带时才看浏览器的 Accept-Language、且非 en 开头一律给中文（`server/src/privacy/page.ts`）。
    /// 所以这里**总是带上 `?lang=`**：打开它的是 Safari，Safari 的语言不一定等于这个 App 的界面语言
    /// （系统设置里能给单个 App 换语言），而且日语、法语等系统按浏览器规则会拿到中文版，按本 App 的规则该是英文版。
    /// 大陆用户以后走已备案域名时（`hosting-decision.md` §6.2）再按地区换主机名。
    /// 两个字面量都是合法网址，强制解包只会在有人把它改坏时崩在开发期。
    static func privacyPolicyURL(preferredLocalization: String? = Bundle.main.preferredLocalizations.first) -> URL {
        if preferredLocalization?.hasPrefix("zh") == true {
            return URL(string: "https://tomriddlesdiary.yuan7407.workers.dev/privacy?lang=zh")!
        }
        return URL(string: "https://tomriddlesdiary.yuan7407.workers.dev/privacy?lang=en")!
    }
}
