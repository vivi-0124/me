import SwiftUI

/// 固定アルバムを仕分け元にするとき、下スワイプで写真を移すアルバムを選ぶ画面
struct DownPicker: View {
    let source: AlbumInfo
    /// 選んだアルバムの id。nil は選ばずに始める（下は仕分け元に戻す）
    let choose: (String?) -> Void

    @EnvironmentObject private var store: Store
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(store.downCandidates(for: source.id)) { a in
                        Button { choose(a.id) } label: {
                            AlbumRow(title: a.title, count: a.count, color: Target.backColor, badge: "↓")
                        }
                    }
                } header: {
                    Text("下にスワイプした写真の行き先")
                } footer: {
                    Text("下にスワイプすると、写真は「\(source.title)」から外れて、選んだアルバムに入ります。")
                }

                Section {
                    Button("選ばずに始める") { choose(nil) }
                } footer: {
                    Text("下にスワイプした写真は「\(source.title)」に残り、最後にもう一度出てきます。")
                }
            }
            .scrollContentBackground(.hidden)
            .background(Color.bg)
            .navigationTitle("「\(source.title)」を仕分ける")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("キャンセル") { dismiss() }
                }
            }
        }
    }
}
