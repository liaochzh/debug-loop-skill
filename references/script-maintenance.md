# 脚本维护（改 `scripts/` 前后必读）

> 改 `scripts/bg.sh` / `scripts/test_bg.sh` / 任一 `scripts/**/*.sh` 前先读本篇，避免改完不跑回归。

## 回归怎么跑

**改动 `scripts/bg.sh` 或 `scripts/test_bg.sh` 后，必须先跑完整回归**（全量用例，实测约 33s；新增 kill 用例已并入）：

```bash
bash <S>/scripts/test_bg.sh          # 全量
bash <S>/scripts/test_bg.sh -f 静态  # 仅语法+编码（<1s）
bash <S>/scripts/test_bg.sh -f clamp # 只跑某组
```

**若**本 skill 位于 git 仓库内且仓库有 `hooks/pre-commit`（新 clone/换机后需一次性 `git config core.hooksPath hooks` + `chmod +x hooks/pre-commit`），则提交时自动跑**静态组**（快）。⚠️ 当前机器上 `~/.config/opencode` **不是 git 仓库、也没有 `hooks/` 目录** ⇒ 只能手动跑全量（见上）。即便钩子存在，它也**只覆盖静态组**：退出码契约、参数守卫、clamp、detach 等行为回归**必须手动跑**；另外 `git merge`/`rebase`/`cherry-pick`/`am` **不经过**钩子（`git commit --amend` 会经过），这些场景需自行跑全量。

> 新增脚本**无需手工登记**：钩子按 `scripts/*.sh` 后缀匹配、静态组按目录递归收集，均自动覆盖（改脚本即触发静态校验）。

## 写脚本的两条硬约束（均有回归守卫）

- 变量后紧跟中文/全角标点时必须写 `${VAR}` —— macOS bash 3.2 在 UTF-8 locale 下会把全角字符并入变量名（`$VAR（` 被解析成变量 `VAR（…`）
- `usage()` 按内容边界（首个非注释行）截取头部，**禁止硬编码行号**（头部增删注释会泄漏代码行）

## 设计来源与取舍

> 设计来源与取舍（哪些做法借鉴自 agent-device / MobileBuildMCP / ship-mobile-app，哪些明确不采纳）见
> `references/upstream-references.md` —— 再次调研前先读它，避免重复评估同一来源。
