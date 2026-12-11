import SwiftUI

/// カードをスワイプして仕分ける画面
struct SortView<B: SortBackend>: View {
    @ObservedObject var store: B
    @EnvironmentObject private var speaker: Speaker
    @Environment(\.dismiss) private var dismiss
    @Environment(\.displayScale) private var displayScale

    // いちばん上のカードの状態
    @State private var offset: CGSize = .zero
    @State private var lift: CGFloat = 1
    @State private var grabSign: CGFloat = 1
    @State private var dragging = false

    @State private var flying: [FlyingCard] = []
    @State private var hot: Target?
    /// 固定アルバムで次を始めるとき、下の行き先を選ぶ
    @State private var choosingDown: AlbumInfo?
    @State private var bumped: Dir?
    @State private var confettiStart: Date?
    @State private var stage: CGSize = .zero

    private struct FlyingCard: Identifiable {
        let id = UUID()
        let assetID: String
        var offset: CGSize
        var rotation: Double
        var scale: CGFloat
        var opacity: Double
    }

    private func title(_ t: Target) -> String {
        switch t {
        case .dest(let d): store.title(for: d)
        case .back: Target.backTitle
        case .down: store.session.map { store.downTitle($0) } ?? ""
        }
    }

    private func color(_ t: Target) -> Color {
        switch t {
        case .dest(let d): store.color(for: d)
        case .back, .down: Target.backColor
        }
    }

    private var cardSize: CGSize {
        CGSize(width: max(100, min(stage.width - 64, 420)), height: max(100, min(stage.height - 80, 640)))
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            GeometryReader { geo in
                ZStack {
                    if let s = store.session {
                        if s.isFinished {
                            DoneView(store: store, session: s) { start(albumID: $0) } close: { dismiss() }
                                .transition(.scale(scale: 0.85).combined(with: .opacity))
                        } else {
                            cards(s)
                            edges(s)
                        }
                    }
                    ForEach(flying) { f in
                        store.cardView(f.assetID, size: cardSize)
                            .scaleEffect(f.scale)
                            .rotationEffect(.degrees(f.rotation))
                            .offset(f.offset)
                            .opacity(f.opacity)
                            .allowsHitTesting(false)
                            .zIndex(100)
                    }
                }
                .frame(width: geo.size.width, height: geo.size.height)
                .coordinateSpace(name: "stage")
                .onAppear { stage = geo.size }
                .onChange(of: geo.size) { _, new in stage = new }
            }
            footer
        }
        .background(Color.bg.ignoresSafeArea())
        .overlay {
            if let start = confettiStart {
                ConfettiView(start: start, colors: Dir.allCases.map { store.color(for: $0) })
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
                    .task {
                        try? await Task.sleep(for: .seconds(3))
                        confettiStart = nil
                    }
            }
        }
        .onChange(of: hot) { _, new in if new != nil { Haptics.tick() } }
        // いちばん上のカードが変わったら読み上げる（CSV から作ったカードだけ）
        .onChange(of: store.session?.remaining.first) { _, id in
            speak(id)
            // 次の 2 枚の日本語を先に作っておく（VOICEVOX のとき）
            let next = store.session?.remaining.dropFirst().prefix(2).compactMap { store.wordCard(for: $0) } ?? []
            speaker.prefetch(next)
        }
        .onAppear {
            speak(store.session?.remaining.first)
            speaker.prefetch(store.session?.remaining.dropFirst().prefix(2).compactMap { store.wordCard(for: $0) } ?? [])
        }
        .onDisappear { speaker.stop() }
        .onAppear { Haptics.prepare() }
        .onChange(of: store.session?.remaining.prefix(6).map { $0 } ?? []) { _, ids in prefetch(ids) }
        .onChange(of: stage) { _, _ in prefetch(store.session?.remaining.prefix(6).map { $0 } ?? []) }
        .sheet(item: $choosingDown) { a in
            DownPicker(source: a, candidates: store.downCandidates(for: a.id), unit: store.unit, noun: store.sourceNoun) { downID in
                choosingDown = nil
                start(albumID: a.id, downID: downID)
            }
        }
        .toast()
    }

    /// 下スワイプの行き先。固定アルバムが仕分け元なら選んだアルバムへ、それ以外は仕分け元に戻す
    private func downTarget(_ s: SessionState?) -> Target {
        s?.downID != nil ? .down : .back
    }

    // MARK: - 上下のバー

    private var header: some View {
        HStack {
            Button { dismiss() } label: {
                Image(systemName: "chevron.down")
                    .font(.system(size: 18, weight: .bold))
                    .frame(width: 44, height: 44)
                    .background(Circle().fill(Color.panel))
            }
            .buttonStyle(PressStyle())
            Spacer()
            if let s = store.session {
                VStack(spacing: 2) {
                    Text(s.sourceTitle).font(.subheadline.weight(.bold)).lineLimit(1)
                    Text("残り \(s.remaining.count) / \(s.total) \(store.unit)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(Color.sub)
                        .contentTransition(.numericText())
                        .animation(.snappy, value: s.remaining.count)
                }
            }
            Spacer()
            Color.clear.frame(width: 44, height: 44)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
    }

    private var currentWord: WordCard? {
        store.session?.remaining.first.flatMap { store.wordCard(for: $0) }
    }

    private func speak(_ assetID: String?) {
        let card = assetID.flatMap { store.wordCard(for: $0) }
        if card == nil { speaker.stop() } else { speaker.play(card) }
    }

    private var footer: some View {
        HStack {
            Button(action: undo) {
                Image(systemName: "arrow.uturn.backward")
                    .font(.system(size: 18, weight: .bold))
                    .frame(width: 52, height: 52)
                    .background(Circle().fill(Color.panel))
            }
            .buttonStyle(PressStyle())
            .disabled(!store.canUndo)
            .opacity(store.canUndo ? 1 : 0.3)
            Spacer()
            if currentWord != nil {
                Button {
                    speaker.enabled.toggle()
                    if speaker.enabled { speak(store.session?.remaining.first) }
                } label: {
                    Image(systemName: speaker.enabled ? "speaker.wave.2.fill" : "speaker.slash.fill")
                        .font(.system(size: 18, weight: .bold))
                        .frame(width: 52, height: 52)
                        .background(Circle().fill(Color.panel))
                }
                .buttonStyle(PressStyle())
            }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 6)
    }

    // MARK: - カードの山

    private func cards(_ s: SessionState) -> some View {
        let (_, p) = classify(offset)
        let k = min(1, p)
        return ForEach(Array(s.remaining.prefix(3).enumerated()), id: \.element) { i, id in
            let top = i == 0
            let depth = top ? 0 : CGFloat(i) - k
            store.cardView(id, size: cardSize)
                .overlay { if top { feedback } }
                .brightness(top ? 0 : -0.25 * Double(depth))
                .scaleEffect(top ? lift : 1 - 0.055 * depth)
                .rotationEffect(.degrees(top ? rotation(offset) : 0))
                .offset(top ? offset : CGSize(width: 0, height: 16 * depth))
                .zIndex(Double(10 - i))
                .gesture(drag, including: top ? .all : .none)
                .transition(.asymmetric(insertion: .scale(scale: 0.85).combined(with: .opacity), removal: .identity))
        }
    }

    /// 引っ張った方向の色とスタンプ
    @ViewBuilder
    private var feedback: some View {
        let (dir, p) = classify(offset)
        if let dir {
            let c = color(dir)
            ZStack {
                RadialGradient(colors: [c.opacity(0.6 * min(1, p)), .clear], center: dir.unitPoint,
                               startRadius: 0, endRadius: cardSize.width * 1.3)
                Text(title(dir))
                    .font(.system(size: 28, weight: .black))
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .foregroundStyle(c)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 10)
                    .background(RoundedRectangle(cornerRadius: 16).fill(.black.opacity(0.4)))
                    .overlay(RoundedRectangle(cornerRadius: 16).stroke(c, lineWidth: 4))
                    .padding(.horizontal, 24)
                    .rotationEffect(.degrees(-rotation(offset)))
                    .scaleEffect(0.6 + min(1, p) * 0.4 + (p >= 1 ? 0.08 : 0))
                    .opacity(max(0, min(1, (p - 0.25) / 0.6)))
                    .animation(.spring(response: 0.2, dampingFraction: 0.6), value: p >= 1)
            }
            .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
            .allowsHitTesting(false)
        }
    }

    // MARK: - 端のラベル

    private func edges(_ s: SessionState) -> some View {
        ZStack {
            edge(.dest(.up), s).frame(maxHeight: .infinity, alignment: .top).padding(.top, 2)
            edge(downTarget(s), s).frame(maxHeight: .infinity, alignment: .bottom).padding(.bottom, 2)
            edge(.dest(.left), s)
                .fixedSize()
                .rotationEffect(.degrees(-90))
                .frame(width: 40)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, 4)
            edge(.dest(.right), s)
                .fixedSize()
                .rotationEffect(.degrees(90))
                .frame(width: 40)
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(.trailing, 4)
        }
        .allowsHitTesting(false)
        .zIndex(50)
    }

    private func edge(_ t: Target, _ s: SessionState) -> some View {
        let isHot = hot == t
        let c = color(t)
        return HStack(spacing: 6) {
            Text(title(t)).lineLimit(1)
            if case .dest(let d) = t {
                Text("\(s.count(d))")
                    .monospacedDigit()
                    .opacity(0.8)
                    .contentTransition(.numericText())
                    .scaleEffect(bumped == d ? 1.8 : 1)
            } else if t == .down {
                Text("\(s.downCount)")
                    .monospacedDigit()
                    .opacity(0.8)
                    .contentTransition(.numericText())
            }
        }
        .font(.system(size: 14, weight: .heavy))
        .foregroundStyle(isHot ? .black : c)
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(Capsule().fill(isHot ? c : Color.panel.opacity(0.88)))
        .overlay(Capsule().stroke(c.opacity(0.45), lineWidth: 2))
        .shadow(color: isHot ? c.opacity(0.7) : .clear, radius: 15)
        .scaleEffect(isHot ? 1.18 : 1)
        .animation(.spring(response: 0.25, dampingFraction: 0.65), value: isHot)
    }

    // MARK: - ドラッグ

    private var drag: some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .named("stage"))
            .onChanged { v in
                if !dragging {
                    dragging = true
                    // カードの下の方を掴んだら、逆向きに傾ける
                    grabSign = v.startLocation.y > stage.height * 0.58 ? -1 : 1
                    withAnimation(.spring(response: 0.2, dampingFraction: 0.7)) { lift = 1.03 }
                }
                let t = v.translation
                offset = t
                let (dir, p) = classify(t)
                let newHot = p >= 1 ? dir : nil
                if newHot != hot { hot = newHot }
            }
            .onEnded { v in
                dragging = false
                // 動かさずに離したら（タップ）、もう一度読み上げる
                if hypot(v.translation.width, v.translation.height) < 6 { speaker.replay() }
                release(velocity: v.velocity)
            }
    }

    private func rotation(_ o: CGSize) -> Double {
        guard stage.width > 0 else { return 0 }
        return Double(o.width / stage.width) * 18 * Double(grabSign)
    }

    /// どの方向に、しきい値の何割まで引っ張ったか
    private func classify(_ o: CGSize) -> (Target?, CGFloat) {
        let ax = abs(o.width), ay = abs(o.height)
        guard ax > 4 || ay > 4, stage.width > 0 else { return (nil, 0) }
        if ax > ay {
            return (.dest(o.width > 0 ? .right : .left), min(1.4, ax / (stage.width * 0.26)))
        }
        return (o.height < 0 ? .dest(.up) : downTarget(store.session), min(1.4, ay / (stage.height * 0.18)))
    }

    private func release(velocity v: CGSize) {
        let (dir, p) = classify(offset)
        var target: Target? = p >= 1 ? dir : nil
        if target == nil, hypot(v.width, v.height) > 550 {
            // はじいた速さでも決める
            let vdir: Target = abs(v.width) > abs(v.height) ? .dest(v.width > 0 ? .right : .left) : (v.height < 0 ? .dest(.up) : downTarget(store.session))
            let along: CGFloat = switch vdir {
            case .dest(.right): offset.width
            case .dest(.left): -offset.width
            case .dest(.up): -offset.height
            case .back, .down: offset.height
            }
            if along > 20 { target = vdir }
        }
        if let target {
            fly(target, velocity: v)
        } else {
            hot = nil
            withAnimation(.interpolatingSpring(stiffness: 380, damping: 22)) {
                offset = .zero
                lift = 1
            }
        }
    }

    private func offscreen(_ t: Target, from o: CGSize, velocity v: CGSize) -> CGSize {
        switch t {
        case .dest(.left), .dest(.right):
            let sx: CGFloat = t == .dest(.right) ? 1 : -1
            return CGSize(width: sx * (stage.width / 2 + cardSize.width + 40),
                          height: o.height + max(-220, min(220, v.height * 0.22)))
        case .dest(.up):
            return CGSize(width: o.width + max(-160, min(160, v.width * 0.22)),
                          height: -(stage.height / 2 + cardSize.height + 60))
        case .back, .down:
            return CGSize(width: o.width + max(-160, min(160, v.width * 0.22)),
                          height: stage.height / 2 + cardSize.height + 60)
        }
    }

    private func fly(_ target: Target, velocity v: CGSize) {
        guard let s = store.session, let id = s.remaining.first else { return }
        let end = offscreen(target, from: offset, velocity: v)
        let dist = hypot(end.width - offset.width, end.height - offset.height)
        let speed = max(hypot(v.width, v.height), 1600)
        let duration = min(0.42, max(0.22, dist / speed))
        let endRotation: Double = switch target {
        case .dest(.left): -28
        case .dest(.right): 28
        default: rotation(offset)
        }
        let card = FlyingCard(assetID: id, offset: offset, rotation: rotation(offset), scale: lift, opacity: 1)

        var t = Transaction()
        t.disablesAnimations = true
        withTransaction(t) {
            flying.append(card)
            offset = .zero
            lift = 1
            hot = nil
        }
        withAnimation(.spring(response: 0.38, dampingFraction: 0.8)) {
            switch target {
            case .dest(let d): store.commit(d)
            case .back: store.sendBack()
            case .down: store.commitDown()
            }
        }
        DispatchQueue.main.async {
            withAnimation(.timingCurve(0.25, 0.6, 0.35, 1, duration: duration)) {
                if let i = flying.firstIndex(where: { $0.id == card.id }) {
                    flying[i].offset = end
                    flying[i].rotation = endRotation
                    flying[i].scale = 0.96
                    flying[i].opacity = 0.4
                }
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + duration + 0.05) {
            flying.removeAll { $0.id == card.id }
        }

        Haptics.commit()
        if case .dest(let d) = target {
            withAnimation(.spring(response: 0.2, dampingFraction: 0.5)) { bumped = d }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) {
                withAnimation(.spring(response: 0.3, dampingFraction: 0.6)) { bumped = nil }
            }
        }
        if store.session?.isFinished == true {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                confettiStart = Date()
                Haptics.success()
            }
        }
    }

    /// 1 枚戻す。カードは飛んでいった方向から戻ってくる。
    private func undo() {
        var t = Transaction()
        t.disablesAnimations = true
        var back: Target?
        withTransaction(t) {
            back = store.undo()
            if let back { offset = offscreen(back, from: .zero, velocity: .zero) }
        }
        guard back != nil else { return }
        Haptics.tick()
        DispatchQueue.main.async {
            withAnimation(.spring(response: 0.45, dampingFraction: 0.75)) { offset = .zero }
        }
    }

    private func start(albumID: String) {
        // 固定アルバムを仕分け元にするときは、下の行き先を先に選ぶ
        if store.needsDownChoice(albumID), let a = store.source(albumID) {
            choosingDown = a
            return
        }
        start(albumID: albumID, downID: nil)
    }

    private func start(albumID: String, downID: String?) {
        withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) {
            store.startSession(albumID: albumID, downID: downID)
        }
        offset = .zero
    }

    private func prefetch(_ ids: [String]) {
        guard stage.width > 0, !ids.isEmpty else { return }
        store.prefetch(ids, size: CGSize(width: cardSize.width * displayScale, height: cardSize.height * displayScale))
    }
}

/// 全部仕分けたあとの画面
private struct DoneView<B: SortBackend>: View {
    @ObservedObject var store: B
    let session: SessionState
    let next: (String) -> Void
    let close: () -> Void

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                Text(session.total == 0 ? (store.unit == "語" ? "カードがありません" : "写真がありません") : "ぜんぶ仕分けた 🎉")
                    .font(.system(size: 28, weight: .heavy))
                    .padding(.top, 24)
                Text("「\(session.sourceTitle)」の \(session.total) \(store.unit)")
                    .font(.subheadline)
                    .foregroundStyle(Color.sub)

                if session.total > 0 {
                    HStack(spacing: 10) {
                        ForEach(Dir.allCases) { d in
                            VStack(spacing: 4) {
                                Text("\(session.count(d))").font(.system(size: 28, weight: .bold).monospacedDigit())
                                Text(store.title(for: d))
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(Color.sub)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.7)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                            .background(RoundedRectangle(cornerRadius: 18).fill(Color.panel))
                            .overlay(alignment: .top) {
                                UnevenRoundedRectangle(topLeadingRadius: 18, topTrailingRadius: 18)
                                    .fill(store.color(for: d)).frame(height: 4)
                            }
                        }
                    }
                }

                VStack(alignment: .leading, spacing: 10) {
                    Text("次に仕分ける\(store.sourceNoun)")
                        .font(.headline)
                    ForEach(Dir.allCases) { d in
                        if let a = store.source(for: d) {
                            Button { next(a.id) } label: {
                                AlbumRow(title: a.title, count: a.count, color: store.color(for: d), badge: d.arrow, unit: store.unit)
                                    .padding(12)
                                    .background(RoundedRectangle(cornerRadius: 16).fill(Color.panel))
                            }
                            .buttonStyle(PressStyle())
                            .disabled(a.count == 0)
                            .opacity(a.count == 0 ? 0.4 : 1)
                        }
                    }
                }
                .padding(.top, 8)

                Button("\(store.sourceNoun)の一覧に戻る", action: close)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.sub)
                    .padding(.top, 6)
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 24)
        }
    }
}
