# 平台路由 / 模拟器真机 / 平台命令索引（debug-loop SKILL.md 迁入）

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

单元测试（仅 Flutter）：`bash <S>/scripts/test.sh [路径]`；脚本层回归统一入口：`bash <S>/scripts/test_all.sh`（rc `0` 全过 / `1` 有失败 / `2` 用法错），九项清单与测试钩子见 `references/test-all.md`。

## 模拟器 vs 真机

日常调试 + agent 自动化优先模拟器；真机仅用于最终回归验证、性能/功能实测。启动模拟器：Android `flutter emulators --launch <avd_name>`（或 `$ANDROID_HOME/emulator/emulator -avd <name>`）；iOS `open -a Simulator` + `xcrun simctl boot <device_udid>`。iOS 真机前置（USB + 已配对 + 开发者模式）、默认 `--profile`；命令与锁文件见 `references/platform-extra.md`，debug 包运行中取证交回见 `references/ios-debug-launch.md`。

## 平台命令索引

- **Android（`<S>/scripts/android/`）**：命令表见 `references/commands-detail.md`。高频：`build.sh` 未指定模式会补 `--debug`；`run.sh` = force-stop → install → am start（安装耗时不稳，走 `bg.sh`）；等日志签名用 `logwatch.sh <签名> [超时≤100s]`（不要手拼 `adb logcat --pid=$PID` 轮询）；`tap.sh --text` 是字面包含、三失败态均 `rc=1`，目标不在当前屏用 `findtap.sh`。
- **Maestro（`<S>/scripts/maestro/` — Android / iOS 模拟器）**：命令表、可选参数与 YAML 见 `references/maestro-flow-snippets.md`。沙箱内 iOS 模拟器 rc=3 不可用；依赖 Flutter **Semantics Tree**（无文本控件须 App 侧包 `Semantics`）；真机/冷启动首选 `bg.sh` 包装。
- **Vision（`<S>/scripts/vision/`）与 UI 复现循环**：命令与参数见 `references/commands-detail.md`；复现循环、UI 操作优先级、Vision 调用路由与 API Key 见 `references/vision-routing.md`。
- **iOS 模拟器（`<S>/scripts/ios/`）**：命令表与边界见 `references/platform-extra.md`。`build.sh` **只能在宿主机跑**；模拟器 UI 走 Maestro（沙箱内 rc=3 ⇒ 降级 `shot.sh` + `logs.sh`），真机走 `appium/`（需 `IOS_TEAM_ID`）。
- **其他平台（Appium / macOS / Windows）**：命令表与排障见 `references/platform-extra.md`。Appium 不可逆副作用（自动签名会注册设备、占团队年度额度）；Appium 输入默认清空+读回校验，密码 `--mask`、敏感值 `--text-from`；macOS `smart_tap.sh`/`smart_assert.sh` 护栏与排障见 `references/macos-smart.md`。
- **测试分层**：能 unit 不 widget，能 widget 不 integration；integration_test 拆成多个独立 test 文件、模拟器优先、走 `bg.sh`。层级/命令/耗时表见 `references/commands-detail.md`。
