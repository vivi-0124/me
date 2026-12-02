import { execFile } from "node:child_process";
import { readFile } from "node:fs/promises";
import { homedir } from "node:os";
import { join } from "node:path";
import { promisify } from "node:util";

export type Bookmark = {
  key: string;
  title: string;
  url: string;
  /** 例: "ブックマーク バー / 仕事" */
  folder: string;
  profileDir: string;
  profileName: string;
};

type Node = { type: "url" | "folder"; name: string; id: string; url?: string; children?: Node[] };

const CHROME_DIR = join(homedir(), "Library/Application Support/Google/Chrome");

async function listProfiles(): Promise<{ dir: string; name: string }[]> {
  try {
    const state = JSON.parse(await readFile(join(CHROME_DIR, "Local State"), "utf8"));
    const cache: Record<string, { name?: string }> = state?.profile?.info_cache ?? {};
    return Object.entries(cache).map(([dir, info]) => ({ dir, name: info.name ?? dir }));
  } catch (error) {
    // 読めない理由が権限なら、Default を試しても同じなのでそのまま伝える
    if (isPermissionError(error)) throw permissionError();
    return [{ dir: "Default", name: "Default" }];
  }
}

function isPermissionError(error: unknown) {
  const code = (error as NodeJS.ErrnoException)?.code;
  return code === "EPERM" || code === "EACCES";
}

function permissionError() {
  return new Error(
    "Raycast is not allowed to read Chrome's bookmarks. Turn on Raycast in System Settings → Privacy & Security → Full Disk Access, then quit and reopen Raycast.",
  );
}

function walk(node: Node, path: string[], out: Bookmark[], profile: { dir: string; name: string }) {
  if (node.type === "url" && node.url) {
    out.push({
      key: `${profile.dir}:${node.id}`,
      title: node.name,
      url: node.url,
      folder: path.join(" / "),
      profileDir: profile.dir,
      profileName: profile.name,
    });
    return;
  }
  for (const child of node.children ?? []) walk(child, [...path, node.name], out, profile);
}

export type BookmarkList = { bookmarks: Bookmark[]; profileCount: number };

export async function listBookmarks(): Promise<BookmarkList> {
  const profiles = await listProfiles();
  const bookmarks: Bookmark[] = [];
  let profileCount = 0;
  let firstError: unknown;
  for (const profile of profiles) {
    let data: { roots: Record<string, Node> };
    try {
      data = JSON.parse(await readFile(join(CHROME_DIR, profile.dir, "Bookmarks"), "utf8"));
    } catch (error) {
      // ブックマークがまだないプロファイルは飛ばす。それ以外の失敗は、全部失敗したときに伝える
      if ((error as NodeJS.ErrnoException)?.code !== "ENOENT") firstError ??= error;
      continue;
    }
    profileCount++;
    for (const root of Object.values(data.roots)) {
      if (root && typeof root === "object" && root.type === "folder") {
        for (const child of root.children ?? []) walk(child, [root.name], bookmarks, profile);
      }
    }
  }
  if (profileCount === 0 && firstError) {
    throw isPermissionError(firstError) ? permissionError() : firstError;
  }
  return { bookmarks, profileCount };
}

/** ブックマークのプロファイルで開く。Chrome が起動中なら既存のプロセスに新しいタブとして渡される */
export async function openInProfile(url: string, profileDir: string) {
  await promisify(execFile)("open", ["-na", "Google Chrome", "--args", `--profile-directory=${profileDir}`, url]);
}
