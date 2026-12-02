# debug-loop skill：settle/findtap 判据 + 文档下沉（baton）

> 最后更新：2026-11-18
> 本文件 owner：`~/.config/opencode/skills/debug-loop` 这条线（**目录级软链** → `~/Projects/debug-loop-skill`，GitHub `liaochzh/debug-loop-skill`，private）。方案与审查（r1「需修改」→ r2「有条件通过」）已归档：`docs/archive/2026-11-debugloop-next与iOS回退.md`（内部归档，不入库；原 `plan/20261027-debugloop-next{,.review}.md`、`review/debugloop-next{,.r2}.md`、`review/20261104-ios-sandbox-fallback-appium-pointer{,.r2}.md`）。

## 模块结构
- skill 根：`~/.config/opencode/skills/debug-loop` → 软链到 `~/Projects/debug-loop-skill`（**2026-10-28 起是 git 仓库**，局部 `user.email=liaochzh@gmail.com`；文档已从 `~/docs/` 迁回本仓 `docs/`）
- 历史回滚点：`~/debug-loop-snap-20261027/`（入库前的快照；现可直接 `git revert`/`git checkout`）
- 判据公共段：`scripts/android/_common.sh`（`MIN_DUMP_BYTES` / `SETTLE_MIN_PNG_BYTES` / `SETTLE_FRAME_ALARM` / `ui_has_semantics()`）
- 被测对象：`scripts/android/settle.sh`、`scripts/android/findtap.sh`
- 回归：`scripts/test_common.sh`（G1–G13，120 项）、`scripts/test_bg.sh`（**223 项**，约 35s；含 `bg.sh kill` 用例 8 条）、`scripts/test_safe_run.sh`（90 项）、`scripts/test_build_metrics.sh`（27 项）、`scripts/test_ios_common.sh`（12 项）、`scripts/test_interact.sh`（184 项）、`scripts/test_appium_host.sh`（70 项）、`scripts/test_flow.sh`（146 项）；`scripts/test_all.sh` 串联九项
- 文档：`SKILL.md`（394 行）+ `references/{commands-detail,script-maintenance,macos-smart,appium-ios-device,maestro-flow-snippets,troubleshooting,autoDebug-task-template}.md`

## 关键约束
- `settle` 判据是**语义节点数**（`ui_has_semantics`），**不是字节数**；字节只做完整性下限（256 B），整屏截图另有下限（1024 B）。
- 采样三态 `ok_has_semantics` / `ok_empty` / `fail`，**fail 与「无内容」不可混**；任何丢弃帧的分支必须清 `PREV`（否则槽位轮转 ⇒ 同路径自比 ⇒ 假「已静止」，这是本项目踩过的真坑）。
- rc 契约：`0` 静止（必带 `判据=ui|screen`）/ `1` 超时或判据不可用 / `2` 用法 / `3` 判定不可信（**仅 `--mode ui`**）。本 3 ≠ `bg.sh` 的 3=LOST。
- 设备侧固定 `/sdcard/ui_settle.xml`，**不得**复用 `ui.sh` 的 `/sdcard/ui.xml`。
- `findtap` 语义树为空 = **rc=1 立即失败**（不白滑 `--max` 屏），降级顺序 Maestro → Vision → 坐标。
- 静态组会拦两件事：`bash -n`；`$VAR` 紧跟非 ASCII（必须写 `${VAR}`）。

## 已完成
- 四项遗留全部落地：settle 三态+auto 降级+预算感知；findtap 快速失败；`SKILL.md` 417→371（macOS/Appium 下沉为摘要，必备命令名写死）；复现循环与 Maestro 片段接入。
- 两轮代码审查闭环（P1 假阳性回归 + N-1 降级出口丢失均已修）；G12 从 0 扩到 44 条断言。
- 收尾清理：`SKILL.md` 的「152 项」改 215（实测 33s）；「仓库已挂 hooks」改为条件句（本机 `~/.config/opencode` 不是 git 仓库、无 `hooks/`）。
- 真机冒烟（R58M00TEST1 / Samsung Settings）：settle 三模式 rc=0；findtap `Display` 第 1 屏、`About phone` 第 3 屏命中。
- 真机 Flutter 复跑（sample_pro）：列表/实时/全屏三页 settle 均 rc=0，`findtap "Playback"` 第 1 屏命中；取得单帧成本（dump 2.43s / screencap 0.42s）。
- **空树分支真机验证**（一次性 CustomPaint 工程）：auto 降级 → `判据=screen` rc=0；`--mode ui` rc=3；`findtap` 首屏 rc=1；空树 dump 实测 **3418 B**。

## 未完成
- **真实账号登录闭环**：输入管线已在真机验证（见上），但「登录后断言账号身份」仍需一个有登录页且含可用测试账号的工程（本机装有的 `com.xiaotunsmart.tonge` / `com.yueying.*` 均处于已登录态，不动其会话）。届时跑两组凭据各登录一次，密码 `--mask`，`assert_page.sh has:<账号标识>`。
- 无（空树分支已于 2026-10-27 用一次性 Flutter 工程在真机验证并通过：auto 降级 rc=0 / `--mode ui` rc=3 / findtap rc=1）。
- `screen` 模式在 FLAG_SECURE/息屏下仍可能假「静止」（设计边界，靠 rc=0 必带 `判据=screen` 缓解）。

## 实测数据（2026-10-27，真机 R58M00TEST1）
- **空语义树 Flutter 页 dump = 3418 B（3.4 KB）** ⇒ 旧的「≥1024 B 视为有内容」判据必然漏判，必须用节点计数（这是本项目最关键的实测锚点）。
- 单帧 `ui.sh`（dump+pull+解析）**2.43s**；`exec-out screencap -p` **0.42s / 56 KB**。
- 带语义的 Flutter 页 dump **7–11 KB**（sample_pro：列表 11382 B、实时 7364 B）。
- auto 默认 `--timeout 25` 只够约 10 帧 ⇒ 剩余预算 <10s 的降级判据在真机上是必要的。

## 复现「空树」场景的方法（下次要重验时用）
1. `flutter create --platforms=android --org com.example --project-name sem_empty sem_empty`
2. `lib/main.dart` 只放一个 `CustomPaint`（**不写任何 `Text`/`Semantics`/按钮**）
3. 写 `.debug.env`（`ANDROID_APP_ID=com.example.sem_empty`）→ `build.sh` → `run.sh`
4. 期望：`ui.sh` 显示 `共 0 个可点击节点`、dump ≈3.4 KB；`settle.sh` 打印降级并以 `判据=screen` 判静止；`--mode ui` 返回 rc=3；`findtap.sh` 首屏 rc=1

## 下一步
- 无必做项。候选：`bundle.sh` 证据包 / MCP 化（方案 §1 明确本轮不做，须先确认需求）。
- 输入/点击可靠性回归：见下方「输入 / 点击可靠性（2026-11-12）」段的四项真机假设（当前无在线 Android 设备、无可构建被测工程 ⇒ 待设备/工程就绪后补验；iOS 侧可覆盖 `element/clear` 一项）。代码已于 2026-11-12 发布，真机问题按 hotfix 走。
- 若重验空树分支：按上面「复现空树场景的方法」四步走即可（约 3 分钟，Gradle 首次构建 ~60s）。

## 沙箱 / 真机链路（2026-11-04）

方案与审查（结论「通过」，7 条问题全部处置）已归档：`~/docs/archive/2026-11-debug-loop沙箱与权限收尾.md` + `~/docs/archive/2026-10~11-审查轮次台账.md`；提交：`c2cf081`（A/B/C/D）；随后补提交上一会话遗留的 iOS 链路改动 `e61ed99`（真机枚举三级回退 / 沙箱降级契约 / Appium 坐标与退后台，审查见 `docs/archive/2026-11-debugloop-next与iOS回退.md`（内部归档，不入库），第 2 轮 LGTM）。**发布**：该批提交已随主线发布（发布走 `publish.sh`；2026-11-12 `cbec580` 为最新远端）。

### 已完成
- **A `safe_run.sh` 软链 SDK 推导**：`--profile build` 的 Flutter SDK 缓存改为「先解析软链链再校验」；`resolve_symlink_chain()` 拒相对路径、逐跳 `cd` + `pwd -P`、10 跳上限；解析失败一律不放行且走 stderr 可观测。原 6 道校验保留。回归新增独立分组 `N13-flutter软链`（不引用 `N12_SKIP`、PATH 收窄），`test_safe_run.sh` 共 **43 项**。
- **B `ios/run.sh --device` 顺序**：stop 旧采集 → install → 起采集 → launch（原实现先起采集再 install，`set -e` 下安装失败会留孤儿采集）。install 失败：沙箱内 `rc=3` + 宿主机指引，宿主机 `rc=1`；产物路径绝对化并显式校验。
- **C 埋点内测包脚本化**：新增 `scripts/ios/build_metrics.sh`（`INTERNAL_METRICS` 状态机：备份 + sha256 守卫 → 注入 → 构建 → `strings` 双判据 → 还原 → 重编 → 判据归零；`--restore` / `--clear-pending` / `--keep` / `--force`；`--mode` 只接受 `profile|release`，拒绝 debug；沙箱内 `rc=3`）与 `scripts/test_build_metrics.sh`（**27 项**离线 stub 回归），接入 `test_all.sh`（五项）。
- **D runbook**：`SKILL.md` 新增「埋点内测包（INTERNAL_METRICS）」小节；`logwatch.sh` 头注补 `startLog done` 只在导出涂鸦日志时输出、已登录态需先退出登录。
- **真机验证（2026-11-04，profile 双轮）**：注入 → `P2PCameraOverlap = 1` / 对照 `ThingLogSDK.startLog done = 1` → 自动还原重编 → `= 0` / 对照 `= 1`；xcconfig 最终 sha `f991dfab…` == 审计 `sha_before`（逐字节还原）；`grep -c INTERNAL_METRICS` = 0；`build/debug/metrics/` 只剩 `build_metrics.log` + `ipc_business.strings.txt`（无 `pending_restore`/`.bak`/`.state`）；耗时 11:17:01 → 11:22:33（两轮构建各 ~93 s）。
- **`--mode release` 真机验证（2026-11-04 12:04→12:12）**：注入 → `P2PCameraOverlap = 1` / 对照 `= 1` → 自动还原重编（release）→ `= 0` / 对照 `= 1`；xcconfig sha 回到 `f991dfab…`（与 `sha_before` 逐字节一致）；`grep -c INTERNAL_METRICS` = 0；无 `pending_restore`/`.bak`/`.state`；审计新增 `mode=release` 三行（inject → inject-ok → restore-ok symbols=0）。两轮构建各 ~110 s。**结论**：release 走开发签名即可构建成功；分发 IPA 另需分发描述文件，不在脚本范围。
- **宿主机 iOS 模拟器 `maestro hierarchy` 耗时抽样（2026-11-04，iPhone Duo / iOS 27.2，3 次）**：`41.7 s` / `17.3 s` / `16.1 s`；每次输出稳定 `22,900 B / 321 行`。即**首次冷启动约 42 s，暖态约 16–17 s** ⇒ `snapshot.sh` 的宿主机默认 120 s 约有 7× 余量；沙箱 `SNAPSHOT_MAESTRO_TRY=1` 的 45 s 默认只比冷启动快 3 s，属偏紧（试验时建议显式调大）。
- **宿主机 `run.sh --device` 成功路径（2026-11-04 实测）**：`bash scripts/ios/run.sh --device`（cwd=项目根）rc=0 —— 停旧采集 → `devicectl install` 成功（返回 installationURL）→ 起 `idevicesyslog` 采集 → `process launch` 返回 PID 31624 且 `device info processes` 确认存活；`app_device.log` 从 0 涨到 3122 → 3796 行（5 s），`syslog.pid` 第 1/2 行为 PID + UDID。⚠️ 说明：安装失败只在**沙箱 profile 内**复现，宿主机直跑不受 `file-issue-extension` 限制。
- 门禁：`test_safe_run.sh` 43 ✅ / `test_build_metrics.sh` 27 ✅ / `test_common.sh` 112 ✅（含新增 G13）/ `test_ios_common.sh` 12 ✅ / `test_all.sh` 全绿 / `verify-env-guard.py --gate --quiet` rc=0。

### 未完成
- 无必做项（`profile` / `release` 两种模式均已真机验证归零，宿主机安装启动链路已实测）。
- 仓库已干净（10 个上一会话遗留改动已于 `e61ed99` 入库，并补了 `assert.sh`/`tap.sh`/`flow.sh` 的 rc=2 用法修正与 JSON 顶层类型防御）。

### 本轮新增的坑
- **`command -v flutter` 会静默跳过断链/成环**：想验证「软链解析失败是否可观测」时，用断链或成环构造根本进不了解析器；必须用 13 跳超长链（终点可执行但超上限）。
- **沙箱内 `devicectl install` 的根因是 `sandbox_extension_issue_file … Operation not permitted`**（`file-issue-extension` 权限面）⇒ `NSCocoaErrorDomain 257`「读不到 Info.plist」。把 bundle 先 `ditto` 到 `$TMPDIR` 同样失败（与路径/卷无关），所以**不放宽权限面**，契约固定为沙箱 `rc=3` 交宿主机。⚠️ 宿主机直跑同一条命令 rc=0 —— 别把「宿主机也装不上」当成结论。
- **基线 sha 的测量时序**：必须在启动任何会改该文件的任务（含后台任务）**之前**同步测量；后台启动后再测，测到的是注入后的状态（本轮曾把注入后 `d32a615e…` 误当基线，真实基线 `f991dfab…`）。
- **trap EXIT 做回滚/收尾必须先存 rc**：`rc=$?` → 收尾 → `exit "$rc"`，否则断言失败会被吞成成功；INT/TERM 用 `exit 130/143` 汇入 EXIT trap。

### 沙箱内已知不可用（会反复踩）
`pgrep` / `ps`、`xctrace list devices`、`flutter build ios`、`devicectl install`。白名单只放行两条 `safe_run.sh` 绝对路径；`bash -c '…'` 可执行多步，`cd X && …` 复合命令会被拒（用 shell 的 `workdir`）。`safe_run.sh` 尾部 `"$SBD" … ; exit $?` ⇒ 被包命令 rc 原样透传。

## 输入 / 点击可靠性（2026-11-12）

方案 `~/docs/plan/20261112-input-click-reliability.md`（v2）；审查 `~/docs/review/20261112-input-click-reliability{,.r2}.md`（r1 不通过 P0×2+P1×9+P2×9 → 修复 → r2 不通过（P1×2+P2×5）→ 修复 → 收尾只读复核「可合入（有条件）」，条件项已修）。提交 `73f89c9`（输入/点击闭环）+ `e281008`（plan 剩余项）+ `cbec580`（文档归档）。**已于 2026-11-12 发布**（`publish.sh` → 远端 `cbec580`）。

### 已完成
- **单一判据源 `scripts/_field_target.py`**：清空次数 / 读回校验（`plan_clear`、`verify(append)`、`is_editable`、`--plan-clear`、`--id-only`、`total`）。改清空策略只改这一处。
- **新增 `scripts/android/input.sh`（输入闭环）**：定位（`--field` 匹配 text/id 子串；`--id` 只匹配 id；`--editable-index N` 按第 N 个可编辑框，供无 text/id 的 Flutter 输入框）→ 焦点自检（`dumpsys input_method` 三态）→ 清空（`MOVE_END` + `DEL`×(len+3)，单批 ≤64）→ 分段输入（≤20 字符/段）→ 读回校验（bounds → 可编辑序号/关键词 → 同 id/total）→ 不符重试 1 次；`--clear-only` 读回非空时做**占位符哨兵探测**（`--no-probe` 关）。凭据走 `--text-from .debug-login.secret`（0600，`init.sh` 生成并自动进 `.gitignore`）。rc：1 未找到 / 4 校验阶段空树 / 5 清空失败 / 6 读回不符 / 7 焦点未建立。
- **新增 `scripts/tap_verify.sh`（点击 + 回执）**：settle → fresh 快照 → 定位 → 点击 → 断言 → **未过先判是否已生效**：`fp` 变化 ∨ 目标消失 ∨ 节点数变化 ⇒ 不再点第二次（rc=1 + diff）；仅文本集变化属弱证据（`--allow-weak` 放行）；危险词默认禁二击（`--allow-danger`）。`_tap_target` 的 rc=2/5/6 分流为 2/5/1。
- **`scripts/appium/driver.py`**：`find-type` / flow 的 `type` 步 `clear` 缺省 **true**（唯一显式兼容性变更）；输入后读 `attribute/value` 校验；新增 `--expect`（平台会转换输入时额外断言；掩码只比长度）；`--append` 强制 `retries=0`。
- **坑表沉淀**：`references/troubleshooting.md` C2（输入）/ C3（点击）；`references/maestro-flow-snippets.md` 片段 ③ 登录输入；`references/autoDebug-task-template.md` 新增 `<secret:KEY>` 与「点中判据」必填项；新增 `scripts/pitfall_append.sh`（项目配方 + 全局通用坑双轨）。
- 门禁：`test_interact.sh` **104 项** rc=0（离线 adb 桩）；`test_bg.sh -f 静态` 67 脚本；`test_all.sh` 七项全绿。

### 未完成（须真机确认的四项假设）
1. ✅ 已验（模拟器 Android 15）：零键码 `adb input keyevent` 无参数 rc=255；`keyevent 123 67 67` rc=0。
2. ✅ 已验（模拟器 Android 15 + 真机 Android 12）：`dumpsys input_method` 有 `mInputShown`，未聚焦 `false` / 聚焦 `true`。
3. ✅ 已验（模拟器）：Maestro `eraseText: 3` 是**字符数**（`abcdef` → 剩 `abc`）。
4. ⬜ 未验（无 iOS 真机签名条件）：`POST /element/{eid}/clear` 对 Flutter 是否真正清空（本机 iOS 证书/描述文件不覆盖已连设备）。

验收口径：登录 + 一次导航，**操作轮次 ≤3**（不达标即视为本轮改动未生效）。Android 侧已在模拟器 + 真机 App（`com.xiaotunsmart.tonge` 登录页）上跑通输入闭环。

### 真机验证（2026-11-12）发现并修掉的两个判据缺陷
- **空框 hint 被当成 text**：uiautomator 对空的可编辑框把 hint 回填进 `text`（实测 `text="Search settings"`）⇒ `--clear-only` 假失败 rc=5。
  修法：`_field_target.hint_verdict()` + `input.sh` 的**哨兵探测**（输入 1 字符再删，读回只剩该字符 ⇒ 判占位符）；`--no-probe` 可关（有副作用时）。
- **无 text/id 的输入框无法定位、也无法读回**：真机 App 登录页两个 EditText 都是 `text=""`、无 resource-id；
  用「上一次的输入内容」当 `--field` 时，内容一替换读回就找不到框（实测 rc=5）。
  修法：新增 `--editable-index N`（页面上第 N 个可编辑框，上→下排序），定位与读回都用它。
- 门禁：`test_interact.sh` **137 项**、`test_common.sh` **120 项**、`test_all.sh` 七项全绿。

### 真机验证结论（2026-11-12 第二轮：Android 12 真机 moto_g_pure `R58M00TEST1`）

设备：**真实 Android 12 真机**（不是模拟器），App = `com.xiaotunsmart.tonge` 登录页 + 系统设置搜索。

| 项 | 结果 | 实测 |
|---|---|---|
| V1 `--editable-index 1 --text test123` | PASS | rc=0，读回 `test123`；第 2 框未被写入 |
| V2 `--editable-index 1 --clear-only` | PASS | rc=0，读回为空（此 ROM 空框不回填 hint） |
| V3 `--editable-index 2 --text abc123`（密码框，无 `--mask`） | FAIL→修 | rc=6，读回 `••••••`；**暴露缺陷**，见下 |
| V3' 同上加 `--mask` | PASS | rc=0（仅比长度）；随后 `--clear-only` rc=0 |
| V4 `--clear-only --no-probe` | PASS | rc=0（读回确实为空，关探测不影响正确性） |
| V5 设置搜索框（`android:id/search_src_text`，`AutoCompleteTextView`，空时 `text="搜索…"`）`--clear-only --mask` | PASS | rc=0，输出判为「占位符 hint」⇒ hint 探测在**真机**成立 |
| V6 副作用 | PASS | 搜索框回到 `搜索…`、App 两框为空、`interact/*.json` 明文计数 0 |

真机与模拟器差异（重要）：
- 真机 Android 12 的 `dumpsys input_method` 有 `mInputShown`（未聚焦 `false`），焦点判据可用。
- 真机 moto 的**设置搜索框会回填 hint**（`搜索…`），而 Flutter 输入框不回填 ⇒ hint 行为既看 App 也看 ROM，不能按机型一刀切。
- 真机登录页账号框原本预填了手机号，验证中已被替换/清空（未提交登录）。

### 第三个判据缺陷（真机暴露，已修）
**密码框漏 `--mask` 时的报错指向错误**：rc=6 打「期望长度 6，实际 `••••••`」——没开 `--mask` 时根本不是比长度，
且提示只给 `--slow`/`--one-key`/Maestro，唯独没提真正该加的 `--mask`。
修法：非掩码路径改打 `期望 '<值>'`（经 `mask_out` 脱敏）；读回全是 `•`/`*` 时追加
`💡 读回是掩码圆点（密码框）⇒ 加 --mask 按长度校验；不要靠重试`。

### 本轮新增的坑
- **`printf | grep -q` 在 `pipefail` 下会 SIGPIPE 误判**：脚本内改用 `case` 或 here-string（`focus_ok` 曾因此假失败）。
- **重试前必须重新定位**：输入后原文/占位符改变，只按关键词定位可能命中同页另一个框 ⇒ 读回假失败、并让重试按错误长度去删。无 resource-id 时用「可编辑节点唯一」兜底，宁可假 rc=6 也不能读错框。
- **读回定位与掩码必须解耦**（`plan_field … off`）：否则 `--mask --clear-only` 会因「读到 ****」假判「已清空」。
- **`--append` 不能重试**：重试会先清空前缀，把「追加」变成「替换」（`driver.py` 同理强制 `retries=0`）。
- **`_field_target` 的 rc=1 是预期路径**：用 `|| echo '{}'` 兜会把 JSON 与 `{}` 拼进同一条流，下游 `json.load` 直接失败 ⇒ 候选清单静默丢失（用 `|| true`）。
- 校验阶段空树要**重取一次**，仍空 ⇒ rc=4；混成 rc=6（读回不符）会把排障引向「IME 掉字」。
- **`require_device` 不读 `ANDROID_SERIAL`**：`adb devices` 首台即目标。模拟器 + 真机同时在线时首台可能是真机
  （实测 `R58M00TEST1` 排在 `emulator-5554` 前，脚本全线改打真机）⇒ 要么只留目标设备，要么先 `adb devices` 核实。
- **autoDebug 子代理的模型 `opencode-go/beam-free#high` 在本机被地域拦截**（`This model is not available in your country`，
  两次派发均失败）⇒ 需真机回归时先确认该 agent 的模型可用，否则由主会话按机械命令接手。

### 多设备选择（2026-11-12 第二轮）
- `require_device` 现支持 `ANDROID_SERIAL`：显式指定（在线）> 首台；**指定但不在线 ⇒ 直接失败**（不静默换机）。
  只认 **shell 环境变量**（写 `.debug.env` 会被 `_env.sh` 当未知键忽略）；`maestro/_common.sh` 的 `resolve_device`
  同优先级但**不校验在线**（由 Maestro 报错），改解析口径要两处同步。
- 解析统一到 `online_serials()`（`awk 'NR>1 && $2=="device"'`），不再各自 `grep -w "device$"`。
- 比较用逐行逐字（here-string + `[ "$d" = "$ANDROID_SERIAL" ]`），避免 glob 误匹配（`ANDROID_SERIAL='*'` 实测失败关闭）。
- 四个涉 adb 桩的测试套件 + `test_all.sh` 顶部 `unset ANDROID_SERIAL`（否则开发机 export 过该变量会集体变异）。
- `--clear-only` 探测阶段的空树不再折成 rc=5：`probe_hint_only` 返回 4 时透传 rc=4，并提示哨兵可能残留 1 字符。
  ⚠️ 调用点必须写成 `if fn; then rc=0; else rc=$?; fi` —— 函数体内会 `set -e`，用 `set +e; fn; rc=$?` 会静默 exit 1。

### 真机 + 模拟器实测（autoDebug，2026-11-12 第三轮）
- **多设备选择四态全 PASS**：默认（首台=真机 `R58M00TEST1`，bounds `[0,0][720,1600]`）；`ANDROID_SERIAL=emulator-5554`
  ⇒ `[0,0][1080,2400]`；`=ghost-9999` 与 `='*'` ⇒ **rc=1**「不在线」且不输出任何快照行（失败关闭、无 glob 误匹配）。
- **maestro 设备路由实测同机**：`ANDROID_SERIAL=R58M00TEST1` / `=emulator-5554` 分别打印
  `🎭 平台: android | 设备: <id>` ⇒ `resolve_device` 的优先级改动真生效（真机中文 locale 令 `Tap on "Search settings"`
  失败、flow rc=1，但设备选择判据与 flow 成败无关）。
- **真机输入闭环未回归**：真机 Settings 搜索框（`android:id/search_src_text`，空时 text=`搜索…`）
  `--editable-index 1 --text test123` rc=0 且读回一致；`--clear-only` rc=0 并判定「读回 `搜索…` 是占位符 hint，
  不是残留内容」⇒ 本轮 rc=4 透传改动在真机 hint 分支上无回归；`build/debug/interact/` 明文计数 0。
- 真机 App `com.xiaotunsmart.tonge` 目前是**已登录态**（"我的"页显示账号），登录表单的两个无 id 输入框无法复现 ⇒
  后续真机输入回归改用 Settings 搜索框（页面上只有 1 个 editable，确定性更高）。
- **autoDebug 派发坑（曾整轮 UNVERIFIED）**：任务书里写裸形态 `bash <S>/scripts/...` 会被权限层整轮拒绝。
  必须写成 `bash /Users/<u>/.config/opencode/skills/debug-loop/scripts/safe_run.sh --profile ui --project-root <根> -- <cmd>`，
  且**不能**用 `cd` / `&&` / 重定向 / 行首 `VAR=`（切目录靠 shell 工具的 `workdir`，设变量用 `--` 之后的 `env`）。
  完整对照表见 `references/autoDebug-task-template.md` §命令形态。

## 流程固化 + 分级回放 + 取证包（2026-11-17）

方案 `~/docs/plan/20261117-autodebug-flow-replay.md`（v3；设计侧审查 r1 有条件通过 → r2 通过，档案同目录 `.review.md` / `.review.r2.md`）。代码审查：`docs/review/20261117-autodebug-flow-replay-code{,.r2}.md`（r1 不通过 P0×1+P1×5+P2×7 → 修复 → **r2 LGTM**；r2 余 5 条 P2 中 4 条已跟进，`.bak` 同秒窄窗保留为已知限制）。

### 落地
- `scripts/flow_save.sh`：把已跑通序列固化到项目 `docs/test/debug-loop/flows/<名>.json` + 自动重建 `index.md`。**分级**：坐标点击 / 基线危险词（点击关键词）/ 扩展危险词（命令串：`clean` `uninstall` `pm clear`）/ `--allow-danger`/`--allow-weak` / `profile≠ui` / 无断言（观察型）/ iOS·ios-device·macOS ⇒ **B 级**，否则 A。同名覆盖留 `.bak.<时间戳>`，原子写 + 写后回读。
- `scripts/flow_run.sh`：回放。**B 级未授权 rc=6 且零设备动作**；`--from-step N` 续跑（仍受门禁）；每步即写 `build/debug/flows/<名>-<ts>/journal.jsonl`，失败落 `fail-snapshot.txt` 并打印「禁止整流程重跑」。**rc=6 只属于门禁**，步骤脚本自身 rc=6（如 `input.sh` 读回不符）只记步骤表 ⇒ 流程 rc=1。
- `scripts/evidence.sh`：一条命令出取证包 `build/debug/evidence/<ts>/`（settle → snapshot → logs 异常摘要 → 可选断言）；`--artifact` 走无设备路径读 `.last_*` 锁，输出路径/存在/`sha256`（目录产物给 `sha256(Info.plist)` + 文件数）。
- `scripts/_danger_words.sh`：两层表单一来源。基线表与 `tap_verify.sh` 原字面量**逐字一致**（行为保持），扩展表只给 `flow_save`。
- `scripts/_flow_index.py`：索引重建单一实现（flow_save/flow_run 共用）；`scripts/test_flow.sh`（143 项离线桩回归，第 9 项接入 `test_all.sh`）。
- `templates/flows/{smoke,login,collect,build-collect}.json`：`device` 留空 ⇒ 按 adb 默认首台；`login` 凭据走 `--text-from … --key ACCOUNT/PASSWORD`（密码 `--mask`）；`collect`/`build-collect` 观察型 ⇒ B 级。
- 文档：`SKILL.md` 前置检查加第 5 步 + 新增「流程固化与回放」节；`references/autoDebug-task-template.md` 加回放任务书 + 硬条款「未获用户同意不得授予 `--allow-confirm`」；`opencode.jsonc` 的 autoDebug system 加「回放优先」+ 中止白名单第 6 类 + 回放失败例外，build system 加 A 级直跑 / B 级先 `question`。

### 验证
- 离线：`test_flow.sh` 146 ✅、`test_all.sh` 九项全绿、`test_bg.sh -f 静态` ✅、`test_interact.sh` 184 ✅（词表重构回归）、`verify-env-guard.py --gate --quiet` rc=0。
- 真机（Android，占位设备 `R58M00TEST1`）：语义 3 步流程（`android/settle.sh` → `snapshot.sh --platform android` → `assert_page.sh --has <页面文案>`）固化判 A → 回放 rc=0；坐标流程判 B → 未授权 rc=6 且**未建 bundle**；`evidence.sh --has <文案>` rc=0（settle/snapshot/assert 全 ✅，logs 因 App 未运行 ⚠️ 不致命）。
- 补充验证（2026-11-18，iOS 模拟器，`iPhone 18 Pro`）：桩工程（`$TMPDIR` 下最小 `pubspec.yaml` + `.debug.env`，非真实 App）——
  单步流程 `ios/shot.sh` 固化判 **B**（降级平台 + 观察型）→ 未授权 **rc=6 零动作** → 授权后 **rc=0**（截图 3.5 MB）；
  UDID 不符 **rc=1 不换机**；`evidence.sh --platform ios` **rc=0**（maestro 语义 34 节点，logs 因 App 未运行 ⚠️ 不致命）。
  附带确认：`ios/*` 脚本要求工程根有 `pubspec.yaml`（缺失即 rc=1，属正常前置）。
- 降级分支实测（`SAFE_RUN_PROFILE=ui` 注入沙箱条件）：`snapshot` **rc=3** ⇒ 取证包自动降级 `shot.png`（主证据）+ `logs.txt`，结论「仅观测，不能声称功能验证通过」。
- 双设备选台实测（真机 `R58M00TEST1` + `emulator-5554`）：流程绑模拟器 ⇒ 步骤日志 `设备: emulator-5554`；绑真机 ⇒ `设备: R58M00TEST1`；绑不存在设备 ⇒ **rc=1** 并列出两台在线设备（不静默换机）。
- macOS 回放实测（桩 `.app`：`Contents/MacOS/<名>` 为可执行脚本 + `Contents/Info.plist`，工程根有 `pubspec.yaml` + `MACOS_APP_NAME`）：
  `macos/run.sh` + `macos/logs.sh` 两步流程固化判 **B**（降级平台 + 观察型）→ 未授权 **rc=6** → 授权后 **rc=0**，`app.log` 收到 App stdout。
  未跑 `macos/shot.sh`：它抓**全屏**（会拍下用户桌面），不适合验证。
- **macOS artifact 缺陷（已修）**：`.app` 的 `Info.plist` 在 `Contents/` 下，原实现只查 bundle 根 ⇒ 永远报「目录，无 Info.plist」。
  现按「根 → `Contents/Info.plist`」两级查找并标注来源；结论文案同步改为「文件给 sha256，目录给文件数 + Info.plist sha」。
- 真 APK 产物校验实测：131 MB 真实 APK ⇒ `--artifact` 输出 `size=131387026` + `sha256=4711feb0…5edeb`，与独立 `shasum -a 256` **逐字一致**（此前只用桩文件验过）。
- 未覆盖只剩「真实 Flutter 构建产物」（需工程与 gradle 依赖）；`--artifact` / 回放 / 取证各分支均已实测。

### 本轮新增的坑
- **脚本没有可执行位**：`scripts/` 下多数脚本仅以 `bash <脚本>` 形态调用（无 +x）。回放若直接 `bash -c "<脚本> …"` 会 `Permission denied`（rc=126）⇒ 必须显式前置解释器（`bash` / `.py` 用 `python3`）。`test_flow.sh` 已用 644 桩锁住。
- **同一秒内多次回放会撞 bundle 目录**：`<名>-<ts>` 秒级时间戳不够，第二个 bundle 会覆盖第一个（journal 串行）。现按 `-2/-3` 递增避让（`evidence.sh` 同）。
- **陈旧流程必然失败**：真机页面漂移（设备换页）后原断言必然 rc=1 —— 这是正确行为，按 `--from-step` / 重新 `flow_save` 处理，不要整流程重跑。
- 测试断言别用 `ls -t` 取「最近一次」产物：同秒并列时顺序不定，从脚本输出里解析 journal/取证包路径更稳。

## 发布（推送到 GitHub）

- 本机权限层对所有 agent 硬性 deny `git push*`（build / autoDebug / commit 档），**不要反复重试**；agent 唯一发布入口是白名单脚本：
  ```bash
  bash ~/.config/opencode/scripts/publish.sh ~/Projects/debug-loop-skill          # 发布当前分支
  bash ~/.config/opencode/scripts/publish.sh ~/Projects/debug-loop-skill --dry-run # 只看计划
  ```
  白名单：`~/.config/opencode/publish-allowlist`（一行一个 `owner/repo`，精确匹配、不支持通配；**只能人工编辑**）。
- 脚本只做**快进**：远端有本地没有的提交 ⇒ rc=1 拒绝，**不提供 `--force`**；只碰远端，不改本地历史与工作区（SHA 保真）。
- 退出码：`0` 已推送/已同步 · `1` 策略或前置拒绝（非白名单/分叉/白名单缺失）· `2` 用法错误 · `3` 网络或传输失败。
- 方案与验收：`~/docs/plan/20261028-publish-channel.md`（v2，含 V1–V10 实测）。
- 远端：`liaochzh/debug-loop-skill`（**public**，2026-10-28 起）；skill 目录通过软链 `~/.config/opencode/skills/debug-loop` 指向本仓。
- ⚠️ **脱敏纪律**：本仓已公开，历史与工作树均不含真实设备/内部产品标识。写入新内容时沿用占位值——设备号 `R58M00TEST1`、包名 `com.example.demo`、示例工程 `sample_pro`、家目录路径 `<home>/…`（权限 pattern 需绝对拼写时用 `<home>` 指代，不要写真实用户名）。
- 旧历史（含真实设备号）保留在私有归档仓 `liaochzh/debug-loop-skill-private-archive`，**勿公开**；确认无需回溯后可整仓删除。
- ⚠️ 不得绕过 `publish.sh` 直推（如用 `gh api` 改 ref）：白名单只约束经本脚本的调用，旁路靠档位纪律兜底。

## 踩过的坑
- 用「字节数 ≥1024」判空树是错的：旧的「1099 B 空树」实例其实是 **iOS pageSource**；真机实测 Android Flutter 空树 dump = **3418 B（3.4 KB）** > 1024 ⇒ 字节阈值**必然漏判**，判据只能数语义节点。
- `settle.sh` 的 `SLOT` 按 `SAMPLES` 奇偶轮转，**失败的那轮也递增 SAMPLES** ⇒ 只要失败分支不清 `PREV`，下一次成功采样就会 `cmp` 同路径自比、单帧判静止（review 抓到的 P1）。
- 完整性检查前移到语义检查之前后会**丢掉降级出口**（auto 模式空烧 timeout）——顺序调整必须同时补计数上限与降级/退出。
- `test_common.sh` 的全局 adb 桩 `exec-out` 只有 ~20 B，G12 必须自建 `$TMPROOT/g12bin/adb`（case-local PATH，落文件末尾，不污染 G1–G11）。

## 多测试账号（2026-11-12，方案 C）

- 凭据文件新增账号组 `[acct:<名字>]`（组内 `ACCOUNT=` / `PASSWORD=`），两入口新增 `--account <名字>`；解析统一到 `scripts/_secret.py`（`get` / `list`），`input.sh` 与 `appium/driver.py` 不再各写一套扁平解析。
- 兼容：扁平 `KEY=VALUE` 行为不变；单行无 `=` 仍整行取值（driver 旧用法）；`--account` 与 `--text`/stdin 互斥（rc=2）；组/角色缺失 rc=2 并列出可用项（不含值）。权限口径统一为「只拒 group/other 位」。
- 验证：`test_interact.sh` **184 项**全过（新增 I6 共 47 项：A/B 组哨兵值防串组、`--mask` 不泄露、`list` 不含值、重名/非法组/组内畸形行与重复键 rc=2、driver 文件与 stdin 取值路径、driver 参数前置校验、stdin 形态的 fail-closed 组合）；`test_bg.sh -f 静态` 2 项通过；`py_compile` 通过。注：其中 9 条 driver 断言需 `requests`，缺依赖时打印 ⏭️ 跳过（总数 175，不假绿）。
- 顺带修既有缺陷：`input.sh` 的 `--text-from -` 原被当成未知参数（文档却说等价 stdin）⇒ 现真正走 stdin，并有用例锁住；stdin 配 `--key` 改为 rc=2（不再静默忽略键名）。
- 未做：真实账号登录 + `assert_page has:<账号标识>` 身份断言（真机只验证了输入管线，见下条）；`.debug.env` 不做 flavor→账号映射；`flow` 的 `type` 步骤仍只收内联 text。
- 坑：`references/maestro-flow-snippets.md` 原建议 `source .debug-login.secret`，含组头行会被当命令执行 ⇒ 已改为 `_secret.py get` 命令替换。
- 真机闭环（2026-11-14，`R58M00TEST1`，Android Settings 搜索框，仅验证输入管线）：`input.sh --id search_src_text --text-from .debug-login.secret --account buyer --key ACCOUNT` rc=0 → `assert_page --has acctA1 --has-not acctB1 --has-not flat-acct` 3/3；密码 `--mask` rc=0 且 stdout 无明文；切 `merchant` 后 `has acctB1` 且 `has-not acctA1`；`--account ghost` rc=2 并提示「可用组: buyer, merchant」；清理 + 回桌面成功。截图归档 `~/docs/test/debug-loop/20261114-multi-account/shot-{groupA,groupB,cleanup}.png`（夹具工程建在 `$TMPDIR/opencode/dbg-tonge`，凭据文件已删）。
- 方案/审查：`docs/plan/20261112-multi-account-secret{,.review}.md`、`docs/review/20261112-multi-account-secret{,.r2}.md`；提交 `fa158a0`（15 文件，测试 184 项），baton 收尾 `d3946b6` / `720834e`。

## Appium 宿主服务 + 沙箱快失败（2026-11-16）

- **谁来起 `:4723`**：宿主直跑自动拉起；**`safe_run` 沙箱内不启动**（Seatbelt 由子进程继承且终身不可脱 ⇒ 沙箱内起的 appium 即使 `/status` ready，做 WDA 时 xcodebuild/devicectl/mach 全被拒 = 残废服务）。沙箱内未就绪 ⇒ `rc=3` 快失败 + 打印宿主命令，**不要重试、不要换形态**。
- `scripts/appium/host_server.sh ensure|status|stop`（宿主执行）：幂等复用；`stop` 只杀自己 pid 文件记录且命令行含 appium 的进程，不误杀手工服务；沙箱内调用 rc=2。产物 `build/debug/appium-host.{log,pid}`（与沙箱内 `appium.log` 分开）。
- 就绪判据单一来源 `scripts/appium/_ready.sh`：必须 `"ready": true`（只匹配 `"ready"` 子串会把 `ready:false` 判成就绪）。
- `wda_prepare.sh` 产物目录改为 `debug-info/wda-prebuilt`（`rm -rf build` 不清），`_common.sh` 自动发现按「新路径 → 旧 `build/debug/wda-prebuilt`」回退；`.debug.env` 新增 `IOS_XCTESTRUN` / `IOS_PREBUILT_WDA`（避免把含 UDID 的绝对路径提交进仓库）。
- `safe_run.sh` 的 `ALLOW_ROOTS` 同时登记 `~/projects` 与 `~/Projects`：匹配器大小写敏感、macOS FS 不敏感 ⇒ 只登记一种会让另一方向恒 rc=2（2026-11-16 事故：16 拒中 13 拒纯属此因）。文档与 README 统一写小写磁盘真名。
- 回归：`test_appium_host.sh` 70 项（假 `/status` 服务 + PATH 剥离 appium，钉死幂等复用/不误杀/rc 契约）、`test_safe_run.sh` 46 项。提交 `df8fa09`。

## 缓存目录软链 + 沙箱写面（2026-12-01）

- **症状**：`--profile build` 下 Gradle wrapper 建不出 `~/.gradle/wrapper/dists/<dist>.zip.lck`（EPERM），构建在下载/解包阶段被挡死；flutter 工程与第二个工程同时复现 ⇒ **不是工程问题**。
- **根因**：本机 `~/.gradle`、`~/.pub-cache`、`~/.android` 都是**指向 `/Volumes/<盘>/dev/...` 的软链**。Seatbelt 的 `subpath` 按 **vnode 真实路径**匹配 ⇒ 只放行字面路径 `~/.gradle` 时，写链接路径与写真实路径**同时** EPERM（实测两者都拒；加上真实路径后两者都通）。
- **修法**：`safe_run.sh` 新增 `emit_write_path()`，缓存/状态目录一律「**字面 + 真实**」双份放行（`-L` 走 `resolve_symlink_chain`，否则 `cd && pwd -P` 把父级软链一起归一）。覆盖面（按 profile）：
  - 所有 profile：`~/.maestro`、`~/.appium`、`~/Library/Logs/maestro`
  - `build`：`~/.pub-cache`、`~/.gradle`、`~/.android`（本次新增写面：AGP/adb 首跑会建 `adbkey`、`debug.keystore`、`avd/`）、`~/.dart-tool`、`~/Library/Caches`、`~/Library/Developer`
  - `ios`：`~/Library/Developer`、`~/Library/Caches/com.apple.dt.Xcode`

  解析失败**不** fail-closed（缓存异常不该让整条构建停摆），但 stderr 留一行「只放行字面路径」。
- **顺带的结构性收紧**：敏感面 deny 整段从 profile 中段移到**末尾**（`esac` 之后）。原因：`emit_write_path` 会放行软链的**真实路径**，若该真实路径恰好落在凭证子树内，原先「ios 段 allow 在 deny 之后」会让 allow 反盖 deny（review 抓到）；现在 deny 恒为最后一条匹配，与目录布局无关。
- **deny 也「字面 + 真实」**（同日评估第二轮，实测 POC）：deny 只写字面路径时，若敏感目录**本体是软链**（如 `~/.ssh` → 大盘），直接按真实路径访问就绕过 —— 前提是真实路径落在任一可写白名单内（如 `--project-root /Volumes`，本机 POC 写入成功）。`emit_deny_resolved()` 为每条敏感项补真实路径 deny；实测 deny 打在真实路径上，链接路径与真实路径**两条途径都拒**。回归 **N16-敏感面软链**（真实目标放 `${TMPDIR}`，那里写面恒放行 ⇒ 拒绝只可能来自 deny，负控制无假绿；反证：去掉调用后该用例 2 项红）。
- **顺序约束由测试钉死**：`test_safe_run.sh` 新增 **N15-敏感面顺序**（第 2 轮 review 建议，第 3 轮扩大到全部 `file-*`）——四个 profile 各验「最后一条 `(allow file-*`（唯一豁免 `.debug.env` 那条）行号 < 首条 `(deny file-` 行号」+「末行以 `(deny file-` 开头」+「含 `~/.ssh` 凭证 deny」。反证过：在 deny 后追加 `allow file-write*` 或 `allow file-read*`，N15 八项全红。
- **项目内 build/ 软链（同日第三轮，实测）**：`<proj>/build -> /Volumes/...` 时写真实目标 **EPERM**（allow 跟真实路径、真实路径不在 ROOT 内）。修法 `emit_write_path_guarded()`：ROOT 派生的 `build/`、`docs/test/` 也「字面 + 真实」，但真实路径必须仍在 `ALLOW_ROOTS` 内（闸门）；指向 `$HOME` 其它位置只放行字面 + stderr 告警。闸门理由：这两个目录是**项目内可写内容**，无条件跟随等于把写面扩到 `$HOME` 任意位置。回归 **N17-项目build软链**（13 项，白名单内可写 / 白名单外仍拒且告警 / ui 写面未被放宽到项目根本体）。
  第 4 轮 review 抓到闸门两个洞并已修：① `in_allow_roots` 是**前缀匹配**，白名单**本体**（`/Volumes`、`~/projects`）会过闸 ⇒ 相当于放开整片项目区/全部挂载卷；② 软链目标为 `..` 时 `resolve_symlink_chain` 出口残留 `<dir>/docs/..`，字符串比较绕过了 `$r == $ROOT` ⇒ ui 拿到整个项目根写面。
  修法：新增 `is_project_root_child()`（拒 `/`、`$HOME`、任何 `ALLOW_ROOTS` **本体**、`$ROOT` 本体）+ `canon_path()`（`..`/`.`/`//`/父级软链全归一，`//X` 额外压成 `/X`）；N17 补「指向 `/Volumes` 本体」「`build -> ..`」两组断言（各 2 项），反证过：把闸门退回 `in_allow_roots` ⇒ 4 项红。
- **首次 adbkey**：ui profile 不放行 `~/.android` 写 ⇒ 全新 HOME 首次起 adb server 会失败（实测假 HOME：ui EPERM、build OK）。决策：**保持最小写面**，故障表补「先跑一次 --profile build 初始化」。
- **回归**：新增 `test_safe_run.sh` **N14-缓存软链**（假 HOME + 假软链，现场故意放在 `${TMPROOT}` **之外**，否则被 `$TMPDIR` 写面兜底成假绿）：断言字面+真实两条 allow 都在、经软链真实写得进去、默认 profile 仍拒。反向验证过——把 `emit_write_path` 退回「只放字面路径」，N14 立刻 3 项失败。
- **坑**：假 HOME 会连带改写 `ALLOW_ROOTS`（`${HOME_DIR}/projects`）⇒ 假 HOME 里也要造 `projects/<proj>` 当项目根，否则整条命令 rc=2 而不是 rc=0/EPERM，容易误判成沙箱故障。
- ~~**待办**：deny 写字面路径，敏感目录本体是软链时对其真实路径无效~~ ⇒ **已在本节第二轮修复**（见上条「deny 也字面 + 真实」）。剩余边界（未做，属设计取舍）：
  - 软链敏感目录的**子树内部**再有软链：真实路径 deny 只解析顶层一次，子树内的二次软链仍可能指向白名单内位置；实际场景罕见，且需用户自己布这么深的链。
  - 假 HOME 场景（`HOME=` 覆盖后 `ALLOW_ROOTS` 跟着变）由 N14/N16 覆盖，仅测试用。
