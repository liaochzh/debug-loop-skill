# autoDebug 任务派发模板（build → autoDebug）

> 使用时机：build 需要**多步真机操作 / 取证 / 复现验证**时，按本模板组织 prompt 派给 autoDebug。
> 单条简单命令（如截图、抓日志、点一个已知元素）**不要派 autoDebug**，build 直接执行即可。

## 为什么要有模板

autoDebug 早期存在「提前返回」：只执行 2~3 步就返回、或因超时中断、或遇错即弃。
主要原因不是模型能力，而是**派发信息不足**：只说「帮我测一下登录」，没给步骤、完成标准、超时要求。
本模板把「做什么 / 做到什么程度 / 做不到怎么办」三件事写全，显著降低提前返回。

## 模板（复制填空）

```
任务目标：<一句话，如「复现登录后崩溃问题」>

操作步骤：
0. 先跑 `bash <S>/scripts/doctor.sh --platform <目标平台>`：rc≠0 ⇒ 按输出登记的阻塞项回报（**不要自行安装/升级依赖**）
1. <步骤描述>（方式：bg.sh 后台 / 前台；预估超时 <N>s）
2. <步骤描述>
3. <步骤描述>

完成标准：<什么现象算成功，精确可判定>
> 优先写成结构化断言（`has` / `has-not` / `count` / `match`），与「完成标准」二选一即可，
>   不要两处各写一套（数字冲突时模型会服从更近的一处）。断言文件示例：
>   ```
>   has 我的设备
>   has-not 加载中
>   count 在线 3
>   ```
> 判据优先用 `assert_page.sh` 拿 rc + 一行结论；需要看全貌用 `snapshot.sh`（≤40 行摘要）。
> ⚠️ 若判据是日志签名，必须先在源码 `grep` 确认该字符串**真实存在**再用；
>   禁止用方法名猜测（`play()` ≠ `play() called`）。签名写错 → 必然空等到超时。

输入要求（**有输入步骤就必填**）：
- 字段 → 值一律写成 `<secret:KEY>` 引用（多账号写 `<secret:<组名>/KEY>`），**不要写明文**（会话记录/日志会留痕）：
  `账号 = <secret:ACCOUNT>`、`密码 = <secret:PASSWORD>`（来自项目根 0600 的 `.debug-login.secret`）
- Android：`bash <S>/scripts/android/input.sh --field 账号 --text-from .debug-login.secret --key ACCOUNT`
  （多账号加 `--account <组名>`：取文件里 `[acct:<组名>]` 组内的 `--key`，缺省 `ACCOUNT`；组名可用
  `python3 <S>/scripts/_secret.py list --file .debug-login.secret` 查，不含值）
  密码加 `--mask`；中文/emoji ⇒ 改 Maestro `eraseText` + `inputText`（`input.sh` 会 rc=8）
- 输入框**既无 text 也无 id**（Flutter/Compose 常见）⇒ 用 `--editable-index N`（页面上第 N 个可编辑框，上→下排序；
  先 `snapshot.sh --json` 数一下）。不要用「上一次的输入内容」当 `--field`：内容一被替换，读回就找不到框
- iOS 真机：`driver.py find-type --value 账号 --text-from … --key ACCOUNT [--mask]`
- **禁止自行拼 `adb shell input text` / `setPasteboard`**；一条任务只用一条输入路径，失败按降级换一次即可
- 回报里必须写「读回校验」结果：一致 / 只比长度（掩码，内容未验证）/ 读回失败

点中判据（**有点击步骤就必填**）：
- 每条点击必须写「点完看到什么」：`--expect has:<目标页文本>`，或 `--expect none`（无稳定文案时）
- 首选 `bash <S>/scripts/tap_verify.sh <关键词> --expect has:<文本>`：一次完成点击 + 断言 + 必要重试
- **`rc=0` 只代表事件已送达**，不得据此写「点击成功」；未达断言时按 rc=1 回报并附 diff
- 危险操作（删除/解绑/支付/提交）**不要**给 `--allow-danger`，未说明时默认禁二击

失败处理：
- 若 <关键定位步骤> 找不到目标元素：先 `snapshot.sh` 取摘要（需要全量用 `--json`）定位失败层；仅当 exit 4（语义树为空）才 `shot.sh`，再降级 Maestro / Vision
- 目标需要滚动才可见：用 `android/findtap.sh <关键词>`（自动滚动查找+点击），不要手工「滑一次 dump 一次」；若它首屏即返回 rc=1 且报「语义树无内容」，说明页面无语义树，**不要再滑**，按输出降级 Maestro → Vision → 坐标
- 截图/元素像是过渡态（白屏、半透明、列表抖动）：先 `android/settle.sh` 再取证，避免把动画中间帧当页面错乱；它返回 **rc=3** 表示判定不可信（语义树不可用），不是「已静止」——改用默认 `auto` 或 `--mode screen`
- 若 Maestro 报错：查 build/debug/maestro_output.log，区分「流程失败」与「被强杀（LOST）」
- 某步连续失败 2 次（= 原命令重试 1 次 + 降级 1 次，共 3 次执行）即停止并回报，不要反复重试

超时要求：可能阻塞的命令（`build.sh` / `install.sh` / `run.sh` / `maestro/*` / `appium/*` / `driver.py`）**一律** `bg.sh` 后台模式；
          等待时短轮询（wait --timeout 100 循环调用），直到拿到退出码 0/1/3 才算结束；日志长时间无新增不等于卡死，勿提前终止。
          等日志签名出现用 `logwatch.sh <签名> <超时>`（动态跟随 PID）；超时须 ≤100，更长等待用 `bg.sh` 包装。
          禁止自己拼 `adb logcat --pid=$PID` 轮询。
          ⚠️ 等待页面就绪**不要写裸 `sleep N`**（不在子代理 shell 白名单，会被秒拒）：
          用 `bash <S>/scripts/android/settle.sh`（等 UI 静止）或 `adb shell sleep N`。
          ⚠️ 目标页面前提（登录页 / 已登录 / 首启协议页）**必须写明是否允许清数据**；
          未写清时子代理可能自行 `adb shell pm clear`，导致复现前提漂移。

回报要求：执行完所有步骤后统一输出，含步骤完成表；命中 autoDebug 的中止白名单（见其 system）才可提前停止
          **回报前必须 `bg.sh list` 确认无 RUNNING**（有则 `bg.sh kill <job_id>`）；若某条前台命令已被
          harness 转成后台 shell（工具返回 shell id），登记为第 7 类中止条件：「遗留后台 shell（id + cwd + 命令）交由父会话或用户终止」
          每条结论后必须跟证据坐标 `证据: build/debug/<文件>:<关键词/行>`；**不得仅用截图作证据**
          （截图默认只报路径、不 Read；确需 Read 须写明理由）；拿不到证据就写「未验证」，不得写「已修复」
```

## 回放任务书（命中流程库时用）

项目已有固化流程时，**不要再写步骤清单**：直接派回放，让子代理一条命令跑完整个序列。
流程库位置 `docs/test/debug-loop/flows/index.md`（`flow_save.sh` 维护，A 级可免确认直跑，B 级需用户同意）。

```
任务目标：回放固化流程 <流程名>（<平台>），并回报每一步的 rc 与证据

授权声明：<二选一，必须显式写一句>
  - 「本流程为 A 级，已核对 index.md 分级为 A，允许直接回放。」
  - 「本流程为 B 级，**用户已明确同意本次回放**（同意原文：<引用>），授权使用 --allow-confirm。」

操作步骤：
0. 先跑 `bash <S>/scripts/doctor.sh --platform <目标平台>`：rc≠0 ⇒ 登记阻塞项回报（不自行安装依赖）
1. `bash <S>/scripts/flow_run.sh --name <流程名> [--allow-confirm]`
   （超过 60s 用 `bg.sh start scripts/flow_run.sh --name <流程名> …` 后台跑，再短轮询 `bg.sh wait`）
2. 若第 1 步 rc=0：读 `build/debug/flows/<流程名>-<ts>/journal.jsonl` 与各 `stepN.log`，逐条回报
3. 若 rc=1（某步失败）：**禁止整流程重跑**。按 journal 定位失败步，用 `--from-step N` 续跑，
   或回退到逐步探索（按本文件「模板」写下一步）；成功后续跑或更新流程

完成标准：`flow_run.sh` rc=0，且 journal 每步 rc=0；观察型流程（无断言步骤）只能声称「已执行」

回报要求：
- 逐步骤表：`第 N 步 | 命令 | rc | 耗时`（取自 journal.jsonl）+ 每条结论后的证据坐标 `证据: build/debug/…`
- `flow_run.sh` **rc=6 ⇒ 登记「需授权」直接回报**（附流程名与 B 级原因），
  **不得**自行加 `--allow-confirm`、不得改用逐步探索绕门禁、不得换形态反复试探
- 回放失败 ⇒ 附失败步日志末 15 行与 `fail-snapshot.txt` 摘要；写明建议的 `--from-step N`
- 不得仅用截图作证据（截图只报路径、不 Read）
```

**硬条款（不可越过）**：**未获用户明确同意，不得授予 `--allow-confirm`**。
`index.md` 标 B 级 = 该流程含坐标点击 / 危险词 / 放宽 profile / 降级平台 / 无断言之一；
同意只能来自用户本人（build 派发前须先 `question` 用户），子代理不得自行判定「这次应该没事」。
缺授权时正确的动作是**登记 rc=6 并回报**，不是绕过门禁。

## 命令形态（最容易一次性废掉整轮任务的地方）

autoDebug 的 shell 权限是**按命令串前缀匹配**的：`shell *` = deny，只放行平台对应的 safe_run 入口
（macOS：`bash /Users/<u>/.config/opencode/skills/debug-loop/scripts/safe_run.sh *` 与 realpath 形态；
Windows：`<S>/scripts/safe_run.cmd *`（首选）与 `<S>/scripts/safe_run.ps1 *`），另外 `* > *` / `* >> *` = deny。
所以下列写法**整轮会被 tool-level 拒绝**，子代理只会把每条记为 UNVERIFIED 返回（不会换种写法重试）：

| 任务书里不要这样写 | 后果 | 正确写法 |
|---|---|---|
| `cd <项目根> && bash <S>/scripts/snapshot.sh …` | 串首是 `cd` ⇒ 秒拒 | 用 shell 工具的 **`workdir` 参数**；命令串只写 `bash <S>/scripts/safe_run.sh …` |
| `ANDROID_SERIAL=x bash <S>/scripts/snapshot.sh …` | 串首是 `VAR=` ⇒ 秒拒 | `… --project-root <PR> -- env ANDROID_SERIAL=x bash <S>/scripts/snapshot.sh …` |
| `bash <S>/scripts/… > out.log` / `>>` | `* > *` deny ⇒ 秒拒 | 不重定向：证据**内联**回报（每条 ≤5 行）；要读文件用 `read`/`grep` 工具 |
| `bash <S>/scripts/… \| head -5` | 管道易被拒 | 用脚本自带 `--max N` 限行 |
| `~/.config/…`、`$HOME/…`、`/Users/<u>/Projects/…`（大写 P） | 白名单是**字面量**比较 | 只用 `/Users/<u>/.config/opencode/skills/debug-loop` 这一形态 |

**写法要求**：每一条命令都写成（按目标机平台选一行）
- macOS：`bash /Users/<u>/.config/opencode/skills/debug-loop/scripts/safe_run.sh --profile ui --project-root <项目根绝对路径> -- <命令...>`
- Windows：`C:/Users/<u>/.config/opencode/skills/debug-loop/scripts/safe_run.cmd --profile ui --project-root <项目根绝对路径> -- <命令...>`
  （或 realpath `C:/Users/<u>/projects/debug-loop-skill/scripts/safe_run.cmd`；Windows 无 bash，`.sh` 脚本不可直接执行）

任务书里要把 `<S>`、`<项目根>` **展开成绝对路径字面量**，子代理不会替你展开。

两个连带坑：

- `maestro/*` 家族硬要求 cwd 有 `pubspec.yaml`（Flutter 门禁），非 Flutter 工程在门禁处 exit 1，
  连 `🎭 平台: … | 设备: …` 那行都打不出来。要验「maestro 选设备」就在临时目录备一个只含
  `pubspec.yaml` + `.debug.env` 的最小工程根（主 agent 准备，子代理没有写权限）。
- 工作目录 ≠ 项目根：脚本按 `$PWD` 找 `.debug.env`，而 `--project-root` 只决定沙箱写面。
  两者都给，且 `workdir` 必须等于 `--project-root`，否则脚本看不到 `.debug.env`。

## 派发前自检清单

- [ ] **命令形态**是否全部按 §命令形态 写（mac 每条以 `bash <S>/scripts/safe_run.sh …` 开头、Windows 每条以 `<S>/scripts/safe_run.cmd …` 开头、绝对路径字面量、无 `cd`/`&&`/重定向/行首 `VAR=`；`workdir` = `--project-root`）？写错一条即整轮 UNVERIFIED
- [ ] **是否先查过流程库**（`docs/test/debug-loop/flows/index.md`）？A 级命中就别写步骤清单（改派回放）；B 级命中必须先 `question` 用户同意，任务书里带授权声明；未命中才走逐步探索
- [ ] 回放单是否写了「rc=6 ⇒ 登记需授权回报，不得自行 `--allow-confirm`」？是否写明「回放失败禁整流程重跑，用 `--from-step` 或回退探索」？
- [ ] `.debug.env` 是否已就绪（主 agent/人工在项目根准备好）？autoDebug 档**没有写权限**、**不能自举** ⇒ 缺失时它会直接登记阻塞返回
- [ ] 是否要求先跑 `doctor.sh`（一次自检代替逐项探测），且写明「缺依赖只回报、不自行安装」
- [ ] **iOS 真机 / macOS mac2 单**：主 agent 是否**已在宿主**起好 Appium 服务？
      `bash <S>/scripts/appium/host_server.sh ensure --project-root <项目根绝对路径>`（**不经 safe_run**，幂等可重复跑）。
      沙箱内**起不了**服务（Seatbelt profile 子进程继承且终身不可脱 ⇒ 残废服务），子代理只复用；
      未就绪时 `ensure_appium_server` 返回 **rc=3** 并打印宿主命令 ⇒ 任务书里要写明「rc=3 即登记阻塞交回主 agent，不要重试、不要试图在沙箱内起服务」
- [ ] **iOS 真机 debug 包单**：产物是否含 `kernel_blob.bin`（⇒ debug/JIT）？若是且需要「运行中注入 / 运行中日志」⇒ 唯一启动是**宿主** `flutter run -d <udid> --debug --flavor <flavor> | tee <log>`（沙箱禁 xcodebuild + devicectl install）。任务书二选一写清：① 由主 agent/用户**先起** `flutter run`，子代理只做 attach/取证（`.debug.env` 设 `IOS_ATTACH_ONLY="1"`）；② 让子代理「命中限制页 / 缺 `flutter-run.log` / Appium 拒连即回报，附宿主命令，不试其它通道空转」。不得让子代理冷启 debug 包去做注入取证（必停限制页，见 `references/ios-debug-launch.md`）
- [ ] 若目标工程**不是 Flutter**（无 `pubspec.yaml`）：任务里是否已写明「**跳过 Maestro / Appium**（这两处仍有 Flutter 门），直接用 `android/ui.sh` · `tap.sh`」「**不跑 `build.sh`**（构建交回主 agent）」
- [ ] 完成标准是否已写成断言（优先）或至少可机器判定；是否写明「不得仅用截图作证据」
- [ ] **是否写明起始页面状态**（登录页 / 已登录 / 首启协议页）以及**是否允许清数据**？未写清时子代理会自行 `adb shell pm clear`，复现前提漂移
- [ ] 等待页面就绪是否用 `android/settle.sh` 或 `adb shell sleep N`（裸 `sleep` 不在白名单，会被秒拒）
- [ ] 步骤是否**编号、具体、可执行**（而不是「测一下登录」这种模糊描述）
- [ ] **有输入步骤**时：字段→值是否写成 `<secret:KEY>`（多账号 `<secret:<组名>/KEY>`，无明文）？是否指明走 `input.sh` / `find-type`（多账号带 `--account <组名>`），并要求回报「读回校验」结果？
- [ ] **有点击步骤**时：每条点击是否写了「点完看到什么」（`--expect has:…` / `none`）？是否说明 `rc=0 ≠ 点中`？
- [ ] 完成标准是否**可判定**（有明确日志关键字或页面元素，而非「看起来正常」）
- [ ] 若判据是日志签名：是否已在源码 `grep` 确认该字符串存在（防 `play() called` 这类凭空签名）
- [ ] 预估 >60s 或耗时不稳的命令（含 `install.sh` / `run.sh`）是否已标注走 `bg.sh`，且等待方式是**短轮询**而非单次长 `wait`
- [ ] 是否要求「回报前 `bg.sh list` 无 RUNNING」并把「harness 转出的后台 shell」列为可中止情形（遗留进程会让子会话永久 running）
- [ ] 是否说明「日志无新增 ≠ 卡死」，避免 agent 因日志静止而提前放弃
- [ ] 关键定位失败时是否给了**降级路径**
- [ ] 重试阈值是否与 autoDebug 的「三级重试」一致（共 3 次执行 / 连续失败 2 次即停）

> 重试阈值务必与 autoDebug system 的「失败处理」小节保持一致：原命令重试 1 次 → 降级 1 次 → 停止回报。
> 两处数字冲突时模型会服从更近的任务 prompt，从而跳过降级、直接放弃——正是本模板要防的问题。

## 反例（会导致提前返回）

| 写法 | 问题 |
|---|---|
| 「跑一下登录流程」 | 无步骤、无完成标准，autoDebug 自行发挥 |
| 「构建然后安装」 | 未说装到哪台设备、用什么方式、判据是什么 |
| 「点登录按钮」 | 单步简单命令，派 autoDebug 反而更慢（应走 build 的「真机验证快捷通道」直接执行） |
| 「用 autoDebug 跑 iOS 真机 debug 包做注入取证」 | 沙箱无法 `flutter run`/冷启必停限制页；应主 agent/用户先起 `flutter run` 再只派 attach/取证，或直接交回执行方（见 `references/ios-debug-launch.md`） |