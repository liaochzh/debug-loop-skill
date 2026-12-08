# 故障速查（先查表再试，别重复同一条命令）

> 用法：按「现象」定位行 → 看「判定」确认不是误判 → 按「处置」执行。
> 前置：先跑 `bash <S>/scripts/doctor.sh`，它的 ❌/⚠️ 分级通常已指出一半问题。

## A. 命令层（先排除误判）

| 现象 | 判定 | 处置 |
|---|---|---|
| `shell` 单条命令被秒拒（`cat`/`sed`/`mkdir`/重定向） | **权限面**拒绝，不是环境坏了 | 换脚本或换形态：读区间用 `read --offset`、抽字段用 `grep -oE`、落盘交给 `shot.sh`/`pull.sh` |
| 复合命令（`&&` / `;`）整条被拒 | subagent 档逐段判权，任一段不可达即整条拒 | 多步逻辑写进脚本再 `bash <S>/scripts/…` 调用 |
| `doctor.sh` rc=1 但目标平台能跑 | 阻塞项来自**未配置平台** | `--platform <目标平台>` 过滤后再看 |
| 单条命令失败就宣布「无权限/环境不可用」 | 典型误判（曾有事故） | 先看 doctor 分级；只有 ❌ 才算阻塞 |

## B. 构建与产物

| 现象 | 判定 | 处置 |
|---|---|---|
| `flutter build` 日志长期只有 `Running Gradle task …` | **不是卡死**（实测 debug 构建可达 470s，CPU 极低） | `bg.sh status` 判存活；LOST 才算失败。用 `bg.sh wait --timeout 100` 短轮询 |
| 构建后找不到 APK | flavor/ABI 命名不同 | 看 `build/debug/.last_android_*` 锁文件；或 `.debug.env` 显式 `ANDROID_APK_PATH` |
| `gradlew clean` 后 `build/debug` 空了 | 证据已被清 | 之后每次取证都**先** `pull.sh` 外带；主张按「未验证」重报 |
| 非 Flutter 工程 `install.sh` 报无 APK | 原生工程不自动发现 APK | `.debug.env` 设 `ANDROID_APK_PATH`（或手工写锁文件） |
| 构建在下载/解包依赖阶段就 `EPERM`（Gradle `*.zip.lck`、pub 缓存、Xcode 缓存） | 缓存目录被搬到大盘做成**软链**，沙箱按真实路径判定（已修：`emit_write_path` 双份放行） | 先看 `safe_run` stderr 是否有「无法解析真实路径」；仍失败则把该目录的真实路径贴出来复核 |
| 构建写在 `build/` 里却 `EPERM`，且项目 `build/` 是软链 | 软链目标不在允许的项目根清单内（`/Volumes/**`、`$TMPDIR`、`/private/tmp`、`~/projects/**`） | stderr 有「指向 …（不在允许的项目根清单内）」；把 build 移回项目内，或把项目根本身指到大盘目录 |
| 全新机器首次 `ui` 会话里 adb 起不来 / 报 key 相关错误 | ui profile **不放行** `~/.android` 写（该目录含设备配对私钥） | 先跑一次 `--profile build -- adb start-server` 让 adb 生成 `adbkey`，之后 ui 可正常只读该密钥 |

## C. UI 定位（Android）

| 现象 | 判定 | 处置 |
|---|---|---|
| `ui.sh` 清单为空但页面有内容 | ①Flutter 未暴露语义树 ②dump 在动画中 ③解析失败 | 先 `settle.sh` 重试；仍空看 `共 N 个可点击节点` 与 `count` 是否互相矛盾；确认后改 Maestro 或 Vision |
| `tap.sh --text` 报「页面无可点击节点」 | 页面确实无文本节点 / 全被过滤 | 用 `shot.sh` + 坐标；或 `maestro/tap.sh` |
| `tap.sh --text` 报「未找到」但有候选清单 | 关键词不匹配（字面包含，非正则） | 换更短的稳定子串；`|` 会被截断显示，坐标不受影响 |
| 文本在界面上看得见却点不到（`clickable="false"`） | Compose / RecyclerView 常见 | 用 `findtap.sh`（自动滚动 + 文本节点中心兜底点击，输出会注明兜底） |
| 目标项需要滚动才能看到 | — | `findtap.sh <关键词> --max 6 [--dir up]`，不要手工「滑一次 dump 一次」 |
| 截图抓到过渡态（白屏/半透明） | 动画未结束 | 先 `settle.sh` 再 `shot.sh` |
| `settle.sh` 秒回「已静止」但页面明显在动 | 旧实现（已修）：空 dump 两次哈希相同即判静止。现实现按「语义节点数」判空，空树自动降级整屏像素 | 看 rc=0 输出里的 `判据=`：为 `screen` 且画面仍在动 ⇒ 帧含时钟/视频，加大 `--timeout`（≥15）或改 Maestro `assert.sh` 轮询；`--mode ui` 返回 **rc=3** ⇒ 语义树不可用，改 Maestro / Vision |
| `settle.sh` 返回 rc=3 | **判定不可信**（仅 `--mode ui`）：语义树无内容或 dump 持续失败，**不是**「页面已静止」 | 去掉 `--mode ui` 用默认 `auto`（自动降级整屏像素），或显式 `--mode screen`；⚠️ rc=3 ≠ `bg.sh` 的 3（LOST） |
| `findtap.sh` 首屏就报「语义树无内容」rc=1 | Flutter 未暴露语义树 ⇒ 滑动查找**不可能**命中，故不白滑 `--max` 屏 | 按输出三级降级：`maestro/tap.sh` → Vision 定位 → `shot.sh` + 坐标 `tap.sh`（须先截图确认） |
| `settle.sh` 报「整屏截图始终不可用」rc=1 | screen 阶段 **screencap 一帧都没取到**（命令失败/0 字节），属「判据不可用」而非「页面在动」 | 先 `shot.sh` 验证能否截图；确认是 `screencap -p` 不被支持时改用 `maestro/assert.sh` 轮询或 `logwatch.sh <签名>`，别加大 `--timeout`（无效） |
| 多设备抢焦点 | 脚本取 `adb devices` 首个 `device`，除非显式给了 `ANDROID_SERIAL` | 多台同时在线时用 `ANDROID_SERIAL=<id> bash <S>/scripts/...`（**只认 shell 环境变量**，写 `.debug.env` 会被当未知键忽略；指定的设备不在线会直接失败，不静默换机）；不指定时先 `adb devices` 核实首台就是目标 |

## C2. 输入框类（输错 / 没输进去 / 反复粘贴）

| 现象 | 判定 | 处置 |
|---|---|---|
| 账号变成 `alicealice` / `旧值+新值` | `adb shell input text` 是**追加**语义，没先清空 | `android/input.sh --field 账号 --text …`（内建清空）；iOS 用 `driver.py find-type`（`clear` 默认 true） |
| 只输进去前半截、少了几个字符 | IME 掉字 / 分段过快 | `input.sh --slow`（段间隔 0.6 s）、`--max-retry 2`；仍掉字改 Maestro `eraseText` + `inputText` |
| 输完密码但登录失败，界面看不出来 | 没读回校验，错一两个字也走了下一步 | `--mask` 走长度校验，回报写明「内容未验证」；非密码字段必须有读回一致（`input.sh` 内建） |
| `input.sh` rc=8 | 值里有非 ASCII（中文/emoji），`input text` 不支持 | 改 Maestro 片段 ③（`eraseText` + `inputText`）；**不要**反复重试同一条 |
| 输入后读回为空，但界面上有值 | 密码框语义值恒空 / 只有圆点 | `--mask`；`⚠️ 内容未验证` 必须照写进结论，不要当成校验通过 |
| `input.sh` rc=6，读回是 `••••••`（圆点） | 密码框没加 `--mask`：语义树只给掩码，逐字比对必然不符（2026-11-12 真机实测） | 加 `--mask`（按长度校验）；**不要**靠重试或 `--one-key` 硬顶 |
| 清空失败（rc=5），旧值还在 | 光标不在末尾（`MOVE_END` 未生效）/ 老 ROM 不支持批量 keyevent | `--one-key`（逐发 `KEYCODE_DEL`）；`--clear-only` 单独验证一次再输入 |
| `--clear-only` 报 rc=5，但界面**明明是空的** | 空输入框的 **hint 被语义树当成 `text`**（AccessibilityNodeInfo 行为；实测空搜索框 `text="Search settings"`） | 默认已开**哨兵探测**（输入 1 字符再删掉，读到只剩该字符 ⇒ 判「占位符」）；对输入即触发校验的页面用 `--no-probe` 关闭 |
| `input.sh --field 账号` 报「未找到输入框」，而页面上明明有输入框 | Flutter/Compose 的空输入框**既无 text 也无 resource-id**（实测登录页两个 EditText 都是 `text=""`、无 id） | 用 `--editable-index N`（页面上第 N 个可编辑框，上→下排序）；根治仍是在 App 侧加 `Semantics(identifier:)` |
| 输入/清空后「无法读回输入框」（rc=5/6） | 读回身份依赖 `bounds`（IME 弹出会位移）或关键词（内容一旦被替换就消失） | 用 `--editable-index N` 定位（序号在输入前后稳定，读回也走它）；或给输入框加稳定 id 后用 `--id` |
| `--editable-index 2` 报越界 | 页面语义树里可编辑节点 < N（例如弹层未展开、字段在滚动区外） | `snapshot.sh --json` 数一下 `EditText`/`TextField` 节点；先滚动/展开再定位 |
| `input.sh` rc=7 且提示「未获得焦点」 | 点击没把焦点交给目标框（弹层/键盘遮挡/`clickable=false`），脚本**主动停在删除之前** | 先 `settle.sh` + `snapshot.sh --max 20` 复核位置，必要时收起键盘/滚动后重试；**不要**绕过自检硬发键码（会删到别的框） |
| 反复粘贴（执行器两种输入路径都用上） | 工具选择摇摆：一边 `input text` 一边 `setPasteboard`/`inputText` | **一条任务只选一条输入路径**并写进任务书；失败按上面降级顺序换一次，不要两条路径交替试 |
| 凭据明文出现在会话/日志里 | 用了 `--text <密码>` | 改 `--text-from .debug-login.secret --key PASSWORD`（0600，`init.sh` 已加入 `.gitignore`，输出恒 `****`） |
| 登成了别的账号 / 切号后页面还是上一个号 | 多账号时没指名组，或登录后没断言身份；读回校验只证明「值写进了框」 | 取用带 `--account <组名> --key ACCOUNT\|PASSWORD`（`python3 <S>/scripts/_secret.py list --file .debug-login.secret` 查组名，不含值）；登录后 `assert_page.sh has:<账号标识>`；切号先登出并断言旧标识消失，勿靠「再登一次」覆盖会话 |
| `--account` 报「只能与 --text-from <文件> 同用」 | 写成 `--account a --text x` 或 `--text-from -`（stdin 无组概念），脚本拒掉防「以为切了组、实际没切」 | 改成 `--text-from <凭据文件> --account <组名>`；组/角色不存在也会 rc=2 并列出可用项 |

## C3. 点击未命中类（点了没反应 / 点到了隔壁）

| 现象 | 判定 | 处置 |
|---|---|---|
| 命令 rc=0 但页面没变 | rc=0 **只代表事件已送达**，`tap.sh`/`tap_snapshot.sh`/`findtap.sh` 都不回执 | 用 `tap_verify.sh <关键词> --expect has:<目标页文本>`（点击 + 断言一次完成）；不要凭 rc=0 写「点击成功」 |
| 页面切换后点的还是上一个页面的位置 | `tap_snapshot.sh` 默认复用 ≤60 s 缓存坐标 | 页面切换后加 `--fresh`，或直接改用 `tap_verify.sh`（内部取 fresh 快照） |
| 点在动画中间帧，坐标偏移 | 未等 UI 静止 | `tap_verify.sh` 内建 `settle.sh`；手工路径先 `android/settle.sh` 再定位 |
| 目标 `clickable="false"` | Compose / RecyclerView 常见，事件落到父容器 | `findtap.sh`（文本节点中心兜底）或 `tap_verify.sh`（会在输出里标注 `clickable=false`） |
| bounds 落在屏外 / 被键盘遮挡 | 节点存在但不可见（`offscreen=true`） | 先 `hideKeyboard`/滚动到可见区；`tap_verify.sh` 会警告，别硬点 |
| 重试后出现重复副作用（提交两次、删两条） | 二击纪律缺失 | `tap_verify.sh` 在页面**已变化**时不再重试；危险词（删除/解绑/支付/提交…）默认禁二击，确认可再点才加 `--allow-danger` |
| 点完准备断言，却不知道该断言什么 | 只有「页面变了」没有目标文本 | `--expect none`（主判目标节点消失/节点数变化；**仅文本集变化是弱证据**，自动刷新页会自行漂移 ⇒ 脚本打 `❌ 弱判据` 并按未通过算，确认可接受时加 `--allow-weak`）。点后快照失败判「无法判定」⇒ 不重点、rc=1 |

## C4. 手势与画面判据（双击 / 捏合 / 视频帧）

| 现象 | 判定 | 处置 |
|---|---|---|
| 双击只在真机偶尔生效，两次 `tap.sh` 拼不出双击 | 两次调用的间隔不可控，凑不进双击判定窗（常见 280ms），**不是 App bug** | 用 Maestro `doubleTapOn`（或 Appium 双击）**一次**注入；不要用两条 `tap.sh` 冒充双击 |
| 直播/播放中的截图「每次都不一样」，像素比对全失败 | 每帧画面都在变，md5 / 像素差不是稳定判据 | 先**冻结画面**（暂停或回放到静帧）再截图比对；需要位移时用行/列剖面 SAD 给**有符号**位移；直播态禁止用 md5 判「有没有变化」 |
| 捏合（pinch）在真机注不进去 | Maestro 无 `pinch` 命令，沙箱也无多指注入手段 | 登记「真机未验证」，以单测/代码证据覆盖；不要用坐标序列硬凑后声称验过 |

## D. Maestro

| 现象 | 判定 | 处置 |
|---|---|---|
| 日志停在 `Selected device … port …` 后无输出 | 冷启动被**外层超时杀掉**，不是流程失败 | 先 `adb forward --remove-all` 清残留，再 `bg.sh` 后台重试（或超时 ≥180s） |
| `Element not found` | 真·流程失败（语义树缺该控件） | 无文本控件需 App 侧 `Semantics(label:/identifier:)`；否则降级 `ui.sh`/Vision |
| 单次 60~180s 才成功 | JVM 进程 + 驱动握手 | 一律 `bg.sh` 包装 |

## E. Appium / iOS 真机

| 现象 | 判定 | 处置 |
|---|---|---|
| 首启 page source 只有 ~1KB | Flutter semantics 激活延迟 | 重跑一次 `source.sh` |
| 源里只有「In iOS 14+, debug mode Flutter apps …」 | 设备上是 **debug** 包，且**脱离工具链启动**（JIT 限制页） | 先判包类型：需要语义操作且可接受 AOT ⇒ `ios/build.sh --device`（默认 profile）+ `run.sh --device` 重装；**需要 debug 包本身**（注入/运行中日志）⇒ 不能重装成 profile，唯一通路是宿主 `flutter run`，按 `references/ios-debug-launch.md` 交回并立即停，不试 Appium/拷文件 |
| `No Accounts` / code 65 | Xcode 账号不可用 | 转 WDA 离线路线（`wda_prepare.sh` + 描述文件手签），**不要**自动注册设备 |
| mac2 找不到 Flutter 控件 | upstream 已知限制 | 回退 `macos/smart_tap.sh`（Vision） |

## F. 配置（`.debug.env`）

| 现象 | 原因 |
|---|---|
| `值含非法字符` | 值里出现 `;` / 反引号 / `$(`（防注入，必须改写） |
| `不能以 ~ 开头` / `不能以 - 开头` | 变量不展开、防被当选项；写绝对或相对路径 |
| `LOG_DIR 必须是项目内相对路径` | 禁止绝对路径与 `..` 逃逸 |
| `未知键（已忽略）` | 键名拼错（如 `ANDROID_PACKAGE`），改回 `ANDROID_APP_ID` |
| 引号未闭合 | `KEY="值` 缺右引号 |

## Z. 后台任务与收尾（会话停不下来）

| 现象 | 判定 | 处置 |
|---|---|---|
| 子会话一直 `running`，但两轮结论都已回报 | 某条前台命令超时被 harness 转成后台 shell，进程没回收；结论本身已完成 | 预防：可能阻塞的命令一律 `bg.sh`（含 `install.sh` / `run.sh` / `maestro` / `appium`）；收尾：`bg.sh list` 必须无 `RUNNING`，无用作业 `bg.sh kill <job_id>` |
| 工具返回 `<shell id>` 而不是命令输出 | 命令超过前台超时被转后台 shell，会话内**没有工具**能回收，它会一直占着会话的 `running` | 立即停止等待，回报写明「遗留后台 shell（id + 命令）」。**回收**：父会话发 `DELETE /api/shell/<id>?location[directory]=<该 shell 的 cwd>`（`Authorization: Basic base64("opencode:<service.json 的 password>")`），204 后 GET 返 404 即已移除；无 API 权限时才交用户手动终止。不要反复 follow-up 等它 |
| `bg.sh kill` 报「进程仍存活」 | job 已脱离进程组（`nohup` 兜底路径），负 PID 杀不到 | 按 `bg.sh list`/日志里的 PID 人工终止，并在项目 pitfalls 记账 |
| `android/run.sh` 长时间无输出 | 内含 `install.sh`（`adb install` 耗时不稳），不是启动逻辑卡死 | 走 `bg.sh start android/run.sh`；已装同包只需冷启时用设备侧 `am start`（并记入项目 pitfalls） |

## G. 记录新故障

本表只收「会导致误判或重复踩坑」的条目。新增一行要求：**现象可复现 + 判定依据明确 + 处置可执行**；
一次性的偶发日志不要写进来（会稀释检索价值）。
