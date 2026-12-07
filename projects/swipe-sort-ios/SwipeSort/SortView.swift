import SwiftUI

/// カードをスワイプして仕分ける画面
struct SortView: View {
    @EnvironmentObject private var store: Store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.displayScale) private var displayScale

    // いちばん上のカードの状態
    @State private var offset: CGSize = .zero
    @State private var lift: CGFloat = 1
    @State private var grabSign: CGFloat = 1
    @State private var dragging = false

    @State private var flying: [FlyingCard] = []
    @State private var hot: Dir?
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
                            DoneView(session: s) { start(albumID: $0) } close: { dismiss() }
                                .transition(.scale(scale: 0.85).combined(with: .opacity))
                        } else {
                            cards(s)
                            edges(s)
                        }
                    }
                    ForEach(flying) { f in
                        CardView(assetID: f.assetID, size: cardSize)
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
        .onAppear { Haptics.prepare() }
        .onChange(of: store.session?.remaining.prefix(6).map { $0 } ?? []) { _, ids in prefetch(ids) }
        .onChange(of: stage) { _, _ in prefetch(store.session?.remaining.prefix(6).map { $0 } ?? []) }
        .toast()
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
                    Text("残り \(s.remaining.count) / \(s.total) 枚")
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
            CardView(assetID: id, size: cardSize)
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
            let c = store.color(for: dir)
            ZStack {
                RadialGradient(colors: [c.opacity(0.6 * min(1, p)), .clear], center: dir.unitPoint,
                               startRadius: 0, endRadius: cardSize.width * 1.3)
                Text(store.title(for: dir))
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
            edge(.up, s).frame(maxHeight: .infinity, alignment: .top).padding(.top, 2)
            edge(.left, s)
                .fixedSize()
                .rotationEffect(.degrees(-90))
                .frame(width: 40)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, 4)
            edge(.right, s)
                .fixedSize()
                .rotationEffect(.degrees(90))
                .frame(width: 40)
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(.trailing, 4)
        }
        .allowsHitTesting(false)
        .zIndex(50)
    }

    private func edge(_ d: Dir, _ s: SessionState) -> some View {
        let isHot = hot == d
        let c = store.color(for: d)
        return HStack(spacing: 6) {
            Text(store.title(for: d)).lineLimit(1)
            Text("\(s.count(d))")
                .monospacedDigit()
                .opacity(0.8)
                .contentTransition(.numericText())
                .scaleEffect(bumped == d ? 1.8 : 1)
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
                var t = v.translation
                if t.height > 0 { t.height = rubber(t.height) } // 下は使わないので、ゴムのように抵抗させる
                offset = t
                let (dir, p) = classify(t)
                let newHot = p >= 1 ? dir : nil
                if newHot != hot { hot = newHot }
            }
            .onEnded { v in
                dragging = false
                release(velocity: v.velocity)
            }
    }

    private func rotation(_ o: CGSize) -> Double {
        guard stage.width > 0 else { return 0 }
        return Double(o.width / stage.width) * 18 * Double(grabSign)
    }

    private func rubber(_ d: CGFloat, limit: CGFloat = 90) -> CGFloat {
        limit * (1 - 1 / (abs(d) / limit + 1)) * (d < 0 ? -1 : 1)
    }

    /// どの方向に、しきい値の何割まで引っ張ったか
    private func classify(_ o: CGSize) -> (Dir?, CGFloat) {
        let ax = abs(o.width), ay = abs(o.height)
        guard ax > 4 || ay > 4, stage.width > 0 else { return (nil, 0) }
        if ax > ay {
            return (o.width > 0 ? .right : .left, min(1.4, ax / (stage.width * 0.26)))
        }
        if o.height < 0 { return (.up, min(1.4, ay / (stage.height * 0.18))) }
        return (nil, 0)
    }

    private func release(velocity v: CGSize) {
        let (dir, p) = classify(offset)
        var target: Dir? = p >= 1 ? dir : nil
        if target == nil, hypot(v.width, v.height) > 550 {
            // はじいた速さでも決める
            let vdir: Dir? = abs(v.width) > abs(v.height) ? (v.width > 0 ? .right : .left) : (v.height < 0 ? .up : nil)
            if let vdir {
                let along: CGFloat = switch vdir {
                case .right: offset.width
                case .left: -offset.width
                case .up: -offset.height
                }
                if along > 20 { target = vdir }
            }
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

    private func offscreen(_ dir: Dir, from o: CGSize, velocity v: CGSize) -> CGSize {
        switch dir {
        case .left, .right:
            let sx: CGFloat = dir == .right ? 1 : -1
            return CGSize(width: sx * (stage.width / 2 + cardSize.width + 40),
                          height: o.height + max(-220, min(220, v.height * 0.22)))
        case .up:
            return CGSize(width: o.width + max(-160, min(160, v.width * 0.22)),
                          height: -(stage.height / 2 + cardSize.height + 60))
        }
    }

    private func fly(_ dir: Dir, velocity v: CGSize) {
        guard let s = store.session, let id = s.remaining.first else { return }
        let end = offscreen(dir, from: offset, velocity: v)
        let dist = hypot(end.width - offset.width, end.height - offset.height)
        let speed = max(hypot(v.width, v.height), 1600)
        let duration = min(0.42, max(0.22, dist / speed))
        let endRotation = dir == .up ? rotation(offset) : (dir == .right ? 28 : -28)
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
            store.commit(dir)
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
        withAnimation(.spring(response: 0.2, dampingFraction: 0.5)) { bumped = dir }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) {
            withAnimation(.spring(response: 0.3, dampingFraction: 0.6)) { bumped = nil }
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
        var back: Dir?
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
        withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) {
            store.startSession(albumID: albumID)
        }
        offset = .zero
    }

    private func prefetch(_ ids: [String]) {
        guard stage.width > 0, !ids.isEmpty else { return }
        store.prefetch(ids, size: CGSize(width: cardSize.width * displayScale, height: cardSize.height * displayScale))
    }
}

/// 全部仕分けたあとの画面
private struct DoneView: View {
    let session: SessionState
    let next: (String) -> Void
    let close: () -> Void
    @EnvironmentObject private var store: Store

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                Text(session.total == 0 ? "写真がありません" : "ぜんぶ仕分けた 🎉")
                    .font(.system(size: 28, weight: .heavy))
                    .padding(.top, 24)
                Text("「\(session.sourceTitle)」の \(session.total) 枚")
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
                    Text("次に仕分けるアルバム")
                        .font(.headline)
                    ForEach(Dir.allCases) { d in
                        if let a = store.album(for: d) {
                            Button { next(a.id) } label: {
                                AlbumRow(title: a.title, count: a.count, color: store.color(for: d), badge: d.arrow)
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

                Button("アルバム一覧に戻る", action: close)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.sub)
                    .padding(.top, 6)
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 24)
        }
    }
}
