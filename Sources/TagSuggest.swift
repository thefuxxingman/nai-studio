import Foundation
import UIKit
import NaturalLanguage

/// 입력 중인 태그 대신 넣을 후보 하나
struct TagSuggestion: Sendable, Hashable {
    let text: String
    let ko: String
    let count: Int
}

/// 자동 완성용 사전 색인 (한 번 만들어 두고 백그라운드에서 읽는다)
struct SuggestIndex: Sendable {
    let names: [String]
    let alias: [String]
    let ko: [String]
    let cat: [Int8]
    let count: [Int32]
    /// 이름 순으로 정렬한 번호 (앞글자 찾기용)
    let sorted: [Int32]
    let byName: [String: Int32]

    init(_ tags: [DictTag]) {
        let n = tags.map { $0.name.lowercased() }
        names = n
        alias = tags.map { $0.alias.lowercased() }
        ko = tags.map { $0.firstAlias }
        cat = tags.map { Int8(clamping: $0.category) }
        count = tags.map { Int32(clamping: $0.count) }
        sorted = (0..<Int32(n.count)).sorted { n[Int($0)] < n[Int($1)] }
        var m: [String: Int32] = [:]
        for (i, s) in n.enumerated() where m[s] == nil { m[s] = Int32(i) }
        byName = m
    }
}

enum TagSuggest {
    /// 지금 입력 중인 태그 자리
    struct Token: Sendable {
        /// 바꿀 범위 (커서 뒤로 이어진 글자까지)
        let range: NSRange
        /// 커서까지 입력한 글자
        let query: String
    }

    /// iOS에 들어 있는 영어 단어 의미 사전 (뜻이 가까운 단어 찾기)
    static let embedding: NLEmbedding? = NLEmbedding.wordEmbedding(for: .english)

    private static let delimiters = CharacterSet(charactersIn: ",\n|{}[]")

    // MARK: 입력 중인 태그 찾기

    static func token(in text: String, cursor: Int) -> Token? {
        let ns = text as NSString
        guard cursor >= 0, cursor <= ns.length else { return nil }
        func isDelim(_ c: unichar) -> Bool { Unicode.Scalar(c).map { delimiters.contains($0) } ?? false }
        func isSpace(_ c: unichar) -> Bool { c == 32 || c == 9 }
        var start = cursor
        while start > 0, !isDelim(ns.character(at: start - 1)) { start -= 1 }
        var end = cursor
        while end < ns.length, !isDelim(ns.character(at: end)) { end += 1 }
        // 1.2::태그:: 의 안쪽만
        let before = ns.substring(with: NSRange(location: start, length: cursor - start)) as NSString
        let open = before.range(of: "::", options: .backwards)
        if open.location != NSNotFound { start += open.location + open.length }
        let after = ns.substring(with: NSRange(location: cursor, length: end - cursor)) as NSString
        let close = after.range(of: "::")
        if close.location != NSNotFound { end = cursor + close.location }
        while start < cursor, isSpace(ns.character(at: start)) { start += 1 }
        while end > cursor, isSpace(ns.character(at: end - 1)) { end -= 1 }
        guard start <= cursor else { return nil }
        let q = ns.substring(with: NSRange(location: start, length: cursor - start)).trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return nil }
        return Token(range: NSRange(location: start, length: end - start), query: q)
    }

    // MARK: 후보 고르기

    static func hasHangul(_ s: String) -> Bool {
        s.unicodeScalars.contains { (0xAC00...0xD7A3).contains($0.value) || (0x3131...0x318E).contains($0.value) }
    }

    /// 일반·메타 태그를 캐릭터·작품 태그보다 앞에 (같은 글자로 시작해도 쓸 일이 많은 쪽)
    private static func weight(_ i: Int, _ ix: SuggestIndex) -> Double {
        let c = Double(ix.count[i])
        return ix.cat[i] == 0 || ix.cat[i] == 5 ? c * 4 : c
    }

    private static func lowerBound(_ q: String, _ ix: SuggestIndex) -> Int {
        var lo = 0, hi = ix.sorted.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if ix.names[Int(ix.sorted[mid])] < q { lo = mid + 1 } else { hi = mid }
        }
        return lo
    }

    /// q로 시작하는 태그 (많이 쓰는 순)
    private static func prefixed(_ q: String, _ ix: SuggestIndex, max: Int = 400) -> [Int] {
        var out: [Int] = []
        var k = lowerBound(q, ix)
        while k < ix.sorted.count, out.count < max {
            let i = Int(ix.sorted[k])
            guard ix.names[i].hasPrefix(q) else { break }
            out.append(i)
            k += 1
        }
        return out.sorted { weight($0, ix) > weight($1, ix) }
    }

    /// 영어 낱말의 기본형 후보 (lying → lie, smiling → smile)
    static func lemmas(_ w: String) -> [String] {
        var out: [String] = []
        if w.hasSuffix("ying") { out.append(String(w.dropLast(4)) + "ie") }
        if w.hasSuffix("ing"), w.count > 5 {
            let b = String(w.dropLast(3))
            out += [b, b + "e"]
            if let l = b.last, b.dropLast().last == l { out.append(String(b.dropLast())) }
        }
        if w.hasSuffix("ies") { out.append(String(w.dropLast(3)) + "y") }
        if w.hasSuffix("es") { out.append(String(w.dropLast(2))) }
        if w.hasSuffix("s"), !w.hasSuffix("ss") { out.append(String(w.dropLast())) }
        if w.hasSuffix("ed"), w.count > 4 { out += [String(w.dropLast(2)), String(w.dropLast())] }
        return out.filter { $0.count >= 3 && $0 != w }
    }

    /// 뜻이 가까운 낱말의 태그 (lying → lie → truth, deception …)
    private static func related(_ q: String, _ ix: SuggestIndex, max: Int) -> [Int] {
        guard let emb = embedding, q.count >= 3, q.unicodeScalars.allSatisfy({ $0.isASCII && CharacterSet.letters.contains($0) }) else { return [] }
        var words: [(String, Double)] = []
        for w in [q] + lemmas(q) where emb.contains(w) {
            if w != q { words.append((w, 0)) }
            for (n, d) in emb.neighbors(for: w, maximumCount: 12) { words.append((n.lowercased(), d)) }
        }
        words.sort { $0.1 < $1.1 }
        var seen: Set<String> = []
        var out: [Int] = []
        for (w, d) in words where d < 1.15 && !seen.contains(w) {
            seen.insert(w)
            if w.hasPrefix(q) { continue }
            if let i = ix.byName[w], ix.count[Int(i)] >= 30 {
                out.append(Int(i))
            } else if let i = prefixed(w + " ", ix, max: 60).first(where: { ix.count[$0] >= 30 }) {
                out.append(i)
            }
            if out.count >= max { break }
        }
        return out
    }

    /// 후보 최대 limit개: 같은 태그 → 그 글자로 시작 → 뜻이 가까운 것 → 중간 낱말이 그 글자로 시작 → 그 밖
    static func suggestions(_ tok: Token, text: String, ix: SuggestIndex, wild: [String], limit: Int = 12) -> [TagSuggestion] {
        let raw = tok.query
        // __와일드카드__
        if raw.hasPrefix("__") {
            let w = raw.dropFirst(2).lowercased()
            return wild.filter { w.isEmpty || $0.lowercased().hasPrefix(w) || $0.lowercased().contains(w) }
                .prefix(limit).map { TagSuggestion(text: "__" + $0 + "__", ko: "와일드카드", count: 0) }
        }
        let q = normTag(raw)
        if q.hasPrefix("artist:") { return [] }
        let korean = hasHangul(q)
        guard korean || q.count >= 2 else { return [] }

        // 이미 프롬프트에 든 태그는 빼기 (지금 고치는 자리는 빼고)
        let ns = text as NSString
        let rest = NSMaxRange(tok.range) <= ns.length ? ns.replacingCharacters(in: tok.range, with: "") : text
        let have = Set(PromptBuilder.units(rest).map { normTag($0.weight == nil ? $0.raw : $0.text) })

        var picked: [Int] = []
        var seen: Set<Int> = []
        func add(_ list: [Int], upTo n: Int = Int.max) {
            var k = 0
            for i in list where k < n && picked.count < limit {
                guard !seen.contains(i), !have.contains(ix.names[i]) else { continue }
                seen.insert(i)
                picked.append(i)
                k += 1
            }
        }

        if korean {
            var pre: [Int] = [], mid: [Int] = []
            for i in ix.alias.indices {
                let a = ix.alias[i]
                guard a.contains(q) else { continue }
                if a.split(separator: ",").contains(where: { $0.trimmingCharacters(in: .whitespaces).hasPrefix(q) }) { pre.append(i) } else { mid.append(i) }
            }
            add(pre.sorted { weight($0, ix) > weight($1, ix) })
            add(mid.sorted { weight($0, ix) > weight($1, ix) })
        } else {
            let pre = prefixed(q, ix)
            if let e = ix.byName[q] { add([Int(e)]) }
            add(pre, upTo: 6)
            add(related(q, ix, max: 6), upTo: 4)
            var word: [Int] = [], inner: [Int] = []
            if q.count >= 3 {
                for i in ix.names.indices {
                    let s = ix.names[i]
                    guard !s.hasPrefix(q), s.contains(q) else { continue }
                    if s.contains(" " + q) || s.contains("(" + q) || s.contains("-" + q) { word.append(i) } else { inner.append(i) }
                }
                word.sort { weight($0, ix) > weight($1, ix) }
                inner.sort { weight($0, ix) > weight($1, ix) }
            }
            add(word, upTo: 3)
            add(pre)
            add(word)
            add(inner)
        }
        return picked.map { TagSuggestion(text: ix.names[$0], ko: ix.ko[$0], count: Int(ix.count[$0])) }
    }
}

/// 키보드 위 한 줄 후보 막대 (좌우로 밀어서 더 보기)
final class SuggestBar: UIInputView {
    private let scroll = UIScrollView()
    private let stack = UIStackView()
    var onPick: ((TagSuggestion) -> Void)?

    init() {
        super.init(frame: CGRect(x: 0, y: 0, width: 320, height: 46), inputViewStyle: .keyboard)
        allowsSelfSizing = false
        scroll.showsHorizontalScrollIndicator = false
        scroll.alwaysBounceHorizontal = true
        scroll.translatesAutoresizingMaskIntoConstraints = false
        stack.axis = .horizontal
        stack.spacing = 6
        stack.alignment = .center
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(scroll)
        scroll.addSubview(stack)
        NSLayoutConstraint.activate([
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor),
            scroll.topAnchor.constraint(equalTo: topAnchor),
            scroll.bottomAnchor.constraint(equalTo: bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor, constant: 8),
            stack.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor, constant: -8),
            stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor),
            stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor),
            stack.heightAnchor.constraint(equalTo: scroll.frameLayoutGuide.heightAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var intrinsicContentSize: CGSize { CGSize(width: UIView.noIntrinsicMetric, height: 46) }

    func set(_ items: [TagSuggestion]) {
        stack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for s in items {
            var c = UIButton.Configuration.gray()
            c.cornerStyle = .capsule
            c.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 12)
            var t = AttributedString(s.text)
            t.uiKit.font = UIFont.systemFont(ofSize: 15)
            t.uiKit.foregroundColor = UIColor.label
            if !s.ko.isEmpty {
                var k = AttributedString("  " + s.ko)
                k.uiKit.font = UIFont.systemFont(ofSize: 11)
                k.uiKit.foregroundColor = UIColor.secondaryLabel
                t += k
            }
            c.attributedTitle = t
            let b = UIButton(configuration: c, primaryAction: UIAction { [weak self] _ in self?.onPick?(s) })
            stack.addArrangedSubview(b)
        }
        scroll.setContentOffset(.zero, animated: false)
    }
}
