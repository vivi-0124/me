import Photos
import SwiftUI

@main
struct SwipeSortApp: App {
    @StateObject private var store = Store()
    @StateObject private var speaker = Speaker()
    @StateObject private var library = WordLibrary()

    var body: some Scene {
        WindowGroup {
            MainTabs()
                .environmentObject(store)
                .environmentObject(speaker)
                .environmentObject(library)
                .preferredColorScheme(.dark)
                .tint(.white)
        }
    }
}

/// 下のタブで、単語帳と写真を切り替える
struct MainTabs: View {
    @AppStorage("tab.v1") private var tab = "words"

    var body: some View {
        TabView(selection: $tab) {
            WordHomeView()
                .tabItem { Label("単語帳", systemImage: "character.book.closed") }
                .tag("words")
            RootView()
                .tabItem { Label("写真", systemImage: "photo.on.rectangle") }
                .tag("photos")
        }
        .toast()
    }
}

/// 写真のタブ。写真へのアクセスを確かめてからアルバムを出す
struct RootView: View {
    @EnvironmentObject private var store: Store
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        Group {
            switch store.auth {
            case .authorized:
                if store.ready {
                    HomeView()
                } else {
                    ProgressView("アルバムを準備しています…")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(Color.bg)
                }
            case .notDetermined:
                PermissionView(denied: false)
            default:
                PermissionView(denied: true)
            }
        }
        .task { await store.setup() }
        .onChange(of: scenePhase) { _, phase in
            // 設定アプリで許可を変えて戻ってきたとき
            if phase == .active, !store.ready { Task { await store.setup() } }
        }
    }
}

struct PermissionView: View {
    let denied: Bool
    @EnvironmentObject private var store: Store

    var body: some View {
        VStack(spacing: 20) {
            Spacer()
            Legend()
            Text("スワイプで仕分け")
                .font(.system(size: 30, weight: .heavy))
            Text(denied
                 ? "写真へのアクセスが「フルアクセス」になっていません。\n設定アプリで「写真」を「フルアクセス」にしてください。"
                 : "写真アプリのアルバムを読み込んで、\nスワイプした方向のアルバムへ移します。\n写真そのものは消しません。")
                .font(.subheadline)
                .foregroundStyle(Color.sub)
                .multilineTextAlignment(.center)
                .lineSpacing(4)
            Button {
                if denied {
                    if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                } else {
                    Task { await store.requestAccess() }
                }
            } label: {
                Text(denied ? "設定を開く" : "写真へのアクセスを許可")
                    .font(.headline)
                    .foregroundStyle(Color.bg)
                    .padding(.horizontal, 28)
                    .frame(height: 56)
                    .background(Capsule().fill(.white))
            }
            .buttonStyle(PressStyle())
            Spacer()
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.bg)
    }
}

/// 4 方向の色見本（左・上・右は仕分け先、下は元に戻す）
struct Legend: View {
    @EnvironmentObject private var store: Store

    var body: some View {
        Grid(horizontalSpacing: 6, verticalSpacing: 6) {
            GridRow {
                Color.clear.frame(width: 72, height: 64)
                cell(.up)
                Color.clear.frame(width: 72, height: 64)
            }
            GridRow {
                cell(.left)
                RoundedRectangle(cornerRadius: 14).fill(Color.panel)
                    .frame(width: 72, height: 64)
                    .overlay(Text("✋").font(.title2))
                cell(.right)
            }
            GridRow {
                Color.clear.frame(width: 72, height: 64)
                cell(arrow: "↓", title: "元に戻す", color: Target.backColor)
                Color.clear.frame(width: 72, height: 64)
            }
        }
    }

    private func cell(_ d: Dir) -> some View {
        cell(arrow: d.arrow, title: store.title(for: d), color: store.color(for: d))
    }

    private func cell(arrow: String, title: String, color: Color) -> some View {
        RoundedRectangle(cornerRadius: 14)
            .fill(color)
            .frame(width: 72, height: 64)
            .overlay(
                VStack(spacing: 2) {
                    Text(arrow)
                    Text(title).lineLimit(2).minimumScaleFactor(0.7)
                }
                .font(.system(size: 11, weight: .heavy))
                .foregroundStyle(.black)
                .multilineTextAlignment(.center)
                .padding(4)
            )
    }
}

/// 押したときに少し縮むボタン
struct PressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.94 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.6), value: configuration.isPressed)
    }
}

// MARK: - トースト

private struct ToastModifier: ViewModifier {
    @EnvironmentObject private var store: Store
    @EnvironmentObject private var lib: WordLibrary

    func body(content: Content) -> some View {
        let message = store.message ?? lib.message
        return content.overlay(alignment: .top) {
            if let msg = message {
                Text(msg)
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(Color.bg)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 10)
                    .background(Capsule().fill(.white))
                    .padding(.top, 8)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .task(id: msg) {
                        try? await Task.sleep(for: .seconds(2))
                        withAnimation { store.message = nil; lib.message = nil }
                    }
            }
        }
        .animation(.spring(response: 0.35, dampingFraction: 0.8), value: message)
    }
}

extension View {
    func toast() -> some View { modifier(ToastModifier()) }
}
