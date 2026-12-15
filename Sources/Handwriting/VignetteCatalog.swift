//
//  VignetteCatalog.swift
//  模块：Handwriting（纯逻辑：只依赖 Foundation / CoreGraphics）
//
//  文件职责：回应边上小画的笔画（计划 V1，2026-12-15，决策 99）：标签 → 一幅按笔顺写好的小画（`UnitDrawing`）。
//
//  数据在 `Sources/Resources/Vignettes.json`，一个数组，每项 `{"label", "topic", "strokes"}`；Oracle 层的 `VignetteMenu`
//  读同一个文件的 label 与 topic。加一个小画只是加一项数据，不改代码（用户要先做 10 个、以后扩到 100 个）。
//  这 10 个的笔画是 2026-12-15 由 Agent 在单位方框里写的坐标（待用户看 previews 确认）；格式和 `PencilStrokeReader`
//  读出的折线一样，以后可以换成真人在 App 里画一遍录下来的笔。
//
//  读不出来、坐标越界、标签重复都抛错，不跳过某一项：少了一项而无人知道，模型选了它也画不出来。
//
import Foundation

nonisolated struct VignetteCatalog: Equatable, Sendable {
    /// 按文件里的顺序。
    let labels: [String]
    private let drawings: [String: UnitDrawing]

    enum Failure: Error, Equatable {
        /// 同一个标签出现了两次。
        case duplicateLabel(String)
    }

    /// 一项：标签 + 笔画。`UnitDrawing` 从同一个对象里读 `strokes`，`topic` 这里用不上。
    private struct Entry: Decodable {
        let label: String
        let drawing: UnitDrawing

        private enum CodingKeys: String, CodingKey { case label }

        init(from decoder: Decoder) throws {
            label = try decoder.container(keyedBy: CodingKeys.self).decode(String.self, forKey: .label)
            drawing = try UnitDrawing(from: decoder)
        }
    }

    static func decode(_ data: Data) throws -> VignetteCatalog {
        let entries = try JSONDecoder().decode([Entry].self, from: data)
        var drawings: [String: UnitDrawing] = [:]
        for entry in entries {
            guard drawings[entry.label] == nil else { throw Failure.duplicateLabel(entry.label) }
            drawings[entry.label] = entry.drawing
        }
        return VignetteCatalog(labels: entries.map(\.label), drawings: drawings)
    }

    /// 包里的 `Vignettes.json`。读不到抛错（打包错误）。
    static func bundled(in bundle: Bundle = .main) throws -> VignetteCatalog {
        guard let url = bundle.url(forResource: "Vignettes", withExtension: "json") else {
            throw CocoaError(.fileNoSuchFile)
        }
        return try decode(Data(contentsOf: url))
    }

    /// 这个标签的小画；清单外返回 nil。
    func drawing(for label: String) -> UnitDrawing? {
        drawings[label]
    }
}
