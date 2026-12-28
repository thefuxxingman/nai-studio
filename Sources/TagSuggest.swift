import Foundation
import UIKit
import SwiftUI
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
    /// 오타 보정용 글자 배열
    let bytes: [[UInt8]]

    init(_ tags: [DictTag]) {
        let n = tags.map { $0.name.lowercased() }
        names = n
        bytes = n.map { Array($0.utf8) }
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

    /// 두 글자열이 몇 글자 다른지 (바꿈·빠짐·더함·앞뒤 바뀜 하나가 1). max를 넘으면 max+1
    static func distance(_ a: ArraySlice<UInt8>, _ b: ArraySlice<UInt8>, max: Int) -> Int {
        let a = Array(a), b = Array(b)
        let n = a.count, m = b.count
        if n == 0 || m == 0 { return Swift.max(n, m) }
        if abs(n - m) > max { return max + 1 }
        var prev2 = [Int](repeating: 0, count: m + 1)
        var prev = Array(0...m)
        var cur = [Int](repeating: 0, count: m + 1)
        for i in 1...n {
            cur[0] = i
            var rowMin = i
            for j in 1...m {
                let cost = a[i - 1] == b[j - 1] ? 0 : 1
                var v = Swift.min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + cost)
                if i > 1, j > 1, a[i - 1] == b[j - 2], a[i - 2] == b[j - 1] { v = Swift.min(v, prev2[j - 2] + 1) }
                cur[j] = v
                rowMin = Swift.min(rowMin, v)
            }
            if rowMin > max { return max + 1 }
            (prev2, prev, cur) = (prev, cur, prev2)
        }
        return prev[m]
    }

    /// 오타 보정: 앞부분이 한두 글자만 다른 태그 (bodystokcing → bodystocking, lyign → lying)
    private static func corrected(_ q: String, _ ix: SuggestIndex) -> [Int] {
        let qb = Array(q.utf8)
        guard qb.count >= 4, qb.allSatisfy({ $0 < 128 }) else { return [] }
        let maxD = qb.count >= 8 ? 2 : 1
        var hits: [(Int, Int)] = []
        for i in ix.bytes.indices {
            let nb = ix.bytes[i]
            guard nb.count >= qb.count - 1 else { continue }
            // 첫 글자가 같거나, 앞 두 글자가 바뀐 것만 본다
            guard nb[0] == qb[0] || (nb.count > 1 && nb[0] == qb[1] && nb[1] == qb[0]) else { continue }
            var best = maxD + 1
            for len in Swift.max(1, qb.count - 1)...Swift.min(nb.count, qb.count + 1) {
                best = Swift.min(best, distance(qb[...], nb[..<len], max: maxD))
                if best == 0 { break }
            }
            if best >= 1 && best <= maxD { hits.append((i, best)) }
        }
        hits.sort { $0.1 != $1.1 ? $0.1 < $1.1 : weight($0.0, ix) > weight($1.0, ix) }
        return hits.prefix(20).map { $0.0 }
    }

    /// 후보 최대 limit개: 같은 태그 → 그 글자로 시작 → (적으면 오타 보정) → 뜻이 가까운 것 → 중간 낱말이 그 글자로 시작 → 그 밖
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
        guard !q.isEmpty else { return [] }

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
            let fix = corrected(q, ix)
            if let e = ix.byName[q] { add([Int(e)]) }
            add(pre, upTo: 6)
            // 그 글자로 시작하는 태그가 거의 없으면 오타일 수 있으니 보정 후보를 앞으로
            if pre.count < 3 { add(fix, upTo: 5) }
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
            add(fix, upTo: 3)
            add(word)
            add(inner)
        }
        return picked.map { TagSuggestion(text: ix.names[$0], ko: ix.ko[$0], count: Int(ix.count[$0])) }
    }
}

/// 입력 중인 자리 바로 아래 뜨는 후보 패널의 내용
@Observable
final class SuggestModel {
    var items: [TagSuggestion] = []
    /// 후보가 바뀔 때마다 올려서 맨 앞부터 보이게
    var version = 0
    @ObservationIgnored var onPick: (TagSuggestion) -> Void = { _ in }
    @ObservationIgnored var onClose: () -> Void = {}
}

/// 후보 패널: 불투명한 한 줄, 좌우로 밀어서 더 보기, 오른쪽 ✕
struct SuggestPanelView: View {
    let model: SuggestModel

    var body: some View {
        HStack(spacing: 0) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(model.items, id: \.self) { s in
                        Button { model.onPick(s) } label: {
                            HStack(alignment: .firstTextBaseline, spacing: 4) {
                                Text(verbatim: s.text)
                                    .font(.system(size: 14))
                                    .foregroundStyle(Color.primary)
                                if !s.ko.isEmpty {
                                    Text(verbatim: s.ko)
                                        .font(.system(size: 10))
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .lineLimit(1)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 6)
                            .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 8))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .fixedSize()
                    }
                }
                .padding(.horizontal, 6)
            }
            .id(model.version)
            Button { model.onClose() } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 34, height: 42)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .frame(height: 42)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color(.separator), lineWidth: 0.5))
        .shadow(color: .black.opacity(0.35), radius: 8, y: 3)
    }
}
