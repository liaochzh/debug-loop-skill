# 命令明细（Android / Vision / 测试分层）

> `SKILL.md` 只保留高频约束与指针，**参数、退出码、判据以本文件为准**。
> 改动这些脚本时要**两处同步**（脚本 + 本文件），并跑 `scripts/test_bg.sh` 回归。

## Android 命令表（<S>/scripts/android/）

| 命令 | 说明 |
|---|---|
| `build.sh [flutter build 参数]` | 构建 APK（透传，如 `--flavor dev --split-per-abi`；**未指定模式则补 `--debug`**；耗时可能 >2 分钟，设长超时） |
| `install.sh` | 安装 APK 到设备 |
| `run.sh` | 冷启动（force-stop → install → am start） |
| `logs.sh [行数] [关键词]` | logcat 按 PID 抓取 + 异常摘要，默认 200 行 |
| `logwatch.sh <签名> [超时秒] [间隔秒]` | **等**指定日志签名出现（动态跟随 PID，App 重启不僵死）。超时秒 ≤100（更长等待用 `bg.sh` 包装本脚本）；退出码：命中 `0` / 超时未命中 `1` / 用法错 `2` / 环境问题 `3`（无设备、非项目根、App 全程未启动） |
| `logclear.sh` | 清空 logcat 缓冲（复现前用） |
| `shot.sh` | 截图到 build/debug/screen.png（默认**只报路径**；确需 `Read` 须按「页面观测阶梯」L2 白名单写明理由） |
| `pull.sh <设备侧路径> [本地名]` | 把设备上的文件拉到 build/debug/（自带 `mkdir -p` ⇒ **subagent 档没有 `mkdir` 权限时的落点载体**） |
| `ui.sh` | uiautomator 元素清单（**Flutter 未暴露语义树**时为空，属正常；但空清单也可能是解析失败 ⇒ 拿 `共 N 个可点击节点` 与 `count` 交叉核对） |
| `tap.sh x y` 或 `--text 关键词` | 点击；危险按钮必须先 shot 确认页面。关键词为**字面包含（忽略大小写）、非正则**（故 `[`/`.`/`\|` 等按普通字符处理）。`--text` 三失败态**均为 `rc=1`**、靠消息区分：`❌ 无法获取 UI（ui.sh rc=N）`＋ui.sh 输出末 5 行（dump 级失败）／`❌ 页面无可点击节点（ui.sh rc=0 / TSV 0 行）`＋透传 `共 N 个可点击节点`（N>0 ⇒ 有节点但被 text/desc 过滤）／`❌ 未找到…`＋`💡 可用元素` 候选清单。另：label 本身含 `|` 时**显示**会被截断（`cut -d'|' -f1`；坐标仍取末两列、不受影响）—— 现状特征化，组 15.25–15.27 钉死（15.26 直断坐标仍取末两列） |
| `swipe.sh x1 y1 x2 y2 [ms]` | 滑动 |
| `settle.sh [--mode auto\|ui\|screen] [--timeout 25] [--interval 0.4] [--keep]` | **等 UI 静止**。默认 `--mode auto`：语义树可用则比两帧 `uiautomator dump`，**语义树无内容（0 个 text/desc 节点）或 dump 连续失败/持续不完整时自动降级整屏像素**（`screencap -p` 比对）。滑动/点击后**先 settle 再 `shot.sh`/`ui.sh`**，避免把动画中间帧当「页面错乱」。退出码：`0`=已静止（输出必带 `判据=ui\|screen`）/ `1`=超时未静止（⚠️ 文案 + 替代手段，不是异常）/ `2`=用法错 / `3`=**判定不可信**（仅 `--mode ui`：语义树无内容、dump 持续失败或不完整；本 3 ≠ `bg.sh` 的 3=LOST）。失败默认保留两帧在 `build/debug/.settle_*`，`--keep` 时成功也保留；screen 阶段一帧都取不到时终报「整屏截图始终不可用」（不谎报「未静止」） |
| `findtap.sh <关键词> [--max 6] [--dir down\|up] [--wait 0.4]` | **滑动查找并点击**（等价 `scroll --until`）：目标不在当前屏时自动滚动，省掉「滑一次、dump 一次」的手工循环。匹配语义与 `tap.sh --text` 一致（字面包含、忽略大小写、非正则）；命中的文本节点非 `clickable` 时按节点中心坐标兜底并**在输出中注明**。**语义树无内容时首轮立即失败**（不白滑 `--max` 屏）并给 Maestro → Vision → 坐标三级降级路径。退出码：`0`=命中并点击 / `1`=`--max` 次后仍未命中**或语义树无内容** / `2`=用法错 |
| `input.sh (--field <关键词> \| --id <元素id> \| --editable-index N) (--text <值>\|--text-from [文件]\|--text-stdin) [--account NAME] [--key NAME] [--mask] [--append] [--clear-only] [--index N] [--max-retry 1] [--slow] [--one-key] [--no-probe] [--dry-run]` | **输入框闭环**：定位（`--field` 匹配 text/id 子串；`--id` 只匹配 id 字段；`--editable-index N` 按「页面上第 N 个可编辑框」定位——用于**既无 text 也无 id** 的输入框，Flutter/Compose 常见，2026-11-12 真机实测）→ **焦点自检**（`dumpsys input_method` 的 `mInputShown=false` ⇒ rc=7 且**未删未输**，防 DEL 落到别的框；该字段在部分 ROM 缺失时只告警）→ **清空**（`MOVE_END` + `KEYCODE_DEL`×(len+3)，`--one-key` 逐发兼容老 ROM）→ 分段输入（≤20 字符/段，`--slow` 段间隔 0.6 s）→ **读回校验**（按 `bounds` 精确定位；漂移时退「可编辑框序号 / 关键词 + 仅可编辑节点 + 同 id/total」复定位；拿不到唯一可编辑节点就按读回失败处理；校验阶段语义树重取一次仍空 ⇒ rc=4，不混成 rc=6）→ 不符重试一次（重试前重新定位并复检焦点；⚠️ `--append` 不自动重试——重试会清空旧内容，把追加变替换）。`--text-from` 缺省读项目根 `.debug-login.secret`（`init.sh` 生成、0600、已入 `.gitignore`），掩码/凭据来源输出恒 `****`；多账号用 `--account <组名>` 取 `[acct:<组名>]` 组内 `--key`（缺省 `ACCOUNT`），组/角色不存在、配 `--text`/stdin 均 rc=2（错误信息列出可用组/角色，不含值）；校验用快照写临时文件、退出即删。⚠️ `adb input text` **只支持 ASCII**（中文/emoji ⇒ rc=8 改走 Maestro `eraseText`+`inputText`）；字面 `%s` 会被当空格（框架限制）。退出码：`0` 通过 / `1` 未找到（附候选）/ `2` 用法或凭据权限错 / `3` 环境不可用 / `4` 语义树为空 / `5` 清空失败（`--clear-only` 读回非空时先做**占位符哨兵探测**：空框的 hint 会被语义树当成 text，2026-11-12 实测；探测会向框内输入 1 个字符再删掉，有副作用时用 `--no-probe` 关闭） / `6` 读回不符 / `7` 派发失败或**点击未获焦点（未做任何删除/输入）** / `8` 含非 ASCII |

## Vision 命令（<S>/scripts/vision/）

| 命令 | 说明 |
|---|---|
| `python vision_read.py --image <path> --task <task> [--question "..."] [--region x1,y1,x2,y2] [--compare-image <path>] [--no-cache]` | 视觉分析：ui_analysis/ocr/find_element/compare/error_analysis，返回结构化 JSON（含 bbox/confidence） |

## 测试分层策略

| 层级 | 命令 | 耗时 | 依赖 |
|---|---|---|---|
| 单元测试 | `flutter test test/<file>` | < 10s | 无 |
| Widget 测试 | `flutter test widget_test.dart` | 10s-1min | 无 |
| Integration 测试 | `flutter test integration_test/<file>.dart -d <device>` | 1-3min | 模拟器/真机 |

**优先级**：能 unit 不 widget，能 widget 不 integration。integration_test 拆成多个独立 test 文件、模拟器优先，命令同样走 `bg.sh`（见核心规则 7）。
