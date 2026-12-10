import SwiftUI
import UniformTypeIdentifiers

/// 仕分け元のアルバムを選ぶ画面
struct HomeView: View {
    @EnvironmentObject private var store: Store
    @State private var showSort = false
    @State private var showSettings = false
    @State private var pending: AlbumInfo?
    /// 固定アルバムを仕分け元にするとき、下の行き先を選ぶ
    @State private var choosingDown: AlbumInfo?
    /// 行き先を選んだら、シートが閉じたあとに仕分け画面を開く
    @State private var openSortAfterSheet = false
    /// 長押しメニューから: 新しいアルバムとして保存する方向
    @State private var savingDir: Dir?
    @State private var newTitle = ""
    /// 長押しメニューから: 既存のアルバムをセットする方向
    @State private var assigningDir: Dir?
    /// ファイルから取り込む
    @State private var showImporter = false
    /// ファイル選択で何を選ぶか（画像 / CSV）
    @State private var pickCSV = false
    @State private var csvCards: [WordCard] = []
    @State private var csvTitle = ""
    @State private var importURLs: [URL] = []
    @State private var importTitle = ""

    var body: some View {
        NavigationStack {
            List {
                if let s = store.session, !s.isFinished {
                    Section {
                        Button { showSort = true } label: { resumeRow(s) }
                            .buttonStyle(PressStyle())
                    }
                }

                Section {
                    ForEach(Dir.allCases) { d in
                        if let a = store.album(for: d) {
                            Button { begin(a) } label: {
                                AlbumRow(title: a.title, count: a.count, color: store.color(for: d), badge: d.arrow)
                            }
                            .contextMenu {
                                Button {
                                    newTitle = ""
                                    savingDir = d
                                } label: { Label("新しいアルバムとして保存", systemImage: "square.and.arrow.down") }
                                .disabled(a.count == 0)
                                Button { assigningDir = d } label: {
                                    Label("既存のアルバムをセット", systemImage: "rectangle.stack")
                                }
                            }
                        }
                    }
                } header: {
                    Text("仕分け先のアルバム")
                } footer: {
                    Text("仕分けたあとのアルバムを、また仕分け元にして繰り返せます。長押しすると、新しいアルバムとして保存したり、既存のアルバムをセットしたりできます。")
                }

                Section {
                    ForEach(store.otherAlbums) { a in
                        Button { begin(a) } label: {
                            AlbumRow(title: a.title, count: a.count, color: Color(white: 0.25), badge: a.isSmart ? "★" : nil)
                        }
                        .swipeActions(edge: .trailing) {
                            Button {
                                withAnimation { store.setHidden(a.id, true) }
                            } label: { Label("隠す", systemImage: "eye.slash") }
                            .tint(.gray)
                        }
                    }
                } header: {
                    Text("ほかのアルバム")
                } footer: {
                    if !store.otherAlbums.isEmpty {
                        Text("左にスワイプすると、そのアルバムを隠せます。")
                    }
                }

                if !store.hiddenAlbums.isEmpty {
                    Section {
                        DisclosureGroup("隠したアルバム（\(store.hiddenAlbums.count)）") {
                            ForEach(store.hiddenAlbums) { a in
                                HStack {
                                    Text(a.title).foregroundStyle(Color.sub).lineLimit(1)
                                    Spacer()
                                    Button("表示する") {
                                        withAnimation { store.setHidden(a.id, false) }
                                    }
                                    .font(.subheadline.weight(.semibold))
                                    .buttonStyle(.borderless)
                                }
                            }
                        }
                    }
                }

                Section {
                    if let p = store.importing {
                        Label("取り込み中… \(p.done) / \(p.total) 枚", systemImage: "arrow.down.circle")
                            .foregroundStyle(Color.sub)
                    } else {
                        Button {
                            pickCSV = true
                            showImporter = true
                        } label: {
                            Label("CSV から単語カードを作る", systemImage: "text.badge.plus")
                        }
                        Button {
                            pickCSV = false
                            showImporter = true
                        } label: {
                            Label("ファイルから画像を取り込む", systemImage: "folder")
                        }
                    }
                } footer: {
                    Text("CSV は「番号,英単語,意味」の形。1 行ごとにカード画像を作り、めくったときに英語 → 日本語の意味を読み上げます。画像の取り込みは、ファイルアプリや Google ドライブの画像を元のファイル名のまま写真アプリに入れます。")
                }

                Section {
                    Picker("めくる順", selection: $store.order) {
                        ForEach(SortOrder.allCases) { o in Text(o.label).tag(o) }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(Color.bg)
            .navigationTitle("仕分け元を選ぶ")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showSettings = true } label: { Image(systemName: "gearshape") }
                }
            }
            .sheet(isPresented: $showSettings) { SettingsView() }
            .sheet(item: $choosingDown, onDismiss: {
                if openSortAfterSheet { openSortAfterSheet = false; showSort = true }
            }) { a in
                DownPicker(source: a) { downID in
                    store.startSession(albumID: a.id, downID: downID)
                    openSortAfterSheet = true
                    choosingDown = nil
                }
            }
            .fullScreenCover(isPresented: $showSort) { SortView() }
            .sheet(item: $assigningDir) { d in SlotAlbumPicker(dir: d) }
            .fileImporter(
                isPresented: $showImporter,
                allowedContentTypes: pickCSV ? [.commaSeparatedText, .tabSeparatedText, .plainText] : [.image],
                allowsMultipleSelection: !pickCSV
            ) { result in
                guard case .success(let urls) = result, let first = urls.first else { return }
                if pickCSV {
                    Task {
                        let cards = await store.readCSV(first)
                        csvTitle = first.deletingPathExtension().lastPathComponent
                        csvCards = cards
                    }
                } else {
                    importURLs = urls
                    // 初期値は、ファイルが入っていたフォルダの名前
                    importTitle = first.deletingLastPathComponent().lastPathComponent
                }
            }
            .alert(
                "単語カードを作る",
                isPresented: Binding(get: { !csvCards.isEmpty }, set: { if !$0 { csvCards = [] } })
            ) {
                TextField("アルバムの名前", text: $csvTitle)
                Button("作る") {
                    let cards = csvCards, title = csvTitle
                    Task { await store.importWordCards(cards, albumTitle: title) }
                }
                .disabled(csvTitle.trimmingCharacters(in: .whitespaces).isEmpty)
                Button("キャンセル", role: .cancel) {}
            } message: {
                if let c = csvCards.first {
                    Text("\(csvCards.count) 語のカードを作って写真アプリに保存します。\n1 行目: \(c.number) / \(c.word) / \(c.meaning)")
                }
            }
            .alert(
                "取り込むアルバム",
                isPresented: Binding(get: { !importURLs.isEmpty }, set: { if !$0 { importURLs = [] } })
            ) {
                TextField("アルバムの名前", text: $importTitle)
                Button("取り込む") {
                    let urls = importURLs, title = importTitle
                    Task { await store.importFiles(urls, albumTitle: title) }
                }
                .disabled(importTitle.trimmingCharacters(in: .whitespaces).isEmpty)
                Button("キャンセル", role: .cancel) {}
            } message: {
                Text("\(importURLs.count) 枚を写真アプリに保存します。同じ名前のアルバムがあれば、そこに足します。")
            }
            .alert(
                "新しいアルバムとして保存",
                isPresented: Binding(get: { savingDir != nil }, set: { if !$0 { savingDir = nil } }),
                presenting: savingDir
            ) { d in
                TextField("アルバムの名前", text: $newTitle)
                Button("保存") {
                    let title = newTitle
                    Task { await store.saveAsNewAlbum(d, title: title) }
                }
                .disabled(newTitle.trimmingCharacters(in: .whitespaces).isEmpty)
                Button("キャンセル", role: .cancel) {}
            } message: { d in
                Text("いまの写真はこの名前のアルバムとして残ります。「\(store.title(for: d))」は空のアルバムで作り直します。")
            }
            .confirmationDialog(
                "仕分けの途中です",
                isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }),
                titleVisibility: .visible,
                presenting: pending
            ) { a in
                Button("「\(a.title)」を新しく始める") { start(a) }
                Button("キャンセル", role: .cancel) {}
            } message: { _ in
                Text("いまの途中経過は破棄されます。仕分け済みの写真はそのままです。")
            }
        }
    }

    private func resumeRow(_ s: SessionState) -> some View {
        HStack(spacing: 14) {
            Image(systemName: "play.fill")
                .font(.title3)
                .foregroundStyle(Color.bg)
                .frame(width: 44, height: 44)
                .background(Circle().fill(.white))
            VStack(alignment: .leading, spacing: 4) {
                Text("続きから").font(.headline)
                Text("「\(s.sourceTitle)」残り \(s.remaining.count) / \(s.total) 枚")
                    .font(.subheadline)
                    .foregroundStyle(Color.sub)
            }
            Spacer()
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
    }

    private func begin(_ a: AlbumInfo) {
        if let s = store.session, !s.isFinished {
            if s.sourceID == a.id { showSort = true } else { pending = a }
        } else {
            start(a)
        }
    }

    private func start(_ a: AlbumInfo) {
        if store.isFixed(a.id) {
            choosingDown = a
            return
        }
        store.startSession(albumID: a.id)
        showSort = true
    }
}

struct AlbumRow: View {
    let title: String
    let count: Int
    let color: Color
    let badge: String?

    var body: some View {
        HStack(spacing: 12) {
            RoundedRectangle(cornerRadius: 10)
                .fill(color)
                .frame(width: 36, height: 36)
                .overlay(Text(badge ?? "").font(.system(size: 17, weight: .black)).foregroundStyle(.black))
            Text(title)
                .font(.body.weight(.semibold))
                .foregroundStyle(.primary)
                .lineLimit(1)
            Spacer()
            Text("\(count) 枚")
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(Color.sub)
            Image(systemName: "chevron.right")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(Color.sub.opacity(0.6))
        }
        .contentShape(Rectangle())
    }
}

/// 方向（左・上・右）に既存のアルバムをセットする画面
private struct SlotAlbumPicker: View {
    let dir: Dir
    @EnvironmentObject private var store: Store
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(store.albumsToAssign) { a in
                        Button {
                            store.assign(dir, albumID: a.id)
                            dismiss()
                        } label: {
                            AlbumRow(title: a.title, count: a.count, color: store.color(for: dir), badge: dir.arrow)
                        }
                    }
                } footer: {
                    Text("いまの「\(store.title(for: dir))」は消えずに、ほかのアルバムに移ります。")
                }
            }
            .scrollContentBackground(.hidden)
            .background(Color.bg)
            .navigationTitle("\(dir.label)にセットするアルバム")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("キャンセル") { dismiss() }
                }
            }
        }
    }
}
