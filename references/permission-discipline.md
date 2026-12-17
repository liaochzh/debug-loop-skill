# 权限纪律完整判据（debug-loop，按需读）

> 由 `SKILL.md` §权限纪律 抽出，内容原样保留；执行前应先读 SKILL 内的硬规则摘要。

## 权限纪律（完整版）

- **唯一执行入口 = 沙箱**：本 skill 的所有命令（含 skill 自己的脚本）一律经入口执行（平台分流）：
  - **macOS / Linux**（Seatbelt 沙箱）：
    ```bash
    bash <S>/scripts/safe_run.sh [--profile ui|build|ios|macos] [--project-root <proj>] -- <命令...>
    ```
  - **Windows**（无 bash / 无 Seatbelt）：
    ```powershell
    <S>/scripts/safe_run.cmd [--profile ui|build|ios|macos] [--project-root <proj>] [--timeout N] [--background] -- <命令...>
    ```
    `.cmd` 只做 PowerShell 定位与 fail-closed 透传，策略逻辑在同目录 `safe_run.ps1`（也可直接调它，但首选 `.cmd`）。
    见下「Windows 入口（safe_run.cmd / safe_run.ps1）」。

  | profile | 用途 | 额外放行 |
  |---|---|---|
  | `ui`（默认） | 截图 / dump / 点击 / 日志等日常操作 | 写 `build/`、`docs/test/`、`$TMPDIR`、`/private/tmp` |
  | `build` | `flutter build` / `gradle` / `xcodebuild` | 写整个项目 + 缓存目录（含 `~/.pub-cache`、`~/.gradle`、`~/.android`、`~/.dart-tool`、**Flutter SDK 的 `bin/cache`**），**且允许出网**（依赖下载；证书校验放行 trustd 通道） |
  | `ios` | `xcrun simctl` / `devicectl` / 模拟器截图 | 补 CoreSimulator / diskimaged 等 mach 通道 |
  | `macos` | `screencapture` / `cliclick` / 智能点击 | 补 WindowServer / CARenderServer / 服务发现通道 |

  **Windows 入口（safe_run.cmd / safe_run.ps1，原生 PowerShell，不依赖 bash）**
  - CLI 与 mac 对齐：`--profile ui|build|ios|macos`（缺省 `ui`）、`--net` / `--no-net`、`--project-root <dir>`、`--` 后接命令；
    另有 `--timeout <秒>`（超时杀进程树，rc=124）与 `--background`（WMI 脱离启动，作业文件写
    `<root>/build/debug/safe_run/<job_id>.{log,pid,exit,cmd,runner.ps1}`，立即返回 `job_id/pid/log/exit_file`）。
  - 策略（非内核沙箱，是包装器白名单/模式策略）：命令 head 白名单（`git`/`adb`/`maestro`/`flutter`/`dart`/`python`/
    `powershell -File *.ps1`（脚本限允许根内）/只读 cmdlet 等）；危险命令/模式 block（`rm -rf`、`Remove-Item -Recurse|-Force`、
    `format`/`shutdown`/`reg`/`sudo`/`iex` 等）；敏感路径 block（`.env` 家族除 `.debug.env`、`.ssh`/`.aws`/`.gnupg`/
    `.netrc`/`auth.json`/`.local/share/opencode`）；`--net` 默认 `build` 开、其余关，关时拦网络客户端与
    `git push/pull/fetch/clone/submodule`（开时打 `[safe_run] WARN`）。
  - `--project-root` 只接受 `$HOME/projects`、`$HOME/Projects`、`%TEMP%`；缺省且 cwd 不在白名单时根收窄到
    `%TEMP%/opencode`（stderr 提示）。导出 `SAFE_RUN_PROFILE` / `SAFE_RUN_NET` 给子进程。
  - **退出码**：`0` 成功 / 命令 rc 原样透传 / `2` 用法错 / `117` fail-closed（缺 powershell 或 ps1 / 目录或作业文件
    建不出来，命令未执行）/ `124` 超时 / `126` 被白名单、危险模式、敏感路径或禁网策略拒绝。
  - **已知限制（如实）**：Windows 没有 Seatbelt 式每进程沙箱 ⇒ **写面不由内核收窄**，网络拦截是命令级 best-effort
    （不是端口级过滤）；白名单/危险模式/敏感路径/禁网检查是这层包装器能强制执行的边界。被执行的脚本继承当前用户全部权限。
    另外 PowerShell 子进程里 `curl` 等别名指向 `Invoke-WebRequest`（要真 curl 用 `curl.exe`）。

  - **沙箱是唯一执行边界**：写面只到项目 `build/`、`docs/test/`、`$TMPDIR`、`/private/tmp`（`--profile build` 才放开整个项目根），
    外加调试工具的缓存目录 `~/.maestro`、`~/.appium`、`~/Library/Logs/maestro`（maestro 解包依赖/写日志锁需要，所有 profile 都有）；
    ⚠️ 缓存目录被搬到大盘做成软链（如 `~/.gradle` → `/Volumes/<盘>/dev/.gradle`）时，Seatbelt 按**真实路径**匹配 ⇒
    `safe_run.sh` 对这些目录一律「字面 + 真实」双份放行（漏了真实路径的表现是 Gradle wrapper 连 `<dist>.zip.lck` 都建不出来）；
    `build` 另放行 `~/.android`（AGP 统计与 adb 首跑的 `adbkey` / `debug.keystore` / `avd/` 需要写）——
    这是**写面**上的取舍：该目录含设备配对私钥，能改就近于能换钥，但它是构建链的硬依赖且读面本就全局可达。
    敏感面 deny 整段位于 profile **末尾**，任何 allow（含软链真实路径）都不会盖掉凭证面；
    deny 本身也对敏感项「字面 + 真实」双份（`emit_deny_resolved`）——敏感目录本体是软链时，按真实路径直写同样被拒。
    项目内 `build/`、`docs/test/` 若是软链（重目录搬大盘的常见做法），写面跟随真实路径，**但真实路径必须是某个
    合法项目根的「下辖位置」**（`emit_write_path_guarded` + `is_project_root_child`）：必须落在 `ALLOW_ROOTS` 内，
    且**不得等于任何条目本体**（`/Volumes`、`~/projects`）、不得等于项目根本体或 `/`、`$HOME`
    ——否则只放行字面路径并在 stderr 说明（等于本体相当于放开整片项目区/全部挂载卷）。
    `~/.ssh`、`~/.aws`、`~/.gnupg`、`~/.netrc`、`~/Library/Keychains` 读写全拒，`~/Library/LaunchAgents*`、登录脚本只拒写；
    `.env` / `.env.local` 等 env 家族在 shell 面也读不到（仅 `.debug.env` 放行）；
    iOS 真机链路已放行 **usbmuxd 本机 unix socket**（`libimobiledevice`：`idevice_id`/`ideviceinfo`/`idevicesyslog`；
    `xctrace list devices` 在沙箱内不可用，设备枚举自动回退 `devicectl` / `idevice_id`）；
    默认禁网（仅放行 adb `5037` / appium `4723` 的**本机**端口；另允许 `bind` 本机任意端口，仅 adb 起 daemon 需要）。
  - `--project-root` 缺省取 `$PWD`；**只接受白名单根**（macOS：`~/projects`、`/Volumes`、`/private/tmp`、`$TMPDIR`；Windows 见上），
    且拒绝 `$HOME` / `/` 本体。缺省且 `$PWD` 不在白名单时**写面自动收窄到 `$TMPDIR`**（stderr 会提示）；
    要写项目内产物必须显式传项目根。需要新根改 `safe_run.sh` 的 `ALLOW_ROOTS`。
  - **退出码**：`2` = 用法错；**`117` = 沙箱不可用**（fail-closed，命令根本没跑）；Windows 另见上（`124` 超时 / `126` 策略拒绝）。
    遇到 `117` 必须停下并回报「沙箱不可用」，**不得**绕过入口裸跑命令。
    ⚠️ 其余退出码是**命令自己的**、原样透传：例如 `snapshot.sh` 的 `rc=4` = 语义树为空（正常观测，见「页面观测阶梯」），
    **不要**把 `4` 当成沙箱故障。
  - 裸 `bash <S>/scripts/<x>.sh`（不经 `safe_run.sh`）在白名单外 ⇒ 秒拒；这是**结构护栏**，不是缺权限。
  - **`<S>` 必须写成绝对路径**（`/Users/<你>/.config/opencode/skills/debug-loop` 或 `.../projects/debug-loop-skill` 两种都在白名单）；
    写成 `~/.config/...`、`$HOME/...` 或相对路径**不匹配**白名单 ⇒ 秒拒。这是踩过的坑，不是权限问题。
    ⚠️ **realpath 形态必须写磁盘真名小写 `projects`**：匹配器 `re.fullmatch` **大小写敏感**，而 macOS FS 不敏感
    ⇒ 大写 `Projects` 路径**能执行却判权不过**（2026-11-16 事故：autoDebug 一次会话 16 拒中 13 拒纯属此因）。
    入口被拒时先逐字核对大小写，**只纠正一次**，仍被拒才登记结构性故障。
  - 沙箱内 `pgrep` / `ps` 不可用，`kill` 只能作用于**本沙箱内**进程：日志采集的存活判断已改用 pid 文件（见 `ios/logs.sh`）。
- **`Operation not permitted` 的读法**（沙箱拒绝）：
  - 写 `~/.ssh`、写项目外路径、连外网 ⇒ **边界正常**：换落点（`build/debug/`、`$TMPDIR`）或改用 skill 脚本，**不算权限被拒中止**。
  - 需要出网（下载依赖）⇒ 用 `--profile build`，不要 `--net` 硬开普通 profile。
  - 报 `sandbox-exec: sandbox_apply: Operation not permitted` ⇒ **嵌套沙箱被系统拒绝**（典型于 `flutter build ios`）：
    换 profile/加权限都无效，按下条交回主 agent，**不要**反复重试。
  - 只有「沙箱入口本身起不来（rc=117）」或「设备侧权限（USB 调试授权、屏幕录制、辅助功能）」才算中止条件 4。
- **Appium 服务（`:4723`）必须由主 agent 在宿主起**（已知限制，非缺权限）：沙箱只放行「**连**」`localhost:4723`；
  Seatbelt profile 由子进程**继承且终身不可脱**，故沙箱内 `nohup appium &` 起的服务即使 `/status` 报 ready，
  后续 spawn `xcodebuild` / `devicectl` / 访问 mach services 做 WDA 时全被拒 ⇒ **残废服务**（比失败更坏：会空等误判）。
  - 主 agent（宿主，**不经 safe_run**）：`bash <S>/scripts/appium/host_server.sh ensure --project-root <项目根>`
    （幂等；`status` 查、`stop` 只杀自己起的 pid；日志 `build/debug/appium-host.log`，与沙箱内 `appium.log` 分开）
  - 子代理：`ensure_appium_server()` 只**复用**宿主服务，未就绪即 **rc=3 快失败**并打印上述宿主命令
    ⇒ 登记阻塞交回主 agent，**不要重试、不要试图在沙箱内起服务**。`appium/doctor.sh` 会直接报该项。
- **沙箱内**不能**跑 `flutter build ios`**（含 `--profile build`）：xcodebuild 解析 SwiftPM 依赖时会**再套一层
  `sandbox-exec`**，macOS 不允许嵌套沙箱 ⇒ 必失败（实测命令形态：
  `bash <S>/scripts/safe_run.sh --profile build --project-root <项目根> -- bash <S>/scripts/ios/build.sh --device`）：
  ```
  xcodebuild: error: Could not resolve package dependencies:
    sandbox-exec: sandbox_apply: Operation not permitted
  ```
  已实测**无效**的绕过：`env SWIFTPM_DISABLE_SANDBOX=1`（SwiftPM 环境变量）、
  `xcodebuild -resolvePackageDependencies -onlyUsePackageVersionsFromResolvedFile`（xcodebuild 参数）、
  以及换成 `--profile ios`。
  ⇒ **subagent 不得自行到宿主机裸跑构建**（那是绕过唯一执行边界）；应停止并在回报里写
  「iOS 构建需主 agent 在宿主机执行」，由主 agent 构建后你再继续安装/启动/取证。
- **`--profile build` 的 Flutter SDK 缓存按「真实路径」判定**：`command -v flutter` 常是软链
  （brew cask：`/opt/homebrew/bin/flutter` → `Caskroom/<ver>/flutter/bin/flutter`），入口会先解析
  软链链（每跳 `pwd -P`、上限 10 跳）再校验 `<SDK>/bin/cache`；相对路径 / 解析失败（超过 10 跳）
  **不放行且 stderr 说明原因**（此时 flutter 写 cache 报 `Operation not permitted`，属已知限制，不要改权限面）。
  断链 / 成环会被 `command -v` 直接跳过（等同「没装 flutter」，静默），这种情况本就不放行。
- **iOS 真机安装（`devicectl install`）在沙箱内不可用**（实测：`sandbox_extension_issue_file` 被拒，
  `.app` 的访问权限交不给沙箱外的 CoreDevice helper ⇒ 读 `Info.plist` 报 `NSCocoaErrorDomain 257`）。
  `ios/run.sh --device` 在沙箱内会带宿主机指引 **rc=3** 退出（**先停旧采集、安装失败即退出，不留孤儿采集**）；
  安装+启动交主 agent 在宿主机跑 `bash <S>/scripts/ios/run.sh --device`（cwd 为项目根）。
  ⚠️ 把 `.app` 暂存到 `${TMPDIR}` **无效**（已实测），不要重试这类绕过。
- **iOS 真机 debug(JIT) 包的启动**：`devicectl install` 与 `xcodebuild` 在沙箱内都被拒 ⇒ `flutter run` 只能在**宿主/primary 态**执行。子代理冷启动 debug 包（`devicectl process launch` / `run.sh --device`）必停在「In iOS 14+…」限制页 —— 这不是崩溃、不可在本会话取证；立即回报交执行方起 `flutter run`，**不要**改试 Appium / `devicectl` 拷 `Documents` / 反复 launch（速判与回报模板见 `references/ios-debug-launch.md`）。
- **沙箱内已知能力限制（iOS 模拟器语义能力）**：XCUITest 驱动（maestro 的 iOS 侧）在嵌套沙箱内起不来
  （`maestro-driver` 数秒内退出，JVM 无限轮询 `127.0.0.1:22087`）⇒ 以下命令在沙箱内**直接 rc=3 快失败**，不重试：
  - `snapshot.sh --platform ios`、`assert_page.sh --platform ios`
  - `maestro/*`（iOS 模拟器路径：`assert.sh` / `tap.sh` / `assert_batch.sh` / `flow.sh`）
  - **降级做法**：UI 判定用 `shot.sh`（截图）+ `logs.sh`（日志）+ 人工/视觉判读；**不要**反复重试或用别的形态试探。
  - **iOS 真机不受限**：走 Appium（`snapshot.sh --platform ios-device` / `appium/driver.py`），沙箱内可用（`--profile ios`）。
  - 需强行试验时：`SNAPSHOT_MAESTRO_TRY=1`（snapshot，默认 45 s 有界等待）/ `MAESTRO_ALLOW_SANDBOX=1`（maestro 脚本，
    可能挂起，需自加超时）。
- **`.debug.env` 现在可读**（read 面对 build / autoDebug / debug 放行 `*.debug.env`）：
  需要键值时可直接 `bash <S>/scripts/safe_run.sh -- cat .debug.env`，或交给 `scripts/_env.sh` 解析。
  `.env` / `.env.*` **仍不可读**，不要尝试绕过。
- **产物落点**：沙箱内可写 `build/`、`docs/test/`、`$TMPDIR`、`/private/tmp`；因此：
  - 截图 → `shot.sh`（自带 `mkdir -p "$LOG_DIR"`）
  - 拉设备文件 → `pull.sh <设备侧路径> [本地名]`
  - 读行区间 → **用 `read` 工具的 `offset`/`limit`**（不是 `sed -n 'a,bp'`）
  - 抽字段 → **`grep -oE` / `grep -E -B/-A`**
  - 去重/排序 → `scripts/sort.sh [-u] [-r] [-n] [-k <列>] [-o <文件>]`；临时探针脚本用 write/edit 工具写到项目 `docs/test/debug-loop/`（edit 面白名单 `docs/test/*`，沙箱 ui profile 可写）；不要在 write/edit 工具里写 `$TMPDIR/opencode/`（edit 面拒）。
- **多步逻辑**：优先写进 skill 内脚本；一次性编排可经入口内联（同段内可用 `&&`，但不得出现下列禁字符）：
  `bash <S>/scripts/safe_run.sh -- sh -c 'cd <项目根> && <命令1> && <命令2>'`。
- **入口命令字符禁令（整条字符串匹配，引号内也算）**：`|`、`>`、`<`、反引号、`$(` 五类字符出现在**入口命令任意位置**（包括单/双引号内、包括 `safe_run.sh --` / Windows `safe_run.cmd --` 后的参数）都会命中全局 guard deny 五件套（`*|*`、`*>*`、`*<*`、`*$(*` 与反引号 deny），整条被拒，与沙箱白名单无关。
  - 多模式匹配：不要写 `grep -E "A|B"` / `logs.sh --grep "A|B"` ⇒ 改用多个 `-e`（`grep -e A -e B`）或分次调用；`logs.sh --grep` 只传单一模式。
  - 不要 `cmd | head` / `cmd | grep` / `2>&1` / `echo x > f`（重定向一律被拒；需要落盘让脚本自带输出或由 write/edit 工具写证据）；`adb shell "... | grep"` 改为单独取全量输出后用 grep 工具筛选。
  - 禁止 `;` / `&&` 串联**裸命令**（绕过沙箱入口）；串联逻辑放进脚本或同一条 `safe_run.sh -- sh -c ...` 的引号内（引号内仍不得出现上述五类字符）。
