import SwiftUI

/// 方向のアルバム（箱）を仕分け元にするとき、下スワイプで移す先を選ぶ画面
struct DownPicker: View {
    let source: AlbumInfo
    let candidates: [AlbumInfo]
    var unit = "枚"
    var noun = "アルバム"
    /// 選んだアルバムの id。nil は選ばずに始める（下は仕分け元に戻す）
    let choose: (String?) -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(candidates) { a in
                        Button { choose(a.id) } label: {
                            AlbumRow(title: a.title, count: a.count, color: Target.backColor, badge: "↓", unit: unit)
                        }
                    }
                } header: {
                    Text("下にスワイプした\(unit == "語" ? "カード" : "写真")の行き先")
                } footer: {
                    Text("下にスワイプすると、「\(source.title)」から外れて、選んだ\(noun)に入ります。")
                }

                Section {
                    Button("選ばずに始める") { choose(nil) }
                } footer: {
                    Text("下にスワイプしたものは「\(source.title)」に残り、最後にもう一度出てきます。")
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
