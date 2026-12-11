import CryptoKit
import Foundation
import voicevox_core

/// アプリに入れた VOICEVOX（0.vvm: 四国めたん・ずんだもん・春日部つむぎ・雨晴はう）で日本語を読み上げる。
/// 辞書と声のファイルは Voicevox.bundle に入っている（fetch-voicevox.sh で取ってくる）。
final class VoicevoxEngine: @unchecked Sendable {
    static let shared = VoicevoxEngine()

    struct Style: Identifiable, Hashable {
        let id: UInt32
        let character: String
        let style: String
        var label: String { "\(character) \(style)" }
        /// 設定に保存するときの値（iPhone の声の identifier と区別する）
        var voiceID: String { "voicevox:\(id)" }
    }

    /// 0.vvm に入っている声
    static let styles: [Style] = [
        Style(id: 2, character: "四国めたん", style: "ノーマル"),
        Style(id: 0, character: "四国めたん", style: "あまあま"),
        Style(id: 6, character: "四国めたん", style: "ツンツン"),
        Style(id: 4, character: "四国めたん", style: "セクシー"),
        Style(id: 3, character: "ずんだもん", style: "ノーマル"),
        Style(id: 1, character: "ずんだもん", style: "あまあま"),
        Style(id: 7, character: "ずんだもん", style: "ツンツン"),
        Style(id: 5, character: "ずんだもん", style: "セクシー"),
        Style(id: 8, character: "春日部つむぎ", style: "ノーマル"),
        Style(id: 10, character: "雨晴はう", style: "ノーマル"),
    ]

    static func style(forVoiceID id: String) -> Style? {
        guard id.hasPrefix("voicevox:"), let n = UInt32(id.dropFirst("voicevox:".count)) else { return nil }
        return styles.first { $0.id == n }
    }

    /// クレジット表記（利用規約で必要）
    static let credit = "VOICEVOX:四国めたん / VOICEVOX:ずんだもん / VOICEVOX:春日部つむぎ / VOICEVOX:雨晴はう"

    struct Failure: Error, LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    private let lock = NSLock()
    private var synthesizer: OpaquePointer?

    private static var bundleURL: URL? { Bundle.main.url(forResource: "Voicevox", withExtension: "bundle") }
    static var isAvailable: Bool { bundleURL != nil }

    private static let cacheDir: URL = {
        let d = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("voicevox", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }()

    private func check(_ code: Int32) throws {
        guard code == 0 else {
            throw Failure(message: voicevox_error_result_to_message(code).map { String(cString: $0) } ?? "VOICEVOX error \(code)")
        }
    }

    /// 初回だけ、辞書と声を読み込む（数秒かかる）。呼ぶのは裏のスレッドから
    private func setUp() throws -> OpaquePointer {
        if let synthesizer { return synthesizer }
        guard let b = Self.bundleURL else { throw Failure(message: "VOICEVOX のファイルがアプリに入っていません") }
        var ort: OpaquePointer?
        try check(voicevox_onnxruntime_init_once(&ort))
        var jtalk: OpaquePointer?
        try check(voicevox_open_jtalk_rc_new(b.appendingPathComponent("open_jtalk_dic_utf_8-1.11").path, &jtalk))
        defer { voicevox_open_jtalk_rc_delete(jtalk) }
        var s: OpaquePointer?
        try check(voicevox_synthesizer_new(ort, jtalk, voicevox_make_default_initialize_options(), &s))
        var model: OpaquePointer?
        try check(voicevox_voice_model_file_open(b.appendingPathComponent("0.vvm").path, &model))
        defer { voicevox_voice_model_file_delete(model) }
        try check(voicevox_synthesizer_load_voice_model(s, model, voicevox_make_default_load_voice_model_options()))
        synthesizer = s
        return s!
    }

    /// 先に読み込んでおく（アプリ起動時など）
    func warmUp() {
        DispatchQueue.global(qos: .utility).async {
            self.lock.lock(); defer { self.lock.unlock() }
            _ = try? self.setUp()
        }
    }

    /// 読み上げた WAV を返す。同じ文・声・速さは保存したものを使う。
    /// speed は 1.0 がふつう
    func wav(_ text: String, style: UInt32, speed: Double) async throws -> URL {
        let key = SHA256.hash(data: Data("\(style)|\(String(format: "%.2f", speed))|\(text)".utf8))
            .map { String(format: "%02x", $0) }.joined()
        let url = Self.cacheDir.appendingPathComponent("\(key).wav")
        if FileManager.default.fileExists(atPath: url.path) { return url }
        return try await withCheckedThrowingContinuation { cont in
            DispatchQueue.global(qos: .userInitiated).async {
                self.lock.lock(); defer { self.lock.unlock() }
                do {
                    let s = try self.setUp()
                    var json: UnsafeMutablePointer<CChar>?
                    try self.check(voicevox_synthesizer_create_audio_query(s, text, style, &json))
                    guard let json else { throw Failure(message: "読み上げの準備に失敗しました") }
                    var query = (try? JSONSerialization.jsonObject(with: Data(String(cString: json).utf8))) as? [String: Any] ?? [:]
                    voicevox_string_free(json)
                    query["speedScale"] = speed
                    let data = try JSONSerialization.data(withJSONObject: query)
                    var length: UInt = 0
                    var wav: UnsafeMutablePointer<UInt8>?
                    try String(decoding: data, as: UTF8.self).withCString { q in
                        try self.check(voicevox_synthesizer_synthesis(s, q, style, voicevox_make_default_synthesis_options(), &length, &wav))
                    }
                    guard let wav else { throw Failure(message: "読み上げに失敗しました") }
                    let out = Data(bytes: wav, count: Int(length))
                    voicevox_bytes_free(wav)
                    try out.write(to: url, options: .atomic)
                    cont.resume(returning: url)
                } catch {
                    cont.resume(throwing: error)
                }
            }
        }
    }
}
