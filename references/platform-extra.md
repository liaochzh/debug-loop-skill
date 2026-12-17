# 其他平台命令与排障（Appium / macOS / Windows）

> 由 `SKILL.md` 抽出，内容原样保留。

## macOS 智能命令（<S>/scripts/macos/ + vision/smart_lib.sh）

一体化「截图 → Vision 定位 → Retina 换算 → 点击」，含安全护栏（置信度 <0.7、危险词、页面 loading/白屏/遮挡时拒绝点击）。命令：`smart_tap.sh`（`--dry-run` / `--stable` / `--allow-danger`）、`smart_assert.sh`（`--not-visible`）、`click.sh <x> <y>` 与 `click.sh --activate <AppName>`。
退出码：0=成功，1=未定位/页面不稳定，2=危险词拒绝，3=Vision/截图失败。**前置权限**：终端需「屏幕录制」（截图）+「辅助功能」（点击）。
**首次使用、报 Vision 失败或坐标偏移时必读** `references/macos-smart.md`（完整命令表、护栏阈值 `SMART_MIN_CONF`、排障）。

## Appium 命令（<S>/scripts/appium/ — iOS 真机 / macOS 实验）

无障碍语义定位（同 Maestro 思路），Appium 3 + W3C WebDriver。命令：`doctor.sh`、`source.sh`（导出 page source 排查元素可否寻址）、`tap.sh`、`assert.sh`（0=成立，1=失败，3=驱动/会话错误）、`flow.sh`（真机多步**必须**走单会话 flow）、`wda_prepare.sh` / `wda_sign.sh`（离线准备真机 WDA）。
⚠️ **不可逆副作用**：路线 A 自动签名会在设备未注册时**自动注册设备**（占用团队年度设备额度）并创建/更新描述文件。iOS 真机需 `IOS_TEAM_ID`；设备上必须是 **profile/release** 包（Flutter debug 包 JIT 受限，page source 无业务元素）。
**首次接 iOS 真机必读** `references/appium-ios-device.md`（前置、路线 A/B、xctestrun 约束、mac2 与 Flutter 桌面已知限制）。

**输入纪律（2026-11-12 起）**：`driver.py find-type` 与 flow 的 `{"type":"type"}` 步骤**默认先清空再输入**，
输入后读 `attribute/value` 校验（不符重试一次，仍不符 rc=1）。全量替换是默认语义 —— 需要追加时显式写
`--no-clear`（CLI）或 `{"clear": false}`（步骤）；**追加语义不自动重试**（重试会变成「旧值+文本+文本」）。
密码框加 `--mask`（只比长度）。平台会转换输入时用 `--expect "<期望读回值>"` 额外断言一次（掩码只比长度）。
敏感值用
`--text-from <文件>`（group/other 位须为空）而不是 `--text`，避免密码进会话记录；多账号再加
`--account <组名>`（取文件里 `[acct:<组名>]` 组内的 `--key`，缺省 `ACCOUNT`）。⚠️ `POST /element/{eid}/clear` 对
Flutter 输入框的可靠性仍是**未验证假设**：不可用时自动回退「按当前长度发退格键」。

## macOS（<S>/scripts/macos/）

| 命令 | 说明 |
|---|---|
| `build.sh [flutter build 参数]` | `flutter build macos`（透传；**未指定模式则补 `--debug`**；无参默认 `--debug`） |
| `run.sh` | 直接执行二进制，stdout → build/debug/app.log |
| `logs.sh [行数] [关键词]` | tail app.log |
| `shot.sh` | `screencapture -x -D 1` 主屏全屏（终端需「屏幕录制」权限，否则黑图） |
| `click.sh <x> <y>` | 屏幕 point 坐标点击（需「辅助功能」权限 + cliclick 推荐） |
| `smart_tap.sh "<关键词>"` | 智能点击（截图→Vision→换算→点击，含安全护栏） |
| `smart_assert.sh "<关键词>"` | 智能断言可见性 |

UI 自动化：优先 `smart_tap.sh`（Vision 定位 + Retina 换算 + 安全护栏）；仅简单场景才用 AppleScript；代码级测试用 integration_test。

## Windows（<S>/scripts/windows/*.ps1）

仅在 Windows 机器上执行（Flutter Windows 产物无法跨平台构建）。Windows 无 bash：所有命令经原生入口
`<S>/scripts/safe_run.cmd`（转调 `safe_run.ps1`；策略与退出码见 `references/permission-discipline.md`）执行。
PowerShell 用法（先套入口，`<S>` 用绝对路径）：

```powershell
<S>/scripts/safe_run.cmd --profile build --project-root <项目根> -- powershell -NoProfile -ExecutionPolicy Bypass -File <S>/scripts/windows/build.ps1
<S>/scripts/safe_run.cmd --project-root <项目根> -- powershell -NoProfile -ExecutionPolicy Bypass -File <S>/scripts/windows/run.ps1     # stdout → build\debug\app.log
<S>/scripts/safe_run.cmd --project-root <项目根> -- powershell -NoProfile -ExecutionPolicy Bypass -File <S>/scripts/windows/logs.ps1 -Tail 200 -Filter 关键词
<S>/scripts/safe_run.cmd --project-root <项目根> -- powershell -NoProfile -ExecutionPolicy Bypass -File <S>/scripts/windows/shot.ps1
```

> `safe_run.ps1` 的 `powershell -File <脚本.ps1>` 形态只放行允许根（`$HOME/projects`、`%TEMP%` 及 skill 根）内的脚本；
> 构建类长任务可加 `--timeout N` 或 `--background`（作业文件在 `<root>/build/debug/safe_run/`）。

首次在 Windows 机使用前，按 `references/windows-setup.md` 验证环境。


## iOS 真机（devicectl，2026-10-23 起支持）

- 前置：USB 连接 + 已配对 + iPhone 开启「开发者模式」；签名来自 Xcode 工程 `DEVELOPMENT_TEAM`。
- **真机默认构建 profile**（`--profile`）：iOS 14+ 的 debug(JIT) 包只能由 Flutter/Xcode 启动，`devicectl launch` 会停在 Flutter 限制提示页；`--debug` 仍可构建但需用 `flutter run` 启动。
- `build.sh --device` → `build/ios/iphoneos/*.app`（锁 `.last_ios_app_device`）
- `run.sh --device` → `devicectl device install app` + `process launch`（输出 PID）
- `shot.sh --device` → `devicectl device capture screenshot`（失败回退 `idevicescreenshot`）
- `logs.sh --device [--app-only] [行数] [关键词]` → 读 `build/debug/app_device.log`（后台 `idevicesyslog --syslog-relay | grep "<App 进程名>("` 采集；进程名由产物 `CFBundleExecutable` 推导，`.debug.env` 的 `IOS_APP_NAME` 可覆盖，缺省回退 `Runner`；模拟器日志仍为 `app.log`，两者分文件不交叉）

## 模拟器 vs 真机（选型参考）

| 维度 | 模拟器 | 真机 |
|---|---|---|
| 速度 | **快**（启动快，CPU/GPU 模拟开销小） | 慢（设备性能、安装延迟） |
| Agent 操作稳定性 | **稳定**：分辨率固定（如 Pixel 5 / iPhone 15），无物理按键干扰 | 受分辨率、刷新率、权限弹窗影响 |
| UI 元素定位 | **predictable**：Flutter 语义标签在模拟器上识别率高 | 可能因渲染差异或 Native 权限弹窗失败 |
| 日志/截图 | **纯净**：无额外弹窗，`logcat`/`screencapture` 直接 | 可能需权限确认、弹窗遮挡 |

## iOS 模拟器（`<S>/scripts/ios/`）

前置：Xcode 已装、至少一个模拟器可用（无已启动的会尝试 boot 第一个可用项）。

| 命令 | 说明 |
|---|---|
| `build.sh [--device] [--simulator] [flutter build 参数]` | 默认模拟器（`--debug --simulator`）；`--device` ⇒ 真机（**默认 `--profile`**，debug 受 iOS 14+ JIT 限制）；模拟器透传参数自动补 `--debug`/`--simulator`。⚠️ **只能在宿主机跑**：沙箱内 xcodebuild 的 SwiftPM 解析会嵌套 `sandbox-exec` 被拒 |
| `run.sh [--device]` | 模拟器 simctl install+launch；真机 devicectl install+launch（输出 PID） |
| `logs.sh [--device] [--app-only] [行数] [关键词]` | tail 日志 + 异常摘要：模拟器读 `app.log`；真机读 `app_device.log`。`--app-only` 只留 App 进程行（滤掉 Sandbox/kernel 噪声，实测 1978→575 行） |
| `shot.sh [--device]` | 模拟器 simctl io screenshot；真机 devicectl capture（回退 idevicescreenshot） |
| `logclear.sh [--device]` | 清空日志；`--device` 会**先停常驻 idevicesyslog 采集进程**（按 `syslog.pid` 第 2 行的 UDID 定向，多设备不误杀）再清 `app_device.log`；停不掉时报错不假装成功（真机调试结束后必跑，否则文件持续增长） |
| （UI 操作）`<S>/scripts/maestro/tap.sh` | 语义点击（模拟器），见 `maestro-flow-snippets.md` 的命令表 |

**能力边界**：**iOS 真机** UI 操作走 Appium（`appium/tap.sh --platform ios-device`，需 `IOS_TEAM_ID` 与 XCUITest，属实验路径）；**iOS 模拟器**用 Maestro（`maestro/tap.sh` / `assert.sh`，语义定位无需坐标），复杂多步场景优先 `maestro/flow.sh`。需代码级 UI 测试时才写 integration_test：
```bash
flutter test integration_test/<file>.dart -d <simulator_udid>
```
