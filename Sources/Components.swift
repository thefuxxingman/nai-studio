import SwiftUI

/// 칩을 줄바꿈하며 늘어놓는 레이아웃
struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxW = proposal.width ?? .infinity
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowH: CGFloat = 0
        var width: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x > 0 && x + s.width > maxW {
                x = 0
                y += rowH + spacing
                rowH = 0
            }
            x += s.width + spacing
            rowH = max(rowH, s.height)
            width = max(width, x - spacing)
        }
        return CGSize(width: min(width, maxW), height: y + rowH)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var rowH: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x > bounds.minX && x + s.width > bounds.maxX {
                x = bounds.minX
                y += rowH + spacing
                rowH = 0
            }
            v.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(s))
            x += s.width + spacing
            rowH = max(rowH, s.height)
        }
    }
}

struct Chip: View {
    let text: String
    var sub: String? = nil
    var on = false
    var dim = false

    var body: some View {
        HStack(spacing: 4) {
            Text(text).lineLimit(1)
            if let sub {
                Text(sub)
                    .font(.caption2)
                    .foregroundStyle(on ? Color.black.opacity(0.55) : Color.secondary)
            }
        }
        .font(.subheadline)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(on ? Theme.accent : Color(.tertiarySystemFill), in: Capsule())
        .foregroundStyle(on ? Color.black : Color.primary)
        .opacity(dim ? 0.45 : 1)
        .contentShape(Capsule())
    }
}

struct ThumbView: View {
    let id: String
    @Environment(Gallery.self) private var gallery
    @State private var img: UIImage?

    var body: some View {
        Color(.secondarySystemBackground)
            .overlay {
                if let img {
                    Image(uiImage: img).resizable().scaledToFill()
                }
            }
            .clipped()
            .task(id: id) { img = await gallery.thumb(id) }
    }
}

struct TextBlock: View {
    let title: String
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption.bold()).foregroundStyle(.secondary)
            Text(text.isEmpty ? "—" : text)
                .font(.callout.monospaced())
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
                .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 10))
        }
    }
}

func byteText(_ n: Int) -> String {
    ByteCountFormatter.string(fromByteCount: Int64(n), countStyle: .file)
}
