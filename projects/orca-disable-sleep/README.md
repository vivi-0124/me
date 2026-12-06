# Disable Sleep (Orca plugin)

Orca 右下のステータスバーに `sudo pmset -a disablesleep 0/1` のトグルを出す。

- `⚡ No Sleep`（黄）: disablesleep 1。蓋を閉じてもスリープしない
- `⏸ Sleep`: disablesleep 0。通常どおり
- 状態は 10 秒ごとに `pmset -g` から読み直す（ターミナルで変えても追従）

## 読み込み

```sh
orca plugin dev load . --approve <fingerprint>
```

## パスワードを聞かれないようにする（任意）

なければクリックのたびに macOS の管理者パスワードダイアログが出る。

```sh
echo "$USER ALL=(root) NOPASSWD: /usr/bin/pmset -a disablesleep *" | sudo tee /etc/sudoers.d/pmset-disablesleep
sudo chmod 440 /etc/sudoers.d/pmset-disablesleep
```
