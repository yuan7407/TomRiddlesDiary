//
//  VignetteMenu.swift
//  模块：Oracle（只许 import Foundation，门禁在管）
//
//  文件职责：回应边上小画的「菜单」——每个小画的标签和它对应的话题（计划 V2，2026-12-15，决策 99）。
//  模型从这张菜单里选一个标签写在「小画：」那一行（提示段见 `ReplyTagsPrompt.vignetteSection`）。
//
//  ── 为什么清单是数据而不是代码 ──
//  用户要先做 10 个、以后扩到 100 个。清单写在 `Sources/Resources/Vignettes.json`，加一个小画只是加一项（标签、话题、笔画），
//  不加任何 `switch` 分支。这里只解 `label` 与 `topic`；同一个文件里的笔画由 Handwriting 层的 `VignetteCatalog` 读
//  （Oracle 只管「说什么」，不认识笔画）。两边读的是同一份文件，标签只定义一次。
//
import Foundation

nonisolated struct VignetteMenu: Equatable, Sendable {
    nonisolated struct Item: Decodable, Equatable, Sendable {
        /// 模型写回来的那个词，也是 `VignetteCatalog` 里查笔画的键。
        let label: String
        /// 什么话题才出它（给模型看的简短提示，≤ `VignetteLook.maxTopicHintCharacters` 字）。
        let topic: String
    }

    /// 按文件里的顺序。
    let items: [Item]

    var labels: Set<String> { Set(items.map(\.label)) }

    static func decode(_ data: Data) throws -> VignetteMenu {
        VignetteMenu(items: try JSONDecoder().decode([Item].self, from: data))
    }

    /// 包里的 `Vignettes.json`。读不到抛错：那是打包错误，由调用方如实报出来。
    static func bundled(in bundle: Bundle = .main) throws -> VignetteMenu {
        guard let url = bundle.url(forResource: "Vignettes", withExtension: "json") else {
            throw CocoaError(.fileNoSuchFile)
        }
        return try decode(Data(contentsOf: url))
    }
}
