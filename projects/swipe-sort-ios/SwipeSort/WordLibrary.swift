import SwiftUI

/// 単語カードを入れる箱。カードは必ずどれか 1 つの箱に入っている。
struct WordBox: Codable, Identifiable, Equatable {
    var id: String
    var title: String
    /// カードの id
    var cards: [String]
}

/// 単語カードのめくる順
enum WordOrder: String, CaseIterable, Identifiable, Codable {
    case number, shuffle

    var id: String { rawValue }

    var label: String {
        switch self {
        case .number: "番号順"
        case .shuffle: "シャッフル"
        }
    }
}

/// 単語帳。箱とカード、左・上・右の割り当て、仕分けの途中経過を Application Support の JSON に保存する。
/// 写真アプリは使わない。
@MainActor
final class WordLibrary: ObservableObject {
    private struct Saved: Codable {
        var boxes: [WordBox]
        var cards: [String: WordCard]
        /// Dir.rawValue → 箱の id
        var slots: [String: String]
        var session: SessionState?
        var order: WordOrder
    }

    @Published private(set) var boxes: [WordBox] = []
    @Published private(set) var cards: [String: WordCard] = [:]
    @Published private(set) var slots: [String: String] = [:]
    @Published private(set) var session: SessionState?
    @Published var order: WordOrder = .number { didSet { save() } }
    @Published var message: String?

    private let url: URL = {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("wordlibrary.v1.json")
    }()

    init() {
        if let data = try? Data(contentsOf: url), let s = try? JSONDecoder().decode(Saved.self, from: data) {
            boxes = s.boxes
            cards = s.cards
            slots = s.slots
            session = s.session
            order = s.order
        }
        // 左・上・右の箱がなければ作る
        for d in Dir.allCases where box(slots[d.rawValue]) == nil {
            let b = WordBox(id: UUID().uuidString, title: d.defaultName, cards: [])
            boxes.append(b)
            slots[d.rawValue] = b.id
        }
        save()
    }

    private func save() {
        let s = Saved(boxes: boxes, cards: cards, slots: slots, session: session, order: order)
        let url = url
        guard let data = try? JSONEncoder().encode(s) else { return }
        Task.detached { try? data.write(to: url, options: .atomic) }
    }

    // MARK: - 箱

    func box(_ id: String?) -> WordBox? { id.flatMap { id in boxes.first { $0.id == id } } }

    private func index(_ id: String) -> Int? { boxes.firstIndex { $0.id == id } }

    func info(_ b: WordBox) -> AlbumInfo {
        AlbumInfo(id: b.id, title: b.title, count: b.cards.count, canAdd: true, canRemove: true, isSmart: false)
    }

    /// その箱が割り当てられている方向
    func dir(ofBox id: String) -> Dir? { Dir.allCases.first { slots[$0.rawValue] == id } }

    var otherBoxes: [WordBox] { boxes.filter { dir(ofBox: $0.id) == nil } }

    @discardableResult
    func createBox(_ raw: String) -> String? {
        let title = raw.trimmingCharacters(in: .whitespaces)
        guard !title.isEmpty else { return nil }
        let b = WordBox(id: UUID().uuidString, title: title, cards: [])
        boxes.append(b)
        save()
        return b.id
    }

    func rename(_ id: String, to raw: String) {
        let title = raw.trimmingCharacters(in: .whitespaces)
        guard !title.isEmpty, let i = index(id) else { return }
        boxes[i].title = title
        if session?.sourceID == id { session?.sourceTitle = title }
        if session?.downID == id { session?.downTitle = title }
        save()
    }

    /// 箱と中のカードを消す。方向に割り当てた箱は消せない（先にほかの箱を割り当てる）
    func delete(_ id: String) {
        guard dir(ofBox: id) == nil, let i = index(id) else { return }
        let removed = Set(boxes[i].cards)
        boxes.remove(at: i)
        for c in removed { cards[c] = nil }
        if var s = session {
            if s.sourceID == id {
                session = nil
            } else {
                if s.downID == id { s.downID = nil; s.downTitle = nil }
                s.remaining.removeAll { removed.contains($0) }
                s.history.removeAll { removed.contains($0.assetID) || $0.destID == id }
                session = s
            }
        }
        save()
    }

    /// ほかの箱の並び（方向に割り当てていない箱）を入れ替える
    func moveOther(from: IndexSet, to: Int) {
        var others = otherBoxes
        others.move(fromOffsets: from, toOffset: to)
        boxes = boxes.filter { dir(ofBox: $0.id) != nil } + others
        save()
    }

    /// 箱を方向に割り当てる。その箱がほかの方向に割り当て済みなら、入れ替える
    func assign(_ d: Dir, boxID: String) {
        let old = slots[d.rawValue]
        if let other = dir(ofBox: boxID), let old { slots[other.rawValue] = old }
        slots[d.rawValue] = boxID
        save()
    }

    /// 箱の中のカードを全部、別の箱へ移す
    func moveAll(from id: String, to dest: String) {
        guard id != dest, let i = index(id), let j = index(dest) else { return }
        boxes[j].cards += boxes[i].cards
        boxes[i].cards = []
        if session?.sourceID == id || session?.sourceID == dest { session = nil }
        save()
    }

    // MARK: - CSV

    func readCSV(_ url: URL) async -> [WordCard] {
        guard let data = try? await Store.readFile(url) else {
            message = "CSV を読めませんでした"
            return []
        }
        let cards = WordCSV.parse(data)
        if cards.isEmpty { message = "CSV に単語がありませんでした（番号,英単語,意味 の形）" }
        return cards
    }

    /// CSV のカードで新しい箱を作る
    func importCards(_ new: [WordCard], title raw: String) {
        guard let id = createBox(raw), let i = index(id) else { return }
        for c in new {
            let cid = UUID().uuidString
            cards[cid] = c
            boxes[i].cards.append(cid)
        }
        save()
        message = "「\(boxes[i].title)」に \(new.count) 語入れました"
    }

    // MARK: - 仕分け

    func startSession(albumID: String, downID: String?) {
        guard let b = box(albumID) else { return }
        var ids = b.cards
        switch order {
        case .number:
            ids.sort { (cards[$0]?.number ?? "").localizedStandardCompare(cards[$1]?.number ?? "") == .orderedAscending }
        case .shuffle:
            ids.shuffle()
        }
        var s = SessionState(sourceID: b.id, sourceTitle: b.title, remaining: ids, total: ids.count)
        if let downID, let d = box(downID) {
            s.downID = d.id
            s.downTitle = d.title
        }
        session = s
        save()
    }

    func endSession() { session = nil; save() }

    private func move(_ cardID: String, from: String, to: String) {
        if let i = index(from) { boxes[i].cards.removeAll { $0 == cardID } }
        if let j = index(to), !boxes[j].cards.contains(cardID) { boxes[j].cards.append(cardID) }
    }

    private func record(_ s: inout SessionState, _ m: Move) {
        s.history.append(m)
        if s.history.count > 300 { s.history.removeFirst(s.history.count - 300) }
    }

    func commit(_ d: Dir) {
        guard var s = session, !s.remaining.isEmpty, let dest = slots[d.rawValue], box(dest) != nil else { return }
        let id = s.remaining.removeFirst()
        let moved = dest != s.sourceID
        if moved { move(id, from: s.sourceID, to: dest) }
        record(&s, Move(assetID: id, dir: d, destID: dest, addedToDest: moved, removedFromSource: moved))
        s.counts[d.rawValue] = s.count(d) + 1
        session = s
        save()
    }

    func commitDown() {
        guard var s = session, let down = s.downID, box(down) != nil else { return sendBack() }
        guard !s.remaining.isEmpty else { return }
        let id = s.remaining.removeFirst()
        move(id, from: s.sourceID, to: down)
        record(&s, Move(assetID: id, dir: nil, destID: down, addedToDest: true, removedFromSource: true, toDown: true))
        s.counts[SessionState.downKey] = s.downCount + 1
        session = s
        save()
    }

    func sendBack() {
        guard var s = session, !s.remaining.isEmpty else { return }
        let id = s.remaining.removeFirst()
        s.remaining.append(id)
        record(&s, Move(assetID: id, dir: nil, destID: s.sourceID, addedToDest: false, removedFromSource: false))
        session = s
        save()
    }

    var canUndo: Bool { !(session?.history.isEmpty ?? true) }

    @discardableResult
    func undo() -> Target? {
        guard var s = session, let m = s.history.popLast() else { return nil }
        if m.target == .back, let i = s.remaining.lastIndex(of: m.assetID) { s.remaining.remove(at: i) }
        s.remaining.insert(m.assetID, at: 0)
        if let d = m.dir { s.counts[d.rawValue] = max(0, s.count(d) - 1) }
        if m.target == .down { s.counts[SessionState.downKey] = max(0, s.downCount - 1) }
        if m.addedToDest { move(m.assetID, from: m.destID, to: s.sourceID) }
        session = s
        save()
        return m.target
    }
}

// MARK: - 仕分け画面とつなぐ

extension WordLibrary: SortBackend {
    var unit: String { "語" }
    var sourceNoun: String { "箱" }

    func title(for d: Dir) -> String { box(slots[d.rawValue])?.title ?? d.defaultName }
    func color(for d: Dir) -> Color { Color(hex: d.defaultColor) }
    func downTitle(_ s: SessionState) -> String { s.downTitle ?? Target.backTitle }
    func needsDownChoice(_ sourceID: String) -> Bool { dir(ofBox: sourceID) != nil }
    func source(_ id: String) -> AlbumInfo? { box(id).map(info) }
    func source(for d: Dir) -> AlbumInfo? { box(slots[d.rawValue]).map(info) }

    func downCandidates(for sourceID: String) -> [AlbumInfo] {
        otherBoxes.filter { $0.id != sourceID }.map(info)
    }

    func wordCard(for id: String) -> WordCard? { cards[id] }
    func prefetch(_ ids: [String], size: CGSize) {}

    func cardView(_ id: String, size: CGSize) -> AnyView {
        AnyView(WordCardView(card: cards[id], size: size))
    }
}

/// 単語カード。暗い赤の背景、真ん中の明るい帯に英単語、帯の右上に番号
struct WordCardView: View {
    let card: WordCard?
    let size: CGSize

    var body: some View {
        ZStack {
            Color(red: 0.64, green: 0.14, blue: 0.10)
            Color(red: 0.83, green: 0.42, blue: 0.38)
                .frame(height: size.height * 0.32)
                .overlay {
                    Text(card?.word ?? "")
                        .font(.system(size: size.width * 0.176, weight: .heavy))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .minimumScaleFactor(0.2)
                        .padding(.horizontal, size.width * 0.07)
                }
                .overlay(alignment: .topTrailing) {
                    Text(card?.number ?? "")
                        .font(.system(size: size.width * 0.059, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(.top, size.height * 0.019)
                        .padding(.trailing, size.width * 0.052)
                }
        }
        .frame(width: size.width, height: size.height)
        .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 28, style: .continuous).stroke(.white.opacity(0.06), lineWidth: 1))
        .shadow(color: .black.opacity(0.55), radius: 25, y: 18)
    }
}
