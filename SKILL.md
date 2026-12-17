---
name: debug-loop
description: 多平台自动化调试闭环（Android 真机/模拟器、iOS 模拟器+真机、macOS/Windows；Android 支持 Flutter 与原生工程）。构建→安装→启动→抓日志→截图→UI操作复现→验证修复。当需要真机/模拟器调试应用、采集 logcat/应用日志、复现 Bug、验证修复效果、操作 Android UI（点击/滑动/截图）时使用。仅用于「真机/模拟器上的运行调试与复现」；不用于编译期报错修复（code-error-fixer）、不用于纯代码审查（review）。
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
2. `.debug.env` 是 **KEY=VALUE 常量文件**（包名/BundleID/AppName + 可选 flavor/scheme/显式产物路径），由 `scripts/_env.sh` **安全解析**（不 `source`、不 `eval`、不展开变量；允许 `export ` 前缀、行尾 ` #` 注释、CRLF；值里含 `;`、反引号、`$(` 会被**拒绝**，防注入）。推断错误可手工修正后重试。
3. **一次自检代替逐项探测**：`bash <S>/scripts/doctor.sh [--platform android|ios|ios-device|macos|windows|all]`
   （`ios` = 模拟器 + 真机都报告；`ios-device` = 只认真机，与 `snapshot.sh --platform ios-device` 同一取值）
   一条命令报告「配置 / 工具链 / 设备 / 产物 / 可选密钥」五类事实（✅ 可用 / ⚠️ 可选缺失 / ❌ 阻塞），
   rc=0 才继续；rc=1 说明有阻塞项，按提示修复，**不要**再用 `adb devices`、`which xxx` 逐条试探。
   > 判据纪律（借 agent-device / MobileBuildMCP 的 doctor 模式）：**「命令被拒」≠「环境不可用」**。
   > 先看 doctor 的 ❌ 分级，再决定是补配置还是改路径；不要凭单条命令失败就宣布环境不可用。
4. **先读项目台账**（存在则必读）：`docs/test/debug-loop/pitfalls.md` 是**按项目累积**的逐坑表
   （症状 / 判据 / 处置 / 证据），命中同类症状直接照「处置」做，不要再自行摸索一遍。
   收尾时用 `bash <S>/scripts/pitfall_append.sh --symptom … --judge … --action …` 把新坑写回（自带落点，子代理可调用）。
5. **再查流程库**（存在则必读）：`docs/test/debug-loop/flows/index.md` 记录**已跑通的步骤序列**（由 `flow_save.sh` 维护）。
   - **A 级命中** ⇒ 直接 `bash <S>/scripts/flow_run.sh --name <名>` 一条命令回放，不要再逐步探索；
   - **B 级命中** ⇒ **先问用户同意**，同意后加 `--allow-confirm` 回放（**未获同意不得自行授权**，见下「流程固化与回放」）；
   - **未命中** ⇒ 走逐步探索；本次全部步骤成功且断言通过后**必须** `flow_save.sh` 固化（下次即一条命令）。

## 执行约定

- 所有脚本必须从**项目根**执行（按 `$PWD` 查找 `.debug.env`，产物写入项目 `build/debug/`）
- **多设备（模拟器 + 真机同时在线）**：脚本默认取 `adb devices` 首台；要指定就带环境变量
  `ANDROID_SERIAL=<设备id>`（`android/*`、`snapshot.sh`、`tap_verify.sh`、`maestro/flow.sh` 同口径；无需拔线/关模拟器）。
  指定的设备不在线 ⇒ **直接失败**，不会静默换机。
  > 只认 **shell 环境变量**：写进 `.debug.env` 无效（那是项目常量档，未知键会被忽略并告警）。
- 调用形式（平台分流）：
  - **macOS / Linux**：`bash <S>/scripts/safe_run.sh [--profile P] -- bash <S>/scripts/<platform>/<script>.sh [args]`
  - **Windows**（无 bash）：`<S>/scripts/safe_run.cmd [--profile P] [--project-root <项目根>] [--timeout N] [--background] -- <cmd...>`
    （`.cmd` 内部转调同目录 `safe_run.ps1`；白名单 / 危险命令 / 敏感路径 / `--net` / `--timeout` / `--background` 由 ps1 执行。
    也可直接调 `<S>/scripts/safe_run.ps1`，但**首选 `.cmd`**。退出码：`0` / 命令 rc 透传 / `2` 用法 / `117` fail-closed / `124` 超时 / `126` 策略拒绝）
  （沙箱入口为唯一形态；`<S>` 软链与 realpath 两形态都在白名单，见「权限纪律」）
  > 下文各平台命令表里的 `bash <S>/scripts/…` 示例均为**裸形态**；实际执行时**一律**前置入口：
  > - macOS：`bash <S>/scripts/safe_run.sh [--profile P] -- <该命令>`
  > - Windows：`<S>/scripts/safe_run.cmd [--profile P] -- <该命令>`（Windows 不执行 `.sh`；`windows/*.ps1` 用
  >   `... -- powershell -NoProfile -ExecutionPolicy Bypass -File <S>/scripts/windows/xxx.ps1 ...` 形态）
  > （profile 放行清单见 `references/permission-discipline.md`）。
- **启动经济**：一次定位设备、一次 dump、一次读日志。禁止用 `--help`、`adb devices`、`ui.sh` 反复探路「确认状态」——脚本自身会给出事实与失败原因；重复探测既慢，又容易把「页面确实是空的」误判成「权限或环境坏了」。需要新事实时先问「上一条证据缺什么」。
- **脚本的 `💡` 提示优先于自行重规划**：失败输出里的处置建议（降级路径、候选清单、`ui.sh rc=N`）就是下一手依据，先按提示做一次再换思路。
- 解析优先级（由强到弱，**不得跳级**）：**语义/文本定位**（Maestro → `tap_snapshot.sh` → `ui.sh`/`findtap.sh`）＞ **Vision 视觉定位** ＞ **坐标**。
  坐标是兜底，用前必须 `shot.sh` 看过当前页；用了坐标就要在回报里写明「坐标兜底 + 已截图确认」。

### 输入与点击纪律（强制）

> 这两条是**真实故障复盘**得来的（2026-11-12）：账号密码「输错一两个字 / 反复粘贴 / 点了没反应」都不是模型手笨，
> 而是缺工具与缺回执 —— 前者迫使 agent 临场拼 `adb shell input text`（不清空、漏特殊字符、掉字），
> 后者让「点没点中」无人判定，最后把「点不中」误报成功能 Bug。

**输入**（登录/搜索/表单一律走脚本，不要拼 `adb shell input text`）：
- `bash <S>/scripts/android/input.sh --field <关键词> (--text <值>|--text-from <凭据文件> [--account <组名>] [--key <角色>]) [--mask]`
  一次调用完成「定位 → **焦点自检** → **清空** → 分段输入 → 读回校验 → 不符重试 1 次」，rc 见命令表。
- **必须先清空再输入**：`input text` 是追加语义，旧内容留着就会变成 `alicealice`（本项目踩过）。
- **必须读回校验**：密码框语义值常为空或圆点 ⇒ `--mask`（只比长度），并在回报里写「内容未验证」。
- **删除/输入前必须确认焦点已进目标框**（`input.sh` 内建 `dumpsys input_method` 自检）。焦点没进去就发
  `KEYCODE_DEL`/文本，会作用在**上一个聚焦元素**上（删掉别人的内容），这类事故比「输错值」更难发现。
- **敏感值走 `--text-from`**（`init.sh` 生成的 `.debug-login.secret`，权限 600、已在 `.gitignore`），
  不要写进任务书/命令行；`--text` 只用于非敏感串。校验用快照含明文，脚本只在临时文件里用它、退出即删；
  `build/debug/interact/*.json` 只记字段/长度，不含值。
- **多测试账号**：凭据文件支持 `[acct:<组名>]` 分组（组内 `ACCOUNT=` / `PASSWORD=`），取用时加
  `--account <组名> [--key PASSWORD]`；`--account` 只能配 `--text-from <文件>`（配 `--text`/stdin 直接 rc=2）。
  ⚠️ 读回校验只证明「值写进了框」，**不证明登的是哪个号** ⇒ 登录后用 `assert_page.sh has:<账号标识>` 断言；
  切号前先登出，别靠「再登一次」覆盖会话。组名可 `python3 <S>/scripts/_secret.py list --file <凭据文件>` 查。
- **中文/emoji 不可用 `input text`**（rc=8）⇒ 改走 Maestro `eraseText` + `inputText`（见 `references/maestro-flow-snippets.md`）。
- iOS 真机同理：`driver.py find-type --clear`（默认开）+ 读回校验（多账号加 `--text-from <文件> --account <组名>`）；`flow` 的 `type` 步骤 `"clear"` 缺省 `true`；
  文本为空一律 rc=2（模板里 `ACCOUNT=` 是空值，别把「什么也没输」当成功）。

**点击**（每次点击都要有回执）：
- 首选 `bash <S>/scripts/tap_verify.sh <关键词> --expect has:<目标页文本>`：一次调用完成
  「settle → 快照 → 语义定位 → 点击 → 断言轮询 → 必要时重试一次」。
- **页面切换后的第一次点击必须用 fresh 快照**（`tap_verify.sh` 内建；`tap_snapshot.sh` 默认复用 ≤60 s 缓存坐标，
  页面已换仍按旧坐标点 ⇒ 典型的「点不中」）。
- `rc=0` 只代表**事件已送达**（`tap.sh`/`tap_snapshot.sh`/`findtap.sh` 都是这个语义）；判「有没有点中」必须靠
  `assert_page.sh --wait` 或 `tap_verify.sh`，**不得**把 rc=0 写成「点击成功」。
- `tap_verify.sh` 重试前置判据：点击后页面**已变化**（目标节点消失 / 节点数变化）即不再点第二次；
  其中**仅文本集变化是弱证据**（自动刷新页会自行漂移），默认按未通过算（`--allow-weak` 才放行）。
  点后快照失败 ⇒ 判「无法判定」，同样**不重点**（fail-closed）；断言路径也不例外。危险词
  （删除/解绑/支付/提交/确认…）默认禁二击，确认可再点时显式
  `--allow-danger`；危险词表只是启发式，**不能当唯一防线**（危险操作前仍要按 L0/L2 确认页面）。

### 页面观测阶梯（强制）

判定页面状态按 L0 → L1 → L2 逐级取证据，**不得跳级，也不得用截图代替可断言的证据**：

| 层 | 手段 | 成本 | 能支撑的主张 |
|---|---|---|---|
| L0 断言 | `assert_page.sh`（Android / iOS / macOS）；点击后用 `--wait N` 轮询 | 1 行输出 | 「界面呈现符合预期」 |
| L1 摘要 | `snapshot.sh`（≤40 行 + 指纹） | ~600 token | 「当前页面有哪些元素」 |
| L1 变化 | `snapshot.sh --diff`（≤20 行变化清单） | ~150 token | 「刚才那一下，页面变了什么」 |
| L2 截图 | `shot.sh` + `Read` | 视觉信息 | 仅「视觉呈现」 |

- 先用 L0：把期望写成断言（`has` / `has-not` / `count` / `match`），拿 rc 与一行结论。
- 断言失败或需看全貌时用 L1：摘要带 `fingerprint`，可判断「页面是否切换」。
- **仅以下 5 类允许 L2**：① `snapshot.sh` exit 4（语义树为空）；② 视觉类问题（遮挡/错位/颜色）与瞬态提示（toast/snackbar/红色报错）；③ 需给人看的取证；④ 坐标兜底前确认；⑤ 危险操作（解绑/删除/付款）点击前确认。
  > ④ 的例外：**与点击同源于同一时刻语义快照**的坐标（`tap_snapshot.sh`、`snapshot.sh --center` + `tap.sh x y`）**不属于坐标兜底**，免 `shot.sh` 前置；危险操作（⑤）仍需确认。
- 截图默认**只报路径、不 `Read`**；确需 Read 须在回报写明理由。
- ⚠️ `snapshot.sh` exit 4 ≠ 页面空白：表示页面无文本/可点击节点（需 App 侧 `Semantics`），不要判成 Bug。
- ⚠️ 指纹只用于「页面稳定时」判切换：自动刷新页（实时预览/时间戳/缩略图）fp 会自行漂移（实测同页 3 秒内 3 个不同 fp）⇒ 这类页面判「点击/跳转是否生效」必须用 `assert_page.sh` 的目标文本，不能只看 fp。
- **判「变了什么」用 `snapshot.sh --diff`**（不要只看 fp）：输出 `+`/`-`/`~text`/`~pos`/`~clickable` 与 header 计数；`~ text` 只代表文本刷新（时间戳），`+` 多 `-` 少通常是跳转后节点更多。它**不省 dump**（仍是一次新快照），省的是 token 与判据。点击后先 `settle.sh` 再 `--diff`，否则满屏 `~pos` 是动画中间帧。
- **点击后判「是否到了目标页」用 `assert_page.sh --wait 10`**（取代「`settle.sh` + 一次断言 + 自行重试」）：轮询到断言通过或超时，Android 单 dump 一轮约 2.5–3 s（`--single-dump` 由 `--wait` 自动带）。**断言失败（rc=1）会自动附「与上一份快照的差异」到 stderr**（基线 = 断言自身轮转出的 `prev`，零额外 dump；`--no-diff` 关）。iOS 模拟器每次 poll 15 s ⇒ 只跑 1 次，优先 `maestro/assert_batch.sh`。
- 通道选择：Android 用 `snapshot + assert_page`（秒级）；iOS 模拟器 ≥3 条 `has/has-not` 用 `maestro/assert_batch.sh`（单次 flow），含 `count/match` 或需摘要用 `snapshot + assert_page`。
- **工程类型差异**（`pubspec.yaml` 存在与否自动探测）：

  | 能力 | Flutter 工程 | 原生 Android 工程 |
  |---|---|---|
  | `shot/tap/swipe/ui/settle/findtap/logs/logclear/logwatch/pull` | ✅ | ✅ |
  | `run.sh`（启动） | ✅ | ✅（无 APK 时跳过安装，用设备上已装版本） |
  | `install.sh` | ✅（需 APK） | 需在 `.debug.env` 设 `ANDROID_APK_PATH`（**不自动发现 APK**） |
  | `build.sh` | ✅ | ❌（封装的是 `flutter build apk` ⇒ 交回主 agent 用 gradle） |
  | `maestro/`、`appium/` | ✅ | ❌（这两处 `_common.sh` 仍有 Flutter 门 ⇒ 直接用 `ui.sh`/`tap.sh`/`findtap.sh`） |

- ⚠️ `gradlew clean` 会清空 `build/debug` ⇒ 证据要及时外带（`pull.sh` 拉出设备文件）。
- `scripts/test.sh`（单元测试）**仅 Flutter 工程**可用（封装 `flutter test`）；原生 Android 工程的测试交回主 agent 用 gradle。
- **依赖安装与升级属于用户动作**：`brew install maestro`、`npm i -g appium`、`sudo automationmodetool …` 等**不自动执行**。
  缺工具时由本 skill 报「缺 X，需用户安装」（doctor.sh 已分级标出），不要 `npx -y xxx@latest` 之类可变版本自举。

### 权限纪律（执行前必读，作为 subagent 时**强制**）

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

| 命令 | 耗时（实测中位） | 说明 |
|---|---|---|
| `snapshot.sh [--platform android\|ios\|ios-device\|macos] [--max 40] [--json] [--center] [--wait-stable] [--single-dump] [--no-cache]`<br>`snapshot.sh --diff [--against <json>] [--max-diff 20]`<br>`snapshot.sh --cache-payload <json> [--platform P]` | Android **5.7 s**（双 dump）；iOS 模拟器 **15.3 s**（`maestro hierarchy`）；iOS 真机 **待实测**；`--diff` 不额外加时（复用本次 dump） | 页面结构化摘要：`i\|type\|text\|id\|bounds\|clickable` + 指纹（`--center` 追加第 7 列 `cx,cy`，无中心为 `-`）。Android 走 `uiautomator dump`（默认双 dump，覆盖语义树懒激活；设备侧 `/sdcard/ui_snapshot.xml`）；**iOS 模拟器走 `maestro hierarchy --compact`**（实测 Appium pageSource 对 Flutter 恒为空树）；iOS 真机/macOS 走 Appium page source。`--json` 为断言/点击专用全量（不截断，每条含 `center`），默认摘要 text 截断 40 字符、最多 `--max` 行。**`--diff`**：输出变化清单（TAB 分隔，取代摘要）——header `# diff baseline=… fp=旧→新 nodes=M: +a -b ~c (text/pos/clickable)` + `+`/`-`/`~text`/`~pos`/`~clickable` 行（≤`--max-diff`，截断补「另有 N 项」；计数恒为截断前全量）。基线优先级 `--against` > `last_snapshot.json` > `prev_snapshot.json`；**隐式基线强制校验 `dialect`+`_meta.platform`**（不符 ⇒ 跳过且不降级读 `prev`，rc=1），显式 `--against` 跨平台只 ⚠️ 仍输出；`--diff`+`--json` 互斥（rc=2）；`--diff` 无基线时 rc=1 但**本次观测仍落缓存**（再跑一次即可看变化）。**缓存**：任一**观测成功**快照（含摘要/`--diff` 模式）落盘 `build/debug/last_snapshot.json`（含 `_meta.platform/ts`）供 `tap_snapshot.sh` 复用与 `--diff` 当基线，写前把旧 `last` 轮转为 `prev_snapshot.json`（**只作 diff 基线，不作坐标来源**）；`--no-cache` 关闭写入。**`--single-dump`**（仅 Android：只 dump 一次，省约一半时间，`assert_page --wait` 轮询自动带上；与 `--wait-stable` 互斥 rc=2；单次观测别默认开——语义树懒激活时可能空树）。**`--cache-payload <json>`**（不 dump，只把已有 `--json` 产物落盘，供 `assert_page --wait` 通过后写缓存；只允许与 `--platform` 同用，其余参数 rc=2；平台无法判定 rc=3，不猜）。退出码：`0` 成功（`--diff` 时无论有无变化）/ `1` 可重试或无可用基线 / `2` 用法错 / `3` 平台不支持（**沙箱内 iOS 模拟器即此情形**，见「权限纪律」）/ `4` 语义树为空 |
| `assert_page.sh --file <断言文件> [--platform P] [--with-logs N] [--no-diff] [--wait N] [--interval S] [--single-dump]` | Android 一次性 **5.7–6.1 s**；`--wait` 每轮单 dump **实测 3.8–4.7 s**（中位 3.84 s vs 双 dump 6.08 s）；iOS 模拟器一次 poll **15–40 s**（实测 39.6 s） | 声明式断言：`has` / `has-not` / `match` / `not-match` / `count <正则> <N>`。输出一行 `✅ 3/3 PASS` 或 `❌ 1/3 FAIL` + ≤5 条差异。**失败自动附 diff**（默认开，`--no-diff` 关）：仅 rc=1 时用**产生该断言结果那轮**的 payload 与基线比对（一次性路径取 `prev`——本次快照刚把旧 `last` 轮转过去；`--wait` 路径优先 `last`，轮询期不写缓存故它就是「轮询开始前那一页」，缺失才退 `prev`），变化清单写 **stderr**（stdout 契约不变），基线缺失/不可解析/方言平台不符则静默跳过。**`--wait N`**（默认 0 = 一次性）：轮询到断言通过或超时——轮询期一律 `--no-cache` + 自动 `--single-dump`（Android），通过后经 `snapshot.sh --cache-payload` 落盘；空树（rc=4）重置连败计数继续等，快照连续 2 次失败放弃（rc=5），rc=3/2 立即透传；断言引擎自身报错（rc=2 用法错 / 5 数据不可解析）也立即透传、不重试；超时报**最后一次成功断言**结果 + `已轮询 N 次 / X.Xs`。⚠️ `--wait 0` 失败仍写 `last` 并轮转 `prev`，`--wait N` 失败/超时**不写**（两条路径下 `prev` 含义不同）。退出码：`0` 全过 / `1` 有失败或 `--wait` 超时 / `2` 用法错 / `3` 平台不可用 / `4` 语义树为空 / `5` 快照失败 |
| `maestro/assert_batch.sh <断言文件>` | iOS 模拟器 **15.6 s**（3 条，单次 flow）；Android 未单独计时 | 多条 `has`/`has-not` 合并为**单个** YAML 单次 `flow.sh`（避免 N 次 JVM 冷启动）；`count`/`match` 无 Maestro 对应物，会明确拒绝。⚠️ 语义为**精确文本、大小写敏感**（同 `assertVisible`）；子串/忽略大小写/数量请用 `assert_page.sh` |
| `tap_verify.sh <关键词> [--expect has:<文本>…] [--expect none] [--wait 10] [--retry 1] [--index N] [--id] [--allow-danger] [--allow-weak] [--platform android\|ios-device] [--dry-run] [--json]` | 待实测（≈ settle + 1 次快照 + `assert_page --wait` 若干轮；替代手工 3–4 轮） | **点击 + 回执**：`settle → fresh 快照 → 语义定位 → 点击 → assert 轮询`；未过时先判「页面是否已变化」，已变化**不再点第二次**（防登录/提交/删除被重复触发），危险词（删除/解绑/支付/提交/确认…）默认禁二击、`--allow-danger` 放开（**启发式，非唯一防线**）。`--expect none` 主判「目标节点消失 / 节点数变化」；**仅文本集变化属弱证据**（自动刷新页倒计时/轮播会自行漂移）⇒ 打 `❌ 弱判据` 并按未通过算，`--allow-weak` 才放行。点后快照失败/不可解析（含断言路径）⇒ 判「无法判定」，**fail-closed 不重点**。android 走 `adb input tap`；ios-device 转 `appium/tap.sh` + `appium/assert.sh`（语义点击，rc 分流：1=未找到/7=驱动失败）；`ios`/`macos`/`windows` ⇒ rc=3 指引 Maestro / smart_tap。现场落 `build/debug/interact/<ts>-tap.json`（不含明文值）。退出码：`0` 通过 / `1` 未达预期或无法判定（附 diff 与降级建议）/ `2` 用法错 / `3` 平台或环境不支持 / `4` 语义树为空 / `5` 快照失败 / `7` 派发失败 |
| `tap_snapshot.sh "<文本>" [--id] [--index N] [--exact] [--dry-run] [--fresh] [--max-age 60] [--keep-cache] [--json] [--platform android\|macos] [--input <snapshot.json>]` | 命中缓存 **<1 s**；无缓存 ≈ 一次 `snapshot.sh` + 点击（Android 合计 ~6 s） | 用快照 `bounds` 的中心点做**坐标点击**（一次快照 → 点击）。匹配语义 = `assert_page` 的 `has`（text∪id、字面包含、忽略大小写；`--exact` 精确且大小写敏感），**是 `tap.sh --text` 的超集**（能点 `clickable=false` 的文本节点，此时打 ⚠️）。**缓存**：复用 `snapshot.sh` 落盘的 `last_snapshot.json`（TTL 默认 60 s、按 `_meta.platform` 校验；点击成功后 `last` 轮转为 `prev_snapshot.json`（只作 `snapshot.sh --diff` 的基线，**绝不**作坐标来源），`--keep-cache` 保留，`--dry-run` 不轮转，`--max-age 0` ≡ `--fresh`）。平台：`android`（`adb input tap`）/ `macos`（`click.sh`，**实验**：`AXFrame` 形态未真机实测）；`ios` ⇒ rc=3 指引 `maestro/tap.sh`，`ios-device` ⇒ rc=3 指引 `appium/driver.py find-click`，`windows` ⇒ rc=3。疑似离屏（负坐标/越界）也打 ⚠️。退出码：`0` 点击完成 / `1` 未命中或 `--index` 越界 / `2` 用法错 / `3` 平台不支持 / `4` 语义树为空 / `5` 快照失败 / `6` 无可用坐标 / `7` 点击派发失败。⚠️ **rc=0 仅表示指令已送达**（`adb input tap` 无回执），是否响应必须另用 `assert_page.sh` 判 |

> 耗时口径：`see_pro` + Android 真机 R58M00TEST1 + iOS 模拟器 iPhone 17e，每项 3 次取中位，已热机（不含首次 JVM/驱动冷启动）。明细见 `docs/test/20261029-assert-timing.md`。
> ⚠️ iOS 模拟器路径**明显慢于 Android**（Maestro 为 JVM 进程，单次固定开销十几秒）：≥3 条断言优先 `maestro/assert_batch.sh`（一次 flow 摊薄），只 1–2 条且需子串/数量断言时用 `assert_page.sh`。

> 断言文件示例（`docs/test/` 下随任务生成）：
> ```
> has 我的设备
> has-not 加载中
> count 在线 3
> ```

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

## 产物解析（多 flavor/ABI/mode 通用）

- `build.sh` 参数透传给 `flutter build`（如 `build.sh --flavor dev --split-per-abi`）；**未显式指定 `--release`/`--profile` 时一律补 `--debug`**（`flutter build apk` 的内置缺省是 release，不补会静默变 release 构建）；无参时用默认 `--debug`，若 `.debug.env` 配了 `ANDROID_FLAVOR`/`IOS_SCHEME` 则自动加 `--flavor`。
- 构建成功后解析实际产物（兼容 `app-<flavor>-<mode>.apk` / `app-<abi>-<flavor>-<mode>.apk` / `<Scheme>.app`），写入 `build/debug/.last_<platform>_*` 锁文件。
- `install.sh`/`run.sh` 按「显式覆盖（`ANDROID_APK_PATH`/`IOS_APP_PATH`/`MACOS_APP_BUNDLE`/`WINDOWS_EXE_PATH`）> 锁文件 > 输出目录最新发现」三级解析；多候选时按设备 ABI 优先（Android）+ mtime 取最新并警告；`flutter clean` 后锁失效自动回退目录发现。
- 运行时 ID 以产物为准：Android 从 APK 提取 package（覆盖 `applicationIdSuffix`），iOS 从 `.app/Info.plist` 读 BundleID；提取失败回退 `.debug.env` 并告警。

> 内测埋点包（`INTERNAL_METRICS` 注入 → 构建 → `strings` 判据 → 还原）的状态机、`--mode` 约束、pending 与 runbook 见
> `references/ios-metrics.md`（须宿主机执行，沙箱内 rc=3）。

## 平台路由

| 目标平台 | 脚本目录 | 结构化快照 | 能力 |
|---|---|---|---|
| Android 真机/模拟器 | `<S>/scripts/android/` | ✅ `snapshot.sh` | ★完整：构建/启动/日志/截图/UI 点击滑动（**Flutter 与原生工程均可用**；原生工程无 `build.sh`，见「执行约定」能力表） |
| Android/iOS 模拟器 语义 UI | `<S>/scripts/maestro/` | —（`assert_batch.sh` 批量断言） | ★无障碍语义定位点击/断言（跨端同 YAML，无需坐标）——**限 Flutter 工程**（原生工程走 `ui.sh`/`tap.sh`）；⚠️ **iOS 模拟器在沙箱内不可用**（rc=3，见「权限纪律」） |
| iOS 模拟器 | `<S>/scripts/ios/` | ⚠️ 仅沙箱外（`maestro hierarchy`；沙箱内 rc=3 降级为 `shot.sh`+`logs.sh`） | 启动/安装/日志/截图（UI 操作走 Maestro，见下）；构建 `build.sh` **仅沙箱外**（嵌套 `sandbox-exec` 被拒） |
| iOS 真机 | `<S>/scripts/ios/`（命令加 `--device`） | ✅（需 profile/release 包） | 安装启动（`devicectl`：**安装沙箱内不可用** ⇒ `run.sh --device` rc=3 并交宿主机；`process launch` 可用）/日志（`idevicesyslog --syslog-relay`）/截图（`devicectl capture`）；**构建 `build.sh --device` 只能在宿主机**（嵌套 `sandbox-exec` 被拒）；等价设 `IOS_TARGET=device`。⚠️ **debug(JIT) 包只能由宿主 `flutter run` 启动**：`devicectl process launch` / `run.sh --device` 冷启必停 iOS14 限制页，且 `flutter-run.log`/Appium/文件日志三条通道随之失效 —— 速判与交回模板见 `references/ios-debug-launch.md` |
| iOS 真机 语义 UI | `<S>/scripts/appium/` | ✅（Appium page source） | 语义 UI（xcuitest；需 Apple 签名/TeamID，见下）——**限 Flutter 工程** |
| macOS desktop | `<S>/scripts/macos/` | ⚠️ 实验（Appium mac2） | 构建/启动/日志/截图/智能点击（Vision）+ Appium mac2（实验）；坐标点击可用 `tap_snapshot.sh --platform macos`（**实验**：`AXFrame` 形态未真机实测） |
| Windows desktop | `<S>/scripts/windows/` | ❌ 退回截图 | 构建/启动/日志/截图（需在 Windows 机执行） |

单元测试与平台无关：`bash <S>/scripts/test.sh [路径]`。
脚本层回归**统一入口**（不需真机）：`bash <S>/scripts/test_all.sh`（rc `0` 全过 / `1` 有失败 / `2` 用法错）。
默认串联九项：`test_common.sh`（.debug.env 解析 + Android 非 Flutter 支持）、`test_bg.sh -f 静态`（语法 + 多字节隐患）、`test_snapshot.sh`（快照解析 + 断言 + 点击选点/缓存 + `--diff` 变化判定 + 断言失败附 diff + `--wait` 轮询 + `--single-dump`/`--cache-payload`，296 项离线用例）、`test_safe_run.sh`（沙箱入口负控制：凭证面/写面/出网面/fail-closed/真机通道/build profile 的 SDK 缓存（含软链解析）/缓存目录软链双份放行、敏感面 deny 顺序、凭证面软链闭合、项目 build 软链闸门（含本体与路径规范化）与 trustd，**90 项**；非 macOS 自动跳过）、`test_build_metrics.sh`（`INTERNAL_METRICS` 内测包状态机：注入/还原/pending/sha 守卫/模式沿用，**27 项**，stub 构建、非 macOS 与沙箱内跳过）、`test_ios_common.sh`（`ios/_common.sh` 纯函数：syslog 行正则转义与头部锚定、App 可执行名四级回退，**12 项**）、`test_interact.sh`（输入/点击回执/坑表：`input.sh` 逐 rc + 清空/掩码/`--append`/`--text-from`/`--account` 账号组/`--editable-index`/占位符哨兵探测、`tap_verify.sh` 的「已变不重点」「危险词禁二击」、`pitfall_append.sh` 去重，**184 项**，adb 桩会在 `ui.xml` 上真改内容）、`test_appium_host.sh`（宿主 Appium 服务管理 + 沙箱内快失败，假 `/status` 服务）、`test_flow.sh`（流程固化/回放/取证：分级五维、B 级 rc=6 零动作、`--from-step` 与越界、journal 即时落、设备注入/不在线/模拟器 UDID 不符、两层危险词表、`evidence.sh --artifact` 的 sha256 与无设备全平台扫描、无 +x 脚本步骤可执行，**146 项**，adb/xcrun 桩 + `FLOW_STEP_DIR` 步骤桩）；加 `--full` 额外跑 `test_bg.sh` 全量行为用例（较慢）。
离线用例的测试钩子（正常使用不要设）：`SNAPSHOT_INPUT=<xml|csv>`（`snapshot.sh` 跳过 dump 走完整解析/写缓存路径）、`SNAPSHOT_BIN=<script>`（`assert_page.sh` / `tap_snapshot.sh` 替换取快照；`assert_page --wait` 通过后的 `--cache-payload` 落盘仍走真实脚本）。

## 长任务后台模式（bg.sh）

`flutter build`（Android 常 >120s / iOS 常 >300s）、`adb install`、Maestro 冷启动（60~180s）会超过 shell 工具 **120s 前台默认超时**被强杀。**前台超时不是「变慢」，是事故**：命令被 harness 转成后台 shell 后，该进程在**本会话内**没有任何回收手段，本会话会永久停在 `running`，只能由父会话经服务端 API（`DELETE /api/shell/<id>?location[directory]=<cwd>`，见 troubleshooting Z）或用户手动终止。

凡预估 >60s、或耗时不稳（安装 / 首次启动 / 驱动握手）的命令，一律 `bg.sh`，**禁止前台直调**：`build.sh`、`install.sh`、`run.sh`（内含安装）、`maestro/*`、`appium/*`、`driver.py`、`integration_test`。

```bash
bash <S>/scripts/bg.sh start android/build.sh --debug   # 立即返回 job_id（<1s）
bash <S>/scripts/bg.sh wait <job_id> --timeout 100      # 短轮询，尾附 60 行日志
bash <S>/scripts/bg.sh status <job_id>                   # RUNNING / DONE / FAILED / LOST
bash <S>/scripts/bg.sh logs <job_id> -n 50               # 观察进度
bash <S>/scripts/bg.sh list                              # 最近 10 个 job
bash <S>/scripts/bg.sh kill <job_id>                     # 终止仍在跑的 job（TERM→KILL）
```

**退出码契约**：`0`=成功 / `1`=任务失败 / `2`=用法错误(参数非法/job 不存在) / `3`=被强杀(LOST) / `10`=仍在执行。
`kill`：`0`=已终止或已结束 / `1`=终止失败（进程仍存活）/ `2`=用法错误或 job 不存在。

### ⚠️ 轮询规范（两条，务必遵守）

1. **`wait` 必须短轮询**：`--timeout ≤ 100`，返回 10 就再 `wait`，循环到 0/1/3。`wait` 自身受 shell 120s 前台超时约束（`--timeout 600` 会在 120s 被外层强杀，job 本身不受影响），单次长 wait 只会拿到误导性返回。
2. **日志长时间无新增 ≠ 卡死**：`flutter build` 可能只有一行 `Running Gradle task …` 持续 8 分钟以上（实测 Android debug 473s，CPU 极低、无文件写入属 Gradle 依赖解析的正常表现）。判定卡死的唯一依据是 `status` 返回 `LOST` 或进程消失，不要因日志静止提前终止或降级。

可包装任意脚本（`android/build.sh`、`maestro/flow.sh <flow.yaml>`、`macos/smart_tap.sh "<kw>"` 等），job 元数据落 `build/debug/jobs/`。
⚠️ `ios/build.sh` **除外**：iOS 构建须在宿主机跑（沙箱内 SwiftPM 嵌套 `sandbox-exec` 被拒），见「权限纪律」。

### 收尾自检（强制，回报前）

1. `bg.sh list`：只允许出现 `DONE` / `FAILED` / `LOST`；仍有 `RUNNING` ⇒ 先 `bg.sh wait <job_id> --timeout 100` 短轮询到终态。
2. 确认无用途的 `RUNNING`（例：已改用 `am start` 冷启、原 `run.sh` 仍在跑）⇒ `bg.sh kill <job_id>`，**不得留着结束会话**。
3. 若某条前台命令已被 harness 转成后台 shell（工具返回 shell id 而非输出）⇒ 该进程无法在会话内回收：立即停止等待，
   在回报里写明「遗留后台 shell（id + cwd + 命令）交由父会话或用户终止」，并继续完成其余可完成步骤。
   **不要**据此反复 follow-up 等待——那只会让本会话一直显示 running。

## 修改脚本前必读

改 `scripts/**/*.sh`（尤其 `bg.sh` / `test_bg.sh`）前先读 `references/script-maintenance.md`：回归怎么跑、钩子的覆盖边界、新增脚本为何无需登记。两条硬约束（有回归守卫）：

- 变量后紧跟中文/全角标点时必须写 `${VAR}` —— macOS bash 3.2 在 UTF-8 locale 下会把全角字符并入变量名（`$VAR（` 被解析成变量 `VAR（…`）
- `usage()` 按内容边界（首个非注释行）截取头部，**禁止硬编码行号**（头部增删注释会泄漏代码行）

## 模拟器 vs 真机

对比表（速度 / 操作稳定性 / 元素定位 / 日志截图）见 `references/platform-extra.md` §模拟器 vs 真机。

**建议**：日常调试 + agent 自动化优先模拟器；真机仅用于最终回归验证、性能/功能实测。

**启动模拟器**：Android `flutter emulators --launch <avd_name>`（或 `$ANDROID_HOME/emulator/emulator -avd <name>`）；iOS `open -a Simulator` + `xcrun simctl boot <device_udid>`。

**iOS 真机**：前置（USB + 已配对 + 开发者模式）、`--profile` 默认构建、`build/run/shot/logs --device` 的命令与锁文件见 `references/platform-extra.md` §iOS 真机（devicectl）；等价开关 `IOS_TARGET=device` / `IOS_DEVICE_UDID`，**默认仍是模拟器**。⚠️ 若任务是 **debug 包运行中取证**（注入日志等），唯一启动方式是**宿主 `flutter run`**，沙箱子代理做不到；看到「In iOS 14+…」限制页即为终止信号，按 `references/ios-debug-launch.md` 回报交回，不要转 Appium/拷文件空转。

**固定设备**：团队统一一个型号（如 Pixel 5 / iPhone 15），永久使用该 UDID/avd，避免每次换设备重新定位坐标。

## Android 命令（<S>/scripts/android/）

命令表（每个脚本的参数、退出码、判据）见 `references/commands-detail.md`。四条高频约束：

- `build.sh` 未指定模式会补 `--debug`；`run.sh` = force-stop → install → am start（**安装耗时不稳，走 `bg.sh`**）
- 等日志签名用 `logwatch.sh <签名> [超时≤100s]`（更长用 `bg.sh` 包装；rc 0/1/2/3），**不要**手拼 `adb logcat --pid=$PID` 轮询
- `tap.sh --text` 是**字面包含（非正则）**，三失败态均 `rc=1`、靠消息区分；目标不在当前屏用 `findtap.sh` 自动滚动查找
- `input.sh` = 定位 → 焦点自检 → 清空 → 分段输入 → 读回校验；`adb input text` **只支持 ASCII**（中文/emoji 走 Maestro）

## Maestro 命令（<S>/scripts/maestro/ — Android / iOS 模拟器）

命令表、可选参数与完整边界见 `references/maestro-flow-snippets.md`（含可复制 YAML）。执行前必记三条：

- **沙箱内 iOS 模拟器不可用**：`safe_run.sh` 下这些脚本直接 rc=3（XCUITest 驱动在嵌套沙箱内不可靠）⇒ 降级 `shot.sh` + `logs.sh`；iOS 真机走 `appium/`
- 依赖 Flutter **Semantics Tree**：无文本控件（Icon/图片按钮/纯 Container）须 App 侧包 `Semantics(label:/identifier:)`；仅支持 iOS 模拟器，不支持真机与 Desktop
- 真机/冷启动单次可能 60~180s ⇒ **首选 `bg.sh` 包装**；日志停在 `Selected device … port …` 之后无输出多为被外层超时杀掉，不是流程失败

## Vision 命令（<S>/scripts/vision/）

命令与参数见 `references/commands-detail.md`（含 `vision_read.py` 全部开关与返回结构）。路由规则见下节。

### Android UI 复现循环
```
run.sh → settle.sh → (tap_verify.sh "目标按钮" --expect has:<目标页文本> | trace 无回执的旧路径)
→ 输入用 input.sh（清空+读回校验），不要再拼 adb input text
→ settle.sh → assert_page.sh （失败先 `snapshot.sh`，exit 4 才 `shot.sh`）
→ logclear.sh → 触发目标操作 → logs.sh 分析
→ 修复后：build.sh → run.sh → 重走同一序列 → logs.sh 验证
```
可复制 YAML 片段与 shell 等价序列见 `references/maestro-flow-snippets.md`（注意 `launchApp` 只用于冷启动冒烟，**复现既有页面状态时不要用**）。
**等日志出现时用 `logwatch.sh <签名> <超时>`，不要自己拼 `adb logcat --pid=$PID` 轮询**（写死 PID 在 App 重启后会僵死成孤儿进程）。判据签名必须先在源码 `grep` 确认真实存在，勿用方法名猜测。
**UI 操作优先级**（效率从高到低）：
1. **`tap_verify.sh 关键词 --expect has:<目标文本>`** — 一次调用拿到「点击 + 回执 + 必要时重试」，是现代替代首选（带断言恒强于任何无回执的旧路径）
2. **Maestro**（`maestro/tap.sh` / `assert.sh` / `flow.sh`）— 语义定位，无需坐标、无需截图；多步/输入用 `flow.sh`（`eraseText` + `inputText`），中文输入只能走这里
3. **`tap_snapshot.sh 关键词`** — 已有 ≤60 s 快照时最快（命中缓存 <1 s），且能点 `clickable=false` 的文本节点；无缓存时 ≈ 一次 `snapshot.sh` + 点击。⚠️ **页面切换后必须 `--fresh`**，否则按旧坐标点
4. `ui.sh` 命中 → `tap.sh --text 关键词` / `tap.sh x y`；**目标不在当前屏**时用 `findtap.sh 关键词`（自动滚动查找+点击，省掉手工「滑一次 dump 一次」）
5. **Vision 智能命令**（语义树缺失/视觉状态判断时；macOS 的 `smart_tap.sh` 见 `references/platform-extra.md`，图像分析见 `references/commands-detail.md` 的 Vision 表）
6. 坐标点击前必须 `shot.sh` + `Read` 确认当前页（属 L2 白名单④；滑动/点击后先 `settle.sh`，避免抓到动画中间帧）
   > 例外：**与点击同源于同一时刻语义快照**的坐标（`tap_snapshot.sh`、`snapshot.sh --center` + `tap.sh x y`）不属坐标兜底，免 `shot.sh` 前置；危险操作仍需确认（白名单⑤）。
   > 2–4 与 6 的 rc=0 **都只表示事件已送达**：必须再用 `assert_page.sh --wait` 判「有没有点中」。

**回退**：Maestro 报错 → 先 `snapshot.sh` 取摘要（含指纹）定位失败层，摘要为空（exit 4）才 `shot.sh`，再降级到 ui.sh / Vision，不得盲点。但**必须先区分「流程失败」与「被超时中断」**：
- 看 `build/debug/maestro_output.log` 停在哪一步。停在 `Tap on …` / `Assert …` 等步骤（如 `Element not found`）→ **真·流程失败**，按上面正常回退。
- 停在启动信息 或 `Selected device … using port …` 之后无输出 → 是 Maestro 冷启动/驱动握手**被外层超时杀掉，不是流程失败**。应先 `adb -s <设备> forward --remove-all` 清理残留端口转发、改用 `bg.sh` 后台模式重试（或把超时提到 ≥180s），**不要据此降级**。

### Vision 调用路由（补充规则）
- `ui.sh` 命中元素 → 直接 `tap.sh`，不调 Vision
- 以下场景必须走 Vision：
  - `ui.sh` 为空/语义树未暴露（Flutter 页面常见；**非 Flutter 页面也空 ⇒ 先怀疑解析失败**，先用 `snapshot.sh` 交叉核对，仍为空再 `shot.sh`）
  - 判断：白屏 / 遮挡 / 错位 / 图片缺失 / loading / empty 状态 / error 文案定位
  - 需要 OCR 读取非控件文本（toast、dialog、snackbar、红色报错）
  - 视觉回归对比（`compare` task）
- Vision 失败（exit 3） → 回退 `ui.sh + logs.sh` 组合判断，不得臆断视觉信息
- **Vision API Key 配置**：`VISION_API_KEY` 可通过 CLI `--api-key`、环境变量、或 `.debug.env` 的 `VISION_API_KEY` 键三级读取。若在 `.debug.env` 中填入真实 Key，务必把该文件加入 `.gitignore`，避免密钥入库。

## iOS 模拟器（<S>/scripts/ios/）

命令表（`build`/`run`/`logs`/`shot`/`logclear` 的开关与退出码）、能力边界与 integration_test 写法见 `references/platform-extra.md` §iOS 模拟器。两条硬约束：

- `build.sh` **只能在宿主机跑**（沙箱内 xcodebuild 的 SwiftPM 解析会嵌套 `sandbox-exec` 被拒）；真机默认 `--profile`（iOS 14+ debug/JIT 限制）
- UI 操作：模拟器走 Maestro（沙箱内 rc=3 不可用 ⇒ `shot.sh` + `logs.sh` 降级）；真机走 `appium/`（需 `IOS_TEAM_ID`）

## 其他平台（Appium / macOS / Windows）

命令表与排障见 `references/platform-extra.md`。执行前必记三条：

- **Appium 不可逆副作用**：路线 A 自动签名会在设备未注册时自动注册设备（占用团队年度额度）并创建/更新描述文件；iOS 真机需 `IOS_TEAM_ID`，且必须是 profile/release 包（debug 包 JIT 受限）。
- **Appium 输入纪律**：默认先清空再输入并读回校验；追加须显式 `--no-clear` / `{"clear": false}` 且不自动重试；密码用 `--mask`，敏感值用 `--text-from <文件>`（多账号加 `--account <组名>`，仅与文件同用）。
- **macOS 智能点击**：`smart_tap.sh` / `smart_assert.sh` 含护栏（置信度 <0.7、危险词、loading/白屏时拒点）；需「屏幕录制」+「辅助功能」权限；排障读 `references/macos-smart.md`。

## 测试分层策略

优先级：**能 unit 不 widget，能 widget 不 integration**；integration_test 拆成多个独立 test 文件、模拟器优先，命令同样走 `bg.sh`（见核心规则 7）。

层级、命令、耗时与依赖表见 `references/commands-detail.md`。

## 角色协作

- **build** (主代理)：改代码、编排验证
- **debug** (子代理)：静态根因定位，不动设备、不动代码
- **autoDebug** (子代理)：本 skill 的真机执行层——启动/UI操作/抓日志/截图/回归验证，**edit: deny**（构建：Android 可在沙箱内；**iOS 须主 agent 在宿主机跑**，见「权限纪律」）

build 通过 `task(subagent_type="autoDebug", prompt="...")` 把真机操作派给 autoDebug；autoDebug 返回证据（日志摘录/截图路径/结论），build 据此改码后再派回归验证任务。

## 核心规则

1. 修 Bug 必须先拿真实日志定位根因，禁止猜测
2. 禁止未运行验证就声称修复；修复后重走同一操作序列并附日志证据
3. 不通过吞异常/大范围 try-catch 屏蔽问题；最小修改不动无关代码
4. 同一设备同时仅运行一个 Debug Loop
5. 日志关注点：`[模块][类名]` 前缀日志 + exception/error/fatal
6. 危险操作（解绑/删除/付款类）点击前：优先 `snapshot.sh` + `assert_page.sh` 确认页面，语义树为空（exit 4）才 `shot.sh`；macOS 路径 `smart_tap.sh` 默认已拒绝危险词（误判才加 `--allow-danger`）
7. `integration_test` 命令同样优先走 `bg.sh` 后台模式；确需前台直调时 timeout ≥ 180s
8. UI 操作优先级：tap_verify.sh（带断言回执）> Maestro > tap_snapshot.sh（页面切换后必须 `--fresh`）> ui.sh/tap.sh/findtap.sh > Vision；任何路径失败先用 `snapshot.sh` 取摘要定位失败层，摘要为空再 `shot.sh`，禁止盲点坐标
9. **输入一律走脚本**（`android/input.sh` / `driver.py find-type`）：先清空再输入、读回校验；禁止临场拼 `adb shell input text`；`rc=0` 只代表事件送达，不代表点中/输入对
10. **每条结论都要绑证据**（见下节）；没有证据一律写「未验证」，不得写「已修复」
11. **可能阻塞的命令不进前台**：`install.sh` / `run.sh`（含安装）/ `build.sh` / `maestro/*` / `appium/*` / `driver.py` 一律 `bg.sh`；回报前 `bg.sh list` 无 RUNNING（有则 `bg.sh kill`）——遗留后台进程会让本会话永久 `running`，父会话无法替你回收

## 证据与主张（回报口径）

**证据分层**（由弱到强，只能声明到证据支撑的那一层）：

| 层 | 证据 | 能支撑的主张 |
|---|---|---|
| 源码推断 | 读代码/调用链 | 「按代码应当…」（不是「实际如此」） |
| 静态检查/单测 | `flutter analyze`、`flutter test` | 「逻辑层无回归」 |
| 构建产物 | `build/debug/.last_*` 锁文件、APK/.app 存在 | 「产物已产出」 |
| 运行日志 | `logs.sh` / `logwatch.sh` 命中签名 | 「该路径本次被执行」 |
| 语义摘要/断言 | `snapshot.sh` / `assert_page.sh` 通过 | 「界面呈现符合预期」 |
| 截图 | `shot.sh`（仅视觉类/取证，默认不 `Read`） | 仅「视觉呈现」 |

**主张映射（强制）**：每条结论后跟证据坐标 `证据: build/debug/<文件>:<关键词/行号>`。
`gradlew clean` / `flutter clean` 会清掉证据 ⇒ 被清掉的主张**自动降级为「未验证」**，不要照抄上一轮结论。

**先分类再改码**：同一现象重试两次仍无新证据时，先判失败边界再决定动哪一层（避免「改 UI 修签名问题」）：

| 边界 | 典型证据 | 处置 |
|---|---|---|
| 应用逻辑 | 业务异常栈、`[模块][类]` 日志 | 交回 build 改码 |
| 构建链 | gradle / xcodebuild 报错 | 核工具链版本、clean 重建（**先外带证据**） |
| 签名/证书 | iOS `No Accounts`、entitlements 缺失 | 用户侧签名配置；**不要**自动注册设备/自动签名（占用团队年度设备额度，见 `references/appium-ios-device.md`） |
| 工程配置 | `.debug.env` 值被拒、manifest/Info.plist 权限缺失 | 修配置，不动业务代码 |
| 设备/账号状态 | 无设备、权限弹窗、账号切换残留 | 重置设备状态后**重走同一序列** |
| 传输/网络 | 超时、DNS、证书错误 | 以日志为准，不要归因到 UI |

平台常见故障（maestro 冷启动被超时杀掉、appium 首启空树、iOS debug 包 JIT 限制、多设备抢占等）见
`references/troubleshooting.md` —— **先查表再试**，不要凭直觉重试同一命令。

## opencode agent 配置

autoDebug 子代理的**命令细节一律以本文件为准**；其**身份与不可让渡边界**见 `~/.config/opencode/opencode.jsonc` 的 `agents.autoDebug.system`（全局一次性配置；权限 pattern 使用仓库绝对路径，换机器需同步）。`references/opencode-agent.jsonc` 仅作指针，不复制正文。
