# Chrome Tab Manager Changelog

## [Chrome Tab Manager に改名] - 2026-12-03

- 機能が増えたので、名前を `Chrome Tab Switcher` から `Chrome Tab Manager` に変えた（Store では新しい拡張機能になる）
- アイコンを、タブ付きのウィンドウと一覧の絵に変えた

## [タブの保管・整理とブックマーク検索] - 2026-12-02

- `Search Chrome Bookmarks` を追加した。全プロファイルのブックマークを検索し、開いているタブがあればそこへ切り替える
  - フルディスクアクセスがなくても、いま使っているプロファイルの分は Chrome から読んで表示する。⌘⇧A で許可の設定を開ける
- `Search Saved Tabs` を追加した。保管したタブを 1 枚ずつ、またはまとめて新しいウィンドウで開き直せる
- `Close Duplicate Tabs` を追加した。全ウィンドウで同じ URL のタブを 1 枚にする（`#` 以降の違いは無視）
- `Search Chrome Tabs` の ⌘K に次を追加した。対象は選んだタブとそのウィンドウ
  - `Save and Close Tab`（⌘S）/ `Close Tab`（⌃X）
  - `Save and Close Window`（⌘⇧S）: ウィンドウのタブを保管して閉じる
  - `Close Other Tabs`（⌃⇧X）: ほかのタブを保管してから閉じる
  - `Open Saved Tabs`（⌘⇧T）

## [デモ GIF をズーム版に更新] - 2026-11-07

- README のデモ GIF を、ズームを入れたものに差し替えた

## [公開版にそろえた] - 2026-11-07

- 名前を `Chrome Tab Search` から `Chrome Tab Switcher` に変えた（Store では新しい拡張機能になる）
- 説明文、README、スクリーンショット、デモ GIF を公開版と同じにした
- ウィンドウの読み取りエラーや検索結果 0 件の表示など、公開版の最新の修正を反映した

## [公開版の修正を反映] - 2026-11-07

- 最小化されたウィンドウのタブを選んだときに、ウィンドウを復元するようにした
- 読み込みに失敗したときに、エラーと Retry を画面に表示するようにした
- 読み取り中にタブが変わっても、タイトルと ID がずれないようにした
- 読み込めなかったウィンドウがあるときに、警告を出して Retry できるようにした
- 画面の文言を英語にした
- アイコンを新しくした

## [Initial Version] - 2026-11-06

- Chrome のタブをウィンドウ横断で検索して切り替える `Search Chrome Tabs` を追加した
