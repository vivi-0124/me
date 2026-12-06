// 右下のステータスバーに `pmset -a disablesleep` の on/off トグルを出す。
// disablesleep 1 は蓋を閉じてもスリープしない（caffeinate では防げない）。
import type { OrcaWorkerApi } from 'orca/worker'
import { execFile } from 'node:child_process'
import { promisify } from 'node:util'
import { userInfo } from 'node:os'

const run = promisify(execFile)
const ITEM = 'disable-sleep'
const POLL_MS = 10_000

async function isDisabled(): Promise<boolean> {
  const { stdout } = await run('/usr/bin/pmset', ['-g'])
  return /SleepDisabled\s+1/.test(stdout)
}

const SUDOERS = '/etc/sudoers.d/orca-disable-sleep'

// 初回だけ管理者パスワードを聞き、pmset の 2 コマンドだけを NOPASSWD にする sudoers を入れる。
// visudo -c で検証してから置くので、壊れた sudoers は入らない。
async function installSudoers(): Promise<void> {
  const user = userInfo().username
  if (!/^[A-Za-z0-9._-]+$/.test(user)) throw new Error(`unexpected user name: ${user}`)
  const rule = `${user} ALL=(root) NOPASSWD: /usr/bin/pmset -a disablesleep 0, /usr/bin/pmset -a disablesleep 1`
  const script = [
    't=$(/usr/bin/mktemp)',
    `echo '${rule}' > $t`,
    `/usr/sbin/visudo -cf $t && /usr/bin/install -m 440 -o root -g wheel $t ${SUDOERS}`,
    'r=$?; /bin/rm -f $t; exit $r'
  ].join('; ')
  await run('/usr/bin/osascript', ['-e', `do shell script "${script}" with administrator privileges`])
}

async function sudoPmset(value: string): Promise<void> {
  await run('/usr/bin/sudo', ['-n', '/usr/bin/pmset', '-a', 'disablesleep', value])
}

async function setDisabled(on: boolean): Promise<void> {
  const value = on ? '1' : '0'
  try {
    await sudoPmset(value)
  } catch {
    await installSudoers()
    await sudoPmset(value)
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
