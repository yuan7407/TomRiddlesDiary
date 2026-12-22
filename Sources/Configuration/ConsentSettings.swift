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
//  同意书必须说清六件事，一件都不能少：回你的是 AI 不是真人、发什么（你写的字、笔迹的图、称呼、他记得的事、
//  最近几轮对话）、经我们的服务器发给谁（DeepSeek，一家中国公司，提供大模型服务）、隐私政策在哪、
//  已满 `minimumAge` 周岁、画勾表示同意。不写原著人名：身份要等用户问起才揭露。
//
//  2026-12-22 加「AI 不是真人」和年龄（用户定，先 18，同日改 13）：供应商条款要求向最终用户说明内容由 AI 生成，
//  隐私政策也写了年龄；一个勾同时确认这两件事，不另加第二道手续。同意书内容变了就把 `noticeVersion` 加一：
//  按旧版同意过的人没见过新写的这几条，旧的勾不算数，下次翻开重新问。
//  换大模型供应商时，这里的公司名、隐私政策第 3、4 节、支持页要一起改（清单见 server/README.md「换上游」）。
//
//  文案跟随系统语言（中 / 英，`Localizable.xcstrings`）：手写的同意书交给排版器、印刷体交给 `Text(String)`，
//  两者都不会替你查翻译，所以在这里取本地化后的字符串。
//
import Foundation
nonisolated enum ConsentSettings {
    /// 用这本日记要满几岁（周岁）。2026-12-22 用户定 13：App 自己要求的年龄高于商店分级时，Apple 要求把分级调上去，
    /// 写 18 就只能是 18+，13 才能和 13+ 分级对上。同意书、提示都从这里取；
    /// 隐私政策第 8 节和支持页是手写的正文，改这个数时要一起改。
    static let minimumAge = 13

    /// 同意书的版本。内容有实质变化（发什么、发给谁、年龄、是不是 AI）就加一，旧版的同意随之失效。
    /// 1 = 2026-12-15 第一版（那时存下的记录里没有版本号）；2 = 2026-12-22 加 AI 身份、经我们的服务器、年龄（18）；
    /// 3 = 同日年龄改为 13（隐私政策第 10 条写了：年龄要求变了会重新请你同意）。
    static let noticeVersion = 3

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
    /// 中文那版的年龄在 `Localizable.xcstrings` 里直接写汉字「十三」，不用占位：手写体的阿拉伯数字 3 转折很方，
    /// 2026-12-22 截图上「13」读成了「15」。改 `minimumAge` 时那里要一起改，`ConsentFlowTests` 会比对两边。
    /// - Parameter bundle: 取哪种语言（测试传 en / zh-Hans 的 lproj，生产用主包、跟随系统语言）。
    static func noticeLines(bundle: Bundle = .main) -> String {
        String(localized: "开始之前，先说清楚：\n回你的是 AI，不是真人。\n你写的字、这一页笔迹的图、你的称呼、我记得的事和最近几轮对话，会经我们的服务器发给 DeepSeek（一家中国公司，提供大模型服务），用来写回应。\n隐私政策印在下面。\n已满 \(minimumAge) 周岁，也同意，就画一个勾。",
               bundle: bundle,
               comment: "开场同意书，由「？」手写：回你的是 AI、发什么、发给谁、隐私政策在哪、年龄、画勾表示同意。六件事都不能少；不写原著人名。占位是最低年龄")
    }

    /// 同意书下面那行印刷体提示（系统说的话）。
    static let hint = String(localized: "画一个勾，表示你已满 \(minimumAge) 周岁并且同意。", comment: "开场同意书下面的印刷体提示。占位是最低年龄")

    /// 隐私政策链接前面的字（后面接网址）。
    static let privacyPolicyLabel = String(localized: "隐私政策：", comment: "开场同意书下面，隐私政策网址前面的标签")

    /// 隐私政策网址：App 界面语言以 zh 开头给中文版，否则给英文版。
    ///
    /// 托管在海外后端 Worker 的 `/privacy`（2026-12-17 定，原先的 GitHub Pages 占位作废：仓库是 private）。
    /// 那一页按 `?lang=` 选语言，没带时才看浏览器的 Accept-Language、且非 en 开头一律给中文（`server/src/privacy/page.ts`）。
    /// 所以这里**总是带上 `?lang=`**：打开它的是 Safari，Safari 的语言不一定等于这个 App 的界面语言
    /// （系统设置里能给单个 App 换语言），而且日语、法语等系统按浏览器规则会拿到中文版，按本 App 的规则该是英文版。
    /// 大陆用户以后走已备案域名时（`hosting-decision.md` §6.2）再按地区换主机名。
    static func privacyPolicyURL(preferredLocalization: String? = Bundle.main.preferredLocalizations.first) -> URL {
        publicPage("privacy", preferredLocalization: preferredLocalization)
    }

    /// 支持页：联系邮箱、怎么举报一句不合适的回应。冥想盆最后一页那一行打开它（2026-12-22 加）。
    /// 为什么是网页而不是直接开邮件：手机上不一定配了邮箱；而且邮件正文里不该预先带上任何日记内容，由你自己决定写什么。
    static func supportURL(preferredLocalization: String? = Bundle.main.preferredLocalizations.first) -> URL {
        publicPage("support", preferredLocalization: preferredLocalization)
    }

    /// 我们自己的对外页面。路径是上面写死的两个词，拼出来一定合法，强制解包只会在有人把它改坏时崩在开发期。
    private static func publicPage(_ path: String, preferredLocalization: String?) -> URL {
        let language = InterfaceLanguage.isChinese(preferredLocalization) ? "zh" : "en"
        return URL(string: "https://tomriddlesdiary.yuan7407.workers.dev/\(path)?lang=\(language)")!
    }
}
