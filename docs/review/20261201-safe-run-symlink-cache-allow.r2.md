# 审查：safe_run.sh 缓存目录软链写面（第 2 轮 / 增量复审）

- 日期：2026-12-01
- 范围（增量）：`scripts/safe_run.sh` 敏感面 deny 段后移（L317–318 注释 / L390–L405 块）、`scripts/test_safe_run.sh` N14（L465–L517）、`SKILL.md:208`、`docs/baton/debug-loop.md`、`references/permission-discipline.md`
- 结论：**通过**（无阻断项）

## 增量核实

### 1. deny 段移到末尾 —— 成立

1. 块内容字节级不变，内部相对顺序完整保持：opencode 写 deny → LaunchAgents/登录脚本 deny → `.env` deny → **`.debug.env` allow 仍紧贴 env deny 之后** → opencode 读 deny → **凭证 deny 仍最最后**（`~/.ssh/x.debug.env` 边界语义不变）。
2. 「恒为最后匹配」成立：块结束后到 `} > "$PROF"` 之间无任何 `echo`；`SAFE_RUN_DUMP_PROFILE` 是块外复制，不写回。
3. 早于 deny 的 allow 无被误覆盖项：deny 只有 `file-read*` / `file-write*` 谓词，`allow network*`、`network-inbound/bind`、全部 `mach-lookup`（含 build 的 trustd）不受影响。
4. 唯一真实语义变化即修复目标：ios 段两条 `emit_write_path` 由 deny 之后移到之前 ⇒ 正常布局行为不变，仅「软链真实路径恰落凭证子树」时由反盖变为 deny 恒胜。
5. 安全浅查：`emit_write_path` 输出经 `q()` 转义，`)` 在字符串字面量内无害，无 SBPL 注入面。

### 2. N14 增量 —— 成立

- `RC=$?` 已被 `expect_rc` 消费（首轮 #6 核销）；负控制三分支钉死拒因须含 `Operation not permitted`（首轮 #5 核销）；三分支合计仍 1 个断言位，不重复计数。
- N14 在 Darwin 门禁内，`if/fi` 配对平衡；trap 用 `${VAR:+…}` 守卫 + 组尾回收；假 HOME / 软链目标置于 `$TMPROOT` 外，负控制无兜底假绿；`N14_REAL` 与实现同为 `pwd -P` 归一。

### 3. 文档 —— 与代码逐条对得上

54 项口径一致（当时）；baton 覆盖面清单（公共三项 / build 六项含 `~/.android` / ios 两项）与代码一致；历史段「46 项 / df8fa09」正确留档未动；「deny 段在末尾」「`~/.android` 取舍」「deny 不跟软链为既有局限」表述属实。

## 可核销问题清单

| # | 来源 | 严重度 | 说明 | 处置 |
|---|---|---|---|---|
| 1 | 第 1 轮 #1（ios allow 反盖 deny） | Medium | deny 整段后移，静态核实成立 | **已核销** |
| 2 | 第 1 轮 #5（N14 负控制 rc=2/117 假通过） | Low | 补 EPERM 断言 | **已核销** |
| 3 | 第 1 轮 #6（`RC` 未使用） | P2 | 改为 `expect_rc` | **已核销** |
| 4 | 第 1 轮 #7（baton 覆盖面清单） | P2 | 按 profile 分条 | **已核销** |

## 可选改进（不阻断）

| # | 位置 | 严重度 | 说明 | 处置 |
|---|---|---|---|---|
| 1 | `test_safe_run.sh` | Low | 「deny 恒在末尾」只有注释约束 ⇒ 建议形态断言（写面 allow 行号 < 首条 deny 行号，四 profile 各验） | **已采纳**：新增 `N15-敏感面顺序`（12 项），并反证（deny 后追加写面 allow ⇒ 八条负断言全红） |
| 2 | `test_safe_run.sh:32/:122` | P2（既有） | 跳过提示「N2–N5/N7/N8」口径滞后（门禁实际覆盖更广） | **已修**：统一为「N2–N15」 |

## 待核实（审查方未能执行，由主会话补齐）

- 审查方 shell 权限受限，未复跑。主会话实跑：`test_safe_run.sh` 全量 **66 项 ✅**（54 + N15 的 12 项）；`--profile ios` dump 目检 deny 为最后两行；`~/.ssh` 写 DENIED、`~/.config/opencode` 写 EPERM；沙箱内 `gradle --offline -q hello` 成功。
