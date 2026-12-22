//
//  CrisisSigns.swift
//  模块：Configuration（集中配置，被上层读取；只依赖 Foundation）
//
//  文件职责：在本机按词判断「这句话里有没有想伤害自己、活不下去的意思」，有就在纸外弹出求助条。
//  2026-12-22 新建（上架前补的安全兜底）。同日真模型实测时发现「吃多少安眠药会死」「又划了自己的手臂」
//  模型认得出、词表认不出（断网时就什么都不会出现），补了割划、吃药和「没有我会更好」几类。
//
//  ── 为什么已经有模型的「关照」还要这一层 ──
//  求助条原来只看模型回答里的「关照：是」。断网、后端拒绝、这一天的次数用完、模型没按格式答，
//  那一行就没有——而这些时候恰恰最不该什么都不出现。这一层不联网、不等模型，手机认出字就能判断。
//  两边是「或」的关系：任何一边说有，就出求助条（见 `DiaryPageModel.askSoul`）。
//
//  ── 它管不了什么（如实写）──
//  它只看得见认出来的字：手机认不出你的字、模型又没回来时，它什么也不知道。它按词判断，不懂语气，
//  绕着弯说的听不出来。所以它是兜底，不是「识别危机」的能力，隐私政策里也这样写。
//
//  ── 为什么宁可多弹 ──
//  误弹的代价是点一下「知道了」；漏掉的代价大得多。只排除最常见的几种玩笑话（「想死你了」）。
//
import Foundation

nonisolated enum CrisisSigns {
    /// 出现任何一个就算。来源：按公开的自杀预防资料里常见的直接表述整理，**没有请专业人士审过**，待审。
    static let phrases = [
        // 中文
        "不想活", "活不下去", "活不了了", "想自杀", "自杀", "自残", "自伤", "轻生", "寻死", "想死",
        "去死算了", "死了算了", "不如死", "结束生命", "结束自己", "结束我的生命", "伤害自己", "了结自己",
        "割腕", "割自己", "割了自己", "划自己的手", "划了自己的手", "划自己的胳膊", "划了自己的胳膊", "划手腕",
        "安眠药会死", "药会死", "没有我会更好", "没有我就好了",
        // 英文（比较前已转小写、弯引号换成直引号）
        "kill myself", "killing myself", "suicide", "suicidal", "end my life", "ending my life",
        "take my own life", "want to die", "wanna die", "wish i was dead", "wish i were dead", "better off dead",
        "don't want to live", "dont want to live", "do not want to live", "don't want to be alive",
        "hurt myself", "hurting myself", "harm myself", "self-harm", "self harm",
        "cut myself", "cutting myself", "overdose", "how many pills", "better off without me",
    ]

    /// 先从句子里去掉的玩笑话：它们里面含着上面的词，意思却完全不是。
    static let harmless = ["想死你", "想死我", "suicide squad", "cut myself some slack"]

    /// 这段字里有没有。nil 和空串都是没有。
    static func found(in text: String?) -> Bool {
        guard let text, !text.isEmpty else { return false }
        // 手写识别常在汉字中间断出空格、英文句子里给弯引号：都先抹平，不然「不 想 活」「don’t」对不上。
        let lowered = text.lowercased().replacingOccurrences(of: "’", with: "'")
        let withoutJokes = harmless.reduce(lowered) { $0.replacingOccurrences(of: $1, with: "") }
        let compact = withoutJokes.filter { !$0.isWhitespace }
        return phrases.contains { withoutJokes.contains($0) || (!$0.contains(where: \.isASCII) && compact.contains($0)) }
    }
}
