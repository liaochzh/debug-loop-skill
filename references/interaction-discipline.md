# 输入与点击纪律 / 页面观测阶梯（debug-loop 正文迁入）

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
