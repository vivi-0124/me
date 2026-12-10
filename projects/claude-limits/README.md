# Claude Limits

Claude Code の 5 時間リミットと週リミットの使用率を、Raycast のウィジェット（Gauges）で表示する。

## 仕組み

Claude Code の statusline に渡される `rate_limits` を、statusline スクリプトが `~/.claude/rate-limits.json` に書き出す。ウィジェットはこのファイルを読むだけで、ネットワークや認証情報には触れない。

```sh
echo "$input" | jq '{five_hour: .rate_limits.five_hour, seven_day: .rate_limits.seven_day, updated_at: (now | floor)}' > ~/.claude/rate-limits.json
```

Claude Code を使っていない間は値が更新されない。30 分以上古い値は薄く表示し、リセット時刻を過ぎた枠は 0% として表示する。
