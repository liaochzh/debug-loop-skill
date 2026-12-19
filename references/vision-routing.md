# Vision 命令与 UI 复现循环（debug-loop 正文迁入）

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
