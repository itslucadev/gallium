import SwiftUI

/// Text from a model with headings, lists, quotes and code. Images are left out, so that an answer can never load
/// anything from the network, and only web and mail links can be clicked.
struct MarkdownText: View {
    let blocks: [MarkdownBlock]

    init(_ source: String) {
        blocks = MarkdownBlock.parse(source)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                view(of: block).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .font(.system(size: 13.5))
        .lineSpacing(3)
        .tint(.amberInk)
        .textSelection(.enabled)
    }

    @ViewBuilder private func view(of block: MarkdownBlock) -> some View {
        switch block.kind {
        case .paragraph: Text(block.text)
        case .heading(let level):
            Text(block.text)
                .font(.system(size: level == 1 ? 17 : level == 2 ? 15 : 13.5, weight: .semibold))
                .padding(.top, 2)
                .accessibilityAddTraits(.isHeader)
        case .item(let mark, let depth):
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(verbatim: mark).foregroundStyle(.secondary).monospacedDigit()
                Text(block.text)
            }
            .padding(.leading, CGFloat(depth) * 16)
            .accessibilityElement(children: .combine)
        case .quote:
            Text(block.text)
                .foregroundStyle(.secondary)
                .padding(.leading, Space.medium)
                .overlay(alignment: .leading) { Capsule().fill(.primary.opacity(0.2)).frame(width: 3) }
        case .code:
            ScrollView(.horizontal) {
                Text(block.text).font(.system(size: 12, design: .monospaced)).fixedSize().padding(10)
            }
            .scrollIndicators(.never)
            .background(.primary.opacity(0.06), in: .rect(cornerRadius: 8, style: .continuous))
        case .row(let isHeader):
            Text(block.text).fontWeight(isHeader ? .semibold : .regular).monospacedDigit()
        case .rule: Divider()
        }
    }
}

struct MarkdownBlock: Equatable {
    enum Kind: Equatable {
        case paragraph, quote, code, rule
        case heading(Int)
        case item(mark: String, depth: Int)
        /// One row of a table, its cells separated by a wide space.
        case row(isHeader: Bool)
    }

    let kind: Kind
    var text: AttributedString

    static func parse(_ source: String) -> [MarkdownBlock] {
        let options = AttributedString.MarkdownParsingOptions(
            allowsExtendedAttributes: false, interpretedSyntax: .full,
            failurePolicy: .returnPartiallyParsedIfPossible)
        guard let parsed = try? AttributedString(markdown: source, options: options) else {
            return [MarkdownBlock(kind: .paragraph, text: AttributedString(source))]
        }
        var blocks: [MarkdownBlock] = []
        var previous: Place?
        for run in parsed.runs {
            guard run.imageURL == nil else { continue }
            let place = Place(run.presentationIntent)
            var text = AttributedString(parsed[run.range])
            text.presentationIntent = nil
            if let link = run.link, !["https", "http", "mailto"].contains(link.scheme?.lowercased()) {
                text.link = nil
            }
            if run.inlinePresentationIntent?.contains(.code) == true {
                text.font = .system(size: 12.5, design: .monospaced)
            }
            if let previous, previous.block == place.block, let last = blocks.indices.last {
                if previous.cell != place.cell { blocks[last].text += AttributedString("\u{2003}") }
                blocks[last].text += text
            } else {
                blocks.append(MarkdownBlock(kind: place.kind(isContinuation: previous?.item == place.item), text: text))
            }
            previous = place
        }
        for index in blocks.indices where blocks[index].kind == .code {
            while blocks[index].text.characters.last?.isNewline == true {
                blocks[index].text.characters.removeLast()
            }
        }
        return blocks
    }

    /// Where a piece of text belongs.
    private struct Place {
        var block = 0
        var cell: Int?
        var item: Int?
        private var base = Kind.paragraph
        private var mark = "•"
        private var depth = -1

        init(_ intent: PresentationIntent?) {
            guard let components = intent?.components else { return }
            // Innermost first.
            block = components.first?.identity ?? 0
            for component in components {
                switch component.kind {
                case .header(let level): base = .heading(level)
                case .codeBlock: base = .code
                case .blockQuote: if base == .paragraph { base = .quote }
                case .thematicBreak: base = .rule
                case .tableCell: cell = component.identity
                case .tableHeaderRow:
                    base = .row(isHeader: true)
                    block = component.identity
                case .tableRow:
                    base = .row(isHeader: false)
                    block = component.identity
                case .listItem(let ordinal):
                    if item == nil {
                        item = component.identity
                        mark = "\(ordinal)."
                    }
                case .orderedList, .unorderedList:
                    if depth < 0, component.kind == .unorderedList { mark = "•" }
                    depth += 1
                default: break
                }
            }
        }

        func kind(isContinuation: Bool) -> Kind {
            guard item != nil, base == .paragraph else { return base }
            // A second paragraph of the same item has no mark of its own.
            return .item(mark: isContinuation ? "\u{2002}" : mark, depth: max(depth, 0))
        }
    }
}
