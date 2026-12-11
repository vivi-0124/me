import SwiftUI

struct SettingsView: View {
    /// false のときは読み上げの設定だけ出す（単語帳から開いたとき）
    var photos = true
    @EnvironmentObject private var store: Store
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                if photos {
                    ForEach(Dir.allCases) { d in
                        SlotSection(dir: d)
                    }
                }
                SpeechSection()
                if photos { Section {
                    Button("写真へのアクセス設定を開く") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                    }
                } footer: {
                    Text("スワイプすると、写真を仕分け元のアルバムから外して、仕分け先のアルバムに入れます。写真そのものは消しません。")
                } }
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

/// CSV から作ったカードの読み上げ設定
private struct SpeechSection: View {
    @EnvironmentObject private var speaker: Speaker

    var body: some View {
        Section {
            Toggle("読み上げる", isOn: $speaker.enabled)
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("速さ")
                    Spacer()
                    Text(speedLabel).foregroundStyle(Color.sub).monospacedDigit()
                }
                Slider(value: $speaker.rate, in: 0.2...0.7, step: 0.05)
            }
            // 0.1 秒きざみ。足し算の誤差（0.30000000000000004 など）が残らないように丸める
            Stepper(value: Binding(get: { speaker.gap }, set: { speaker.gap = ($0 * 10).rounded() / 10 }), in: 0...10, step: 0.1) {
                HStack {
                    Text("英語から日本語までの間")
                    Spacer()
                    Text(String(format: "%.1f 秒", speaker.gap)).foregroundStyle(Color.sub).monospacedDigit()
                }
            }
            Stepper(value: $speaker.repeats, in: 1...3) {
                HStack {
                    Text("英語を読む回数")
                    Spacer()
                    Text("\(speaker.repeats) 回").foregroundStyle(Color.sub).monospacedDigit()
                }
            }
            VoicePicker(title: "英語の声", lang: .en, selection: $speaker.enVoiceID)
            VoicePicker(title: "日本語の声", lang: .ja, selection: $speaker.jaVoiceID)
            Button("試しに聞く") {
                speaker.play(WordCard(number: "S51", word: "whether", meaning: "〜かどうか"))
            }
        } header: {
            Text("読み上げ（CSV から作ったカード）")
        } footer: {
            Text("カードをめくると、英語 → 間 → 日本語の意味 の順に読みます。カードをタップすると、もう一度読みます。声を選ぶと試しに読みます。iPhone の声を増やすには、設定アプリ → アクセシビリティ → リーダーと読み上げ で「拡張」や「プレミアム」の声をダウンロードしてください。\n\n\(VoicevoxEngine.credit)")
        }
    }

    /// 0.45 を「ふつう」として、何倍くらいかを出す
    private var speedLabel: String {
        String(format: "%.1f 倍", speaker.rate / 0.45)
    }
}

/// 端末に入っている声から選ぶ。選ぶと試しに読む
private struct VoicePicker: View {
    let title: String
    let lang: Speaker.VoiceLang
    @Binding var selection: String
    @EnvironmentObject private var speaker: Speaker

    var body: some View {
        Picker(title, selection: $selection) {
            if lang == .ja && VoicevoxEngine.isAvailable {
                Section("VOICEVOX") {
                    ForEach(VoicevoxEngine.styles) { s in
                        Text(s.label).tag(s.voiceID)
                    }
                }
                Section("iPhone の声") { systemVoices }
            } else {
                systemVoices
            }
        }
        .pickerStyle(.navigationLink)
        .onChange(of: selection) { _, _ in speaker.preview(lang) }
    }

    private var systemVoices: some View {
        ForEach(Speaker.voices(lang), id: \.identifier) { v in
            Text(Speaker.label(v)).tag(v.identifier)
        }
    }
}
