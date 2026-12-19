---
name: debug-loop
description: 多平台自动化调试闭环（Android 真机/模拟器、iOS 模拟器+真机、macOS/Windows）：构建→安装→启动→日志→截图→UI 复现→验证修复。当需要真机/模拟器调试、采集日志、复现 Bug、验证修复、操作 Android UI 时使用。仅用于「真机/模拟器上的运行调试与复现」；不用于编译期报错修复（code-error-fixer）、不用于纯代码审查（review）。
license: MIT
metadata:
  scope: multi-platform（Android 含 Flutter 与原生工程）
  requires: adb / Xcode(simctl + devicectl) / libimobiledevice(idevicesyslog) / macOS(screencapture) / PowerShell(windows)
---

# Debug Loop — Flutter 多平台自动化调试

**脚本为全局单一来源**（本 skill 的 `scripts/` 目录），项目内仅有 `.debug.env` 常量文件。
下文 `<S>` 指本 skill 的 base directory（加载时由系统给出绝对路径）。

## 前置检查（必做）

1. 在**项目根**确认存在 `.debug.env`（Flutter 与原生 Android 工程均可）；不存在则运行 `bash <S>/init.sh`。它由**主 agent / 人工**准备：subagent 无写权限、**不能自举** ⇒ 缺失时登记阻塞并返回，不要重试。
2. `.debug.env` 是 **KEY=VALUE 常量文件**，由 `scripts/_env.sh` **安全解析**（不 `source`、不 `eval`、不展开变量；允许 `export ` 前缀、行尾 ` #` 注释、CRLF；值里含 `;`、反引号、`$(` 会被**拒绝**，防注入）。
3. **一次自检代替逐项探测**：`bash <S>/scripts/doctor.sh [--platform android|ios|ios-device|macos|windows|all]`，rc=0 才继续；rc=1 按提示修复，**不要**再用 `adb devices`、`which xxx` 逐条试探。**「命令被拒」≠「环境不可用」**：先看 doctor 的 ❌ 分级再决定补配置还是改路径。
4. **先读项目台账**（存在则必读）：`docs/test/debug-loop/pitfalls.md`（按项目累积的逐坑表，命中同类症状直接照「处置」做）。收尾用 `bash <S>/scripts/pitfall_append.sh --symptom … --judge … --action …` 把新坑写回。
5. **再查流程库**（存在则必读）：`docs/test/debug-loop/flows/index.md`。**A 级命中**直接 `bash <S>/scripts/flow_run.sh --name <名>` 回放；**B 级命中**先问用户同意再加 `--allow-confirm`；**未命中**走逐步探索，成功后**必须** `flow_save.sh` 固化。细则见 [references/flow-save-replay.md](references/flow-save-replay.md)。

## 执行约定

- 所有脚本必须从**项目根**执行（按 `$PWD` 查找 `.debug.env`，产物写入项目 `build/debug/`）
- **多设备**：默认取 `adb devices` 首台；要指定就带 shell 环境变量 `ANDROID_SERIAL=<设备id>`（`android/*`、`snapshot.sh`、`tap_verify.sh`、`maestro/flow.sh` 同口径；无需拔线/关模拟器）；指定的设备不在线 ⇒ **直接失败**，不静默换机（写进 `.debug.env` 无效）。
- 调用形式（平台分流；沙箱入口为唯一形态）：
  - **macOS / Linux**：`bash <S>/scripts/safe_run.sh [--profile P] -- bash <S>/scripts/<platform>/<script>.sh [args]`
  - **Windows**：`<S>/scripts/safe_run.cmd [--profile P] [--project-root <项目根>] [--timeout N] [--background] -- <cmd...>`（首选 `.cmd`；退出码 `0` / 命令 rc 透传 / `2` 用法 / `117` fail-closed / `124` 超时 / `126` 策略拒绝）
  - 下文命令表的 `bash <S>/scripts/…` 均为**裸形态**，实际执行一律前置 `safe_run.sh`（Windows 用 `safe_run.cmd`）；profile 放行清单见 [references/permission-discipline.md](references/permission-discipline.md)。
- **启动经济**：一次定位设备、一次 dump、一次读日志。禁止用 `--help`、`adb devices`、`ui.sh` 反复探路；脚本的 `💡` 提示优先于自行重规划。
- 解析优先级（由强到弱，**不得跳级**）：**语义/文本定位**（Maestro → `tap_snapshot.sh` → `ui.sh`/`findtap.sh`）＞ **Vision 视觉定位** ＞ **坐标**。坐标是兜底，用前必须 `shot.sh` 看过当前页；用了坐标要在回报里写明「坐标兜底 + 已截图确认」。

## 输入与点击纪律 / 页面观测阶梯（强制）

开工前必读 [references/interaction-discipline.md](references/interaction-discipline.md)：输入一律走 `input.sh`（定位 → 焦点自检 → 清空 → 分段输入 → 读回校验）；点击用 `tap_verify.sh` 带断言回执，`rc=0` 只代表事件送达；观测按 **L0 断言 → L1 摘要 → L2 截图** 逐级取证据，L2 仅 5 类白名单。

## 权限纪律（执行前必读，作为 subagent 时**强制**）

- **唯一执行入口**：macOS/Linux 经 `bash <S>/scripts/safe_run.sh [--profile ui|build|ios|macos] [--project-root <proj>] -- <命令>`；Windows 经 `<S>/scripts/safe_run.cmd [--profile ui|build|ios|macos] [--project-root <proj>] -- <命令>`（转调同目录 `safe_run.ps1`）。白名单外裸跑 / 直接调其他脚本秒拒（结构护栏，不是缺权限）。
- **写面**：项目 `build/`、`docs/test/`、`$TMPDIR`、`/private/tmp`；`--profile build` 才放开整个项目根。`~/.ssh`、`~/.aws`、`~/.gnupg`、`~/.netrc`、Keychains 全拒；`.env*` 读不到，仅 `.debug.env` 可读。
- **`<S>` 必须绝对路径**：`~` / `$HOME` / 相对路径不匹配白名单 ⇒ 秒拒。
- **入口路径固定**：macOS 的 `<S>` = `/Users/lcr/.config/opencode/skills/debug-loop`（软链真名，小写 `projects`）或 `/Users/lcr/projects/debug-loop-skill`；Windows 的 `<S>` = `C:/Users/<u>/.config/opencode/skills/debug-loop` 或 `C:/Users/<u>/projects/debug-loop-skill`（两平台 realpath 都必须写磁盘真名小写 `projects`）。不要用 glob/ls/pwd 查找入口或确认工作目录——工作目录就是任务书给的 `--project-root`。
- **临时探针脚本**：写到项目 `docs/test/debug-loop/` 再用 safe_run 引用（edit 面白名单 `docs/test/*` 且沙箱 ui profile 可写 `docs/test/`）；不要写 `$TMPDIR/opencode/`（write/edit 面拒）或项目 `build/debug/`（subagent 写面 deny），项目内证据产物由脚本自身生成。
- **`117` = 沙箱不可用（fail-closed）**：停下并回报，不得裸跑绕过；其余退出码是脚本自己的（`snapshot.sh` 的 `4` = 语义树为空，属正常观测）。
- **必须交回主 agent**：`flutter build ios`（嵌套沙箱被系统拒，换 profile 也无效）、`devicectl install`（沙箱内能力缺失）、**宿主 `flutter run` 启动 iOS 真机 debug(JIT) 包**（沙箱内两样依赖都被拒；`devicectl process launch` / `run.sh --device` 冷启必停 iOS14 限制页，见 `references/ios-debug-launch.md`）、**起宿主 Appium 服务**（沙箱内起会继承 Seatbelt profile 成残废服务；主 agent 在宿主跑 `bash <S>/scripts/appium/host_server.sh ensure --project-root <项目根>`，子代理只复用，未就绪时 `ensure_appium_server` 返回 rc=3 并给指引）。回报写「需主 agent 在宿主机执行」。
- **沙箱内 iOS 模拟器语义能力不可用**：`snapshot.sh` / `assert_page.sh --platform ios` 与 `maestro/*` 的 iOS 路径 rc=3 快失败 ⇒ 降级 `shot.sh` + `logs.sh`，不重试。
- **禁止（整条命令字符串匹配，引号内也算）**：入口命令内不得出现 `|` / `>` / `<` / 反引号 / `$(`；`;` / `&&` 串联裸命令也禁止（都会绕过沙箱入口或被 guard deny 整条拒）。多模式 grep 用多个 `-e`（`grep -e A -e B`）或分次调用；`logs.sh --grep` 传单一模式；不要 `cmd | head` / `2>&1`。
- 完整判据（`Operation not permitted` 读法、profile 放行清单、Flutter SDK 缓存软链、内联脚本形态）→ `references/permission-discipline.md`。

## 页面快照与断言（`<S>/scripts/` — 跨平台）

命令表（`snapshot.sh` / `assert_page.sh` / `maestro/assert_batch.sh` / `tap_verify.sh` / `tap_snapshot.sh` 的完整参数、耗时、缓存/`--diff`/`--wait` 语义与退出码）见 [references/snapshot-command-tables.md](references/snapshot-command-tables.md)。三条硬约束：
- `assert_page.sh` 是 L0 断言；点击后判「是否到了目标页」用 `assert_page.sh --wait 10`（失败自动附 diff 到 stderr）；iOS 模拟器每次 poll 15 s ⇒ 只跑 1 次，≥3 条断言优先 `maestro/assert_batch.sh`。
- `tap_verify.sh` / `tap_snapshot.sh` 的 `rc=0` 只代表事件已送达，不代表点中；页面切换后 `tap_snapshot.sh` 必须 `--fresh`。
- `snapshot.sh` 退出码：`0` 成功 / `1` 可重试或无基线 / `2` 用法错 / `3` 平台不支持 / `4` 语义树为空 / `5` 快照失败。

## 流程固化与回放（`<S>/scripts/` — 跨平台）

固化产物落项目 `docs/test/debug-loop/flows/`（`<名>.json` + 自动重建的 `index.md`）；通用模板在 `<S>/templates/flows/`。核心命令：`flow_save.sh`（固化已跑通序列，`--device` 必填）、`flow_run.sh --name <名> [--allow-confirm] [--from-step N] [--dry-run]`（非 A 级未授权 rc=6 且零设备动作）、`evidence.sh`（取证包）。分级（A/B 级）、失败续跑、设备与凭据规则见 [references/flow-save-replay.md](references/flow-save-replay.md)；派 autoDebug 前的预检 3 项与回放优先见 [references/dispatch-precheck.md](references/dispatch-precheck.md)。

## 产物解析（多 flavor/ABI/mode 通用）

`build.sh` 未指定 `--release`/`--profile` 时一律补 `--debug`；构建产物按三级解析（显式覆盖 > 锁文件 > 输出目录最新）并写 `build/debug/.last_<platform>_*`；运行时 ID 以产物为准。细则见 [references/artifact-resolution.md](references/artifact-resolution.md)。内测埋点包见 `references/ios-metrics.md`（须宿主机执行，沙箱内 rc=3）。

## 平台路由

| 目标平台 | 脚本目录 | 结构化快照 | 能力 |
|---|---|---|---|
| Android 真机/模拟器 | `<S>/scripts/android/` | ✅ `snapshot.sh` | ★完整：构建/启动/日志/截图/UI 点击滑动（**Flutter 与原生工程均可用**；原生工程无 `build.sh`） |
| Android/iOS 模拟器 语义 UI | `<S>/scripts/maestro/` | —（`assert_batch.sh` 批量断言） | ★无障碍语义定位点击/断言（跨端同 YAML，无需坐标）——**限 Flutter 工程**；⚠️ **iOS 模拟器在沙箱内不可用**（rc=3） |
| iOS 模拟器 | `<S>/scripts/ios/` | ⚠️ 仅沙箱外（`maestro hierarchy`；沙箱内 rc=3 降级为 `shot.sh`+`logs.sh`） | 启动/安装/日志/截图（UI 操作走 Maestro）；构建 `build.sh` **仅沙箱外** |
| iOS 真机 | `<S>/scripts/ios/`（命令加 `--device`） | ✅（需 profile/release 包） | 安装启动（`devicectl`；安装沙箱内不可用）、日志 `idevicesyslog`、截图 `devicectl capture`；**构建 `build.sh --device` 只能在宿主机**。⚠️ debug(JIT) 包只能由宿主 `flutter run` 启动，速判见 `references/ios-debug-launch.md` |
| iOS 真机 语义 UI | `<S>/scripts/appium/` | ✅（Appium page source） | 语义 UI（xcuitest；需 Apple 签名/TeamID）——**限 Flutter 工程** |
| macOS desktop | `<S>/scripts/macos/` | ⚠️ 实验（Appium mac2） | 构建/启动/日志/截图/智能点击（Vision）+ Appium mac2（实验）；坐标点击 `tap_snapshot.sh --platform macos`（实验） |
| Windows desktop | `<S>/scripts/windows/` | ❌ 退回截图 | 构建/启动/日志/截图（需在 Windows 机执行） |

单元测试（仅 Flutter）：`bash <S>/scripts/test.sh [路径]`；脚本层回归统一入口：`bash <S>/scripts/test_all.sh`（rc `0` 全过 / `1` 有失败 / `2` 用法错），九项清单与测试钩子见 [references/test-all.md](references/test-all.md)。

## 长任务后台模式（bg.sh）

`flutter build`（Android 常 >120s / iOS 常 >300s）、`adb install`、Maestro 冷启动（60~180s）会超过 shell 工具 **120s 前台默认超时**被强杀；被 harness 转成后台 shell 后本会话无回收手段、将永久 `running`。凡预估 >60s 或耗时不稳的命令一律 `bg.sh`，**禁止前台直调**：`build.sh`、`install.sh`、`run.sh`、`maestro/*`、`appium/*`、`driver.py`、`integration_test`（`ios/build.sh` 除外，须在宿主机跑）。

```bash
bash <S>/scripts/bg.sh start android/build.sh --debug   # 立即返回 job_id（<1s）
bash <S>/scripts/bg.sh wait <job_id> --timeout 100      # 短轮询，尾附 60 行日志
bash <S>/scripts/bg.sh status <job_id>                   # RUNNING / DONE / FAILED / LOST
bash <S>/scripts/bg.sh logs <job_id> -n 50               # 观察进度
bash <S>/scripts/bg.sh list                              # 最近 10 个 job
bash <S>/scripts/bg.sh kill <job_id>                     # 终止仍在跑的 job（TERM→KILL）
```

- **轮询规范**：`wait` 必须短轮询（`--timeout ≤ 100`，返回 10 就再 wait）；日志静止 ≠ 卡死（Gradle 依赖解析可 8 分钟无输出），判卡死只看 `status` 返回 `LOST` 或进程消失。
- **退出码**：`0` 成功 / `1` 任务失败 / `2` 用法 / `3` 被强杀(LOST) / `10` 仍在执行。
- **收尾自检（回报前强制）**：① `bg.sh list` 只允许 `DONE`/`FAILED`/`LOST`，有 `RUNNING` 先 `wait` 到终态；② 无用途的 `RUNNING` ⇒ `bg.sh kill <job_id>`，不得留着结束会话；③ 若前台命令已被 harness 转成后台 shell ⇒ 立即停止等待，回报写明「遗留后台 shell（id + cwd + 命令）交由父会话或用户终止」。
- 完整细则见 [references/bg-jobs.md](references/bg-jobs.md)。

## 修改脚本前必读

改 `scripts/**/*.sh`（尤其 `bg.sh` / `test_bg.sh`）前先读 [references/script-maintenance.md](references/script-maintenance.md)。两条硬约束：变量后紧跟中文/全角标点时写 `${VAR}`；`usage()` 按内容边界截取头部、**禁止硬编码行号**。

## 模拟器 vs 真机

日常调试 + agent 自动化优先模拟器；真机仅用于最终回归验证、性能/功能实测。启动模拟器：Android `flutter emulators --launch <avd_name>`（或 `$ANDROID_HOME/emulator/emulator -avd <name>`）；iOS `open -a Simulator` + `xcrun simctl boot <device_udid>`。iOS 真机前置（USB + 已配对 + 开发者模式）、默认 `--profile`；命令与锁文件见 [references/platform-extra.md](references/platform-extra.md)，debug 包运行中取证交回见 `references/ios-debug-launch.md`。

## 平台命令索引

- **Android（`<S>/scripts/android/`）**：命令表见 [references/commands-detail.md](references/commands-detail.md)。高频：`build.sh` 未指定模式会补 `--debug`；`run.sh` = force-stop → install → am start（安装耗时不稳，走 `bg.sh`）；等日志签名用 `logwatch.sh <签名> [超时≤100s]`（不要手拼 `adb logcat --pid=$PID` 轮询）；`tap.sh --text` 是字面包含、三失败态均 `rc=1`，目标不在当前屏用 `findtap.sh`。
- **Maestro（`<S>/scripts/maestro/` — Android / iOS 模拟器）**：命令表、可选参数与 YAML 见 [references/maestro-flow-snippets.md](references/maestro-flow-snippets.md)。沙箱内 iOS 模拟器 rc=3 不可用；依赖 Flutter **Semantics Tree**（无文本控件须 App 侧包 `Semantics`）；真机/冷启动首选 `bg.sh` 包装。
- **Vision（`<S>/scripts/vision/`）与 UI 复现循环**：命令与参数见 [references/commands-detail.md](references/commands-detail.md)；复现循环、UI 操作优先级、Vision 调用路由与 API Key 见 [references/vision-routing.md](references/vision-routing.md)。
- **iOS 模拟器（`<S>/scripts/ios/`）**：命令表与边界见 [references/platform-extra.md](references/platform-extra.md)。`build.sh` **只能在宿主机跑**；模拟器 UI 走 Maestro（沙箱内 rc=3 ⇒ 降级 `shot.sh` + `logs.sh`），真机走 `appium/`（需 `IOS_TEAM_ID`）。
- **其他平台（Appium / macOS / Windows）**：命令表与排障见 [references/platform-extra.md](references/platform-extra.md)。Appium 不可逆副作用（自动签名会注册设备、占团队年度额度）；Appium 输入默认清空+读回校验，密码 `--mask`、敏感值 `--text-from`；macOS `smart_tap.sh`/`smart_assert.sh` 护栏与排障见 `references/macos-smart.md`。
- **测试分层**：能 unit 不 widget，能 widget 不 integration；integration_test 拆成多个独立 test 文件、模拟器优先、走 `bg.sh`。层级/命令/耗时表见 [references/commands-detail.md](references/commands-detail.md)。

## 角色协作

- **build**（主代理）：改代码、编排验证；通过 `subagent` 工具（`agent=autoDebug`）把真机操作派给 autoDebug，据返回证据改码后再派回归验证任务。
- **debug**（子代理）：静态根因定位，不动设备、不动代码。
- **autoDebug**（子代理）：本 skill 的真机执行层——启动/UI 操作/抓日志/截图/回归验证，**edit: deny**（构建：Android 可在沙箱内；**iOS 须主 agent 在宿主机跑**）。

## 核心规则

1. 修 Bug 必须先拿真实日志定位根因，禁止猜测
2. 禁止未运行验证就声称修复；修复后重走同一操作序列并附日志证据
3. 不通过吞异常/大范围 try-catch 屏蔽问题；最小修改不动无关代码
4. 同一设备同时仅运行一个 Debug Loop
5. 日志关注点：`[模块][类名]` 前缀日志 + exception/error/fatal
6. 危险操作（解绑/删除/付款类）点击前：优先 `snapshot.sh` + `assert_page.sh` 确认页面，语义树为空（exit 4）才 `shot.sh`
7. `integration_test` 命令同样优先走 `bg.sh` 后台模式；确需前台直调时 timeout ≥ 180s
8. UI 操作优先级：tap_verify.sh（带断言回执）> Maestro > tap_snapshot.sh（页面切换后必须 `--fresh`）> ui.sh/tap.sh/findtap.sh > Vision；任何路径失败先用 `snapshot.sh` 取摘要定位失败层，摘要为空再 `shot.sh`，禁止盲点坐标
9. **输入一律走脚本**（`android/input.sh` / `driver.py find-type`）：先清空再输入、读回校验；禁止临场拼 `adb shell input text`；`rc=0` 只代表事件送达，不代表点中/输入对
10. **每条结论都要绑证据**；没有证据一律写「未验证」，不得写「已修复」
11. **可能阻塞的命令不进前台**：`install.sh` / `run.sh` / `build.sh` / `maestro/*` / `appium/*` / `driver.py` 一律 `bg.sh`；回报前 `bg.sh list` 无 RUNNING（有则 `bg.sh kill`）

## 证据与主张（回报口径）

每条结论后跟证据坐标 `证据: build/debug/<文件>:<关键词/行号>`；`gradlew clean` / `flutter clean` 会清掉证据 ⇒ 被清掉的主张**自动降级为「未验证」**。证据分层表、先分类再改码的边界表与平台故障排查见 [references/evidence-and-triage.md](references/evidence-and-triage.md)（平台常见故障先查 `references/troubleshooting.md`）。

## opencode agent 配置

autoDebug 子代理的**命令细节一律以本文件为准**；其**身份与不可让渡边界**见 `~/.config/opencode/opencode.jsonc` 的 `agents.autoDebug.system`。`references/opencode-agent.jsonc` 仅作指针，不复制正文。
