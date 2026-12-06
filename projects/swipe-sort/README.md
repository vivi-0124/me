# Swipe Sort

写真をスワイプで仕分けるブラウザアプリ（PWA）。ビルド不要、`index.html` だけで動く。

- 左・上・右・下の 4 方向それぞれを「仕分け / あとで / なし」に設定できる
- 方向ごとの名前と色は ⚙ から変更（初期値: 左=分からない、上=考えれば分かる、右=0.5秒で分かる、下=あとで）
- 「あとで」は写真を山の一番下へ回す
- 写真は端末のブラウザ内（IndexedDB）にだけ保存。外へは送らない
- 結果画面からグループごとに共有シート経由で保存・共有できる
- PC では矢印キーで仕分け、⌘Z で戻す

## ローカルで動かす

```sh
cd projects/swipe-sort
python3 -m http.server 8765
# http://localhost:8765 を開く
```

公開先: https://vivi-0124.github.io/me/projects/swipe-sort/ （GitHub Pages、main を push すると更新）

iPhone では Safari で開き、共有メニューから「ホーム画面に追加」する。
