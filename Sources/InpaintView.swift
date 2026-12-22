import SwiftUI

/// 인페인트를 시작할 이미지와 (있으면) 그 이미지의 프롬프트
struct InpaintSource: Identifiable {
    let id = UUID()
    var image: UIImage
    var comp: Composition?
}

extension Composition {
    /// 사진 메타데이터에서 읽은 프롬프트를 그대로 보낼 프롬프트로
    init(imported p: ImportedPrompt) {
        self.init(
            main: p.main,
            neg: p.neg,
            chars: p.chars.map { c in
                let pos = PromptBuilder.parsePos(c.pos)
                return CharPrompt(prompt: c.prompt, uc: c.uc, x: pos?.0 ?? 0.5, y: pos?.1 ?? 0.5, hasPos: pos != nil)
            },
            labels: ["사진에서"],
            used: []
        )
    }
}

/// 손가락으로 칠한 한 획 (좌표·굵기는 이미지 픽셀 기준)
struct MaskStroke: Equatable {
    var points: [CGPoint]
    var width: CGFloat
    var erase: Bool
}

enum Mask {
    /// 보낼 크기: 64의 배수, 1024×1024 픽셀 이하 (Opus 무료 조건), 비율은 최대한 유지
    static func fitSize(_ px: CGSize) -> (Int, Int) {
        let w = Int(px.width.rounded()), h = Int(px.height.rounded())
        guard w > 0, h > 0 else { return (832, 1216) }
        if w % 64 == 0, h % 64 == 0, w * h <= 1_048_576 { return (w, h) }
        if w * h <= 1_048_576 { return (max(64, w / 64 * 64), max(64, h / 64 * 64)) }
        let a = Double(w) / Double(h)
        let W = max(64, Int(sqrt(1_048_576.0 * a) / 64) * 64)
        let H = max(64, Int(Double(W) / a / 64) * 64)
        return (W, H)
    }

    static func hasPaint(_ strokes: [MaskStroke]) -> Bool { strokes.contains { !$0.erase } }

    /// 흰색 = 다시 그릴 곳. 모델이 8픽셀 단위로 보므로 8×8 칸 단위로 맞춘다 (조금이라도 칠한 칸은 흰색)
    static func png(_ strokes: [MaskStroke], width: Int, height: Int) -> Data? {
        let gw = max(1, width / 8), gh = max(1, height / 8)
        guard let ctx = CGContext(data: nil, width: gw, height: gh, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
        ctx.setFillColor(gray: 0, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: gw, height: gh))
        // CG는 아래가 원점이라 뒤집고, 이미지 픽셀 → 1/8 칸 좌표로
        ctx.translateBy(x: 0, y: CGFloat(gh))
        ctx.scaleBy(x: 1.0 / 8.0, y: -1.0 / 8.0)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        for s in strokes {
            let g: CGFloat = s.erase ? 0 : 1
            ctx.setStrokeColor(gray: g, alpha: 1)
            ctx.setFillColor(gray: g, alpha: 1)
            ctx.setLineWidth(s.width)
            if s.points.count == 1, let p = s.points.first {
                ctx.fillEllipse(in: CGRect(x: p.x - s.width / 2, y: p.y - s.width / 2, width: s.width, height: s.width))
            } else if s.points.count > 1 {
                ctx.beginPath()
                ctx.addLines(between: s.points)
                ctx.strokePath()
            }
        }
        guard let raw = ctx.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        let rowBytes = ctx.bytesPerRow
        for y in 0..<gh {
            for x in 0..<gw {
                let i = y * rowBytes + x
                raw[i] = raw[i] > 24 ? 255 : 0
            }
        }
        guard let small = ctx.makeImage() else { return nil }
        let fmt = UIGraphicsImageRendererFormat()
        fmt.scale = 1
        fmt.opaque = true
        let size = CGSize(width: width, height: height)
        let img = UIGraphicsImageRenderer(size: size, format: fmt).image { r in
            r.cgContext.interpolationQuality = .none
            UIImage(cgImage: small).draw(in: CGRect(origin: .zero, size: size))
        }
        return img.pngData()
    }
}

/// 인페인트: 다시 그릴 곳을 손가락으로 칠하고 보낸다
struct InpaintView: View {
    @Environment(Generator.self) private var gen
    @Environment(Store.self) private var store
    @Environment(Gallery.self) private var gallery
    @Environment(\.dismiss) private var dismiss
    let source: InpaintSource

    @State private var base: UIImage
    @State private var w: Int
    @State private var h: Int
    @State private var strokes: [MaskStroke] = []
    @State private var current: MaskStroke?
    @State private var brush: CGFloat = 64
    @State private var erasing = false
    @State private var useOriginal: Bool
    @State private var result: UIImage?
    @State private var showResult = true
    @State private var working = false
    @State private var note: String?
    @State private var showSettings = false

    init(source: InpaintSource) {
        self.source = source
        _base = State(initialValue: source.image)
        let px = CGSize(width: source.image.size.width * source.image.scale, height: source.image.size.height * source.image.scale)
        let (fw, fh) = Mask.fitSize(px)
        _w = State(initialValue: fw)
        _h = State(initialValue: fh)
        _useOriginal = State(initialValue: source.comp != nil)
    }

    private var viewingResult: Bool { result != nil && showResult }

    var body: some View {
        @Bindable var store = store
        NavigationStack {
            VStack(spacing: 0) {
                canvas
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color.black)
                controls(settings: $store.lib.settings)
            }
            .navigationTitle("인페인트")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("닫기") { dismiss() } }
                ToolbarItem(placement: .principal) {
                    Text("\(w)×\(h)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
            }
        }
        .interactiveDismissDisabled(working)
    }

    // MARK: 그리기 판

    private var canvas: some View {
        GeometryReader { geo in
            let W = CGFloat(w), H = CGFloat(h)
            let sc = min(geo.size.width / W, geo.size.height / H)
            let rect = CGRect(x: (geo.size.width - W * sc) / 2, y: (geo.size.height - H * sc) / 2, width: W * sc, height: H * sc)
            ZStack(alignment: .topLeading) {
                Image(uiImage: viewingResult ? (result ?? base) : base)
                    .resizable()
                    .frame(width: rect.width, height: rect.height)
                    .offset(x: rect.minX, y: rect.minY)
                if !viewingResult {
                    Canvas { ctx, _ in
                        ctx.drawLayer { layer in
                            for s in strokes + (current.map { [$0] } ?? []) {
                                let pts = s.points.map { CGPoint(x: rect.minX + $0.x * sc, y: rect.minY + $0.y * sc) }
                                let lw = s.width * sc
                                layer.blendMode = s.erase ? .clear : .normal
                                if pts.count == 1, let p = pts.first {
                                    layer.fill(Path(ellipseIn: CGRect(x: p.x - lw / 2, y: p.y - lw / 2, width: lw, height: lw)), with: .color(Theme.accent))
                                } else if pts.count > 1 {
                                    var path = Path()
                                    path.addLines(pts)
                                    layer.stroke(path, with: .color(Theme.accent), style: StrokeStyle(lineWidth: lw, lineCap: .round, lineJoin: .round))
                                }
                            }
                        }
                    }
                    .opacity(0.55)
                    .allowsHitTesting(false)
                }
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { v in
                        guard !viewingResult, !working, sc > 0 else { return }
                        let p = CGPoint(x: (v.location.x - rect.minX) / sc, y: (v.location.y - rect.minY) / sc)
                        if current == nil {
                            current = MaskStroke(points: [p], width: brush, erase: erasing)
                        } else {
                            current?.points.append(p)
                        }
                    }
                    .onEnded { _ in
                        if let c = current { strokes.append(c) }
                        current = nil
                    }
            )
            .overlay(alignment: .center) {
                if working {
                    VStack(spacing: 8) {
                        ProgressView().controlSize(.large)
                        TimelineView(.periodic(from: .now, by: 1)) { ctx in
                            Text("인페인트 중… \(max(0, Int(ctx.date.timeIntervalSince(gen.startedAt ?? ctx.date))))초").font(.subheadline)
                        }
                    }
                    .padding(16)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14))
                }
            }
        }
    }

    // MARK: 아래 조작부

    private func controls(settings: Binding<GenSettings>) -> some View {
        VStack(spacing: 10) {
            if result != nil {
                HStack {
                    Picker("보기", selection: $showResult) {
                        Text("결과").tag(true)
                        Text("원본·마스크").tag(false)
                    }
                    .pickerStyle(.segmented)
                    Button("이걸로 이어서") {
                        if let r = result { base = r }
                        result = nil
                        strokes = []
                        note = "결과 위에 새로 칠해서 이어서 다듬어요"
                    }
                    .buttonStyle(.bordered)
                }
            }
            HStack(spacing: 10) {
                Picker("도구", selection: $erasing) {
                    Label("칠하기", systemImage: "paintbrush.pointed").tag(false)
                    Label("지우개", systemImage: "eraser").tag(true)
                }
                .pickerStyle(.segmented)
                Button { _ = strokes.popLast() } label: { Image(systemName: "arrow.uturn.backward") }
                    .disabled(strokes.isEmpty || working)
                Button(role: .destructive) { strokes = [] } label: { Image(systemName: "trash") }
                    .disabled(strokes.isEmpty || working)
            }
            HStack(spacing: 8) {
                Image(systemName: "circle.fill").font(.system(size: 6)).foregroundStyle(.secondary)
                Slider(value: $brush, in: 16...256)
                Image(systemName: "circle.fill").font(.system(size: 18)).foregroundStyle(.secondary)
            }
            DisclosureGroup(isExpanded: $showSettings) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("강도 \(PromptBuilder.fmt(settings.wrappedValue.inpaintStrength))").font(.caption).frame(width: 64, alignment: .leading)
                        Slider(value: settings.inpaintStrength, in: 0.1...1, step: 0.05)
                    }
                    HStack {
                        Text("노이즈 \(PromptBuilder.fmt(settings.wrappedValue.inpaintNoise))").font(.caption).frame(width: 64, alignment: .leading)
                        Slider(value: settings.inpaintNoise, in: 0...0.5, step: 0.05)
                    }
                    if source.comp != nil {
                        Picker("프롬프트", selection: $useOriginal) {
                            Text("이 이미지 프롬프트").tag(true)
                            Text("지금 프롬프트 탭").tag(false)
                        }
                        .pickerStyle(.segmented)
                    }
                    Text("강도가 높을수록 칠한 곳을 많이 바꿔요. 모델: \(NAIClient.inpaintModel(settings.wrappedValue.model))")
                        .font(.caption2).foregroundStyle(.secondary)
                }
                .padding(.top, 6)
            } label: {
                Text("강도 \(PromptBuilder.fmt(settings.wrappedValue.inpaintStrength)) · \(source.comp != nil && useOriginal ? "이 이미지 프롬프트" : "지금 프롬프트 탭")")
                    .font(.subheadline)
            }
            Button { run() } label: {
                Label(working ? "생성 중…" : (result == nil ? "인페인트" : "같은 마스크로 다시"), systemImage: "wand.and.stars")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(working || !Mask.hasPaint(strokes))
            Text(note ?? (Mask.hasPaint(strokes) ? "칠한 곳만 다시 그려요 · 결과는 갤러리에 저장" : "다시 그릴 곳을 손가락으로 칠해 주세요"))
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(2)
        }
        .padding()
        .background(.bar)
    }

    private func run() {
        guard let img = RefFiles.render(base, width: w, height: h, cover: false),
              let mask = Mask.png(strokes, width: w, height: h) else {
            note = "이미지를 준비하지 못했어요"
            return
        }
        let comp = (useOriginal ? source.comp : nil) ?? gen.composition()
        working = true
        note = nil
        Task {
            do {
                let rec = try await gen.inpaint(image: img, mask: mask, width: w, height: h, comp: comp)
                result = await gallery.full(rec.id)
                showResult = true
                note = gen.message
            } catch {
                note = error.localizedDescription
            }
            working = false
        }
    }
}
