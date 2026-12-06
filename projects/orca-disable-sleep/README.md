# Disable Sleep (Orca plugin)

Orca 右下のステータスバーに `sudo pmset -a disablesleep 0/1` のトグルを出す。

- `⚡ No Sleep`（黄）: disablesleep 1。蓋を閉じてもスリープしない
- `⏸ Sleep`: disablesleep 0。通常どおり
- 状態は 10 秒ごとに `pmset -g` から読み直す（ターミナルで変えても追従）

## インストール

```sh
orca plugin install https://github.com/vivi-0124/orca-disable-sleep
```

Orca 1.4.248 以上、macOS のみ。

## パスワード

初回のクリックだけ macOS の管理者パスワードを聞く。そのとき `/etc/sudoers.d/orca-disable-sleep` に
`pmset -a disablesleep 0` と `1` だけを NOPASSWD にするルールを入れる（`visudo -c` で検証済みのものだけ置く）。
2 回目以降はパスワードなしで切り替わる。

元に戻す: `sudo rm /etc/sudoers.d/orca-disable-sleep`
