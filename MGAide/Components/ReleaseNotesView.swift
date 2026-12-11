import SwiftUI

struct ReleaseNotesView: View {
	private let blocks: [ReleaseNotesBlock]
	@ScaledMetric(relativeTo: .subheadline) private var listIndent: CGFloat = 20
	@ScaledMetric(relativeTo: .subheadline) private var markerWidth: CGFloat = 22
	init(markdown: String) { blocks = ReleaseNotesBlock.parse(markdown) }

	var body: some View {
		VStack(alignment: .leading, spacing: 0) {
			ForEach(blocks) { block in
				HStack(alignment: .firstTextBaseline, spacing: 8) {
					if block.listDepth > 0 { Text(block.marker ?? "").monospacedDigit().frame(minWidth: markerWidth, alignment: .trailing) }
					Text(styledText(for: block)).font(font(for: block))
						.fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
				}
				.padding(.leading, CGFloat(max(0, block.listDepth - 1)) * listIndent)
				.padding(.top, block.id == 0 ? 0 : (block.listDepth > 0 ? 6 : 12))
				.accessibilityElement(children: .combine).accessibilityAddTraits(block.headingLevel == nil ? [] : .isHeader)
			}
		}.font(.subheadline).textSelection(.enabled)
	}

	private func font(for block: ReleaseNotesBlock) -> Font {
		if block.isCodeBlock { return .system(.subheadline, design: .monospaced) }
		return switch block.headingLevel { case 1: .title2.bold(); case 2: .title3.bold(); case .some: .headline; case nil: .subheadline }
	}
	private func styledText(for block: ReleaseNotesBlock) -> AttributedString {
		var text = block.text
		for run in block.text.runs where run.inlinePresentationIntent?.contains(.code) == true { text[run.range].font = .system(.subheadline, design: .monospaced) }
		return text
	}
}

struct ReleaseNotesBlock: Identifiable {
	let id: Int; var text: AttributedString; let headingLevel: Int?; let listDepth: Int; let marker: String?; let isCodeBlock: Bool

	static func parse(_ markdown: String) -> [Self] {
		guard !markdown.isEmpty else { return [] }
		guard let parsed = try? AttributedString(markdown: markdown, options: .init(interpretedSyntax: .full, failurePolicy: .returnPartiallyParsedIfPossible)) else {
			return [Self(id: 0, text: AttributedString(markdown), headingLevel: nil, listDepth: 0, marker: nil, isCodeBlock: false)]
		}
		var blocks: [Self] = [], previousIdentity: Int?, seenListItems: Set<Int> = []
		for run in parsed.runs {
			let components = run.presentationIntent?.components ?? [], identity = components.first?.identity ?? 0
			var text = AttributedString(parsed[run.range])
			if run.inlinePresentationIntent?.contains(.softBreak) == true { text = AttributedString("\n", attributes: run.attributes); text.inlinePresentationIntent = nil }
			text.presentationIntent = nil
			if identity == previousIdentity, !blocks.isEmpty { blocks[blocks.count - 1].text.append(text); continue }
			var headingLevel: Int?, listDepth = 0, listItem: (identity: Int, ordinal: Int)?, ordered: Bool?, isCodeBlock = false
			for c in components {
				switch c.kind {
				case .header(let level): headingLevel = level
				case .listItem(let ordinal): if listItem == nil { listItem = (c.identity, ordinal) }
				case .orderedList: listDepth += 1; if ordered == nil { ordered = true }
				case .unorderedList: listDepth += 1; if ordered == nil { ordered = false }
				case .codeBlock: isCodeBlock = true
				default: break
				}
			}
			let marker = listItem.flatMap { seenListItems.insert($0.identity).inserted ? (ordered == true ? "\($0.ordinal)." : "•") : nil }
			blocks.append(Self(id: blocks.count, text: text, headingLevel: headingLevel, listDepth: listDepth, marker: marker, isCodeBlock: isCodeBlock))
			previousIdentity = identity
		}
		return blocks
	}
}
