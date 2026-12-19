# 流程固化与回放（debug-loop 正文迁入）

## 流程固化与回放（`<S>/scripts/` — 跨平台）

**目的**：同一序列（启动→登录→断言…）不必每次重想一遍。固化产物落项目 `docs/test/debug-loop/flows/`
（`<名>.json` + 自动重建的 `index.md`），沙箱 ui profile 可写，**不依赖 agent 自己写文档**。
通用模板在 `<S>/templates/flows/`（`smoke` / `login` / `collect` / `build-collect`），项目内未命中时自动回退到模板。

| 命令 | 说明 |
|---|---|
| `flow_save.sh --name <名> --platform P [--profile ui\|build\|ios\|macos] --device <D> [--precond 文本] (--step "…" 可重复 \| --steps 文件) [--note 文本]` | 把**已跑通**的序列固化成流程。`--device` 必填（Android serial / iOS UDID / macOS 写 `local`）。校验：cwd 须有 `.debug.env`；步骤首 token 必须是 `scripts/` 下真实脚本；拒收明文秘密（含对密码/验证码类字段用 `--text`）、env 前缀、`&`/`;`/`\|`/重定向/变量展开/`..`/命令替换；`--precond`/`--note`/`--device` 不得含换行（防元数据被解析成额外键）。iOS 收 `run/shot/logs/logclear/install`，macOS 收 `run/shot/logs`，两者另收 `appium/tap\|assert\|flow`。同名覆盖留 `.bak.<时间戳>`。rc：`0` 存 / `2` 用法或校验 / `3` 写入失败或非项目根（缺 `.debug.env`） |
| `flow_run.sh --name <名> [--allow-confirm] [--from-step N] [--dry-run]` | 回放。**非 A 级未授权 ⇒ rc=6 且零设备动作**（不建目录、不跑步骤；`grade` 缺失/坏值一律按需授权处理，fail-closed）。`--dry-run` 只列计划。rc：`0` 全过 / `1` 步骤失败或设备不符 / `2` 用法（含步骤含 `&`/`$`/`..` 等非法形态）/ `3` 流程不存在或非项目根 / `4` 平台不受支持 / `6` 需授权（**步骤脚本自己的 rc=6 只记进步骤表 ⇒ 流程 rc=1**，如 `input.sh` 读回不符） |
| `evidence.sh [--platform P] [--assert 文件] [--has 文本]… [--wait N] [--lines N] [--no-settle] [--no-logs] [--note 文本]`<br>`evidence.sh [--platform P] --artifact` | 一条命令出**取证包** `build/debug/evidence/<ts>/`：`settle → snapshot 摘要 → 日志异常摘要 → 可选断言`，每项一个文件 + `summary.txt` 一行结论。iOS 模拟器语义 rc=3 ⇒ 按既有契约自动降级 `shot.sh` + `logs.sh` 并注明。`--artifact` 走**无设备路径**：读 `build/debug/.last_*` 锁文件输出产物路径 / 是否存在 / `sha256`（目录产物给文件数与 `Info.plist` sha256（macOS bundle 取 `Contents/Info.plist`））；**不给 `--platform` 时扫描全部锁文件**（设备不在线也能校验构建产物），给了则只认该平台且缺锁即失败。rc：`0` PASS / `1` 有失败项 / `2` 用法 / `3` 平台不可判定或非项目根 |

**步骤规范形态（唯一口径，flow_save / flow_run / 模板共用）**：
- 相对 `scripts/` 的**完整路径**：`android/run.sh`、`assert_page.sh`、`maestro/flow.sh`、`evidence.sh`；
- 跨平台流程写 `<platform>/<script>.sh`，回放时按元数据 platform 展开（`ios-device` → `ios`）；
- 一步 = 一条脚本调用：**禁** env 前缀、`cd`、`;`、`&&`、管道、重定向、`$( )`。

**分级（决定能否免确认直跑）**：A 级 = 纯语义步骤 + 有断言 + `profile ui` + Android；
命中以下任一即 **B 级**（回放前必须用户同意）：坐标点击 `tap.sh <x> <y>`、点击关键词命中基线危险词
（删除/解绑/支付/提交/确认…，与 `tap_verify.sh` 同表）、命令串命中扩展危险词（`clean`/`uninstall`/`pm clear`）、
含 `--allow-danger`/`--allow-weak`、`profile≠ui`、**无断言步骤**（观察型，只能声称「已执行」）、iOS/ios-device/macOS。
分级是**启发式护栏，不是唯一防线**；`--allow-confirm` 只在用户明确同意后加。

**失败与续跑（强制）**：
- 回放失败 **禁止整流程重跑**（登录/提交/删除类步骤会重复触发事务）；用 `--from-step N` 续跑，或回退逐步探索。
- 每步结束立即写 `build/debug/flows/<名>-<ts>/journal.jsonl`（被强杀也留现场），失败自动落 `fail-snapshot.txt`。
- 连败 ≥2 次标 `stale`，回放前会告警 ⇒ UI 可能已漂移，失败后更新流程（`flow_save` 覆盖）而不是盲重试。

**设备与凭据**：Android 回放注入 `ANDROID_SERIAL`（不在线 ⇒ rc=1，**不静默换机**）；iOS 真机注入 `IOS_DEVICE_UDID` + `IOS_TARGET=device`；
iOS 模拟器**只校验不注入**（booted 与元数据 UDID 不符 ⇒ rc=1）；macOS 设备字段仅记录 `local`。
凭据一律 `--text-from .debug-login.secret --key <角色>`（密码加 `--mask`），流程 JSON / journal / argv 都不含明文。
