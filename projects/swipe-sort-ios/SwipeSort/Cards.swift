import AVFoundation
import SwiftUI
import UIKit

/// CSV の 1 行（番号,英単語,意味）。写真と紐付けて、読み上げに使う。
struct WordCard: Codable, Equatable {
    var number: String
    var word: String
    var meaning: String
}

// MARK: - CSV

enum WordCSV {
    /// 「番号,英単語,意味」の CSV を読む。1 行目が見出しなら飛ばす。UTF-8 と Shift_JIS（Excel）に対応。
    static func parse(_ data: Data) -> [WordCard] {
        let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .shiftJIS) ?? ""
        var cards: [WordCard] = []
        for (i, row) in rows(text).enumerated() {
            let cols = row.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            guard cols.count >= 3, !cols[1].isEmpty else { continue }
            if i == 0, isHeader(cols) { continue }
            cards.append(WordCard(number: cols[0], word: cols[1], meaning: cols[2...].joined(separator: ",")))
        }
        return cards
    }

    private static func isHeader(_ cols: [String]) -> Bool {
        let w = cols[1].lowercased(), m = cols[2].lowercased()
        return ["英単語", "単語", "word", "english"].contains(w) || ["意味", "訳", "meaning", "japanese"].contains(m)
    }

    /// ダブルクォートで囲んだ値（カンマや改行を含む）にも対応して、行と列に分ける
    private static func rows(_ text: String) -> [[String]] {
        var rows: [[String]] = [], row: [String] = [], field = ""
        var quoted = false
        var chars = Array(text.replacingOccurrences(of: "\u{FEFF}", with: ""))
        chars.append("\n")
        var i = 0
        while i < chars.count {
            let c = chars[i]
            if quoted {
                if c == "\"" {
                    if i + 1 < chars.count, chars[i + 1] == "\"" { field.append("\""); i += 1 } else { quoted = false }
                } else {
                    field.append(c)
                }
            } else if c == "\"" {
                quoted = true
            } else if c == "," || c == "\t" {
                row.append(field); field = ""
            } else if c == "\n" || c == "\r" || c == "\r\n" {
                row.append(field); field = ""
                if row.contains(where: { !$0.isEmpty }) { rows.append(row) }
                row = []
            } else {
                field.append(c)
            }
            i += 1
        }
        return rows
    }
}

// MARK: - カード画像

enum CardRenderer {
    /// スマホの画面に合う縦長（9:16）
    static let size = CGSize(width: 1080, height: 1920)

    /// 暗い赤の背景、真ん中の明るい帯に英単語、帯の右上に番号
    static func jpeg(for card: WordCard) -> Data? {
        let f = UIGraphicsImageRendererFormat()
        f.scale = 1
        let img = UIGraphicsImageRenderer(size: size, format: f).image { ctx in
            UIColor(red: 0.64, green: 0.14, blue: 0.10, alpha: 1).setFill()
            ctx.fill(CGRect(origin: .zero, size: size))
            let band = CGRect(x: 0, y: size.height * 0.34, width: size.width, height: size.height * 0.32)
            UIColor(red: 0.83, green: 0.42, blue: 0.38, alpha: 1).setFill()
            ctx.fill(band)

            // 英単語。長い単語は幅に収まるまで小さくする
            var fontSize: CGFloat = 190
            var attrs: [NSAttributedString.Key: Any] = [:]
            var textSize = CGSize.zero
            repeat {
                attrs = [.font: UIFont.systemFont(ofSize: fontSize, weight: .heavy), .foregroundColor: UIColor.white]
                textSize = (card.word as NSString).size(withAttributes: attrs)
                fontSize -= 6
            } while textSize.width > size.width * 0.86 && fontSize > 40
            (card.word as NSString).draw(at: CGPoint(x: (size.width - textSize.width) / 2, y: band.midY - textSize.height / 2), withAttributes: attrs)

            if !card.number.isEmpty {
                let nAttrs: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 64, weight: .bold), .foregroundColor: UIColor.white]
                let nSize = (card.number as NSString).size(withAttributes: nAttrs)
                (card.number as NSString).draw(at: CGPoint(x: size.width - nSize.width - 56, y: band.minY + 36), withAttributes: nAttrs)
            }
        }
        return img.jpegData(compressionQuality: 0.9)
    }

    /// 写真アプリに残すファイル名。めくる順「名前」で番号順になる
    static func filename(for card: WordCard) -> String {
        let bad = CharacterSet(charactersIn: "/\\:?%*|\"<>")
        let clean = { (s: String) in s.components(separatedBy: bad).joined().trimmingCharacters(in: .whitespaces) }
        let base = [clean(card.number), clean(card.word)].filter { !$0.isEmpty }.joined(separator: "_")
        return (base.isEmpty ? "card" : base) + ".jpg"
    }
}

// MARK: - 紐付けの保存

/// 写真（localIdentifier）→ 単語カード。Application Support の JSON に保存する。
@MainActor
final class WordCardStore {
    private(set) var cards: [String: WordCard] = [:]
    private let url: URL = {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("wordcards.v1.json")
    }()

    init() {
        if let data = try? Data(contentsOf: url), let c = try? JSONDecoder().decode([String: WordCard].self, from: data) {
            cards = c
        }
    }

    func card(for assetID: String) -> WordCard? { cards[assetID] }

    func add(_ new: [String: WordCard]) {
        cards.merge(new) { _, n in n }
        if let data = try? JSONEncoder().encode(cards) { try? data.write(to: url, options: .atomic) }
    }
}

// MARK: - 読み上げ

/// 英語 → 間 → 日本語の意味 の順に読み上げる
@MainActor
final class Speaker: NSObject, ObservableObject, AVSpeechSynthesizerDelegate {
    private enum Keys {
        static let enabled = "speech.enabled"
        static let rate = "speech.rate"
        static let gap = "speech.gap"
        static let repeats = "speech.repeats"
        static let enVoice = "speech.voice.en"
        static let jaVoice = "speech.voice.ja"
    }

    @Published var enabled: Bool { didSet { UserDefaults.standard.set(enabled, forKey: Keys.enabled); if !enabled { stop() } } }
    /// 0.0〜1.0。0.5 がふつうの速さ
    @Published var rate: Double { didSet { UserDefaults.standard.set(rate, forKey: Keys.rate) } }
    /// 英語を読んでから日本語を読むまでの秒数
    @Published var gap: Double { didSet { UserDefaults.standard.set(gap, forKey: Keys.gap) } }
    /// 英語を何回読むか
    @Published var repeats: Int { didSet { UserDefaults.standard.set(repeats, forKey: Keys.repeats) } }
    /// 選んだ声の identifier。最初は iPhone のその言語の標準の声
    @Published var enVoiceID: String { didSet { UserDefaults.standard.set(enVoiceID, forKey: Keys.enVoice) } }
    @Published var jaVoiceID: String {
        didSet {
            UserDefaults.standard.set(jaVoiceID, forKey: Keys.jaVoice)
            if voicevoxStyle != nil { VoicevoxEngine.shared.warmUp() }
        }
    }

    private let synth = AVSpeechSynthesizer()
    private var last: WordCard?
    /// VOICEVOX の日本語: 英語の最後の 1 回が読み終わったら、間を空けて鳴らす
    private var waitingFor: ObjectIdentifier?
    private var japanese: Task<URL?, Never>?
    private var followUp: Task<Void, Never>?
    private var player: AVAudioPlayer?

    override init() {
        let d = UserDefaults.standard
        enabled = d.object(forKey: Keys.enabled) as? Bool ?? true
        rate = d.object(forKey: Keys.rate) as? Double ?? 0.45
        gap = d.object(forKey: Keys.gap) as? Double ?? 2
        repeats = d.object(forKey: Keys.repeats) as? Int ?? 1
        enVoiceID = d.string(forKey: Keys.enVoice).flatMap { $0.isEmpty ? nil : $0 } ?? AVSpeechSynthesisVoice(language: "en-US")?.identifier ?? ""
        jaVoiceID = d.string(forKey: Keys.jaVoice).flatMap { $0.isEmpty ? nil : $0 } ?? AVSpeechSynthesisVoice(language: "ja-JP")?.identifier ?? ""
        super.init()
        synth.delegate = self
        if voicevoxStyle != nil { VoicevoxEngine.shared.warmUp() }
    }

    /// 日本語に VOICEVOX を選んでいるとき、その声
    private var voicevoxStyle: VoicevoxEngine.Style? { VoicevoxEngine.style(forVoiceID: jaVoiceID) }
    /// 日本語の速さ（VOICEVOX の speedScale）。英語の速さと同じ割合にする
    private var voicevoxSpeed: Double { rate / 0.45 }

    private func activateSession() {
        // マナーモードでも鳴らす。ほかの音楽は小さくする
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio, options: [.duckOthers])
        try? AVAudioSession.sharedInstance().setActive(true)
    }

    private static func spokenText(_ text: String) -> String {
        // 「～を許可する」「as if ～」の ～ を「から」などと読まないように、読み上げるときだけ外す
        text.replacingOccurrences(of: "[～〜~]", with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces)
    }

    /// 次に出るカードの日本語を先に作っておく（VOICEVOX のとき）
    func prefetch(_ cards: [WordCard]) {
        guard enabled, let style = voicevoxStyle else { return }
        let speed = voicevoxSpeed
        let texts = cards.map { Speaker.spokenText($0.meaning) }.filter { !$0.isEmpty }
        Task.detached(priority: .utility) {
            for t in texts { _ = try? await VoicevoxEngine.shared.wav(t, style: style.id, speed: speed) }
        }
    }

    func play(_ card: WordCard?) {
        stop()
        last = card
        guard enabled, let card else { return }
        activateSession()
        var lastEnglish: AVSpeechUtterance?
        for i in 0..<max(1, repeats) {
            let u = utterance(card.word, voice: voice(.en), delay: i == 0 ? 0.15 : 0.6)
            synth.speak(u)
            lastEnglish = u
        }
        let meaning = Speaker.spokenText(card.meaning)
        guard !meaning.isEmpty else { return }
        if let style = voicevoxStyle {
            // 英語を読んでいる間に日本語の音声を作り始める
            let speed = voicevoxSpeed
            japanese = Task.detached { try? await VoicevoxEngine.shared.wav(meaning, style: style.id, speed: speed) }
            waitingFor = lastEnglish.map(ObjectIdentifier.init)
        } else {
            synth.speak(utterance(card.meaning, voice: voice(.ja), delay: gap))
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        let id = ObjectIdentifier(utterance)
        Task { @MainActor in self.englishFinished(id) }
    }

    private func englishFinished(_ id: ObjectIdentifier) {
        guard id == waitingFor, let japanese else { return }
        waitingFor = nil
        let gap = self.gap
        followUp = Task { [weak self] in
            try? await Task.sleep(for: .seconds(gap))
            guard !Task.isCancelled, let url = await japanese.value, !Task.isCancelled else { return }
            self?.playFile(url)
        }
    }

    private func playFile(_ url: URL) {
        player = try? AVAudioPlayer(contentsOf: url)
        player?.play()
    }

    /// 設定で声を選んだときの試し聞き（読み上げがオフでも鳴らす）
    func preview(_ lang: VoiceLang) {
        stop()
        activateSession()
        if lang == .ja, let style = voicevoxStyle {
            let speed = voicevoxSpeed
            followUp = Task { [weak self] in
                guard let url = try? await VoicevoxEngine.shared.wav("かどうか。よく考える。", style: style.id, speed: speed), !Task.isCancelled else { return }
                self?.playFile(url)
            }
            return
        }
        synth.speak(utterance(lang == .en ? "whether. The weather is nice today." : "〜かどうか", voice: voice(lang), delay: 0.1))
    }

    // MARK: - 声

    enum VoiceLang { case en, ja }

    /// 選べる声。ふざけた声（Bubbles など）は外し、質の高い順に並べる
    static func voices(_ lang: VoiceLang) -> [AVSpeechSynthesisVoice] {
        let prefix = lang == .en ? "en" : "ja"
        return AVSpeechSynthesisVoice.speechVoices()
            .filter { $0.language.hasPrefix(prefix) && !$0.voiceTraits.contains(.isNoveltyVoice) }
            .sorted {
                $0.quality.rawValue != $1.quality.rawValue ? $0.quality.rawValue > $1.quality.rawValue
                    : $0.language != $1.language ? ($0.language == "en-US" || ($1.language != "en-US" && $0.language < $1.language))
                    : $0.name < $1.name
            }
    }

    /// 一覧に出す名前。iPhone が付けた名前そのまま（例: Kyoko (拡張)）
    static func label(_ v: AVSpeechSynthesisVoice) -> String { v.name }

    private func voice(_ lang: VoiceLang) -> AVSpeechSynthesisVoice? {
        let id = lang == .en ? enVoiceID : jaVoiceID
        // 選んだ声が消されていたら、その言語の標準の声
        return AVSpeechSynthesisVoice(identifier: id) ?? AVSpeechSynthesisVoice(language: lang == .en ? "en-US" : "ja-JP")
    }

    func replay() { play(last) }

    func stop() {
        waitingFor = nil
        japanese?.cancel(); japanese = nil
        followUp?.cancel(); followUp = nil
        player?.stop(); player = nil
        if synth.isSpeaking { synth.stopSpeaking(at: .immediate) }
    }

    private func utterance(_ text: String, voice: AVSpeechSynthesisVoice?, delay: Double) -> AVSpeechUtterance {
        let u = AVSpeechUtterance(string: Speaker.spokenText(text))
        u.voice = voice
        // AVSpeechUtterance の速さは 0〜1 の範囲で、ふつうは 0.5
        u.rate = Float(AVSpeechUtteranceMinimumSpeechRate + (AVSpeechUtteranceMaximumSpeechRate - AVSpeechUtteranceMinimumSpeechRate) * Float(rate))
        u.preUtteranceDelay = delay
        return u
    }
}
