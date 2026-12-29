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

// MARK: 그리기 판 (UIKit): 한 손가락 = 칠하기, 두 손가락 = 확대·축소·이동

final class ZoomScroll: UIScrollView {
    weak var content: UIView?
    var imageSize: CGSize = .zero
    private var lastSize: CGSize = .zero

    override func layoutSubviews() {
        super.layoutSubviews()
        guard imageSize.width > 0, imageSize.height > 0, bounds.width > 0, bounds.height > 0 else { return }
        if bounds.size != lastSize {
            let fit = min(bounds.width / imageSize.width, bounds.height / imageSize.height)
            let atFit = lastSize == .zero || abs(zoomScale - minimumZoomScale) < 0.0001
            minimumZoomScale = fit
            maximumZoomScale = max(fit * 10, 4)
            if atFit || zoomScale < fit { zoomScale = fit }
            lastSize = bounds.size
        }
        center()
    }

    /// 이미지가 화면보다 작을 때 가운데에 두기
    func center() {
        guard let content else { return }
        let w = content.frame.width, h = content.frame.height
        let x = max(0, (bounds.width - w) / 2), y = max(0, (bounds.height - h) / 2)
        let ins = UIEdgeInsets(top: y, left: x, bottom: y, right: x)
        if contentInset != ins { contentInset = ins }
    }
}

struct MaskCanvas: UIViewRepresentable {
    let image: UIImage
    let size: CGSize
    @Binding var strokes: [MaskStroke]
    /// 붓 굵기 (화면 포인트). 확대하면 이미지 기준으로는 가늘어진다
    var brush: CGFloat
    var erasing: Bool
    var maskVisible: Bool
    var enabled: Bool
    /// 바뀌면 화면에 맞춤으로 되돌린다
    var fitToken: Int

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> ZoomScroll {
        let c = context.coordinator
        let sv = ZoomScroll()
        sv.delegate = c
        sv.imageSize = size
        sv.bouncesZoom = true
        sv.showsHorizontalScrollIndicator = false
        sv.showsVerticalScrollIndicator = false
        sv.contentInsetAdjustmentBehavior = .never
        sv.backgroundColor = .black
        sv.delaysContentTouches = false
        sv.panGestureRecognizer.minimumNumberOfTouches = 2

        let content = UIView(frame: CGRect(origin: .zero, size: size))
        let iv = UIImageView(frame: content.bounds)
        iv.image = image
        iv.contentMode = .scaleToFill
        let ov = UIImageView(frame: content.bounds)
        ov.contentMode = .scaleToFill
        ov.alpha = 0.55
        content.addSubview(iv)
        content.addSubview(ov)
        sv.addSubview(content)
        sv.contentSize = size
        sv.content = content

        let pan = UIPanGestureRecognizer(target: c, action: #selector(Coordinator.pan(_:)))
        pan.maximumNumberOfTouches = 1
        pan.delegate = c
        content.addGestureRecognizer(pan)
        let tap = UITapGestureRecognizer(target: c, action: #selector(Coordinator.tap(_:)))
        tap.delegate = c
        content.addGestureRecognizer(tap)

        c.scroll = sv
        c.content = content
        c.imageView = iv
        c.overlay = ov
        c.setup()
        return sv
    }

    func updateUIView(_ sv: ZoomScroll, context: Context) {
        let c = context.coordinator
        c.parent = self
        if c.imageView?.image !== image { c.imageView?.image = image }
        c.overlay?.isHidden = !maskVisible
        if c.rendered != strokes { c.redraw(strokes) }
        if c.fitToken != fitToken {
            c.fitToken = fitToken
            sv.setZoomScale(sv.minimumZoomScale, animated: true)
        }
    }

    @MainActor
    final class Coordinator: NSObject, UIScrollViewDelegate, UIGestureRecognizerDelegate {
        var parent: MaskCanvas
        weak var scroll: ZoomScroll?
        weak var content: UIView?
        weak var imageView: UIImageView?
        weak var overlay: UIImageView?
        var rendered: [MaskStroke] = []
        var fitToken: Int
        private var current: MaskStroke?
        private var dropping = false
        private var ctx: CGContext?

        init(_ p: MaskCanvas) {
            parent = p
            fitToken = p.fitToken
        }

        func setup() {
            let w = Int(parent.size.width), h = Int(parent.size.height)
            ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            ctx?.translateBy(x: 0, y: CGFloat(h))
            ctx?.scaleBy(x: 1, y: -1)
            ctx?.setLineCap(.round)
            ctx?.setLineJoin(.round)
            redraw(parent.strokes)
        }

        func redraw(_ strokes: [MaskStroke]) {
            guard let ctx else { return }
            ctx.clear(CGRect(origin: .zero, size: parent.size))
            for s in strokes { draw(s, from: 0) }
            rendered = strokes
            push()
        }

        private func draw(_ s: MaskStroke, from i: Int) {
            guard let ctx, !s.points.isEmpty else { return }
            ctx.setBlendMode(s.erase ? .clear : .normal)
            let col = UIColor(Theme.accent).cgColor
            ctx.setStrokeColor(col)
            ctx.setFillColor(col)
            ctx.setLineWidth(s.width)
            let pts = Array(s.points[max(0, i - 1)...])
            if pts.count == 1, let p = pts.first {
                ctx.fillEllipse(in: CGRect(x: p.x - s.width / 2, y: p.y - s.width / 2, width: s.width, height: s.width))
            } else {
                ctx.beginPath()
                ctx.addLines(between: pts)
                ctx.strokePath()
            }
        }

        private func push() {
            overlay?.image = ctx?.makeImage().map { UIImage(cgImage: $0) }
        }

        /// 두 번째 손가락이 닿으면 칠하던 획은 버린다 (확대·이동으로 본다)
        private func drop() {
            if current != nil {
                current = nil
                redraw(rendered)
            }
            dropping = true
        }

        private var width: CGFloat { parent.brush / max(scroll?.zoomScale ?? 1, 0.01) }

        @objc func pan(_ g: UIPanGestureRecognizer) {
            guard parent.enabled, let content, let scroll else { return }
            let pinch = scroll.pinchGestureRecognizer?.state
            if g.numberOfTouches > 1 || scroll.isZooming || pinch == .began || pinch == .changed {
                drop()
                return
            }
            let p = g.location(in: content)
            switch g.state {
            case .began:
                dropping = false
                let t = g.translation(in: content)
                let s = MaskStroke(points: [CGPoint(x: p.x - t.x, y: p.y - t.y), p], width: width, erase: parent.erasing)
                current = s
                draw(s, from: 0)
                push()
            case .changed:
                guard !dropping, var s = current else { return }
                s.points.append(p)
                current = s
                draw(s, from: s.points.count - 1)
                push()
            case .ended:
                if !dropping, let s = current {
                    rendered.append(s)
                    parent.strokes.append(s)
                }
                current = nil
            default:
                drop()
            }
        }

        @objc func tap(_ g: UITapGestureRecognizer) {
            guard parent.enabled, g.state == .ended, let content else { return }
            let s = MaskStroke(points: [g.location(in: content)], width: width, erase: parent.erasing)
            draw(s, from: 0)
            push()
            rendered.append(s)
            parent.strokes.append(s)
        }

        func viewForZooming(in scrollView: UIScrollView) -> UIView? { content }

        func scrollViewDidZoom(_ scrollView: UIScrollView) { (scrollView as? ZoomScroll)?.center() }

        func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
    }
}

// MARK: 인페인트 화면

/// 다시 그릴 곳을 손가락으로 칠하고 보낸다. 결과가 나오면 그 위에서 이어서 다듬는다 (마스크는 그대로)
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
    @State private var brush: CGFloat = 28
    @State private var erasing = false
    @State private var maskVisible = true
    /// NAI처럼 기본은 지금 프롬프트 탭의 프롬프트
    @State private var useOriginal = false
    @State private var history: [UIImage] = []
    @State private var working = false
    @State private var note: String?
    @State private var showSettings = false
    @State private var fitToken = 0

    init(source: InpaintSource) {
        self.source = source
        _base = State(initialValue: source.image)
        // 기본은 이 이미지의 프롬프트 (정보가 없을 때만 지금 프롬프트 탭)
        _useOriginal = State(initialValue: source.comp != nil)
        let px = CGSize(width: source.image.size.width * source.image.scale, height: source.image.size.height * source.image.scale)
        let (fw, fh) = Mask.fitSize(px)
        _w = State(initialValue: fw)
        _h = State(initialValue: fh)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                ZStack {
                    MaskCanvas(image: base, size: CGSize(width: w, height: h), strokes: $strokes, brush: brush,
                               erasing: erasing, maskVisible: maskVisible, enabled: !working, fitToken: fitToken)
                    if working {
                        VStack(spacing: 8) {
                            ProgressView().controlSize(.large)
                            TimelineView(.periodic(from: .now, by: 1)) { ctx in
                                Text("인페인트 중… \(max(0, Int(ctx.date.timeIntervalSince(gen.startedAt ?? ctx.date))))초").font(.subheadline)
                            }
                        }
                        .padding(16)
                        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14))
                        .allowsHitTesting(false)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.black)
                controls
            }
            .navigationTitle("인페인트")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("닫기") { dismiss() } }
                ToolbarItem(placement: .principal) {
                    Text("\(w)×\(h)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
                ToolbarItemGroup(placement: .primaryAction) {
                    Button { fitToken += 1 } label: { Image(systemName: "arrow.up.left.and.down.right.magnifyingglass") }
                        .accessibilityLabel("화면에 맞추기")
                    Button { showSettings = true } label: { Image(systemName: "slider.horizontal.3") }
                        .accessibilityLabel("인페인트 설정")
                }
            }
            .sheet(isPresented: $showSettings) {
                InpaintSettings(useOriginal: $useOriginal, hasOriginal: source.comp != nil)
                    .presentationDetents([.height(340)])
            }
        }
        .interactiveDismissDisabled(working)
    }

    private var controls: some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                Picker("도구", selection: $erasing) {
                    Text("칠하기").tag(false)
                    Text("지우개").tag(true)
                }
                .pickerStyle(.segmented)
                Button { maskVisible.toggle() } label: { Image(systemName: maskVisible ? "eye" : "eye.slash") }
                    .accessibilityLabel("마스크 보이기")
                Button { _ = strokes.popLast() } label: { Image(systemName: "arrow.uturn.backward") }
                    .disabled(strokes.isEmpty || working)
                Button(role: .destructive) { strokes = [] } label: { Image(systemName: "trash") }
                    .disabled(strokes.isEmpty || working)
            }
            HStack(spacing: 8) {
                Image(systemName: "circle.fill").font(.system(size: 6)).foregroundStyle(.secondary)
                Slider(value: $brush, in: 6...80)
                Image(systemName: "circle.fill").font(.system(size: 18)).foregroundStyle(.secondary)
            }
            Button { showSettings = true } label: {
                HStack {
                    Text("강도 \(PromptBuilder.fmt(store.lib.settings.inpaintStrength)) · \(useOriginal && source.comp != nil ? "이 이미지 프롬프트" : "지금 프롬프트 탭")")
                    Spacer()
                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                }
                .font(.subheadline)
                .foregroundStyle(Color.primary)
            }
            if !history.isEmpty {
                HStack(spacing: 8) {
                    Button {
                        if let prev = history.popLast() { base = prev }
                        note = "이전 이미지로 돌아갔어요"
                    } label: { Label("이전 이미지", systemImage: "arrow.uturn.backward.circle") }
                    .buttonStyle(.bordered)
                    Button { run(reroll: true) } label: { Label("다시 뽑기", systemImage: "dice") }
                        .buttonStyle(.bordered)
                        .disabled(working || !Mask.hasPaint(strokes))
                }
                .frame(maxWidth: .infinity)
            }
            Button { run(reroll: false) } label: {
                Label(working ? "생성 중…" : "인페인트", systemImage: "wand.and.stars").frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(working || !Mask.hasPaint(strokes))
            Text(note ?? (Mask.hasPaint(strokes) ? "칠한 곳만 다시 그려요 · 두 손가락으로 확대·이동" : "한 손가락으로 칠하고, 두 손가락으로 확대·이동해요"))
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(2)
        }
        .padding()
        .background(.bar)
    }

    /// reroll: 결과 대신 그 전 이미지에서 같은 마스크로 다시 (지금 결과를 바꿔치기)
    private func run(reroll: Bool) {
        let src = reroll ? (history.last ?? base) : base
        guard let img = RefFiles.render(src, width: w, height: h, cover: false),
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
                if let out = await gallery.full(rec.id) {
                    if !reroll || history.isEmpty { history.append(src) }
                    base = out
                }
                note = (gen.message ?? "인페인트 완료") + " · 마스크는 그대로라 이어서 다듬을 수 있어요"
            } catch {
                note = error.localizedDescription
            }
            working = false
        }
    }
}

struct InpaintSettings: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Binding var useOriginal: Bool
    let hasOriginal: Bool

    var body: some View {
        @Bindable var store = store
        NavigationStack {
            Form {
                Section {
                    HStack {
                        Slider(value: $store.lib.settings.inpaintStrength, in: 0.1...1, step: 0.05)
                        Text(PromptBuilder.fmt(store.lib.settings.inpaintStrength)).monospacedDigit().frame(width: 40)
                    }
                } header: {
                    Text("강도")
                } footer: {
                    Text("1(NAI 기본)이면 칠한 곳을 완전히 새로 그리고, 낮출수록 원래 모습을 더 남겨요")
                }
                Section {
                    Picker("프롬프트", selection: $useOriginal) {
                        Text("이 이미지 프롬프트").tag(true)
                        Text("지금 프롬프트 탭").tag(false)
                    }
                    .pickerStyle(.segmented)
                    .disabled(!hasOriginal)
                } footer: {
                    Text(hasOriginal ? "기본은 이 이미지를 만든 프롬프트(캐릭터·위치 포함)예요. 바꾼 내용으로 그리고 싶으면 지금 프롬프트 탭을 고르세요" : "이 이미지에는 프롬프트 정보가 없어서 지금 프롬프트 탭을 써요")
                }
                Section {
                    LabeledContent("모델", value: NAIClient.inpaintModel(store.lib.settings.model))
                }
            }
            .navigationTitle("인페인트 설정")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("완료") { dismiss() } } }
        }
    }
}
