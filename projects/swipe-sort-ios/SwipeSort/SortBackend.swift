import SwiftUI

/// 仕分け画面が使う中身。写真（Store）と単語帳（WordLibrary）の 2 つがある。
@MainActor
protocol SortBackend: ObservableObject {
    var session: SessionState? { get }
    var canUndo: Bool { get }
    /// 数える単位（枚 / 語）
    var unit: String { get }
    /// 仕分け元の呼び方（アルバム / 箱）
    var sourceNoun: String { get }

    func title(for d: Dir) -> String
    func color(for d: Dir) -> Color
    func downTitle(_ s: SessionState) -> String
    func commit(_ d: Dir)
    func sendBack()
    func commitDown()
    @discardableResult func undo() -> Target?

    /// 仕分け元が方向のアルバム（箱）なら、下の行き先を先に選ぶ
    func needsDownChoice(_ sourceID: String) -> Bool
    func source(_ id: String) -> AlbumInfo?
    func source(for d: Dir) -> AlbumInfo?
    func downCandidates(for sourceID: String) -> [AlbumInfo]
    func startSession(albumID: String, downID: String?)

    func wordCard(for id: String) -> WordCard?
    func prefetch(_ ids: [String], size: CGSize)
    func cardView(_ id: String, size: CGSize) -> AnyView
}

extension Store: SortBackend {
    var unit: String { "枚" }
    var sourceNoun: String { "アルバム" }

    func needsDownChoice(_ sourceID: String) -> Bool { isFixed(sourceID) }
    func source(_ id: String) -> AlbumInfo? { albums.first { $0.id == id } }
    func source(for d: Dir) -> AlbumInfo? { album(for: d) }
    func wordCard(for id: String) -> WordCard? { wordCards.card(for: id) }

    func cardView(_ id: String, size: CGSize) -> AnyView {
        AnyView(CardView(assetID: id, size: size).environmentObject(self))
    }
}
