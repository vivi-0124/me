// 右下のステータスバーに `pmset -a disablesleep` の on/off トグルを出す。
// disablesleep 1 は蓋を閉じてもスリープしない（caffeinate では防げない）。
import type { OrcaWorkerApi } from 'orca/worker'
import { execFile } from 'node:child_process'
import { promisify } from 'node:util'

const run = promisify(execFile)
const ITEM = 'disable-sleep'
const POLL_MS = 10_000

async function isDisabled(): Promise<boolean> {
  const { stdout } = await run('/usr/bin/pmset', ['-g'])
  return /SleepDisabled\s+1/.test(stdout)
}

// sudoers に NOPASSWD があれば無音で、なければ macOS のパスワードダイアログで実行する。
async function setDisabled(on: boolean): Promise<void> {
  const value = on ? '1' : '0'
  try {
    await run('/usr/bin/sudo', ['-n', '/usr/bin/pmset', '-a', 'disablesleep', value])
  } catch {
    await run('/usr/bin/osascript', [
      '-e',
      `do shell script "/usr/bin/pmset -a disablesleep ${value}" with administrator privileges`
    ])
  }
}

async function render(orca: OrcaWorkerApi): Promise<boolean> {
  const on = await isDisabled()
  await orca.host.call('statusBar.update', {
    id: ITEM,
    text: on ? 'No Sleep' : 'Sleep',
    icon: on ? 'zap' : 'pause',
    tone: on ? 'warning' : 'neutral',
    tooltip: on
      ? 'disablesleep 1: 蓋を閉じてもスリープしません（クリックで解除）'
      : 'disablesleep 0: 通常どおりスリープします（クリックで無効化）'
  })
  return on
}

export default function activate(orca: OrcaWorkerApi): void {
  orca.commands.register('disable-sleep.toggle', async () => {
    const next = !(await isDisabled())
    await setDisabled(next)
    const on = await render(orca)
    return on ? 'スリープ無効 (disablesleep 1)' : 'スリープ有効 (disablesleep 0)'
  })

  const refresh = () => render(orca).catch((e) => orca.log(`render failed: ${e}`))
  void refresh()
  setInterval(refresh, POLL_MS)
}
