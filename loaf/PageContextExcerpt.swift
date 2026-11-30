import Foundation

nonisolated enum PageContextExcerpt {
    struct Result {
        let text: String
        let truncated: Bool
    }
    private struct Block {
        let index: Int
        let heading: String
        let text: String
        let score: Int
    }
    static func select(_ text: String, query: String?, limit: Int = 12_000) -> Result {
        guard limit > 0 else { return Result(text: "", truncated: !text.isEmpty) }
        guard text.count > limit else { return Result(text: text, truncated: false) }
        let ignored: Set<String> = [
            "the", "and", "this", "that", "what", "which", "where", "when", "why", "how", "does", "with", "from",
            "about", "page", "summarize", "summary", "please", "can", "you", "are", "for",
        ]
        let terms = Set(
            (query ?? "").lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init).filter {
                $0.count > 2 && !ignored.contains($0)
            })
        var heading = ""
        var blocks: [Block] = []
        for line in text.components(separatedBy: .newlines) where !line.trimmingCharacters(in: .whitespaces).isEmpty {
            if line.hasPrefix("#") {
                heading = String(line.prefix(300))
                continue
            }

            let chars = Array(line)
            for start in stride(from: 0, to: chars.count, by: 1_200) {
                let value = String(chars[start..<min(start + 1_200, chars.count)])
                let lower = value.lowercased()
                let headingScore = terms.filter { heading.lowercased().contains($0) }.count
                let score = terms.filter { lower.contains($0) }.count * 5 + headingScore * 2
                blocks.append(Block(index: blocks.count, heading: heading, text: value, score: score))
            }
        }
        guard !blocks.isEmpty else { return Result(text: String(text.prefix(limit)), truncated: true) }
        var selected = Set<Int>()
        var remaining = limit - 100
        func take(_ block: Block) {
            let cost = block.text.count + block.heading.count + 40
            guard cost <= remaining, selected.insert(block.index).inserted else { return }
            remaining -= cost
        }
        take(blocks[0])
        if !terms.isEmpty {
            for block in blocks.sorted(by: { $0.score == $1.score ? $0.index < $1.index : $0.score > $1.score })
            where block.score > 0 {
                take(block)
            }
        }

        let slots = min(8, blocks.count)
        for offset in 0..<slots { take(blocks[offset * (blocks.count - 1) / max(1, slots - 1)]) }
        for block in blocks { take(block) }
        var pieces: [String] = []
        var previous = -1
        var lastHeading = ""
        for index in selected.sorted() {
            let block = blocks[index]
            if index > previous + 1 { pieces.append("[… sections omitted …]") }
            if !block.heading.isEmpty, block.heading != lastHeading {
                pieces.append(block.heading)
                lastHeading = block.heading
            }
            pieces.append(block.text)
            previous = index
        }
        if previous < blocks.count - 1 { pieces.append("[… sections omitted …]") }
        let excerpt = pieces.joined(separator: "\n\n")
        return Result(text: String((excerpt.isEmpty ? text : excerpt).prefix(limit)), truncated: true)
    }
}
