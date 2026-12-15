//
//  ReplyTagsPrompt.swift
//  模块：Oracle（只许 import Foundation，门禁在管）
//
//  文件职责：五行回答之后追加的「标签」提示段（2026-12-15 起）。第一段是冥想盆的「主题：」（计划 Q1，决策 98），
//  第二段是回应边上的「小画：」（计划 V2，决策 99）。
//  由 `OracleAssembly.systemPrompt(for:)` 拼在 `SoulSystemPrompt.compose(persona)` 后面。
//
//  ── 为什么放在人设之外、单独一个文件 ──
//  · 主题是给 App 自己用的分组标签，不是他说话的方式；改人设（Persona.json）不该连带改它，反过来也一样。
//  · 并行分支在改 `SoulPersona.swift` 的开场与身份那几段；标签段放在这里，合并时两边不碰同一段字符串。
//  · 主题清单只在 `PensieveLook.topics` 定义一次，这里插值，解析（`ReadingReply.topic`）也只认那一份。
//
//  ── 成本 ──
//  这一段约 60 个汉字，清单每多一个主题多约 2–4 个 token；每轮回答多一行（约 5 个 token）。
//  system prompt 每轮相同，便于供应商做前缀缓存（缓存是否计费更便宜以供应商官方文档为准，本文件未核实）。
//
//  ── 为什么由模型顺带给，而不是翻看时再归纳或本地规则（待决点 D，推荐方案，待用户确认）──
//  不多花一次请求、看得懂上下文、翻看时离线可用、不多发数据；代价是每轮多几个 token、分类粒度粗。
//  翻看时再归纳要把全部历史再发一遍、要联网等；本地关键词认不出心情。
//
//  ── 小画（V2）：为什么也由模型选，以及清单变长时的成本 ──
//  「话题精准对上才出」要懂这句话在说什么（「心里也在下雨」是雨，「雨伞忘带了」未必），本地关键词做不到；
//  模型本来就在读这一句，顺带多写一行不多花一次请求。默认写「无」，对不上、拿不准、关照为是都写「无」；
//  本地再拦一道（`VignetteGate`：危机轮次、清单外、限频），不全信模型。
//  成本：清单每项一行「标签：话题」，约 15–20 个 token；现在 10 项约 200 token/轮，扩到 100 项约 1.5–2k token/轮。
//  控制办法：① 话题提示 ≤ `VignetteLook.maxTopicHintCharacters` 字（`VignetteTests` 守着）；② 清单放在每轮相同的
//  system prompt 末尾，便于供应商做前缀缓存——DeepSeek 缓存命中是否计费更便宜**未核实**（2026-12-15 打不开它的文档页），
//  接安全后端（G 组）前按官方文档复核；③ 再长就按大类分组，prompt 里只给类名与少数代表，类内再细分。
//
import Foundation

nonisolated enum ReplyTagsPrompt {
    /// 「主题」那一段。
    /// - Parameters:
    ///   - topics: 可选的主题（`PensieveLook.topics`）。
    ///   - fallback: 都不贴近时写的那个词（`PensieveLook.fallbackTopic`）。
    static func topicSection(_ topics: [String], fallback: String) -> String {
        """

        ————
        在上面五行之后再加一行（只给本子自己分类用，不写在纸上）：
        主题：<从 \(topics.joined(separator: "、")) 里选一个最贴近他这一句的；都不贴近写 \(fallback)>
        """
    }

    /// 「小画」那一段：一行格式说明 + 清单每项一行「标签：话题」。
    /// - Parameter menu: 小画清单（`Vignettes.json`）。
    static func vignetteSection(_ menu: VignetteMenu) -> String {
        let lines = menu.items.map { "\($0.label)：\($0.topic)" }.joined(separator: "\n")
        return """

        再加一行（也只给本子自己用，不写在纸上，回应里也不要提它）：
        小画：<只在他这一句明确写到下面某个话题时，从清单里选一个标签；对不上、拿不准、或关照为是，一律写 无>
        小画清单（标签：话题）：
        \(lines)
        """
    }
}
