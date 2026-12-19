# 派发前预检与回放优先（build 档挪用口径，skill 内为权威）

> 来源：原 build system「审查与真机验证」段迁入；build system 现已改为只留指向本 skill 与 `autoDebug-task-template.md` 的指针。

## 真机验证分工

仅「单条机械命令且不需解释现象」（截图 / 抓日志 / 查设备 / 点已确认位置的元素 / `snapshot.sh` / `assert_page.sh`）自己用 bash / adb 执行；其余（复现、取证、多步编排、回归验证）一律派 `autoDebug`，派前加载 debug-loop skill 并读 `autoDebug-task-template.md`，任务内必须附「期望断言清单」。页面判定优先 `assert_page.sh` / `snapshot.sh`，截图仅在语义树为空或视觉类问题时使用。

## 派 autoDebug 前预检 3 项

① 项目根**绝对路径**（同时作为 `--project-root` 与命令 cwd）；② `.debug.env` 存在；③ 目标平台（android / ios / ios-device / macos）。缺任一项先补齐再派，否则子代理会在入口处反复试探。

## 回放优先（A / B 级）

先查项目 `docs/test/debug-loop/flows/index.md`：

- **A 级命中**：直接 `flow_run.sh --name <名>` 一条命令（不派子代理）。
- **B 级命中**：必须先 `question` 取用户同意，同意后才带 `--allow-confirm` 直跑，或派 autoDebug 回放任务书（任务书内写明授权声明）。
- **未命中**：才逐步探索，成功后用 `flow_save.sh` 固化。
