import SwiftUI
import UIKit

/// 仕分け先の方向（左・上・右）。下は仕分け先ではなく、仕分け元に戻す（`Target.back`）。
enum Dir: String, CaseIterable, Codable, Identifiable {
    case left, up, right

    var id: String { rawValue }

    var arrow: String {
        switch self {
        case .left: "←"
        case .up: "↑"
        case .right: "→"
        }
    }

    var label: String {
        switch self {
        case .left: "左"
        case .up: "上"
        case .right: "右"
        }
    }

    var defaultName: String {
        switch self {
        case .left: "分からない"
        case .up: "考えれば分かる"
        case .right: "0.5秒で分かる"
        }
    }

    var defaultColor: String {
        switch self {
        case .left: "#ff5a5f"
        case .up: "#ffc53d"
        case .right: "#3ddcc8"
        }
    }

    /// 色のにじみを出す起点
    var unitPoint: UnitPoint {
        switch self {
        case .left: .leading
        case .up: .top
        case .right: .trailing
        }
    }
}

/// カードを送る先。`.dest` は左・上・右のアルバム。
/// 下スワイプは、仕分け元が固定アルバムなら `.down`（始めるときに選んだアルバムへ移す）、
/// それ以外なら `.back`（仕分け元に残して山の最後に回す）。
enum Target: Equatable {
    case dest(Dir)
    case back
    case down

    static let backTitle = "仕分け元に戻す"
    static let backColor = Color(hex: "#8e8e93")

    var unitPoint: UnitPoint {
        switch self {
        case .dest(let d): d.unitPoint
        case .back, .down: .bottom
        }
    }
}

/// めくる順
enum SortOrder: String, CaseIterable, Identifiable {
    case date, name, shuffle

    var id: String { rawValue }

    var label: String {
        switch self {
        case .date: "撮影日"
        case .name: "名前"
        case .shuffle: "シャッフル"
        }
    }
}

/// 方向ごとの割り当て。アルバムは写真アプリの localIdentifier で持つ。
struct Slot: Codable, Equatable {
    var albumID: String?
    /// アルバムが写真アプリで消されたとき、同じ名前で作り直すために覚えておく
    var title: String?
    var colorHex: String
}

/// 1 回のスワイプで写真アプリに何をしたか。戻すときに逆の操作をする。
struct Move: Codable, Equatable {
    var assetID: String
    /// nil は下スワイプ
    var dir: Dir?
    var destID: String
    var addedToDest: Bool
    var removedFromSource: Bool
    /// 下スワイプで、選んだアルバムへ移したとき true。nil / false で dir も nil なら山の最後に回した
    var toDown: Bool?

    var target: Target {
        if let dir { return .dest(dir) }
        return toDown == true ? .down : .back
    }
}

/// 仕分けの途中経過。UserDefaults に保存して続きから再開する。
struct SessionState: Codable, Equatable {
    var sourceID: String
    var sourceTitle: String
    var remaining: [String]
    var total: Int
    var history: [Move] = []
    var counts: [String: Int] = [:]
    /// 下スワイプで写真を移すアルバム。仕分け元が固定アルバムのときだけ、始めるときに選ぶ
    var downID: String?
    var downTitle: String?

    static let downKey = "down"
    func count(_ d: Dir) -> Int { counts[d.rawValue] ?? 0 }
    var downCount: Int { counts[Self.downKey] ?? 0 }
    var isFinished: Bool { remaining.isEmpty }
}

struct AlbumInfo: Identifiable, Hashable {
    let id: String
    let title: String
    let count: Int
    let canAdd: Bool
    let canRemove: Bool
    let isSmart: Bool
}

// MARK: - Color

extension Color {
    static let bg = Color(hex: "#0b0b10")
    static let panel = Color(hex: "#17171f")
    static let sub = Color(hex: "#9a9aab")

    init(hex: String) {
        var s = hex.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("#") { s.removeFirst() }
        var v: UInt64 = 0
        Scanner(string: s).scanHexInt64(&v)
        self.init(
            red: Double((v >> 16) & 0xff) / 255,
            green: Double((v >> 8) & 0xff) / 255,
            blue: Double(v & 0xff) / 255
        )
    }

    var hex: String {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(self).getRed(&r, green: &g, blue: &b, alpha: &a)
        let c = { (x: CGFloat) in Int((min(max(x, 0), 1) * 255).rounded()) }
        return String(format: "#%02x%02x%02x", c(r), c(g), c(b))
    }
}

let colorPresets = ["#ff5a5f", "#ff9f43", "#ffc53d", "#7bd88f", "#3ddcc8", "#4dabff", "#9b7bff", "#ff7ac6", "#8e8e93"]

// MARK: - Haptics

@MainActor
enum Haptics {
    private static let light = UIImpactFeedbackGenerator(style: .light)
    private static let medium = UIImpactFeedbackGenerator(style: .medium)
    private static let notify = UINotificationFeedbackGenerator()

    static func prepare() { light.prepare(); medium.prepare() }
    static func tick() { light.impactOccurred(intensity: 0.7) }
    static func commit() { medium.impactOccurred() }
    static func success() { notify.notificationOccurred(.success) }
}
