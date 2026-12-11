import SwiftUI
import UniformTypeIdentifiers

/// 単語帳のホーム。箱を作って、仕分け元の箱を選ぶ
struct WordHomeView: View {
    @EnvironmentObject private var lib: WordLibrary
    @State private var showSort = false
    @State private var showSettings = false
    @State private var pending: WordBox?
    /// 方向の箱を仕分け元にするとき、下の行き先を選ぶ
    @State private var choosingDown: AlbumInfo?
    @State private var openSortAfterSheet = false
    @State private var showImporter = false
    @State private var csvCards: [WordCard] = []
    @State private var csvTitle = ""
    @State private var creating = false
    @State private var renaming: WordBox?
    @State private var deleting: WordBox?
    @State private var movingAll: WordBox?
    /// 長押しメニューから: 新しい箱を作って割り当てる方向
    @State private var creatingFor: Dir?
    @State private var nameText = ""

    var body: some View {
        NavigationStack {
            List {
                if let s = lib.session, !s.isFinished {
                    Section {
                        Button { showSort = true } label: { resumeRow(s) }
                            .buttonStyle(PressStyle())
                    }
                }

                Section {
                    ForEach(Dir.allCases) { d in
                        if let b = lib.box(lib.slots[d.rawValue]) {
                            boxRow(b, color: lib.color(for: d), badge: d.arrow)
                        }
                    }
                } header: {
                    Text("仕分け先の箱")
                } footer: {
                    Text("左・上・右にスワイプしたカードが入る箱です。長押しで名前を変えたり、ほかの箱と入れ替えたりできます。")
                }

                Section {
                    ForEach(lib.otherBoxes) { b in
                        boxRow(b, color: Color(white: 0.25), badge: nil)
                    }
                    .onMove { lib.moveOther(from: $0, to: $1) }
                    Button {
                        nameText = ""
                        creating = true
                    } label: { Label("新しい箱を作る", systemImage: "plus") }
                    Button { showImporter = true } label: {
                        Label("CSV から単語カードを作る", systemImage: "text.badge.plus")
                    }
                } header: {
                    Text("ほかの箱")
                } footer: {
                    Text("CSV は「番号,英単語,意味」の形。1 行が 1 枚のカードになり、新しい箱に入ります。めくると英語 → 日本語の意味を読み上げます。")
                }

                Section {
                    Picker("めくる順", selection: $lib.order) {
                        ForEach(WordOrder.allCases) { o in Text(o.label).tag(o) }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(Color.bg)
            .navigationTitle("単語帳")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    if !lib.otherBoxes.isEmpty { EditButton() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showSettings = true } label: { Image(systemName: "gearshape") }
                }
            }
            .sheet(isPresented: $showSettings) { SettingsView(photos: false) }
            .sheet(item: $choosingDown, onDismiss: {
                if openSortAfterSheet { openSortAfterSheet = false; showSort = true }
            }) { a in
                DownPicker(source: a, candidates: lib.downCandidates(for: a.id), unit: lib.unit, noun: lib.sourceNoun) { downID in
                    lib.startSession(albumID: a.id, downID: downID)
                    openSortAfterSheet = true
                    choosingDown = nil
                }
            }
            .fullScreenCover(isPresented: $showSort) { SortView(store: lib) }
            .sheet(item: $movingAll) { b in MoveAllPicker(source: b) }
            .fileImporter(
                isPresented: $showImporter,
                allowedContentTypes: [.commaSeparatedText, .tabSeparatedText, .plainText]
            ) { result in
                guard case .success(let url) = result else { return }
                Task {
                    let cards = await lib.readCSV(url)
                    csvTitle = url.deletingPathExtension().lastPathComponent
                    csvCards = cards
                }
            }
            .alert(
                "単語カードを作る",
                isPresented: Binding(get: { !csvCards.isEmpty }, set: { if !$0 { csvCards = [] } })
            ) {
                TextField("箱の名前", text: $csvTitle)
                Button("作る") { lib.importCards(csvCards, title: csvTitle) }
                    .disabled(csvTitle.trimmingCharacters(in: .whitespaces).isEmpty)
                Button("キャンセル", role: .cancel) {}
            } message: {
                if let c = csvCards.first {
                    Text("\(csvCards.count) 語のカードを新しい箱に入れます。\n1 行目: \(c.number) / \(c.word) / \(c.meaning)")
                }
            }
            .alert("新しい箱", isPresented: $creating) {
                TextField("箱の名前", text: $nameText)
                Button("作る") { lib.createBox(nameText) }
                    .disabled(nameText.trimmingCharacters(in: .whitespaces).isEmpty)
                Button("キャンセル", role: .cancel) {}
            }
            .alert(
                "新しい箱を作って割り当てる",
                isPresented: Binding(get: { creatingFor != nil }, set: { if !$0 { creatingFor = nil } }),
                presenting: creatingFor
            ) { d in
                TextField("箱の名前", text: $nameText)
                Button("作る") {
                    if let id = lib.createBox(nameText) { withAnimation { lib.assign(d, boxID: id) } }
                }
                .disabled(nameText.trimmingCharacters(in: .whitespaces).isEmpty)
                Button("キャンセル", role: .cancel) {}
            } message: { d in
                Text("新しい空の箱を作り、\(d.label)方向に割り当てます。いまの「\(lib.title(for: d))」は「ほかの箱」に移ります。")
            }
            .alert(
                "名前を変える",
                isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } }),
                presenting: renaming
            ) { b in
                TextField("箱の名前", text: $nameText)
                Button("変える") { lib.rename(b.id, to: nameText) }
                    .disabled(nameText.trimmingCharacters(in: .whitespaces).isEmpty)
                Button("キャンセル", role: .cancel) {}
            }
            .confirmationDialog(
                "箱を消す",
                isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                titleVisibility: .visible,
                presenting: deleting
            ) { b in
                Button("「\(b.title)」を消す", role: .destructive) { withAnimation { lib.delete(b.id) } }
                Button("キャンセル", role: .cancel) {}
            } message: { b in
                Text(b.cards.isEmpty ? "空の箱です。" : "中の \(b.cards.count) 語のカードも消えます。")
            }
            .confirmationDialog(
                "仕分けの途中です",
                isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }),
                titleVisibility: .visible,
                presenting: pending
            ) { b in
                Button("「\(b.title)」を新しく始める") { start(b) }
                Button("キャンセル", role: .cancel) {}
            } message: { _ in
                Text("いまの途中経過は破棄されます。仕分け済みのカードはそのままです。")
            }
        }
    }

    private func boxRow(_ b: WordBox, color: Color, badge: String?) -> some View {
        Button { begin(b) } label: {
            AlbumRow(title: b.title, count: b.cards.count, color: color, badge: badge, unit: lib.unit)
        }
        .contextMenu {
            Button {
                nameText = b.title
                renaming = b
            } label: { Label("名前を変える", systemImage: "pencil") }
            Menu {
                ForEach(Dir.allCases) { d in
                    Button("\(d.arrow) \(d.label)（いま: \(lib.title(for: d))）") { withAnimation { lib.assign(d, boxID: b.id) } }
                        .disabled(lib.slots[d.rawValue] == b.id)
                }
            } label: { Label("方向に割り当てる", systemImage: "arrow.up.and.down.and.arrow.left.and.right") }
            if let d = lib.dir(ofBox: b.id) {
                Button {
                    nameText = ""
                    creatingFor = d
                } label: { Label("新しい箱を作って割り当てる", systemImage: "plus.square.on.square") }
            }
            Button { movingAll = b } label: { Label("中身を全部ほかの箱へ", systemImage: "tray.and.arrow.up") }
                .disabled(b.cards.isEmpty)
            if lib.dir(ofBox: b.id) == nil {
                Button(role: .destructive) { deleting = b } label: { Label("消す", systemImage: "trash") }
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
                Text("「\(s.sourceTitle)」残り \(s.remaining.count) / \(s.total) 語")
                    .font(.subheadline)
                    .foregroundStyle(Color.sub)
            }
            Spacer()
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
    }

    private func begin(_ b: WordBox) {
        if let s = lib.session, !s.isFinished {
            if s.sourceID == b.id { showSort = true } else { pending = b }
        } else {
            start(b)
        }
    }

    private func start(_ b: WordBox) {
        if lib.needsDownChoice(b.id) {
            choosingDown = lib.info(b)
            return
        }
        lib.startSession(albumID: b.id, downID: nil)
        showSort = true
    }
}

/// 箱の中身を全部、別の箱へ移す
private struct MoveAllPicker: View {
    let source: WordBox
    @EnvironmentObject private var lib: WordLibrary
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(lib.boxes.filter { $0.id != source.id }) { b in
                        Button {
                            withAnimation { lib.moveAll(from: source.id, to: b.id) }
                            dismiss()
                        } label: {
                            AlbumRow(title: b.title, count: b.cards.count,
                                     color: lib.dir(ofBox: b.id).map { lib.color(for: $0) } ?? Color(white: 0.25),
                                     badge: lib.dir(ofBox: b.id)?.arrow, unit: lib.unit)
                        }
                    }
                } footer: {
                    Text("「\(source.title)」の \(source.cards.count) 語を、選んだ箱へ移します。")
                }
            }
            .scrollContentBackground(.hidden)
            .background(Color.bg)
            .navigationTitle("移す先の箱")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("キャンセル") { dismiss() } }
            }
        }
    }
}
