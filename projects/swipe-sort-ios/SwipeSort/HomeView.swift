import SwiftUI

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
                        }
                    }
                } header: {
                    Text("仕分け先のアルバム")
                } footer: {
                    Text("仕分けたあとのアルバムを、また仕分け元にして繰り返せます。")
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
                    Toggle("めくる順をシャッフル", isOn: $store.shuffle)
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
