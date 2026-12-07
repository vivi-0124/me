import Photos
import SwiftUI

/// 写真 1 枚のカード。ぼかした同じ写真を背景に敷き、本体は全体が見えるように置く。
struct CardView: View {
    let assetID: String
    let size: CGSize
    @EnvironmentObject private var store: Store
    @Environment(\.displayScale) private var scale
    @StateObject private var loader = AssetImageLoader()

    var body: some View {
        ZStack {
            Color(white: 0.07)
            if let img = loader.image {
                Image(uiImage: img)
                    .resizable()
                    .scaledToFill()
                    .frame(width: size.width + 80, height: size.height + 80)
                    .blur(radius: 30)
                    .brightness(-0.3)
                    .saturation(1.3)
                Image(uiImage: img)
                    .resizable()
                    .scaledToFit()
                    .frame(width: size.width, height: size.height)
            } else {
                ProgressView()
            }
        }
        .frame(width: size.width, height: size.height)
        .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 28, style: .continuous).stroke(.white.opacity(0.06), lineWidth: 1))
        .shadow(color: .black.opacity(0.55), radius: 25, y: 18)
        .task(id: assetID) {
            loader.load(assetID, size: CGSize(width: size.width * scale, height: size.height * scale), store: store)
        }
        .onDisappear { loader.cancel(store: store) }
    }
}

@MainActor
final class AssetImageLoader: ObservableObject {
    @Published var image: UIImage?
    private var requestID: PHImageRequestID?

    func load(_ id: String, size: CGSize, store: Store) {
        let key = id as NSString
        if let cached = store.imageCache.object(forKey: key) {
            image = cached
            return
        }
        guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject else { return }
        let o = PHImageRequestOptions()
        o.deliveryMode = .opportunistic
        o.isNetworkAccessAllowed = true
        o.resizeMode = .fast
        requestID = store.imageManager.requestImage(for: asset, targetSize: size, contentMode: .aspectFit, options: o) { [weak self] img, info in
            guard let img else { return }
            let degraded = (info?[PHImageResultIsDegradedKey] as? Bool) ?? false
            Task { @MainActor in
                self?.image = img
                if !degraded { store.imageCache.setObject(img, forKey: key) }
            }
        }
    }

    func cancel(store: Store) {
        if let requestID { store.imageManager.cancelImageRequest(requestID) }
        requestID = nil
    }
}

/// 全部終わったときの紙吹雪
struct ConfettiView: View {
    let start: Date
    let colors: [Color]

    private struct Piece {
        let vx, vy, w, h, r, vr: Double
        let color: Int
    }

    @State private var pieces: [Piece] = (0..<120).map { _ in
        Piece(
            vx: .random(in: -8...8), vy: .random(in: -19 ... -5),
            w: .random(in: 6...12), h: .random(in: 8...16),
            r: .random(in: 0 ... .pi), vr: .random(in: -0.25...0.25),
            color: .random(in: 0..<1000)
        )
    }

    var body: some View {
        TimelineView(.animation) { tl in
            Canvas { ctx, size in
                let f = tl.date.timeIntervalSince(start) * 60 // 1/60 秒単位
                for p in pieces {
                    let x = size.width / 2 + p.vx * f * 0.99
                    let y = size.height * 0.45 + p.vy * f + 0.5 * 0.4 * f * f
                    guard y < size.height + 40 else { continue }
                    var c = ctx
                    c.translateBy(x: x, y: y)
                    c.rotate(by: .radians(p.r + p.vr * f))
                    c.fill(Path(CGRect(x: -p.w / 2, y: -p.h / 2, width: p.w, height: p.h)),
                           with: .color(colors.isEmpty ? .white : colors[p.color % colors.count]))
                }
            }
        }
    }
}
