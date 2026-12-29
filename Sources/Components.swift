import SwiftUI
import PhotosUI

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
    /// 🎲 랜덤 후보 (테두리 + 주사위)
    var random = false

    var body: some View {
        HStack(spacing: 4) {
            if random { Text("🎲").font(.system(size: small ? 9 : 11)) }
            Text(text).lineLimit(1)
            if let sub, !sub.isEmpty {
                Text(sub)
                    .font(small ? .system(size: 10) : .caption2)
                    .foregroundStyle(on && !random ? Color.black.opacity(0.55) : Color.secondary)
                    .lineLimit(1)
            }
        }
        .font(small ? .caption : .subheadline)
        .padding(.horizontal, small ? 7 : 10)
        .padding(.vertical, small ? 3 : 6)
        .background(on && !random ? Theme.accent : (random ? Theme.accent.opacity(0.12) : Color(.tertiarySystemFill)), in: Capsule())
        .overlay {
            if random { Capsule().strokeBorder(Theme.accent, style: StrokeStyle(lineWidth: small ? 1.2 : 1.5, dash: [4, 3])) }
        }
        .foregroundStyle(on && !random ? Color.black : Color.primary)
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
    var random = false

    var body: some View {
        let ko = ChipText.ko(item, db)
        let w = abs(weight - 1) > 0.001 ? "×" + PromptBuilder.fmt(weight) : ""
        let sub = [ko, w].filter { !$0.isEmpty }.joined(separator: " ")
        Chip(text: ChipText.en(item), sub: sub, on: on, small: small, random: on && random)
            .overlay {
                if !w.isEmpty { Capsule().stroke(WeightColor.color(weight).opacity(1), lineWidth: small ? 1.5 : 2) }
            }
    }
}

/// 키보드 내리기
enum SuggestPanelID {
    /// 빈 곳 탭으로 키보드를 내릴 때 후보 패널은 빼려고 붙이는 표식
    static let id = "tagSuggestPanel"
}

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
            if x.accessibilityIdentifier == SuggestPanelID.id { return false }
            // 사진 고르기·파일·공유처럼 iOS가 앱 안에 띄우는 화면(다른 프로세스)은 건드리지 않는다.
            // 여기서 키보드를 내려 버리면 그 화면의 검색창이 눌리자마자 닫혀 검색이 안 된다
            let name = NSStringFromClass(type(of: x))
            if name.contains("Remote") || name.contains("SizeTracking") { return false }
            if let vc = x.next as? UIViewController,
               vc is PHPickerViewController || vc is UIDocumentPickerViewController || vc is UIActivityViewController {
                return false
            }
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
    }
}

// MARK: 강도 하이라이트 (NAI처럼 1.2::태그:: 안쪽 글자 배경을 강도에 따라 칠한다)

enum WeightColor {
    /// 1보다 크면 주황, 1보다 작으면 파랑, 음수면 빨강. 1에서 멀수록 진하게
    static func ui(_ w: Double) -> UIColor {
        if w < 0 { return UIColor.systemRed.withAlphaComponent(min(0.55, 0.22 + 0.08 * abs(w))) }
        if w >= 1 { return UIColor.systemOrange.withAlphaComponent(min(0.6, 0.12 + 0.2 * (w - 1))) }
        return UIColor.systemBlue.withAlphaComponent(min(0.55, 0.15 + 0.4 * (1 - w)))
    }

    static func color(_ w: Double) -> Color { Color(uiColor: ui(w)) }

    /// 가중치를 닫는 '::' (NAI처럼 초록)
    static let closeUI = UIColor.systemGreen.withAlphaComponent(0.45)
}

enum PromptHighlight {
    static let weightRE = try? NSRegularExpression(pattern: #"(-?\d+(?:\.\d+)?)::(.*?)::"#, options: [.dotMatchesLineSeparators])

    /// (가중치 전체 범위, 안쪽 범위, 강도)
    static func spans(_ s: String) -> [(NSRange, NSRange, Double)] {
        guard let re = weightRE else { return [] }
        let ns = s as NSString
        return re.matches(in: s, range: NSRange(location: 0, length: ns.length)).map { m in
            (m.range, m.range(at: 2), Double(ns.substring(with: m.range(at: 1))) ?? 1)
        }
    }

    @MainActor
    static func apply(_ ts: NSTextStorage, font: UIFont) {
        let full = NSRange(location: 0, length: ts.length)
        ts.beginEditing()
        var base = HighlightTextView.baseAttributes
        base[.font] = font
        ts.setAttributes(base, range: full)
        for (all, inner, w) in spans(ts.string) {
            // NAI처럼: 앞의 수치와 '::'까지 태그와 같은 색, 닫는 '::'는 초록
            let head = NSRange(location: all.location, length: NSMaxRange(inner) - all.location)
            let tail = NSRange(location: NSMaxRange(inner), length: NSMaxRange(all) - NSMaxRange(inner))
            ts.addAttribute(.backgroundColor, value: WeightColor.ui(w), range: head)
            if tail.length > 0 { ts.addAttribute(.backgroundColor, value: WeightColor.closeUI, range: tail) }
        }
        ts.endEditing()
    }

    /// 미리보기용 (SwiftUI Text가 그리는 SwiftUI 속성으로)
    static func attributed(_ s: String) -> AttributedString {
        var a = AttributedString(s)
        for (all, inner, w) in spans(s) {
            let head = NSRange(location: all.location, length: NSMaxRange(inner) - all.location)
            let tail = NSRange(location: NSMaxRange(inner), length: NSMaxRange(all) - NSMaxRange(inner))
            if let r = Range(head, in: a) { a[r].backgroundColor = WeightColor.color(w) }
            if tail.length > 0, let r = Range(tail, in: a) { a[r].backgroundColor = Color(uiColor: WeightColor.closeUI) }
        }
        return a
    }
}

/// 프롬프트 입력 칸: 여러 줄, 고정폭 글꼴, 자동 수정 끔, 강도 하이라이트, 키보드 위 '완료'
struct PromptField: View {
    @Environment(TagDB.self) private var db
    @Environment(Store.self) private var store
    let placeholder: String
    @Binding var text: String
    var lines: ClosedRange<Int> = 3...16

    var body: some View {
        HighlightTextView(text: $text, placeholder: placeholder, lines: lines, db: db, wild: store.lib.wild.map(\.name))
    }
}

final class PromptTextView: UITextView {
    let placeholderLabel = UILabel()

    override init(frame: CGRect, textContainer: NSTextContainer?) {
        super.init(frame: frame, textContainer: textContainer)
        placeholderLabel.font = HighlightTextView.font
        placeholderLabel.textColor = .placeholderText
        placeholderLabel.numberOfLines = 0
        addSubview(placeholderLabel)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layoutSubviews() {
        super.layoutSubviews()
        let x = textContainer.lineFragmentPadding + textContainerInset.left
        let w = max(0, bounds.width - x - textContainerInset.right)
        let h = placeholderLabel.sizeThatFits(CGSize(width: w, height: .greatestFiniteMagnitude)).height
        placeholderLabel.frame = CGRect(x: x, y: textContainerInset.top, width: w, height: h)
    }
}

struct HighlightTextView: UIViewRepresentable {
    @Binding var text: String
    let placeholder: String
    let lines: ClosedRange<Int>
    /// 자동 완성에 쓸 태그 사전 (없으면 끔)
    var db: TagDB? = nil
    /// __이름__ 자동 완성용 와일드카드 이름
    var wild: [String] = []

    /// 읽기 쉬운 본문 글꼴 (글자 크기 설정을 따름)
    static let font = UIFontMetrics(forTextStyle: .body).scaledFont(for: UIFont.systemFont(ofSize: 16))
    static let paragraph: NSParagraphStyle = {
        let p = NSMutableParagraphStyle()
        p.lineSpacing = 4
        return p
    }()
    static var baseAttributes: [NSAttributedString.Key: Any] {
        [.font: font, .foregroundColor: UIColor.label, .paragraphStyle: paragraph, .kern: 0.2]
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> PromptTextView {
        let tv = PromptTextView()
        tv.delegate = context.coordinator
        tv.font = Self.font
        tv.backgroundColor = .clear
        tv.textContainerInset = UIEdgeInsets(top: 8, left: 0, bottom: 8, right: 0)
        tv.textContainer.lineFragmentPadding = 0
        tv.autocorrectionType = .no
        tv.autocapitalizationType = .none
        tv.spellCheckingType = .no
        tv.smartQuotesType = .no
        tv.smartDashesType = .no
        tv.smartInsertDeleteType = .no
        tv.isScrollEnabled = false
        tv.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        tv.setContentHuggingPriority(.defaultLow, for: .horizontal)
        tv.placeholderLabel.text = placeholder
        tv.text = text
        tv.placeholderLabel.isHidden = !text.isEmpty
        context.coordinator.highlight(tv)
        return tv
    }

    static func dismantleUIView(_ tv: PromptTextView, coordinator: Coordinator) {
        coordinator.hidePanel()
    }

    func updateUIView(_ tv: PromptTextView, context: Context) {
        context.coordinator.parent = self
        tv.placeholderLabel.text = placeholder
        if tv.text != text && tv.markedTextRange == nil {
            tv.text = text
            context.coordinator.highlight(tv)
        }
        tv.placeholderLabel.isHidden = !text.isEmpty
    }

    /// 폭에 맞춰 줄 수만큼 높이를 정한다 (최대 줄을 넘으면 안에서 스크롤)
    func sizeThatFits(_ proposal: ProposedViewSize, uiView tv: PromptTextView, context: Context) -> CGSize? {
        let w = proposal.width ?? 320
        guard w > 0, w.isFinite else { return nil }
        let fit = tv.sizeThatFits(CGSize(width: w, height: .greatestFiniteMagnitude)).height
        let lh = Self.font.lineHeight + Self.paragraph.lineSpacing
        let ins = tv.textContainerInset.top + tv.textContainerInset.bottom
        let minH = ceil(lh * CGFloat(lines.lowerBound) + ins)
        let maxH = ceil(lh * CGFloat(lines.upperBound) + ins)
        let scroll = fit > maxH
        if tv.isScrollEnabled != scroll { tv.isScrollEnabled = scroll }
        return CGSize(width: w, height: min(max(ceil(fit), minH), maxH))
    }

    @MainActor
    final class Coordinator: NSObject, UITextViewDelegate {
        var parent: HighlightTextView
        private let model = SuggestModel()
        private var host: UIHostingController<SuggestPanelView>?
        private var job: Task<Void, Never>?
        private var token: TagSuggest.Token?
        private weak var view: UITextView?
        /// 후보를 막 넣은 직후엔 같은 태그 후보를 다시 띄우지 않는다
        private var holdUntil = Date.distantPast
        /// ✕로 닫은 자리 (그 태그를 다 칠 때까지 다시 안 띄움)
        private var closedAt: Int?
        private var keyboardTop: CGFloat = .greatestFiniteMagnitude
        /// 지금 입력 중이라 후보를 찾고 있는 태그 자리
        private var activeAt: Int?
        private var scrollWatch: NSKeyValueObservation?
        private weak var watched: UIScrollView?

        init(_ p: HighlightTextView) {
            parent = p
            super.init()
            model.onPick = { [weak self] s in self?.pick(s) }
            model.onClose = { [weak self] in
                guard let self else { return }
                self.closedAt = self.token?.range.location
                self.hidePanel()
            }
            NotificationCenter.default.addObserver(self, selector: #selector(keyboardFrame(_:)),
                                                   name: UIResponder.keyboardWillChangeFrameNotification, object: nil)
        }

        @objc private func keyboardFrame(_ n: Notification) {
            if let f = n.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect { keyboardTop = f.minY }
        }

        // MARK: 태그 자동 완성

        /// 탭으로 커서만 옮기면 닫는다 (글자를 입력할 때만 띄운다)
        func textViewDidChangeSelection(_ tv: UITextView) {
            let loc = TagSuggest.token(in: tv.text ?? "", cursor: tv.selectedRange.location)?.range.location
            if loc == nil || loc != activeAt {
                job?.cancel()
                activeAt = nil
                hidePanel()
            }
        }

        func textViewDidEndEditing(_ tv: UITextView) {
            job?.cancel()
            closedAt = nil
            hidePanel()
        }

        private func suggest(_ tv: UITextView) {
            job?.cancel()
            view = tv
            guard Date() >= holdUntil, tv.isFirstResponder, let db = parent.db, tv.selectedRange.length == 0,
                  let tok = TagSuggest.token(in: tv.text ?? "", cursor: tv.selectedRange.location) else {
                hidePanel()
                return
            }
            if let c = closedAt {
                if c == tok.range.location { hidePanel(); return }
                closedAt = nil
            }
            activeAt = tok.range.location
            if !db.ready { Task { await db.load() } }
            let text = tv.text ?? ""
            let wild = parent.wild
            job = Task { [weak self, weak tv] in
                try? await Task.sleep(for: .milliseconds(80))
                guard !Task.isCancelled, let ix = await db.suggestIndex() else { return }
                let items = await Task.detached(priority: .userInitiated) {
                    TagSuggest.suggestions(tok, text: text, ix: ix, wild: wild)
                }.value
                guard !Task.isCancelled, let self, let tv, tv.isFirstResponder else { return }
                self.token = tok
                self.show(tv, items)
            }
        }

        private func show(_ tv: UITextView, _ items: [TagSuggestion]) {
            guard !items.isEmpty, let win = tv.window else {
                hidePanel()
                return
            }
            model.items = items
            model.version += 1
            let h: UIHostingController<SuggestPanelView>
            if let host {
                h = host
            } else {
                h = UIHostingController(rootView: SuggestPanelView(model: model))
                h.view.backgroundColor = .clear
                h.view.accessibilityIdentifier = SuggestPanelID.id
                host = h
            }
            if h.view.superview !== win { win.addSubview(h.view) }
            place(tv)
            watchScroll(tv)
        }

        /// 입력 중인 줄 바로 아래 (키보드에 가리면 위)
        private func place(_ tv: UITextView) {
            guard let host, let win = tv.window, let pos = tv.selectedTextRange?.end else { return }
            let caret = tv.convert(tv.caretRect(for: pos), to: win)
            let box = tv.convert(tv.bounds, to: win)
            let height: CGFloat = 42
            let x = max(8, box.minX - 6)
            let width = min(win.bounds.width - x - 8, box.width + 12)
            var y = caret.maxY + 6
            if y + height > min(keyboardTop, win.bounds.height) - 6 { y = caret.minY - height - 6 }
            host.view.frame = CGRect(x: x, y: y, width: width, height: height)
        }

        /// 목록이 스크롤되면 패널도 따라간다
        private func watchScroll(_ tv: UITextView) {
            var v = tv.superview
            while let x = v, !(x is UIScrollView) { v = x.superview }
            guard let sv = v as? UIScrollView, sv !== watched else { return }
            watched = sv
            scrollWatch = sv.observe(\.contentOffset, options: [.new]) { [weak self, weak tv] _, _ in
                MainActor.assumeIsolated {
                    guard let self, let tv, self.host?.view.superview != nil else { return }
                    self.place(tv)
                }
            }
        }

        func hidePanel() {
            host?.view.removeFromSuperview()
            scrollWatch?.invalidate()
            scrollWatch = nil
            watched = nil
        }

        /// 고른 태그로 입력 중인 자리를 바꾸고, 뒤에 쉼표가 없으면 ", "를 붙인다
        private func pick(_ s: TagSuggestion) {
            guard let tv = view, let tok = token else { return }
            holdUntil = Date().addingTimeInterval(0.35)
            let ns = (tv.text ?? "") as NSString
            guard NSMaxRange(tok.range) <= ns.length else { return }
            let rest = ns.substring(from: NSMaxRange(tok.range)).drop { $0 == " " }
            var insert = s.text
            if !(rest.hasPrefix(",") || rest.hasPrefix("::") || rest.hasPrefix("|") || rest.hasPrefix("\n")) { insert += ", " }
            tv.text = ns.replacingCharacters(in: tok.range, with: insert)
            tv.selectedRange = NSRange(location: tok.range.location + (insert as NSString).length, length: 0)
            textViewDidChange(tv)
            token = nil
            hidePanel()
        }

        func highlight(_ tv: UITextView) {
            // 한글 조합 중에는 건드리지 않는다
            guard tv.markedTextRange == nil else { return }
            PromptHighlight.apply(tv.textStorage, font: HighlightTextView.font)
            tv.typingAttributes = HighlightTextView.baseAttributes
        }

        func textViewDidChange(_ tv: UITextView) {
            (tv as? PromptTextView)?.placeholderLabel.isHidden = !tv.text.isEmpty
            highlight(tv)
            if parent.text != tv.text { parent.text = tv.text }
            tv.invalidateIntrinsicContentSize()
            suggest(tv)
        }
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
            Text(text.isEmpty ? AttributedString("—") : PromptHighlight.attributed(text))
                .font(.callout)
                .lineSpacing(3)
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

// MARK: 드래그로 여러 장 고르기 (사진 앱처럼)

/// 칸 위치 보관 (바뀌어도 화면을 다시 그리지 않게 참조 타입)
final class FrameBox {
    var map: [String: CGRect] = [:]
}

/// 선택 모드에서: 옆으로 끌기 시작하면 선택, 위아래로 시작하면 스크롤.
/// 선택 중에 손가락이 화면 위·아래 끝에 가면 저절로 스크롤한다
struct DragSelectGesture: UIGestureRecognizerRepresentable {
    var enabled: Bool
    /// 이 이름의 좌표계(그리드)에서의 손가락 위치
    var space: String
    var onBegin: (CGPoint) -> Void
    var onMove: (CGPoint) -> Void
    var onEnd: () -> Void

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator(self) }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let g = UIPanGestureRecognizer()
        g.maximumNumberOfTouches = 1
        g.delegate = context.coordinator
        return g
    }

    func updateUIGestureRecognizer(_ g: UIPanGestureRecognizer, context: Context) {
        context.coordinator.parent = self
    }

    func handleUIGestureRecognizerAction(_ g: UIPanGestureRecognizer, context: Context) {
        let c = context.coordinator
        c.parent = self
        let p = context.converter.location(in: .named(space))
        switch g.state {
        case .began:
            c.begin(g, at: p)
            onBegin(p)
        case .changed:
            c.track(g, at: p)
            onMove(p)
        default:
            c.stop()
            onEnd()
        }
    }

    @MainActor
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var parent: DragSelectGesture
        private weak var scroll: UIScrollView?
        private weak var gesture: UIPanGestureRecognizer?
        private var link: CADisplayLink?
        private var lastPoint: CGPoint = .zero
        private var lastOffset: CGFloat = 0
        private var last: CFTimeInterval = 0

        init(_ p: DragSelectGesture) { parent = p }

        /// 세로로 스크롤하는 스크롤 뷰 (가로 필터 막대 같은 건 건너뜀)
        private func vertical(from v: UIView?) -> UIScrollView? {
            var x = v
            while let s = x {
                if let sv = s as? UIScrollView, sv.isScrollEnabled, sv.contentSize.width <= sv.bounds.width + 1 { return sv }
                x = s.superview
            }
            return nil
        }

        /// 제스처가 붙은 곳 위쪽에서 찾고, 없으면 손가락 아래 뷰에서 찾는다
        private func findScroll(_ g: UIGestureRecognizer) -> UIScrollView? {
            if let sv = vertical(from: g.view?.superview) { return sv }
            guard let win = g.view?.window else { return nil }
            return vertical(from: win.hitTest(g.location(in: win), with: nil))
        }

        func begin(_ g: UIPanGestureRecognizer, at p: CGPoint) {
            gesture = g
            scroll = findScroll(g)
            track(g, at: p)
            let l = CADisplayLink(target: self, selector: #selector(tick(_:)))
            l.add(to: .main, forMode: .common)
            link = l
            last = 0
        }

        func track(_ g: UIPanGestureRecognizer, at p: CGPoint) {
            lastPoint = p
            lastOffset = scroll?.contentOffset.y ?? 0
        }

        func stop() {
            link?.invalidate()
            link = nil
        }

        /// 손가락이 위·아래 끝 70pt 안에 있으면 그만큼 빠르게 스크롤하고, 스크롤된 만큼 선택을 이어간다
        @objc private func tick(_ l: CADisplayLink) {
            guard let sv = scroll, let g = gesture else { return }
            let dt = last == 0 ? 1.0 / 60 : min(0.05, l.timestamp - last)
            last = l.timestamp
            let y = g.location(in: sv).y - sv.contentOffset.y
            let top = sv.adjustedContentInset.top, bottom = sv.bounds.height - sv.adjustedContentInset.bottom
            let edge: CGFloat = 70
            var speed: CGFloat = 0
            if y < top + edge { speed = -min(1, (top + edge - y) / edge) * 900 }
            if y > bottom - edge { speed = min(1, (y - (bottom - edge)) / edge) * 900 }
            guard speed != 0 else { return }
            let minY = -sv.adjustedContentInset.top
            let maxY = max(minY, sv.contentSize.height - sv.bounds.height + sv.adjustedContentInset.bottom)
            let ny = min(max(sv.contentOffset.y + speed * CGFloat(dt), minY), maxY)
            guard abs(ny - sv.contentOffset.y) > 0.1 else { return }
            sv.contentOffset.y = ny
            let p = CGPoint(x: lastPoint.x, y: lastPoint.y + (ny - lastOffset))
            parent.onMove(p)
        }

        /// 옆으로 끌 때만 시작 (위아래면 스크롤에 양보)
        func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
            guard parent.enabled, let pan = g as? UIPanGestureRecognizer else { return false }
            let v = pan.velocity(in: pan.view)
            return abs(v.x) > abs(v.y) * 1.2
        }

        /// 선택 모드에서는 스크롤이 이 제스처의 실패를 기다린다 (먼저 방향을 보고 정함)
        func gestureRecognizer(_ g: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            parent.enabled && other.view is UIScrollView && other is UIPanGestureRecognizer
        }
    }
}

/// 캐릭터 위치: NAI처럼 5×5 칸 (A~E × 1~5) + AI 선택
struct PosGrid: View {
    @Binding var pos: String
    static let vals: [Double] = [0.1, 0.3, 0.5, 0.7, 0.9]
    static let cols = ["A", "B", "C", "D", "E"]

    static func index(_ v: Double) -> Int? { vals.firstIndex { abs($0 - v) < 0.06 } }

    static func name(_ x: Double, _ y: Double) -> String {
        if let c = index(x), let r = index(y) { return "\(cols[c])\(r + 1)" }
        return String(format: "%.2f, %.2f", x, y)
    }

    var body: some View {
        let cur = PromptBuilder.parsePos(pos)
        VStack(alignment: .leading, spacing: 10) {
            Button { pos = "" } label: {
                Label("AI 선택", systemImage: cur == nil ? "checkmark.circle.fill" : "circle")
            }
            .buttonStyle(.borderless)
            Grid(horizontalSpacing: 6, verticalSpacing: 6) {
                ForEach(0..<5, id: \.self) { r in
                    GridRow {
                        ForEach(0..<5, id: \.self) { c in
                            let on = cur.map { Self.index($0.0) == c && Self.index($0.1) == r } ?? false
                            RoundedRectangle(cornerRadius: 6)
                                .fill(on ? Theme.accent : Color(.tertiarySystemFill))
                                .frame(height: 34)
                                .overlay(Text("\(Self.cols[c])\(r + 1)").font(.caption2).foregroundStyle(on ? Color.black : Color.secondary))
                                .contentShape(Rectangle())
                                .onTapGesture { pos = "\(Self.vals[c]),\(Self.vals[r])" }
                        }
                    }
                }
            }
            if let p = cur, Self.index(p.0) == nil || Self.index(p.1) == nil {
                Text("지금 값: \(Self.name(p.0, p.1)) (칸 밖)").font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
    }
}
