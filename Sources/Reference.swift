import SwiftUI

/// 정밀 참조 종류 (NAI V5 Precise Reference)
enum RefKind: String, Codable, CaseIterable, Identifiable, Hashable {
    case character, style, charStyle, outfit
    var id: String { rawValue }
    var label: String {
        switch self {
        case .character: return "캐릭터"
        case .style: return "화풍"
        case .charStyle: return "캐릭터+화풍"
        case .outfit: return "의상"
        }
    }
    /// '같은 옷 유지'를 고를 수 있는 종류
    var hasOutfitToggle: Bool { self == .character || self == .charStyle }
}

/// 참조 이미지 하나. 이미지는 앱 저장소 refs/<id>.png 에 (V5 크기로 맞춘 뒤) 둔다
struct Reference: Codable, Identifiable, Hashable {
    var id: String = UUID().uuidString
    var kind: RefKind = .character
    /// V5는 0~5 (V4.5는 0~1)
    var strength: Double = 1.0
    var sameOutfit: Bool = true
    var on: Bool = true

    /// API에 보내는 설명 (V5)
    var caption: String {
        switch kind {
        case .character: return sameOutfit ? "character_mainoutfit" : "character"
        case .charStyle: return sameOutfit ? "character&style" : "character&style_anyoutfit"
        case .style: return "style"
        case .outfit: return "costume"
        }
    }

    /// V4.5에서 쓰는 설명 (의상은 V4.5에 없어서 nil)
    var captionV45: String? {
        switch kind {
        case .character: return "character"
        case .charStyle: return "character&style"
        case .style: return "style"
        case .outfit: return nil
        }
    }
}

extension Reference {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.v(.id, UUID().uuidString)
        kind = c.v(.kind, RefKind.character)
        strength = c.v(.strength, 1.0)
        sameOutfit = c.v(.sameOutfit, true)
        on = c.v(.on, true)
    }
}

enum RefFiles {
    /// 참조 1장당 생성마다 드는 Anlas (Opus 무료 생성에도)
    static let costPerRef = 5

    static var dir: URL {
        let u = Paths.root.appendingPathComponent("refs", isDirectory: true)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }

    static func url(_ id: String) -> URL { dir.appendingPathComponent(id + ".png") }

    static func load(_ id: String) -> Data? { try? Data(contentsOf: url(id)) }

    static func delete(_ id: String) { try? FileManager.default.removeItem(at: url(id)) }

    /// 이미지를 V5 참조 크기로 맞춰 저장한다. 실패하면 nil
    static func save(_ image: UIImage, id: String) -> Bool {
        guard let d = prepare(image) else { return false }
        return (try? d.write(to: url(id), options: .atomic)) != nil
    }

    /// 약 1메가픽셀(64의 배수) 크기 중 비율이 가장 가까운 것
    static func bucket(aspect: Double) -> (Int, Int) {
        var best = (1024, 1024)
        var bd = Double.infinity
        let la = log(max(aspect, 0.01))
        for w in stride(from: 256, through: 4096, by: 64) {
            let h = max(256, min(4096, Int((1_048_576.0 / Double(w) / 64).rounded()) * 64))
            let d = abs(log(Double(w) / Double(h)) - la)
            if d < bd {
                bd = d
                best = (w, h)
            }
        }
        return best
    }

    /// 가득 채우게 늘린 뒤 가운데를 잘라 버킷 크기로, 불투명 PNG로 (투명도에 숨은 메타데이터도 지워진다)
    static func prepare(_ image: UIImage) -> Data? {
        let px = CGSize(width: image.size.width * image.scale, height: image.size.height * image.scale)
        guard px.width > 0, px.height > 0 else { return nil }
        let (w, h) = bucket(aspect: Double(px.width / px.height))
        return render(image, width: w, height: h, cover: true)
    }

    /// 이미지를 w×h 불투명 PNG로 그린다 (cover: 잘라서 채우기, 아니면 늘려서 맞추기)
    static func render(_ image: UIImage, width w: Int, height h: Int, cover: Bool) -> Data? {
        let fmt = UIGraphicsImageRendererFormat()
        fmt.scale = 1
        fmt.opaque = true
        let size = CGSize(width: w, height: h)
        let img = UIGraphicsImageRenderer(size: size, format: fmt).image { ctx in
            UIColor.black.setFill()
            ctx.fill(CGRect(origin: .zero, size: size))
            ctx.cgContext.interpolationQuality = .high
            var r = CGRect(origin: .zero, size: size)
            if cover {
                let s = max(size.width / image.size.width, size.height / image.size.height)
                let dw = image.size.width * s, dh = image.size.height * s
                r = CGRect(x: (size.width - dw) / 2, y: (size.height - dh) / 2, width: dw, height: dh)
            }
            image.draw(in: r)
        }
        return img.pngData()
    }
}

/// 참조 이미지 썸네일
struct RefThumb: View {
    let id: String
    @State private var img: UIImage?

    var body: some View {
        Color(.secondarySystemBackground)
            .overlay {
                if let img { Image(uiImage: img).resizable().scaledToFill() }
            }
            .clipped()
            .task(id: id) {
                let u = RefFiles.url(id)
                img = await Task.detached { UIImage(contentsOfFile: u.path)?.preparingThumbnail(of: CGSize(width: 160, height: 160)) }.value
            }
    }
}

/// 갤러리에서 이미지 하나 고르기
struct GalleryPicker: View {
    let title: String
    let onPick: (String) -> Void
    @Environment(Gallery.self) private var gallery
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: 2)], spacing: 2) {
                    ForEach(gallery.items) { r in
                        Button {
                            onPick(r.id)
                            dismiss()
                        } label: {
                            ThumbView(id: r.id).aspectRatio(2 / 3, contentMode: .fill)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .overlay {
                if gallery.items.isEmpty { Text("갤러리가 비어 있어요").foregroundStyle(.secondary) }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("취소") { dismiss() } } }
        }
    }
}
