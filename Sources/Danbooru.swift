import Foundation

/// 단부루 태그 표기 도우미 (검색 자체는 TagDB가 한다)
enum Danbooru {
    struct Category: Hashable, Identifiable {
        let value: Int?
        let name: String
        var id: String { name }
    }

    static let categories: [Category] = [
        Category(value: nil, name: "모든 분류"), Category(value: 0, name: "일반"), Category(value: 1, name: "아티스트"),
        Category(value: 3, name: "작품"), Category(value: 4, name: "캐릭터"), Category(value: 5, name: "메타"),
    ]

    static func categoryName(_ c: Int?) -> String {
        switch c {
        case 1: return "아티스트"
        case 3: return "작품"
        case 4: return "캐릭터"
        case 5: return "메타"
        default: return ""
        }
    }

    static func kfmt(_ n: Int) -> String {
        if n >= 1000 { return String(format: "%.1fk", Double(n) / 1000).replacingOccurrences(of: ".0k", with: "k") }
        return "\(n)"
    }

    static func nameFromTag(_ t: String) -> String {
        t.replacingOccurrences(of: #"\s*\([^)]*\)\s*$"#, with: "", options: .regularExpression)
    }

    /// 프롬프트에 넣을 형태 (아티스트는 artist: 접두사)
    static func promptText(_ t: DictTag) -> String {
        t.category == 1 && !t.name.hasPrefix("artist:") ? "artist:" + t.name : t.name
    }
}
