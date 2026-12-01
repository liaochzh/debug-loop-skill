# 审查：safe_run.sh 项目 build 软链闸门（第 4 轮）

- 日期：2026-12-01
- 范围（新改动）：`scripts/safe_run.sh` 的 `emit_write_path_guarded` / `is_project_root_child` / `canon_path`，`scripts/test_safe_run.sh` 的 N17，以及 `SKILL.md`、`references/permission-discipline.md`、`references/troubleshooting.md`、`docs/baton/debug-loop.md`
- 结论（审查方）：**需修改**（1 项 High 阻断 + 1 项 Medium）→ **已全部修复并复验**

## 审查方原始的阻断项与建议

| # | 位置 | 严重度 | 问题 | 处置 |
|---|---|---|---|---|
| 1 | `safe_run.sh` 闸门 | **High** | `in_allow_roots` 是**前缀匹配**，白名单**条目本体**会过闸（`build -> /Volumes` / `build -> ~/projects`）⇒ emit `(allow file-write* (subpath "/Volumes"))`，等于放开全部挂载卷 / 整个项目区，**超出任何合法单项目根能给出的最大面**；而 `--project-root` 校验本身是拒本体的（L124-129），论证在根本体处不成立 | **已修**：新增 `is_project_root_child()`，拒 `/`、`$HOME`、任何 `ALLOW_ROOTS` 条目**本体**、以及 `$ROOT` 本体 |
| 2 | `safe_run.sh` 闸门 | Medium | `build -> ..` 过闸后 ui profile 得到整个 ROOT 写面，打破 N17 守护的「ui 项目根本体不可写」不变量 | **已修**：同上（`$ROOT` 本体一并拒） |
| 3 | `test_safe_run.sh` N14 cleanup | P2 | `N16_HOME=""; N17_DIRS=""` 为死赋值 | **已修**：删除 |
| 4 | `test_safe_run.sh` cleanup | P2 | `rm -rf $N17_DIRS` 未加引号按词切分 | **已修**：改为 `for _d in $N17_DIRS; do rm -rf "$_d"; done` |
| 5 | `safe_run.sh` 告警措辞 | P2 | 「断链/成环」告警在「父目录不存在」时也出现，与 `emit_write_path` 不一致 | **已修**：统一为「断链/成环软链（或父目录不存在）」 |
| 6 | `troubleshooting.md` adbkey 处置 | P2 | 「先跑一次 `--profile build` 的任意命令」不必然触达 adb | **已修**：收紧为 `--profile build -- adb start-server` |

## 修复过程中额外发现（自测时暴露，审查方未覆盖）

**`resolve_symlink_chain` 出口会残留 `..`，导致字符串比较被绕过。**
实测：`<ROOT>/docs/test -> ..` 时，解析结果是 `<ROOT>/docs/..`（不是 `<ROOT>`），于是 `$r == $ROOT` 的判定不成立、`in_allow_roots` 前缀也命中 ⇒ **修复 #1/#2 之后仍能拿到整个 ROOT 写面**。
修法：新增 `canon_path()`（`-d` 用 `pwd -P`；否则父目录真实路径 + 文件名；并把 `//X` 压成 `/X` —— `cd /X && pwd -P` 对 `//X` 输入会保留双斜杠），`real_path_of` 统一经它返回。

## 复验（主会话）

- `test_safe_run.sh` 全量 **90 项 ✅**（N14 7 + N15 16 + N16 7 + N17 13 = 43 沙箱专项 + 其余）。
- 反证 A：把闸门退回 `in_allow_roots` ⇒ N17 **4 项红**（`/Volumes` 本体、ROOT 本体各 2 项）。
- 反证 B：把 `emit_write_path_guarded` 退回「只放字面路径」⇒ N17 **3 项红**。
- 反证 C：把 `emit_deny_resolved` 调用替换成 `:` ⇒ N16 **2 项红**。
- 行为实测：`build -> /Volumes` ⇒ 告警「不是某个合法项目根的下辖位置」且 dump 无 `/Volumes`；`docs/test -> ..` ⇒ 告警指向 ROOT 本体且 dump 无 ROOT；`build -> ~/projects/<x>` ⇒ 放行且写入成功；`docs/test -> ~/<非白名单>` ⇒ 拒；悬空软链（父目录存在）⇒ 放行幻影路径（设计如此）。
- 端到端：沙箱内 `gradle --offline -q hello` 仍成功（`Hello-3`），`~/.gradle`/`~/.pub-cache` 真实路径仍正确 emit。
- 顺序不变量：N15 四 profile 仍通过（allow 全在 deny 前、末行是 deny、含 `~/.ssh` 凭证 deny）。
