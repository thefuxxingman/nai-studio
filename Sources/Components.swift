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
            let s = Self.size(v, maxW)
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
            let s = Self.size(v, bounds.width)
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

extension FlowLayout {
    static func size(_ v: LayoutSubview, _ maxW: CGFloat) -> CGSize {
        let s = v.sizeThatFits(.unspecified)
        guard maxW.isFinite, s.width > maxW else { return s }
        return v.sizeThatFits(ProposedViewSize(width: maxW, height: nil))
    }
}

struct Chip: View {
    let text: String
    var sub: String? = nil
    var on = false
    var dim = false
    var small = false

    var body: some View {
        HStack(spacing: 4) {
            Text(text).lineLimit(1)
            if let sub, !sub.isEmpty {
                Text(sub)
                    .font(small ? .system(size: 10) : .caption2)
                    .foregroundStyle(on ? Color.black.opacity(0.55) : Color.secondary)
                    .lineLimit(1)
            }
        }
        .font(small ? .caption : .subheadline)
        .padding(.horizontal, small ? 7 : 10)
        .padding(.vertical, small ? 3 : 6)
        .background(on ? Theme.accent : Color(.tertiarySystemFill), in: Capsule())
        .foregroundStyle(on ? Color.black : Color.primary)
        .opacity(dim ? 0.45 : 1)
        .contentShape(Capsule())
    }
}

/// 칩 표시 통일: 영어 태그 + 옆에 작게 한글 (직접 적은 설명이 있으면 그것, 없으면 태그 사전 한국어)
enum ChipText {
    @MainActor
    static func ko(_ it: TagItem, _ db: TagDB) -> String {
        let tags = it.tags.trimmingCharacters(in: .whitespaces)
        let label = it.label.trimmingCharacters(in: .whitespaces)
        if !label.isEmpty && Seed.normTags(label) != Seed.normTags(tags) { return label }
        guard db.ready else { return "" }
        let keys = tags.split(separator: ",").map { normTag(String($0)) }.filter { !$0.isEmpty }
        let names = keys.prefix(3).compactMap { k -> String? in
            let a = db.lookup(k)?.firstAlias ?? ""
            return a.isEmpty ? nil : a
        }
        return names.joined(separator: " · ")
    }

    static func en(_ it: TagItem) -> String {
        let t = it.tags.trimmingCharacters(in: .whitespaces)
        return t.isEmpty ? it.label : t
    }
}

struct TagChip: View {
    @Environment(TagDB.self) private var db
    let item: TagItem
    var on = false
    var weight: Double = 1
    var small = false

    var body: some View {
        let ko = ChipText.ko(item, db)
        let w = abs(weight - 1) > 0.001 ? "×" + PromptBuilder.fmt(weight) : ""
        let sub = [ko, w].filter { !$0.isEmpty }.joined(separator: " ")
        Chip(text: ChipText.en(item), sub: sub, on: on, small: small)
    }
}

/// 키보드 내리기
enum Keyboard {
    @MainActor
    static func hide() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }

    /// 화면 어디든 (글자 칸 밖을) 탭하면 키보드를 내린다. 창마다 한 번만 붙인다
    @MainActor
    static func installTapToDismiss() {
        for scene in UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }) {
            for w in scene.windows where !(w.gestureRecognizers ?? []).contains(where: { $0.name == "kbd.dismiss" }) {
                let g = UITapGestureRecognizer(target: KeyboardTapper.shared, action: #selector(KeyboardTapper.tap(_:)))
                g.name = "kbd.dismiss"
                g.cancelsTouchesInView = false
                g.delegate = KeyboardTapper.shared
                w.addGestureRecognizer(g)
            }
        }
    }
}

@MainActor
final class KeyboardTapper: NSObject, UIGestureRecognizerDelegate {
    static let shared = KeyboardTapper()

    @objc func tap(_ g: UITapGestureRecognizer) {
        g.view?.endEditing(true)
    }

    func gestureRecognizer(_ g: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        var v = touch.view
        while let x = v {
            if x is UITextField || x is UITextView { return false }
            v = x.superview
        }
        return true
    }

    func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
}

extension View {
    /// 키보드 위에 '완료' 버튼 + 스크롤하면 키보드 내리기
    func keyboardDone() -> some View {
        self
            .scrollDismissesKeyboard(.interactively)
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("완료") { Keyboard.hide() }.bold()
                }
            }
    }
}

/// 프롬프트 입력 칸 (여러 줄, 고정폭 글꼴, 자동 수정 끔)
struct PromptField: View {
    let placeholder: String
    @Binding var text: String
    var lines: ClosedRange<Int> = 3...16

    var body: some View {
        TextField(placeholder, text: $text, axis: .vertical)
            .font(.callout.monospaced())
            .lineLimit(lines)
            .autocorrectionDisabled()
            .textInputAutocapitalization(.never)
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
