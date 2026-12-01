# 审查：safe_run.sh 缓存目录软链写面（第 1 轮）

- 日期：2026-12-01
- 范围：`scripts/safe_run.sh`、`scripts/test_safe_run.sh`（新增 N14）、`SKILL.md`、`references/permission-discipline.md`、`docs/baton/debug-loop.md`
- 结论：**通过**（无阻断项，附可选改进）

## 背景（已实测确认，未要求审查方复验）

macOS Seatbelt（`sandbox-exec`）的 `(subpath ...)` 按 **vnode 真实路径**匹配。本机 `~/.gradle`、`~/.pub-cache`、`~/.android` 均为指向 `/Volumes/KIOXIA/dev/...` 的软链，因此 `--profile build` 只放行 `${HOME}/.gradle` 字面路径时，写 `~/.gradle/wrapper/dists/<dist>.zip.lck`（链接路径）与写真实路径**都 EPERM**，Gradle wrapper 在解包阶段被挡死（两个 Flutter 工程同时复现，非工程问题）。实测加真实路径 allow 后两者都通；并在沙箱内真跑 `gradle --offline -q hello`（Gradle 9.1）成功。

## 改动要点

- `safe_run.sh` 新增 `emit_write_path()`：缓存/状态目录输出「字面 + 真实」两条 allow；`-L` 走既有 `resolve_symlink_chain`，否则 `cd && pwd -P`；解析失败不 fail-closed，仅 stderr 告警。
- 应用点：`~/.maestro`、`~/.appium`、`~/Library/Logs/maestro`（所有 profile）；build 的 `~/.pub-cache`、`~/.gradle`、`~/.android`（新增写面）、`~/Library/Caches`、`~/Library/Developer`、`~/.dart-tool`；ios 的 `~/Library/Developer`、`~/Library/Caches/com.apple.dt.Xcode`。

## 审查结论明细（四维度静态核实成立）

1. **安全面**：`emit_write_path` 调用点均位于凭证 deny 段之前，last-match-wins 下 deny 恒胜；沙箱内命令无法替换 `$HOME` 下的顶层软链（改链需写 `$HOME` 本体，未放行）⇒ 不构成新的提权路径。
2. **正确性**：四分支完备（`-L` / 目录 / 不存在 / 解析失败），`q()` 已转义，`$r = $p` 去重，告警走 stderr 不会被 `> "$PROF"` 吞掉。
3. **与 Flutter SDK `bin/cache` 逻辑**：SDK 面因路径源自 PATH 刻意 fail-closed；HOME 缓存面用户自管、刻意非 fail-closed，语义互补。
4. **N14 是真负控制**：假 HOME 与软链目标放在 `$TMPDIR`、`/private/tmp` 写面之外（规避兜底假绿）；假 HOME 下补建 `projects/proj` 适配 `ALLOW_ROOTS`；trap `${VAR:+...}` 守卫回收副作用。

## 可核销问题清单（第 1 轮提出 → 处置）

| # | 位置 | 严重度 | 问题 | 处置 |
|---|---|---|---|---|
| 1 | safe_run.sh ios 段 | Medium | ios profile 的两条缓存软链 allow 在凭证 deny **之后**，若软链目标落在 deny 子树，allow 会反盖 deny | **已修**：敏感面 deny 整段移到 profile 末尾（`esac` 之后），deny 恒为最后匹配，与目录布局无关 |
| 2 | permission-discipline.md | Low（既有） | deny 写字面路径，敏感目录**本体**是软链时 deny 对其真实路径无效 | **记账**：写入 `docs/baton/debug-loop.md` 待办，下轮单独评估（会牵动凭证面 fail-closed 语义） |
| 3 | `~/.android` 写面 | Low | 含 `adbkey` / `debug.keystore` / `avd/`，新增写面可换钥 | **判定正当**并在 `references/permission-discipline.md` 补取舍说明（构建链硬依赖，读面本就全局可达） |
| 4 | `emit_write_path` 不存在分支 | Low | 目录不存在且父级是软链时字面 allow 无意义且无告警 | **不修**（缓存目录随后创建即为普通路径；父级软链场景由 `-d` 分支覆盖） |
| 5 | N14 ui 负控制 | Low | 只断 `RC≠0`，rc=2/117 也算通过 | **已修**：补断言输出须含 `Operation not permitted` |
| 6 | N14 | P2 | `RC=$?` 捕获未使用 | **已修**：改为 `expect_rc "N14 build profile 正常执行" 0 "$RC"` |
| 7 | baton 覆盖面清单 | P2 | 「（build/ios）」分组不精确 | **已修**：按 profile 分条列出 |

## 待核实（审查方未能执行，由主会话补齐）

1. 审查方因权限只能读、未能实跑：主会话实跑 `test_safe_run.sh` 全量 **54 项 ✅**（第 1 轮为 53 项，第 1 轮后按反馈补 1 项断言）。
2. 真实大盘软链下的 dump 目检 + 沙箱内 `gradle --offline -q hello` 成功（`HELLO-FROM-SANDBOX`），已背书。

## 复核（主会话）

- `bash -n` 两个脚本通过。
- 沙箱内实测：`--profile ios` dump 中 deny 段确为最后两行；`~/.ssh` 写 DENIED、`~/.config/opencode` 写 EPERM；build profile 经软链写 `~/.gradle`、`~/.pub-cache`、`~/.android` 全部成功。
- 反证负控制有效性：把 `emit_write_path` 退回「只放字面路径」，N14 立即 3 项失败。

第 2 轮增量复审见 `20261201-safe-run-symlink-cache-allow.r2.md`。

---

**终态补充（第 2 轮之后）**：采纳第 2 轮建议新增 `N15-敏感面顺序`（四个 profile × 3 断言 = 12 项，并反证过），`test_safe_run.sh` 最终 **66 项 ✅**；`SKILL.md` / baton 的用例数与描述已同步为 66 与「敏感面 deny 顺序」。
