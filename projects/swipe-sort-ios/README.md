# Swipe Sort（iOS）

写真アプリのアルバムを、スワイプで 3 つのアルバムに仕分ける iPhone アプリ（SwiftUI + PhotoKit）。
Web 版は `../swipe-sort/`。

## できること

- 仕分け元は写真アプリのアルバムから選ぶ（「最近の項目」「よく使う項目」も選べる）
- 左・上・右に写真アプリのアルバムを 1 つずつ割り当てる。初回起動で「分からない」「考えれば分かる」「0.5秒で分かる」を作る（同じ名前のアルバムがあればそれを使う）
- スワイプすると、写真アプリ側で「仕分け元のアルバムから外して、仕分け先のアルバムに入れる」。写真そのものは消さない
  - 「最近の項目」など外せないアルバムが仕分け元のときは、入れるだけ
- 下にスワイプすると、写真は仕分け元のアルバムに残したまま、今回の山の最後に回る（あとでもう一度出てくる）。写真アプリは触らない
- 仕分けたアルバムをまた仕分け元にして繰り返せる（暗記カードの要領）
- 1 つ戻す（写真アプリ側も元に戻す）、シャッフル、途中で閉じても続きから再開
- ⚙ で、方向ごとのアルバム・アルバム名（写真アプリ側の名前も変わる）・色を変えられる
- 写真アプリでアルバムを消しても、次に起動したとき同じ名前で作り直す

## iPhone に入れる（無料の Apple ID）

1. `SwipeSort.xcodeproj` を Xcode で開く
   - 「追加のコンポーネントをインストール」と出たら入れる。出ないのに iPhone が選べないときは、ターミナルで `xcodebuild -runFirstLaunch` を実行する
2. Xcode → Settings → Accounts に Apple ID を追加する（済みなら不要）
3. 左のツリーで SwipeSort → TARGETS の SwipeSort → Signing & Capabilities を開き、Team で「（自分の名前）(Personal Team)」を選ぶ
   - 「Bundle Identifier が使えない」と出たら、`com.vivi0124.swipesort` の末尾を変える（例: `com.vivi0124.swipesort2`）
4. iPhone を USB でつなぎ、iPhone に出る「このコンピュータを信頼」を許可する
5. iPhone の「設定 → プライバシーとセキュリティ → デベロッパモード」をオンにして再起動する（項目は一度 Xcode につないだあとに出る）
6. Xcode 上部の実行先に自分の iPhone を選んで ▶
7. iPhone で「設定 → 一般 → VPN とデバイス管理」を開き、自分の Apple ID の開発元を「信頼」する。もう一度 ▶ かアイコンをタップで起動する
8. 初回起動で写真へのアクセスを聞かれたら「フルアクセスを許可」を選ぶ

無料の Apple ID で入れたアプリは **7 日で起動できなくなる**。そのときは iPhone をつないで ▶ をもう一度押せば、さらに 7 日使える（仕分けの途中経過は消えない）。

## 構成

| ファイル | 中身 |
| --- | --- |
| `SwipeSort/Store.swift` | PhotoKit でのアルバム取得・作成・出し入れ、途中経過の保存（UserDefaults） |
| `SwipeSort/SortView.swift` | カードの山、ドラッグとはじき（左・上・右・下）、端のラベル、終わった画面 |
| `SwipeSort/CardView.swift` | 写真の読み込み（`PHCachingImageManager`）、紙吹雪 |
| `SwipeSort/HomeView.swift` | 仕分け元のアルバムを選ぶ画面 |
| `SwipeSort/SettingsView.swift` | 方向ごとのアルバム・名前・色 |

Xcode 16 以降のフォルダ同期方式なので、`SwipeSort/` に Swift ファイルを足すだけでビルド対象に入る。
