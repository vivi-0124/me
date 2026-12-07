import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var store: Store
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                ForEach(Dir.allCases) { d in
                    SlotSection(dir: d)
                }
                Section {
                    Button("写真へのアクセス設定を開く") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                    }
                } footer: {
                    Text("スワイプすると、写真を仕分け元のアルバムから外して、仕分け先のアルバムに入れます。写真そのものは消しません。")
                }
            }
            .navigationTitle("設定")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("完了") { dismiss() } }
            }
        }
        .toast()
    }
}

private struct SlotSection: View {
    let dir: Dir
    @EnvironmentObject private var store: Store
    @State private var name = ""
    @State private var creating = false
    @State private var newName = ""

    var body: some View {
        let current = store.title(for: dir)
        Section {
            Picker("アルバム", selection: Binding(
                get: { store.slots[dir]?.albumID ?? "" },
                set: { store.assign(dir, albumID: $0) }
            )) {
                ForEach(store.assignableAlbums) { a in
                    Text(a.title).tag(a.id)
                }
            }

            HStack {
                TextField("アルバムの名前", text: $name)
                    .submitLabel(.done)
                    .onSubmit(rename)
                if name.trimmingCharacters(in: .whitespaces) != current && !name.isEmpty {
                    Button("名前を変更", action: rename)
                        .font(.subheadline.weight(.semibold))
                }
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(colorPresets, id: \.self) { hex in
                        let on = store.slots[dir]?.colorHex.lowercased() == hex
                        Circle()
                            .fill(Color(hex: hex))
                            .frame(width: 30, height: 30)
                            .overlay(Circle().stroke(.white, lineWidth: on ? 3 : 0))
                            .scaleEffect(on ? 1.1 : 1)
                            .onTapGesture {
                                withAnimation(.spring(response: 0.25)) { store.setColor(dir, hex: hex) }
                                Haptics.tick()
                            }
                    }
                    ColorPicker("", selection: Binding(
                        get: { store.color(for: dir) },
                        set: { store.setColor(dir, hex: $0.hex) }
                    ), supportsOpacity: false)
                    .labelsHidden()
                }
                .padding(.vertical, 4)
            }

            Button("新しいアルバムを作って割り当てる") {
                newName = ""
                creating = true
            }
        } header: {
            HStack(spacing: 6) {
                Text(dir.arrow)
                    .font(.system(size: 13, weight: .black))
                    .foregroundStyle(.black)
                    .frame(width: 22, height: 22)
                    .background(RoundedRectangle(cornerRadius: 6).fill(store.color(for: dir)))
                Text("\(dir.label)にスワイプ")
            }
        }
        .onAppear { name = current }
        .onChange(of: current) { _, new in name = new }
        .alert("新しいアルバム", isPresented: $creating) {
            TextField("名前", text: $newName)
            Button("作成") { Task { await store.createAndAssign(dir, title: newName) } }
            Button("キャンセル", role: .cancel) {}
        } message: {
            Text("写真アプリに新しいアルバムを作り、\(dir.label)方向に割り当てます。")
        }
    }

    private func rename() {
        let n = name
        Task { await store.rename(dir, to: n) }
    }
}
