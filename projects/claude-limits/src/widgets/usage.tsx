import { Action, ActionPanel, Color, getPreferenceValues, Widget } from "@raycast/api";
import { readFileSync } from "node:fs";
import { homedir } from "node:os";
import { useEffect, useState } from "react";

type Limit = { used_percentage?: number; resets_at?: number } | null;
type Snapshot = { five_hour?: Limit; seven_day?: Limit; updated_at?: number };

// 表示中のカードは interval で更新されないので、自分で読み直す
const RELOAD_MS = 30_000;
// これより古いデータは薄く表示する（Claude Code を使っていない間は statusline が更新しない）
const STALE_SEC = 30 * 60;

function expandHome(path: string): string {
  return path.startsWith("~/") ? `${homedir()}${path.slice(1)}` : path;
}

function readSnapshot(): { data?: Snapshot; error?: string } {
  const { dataFile } = getPreferenceValues<{ dataFile?: string }>();
  const path = expandHome(dataFile?.trim() || "~/.claude/rate-limits.json");
  try {
    return { data: JSON.parse(readFileSync(path, "utf8")) as Snapshot };
  } catch (e) {
    const missing = (e as NodeJS.ErrnoException).code === "ENOENT";
    return { error: missing ? "Claude Code を一度使うと表示されます" : `${path} を読めません` };
  }
}

function formatAgo(sec: number): string {
  if (sec < 60) return "今";
  if (sec < 3600) return `${Math.floor(sec / 60)}分前`;
  if (sec < 86400) return `${Math.floor(sec / 3600)}時間前`;
  return `${Math.floor(sec / 86400)}日前`;
}

function formatReset(epoch: number, now: number): string {
  const left = epoch - now;
  if (left <= 0) return "リセット済み";
  const h = Math.floor(left / 3600);
  const m = Math.floor((left % 3600) / 60);
  if (h >= 24) {
    const d = new Date(epoch * 1000);
    return `${d.getMonth() + 1}/${d.getDate()} ${d.getHours()}:${String(d.getMinutes()).padStart(2, "0")} にリセット`;
  }
  return h > 0 ? `あと ${h}時間${m}分でリセット` : `あと ${m}分でリセット`;
}

function colorFor(pct: number): Color | undefined {
  if (pct >= 90) return Color.Red;
  if (pct >= 70) return Color.Orange;
  return undefined;
}

function gauge(id: string, title: string, limit: Limit | undefined, now: number, updatedAt: number | undefined) {
  if (!limit || typeof limit.used_percentage !== "number") {
    return <Widget.Gauges.Item id={id} key={id} title={title} value="—" subtitle="データなし" />;
  }
  // リセット時刻を過ぎていれば、使用率は 0 に戻っている
  const reset = limit.resets_at !== undefined && limit.resets_at <= now;
  const pct = reset ? 0 : limit.used_percentage;
  const age = updatedAt ? now - updatedAt : undefined;
  const stale = !reset && age !== undefined && age > STALE_SEC;
  return (
    <Widget.Gauges.Item
      id={id}
      key={id}
      title={title}
      value={`${Math.round(pct)}%`}
      fraction={Math.min(Math.max(pct / 100, 0), 1)}
      subtitle={limit.resets_at ? formatReset(limit.resets_at, now) : undefined}
      color={colorFor(pct)}
      isStale={stale}
      tooltip={age !== undefined ? `${formatAgo(age)}に更新` : undefined}
    />
  );
}

export default function Usage() {
  const [snapshot, setSnapshot] = useState(readSnapshot);

  useEffect(() => {
    const timer = setInterval(() => setSnapshot(readSnapshot()), RELOAD_MS);
    return () => clearInterval(timer);
  }, []);

  const now = Math.floor(Date.now() / 1000);
  const { data, error } = snapshot;

  return (
    <Widget.Gauges
      isLoading={false}
      actions={
        <ActionPanel>
          <Action.OpenInBrowser title="Open Usage Page" url="https://claude.ai/settings/usage" />
          <Action title="Reload" onAction={() => setSnapshot(readSnapshot())} />
        </ActionPanel>
      }
    >
      {data ? gauge("five-hour", "5時間", data.five_hour, now, data.updated_at) : null}
      {data ? gauge("seven-day", "週", data.seven_day, now, data.updated_at) : null}
      <Widget.EmptyState title="Claude Usage" subtitle={error ?? "データなし"} />
    </Widget.Gauges>
  );
}
