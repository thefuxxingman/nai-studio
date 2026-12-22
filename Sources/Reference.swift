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
    /// 원본 파일 이름 (zip으로 내보낼 때 씀)
    var file: String = ""
    /// NAI 내보내기 파일과 맞추려고 보관 (V5는 충실도 1, 정보 추출 1)
    var fidelity: Double = 1
    var infoExtracted: Double = 1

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
        file = c.v(.file, "")
        fidelity = c.v(.fidelity, 1.0)
        infoExtracted = c.v(.infoExtracted, 1.0)
    }

    /// NAI 설명 문자열 → 종류·같은 옷 유지
    init(description d: String) {
        self.init()
        switch d.trimmingCharacters(in: .whitespaces).lowercased() {
        case "character": kind = .character; sameOutfit = false
        case "character_mainoutfit": kind = .character; sameOutfit = true
        case "character&style": kind = .charStyle; sameOutfit = true
        case "character&style_anyoutfit": kind = .charStyle; sameOutfit = false
        case "style": kind = .style
        case "costume", "outfit": kind = .outfit
        default: kind = .character
        }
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

    /// 보낼 때 쓰는 이미지 (V5 크기로 맞춘 PNG)
    static func url(_ id: String) -> URL { dir.appendingPathComponent(id + ".png") }
    /// 원본 이미지 (내보내기용)
    static func srcURL(_ id: String) -> URL { dir.appendingPathComponent(id + ".src") }

    static func load(_ id: String) -> Data? { try? Data(contentsOf: url(id)) }

    static func delete(_ id: String) {
        try? FileManager.default.removeItem(at: url(id))
        try? FileManager.default.removeItem(at: srcURL(id))
    }

    static func isPNG(_ d: Data) -> Bool { d.starts(with: [0x89, 0x50, 0x4E, 0x47]) }
    static func isJPEG(_ d: Data) -> Bool { d.starts(with: [0xFF, 0xD8, 0xFF]) }

    /// 원본을 보관하고 보낼 이미지를 만든다. 원본이 PNG·JPEG가 아니면(HEIC 등) JPEG로 바꿔 보관.
    /// 성공하면 원본 파일 이름(확장자 포함)을 돌려준다
    static func save(data: Data, id: String, name: String?) -> String? {
        guard let img = UIImage(data: data), let prepared = prepare(img) else { return nil }
        var src = data
        var ext = isPNG(data) ? "png" : "jpeg"
        if !isPNG(data) && !isJPEG(data) {
            guard let j = img.jpegData(compressionQuality: 0.95) else { return nil }
            src = j
            ext = "jpeg"
        }
        do {
            try prepared.write(to: url(id), options: .atomic)
            try src.write(to: srcURL(id), options: .atomic)
        } catch {
            return nil
        }
        var base = (name ?? "").trimmingCharacters(in: .whitespaces)
        if base.isEmpty { base = String(id.prefix(8)).lowercased() }
        let lower = base.lowercased()
        if ext == "png" && !lower.hasSuffix(".png") { base = (base as NSString).deletingPathExtension + ".png" }
        if ext == "jpeg" && !(lower.hasSuffix(".jpeg") || lower.hasSuffix(".jpg")) { base = (base as NSString).deletingPathExtension + ".jpeg" }
        return base
    }

    /// 내보낼 원본 (예전에 넣은 참조는 원본이 없어 보낼 이미지를 쓴다)
    static func source(_ r: Reference) -> (Data, String)? {
        if let d = try? Data(contentsOf: srcURL(r.id)) {
            return (d, r.file.isEmpty ? String(r.id.prefix(8)).lowercased() + (isPNG(d) ? ".png" : ".jpeg") : r.file)
        }
        if let d = load(r.id) { return (d, String(r.id.prefix(8)).lowercased() + ".png") }
        return nil
    }

    // MARK: NAI reference_images.zip

    /// zip을 읽어 참조 목록으로 (이미지는 저장까지 한다). (추가된 참조, 건너뛴 수)
    static func importZip(_ zip: Data) throws -> ([Reference], Int) {
        let files = try ZipArchive.read(zip)
        guard let metaData = files.first(where: { ($0.key as NSString).lastPathComponent.lowercased() == "metadata.json" })?.value,
              let meta = try JSONSerialization.jsonObject(with: metaData) as? [[String: Any]] else {
            throw AppError("metadata.json이 없어요 — NAI에서 내보낸 reference_images.zip인지 확인해 주세요")
        }
        var byName: [String: Data] = [:]
        for (k, v) in files { byName[(k as NSString).lastPathComponent] = v }
        var out: [Reference] = []
        var skipped = 0
        for m in meta {
            let name = m["filename"] as? String ?? ""
            guard let d = byName[(name as NSString).lastPathComponent] else { skipped += 1; continue }
            var r = Reference(description: m["description"] as? String ?? "character")
            r.strength = (m["strength"] as? NSNumber)?.doubleValue ?? 1
            r.fidelity = (m["fidelity"] as? NSNumber)?.doubleValue ?? 1
            r.infoExtracted = (m["information_extracted"] as? NSNumber)?.doubleValue ?? 1
            r.on = (m["enabled"] as? Bool) ?? true
            guard let file = save(data: d, id: r.id, name: name) else { skipped += 1; continue }
            r.file = file
            out.append(r)
        }
        return (out, skipped)
    }

    /// NAI와 같은 형식의 zip (원본 이미지 + metadata.json, 압축 없음)
    static func exportZip(_ refs: [Reference]) throws -> URL {
        var files: [(String, Data)] = []
        var meta: [[String: Any]] = []
        var used = Set<String>()
        for r in refs {
            guard let src = source(r) else { continue }
            let (d, n) = src
            var name = n
            var k = 2
            while used.contains(name.lowercased()) {
                let ns = n as NSString
                name = ns.deletingPathExtension + "-\(k)." + ns.pathExtension
                k += 1
            }
            used.insert(name.lowercased())
            files.append((name, d))
            meta.append([
                "filename": name,
                "description": r.caption,
                "fidelity": r.fidelity,
                "strength": r.strength,
                "information_extracted": r.infoExtracted,
                "enabled": r.on,
            ])
        }
        guard !files.isEmpty else { throw AppError("내보낼 참조 이미지가 없어요") }
        let json = try JSONSerialization.data(withJSONObject: meta, options: [.prettyPrinted, .withoutEscapingSlashes])
        files.append(("metadata.json", json))
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("reference_images.zip")
        try ZipArchive.write(files).write(to: u, options: .atomic)
        return u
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

/// 압축 없는(저장 방식) zip 쓰기와, 저장·deflate zip 읽기
enum ZipArchive {
    private static let crcTable: [UInt32] = (0..<256).map { i -> UInt32 in
        var c = UInt32(i)
        for _ in 0..<8 { c = (c & 1) != 0 ? 0xEDB8_8320 ^ (c >> 1) : c >> 1 }
        return c
    }

    static func crc32(_ d: Data) -> UInt32 {
        var c: UInt32 = 0xFFFF_FFFF
        d.withUnsafeBytes { (p: UnsafeRawBufferPointer) in
            for b in p { c = crcTable[Int((c ^ UInt32(b)) & 0xFF)] ^ (c >> 8) }
        }
        return c ^ 0xFFFF_FFFF
    }

    private static func le16(_ v: Int) -> [UInt8] { [UInt8(v & 0xFF), UInt8((v >> 8) & 0xFF)] }
    private static func le32(_ v: UInt32) -> [UInt8] { [UInt8(v & 0xFF), UInt8((v >> 8) & 0xFF), UInt8((v >> 16) & 0xFF), UInt8((v >> 24) & 0xFF)] }
    private static func cat(_ parts: [UInt8]...) -> [UInt8] { parts.flatMap { $0 } }

    static func write(_ files: [(String, Data)]) -> Data {
        var out = Data()
        var central = Data()
        // 날짜·시각 (MS-DOS 형식)
        let cal = Calendar(identifier: .gregorian)
        let c = cal.dateComponents([.year, .month, .day, .hour, .minute, .second], from: Date())
        let dosTime = ((c.hour ?? 0) << 11) | ((c.minute ?? 0) << 5) | ((c.second ?? 0) / 2)
        let dosDate = (max(0, (c.year ?? 1980) - 1980) << 9) | ((c.month ?? 1) << 5) | (c.day ?? 1)
        for (name, d) in files {
            let n = Data(name.utf8)
            let crc = crc32(d)
            let offset = UInt32(out.count)
            let size = UInt32(d.count)
            out.append(contentsOf: cat(le32(0x0403_4B50), le16(20), le16(0x0800), le16(0), le16(dosTime), le16(dosDate),
                                       le32(crc), le32(size), le32(size), le16(n.count), le16(0)))
            out.append(n)
            out.append(d)
            central.append(contentsOf: cat(le32(0x0201_4B50), le16(20), le16(20), le16(0x0800), le16(0), le16(dosTime), le16(dosDate),
                                           le32(crc), le32(size), le32(size), le16(n.count), le16(0), le16(0),
                                           le16(0), le16(0), le32(0), le32(offset)))
            central.append(n)
        }
        let cdOffset = UInt32(out.count)
        out.append(central)
        let end = cat(le32(0x0605_4B50), le16(0), le16(0), le16(files.count), le16(files.count),
                      le32(UInt32(central.count)), le32(cdOffset), le16(0))
        out.append(contentsOf: end)
        return out
    }

    /// 파일 이름 → 내용 (폴더 항목은 건너뜀)
    static func read(_ data: Data) throws -> [String: Data] {
        let b = [UInt8](data)
        func u16(_ o: Int) -> Int { Int(b[o]) | Int(b[o + 1]) << 8 }
        func u32(_ o: Int) -> Int { u16(o) | u16(o + 2) << 16 }
        guard b.count >= 22 else { throw AppError("zip 파일이 아니에요") }
        var eocd = -1
        var i = b.count - 22
        let stop = max(0, b.count - 65557)
        while i >= stop {
            if u32(i) == 0x0605_4B50 { eocd = i; break }
            i -= 1
        }
        guard eocd >= 0 else { throw AppError("zip 파일이 아니에요") }
        let count = u16(eocd + 10)
        var p = u32(eocd + 16)
        var out: [String: Data] = [:]
        for _ in 0..<count {
            guard p + 46 <= b.count, u32(p) == 0x0201_4B50 else { throw AppError("zip 목록이 깨져 있어요") }
            let method = u16(p + 10)
            let csize = u32(p + 20)
            let nlen = u16(p + 28), xlen = u16(p + 30), clen = u16(p + 32)
            let lho = u32(p + 42)
            guard p + 46 + nlen <= b.count else { throw AppError("zip 목록이 깨져 있어요") }
            let name = String(decoding: b[(p + 46)..<(p + 46 + nlen)], as: UTF8.self)
            p += 46 + nlen + xlen + clen
            if name.hasSuffix("/") { continue }
            guard lho + 30 <= b.count else { continue }
            let start = lho + 30 + u16(lho + 26) + u16(lho + 28)
            guard start + csize <= b.count else { continue }
            let chunk = Data(b[start..<(start + csize)])
            switch method {
            case 0: out[name] = chunk
            case 8: out[name] = try (chunk as NSData).decompressed(using: .zlib) as Data
            default: continue
            }
        }
        return out
    }
}

/// 공유 시트 (파일 내보내기)
struct ActivitySheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ vc: UIActivityViewController, context: Context) {}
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
