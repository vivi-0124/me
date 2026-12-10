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
final class Speaker: ObservableObject {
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
    /// 選んだ声の identifier。空なら自動（入っている中でいちばん質の高い声）
    @Published var enVoiceID: String { didSet { UserDefaults.standard.set(enVoiceID, forKey: Keys.enVoice) } }
    @Published var jaVoiceID: String { didSet { UserDefaults.standard.set(jaVoiceID, forKey: Keys.jaVoice) } }

    private let synth = AVSpeechSynthesizer()
    private var last: WordCard?

    init() {
        let d = UserDefaults.standard
        enabled = d.object(forKey: Keys.enabled) as? Bool ?? true
        rate = d.object(forKey: Keys.rate) as? Double ?? 0.45
        gap = d.object(forKey: Keys.gap) as? Double ?? 2
        repeats = d.object(forKey: Keys.repeats) as? Int ?? 1
        enVoiceID = d.string(forKey: Keys.enVoice) ?? ""
        jaVoiceID = d.string(forKey: Keys.jaVoice) ?? ""
    }

    func play(_ card: WordCard?) {
        stop()
        last = card
        guard enabled, let card else { return }
        // マナーモードでも鳴らす。ほかの音楽は小さくする
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio, options: [.duckOthers])
        try? AVAudioSession.sharedInstance().setActive(true)
        for i in 0..<max(1, repeats) {
            synth.speak(utterance(card.word, voice: voice(.en), delay: i == 0 ? 0.15 : 0.6))
        }
        if !card.meaning.isEmpty {
            synth.speak(utterance(card.meaning, voice: voice(.ja), delay: gap))
        }
    }

    /// 設定で声を選んだときの試し聞き（読み上げがオフでも鳴らす）
    func preview(_ lang: VoiceLang) {
        stop()
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio, options: [.duckOthers])
        try? AVAudioSession.sharedInstance().setActive(true)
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

    /// 例: 「Ava（プレミアム・アメリカ）」
    static func label(_ v: AVSpeechSynthesisVoice) -> String {
        let q: String = switch v.quality {
        case .premium: "プレミアム"
        case .enhanced: "拡張"
        default: "標準"
        }
        let regions = ["en-US": "アメリカ", "en-GB": "イギリス", "en-AU": "オーストラリア", "en-IN": "インド",
                       "en-IE": "アイルランド", "en-ZA": "南アフリカ", "en-NZ": "ニュージーランド", "en-CA": "カナダ", "en-SG": "シンガポール"]
        let r = regions[v.language].map { "・\($0)" } ?? ""
        return "\(v.name)（\(q)\(r)）"
    }

    private func voice(_ lang: VoiceLang) -> AVSpeechSynthesisVoice? {
        let id = lang == .en ? enVoiceID : jaVoiceID
        if !id.isEmpty, let v = AVSpeechSynthesisVoice(identifier: id) { return v }
        return Speaker.bestVoice(lang == .en ? "en-US" : "ja-JP")
    }

    func replay() { play(last) }

    func stop() {
        if synth.isSpeaking { synth.stopSpeaking(at: .immediate) }
    }

    private func utterance(_ text: String, voice: AVSpeechSynthesisVoice?, delay: Double) -> AVSpeechUtterance {
        // 「～を許可する」「as if ～」の ～ を「から」などと読まないように、読み上げるときだけ外す
        let spoken = text.replacingOccurrences(of: "[～〜~]", with: " ", options: .regularExpression)
        let u = AVSpeechUtterance(string: spoken)
        u.voice = voice
        // AVSpeechUtterance の速さは 0〜1 の範囲で、ふつうは 0.5
        u.rate = Float(AVSpeechUtteranceMinimumSpeechRate + (AVSpeechUtteranceMaximumSpeechRate - AVSpeechUtteranceMinimumSpeechRate) * Float(rate))
        u.preUtteranceDelay = delay
        return u
    }

    /// 端末に入っている声のうち、いちばん質の高いもの（設定アプリで「拡張」「プレミアム」を入れると良くなる）
    private static func bestVoice(_ lang: String) -> AVSpeechSynthesisVoice? {
        AVSpeechSynthesisVoice.speechVoices()
            .filter { $0.language == lang }
            .max { $0.quality.rawValue < $1.quality.rawValue }
            ?? AVSpeechSynthesisVoice(language: lang)
    }
}
