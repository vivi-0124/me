import Photos
import SwiftUI

/// performChanges のブロックから値を持ち出すための入れ物
private final class Box<T>: @unchecked Sendable {
    var value: T
    init(_ value: T) { self.value = value }
}

/// 写真アプリのアルバムと、仕分けの状態をまとめて持つ。
@MainActor
final class Store: NSObject, ObservableObject {
    private enum Keys {
        static let slots = "slots.v1"
        static let session = "session.v1"
        static let shuffle = "shuffle.v1"
        static let order = "order.v1"
        static let hidden = "hiddenAlbums.v1"
    }

    @Published private(set) var auth: PHAuthorizationStatus = PHPhotoLibrary.authorizationStatus(for: .readWrite)
    @Published private(set) var ready = false
    @Published private(set) var albums: [AlbumInfo] = []
    @Published var slots: [Dir: Slot] { didSet { save(slots, Keys.slots) } }
    @Published private(set) var session: SessionState? { didSet { save(session, Keys.session) } }
    @Published var order: SortOrder { didSet { UserDefaults.standard.set(order.rawValue, forKey: Keys.order) } }
    @Published var message: String?
    /// ファイルから取り込み中の進み具合（済んだ枚数, 全部の枚数）
    @Published private(set) var importing: (done: Int, total: Int)?
    /// ホームの「ほかのアルバム」に出さないアルバム
    @Published private(set) var hiddenIDs: Set<String> { didSet { UserDefaults.standard.set(Array(hiddenIDs), forKey: Keys.hidden) } }

    let imageManager = PHCachingImageManager()
    let imageCache = NSCache<NSString, UIImage>()
    /// 写真と単語カード（英単語・意味）の紐付け。読み上げに使う
    let wordCards = WordCardStore()

    /// 仕分け先アルバムにすでに入っている写真。戻すときに、元から入っていた写真まで外さないために使う。
    private var destMembers: [String: Set<String>] = [:]
    /// 写真アプリへの変更を 1 つずつ順に流す
    private var chain: Task<Void, Never>?
    private var reloadTask: Task<Void, Never>?
    private var observing = false
    /// setup が同時に走ってアルバムが二重に作られないようにする
    private var settingUp = false

    override init() {
        let d = UserDefaults.standard
        var s = (d.data(forKey: Keys.slots)).flatMap { try? JSONDecoder().decode([Dir: Slot].self, from: $0) } ?? [:]
        for dir in Dir.allCases where s[dir] == nil {
            s[dir] = Slot(albumID: nil, title: nil, colorHex: dir.defaultColor)
        }
        slots = s
        session = (d.data(forKey: Keys.session)).flatMap { try? JSONDecoder().decode(SessionState.self, from: $0) }
        // 前のバージョンのシャッフルのオンオフを引き継ぐ
        order = d.string(forKey: Keys.order).flatMap(SortOrder.init) ?? (d.bool(forKey: Keys.shuffle) ? .shuffle : .date)
        hiddenIDs = Set(d.stringArray(forKey: Keys.hidden) ?? [])
        super.init()
        imageCache.countLimit = 40
    }

    private func save<T: Encodable>(_ value: T?, _ key: String) {
        if let value, let data = try? JSONEncoder().encode(value) {
            UserDefaults.standard.set(data, forKey: key)
        } else {
            UserDefaults.standard.removeObject(forKey: key)
        }
    }

    // MARK: - 権限と初期化

    func requestAccess() async {
        auth = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        await setup()
    }

    func setup() async {
        auth = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        guard auth == .authorized, !settingUp else { return }
        settingUp = true
        defer { settingUp = false }
        if !observing {
            PHPhotoLibrary.shared().register(self)
            observing = true
        }
        await ensureFixedAlbums()
        reloadAlbums()
        pruneSession()
        loadDestMembers()
        ready = true
    }

    /// 左・上・右のアルバムを用意する。初回は作り、写真アプリで消されていたら作り直す。
    private func ensureFixedAlbums() async {
        for dir in Dir.allCases {
            guard var slot = slots[dir] else { continue }
            if let id = slot.albumID, collection(id) != nil { continue }
            let title = slot.title ?? dir.defaultName
            if slot.albumID == nil, let existing = findRegularAlbum(titled: title) {
                slot.albumID = existing.localIdentifier
            } else {
                do {
                    slot.albumID = try await createAlbum(title: title)
                } catch {
                    message = "アルバム「\(title)」を作れませんでした"
                    continue
                }
            }
            slot.title = title
            slots[dir] = slot
        }
    }

    // MARK: - アルバム

    func collection(_ id: String) -> PHAssetCollection? {
        PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: [id], options: nil).firstObject
    }

    private func findRegularAlbum(titled title: String) -> PHAssetCollection? {
        let o = PHFetchOptions()
        o.predicate = NSPredicate(format: "title == %@", title)
        return PHAssetCollection.fetchAssetCollections(with: .album, subtype: .albumRegular, options: o).firstObject
    }

    private func createAlbum(title: String) async throws -> String {
        let box = Box<String?>(nil)
        try await PHPhotoLibrary.shared().performChanges {
            let req = PHAssetCollectionChangeRequest.creationRequestForAssetCollection(withTitle: title)
            box.value = req.placeholderForCreatedAssetCollection.localIdentifier
        }
        guard let id = box.value else { throw CocoaError(.featureUnsupported) }
        return id
    }

    static var imageOnly: PHFetchOptions {
        let o = PHFetchOptions()
        o.predicate = NSPredicate(format: "mediaType == %d", PHAssetMediaType.image.rawValue)
        return o
    }

    func reloadAlbums() {
        var list: [AlbumInfo] = []
        func add(_ c: PHAssetCollection, smart: Bool) {
            list.append(AlbumInfo(
                id: c.localIdentifier,
                title: c.localizedTitle ?? "名称未設定",
                count: PHAsset.fetchAssets(in: c, options: Store.imageOnly).count,
                canAdd: c.canPerform(.addContent),
                canRemove: c.canPerform(.removeContent),
                isSmart: smart
            ))
        }
        for sub in [PHAssetCollectionSubtype.smartAlbumUserLibrary, .smartAlbumFavorites] {
            PHAssetCollection.fetchAssetCollections(with: .smartAlbum, subtype: sub, options: nil)
                .enumerateObjects { c, _, _ in add(c, smart: true) }
        }
        PHAssetCollection.fetchAssetCollections(with: .album, subtype: .albumRegular, options: nil)
            .enumerateObjects { c, _, _ in add(c, smart: false) }
        albums = list
        // 写真アプリで名前を変えられたら追いかける
        for dir in Dir.allCases {
            if let id = slots[dir]?.albumID, let a = list.first(where: { $0.id == id }), slots[dir]?.title != a.title {
                slots[dir]?.title = a.title
            }
        }
    }

    private func scheduleReload() {
        reloadTask?.cancel()
        reloadTask = Task {
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            reloadAlbums()
        }
    }

    func album(for dir: Dir) -> AlbumInfo? {
        guard let id = slots[dir]?.albumID else { return nil }
        return albums.first { $0.id == id }
    }

    func title(for dir: Dir) -> String {
        album(for: dir)?.title ?? slots[dir]?.title ?? dir.defaultName
    }

    func color(for dir: Dir) -> Color {
        Color(hex: slots[dir]?.colorHex ?? dir.defaultColor)
    }

    func dir(ofAlbum id: String) -> Dir? {
        Dir.allCases.first { slots[$0]?.albumID == id }
    }

    /// 仕分け先に選べるアルバム（写真を入れられる普通のアルバム）
    var assignableAlbums: [AlbumInfo] { albums.filter { !$0.isSmart && $0.canAdd } }

    /// 固定の 3 つ以外で、隠していないアルバム
    var otherAlbums: [AlbumInfo] {
        let fixed = Set(Dir.allCases.compactMap { slots[$0]?.albumID })
        return albums.filter { !fixed.contains($0.id) && !hiddenIDs.contains($0.id) }
    }

    /// 隠したアルバム（写真アプリで消されたものは出さない）
    var hiddenAlbums: [AlbumInfo] {
        let fixed = Set(Dir.allCases.compactMap { slots[$0]?.albumID })
        return albums.filter { !fixed.contains($0.id) && hiddenIDs.contains($0.id) }
    }

    func setHidden(_ id: String, _ hidden: Bool) {
        if hidden { hiddenIDs.insert(id) } else { hiddenIDs.remove(id) }
    }

    func assign(_ dir: Dir, albumID: String) {
        guard let a = albums.first(where: { $0.id == albumID }) else { return }
        // ほかの方向に割り当て済みなら入れ替える
        if let other = self.dir(ofAlbum: albumID), other != dir {
            slots[other]?.albumID = slots[dir]?.albumID
            slots[other]?.title = slots[dir]?.title
        }
        slots[dir]?.albumID = a.id
        slots[dir]?.title = a.title
        loadDestMembers()
    }

    func createAndAssign(_ dir: Dir, title raw: String) async {
        let title = raw.trimmingCharacters(in: .whitespaces)
        guard !title.isEmpty else { return }
        do {
            let id = try await createAlbum(title: title)
            reloadAlbums()
            assign(dir, albumID: id)
        } catch {
            message = "アルバムを作れませんでした"
        }
    }

    func rename(_ dir: Dir, to raw: String) async {
        let title = raw.trimmingCharacters(in: .whitespaces)
        guard !title.isEmpty, let id = slots[dir]?.albumID, let c = collection(id) else { return }
        do {
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetCollectionChangeRequest(for: c)?.title = title
            }
            slots[dir]?.title = title
            reloadAlbums()
        } catch {
            message = "名前を変えられませんでした"
        }
    }

    /// 固定アルバムの写真を、入力した名前の普通のアルバムとして残す。その方向には同じ名前の空のアルバムを作り直す。
    func saveAsNewAlbum(_ dir: Dir, title raw: String) async {
        let title = raw.trimmingCharacters(in: .whitespaces)
        guard !title.isEmpty, let id = slots[dir]?.albumID, let c = collection(id) else { return }
        let keep = self.title(for: dir)
        do {
            let fresh = try await createAlbum(title: keep)
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetCollectionChangeRequest(for: c)?.title = title
            }
            slots[dir]?.albumID = fresh
            slots[dir]?.title = keep
            reloadAlbums()
            loadDestMembers()
            message = "「\(title)」として保存しました"
        } catch {
            message = "アルバムを保存できませんでした"
        }
    }

    /// 方向に割り当てられる既存のアルバム（固定の 3 つと、隠したアルバムは出さない）
    var albumsToAssign: [AlbumInfo] {
        assignableAlbums.filter { !isFixed($0.id) && !hiddenIDs.contains($0.id) }
    }

    // MARK: - ファイルから取り込む

    /// ファイルアプリ（Google ドライブなども）の画像を写真アプリに保存し、アルバムに入れる。
    /// 元のファイル名を写真のデータに残すので、めくる順「名前」で元のファイル名の順になる。
    /// 同じ名前の普通のアルバムがあれば、そこに足す。
    func importFiles(_ urls: [URL], albumTitle raw: String) async {
        let title = raw.trimmingCharacters(in: .whitespaces)
        guard !title.isEmpty, !urls.isEmpty, importing == nil else { return }
        // ファイル名の順に保存する（撮影日順でも元の順に近くなるように）
        let sorted = urls.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        importing = (0, sorted.count)
        defer { importing = nil }
        let albumID: String
        do {
            if let existing = findRegularAlbum(titled: title) {
                albumID = existing.localIdentifier
            } else {
                albumID = try await createAlbum(title: title)
            }
        } catch {
            message = "アルバムを作れませんでした"
            return
        }
        var saved = 0, failed = 0
        for url in sorted {
            do {
                let data = try await Store.readFile(url)
                try await Store.saveToAlbum(data: data, filename: url.lastPathComponent, albumID: albumID)
                saved += 1
            } catch {
                failed += 1
            }
            importing = (saved + failed, sorted.count)
        }
        reloadAlbums()
        message = failed == 0 ? "「\(title)」に \(saved) 枚取り込みました" : "「\(title)」に \(saved) 枚取り込みました（\(failed) 枚は失敗）"
    }

    /// iCloud や Google ドライブのファイルはまだ手元にないことがあるので、ファイルコーディネータで読む（必要ならダウンロードされる）
    nonisolated private static func readFile(_ url: URL) async throws -> Data {
        try await Task.detached {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            var coordError: NSError?
            var result: Result<Data, Error> = .failure(CocoaError(.fileReadUnknown))
            NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &coordError) { u in
                result = Result { try Data(contentsOf: u) }
            }
            if let coordError { throw coordError }
            return try result.get()
        }.value
    }

    /// 保存した写真の localIdentifier を返す
    @discardableResult
    nonisolated private static func saveToAlbum(data: Data, filename: String, albumID: String) async throws -> String? {
        guard let album = PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: [albumID], options: nil).firstObject else {
            throw CocoaError(.fileNoSuchFile)
        }
        let box = Box<String?>(nil)
        try await PHPhotoLibrary.shared().performChanges {
            let req = PHAssetCreationRequest.forAsset()
            let opts = PHAssetResourceCreationOptions()
            opts.originalFilename = filename
            req.addResource(with: .photo, data: data, options: opts)
            if let placeholder = req.placeholderForCreatedAsset {
                PHAssetCollectionChangeRequest(for: album)?.addAssets([placeholder] as NSArray)
                box.value = placeholder.localIdentifier
            }
        }
        return box.value
    }

    // MARK: - CSV から単語カードを作る

    func readCSV(_ url: URL) async -> [WordCard] {
        guard let data = try? await Store.readFile(url) else {
            message = "CSV を読めませんでした"
            return []
        }
        let cards = WordCSV.parse(data)
        if cards.isEmpty { message = "CSV に単語がありませんでした（番号,英単語,意味 の形）" }
        return cards
    }

    /// 1 行ごとにカード画像を作って写真アプリのアルバムに保存し、英単語と意味を紐付ける（読み上げ用）
    func importWordCards(_ cards: [WordCard], albumTitle raw: String) async {
        let title = raw.trimmingCharacters(in: .whitespaces)
        guard !title.isEmpty, !cards.isEmpty, importing == nil else { return }
        importing = (0, cards.count)
        defer { importing = nil }
        let albumID: String
        do {
            if let existing = findRegularAlbum(titled: title) {
                albumID = existing.localIdentifier
            } else {
                albumID = try await createAlbum(title: title)
            }
        } catch {
            message = "アルバムを作れませんでした"
            return
        }
        var linked: [String: WordCard] = [:]
        var failed = 0
        for (i, card) in cards.enumerated() {
            do {
                let jpeg = await Task.detached { CardRenderer.jpeg(for: card) }.value
                guard let jpeg else { throw CocoaError(.fileWriteUnknown) }
                if let id = try await Store.saveToAlbum(data: jpeg, filename: CardRenderer.filename(for: card), albumID: albumID) {
                    linked[id] = card
                }
            } catch {
                failed += 1
            }
            importing = (i + 1, cards.count)
            if linked.count >= 20 { wordCards.add(linked); linked = [:] }
        }
        wordCards.add(linked)
        order = .name
        reloadAlbums()
        let ok = cards.count - failed
        message = failed == 0 ? "「\(title)」に \(ok) 枚のカードを作りました" : "「\(title)」に \(ok) 枚作りました（\(failed) 枚は失敗）"
    }

    func setColor(_ dir: Dir, hex: String) {
        slots[dir]?.colorHex = hex
    }

    private func assetIDs(in c: PHAssetCollection, options: PHFetchOptions? = nil) -> [String] {
        var ids: [String] = []
        PHAsset.fetchAssets(in: c, options: options).enumerateObjects { a, _, _ in ids.append(a.localIdentifier) }
        return ids
    }

    private func loadDestMembers() {
        var m: [String: Set<String>] = [:]
        for dir in Dir.allCases {
            guard let id = slots[dir]?.albumID, let c = collection(id) else { continue }
            m[id] = Set(assetIDs(in: c))
        }
        if let id = session?.downID, m[id] == nil, let c = collection(id) {
            m[id] = Set(assetIDs(in: c))
        }
        destMembers = m
    }

    // MARK: - 仕分け

    func isFixed(_ albumID: String) -> Bool { dir(ofAlbum: albumID) != nil }

    /// 固定アルバムを仕分け元にするとき、下スワイプの行き先に選べるアルバム（隠したアルバムは出さない）
    func downCandidates(for sourceID: String) -> [AlbumInfo] {
        albums.filter { !$0.isSmart && $0.canAdd && $0.id != sourceID && !isFixed($0.id) && !hiddenIDs.contains($0.id) }
    }

    /// 下スワイプの行き先の名前。写真アプリで名前を変えられても追いかける
    func downTitle(_ s: SessionState) -> String {
        s.downID.flatMap { id in albums.first { $0.id == id }?.title } ?? s.downTitle ?? "選んだアルバム"
    }

    func startSession(albumID: String, downID: String? = nil) {
        guard let c = collection(albumID) else { return }
        let o = Store.imageOnly
        o.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: true)]
        var ids = assetIDs(in: c, options: o)
        switch order {
        case .date: break
        case .name: ids = Store.sortedByName(ids)
        case .shuffle: ids.shuffle()
        }
        var s = SessionState(sourceID: albumID, sourceTitle: c.localizedTitle ?? "名称未設定", remaining: ids, total: ids.count)
        if let downID, let d = collection(downID) {
            s.downID = downID
            s.downTitle = d.localizedTitle
        }
        session = s
        loadDestMembers()
    }

    func endSession() { session = nil }

    /// 写真アプリに取り込んだときの元のファイル名（例: IMG_0123.HEIC）の昇順。数字は数として比べる（IMG_2 < IMG_10）
    private static func sortedByName(_ ids: [String]) -> [String] {
        var names: [String: String] = [:]
        PHAsset.fetchAssets(withLocalIdentifiers: ids, options: nil).enumerateObjects { a, _, _ in
            names[a.localIdentifier] = PHAssetResource.assetResources(for: a).first?.originalFilename ?? ""
        }
        // 名前が同じなら、もとの撮影日順を保つ
        let index = Dictionary(uniqueKeysWithValues: ids.enumerated().map { ($1, $0) })
        return ids.sorted { x, y in
            let r = (names[x] ?? "").localizedStandardCompare(names[y] ?? "")
            return r == .orderedSame ? index[x]! < index[y]! : r == .orderedAscending
        }
    }

    /// 写真アプリで消された写真を、途中経過から除く
    private func pruneSession() {
        guard var s = session, !s.remaining.isEmpty else { return }
        var exist = Set<String>()
        PHAsset.fetchAssets(withLocalIdentifiers: s.remaining, options: nil)
            .enumerateObjects { a, _, _ in exist.insert(a.localIdentifier) }
        s.remaining = s.remaining.filter(exist.contains)
        if s != session { session = s }
    }

    func commit(_ dir: Dir) {
        guard let destID = slots[dir]?.albumID else { return }
        move(to: destID, dir: dir)
    }

    /// 下スワイプで、始めるときに選んだアルバムへ移す
    func commitDown() {
        guard let destID = session?.downID else { return }
        move(to: destID, dir: nil)
    }

    private func move(to destID: String, dir: Dir?) {
        guard var s = session, !s.remaining.isEmpty else { return }
        let assetID = s.remaining.removeFirst()
        let same = destID == s.sourceID
        let already = destMembers[destID]?.contains(assetID) ?? false
        let canRemove = !same && (collection(s.sourceID)?.canPerform(.removeContent) ?? false)
        let move = Move(assetID: assetID, dir: dir, destID: destID, addedToDest: !same && !already, removedFromSource: canRemove,
                        toDown: dir == nil ? true : nil)
        s.history.append(move)
        if s.history.count > 300 { s.history.removeFirst(s.history.count - 300) }
        s.counts[dir?.rawValue ?? SessionState.downKey, default: 0] += 1
        session = s
        if move.addedToDest { destMembers[destID, default: []].insert(assetID) }
        enqueue(asset: assetID, add: move.addedToDest ? destID : nil, remove: move.removedFromSource ? s.sourceID : nil)
    }

    /// 下スワイプ。写真は仕分け元のアルバムに残したまま（写真アプリは触らない）、今回の山の最後に回す。
    func sendBack() {
        guard var s = session, !s.remaining.isEmpty else { return }
        let assetID = s.remaining.removeFirst()
        s.remaining.append(assetID)
        s.history.append(Move(assetID: assetID, dir: nil, destID: s.sourceID, addedToDest: false, removedFromSource: false))
        if s.history.count > 300 { s.history.removeFirst(s.history.count - 300) }
        session = s
    }

    var canUndo: Bool { !(session?.history.isEmpty ?? true) }

    /// 直前の 1 枚を戻す。戻した写真が飛んでいった先を返す。
    @discardableResult
    func undo() -> Target? {
        guard var s = session, let m = s.history.popLast() else { return nil }
        if m.target == .back, let i = s.remaining.lastIndex(of: m.assetID) {
            s.remaining.remove(at: i) // 山の最後に回した写真を先頭へ戻す
        }
        s.remaining.insert(m.assetID, at: 0)
        if let d = m.dir { s.counts[d.rawValue] = max(0, s.count(d) - 1) }
        if m.target == .down { s.counts[SessionState.downKey] = max(0, s.downCount - 1) }
        session = s
        if m.addedToDest { destMembers[m.destID]?.remove(m.assetID) }
        enqueue(asset: m.assetID, add: m.removedFromSource ? s.sourceID : nil, remove: m.addedToDest ? m.destID : nil)
        return m.target
    }

    private func enqueue(asset: String, add: String?, remove: String?) {
        guard add != nil || remove != nil else { return }
        let prev = chain
        chain = Task { [weak self] in
            await prev?.value
            do {
                try await Store.apply(asset: asset, add: add, remove: remove)
            } catch {
                self?.message = "写真アプリに反映できませんでした"
            }
        }
    }

    nonisolated private static func apply(asset: String, add: String?, remove: String?) async throws {
        guard let a = PHAsset.fetchAssets(withLocalIdentifiers: [asset], options: nil).firstObject else { return }
        let fetch = { (id: String?) in
            id.flatMap { PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: [$0], options: nil).firstObject }
        }
        let addC = fetch(add), removeC = fetch(remove)
        try await PHPhotoLibrary.shared().performChanges {
            if let addC, let r = PHAssetCollectionChangeRequest(for: addC) { r.addAssets([a] as NSArray) }
            if let removeC, let r = PHAssetCollectionChangeRequest(for: removeC) { r.removeAssets([a] as NSArray) }
        }
    }

    // MARK: - 画像

    private var cachingIDs: [String] = []

    /// 次にめくる数枚を先に読み込んでおく
    func prefetch(_ ids: [String], size: CGSize) {
        guard ids != cachingIDs else { return }
        let o = PHImageRequestOptions()
        o.isNetworkAccessAllowed = true
        o.deliveryMode = .opportunistic
        let assets = PHAsset.fetchAssets(withLocalIdentifiers: ids, options: nil)
        var list: [PHAsset] = []
        assets.enumerateObjects { a, _, _ in list.append(a) }
        imageManager.stopCachingImagesForAllAssets()
        imageManager.startCachingImages(for: list, targetSize: size, contentMode: .aspectFit, options: o)
        cachingIDs = ids
    }
}

extension Store: PHPhotoLibraryChangeObserver {
    nonisolated func photoLibraryDidChange(_ changeInstance: PHChange) {
        Task { @MainActor in self.scheduleReload() }
    }
}
