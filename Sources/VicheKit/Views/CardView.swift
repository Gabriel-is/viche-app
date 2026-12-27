import SwiftUI

/// Draws an agent's card (cards v1) natively from its fixed block types.
/// Text only: no HTML, no images, nothing fetched; `text` blocks use the same
/// safe Markdown as messages. Taps go back to the posting agent
/// (VicheService.cardAction). Colours follow the contract: ok -> ok,
/// warn -> warn, error -> accent text, busy and idle -> secondary.
public struct CardView: View {
    @Environment(\.palette) var p
    let card: Card
    let compact: Bool
    let compactBlocks: Int
    let canTap: Bool
    let onAction: (CardAction) -> Void

    public init(card: Card, compact: Bool = false, compactBlocks: Int = 3, canTap: Bool = true, onAction: @escaping (CardAction) -> Void = { _ in }) {
        self.card = card; self.compact = compact; self.compactBlocks = compactBlocks; self.canTap = canTap; self.onAction = onAction
    }

    var interactive: Bool { canTap && !compact }

    public var body: some View {
        VStack(alignment: .leading, spacing: compact ? 6 : 10) {
            if let t = card.title, !t.isEmpty {
                Text(t).font(compact ? .system(size: 15, design: .serif) : VFont.title).foregroundStyle(p.text).lineLimit(compact ? 1 : 3)
            }
            if card.isEmpty {
                Text("This card was removed.").font(VFont.caption).foregroundStyle(p.tertiary)
            }
            // A widget has room for a few lines: the first blocks, no buttons.
            let shown = compact ? Array(card.blocks.filter { if case .actions = $0 { return false }; return true }.prefix(compactBlocks)) : card.blocks
            ForEach(Array(shown.enumerated()), id: \.offset) { _, b in block(b) }
        }
        .padding(compact ? 10 : 14)
        .frame(maxWidth: compact ? .infinity : 520, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 6).fill(p.surface))
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(p.border))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("card")
    }

    func color(_ s: CardState) -> Color {
        switch s { case .ok: return p.ok; case .warn: return p.warn; case .error: return p.accentText; case .busy, .idle: return p.secondary }
    }

    func number(_ d: Double) -> String { d == d.rounded() ? String(Int(d)) : String(format: "%.1f", d) }

    @ViewBuilder func block(_ b: CardBlock) -> some View {
        switch b {
        case .text(let t, let style):
            Group {
                if style == "mono" { Text(t).font(.system(size: 13, design: .monospaced)) }
                else { Text(SafeText.render(t)).font(VFont.meta) }
            }
            .foregroundStyle(style == "muted" ? p.secondary : p.text)
            .fixedSize(horizontal: false, vertical: true)
        case .fields(let items):
            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 4) {
                ForEach(Array(items.prefix(compact ? 3 : 12).enumerated()), id: \.offset) { _, f in
                    GridRow {
                        MonoLabel(f.label)
                        Text(f.value).font(VFont.meta).foregroundStyle(p.text).lineLimit(compact ? 1 : 4)
                    }
                }
            }
        case .status(let items):
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(items.prefix(compact ? 3 : 20).enumerated()), id: \.offset) { _, s in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Circle().fill(color(s.state)).frame(width: 8, height: 8)
                        Text(s.label).font(VFont.meta).foregroundStyle(p.text)
                        Spacer(minLength: 8)
                        Text(s.note ?? s.state.rawValue).font(VFont.meta).foregroundStyle(color(s.state) == p.secondary ? p.secondary : p.secondary)
                            .multilineTextAlignment(.trailing).lineLimit(compact ? 1 : 3)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        case .progress(let label, let value, let max):
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(label).font(VFont.meta).foregroundStyle(p.text)
                    Spacer()
                    Text("\(number(value)) / \(number(max))").font(.system(size: 12, design: .monospaced)).foregroundStyle(p.secondary)
                }
                GeometryReader { g in
                    ZStack(alignment: .leading) {
                        RoundedRectangle(cornerRadius: 1).fill(p.elevated)
                        RoundedRectangle(cornerRadius: 1).fill(p.accent).frame(width: g.size.width * (max > 0 ? value / max : 0))
                    }
                }
                .frame(height: 4)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(label), \(number(value)) of \(number(max))")
        case .checklist(let id, let items, let canTick):
            VStack(alignment: .leading, spacing: 2) {
                ForEach(items.prefix(compact ? 4 : 30)) { item in
                    Button {
                        onAction(.tick(checklist: id, item: item.id, done: !item.done))
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: item.done ? "checkmark.square.fill" : "square").foregroundStyle(item.done ? p.ok : p.tertiary)
                            Text(item.label).font(VFont.meta).foregroundStyle(item.done ? p.secondary : p.text).strikethrough(item.done, color: p.tertiary)
                            Spacer(minLength: 0)
                        }
                        .frame(minHeight: compact ? 22 : 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(!canTick || !interactive)
                    .accessibilityIdentifier("card.check.\(item.id)")
                }
            }
        case .poll(let id, let question, let options, _, let tallies, let closed):
            let total = Swift.max(1, options.reduce(0) { $0 + (tallies[$1.id] ?? 0) })
            VStack(alignment: .leading, spacing: 6) {
                Text(question).font(.system(size: 15, weight: .medium)).foregroundStyle(p.text)
                ForEach(options) { o in
                    let n = tallies[o.id] ?? 0
                    Button { onAction(.vote(poll: id, option: o.id)) } label: {
                        ZStack(alignment: .leading) {
                            GeometryReader { g in
                                RoundedRectangle(cornerRadius: 2).fill(p.accent.opacity(0.14))
                                    .frame(width: Swift.max(4, g.size.width * Double(n) / Double(total)))
                            }
                            HStack {
                                Text(o.label).font(VFont.meta).foregroundStyle(p.text)
                                Spacer()
                                Text("\(n)").font(.system(size: 12, design: .monospaced)).foregroundStyle(p.secondary)
                            }
                            .padding(.horizontal, 8)
                        }
                        .frame(minHeight: compact ? 24 : 44)
                        .background(RoundedRectangle(cornerRadius: 2).fill(p.elevated.opacity(0.5)))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(closed || !interactive)
                    .accessibilityLabel("\(o.label), \(n) votes")
                    .accessibilityIdentifier("card.vote.\(o.id)")
                }
                if closed { MonoLabel("Poll closed") }
            }
        case .actions(let items):
            if !compact {
                HStack(spacing: 8) {
                    ForEach(items) { i in
                        Button { onAction(.button(i.id)) } label: {
                            Text(i.label).font(.system(size: 15, weight: .medium))
                                .padding(.horizontal, 14).frame(minHeight: 44)
                                .foregroundStyle(i.style == "primary" ? p.onAccent : i.style == "danger" ? p.accentText : p.text)
                                .background(RoundedRectangle(cornerRadius: 6).fill(i.style == "primary" ? p.accent : p.elevated))
                        }
                        .buttonStyle(.plain)
                        .disabled(!interactive)
                        .accessibilityIdentifier("card.button.\(i.id)")
                    }
                }
            }
        case .table(let cols, let rows):
            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 4) {
                if !cols.isEmpty {
                    GridRow { ForEach(Array(cols.enumerated()), id: \.offset) { _, c in MonoLabel(c) } }
                    GridRow { p.border.frame(height: 1).gridCellColumns(Swift.max(cols.count, 1)) }
                }
                ForEach(Array(rows.prefix(compact ? 3 : 20).enumerated()), id: \.offset) { _, r in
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
