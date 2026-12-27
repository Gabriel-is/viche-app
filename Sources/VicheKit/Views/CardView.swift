import SwiftUI

/// Draws an agent's card natively from its fixed block types. Plain text
/// only: no HTML, no images, no links, nothing fetched. Taps go back to the
/// agent that posted the card (VicheService.cardAction).
public struct CardView: View {
    @Environment(\.palette) var p
    let card: Card
    let compact: Bool
    let compactBlocks: Int
    let onAction: (CardAction) -> Void

    public init(card: Card, compact: Bool = false, compactBlocks: Int = 3, onAction: @escaping (CardAction) -> Void = { _ in }) {
        self.card = card; self.compact = compact; self.compactBlocks = compactBlocks; self.onAction = onAction
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: compact ? 6 : 10) {
            if let t = card.title, !t.isEmpty {
                Text(t).font(compact ? .system(size: 15, design: .serif) : VFont.title).foregroundStyle(p.text).lineLimit(compact ? 1 : 3)
            }
            // A widget has room for a few lines: the first blocks, no buttons.
            let shown = compact ? Array(card.blocks.filter { if case .buttons = $0 { return false }; return true }.prefix(compactBlocks)) : card.blocks
            ForEach(Array(shown.enumerated()), id: \.offset) { _, b in block(b) }
        }
        .padding(compact ? 10 : 14)
        .frame(maxWidth: compact ? .infinity : 520, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 6).fill(p.surface))
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(p.border))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("card")
    }

    func toneColor(_ t: CardTone) -> Color {
        switch t { case .ok: return p.ok; case .warn: return p.warn; case .bad: return p.bad; case .neutral: return p.tertiary }
    }

    @ViewBuilder func block(_ b: CardBlock) -> some View {
        switch b {
        case .text(let t, let style):
            Text(t).font(style == "heading" ? .system(size: 16, weight: .semibold) : style == "caption" ? VFont.caption : VFont.meta)
                .foregroundStyle(style == "caption" ? p.tertiary : p.text)
                .fixedSize(horizontal: false, vertical: true)
        case .status(let label, let value, let tone):
            HStack(spacing: 8) {
                Circle().fill(toneColor(tone)).frame(width: 8, height: 8)
                Text(label).font(VFont.meta).foregroundStyle(p.text)
                Spacer(minLength: 8)
                Text(value).font(VFont.meta).foregroundStyle(p.secondary).multilineTextAlignment(.trailing)
            }
            .accessibilityElement(children: .combine)
        case .progress(let label, let value, let caption):
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(label).font(VFont.meta).foregroundStyle(p.text)
                    Spacer()
                    Text("\(Int((value * 100).rounded()))%").font(.system(size: 12, design: .monospaced)).foregroundStyle(p.secondary)
                }
                GeometryReader { g in
                    ZStack(alignment: .leading) {
                        RoundedRectangle(cornerRadius: 1).fill(p.elevated)
                        RoundedRectangle(cornerRadius: 1).fill(p.accent).frame(width: g.size.width * value)
                    }
                }
                .frame(height: 4)
                if let c = caption { Text(c).font(VFont.caption).foregroundStyle(p.tertiary) }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(label), \(Int((value * 100).rounded())) percent")
        case .checklist(let id, let items, let editable):
            VStack(alignment: .leading, spacing: 2) {
                ForEach(items.prefix(compact ? 4 : 50)) { item in
                    Button {
                        onAction(CardAction(block: id, item: item.id, value: !item.done, revision: card.revision))
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: item.done ? "checkmark.square.fill" : "square").foregroundStyle(item.done ? p.ok : p.tertiary)
                            Text(item.label).font(VFont.meta).foregroundStyle(item.done ? p.secondary : p.text).strikethrough(item.done, color: p.tertiary)
                            Spacer(minLength: 0)
                        }
                        .frame(minHeight: compact ? 22 : 36)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(!editable || compact)
                }
            }
        case .poll(let id, let question, let options, let mine, let closed):
            let total = max(1, options.reduce(0) { $0 + $1.votes })
            VStack(alignment: .leading, spacing: 6) {
                Text(question).font(.system(size: 15, weight: .medium)).foregroundStyle(p.text)
                ForEach(options) { o in
                    Button { onAction(CardAction(block: id, item: o.id, revision: card.revision)) } label: {
                        ZStack(alignment: .leading) {
                            GeometryReader { g in
                                RoundedRectangle(cornerRadius: 2).fill(mine == o.id ? p.accent.opacity(0.18) : p.elevated.opacity(0.6))
                                    .frame(width: max(4, g.size.width * Double(o.votes) / Double(total)))
                            }
                            HStack {
                                if mine == o.id { Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)).foregroundStyle(p.accentText) }
                                Text(o.label).font(VFont.meta).foregroundStyle(p.text)
                                Spacer()
                                Text("\(o.votes)").font(.system(size: 12, design: .monospaced)).foregroundStyle(p.secondary)
                            }
                            .padding(.horizontal, 8)
                        }
                        .frame(minHeight: compact ? 24 : 40)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(closed || compact)
                    .accessibilityLabel("\(o.label), \(o.votes) votes\(mine == o.id ? ", your vote" : "")")
                }
                if closed { MonoLabel("Poll closed") }
            }
        case .buttons(let id, let items):
            if !compact {
                HStack(spacing: 8) {
                    ForEach(items) { i in
                        Button { onAction(CardAction(block: id, item: i.id, revision: card.revision)) } label: {
                            Text(i.label).font(.system(size: 15, weight: .medium))
                                .padding(.horizontal, 14).frame(minHeight: 40)
                                .foregroundStyle(i.style == "primary" ? p.onAccent : i.style == "destructive" ? p.bad : p.text)
                                .background(RoundedRectangle(cornerRadius: 6).fill(i.style == "primary" ? p.accent : p.elevated))
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("card.button.\(i.id)")
                    }
                }
            }
        case .table(let cols, let rows):
            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 4) {
                if !cols.isEmpty {
                    GridRow { ForEach(Array(cols.enumerated()), id: \.offset) { _, c in MonoLabel(c) } }
                }
                ForEach(Array(rows.prefix(compact ? 3 : Card.maxTableRows).enumerated()), id: \.offset) { _, r in
                    GridRow { ForEach(Array(r.enumerated()), id: \.offset) { _, cell in Text(cell).font(VFont.meta).foregroundStyle(p.text).lineLimit(2) } }
                }
            }
        case .divider:
            p.border.frame(height: 1)
        case .unsupported:
            Text("This card has a part this version of Viche can't show.").font(VFont.caption).foregroundStyle(p.tertiary)
        }
    }
}
