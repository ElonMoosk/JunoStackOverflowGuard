# Juno StackOverflowGuard（朱诺设计器栈溢出自动恢复守护）

[中文](#中文) | [English](#english)

> 本 README 为中英双语单文件：先完整中文，再完整 English，逐节对应、内容等价。
> This README is bilingual: complete Chinese first, then complete English, section by section.

## 中文

### 它做什么

**Juno StackOverflowGuard** 常驻后台（隐藏窗口），盯着朱诺（Juno: New Origins / SimpleRockets 2）的 `Player.log` / `Player-prev.log`。一旦发现**栈溢出闪退**的日志特征（行首的 `StackOverflowException:` 或 `The requested operation caused a stack overflow`）并且游戏进程已经退出，就自动把**设计器载具**（editor craft，即 `UserData/CraftDesigns/<editorCraftId>.xml`）换成内置的 **stock Wasp 3.1**，这样下次打开游戏/设计器时就不会再因为巨大 ISD 载入而闪退。

> 只在“崩溃已经发生、游戏已退出”后动手；**不会**在游戏运行时改任何文件，也**不会**预防崩溃本身。
> 换之前一定先备份当前 editor craft；**不碰** ISD live craft、其它 craft、GameState.xml、Settings.xml。

### 装了什么（都在本文件夹）

| 文件 | 作用 |
|---|---|
| `StackOverflowGuard.ps1` | 守护主脚本（PowerShell 5.1） |
| `StackOverflowGuard.config.json` | 配置（轮询间隔、崩溃关键字、payload 哈希、备份数量等） |
| `Wasp 3.1.xml` | 恢复用的 stock Wasp 3.1 载具（256,225 字节，sha256 `6e7a529235924e94405e657bee16827d4c2a9decf3095133a3010270bf6bd012`，原样未改） |
| `StartGuard.vbs` | 隐藏启动器（无控制台窗口） |
| `install.ps1` | 安装/重装：复制文件、写开机自启、启动守护（**不会**停旧守护，见下） |
| `uninstall.ps1` / `uninstall.cmd` | 停止守护、移除开机自启（`-Purge` 连文件夹/备份一起删） |
| `README.md` | 本说明（中英双语单文件） |
| `guard.log` | 运行日志（只记事件：启动、检测到崩溃、备份、替换、已处理、错误） |
| `state.json` | 已处理过的崩溃日志签名（内容哈希），避免同一场崩溃重复处理 |
| `backups/` | **被换下来的设计器载具备份**（`editor-crashed-<时间>-<sha前8位>.xml` + 同名 `.json` 说明） |

> 一键安装器 `JunoStackOverflowGuard-Setup.exe` **不在**本文件夹里：它是独立的单文件 exe，可单独保存/转发（见下一节），删掉它不影响已装好的守护。

开机自启：`%APPDATA%\Microsoft\Windows\Start Menu\Programs\Startup\JunoStackOverflowGuard.vbs`（只负责在登录时隐藏启动本文件夹里的 `StartGuard.vbs`；删掉它或运行 `uninstall.ps1` 即可关闭自启）。

### 一键安装 / 修复 / 升级（推荐）

**一键安装器**是单文件 `JunoStackOverflowGuard-Setup.exe`，位于交付目录 `work/juno-stack-guard/installer/dist/JunoStackOverflowGuard-Setup.exe`（若已复制到桌面或其他位置，双击那一份即可；它不放进守护文件夹，可单独保存/转发）。**双击 = 安装 / 升级 / 修复一步完成**：校验内嵌的 8 个文件 → 停掉本目录旧守护 → 覆盖写入 → 保留备份与记录 → 重写开机自启 → 启动隐藏守护 → 用 `-Status` 确认 `RUNNING` 且 `payload OK` → 弹窗报结果。不需要管理员权限，也不会改动游戏数据。

**双击时具体发生什么**

1. **定位用户数据目录**：默认 `%USERPROFILE%\AppData\LocalLow\Jundroo\SimpleRockets 2`；目录不存在就报错（未显式指定 `--install-dir` 时；提示先启动一次游戏或传 `--user-data=<目录>`），**不会**新建用户数据目录，也不写任何守护文件。
2. **校验内嵌 8 个文件**：按 exe 内嵌 manifest 逐个核对 sha256 与字节数，并核对 `StackOverflowGuard.config.json` 的 `recoveryCraftSha256` 与内嵌 `Wasp 3.1.xml` 一致；对不上就报错退出（退出码 1），**旧守护不会被停、文件不会被覆盖**。这一步在停旧守护和写盘之前完成。
3. **停本安装目录的旧守护**：只停命令行含 `<installDir>\StackOverflowGuard.ps1` 完整路径的 `powershell.exe`（跳过 `-Status` 探测进程）；别的目录（如沙箱、`StackOverflowGuard2`）的守护与游戏进程都不碰。8 秒内停不掉就报错退出（提示先 `uninstall.cmd` 再重试）。
4. **原子写入 8 个文件**：每个文件先写临时文件再原子替换，写完回读 sha256 复核；`backups/`、`state.json`、`guard.log` 原样保留（只覆盖这 8 个文件；`installer.log` 只追加）。
5. **写开机自启**：写当前用户 Startup 文件夹的 `JunoStackOverflowGuard.vbs`（内容与 `install.ps1` 所写一致）；`--no-autostart` 时不写、也不删已有自启项。
6. **启动并校验**：用 `wscript.exe` 隐藏启动 `StartGuard.vbs`，最多等 15 秒，反复用只读 `-Status` 检查，直到报 `guard : RUNNING` 且 `payload : OK`；超时或未运行则报错并提示看 `guard.log`。
7. **弹窗**：成功时显示守护 pid、安装目录、自启路径与后续提示；失败时显示原因、`installer.log` 路径与重试提示，**退出码 1**。加 `--silent` 则不弹窗，只用退出码、日志和 `--result-file` 汇报。

**不碰什么**：不读取也不修改 editor craft、ISD、`GameState.xml`、`Settings.xml` 或任何 `CraftDesigns` 文件；不杀游戏进程；安装器不做任何编辑器替换——替换仍是守护在崩溃后的事。中途失败（如文件被占用）时可能只更新了一部分文件，重试会覆盖修正；`backups/` 不受影响。同一安装目录的并发双击会串行（后来者最多等 60 秒，超时报错）。

**CLI 选项**（全部可选；`--option value` 与 `--option=value` 等价，名称不区分大小写）：

| 选项 | 作用 |
|---|---|
| `--user-data=<目录>` | 朱诺用户数据目录；缺省 `%USERPROFILE%\AppData\LocalLow\Jundroo\SimpleRockets 2`。显式传入时目录必须已存在；用默认路径且未指定 `--install-dir` 时，目录不存在会报错（先启动一次游戏或传 `--user-data`） |
| `--install-dir=<目录>` | 守护安装目录；缺省 `<userData>\StackOverflowGuard`（不存在会创建；显式指定时不要求 user-data 存在）。**守护把安装目录的父目录当作朱诺用户数据目录**（`StackOverflowGuard.config.json` 的 `userDataRoot` 是 `..`，相对安装目录解析）：自定义安装目录时请让它仍形如 `<userData>\StackOverflowGuard`，否则需在安装后把 `userDataRoot` 改成实际用户数据目录，守护才能找到日志与存档 |
| `--startup-dir=<目录>` | 开机自启文件夹；缺省当前用户的 Startup 文件夹（`%APPDATA%\Microsoft\Windows\Start Menu\Programs\Startup`） |
| `--silent` | 不显示弹窗，只用退出码 / 日志 / `--result-file` 汇报 |
| `--no-start` | 不停止也不启动守护，只铺 8 个文件、写自启（仍校验内嵌文件；若旧守护仍在跑，它继续跑旧脚本） |
| `--no-autostart` | 不写开机自启（已有自启项保持原样，不删除） |
| `--result-file=<文件>` | 把结果写成 `key=value` 文本（UTF-8 无 BOM，CRLF），见下 |
| `--self-check` | 只校验 exe 内嵌的 8 个文件并打印结果，不安装、不写守护文件 |
| `--help` | 显示帮助（`/?`、`-h`、`-help` 也可），退出码 0 |

**退出码**：`0` = 成功（含 `--help`、`--self-check` 通过、`--no-start` 铺好文件）；`1` = 失败（参数错误、内嵌文件校验失败、路径问题、停不掉旧守护、写文件/自启失败、`-Status` 校验未通过、`--result-file` 写不出等）。

**`--silent` 与输出编码**：`--silent` 必须是独立开关（`--silent=1` 之类会报参数错误）；参数错误在未带独立 `--silent` 时会弹错误框。`--help`、`--self-check` 与参数错误的文本在 stdout/stderr 被重定向时以 UTF-8（无 BOM）输出，不重定向且非 `--silent` 时以弹窗显示。

**日志**：每次安装追加到 `<installDir>\installer.log`（UTF-8，逐行 `[时间] [INFO|WARN|ERROR] ...`；与守护的 `guard.log` 是两份）。安装目录还没确定就失败（如 `--user-data` 不存在）时，日志写到 `%TEMP%\JunoStackOverflowGuard-Setup.log`。弹窗与帮助里会给出实际日志路径。

**`--result-file` 输出**（`key=value` 每行一个，UTF-8 无 BOM，值内换行替换为空格；先写临时文件再原子替换）：

| 键 | 含义 |
|---|---|
| `status` | `ok` 或 `error` |
| `version` | 安装器版本（当前 `1.0.0`） |
| `action` | `installed`（原目录没有 `StackOverflowGuard.ps1`）或 `upgraded`（已有）；失败时可能为空 |
| `installDir` | 实际安装目录 |
| `userData` | 实际用户数据目录 |
| `startupDir` | 实际自启文件夹 |
| `startupVbs` | 写入的自启文件路径；`--no-autostart` 或未写时为空 |
| `guardPid` | 启动并校验通过的守护进程号；`--no-start` 或未启动时为空 |
| `oldGuardPids` | 被停掉的旧守护 pid（逗号分隔；没有则为空） |
| `log` | 本次安装日志路径 |
| `error` | 失败原因；成功时为空 |

（`--self-check` 的 `--result-file` 另有 `selfCheck=ok|error`、`embeddedFiles=8`、`payloadSha256=<Wasp 3.1.xml 的 sha256>`，不含安装相关键；`--help` 不写结果文件。）

**常用示例**：

```powershell
# 静默升级/修复（不弹窗，用退出码 + installer.log + 结果文件汇报）
JunoStackOverflowGuard-Setup.exe --silent --result-file=C:\Temp\jsg-result.txt

# 在独立沙箱目录演练（不碰真实安装与真实 Startup）
JunoStackOverflowGuard-Setup.exe --user-data="D:\sandbox\SimpleRockets 2" --install-dir=D:\sandbox\guard --startup-dir=D:\sandbox\Startup --no-start --silent --result-file=D:\sandbox\result.txt
```

**与 `install.ps1` 的区别**：一键安装器会**先停掉本安装目录里正在运行的旧守护**再覆盖文件，所以可直接双击升级/修复；`install.ps1` 不会停旧守护——同目录重装时新实例会被互斥拒绝，旧进程继续跑旧脚本/旧配置。用 `install.ps1` 重装前请先 `uninstall.ps1`。卸载仍用 `uninstall.cmd` / `uninstall.ps1`：**安装器不负责卸载**。

> 安装器 exe 未做代码签名：首次运行 Windows SmartScreen 可能提示「Windows 已保护你的电脑」，点「更多信息 → 仍要运行」即可。只支持当前用户安装（写当前用户 Startup，不需要管理员）；依赖 Windows 自带的 .NET Framework 4.x，无需另装运行库。安装器只负责铺文件与自启，**不防当次闪退**（恢复仍发生在崩溃之后）。更详细的安装器说明见 `work/juno-stack-guard/installer/README.md`。

### 它什么时候会动手

1. 游戏进程 `SimpleRockets2` **不在运行**；
2. `Player.log` 或 `Player-prev.log` 里出现栈溢出**崩溃行**（行首 `StackOverflowException:`，或 Unity 的 `The requested operation caused a stack overflow` 文本；日志里只是顺带提到这个词的普通行不算），且这份日志内容（sha256）之前没处理过；
3. 解析出当前设计器载具 editor craft 路径（`Settings.xml` 的 `gameStateId` → `UserData/GameStates/<id>/Active/GameState.xml` 的 `editorCraftId` → `UserData/CraftDesigns/<editorCraftId>.xml`）。`editorCraftId` 必须以 `__editor` 开头（即设计器专用的 editor craft）；若它指向普通 craft（如 `SomeCraft`），守护会拒绝动手并记 `ERROR`，不碰任何 craft；
4. **陈旧崩溃保护**：若触发日志里有 `Loaded Game State: <存档id>  (Active)` 且该存档 id 与当前 `Settings.xml` 的 `gameStateId` 不一致（例如旧崩溃日志被轮转到 `Player-prev.log`、而你已切到另一个存档），说明这次崩溃属于**另一个存档**，守护会记 `STALE-STATE` 并跳过，**不换**当前存档的 editor craft；等你切回那个存档后它会重新评估。判断只用**最新的**触发日志（`Player.log` 优先，其次 `Player-prev.log`）；若最新触发日志本身没有 `Loaded Game State:` 行（如存档加载前就崩了），就按当前存档处理，**不会**拿更旧日志里的存档 id 来拒绝；
5. 先备份当前 editor craft 到 `backups/`（sha 校验通过才继续；备份失败就**不换**，不会丢 ISD）；复用已有同名备份前也会校验其 sha256，内容不符（如上次复制中断留下的半截文件）绝不会被当作有效备份，而会另存一份新的；
6. 校验 `Wasp 3.1.xml` 的 sha256 与 XML 合法；
7. 写临时文件 → 再确认一次没有游戏进程 → **原子替换** editor craft → 回读校验 sha256；
8. 记录 `state.json` 和 `guard.log`。

### 特殊情况

- editor craft 已经就是 Wasp 3.1（sha 相同）→ 只记一条 `ALREADY-WASP`，不备份、不替换。
- editor craft 文件不存在 → 直接从 Wasp 3.1 创建，不产生备份。
- 同一份崩溃日志只处理一次；崩溃日志被轮转到 `Player-prev.log` 也认（按内容哈希）。
- 崩溃后你很快就重启了游戏 → 守护会等游戏退出再处理；若新的一场又崩了，会按新日志处理。
- 只认真实的栈溢出**崩溃行**（行首 `StackOverflowException:` 或 Unity 的 `The requested operation caused a stack overflow`）。日志里普通行顺带提到 `StackOverflowException`（比如某 mod 的 "non-fatal error ... continuing normally" 提示）**不会**触发。
- 真发生栈溢出崩溃时（不管哪个 mod/场景），同样会把 editor craft 换成 Wasp 3.1（旧 craft 已备份，见“恢复”）。**这是按要求“检测栈溢出闪退就换 Wasp 3.1”的直接行为**；如不想要，停用/卸载即可。

### 后台进程

一个隐藏的 `powershell.exe`（默认每 2 秒看一次；无游戏时只读日志哈希，几乎不占 CPU；内存约 40–70MB）。只有启动项（Startup VBS）+ 这个进程，没有 Windows 服务、没有计划任务、不改注册表。

### 常用操作

**查看状态（只读，不改任何东西；`guard : RUNNING` 只统计命令行含本文件夹路径的守护，别的文件夹里的另一份守护不会被误报）**：

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$env:USERPROFILE\AppData\LocalLow\Jundroo\SimpleRockets 2\StackOverflowGuard\StackOverflowGuard.ps1" -Status
```

**升级 / 修复（推荐：双击一键安装器）**：双击 `JunoStackOverflowGuard-Setup.exe`（或加 `--silent` 静默运行）。它会先停掉本安装目录的旧守护，保留 `backups/`、`state.json`、`guard.log`，再铺新文件、重写自启、启动新守护并用 `-Status` 校验；详见「一键安装 / 修复 / 升级（推荐）」。

**用脚本重装 / 升级 / 移动文件夹后**：先 `powershell.exe -NoProfile -ExecutionPolicy Bypass -File uninstall.ps1` 停掉旧守护，再运行 `install.ps1`（重建自启并启动新守护）。注意：`install.ps1` **不会**停止已在运行的旧守护——同目录重装时新实例会被互斥拒绝，旧进程会继续跑旧脚本/旧配置；想一步完成升级/修复请用上面的安装器。`uninstall.cmd` 不会删 `backups/`。

**看它做过什么**：打开 `guard.log`（或 `backups/` 里有没有新文件）。关键行：`CRASH-DETECTED` → `BACKUP` → `SWAPPED`（或 `ALREADY-WASP` / `CREATED` / `ERROR`）。

**手动跑一次检查**（不启动常驻循环）：

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "...\StackOverflowGuard.ps1" -Once
```

注意：常驻守护正在运行时，`-Once` 会因单实例互斥直接提示「已在运行」并退出（不改任何东西）；要立即手动跑一次，请先停守护，或加 `-NoMutex`（仅在确认守护没在同时处理时用）。

**停用 / 卸载**：

- 双击 `uninstall.cmd`（= 停止守护 + 删除开机自启，保留文件和备份），或
- 只要停止本次运行：任务管理器结束那个命令行含 `StackOverflowGuard.ps1` 的 `powershell.exe`（或重启用 uninstall），
- 彻底删除：`powershell.exe -NoProfile -ExecutionPolicy Bypass -File uninstall.ps1 -Purge`（备份也会删，先确认不需要）。

### 恢复某份备份的 editor craft

1. 先退出游戏并停守护（`uninstall.cmd`）；
2. 把 `backups\editor-crashed-<时间>-<sha8>.xml` 复制回 `...\SimpleRockets 2\UserData\CraftDesigns\__editor_c1e251ec-daf8-4a4c-a949-b02d43ff8288__.xml`；
3. 注意：如果那份备份本身就是巨大 ISD，下次打开设计器还会栈溢出 → 守护（若启用）会再次换回 Wasp 3.1。想保留 ISD，请用游戏里的 Load Craft 面板加载 `ISD Imperial Star Destroyer(1of20)`，而不是把它留作 editor craft。

### 边界与已知限制

- **只认日志特征**：若某次崩溃没把 `StackOverflowException` / `The requested operation caused a stack overflow` 写进 `Player.log`，守护检测不到（本轮遇到的崩溃是写了 UECatcher 记录的，故可检测）。
- **只在崩溃后恢复**：不会阻止“把 ISD 载入设计器后正常退出 → editor craft 变成 ISD → 下次启动崩一次”这个循环；它能保证**崩过之后**下一次启动设计器是 Wasp 3.1。所以这个循环里每次仍会先崩一次（约几秒到几十秒加载后）。要彻底避免，需要把 editor craft 永远留成小 craft（或另做 mod 在加载前拦截，本轮未做；见任务书）。
- **触发后换的是 editor craft**；你从 Load Craft 面板载入的其它 craft 不受影响。
- 保留最近 **10** 份备份（`maxBackups`），内容相同（sha 相同）不重复存；复用前会校验备份文件的 sha256，对不上就另存新备份。
- 只处理 `Settings.xml` 指向的当前游戏存档（`gameStateId`）；解析不了/有歧义就拒绝动手并记 `ERROR`，不会乱猜。
- 触发日志若写明崩溃发生在**别的存档**（`Loaded Game State:` 与当前 `gameStateId` 不一致），守护不会动当前存档的 editor craft（记 `STALE-STATE`）；判断只用最新的触发日志：它若没有 `Loaded Game State:` 行，就按当前存档处理（不拿更旧日志的存档 id 来拒绝）。
- `Settings.xml` 有 `gameStateId` 但对应的 `GameState.xml` 缺失时**不会**回退到唯一 `__editor_*`，而是拒绝并记 `ERROR`（安全方向）。
- `Settings.xml` 缺失或没有 `gameStateId` 时，只有 `CraftDesigns` 里恰好存在**唯一一个** `__editor_*.xml` 才会动手（按该文件名），否则拒绝并记 `ERROR`。这种回退模式下只有形如 GUID 的 `__editor_<存档id>__` 才会被当作“崩溃属于该存档”的判据；`__editor_level__` 这类保留/特殊名字不会导致误判 `STALE-STATE`。
- `editorCraftId` 不是 `__editor` 开头（指向普通 craft）时一律拒绝动手并记 `ERROR`，不会改你的普通载具。
- 命中 `STALE-STATE` 的旧日志**不会**被记为“已处理”：你切回被崩的那个存档后，守护会重新评估并（若仍指向该存档）完成替换。
- 同一轮里同时存在「陈旧（别的存档）触发」与「当前存档的有效触发」时：只会替换当前存档的 editor；两个日志签名都会被记为已处理（之后切回旧存档并再崩一次时才会处理它）。
- 若 `Wasp 3.1.xml` 被改动（sha 不符）或缺失，守护会拒绝替换并在 `guard.log` 记 `ERROR`；改回原样或重装即可。
- 本守护假定游戏以默认方式写 `Player.log`（未加 `-logFile` 自定义路径）；如果你用自定义日志路径启动，请改 `StackOverflowGuard.config.json` 的 `gameLogs`。
- 兼容 Windows PowerShell 5.1（系统自带）；不需要额外安装任何东西。
- **一键安装器（exe）的边界**：未做代码签名，首次运行 SmartScreen 可能提示「Windows 已保护你的电脑」→「更多信息 → 仍要运行」；只支持当前用户安装（写当前用户 Startup，无需管理员）；依赖 Windows 自带的 .NET Framework 4.x；只负责铺文件、自启与启动校验，**不负责卸载**（卸载仍用 `uninstall.cmd` / `uninstall.ps1`），不做编辑器替换，**不防当次闪退**。
- 安装器中途失败（如写文件/写自启失败、`-Status` 校验未通过）时，旧守护可能已被停掉、文件可能只更新了一部分；修正原因后重新双击重试即可，`backups/`、`state.json`、`guard.log` 不受影响。

## English

[中文](#中文)

### What it does

**Juno StackOverflowGuard** runs in the background (hidden window) and watches Juno's (Juno: New Origins / SimpleRockets 2) `Player.log` / `Player-prev.log`. When it finds the log signature of a **stack-overflow crash** (a line starting with `StackOverflowException:`, or Unity's `The requested operation caused a stack overflow` text) **and** the game process has already exited, it automatically replaces the **designer craft** (editor craft, i.e. `UserData/CraftDesigns/<editorCraftId>.xml`) with the bundled **stock Wasp 3.1**, so the next launch of the game/designer no longer crashes while loading the huge ISD.

> It only acts after “the crash has already happened and the game has exited”. It **never** changes any file while the game is running, and it does **not** prevent crashes themselves.
> It always backs up the current editor craft first; it **never touches** the ISD live craft, other craft, GameState.xml or Settings.xml.

### What gets installed (all in this folder)

| File | Role |
|---|---|
| `StackOverflowGuard.ps1` | Main guard script (PowerShell 5.1) |
| `StackOverflowGuard.config.json` | Configuration (poll interval, crash keyword, payload hash, backup count, etc.) |
| `Wasp 3.1.xml` | The stock Wasp 3.1 craft used for recovery (256,225 bytes, sha256 `6e7a529235924e94405e657bee16827d4c2a9decf3095133a3010270bf6bd012`, byte-for-byte unmodified) |
| `StartGuard.vbs` | Hidden launcher (no console window) |
| `install.ps1` | Install/reinstall: copies the files, writes the autostart entry, starts the guard (**does not** stop an old guard; see below) |
| `uninstall.ps1` / `uninstall.cmd` | Stops the guard and removes the autostart entry (`-Purge` also deletes the folder and its backups) |
| `README.md` | This document (bilingual single file) |
| `guard.log` | Runtime log (events only: start, crash detected, backup, swap, handled, error) |
| `state.json` | Signatures (content hashes) of crash logs already handled, so the same crash is not processed twice |
| `backups/` | **Backups of the designer craft that was swapped out** (`editor-crashed-<time>-<first 8 sha chars>.xml` plus a matching `.json` description) |

> The one-click installer `JunoStackOverflowGuard-Setup.exe` is **not** in this folder: it is a standalone single-file exe that you can keep or pass on separately (see the next section). Deleting it does not affect an installed guard.

Autostart: `%APPDATA%\Microsoft\Windows\Start Menu\Programs\Startup\JunoStackOverflowGuard.vbs` (its only job is to start this folder's `StartGuard.vbs` hidden at logon; delete it or run `uninstall.ps1` to disable autostart).

### One-click install / repair / upgrade (recommended)

The **one-click installer** is the single file `JunoStackOverflowGuard-Setup.exe`, delivered at `work/juno-stack-guard/installer/dist/JunoStackOverflowGuard-Setup.exe` (if you copied it to the desktop or elsewhere, just double-click that copy; it is not placed in the guard folder and can be kept or passed on separately). **Double-click = install / upgrade / repair in one step**: verify the 8 embedded files → stop the old guard in this folder → overwrite the files → keep backups and handled-state → rewrite the autostart entry → start the hidden guard → confirm `RUNNING` and `payload OK` with `-Status` → show the result in a dialog. No administrator rights are needed and no game data is touched.

**What happens when you double-click**

1. **Locate the user data folder**: defaults to `%USERPROFILE%\AppData\LocalLow\Jundroo\SimpleRockets 2`; if it does not exist the installer reports an error unless `--install-dir` was given explicitly (start Juno once, or pass `--user-data=<dir>`). It **never** creates the user data folder and writes no guard file in that case.
2. **Verify the 8 embedded files**: checks each file's sha256 and byte size against the manifest embedded in the exe, and checks that `recoveryCraftSha256` in `StackOverflowGuard.config.json` matches the embedded `Wasp 3.1.xml`; on any mismatch it fails (exit code 1) **without stopping the old guard or overwriting any file**. This happens before the old guard is stopped and before anything is written.
3. **Stop the old guard running from this install folder**: only `powershell.exe` processes whose command line contains the full path `<installDir>\StackOverflowGuard.ps1` are stopped (`-Status` probe processes are skipped); guards in other folders (e.g. a sandbox or a `StackOverflowGuard2` sibling) and the game process are never touched. If the old guard cannot be stopped within 8 seconds, the installer fails (run `uninstall.cmd` first, then retry).
4. **Atomically write the 8 files**: each file is written to a temporary file and atomically replaced, then read back and sha256-verified; `backups/`, `state.json` and `guard.log` are preserved as they are (only these 8 files are overwritten; `installer.log` is append-only).
5. **Write the autostart entry**: writes `JunoStackOverflowGuard.vbs` into the current user's Startup folder (byte-identical to what `install.ps1` writes); with `--no-autostart` nothing is written and any existing entry is left untouched.
6. **Start and verify**: launches `StartGuard.vbs` hidden through `wscript.exe`, waits up to 15 seconds and repeatedly runs the read-only `-Status` check until it reports `guard : RUNNING` and `payload : OK`; on timeout or no running guard it fails and points to `guard.log`.
7. **Dialog**: success shows the guard pid, install folder, autostart path and next steps; failure shows the reason, the `installer.log` path and retry hints, and exits with **code 1**. With `--silent` no dialog is shown; the exit code, the log and `--result-file` are the only reports.

**What it never touches**: it does not read or modify the editor craft, the ISD, `GameState.xml`, `Settings.xml` or any file in `CraftDesigns`; it never kills the game process; the installer performs no editor swap at all — swapping is still done by the guard after a crash. On a mid-way failure (e.g. a locked file) some files may be updated partially; running the installer again overwrites and fixes them, and `backups/` is unaffected. Concurrent double-clicks on the same install folder are serialised (the later one waits up to 60 seconds, then errors).

**CLI options** (all optional; `--option value` is equivalent to `--option=value`, names are case-insensitive):

| Option | Meaning |
|---|---|
| `--user-data=<dir>` | Juno user data folder; default `%USERPROFILE%\AppData\LocalLow\Jundroo\SimpleRockets 2`. When passed explicitly the folder must already exist; with the default path and no explicit `--install-dir`, a missing folder is an error (start Juno once or pass `--user-data`) |
| `--install-dir=<dir>` | Guard install folder; default `<userData>\StackOverflowGuard` (created if missing; when given explicitly, user-data need not exist). **The guard treats the parent of the install folder as the Juno user data folder** (`userDataRoot` in `StackOverflowGuard.config.json` is `..`, resolved relative to the install folder): with a custom install folder, keep the layout `<userData>\StackOverflowGuard`; otherwise set `userDataRoot` to the real user data folder after installing, or the guard cannot find the logs and saves |
| `--startup-dir=<dir>` | Startup folder for autostart; default the current user's Startup folder (`%APPDATA%\Microsoft\Windows\Start Menu\Programs\Startup`) |
| `--silent` | No dialogs; report only through the exit code / log / `--result-file` |
| `--no-start` | Do not stop or start the guard; only write the 8 files and the autostart entry (embedded files are still verified; a still-running old guard keeps running the old script) |
| `--no-autostart` | Do not write the Startup entry (an existing entry is left as it is, not deleted) |
| `--result-file=<file>` | Write the result as `key=value` text (UTF-8 without BOM, CRLF), see below |
| `--self-check` | Only verify and print the 8 files embedded in the exe; no install, no guard files written |
| `--help` | Show help (`/?`, `-h`, `-help` also work), exit code 0 |

**Exit codes**: `0` = success (including `--help`, a passing `--self-check`, and `--no-start` after the files are written); `1` = failure (bad arguments, embedded file verification failure, path problems, old guard could not be stopped, write/autostart failure, `-Status` verification not passing, `--result-file` could not be written, etc.).

**`--silent` and output encoding**: `--silent` must be a standalone switch (`--silent=1` and the like are argument errors); argument errors show an error dialog unless a standalone `--silent` is present. When stdout/stderr are redirected, `--help`, `--self-check` and argument-error text is written as UTF-8 (no BOM); without redirection and without `--silent` it is shown in a dialog.

**Log**: every install appends to `<installDir>\installer.log` (UTF-8, one line per event: `[time] [INFO|WARN|ERROR] ...`; this is separate from the guard's `guard.log`). If the install folder is not known yet when it fails (e.g. `--user-data` does not exist), the log goes to `%TEMP%\JunoStackOverflowGuard-Setup.log`. The dialog and help always show the actual log path.

**`--result-file` output** (one `key=value` per line, UTF-8 without BOM, newlines in values replaced by spaces; written to a temp file and atomically replaced):

| Key | Meaning |
|---|---|
| `status` | `ok` or `error` |
| `version` | Installer version (currently `1.0.0`) |
| `action` | `installed` (no `StackOverflowGuard.ps1` in the folder before) or `upgraded` (it existed); may be empty on failure |
| `installDir` | Actual install folder |
| `userData` | Actual user data folder |
| `startupDir` | Actual Startup folder |
| `startupVbs` | Path of the autostart file written; empty with `--no-autostart` or if none was written |
| `guardPid` | Pid of the guard that was started and verified; empty with `--no-start` or if not started |
| `oldGuardPids` | Pids of the old guards that were stopped (comma-separated; empty if none) |
| `log` | Log path of this run |
| `error` | Failure reason; empty on success |

(For `--self-check`, `--result-file` also contains `selfCheck=ok|error`, `embeddedFiles=8` and `payloadSha256=<sha256 of Wasp 3.1.xml>`, and no install-related keys; `--help` writes no result file.)

**Examples**:

```powershell
# Silent upgrade/repair (no dialog; report via exit code + installer.log + result file)
JunoStackOverflowGuard-Setup.exe --silent --result-file=C:\Temp\jsg-result.txt

# Rehearse in an isolated sandbox (never touches the real install or the real Startup folder)
JunoStackOverflowGuard-Setup.exe --user-data="D:\sandbox\SimpleRockets 2" --install-dir=D:\sandbox\guard --startup-dir=D:\sandbox\Startup --no-start --silent --result-file=D:\sandbox\result.txt
```

**Difference from `install.ps1`**: the one-click installer **stops the old guard running from this install folder first** and then overwrites the files, so it can upgrade/repair in one double-click. `install.ps1` does not stop the old guard — on a same-folder reinstall the new instance is rejected by the single-instance mutex and the old process keeps running the old script/config. Stop the guard with `uninstall.ps1` before reinstalling with `install.ps1`. Uninstalling still uses `uninstall.cmd` / `uninstall.ps1`: **the installer does not uninstall**.

> The installer exe is not code-signed: on first run Windows SmartScreen may show "Windows protected your PC" — click "More info → Run anyway". Current-user install only (it writes the current user's Startup entry and needs no administrator rights); it relies on the .NET Framework 4.x that ships with Windows, so no extra runtime is needed. The installer only lays down files and autostart; it does **not** prevent the current crash (recovery still happens after a crash). See `work/juno-stack-guard/installer/README.md` for the detailed installer documentation.

### When it acts

1. The game process `SimpleRockets2` is **not running**.
2. `Player.log` or `Player-prev.log` contains a stack-overflow **crash line** (a line starting with `StackOverflowException:`, or Unity's `The requested operation caused a stack overflow` text; an ordinary line that merely mentions the word does not count), and that log content (sha256) has not been handled before.
3. It resolves the current designer craft path (`Settings.xml` `gameStateId` → `UserData/GameStates/<id>/Active/GameState.xml` `editorCraftId` → `UserData/CraftDesigns/<editorCraftId>.xml`). `editorCraftId` must start with `__editor` (the designer-only editor craft); if it points to a regular craft (such as `SomeCraft`), the guard refuses to act, logs `ERROR`, and touches no craft.
4. **Stale-crash protection**: if the triggering log contains `Loaded Game State: <game-state id>  (Active)` and that state id differs from the current `gameStateId` in `Settings.xml` (for example the old crash log was rotated to `Player-prev.log` and you have switched to another save), the crash belongs to **another save**. The guard logs `STALE-STATE` and skips it, **without** swapping the current save's editor craft; once you switch back to that save it re-evaluates. The decision uses only the **newest** triggering log (`Player.log` first, then `Player-prev.log`); if the newest triggering log itself has no `Loaded Game State:` line (e.g. the game crashed before loading a save), it is treated as belonging to the current save, **not** rejected using a state id from an older log.
5. It first backs up the current editor craft to `backups/` (continues only if the sha check passes; if the backup fails it does **not** swap, so the ISD is never lost); before reusing an existing same-name backup it also verifies that backup's sha256 — content that does not match (e.g. a half-written file left by an interrupted copy) is never treated as a valid backup, and a new backup is saved instead.
6. It verifies the sha256 and XML validity of `Wasp 3.1.xml`.
7. Write a temp file → confirm once more that no game process is running → **atomically replace** the editor craft → read it back and verify the sha256.
8. It records `state.json` and `guard.log`.

### Special cases

- The editor craft is already Wasp 3.1 (same sha) → only an `ALREADY-WASP` line is logged; no backup, no replacement.
- The editor craft file does not exist → it is created directly from Wasp 3.1, with no backup.
- The same crash log is handled only once; a crash log rotated to `Player-prev.log` is still recognized (by content hash).
- If you restart the game quickly after a crash → the guard waits until the game exits before acting; if the new session crashes too, it handles that new log.
- Only real stack-overflow **crash lines** count (a line starting with `StackOverflowException:`, or Unity's `The requested operation caused a stack overflow`). Ordinary lines that merely mention `StackOverflowException` (for example a mod's "non-fatal error ... continuing normally" message) do **not** trigger it.
- When a real stack-overflow crash happens (regardless of mod or scenario), the editor craft is likewise swapped to Wasp 3.1 (the old craft has been backed up — see “Restoring a backup”). **This is the direct behaviour requested: “detect a stack-overflow crash and swap in Wasp 3.1”**; if you do not want it, disable or uninstall the guard.

### Background process

One hidden `powershell.exe` (checks every 2 seconds by default; with no game running it only reads log hashes and uses almost no CPU; about 40–70 MB of memory). There is only the Startup entry (VBS) plus this process — no Windows service, no scheduled task, no registry changes.

### Common operations

**Check status (read-only, changes nothing; `guard : RUNNING` only counts guards whose command line contains this folder's path, so another copy of the guard in a different folder is never misreported)**:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$env:USERPROFILE\AppData\LocalLow\Jundroo\SimpleRockets 2\StackOverflowGuard\StackOverflowGuard.ps1" -Status
```

**Upgrade / repair (recommended: double-click the one-click installer)**: double-click `JunoStackOverflowGuard-Setup.exe` (or run it with `--silent`). It stops the old guard in this install folder, keeps `backups/`, `state.json` and `guard.log`, writes the new files, rewrites the autostart entry, starts the new guard and verifies it with `-Status`; see “One-click install / repair / upgrade (recommended)”.

**Reinstall / upgrade / move the folder with the scripts**: first stop the old guard with `powershell.exe -NoProfile -ExecutionPolicy Bypass -File uninstall.ps1`, then run `install.ps1` (it rebuilds the autostart entry and starts the new guard). Note: `install.ps1` does **not** stop a guard that is already running — on a same-folder reinstall the new instance is rejected by the single-instance mutex and the old process keeps running the old script/config; to upgrade/repair in one step, use the installer above. `uninstall.cmd` does not delete `backups/`.

**See what it has done**: open `guard.log` (or look for new files in `backups/`). Key lines: `CRASH-DETECTED` → `BACKUP` → `SWAPPED` (or `ALREADY-WASP` / `CREATED` / `ERROR`).

**Run a single check by hand** (without starting the resident loop):

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "...\StackOverflowGuard.ps1" -Once
```

Note: while the resident guard is running, `-Once` is rejected by the single-instance mutex, prints “already running” and exits (changing nothing). To run a check immediately, stop the guard first, or add `-NoMutex` (only when you are sure the guard is not processing at the same time).

**Disable / uninstall**:

- Double-click `uninstall.cmd` (= stop the guard + delete the autostart entry; files and backups are kept), or
- To stop only this run: end the `powershell.exe` whose command line contains `StackOverflowGuard.ps1` in Task Manager (or re-enable via uninstall), or
- Delete completely: `powershell.exe -NoProfile -ExecutionPolicy Bypass -File uninstall.ps1 -Purge` (backups are deleted too — make sure you no longer need them first).

### Restoring a backup of the editor craft

1. Exit the game and stop the guard (`uninstall.cmd`).
2. Copy `backups\editor-crashed-<time>-<sha8>.xml` back to `...\SimpleRockets 2\UserData\CraftDesigns\__editor_c1e251ec-daf8-4a4c-a949-b02d43ff8288__.xml`.
3. Note: if that backup is itself the huge ISD, opening the designer will crash with a stack overflow again → the guard (if enabled) will swap Wasp 3.1 back in. To keep the ISD, load `ISD Imperial Star Destroyer(1of20)` from the in-game Load Craft panel instead of leaving it as the editor craft.

### Boundaries and known limitations

- **Log signature only**: if a crash does not write `StackOverflowException` / `The requested operation caused a stack overflow` into `Player.log`, the guard cannot detect it (the crash seen in this round was recorded by UECatcher, so it is detectable).
- **Recovery after the crash only**: it does not break the cycle “load the ISD in the designer and exit normally → the editor craft becomes the ISD → the next launch crashes once”. It guarantees that **after a crash** the next designer launch uses Wasp 3.1. So in that cycle you still crash once every time (after a few seconds to a few tens of seconds of loading). To avoid that completely, the editor craft must always stay a small craft (or a mod would have to intercept before loading — not done in this round; see the task brief).
- **What gets swapped is the editor craft**; other craft you load from the Load Craft panel are unaffected.
- The most recent **10** backups are kept (`maxBackups`); identical content (same sha) is not stored twice; before reuse the backup file's sha256 is verified, and if it does not match a new backup is saved instead.
- Only the current game save pointed to by `Settings.xml` (`gameStateId`) is handled; if it cannot be resolved or is ambiguous, the guard refuses to act and logs `ERROR` — it never guesses.
- If the triggering log states that the crash happened in a **different save** (`Loaded Game State:` disagrees with the current `gameStateId`), the guard does not touch the current save's editor craft (logs `STALE-STATE`); only the newest triggering log is used for this decision: if it has no `Loaded Game State:` line, the crash is treated as belonging to the current save (an older log's state id is never used to reject it).
- If `Settings.xml` has `gameStateId` but the corresponding `GameState.xml` is missing, the guard does **not** fall back to the single `__editor_*`; it refuses and logs `ERROR` (the safe direction).
- If `Settings.xml` is missing or has no `gameStateId`, the guard acts only when `CraftDesigns` contains exactly **one** `__editor_*.xml` (using that file name); otherwise it refuses and logs `ERROR`. In this fallback mode only GUID-shaped names `__editor_<save id>__` serve as the “crash belongs to this save” criterion; reserved/special names such as `__editor_level__` never cause a false `STALE-STATE`.
- If `editorCraftId` does not start with `__editor` (it points to a regular craft), the guard always refuses to act and logs `ERROR`; your regular craft is never changed.
- Old logs that hit `STALE-STATE` are **not** marked as handled: once you switch back to the crashed save, the guard re-evaluates and (if it still points to that save) completes the swap.
- If in the same round there is both a “stale (other save) trigger” and a “valid trigger for the current save”: only the current save's editor is swapped; both log signatures are marked as handled (the old save is processed only after you switch back to it and it crashes again).
- If `Wasp 3.1.xml` is modified (sha mismatch) or missing, the guard refuses to swap and logs `ERROR` in `guard.log`; restore the original file or reinstall.
- The guard assumes the game writes `Player.log` the default way (no custom `-logFile` path); if you launch with a custom log path, edit `gameLogs` in `StackOverflowGuard.config.json`.
- Compatible with Windows PowerShell 5.1 (built into Windows); nothing else needs to be installed.
- **Boundaries of the one-click installer (exe)**: it is not code-signed, so SmartScreen may show "Windows protected your PC" on first run — choose "More info → Run anyway". Current-user install only (it writes the current user's Startup entry and needs no administrator rights); it relies on the .NET Framework 4.x shipped with Windows; it only lays down files, the autostart entry and the start-up check, and **does not uninstall** (uninstalling still uses `uninstall.cmd` / `uninstall.ps1`), does no editor swap and does **not** prevent the current crash.
- If the installer fails midway (e.g. a file or the autostart entry cannot be written, or the `-Status` check does not pass), the old guard may already be stopped and some files may be only partially updated; fix the cause and double-click again to retry — `backups/`, `state.json` and `guard.log` are unaffected.

