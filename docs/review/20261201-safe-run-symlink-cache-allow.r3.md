# 审查：safe_run.sh 敏感面 deny 跟随软链（第 3 轮）

- 日期：2026-12-01
- 范围（新改动，非前两轮复审）：`scripts/safe_run.sh`（`real_path_of` / `emit_deny_resolved` / 末段 emit 清单 / `emit_write_path` 复用改造）、`scripts/test_safe_run.sh`（N16 新增、N15 扩大）、`SKILL.md`、`references/permission-discipline.md`、`docs/baton/debug-loop.md`
- 结论：**通过**（无阻断交付问题）

## 本轮要解决的问题（已实测 POC）

deny 只写字面路径时，若敏感目录**本体是软链**（`~/.ssh` → `/Volumes/KIOXIA/dev/sr-ssh-probe`），且该真实路径落在任一可写白名单内（如 `--project-root /Volumes`），**直接按真实路径写就成功**（修复前实测写入成功）。

修法：`emit_deny_resolved()` 为每条敏感项补真实路径 deny（`subpath`；文件用 `literal`）；`emit_write_path` 改为复用 `real_path_of()`。

## 逐项判定

1. **方向与误伤** ✅ 只输出 deny，不可能「多放」；仅 `$r != $p` 时输出。文件场景取「dirname 真实路径 + basename」，deny 落文件自身且 `kind=literal`，不误伤同目录兄弟文件。字面 deny 与 emit 清单逐项比对，谓词一一对应、无遗漏。
2. **顺序** ✅ 所有 allow（含双份放行、network、case 分支）都在 deny 段之前；凭证目录本体是软链时末行变成 emit 的 `(deny file-…)`，仍以 `(deny file-` 开头 ⇒ N15 末行断言两种情形都成立。
3. **与 `.debug.env` allow 的相对位置** ✅ `.debug.env` 通配 allow 位于全部真实路径 deny 之前 ⇒ 软链敏感目录真实路径下的 `x.debug.env` 读仍被拒。`.env` 正则 deny 无需补真实路径（正则对两种形态同形匹配）。
4. **N16 是真负控制** ✅ 真实目标放 `$TMPROOT`（写面恒放行）+ 非软链正向对照 ⇒ 拒绝只可能来自新 deny；「替换成 `:` 后 2 项红」与断言结构吻合；假 HOME 下 `ALLOW_ROOTS` 动态展开自洽；cleanup 完整。
5. **`emit_write_path` 等价性** ⚠️ 一处边缘差异（见问题 #1），已修注释而非行为。

## 问题清单与处置

| # | 位置 | 严重度 | 问题 | 处置 |
|---|---|---|---|---|
| 1 | safe_run.sh `real_path_of` 注释 | Medium | 注释称「断链 ⇒ return 1」，但目标不存在而父目录存在时实际返回该路径（幻影路径），`emit_write_path` 不会告警 —— 注释失准 | **已修注释**：明确「目标可尚未创建 ⇒ 正常返回（正是让工具自己建目录）」与「成环/超深/父目录不存在 ⇒ return 1」。行为保持（放行幻影路径是有意的） |
| 2 | docs/baton/debug-loop.md 待办条 | Medium | 「deny 写字面路径…下轮单独评估」与同节「deny 也字面 + 真实」矛盾，会误导后续会话重复评估 | **已修**：改为删除线 + 已修复指向，并列剩余边界（子树内二次软链、假 HOME 场景） |
| 3 | test_safe_run.sh N15 | Low | 只统计 `(allow file-write*)`，将来把其它 allow 插到 deny 中段会漏抓 | **已修**：改为全部 `(allow file-*)`（唯一豁免 `.debug.env`），并反证（在 deny 后追加 `allow file-read*` ⇒ 八项全红） |
| 4 | safe_run.sh 病态布局 | Low | 敏感项软链指向 `/` 或 `$HOME` 祖先时，emit 的 deny 会波及整片目录，表现为「沙箱全挂」难归因 | **已修**：该情形 stderr 输出一行说明（仍 fail-closed 照常 emit） |
| 5 | 字面清单 vs emit 清单两份平行手写 | Low（建议） | 新增敏感项易只加其一，N15 测不出「漏 emit」 | **暂不采纳**：两段相邻且每项一一对应；改成表驱动会打乱 `.debug.env` 与读/写分组间的必需交错。已在此处留注释约束（新增敏感项必须同时加字面行 + emit 调用） |

## 自测（主会话）

- `test_safe_run.sh` 全量 **77 项 ✅**（N14 7 + N15 16 + N16 7）。
- 反证：把 `emit_deny_resolved` 调用替换为 `:` ⇒ N16 两项红；在 deny 后追加 `allow file-write*` / `allow file-read*` ⇒ N15 各八项红。
- 沙箱内 `gradle --offline -q hello` 仍成功；本机敏感目录均非软链 ⇒ 正常 profile dump 与前两轮一致。
