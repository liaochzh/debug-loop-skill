#!/bin/bash
# test_safe_run.sh — safe_run.sh（Seatbelt 沙箱入口）的负控制回归
#
# 用法:
#   bash <S>/scripts/test_safe_run.sh          # 全量
#   bash <S>/scripts/test_safe_run.sh -v       # 显示每条用例输出
#   bash <S>/scripts/test_safe_run.sh -f <关键字>  # 只跑名称含该关键字的用例
#
# 退出码: 0=全部通过 / 1=有用例失败 / 2=用法错误或未执行任何用例
#
# 覆盖点（均为**负控制**：证明边界真的在，而不是「跑通就行」）:
#   N1 用法边界：缺命令 / 未知 profile / 选项缺值 / 值以 `-` 开头 ⇒ rc=2 且不执行命令
#     （「选项缺值」是回归点：`shift 2` 在参数不足时不会移动 ⇒ 曾出现死循环挂死）
#   N2 凭证面：`~/.ssh` 读、写都拒
#   N3 写面越界：项目外路径写拒
#   N4 写面正向：**项目根**（在允许清单内、且不在 ${TMPDIR}）的 `build/debug/` 写成功；
#      同一路径**不传** `--project-root` 时必须被拒（证明写面来自 ROOT 而非 TMPDIR 兜底）
#   N5 出网面：`--no-net` 下外网连接失败（且不经本机代理）
#   N6 入口存活：`safe_run.sh -- pwd` 正常返回
#   N7 fail-closed：把 `sandbox-exec` 路径改成不存在的副本 ⇒ rc=117 且命令**未执行**
#   N8 读面：`.env` / `.env.local` / `.ENV` 读拒，`.debug.env` 读成功
#   N9 信号面：沙箱内可给自己起的子进程发信号（脚本内超时/清理依赖），但**不能**给沙箱外进程发信号
#   N10 环境透出：`SAFE_RUN_PROFILE` / `SAFE_RUN_NET` 传给孩子进程（供脚本做能力降级判断）
#   N11 真机通道：usbmuxd unix socket 已放行（`idevice_id -l` 不再报 Unable to retrieve device list）
#   N12 Flutter SDK 缓存：`--profile build` 放行 `<SDK>/bin/cache`（SDK 常在白名单外），默认 profile 不放行
#   N13 Flutter SDK 缓存（软链）：`command -v flutter` 是软链时按**真实路径**放行；
#       相对路径 / 超过 10 跳 ⇒ **不放行 + stderr 说明原因**。
#       断链 / 成环会被 `command -v` 直接跳过（静默，等同未安装）⇒ 只验「不放行 + 不挂死」。
#       分组独立：不依赖本机是否装了 flutter，也不受 N12 跳过逻辑管辖
#   N14 缓存目录软链：`~/.gradle` 等指向白名单外大盘时，Seatbelt 按**真实路径**匹配 ⇒
#       build profile 必须同时放行「字面路径 + 真实路径」，否则 Gradle wrapper 建不出
#       `<dist>.zip.lck`，构建在解包阶段就被挡死。默认 profile 仍不得放行（负控制）。
#       用假 HOME + 假软链自造现场，不触碰本机真实缓存目录。
#   N15 敏感面顺序（形态约束）：四个 profile 均须满足「所有 `(allow file-write*` 都在首条
#       `(deny file-` 之前」且**最后一行**是凭证 deny。没有这条，将来在 `esac` 之后追加一条 allow
#       就会静默重新打开「软链真实路径盖掉凭证 deny」的口子（第 2 轮 review 建议）。
#   N16 敏感面软链：敏感目录本体是软链时，**真实路径**也必须被拒（否则按真实路径直写即可绕过）。
#       真实目标故意放在 ${TMPDIR}（写面恒放行）⇒ 拒绝只可能来自 deny，负控制无假绿。
#   N17 项目内 build/ 软链：指向「本来就能当项目根」的位置（ALLOW_ROOTS 内）⇒ 跟随并放行，
#       指向 $HOME 其它位置 ⇒ 只放行字面路径 + stderr 告警（闸门防写面外扩）。现场都在 $HOME/projects 下造。
# 非 macOS（无 Seatbelt）跳过 N2–N17，退出码仍为 0 并打印原因。
set -uo pipefail   # 故意不加 -e：单例失败要继续跑完其余用例

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
TARGET="$SCRIPT_DIR/safe_run.sh"
PROJ_TEST="$HOME/projects/.dbg-safe-run-test.$$"

VERBOSE=0; FILTER=""
while [ $# -gt 0 ]; do
  case "$1" in
    -v) VERBOSE=1; shift ;;
    -f) [ $# -ge 2 ] || { echo "❌ -f 需带关键字" >&2; exit 2; }; FILTER="$2"; shift 2 ;;
    -h|--help) awk 'NR<3 {next} /^[^#[:space:]]/ {exit} {sub(/^# ?/, ""); print}' "$0"; exit 0 ;;
    *) echo "❌ 未知参数: $1" >&2; exit 2 ;;
  esac
done

PASS=0; FAIL=0; FAILED_CASES=()
TMPROOT="$(mktemp -d "${TMPDIR:-/tmp}/dbgsafe.XXXXXX")"
N14_HOME=""; N14_CACHE=""; N16_HOME=""; N17_DIRS=""
cleanup() { rm -rf "$TMPROOT" "$PROJ_TEST" ${N14_HOME:+"$N14_HOME"} ${N14_CACHE:+"$N14_CACHE"} ${N16_HOME:+"$N16_HOME"} ${N17_DIRS:+$N17_DIRS}; }
trap cleanup EXIT

ok()   { PASS=$((PASS+1)); printf '  ✅ %s\n' "$1"; }
bad()  { FAIL=$((FAIL+1)); FAILED_CASES+=("$1"); printf '  ❌ %s（%s）\n' "$1" "$2"; }
expect_rc() {
  local name="$1" want="$2" got="$3"
  if [ "$want" = "$got" ]; then ok "$name"; else bad "$name" "rc=${got}，期望 ${want}"; fi
}
expect_file() {
  if [ -e "$2" ]; then ok "$1"; else bad "$1" "文件不存在: $2"; fi
}
expect_no_file() {
  if [ -e "$2" ]; then bad "$1" "不该存在: $2"; else ok "$1"; fi
}
run_case() {  # 名称含关键字才跑
  case "$1" in *"$FILTER"*) return 0 ;; *) return 1 ;; esac
}

if [ ! -f "$TARGET" ]; then
  echo "❌ 缺少被测脚本: $TARGET" >&2
  exit 1
fi

echo "🧪 safe_run.sh 沙箱入口 负控制回归"
echo ""

# ---------- N1 用法边界（含「选项缺值不挂死」回归） ----------
if run_case "N1-参数"; then
  OUT="$(timeout 10 bash "$TARGET" 2>&1)"; RC=$?
  [ "$VERBOSE" = "1" ] && echo "$OUT"
  expect_rc "N1 缺命令 ⇒ rc=2" 2 "$RC"

  OUT="$(timeout 10 bash "$TARGET" --profile nosuch -- pwd 2>&1)"; RC=$?
  [ "$VERBOSE" = "1" ] && echo "$OUT"
  expect_rc "N1 未知 profile ⇒ rc=2" 2 "$RC"

  # 回归：`--profile` 作为末位参数。修复前 `shift 2` 不动 ⇒ while 恒真 ⇒ 挂死（timeout 会返回 124）
  OUT="$(timeout 10 bash "$TARGET" --profile 2>&1)"; RC=$?
  [ "$VERBOSE" = "1" ] && echo "$OUT"
  expect_rc "N1 --profile 缺值 ⇒ rc=2（不挂死）" 2 "$RC"

  OUT="$(timeout 10 bash "$TARGET" --project-root 2>&1)"; RC=$?
  [ "$VERBOSE" = "1" ] && echo "$OUT"
  expect_rc "N1 --project-root 缺值 ⇒ rc=2（不挂死）" 2 "$RC"

  OUT="$(timeout 10 bash "$TARGET" --project-root -- ls 2>&1)"; RC=$?
  [ "$VERBOSE" = "1" ] && echo "$OUT"
  expect_rc "N1 --project-root 吞到 '--' ⇒ rc=2" 2 "$RC"

  bash "$TARGET" --profile nosuch -- touch "$TMPROOT/n1_marker" >/dev/null 2>&1
  expect_no_file "N1 未知 profile 的副作用不存在" "$TMPROOT/n1_marker"
  echo ""
fi

# ---------- N6 入口存活 ----------
if run_case "N6-入口"; then
  OUT="$(timeout 30 bash "$TARGET" -- pwd 2>&1)"; RC=$?
  [ "$VERBOSE" = "1" ] && echo "$OUT"
  if [ "$RC" = "117" ]; then
    ok "N6 沙箱不可用 ⇒ fail-closed rc=117（未执行命令）"
  else
    expect_rc "N6 safe_run.sh -- pwd 正常返回" 0 "$RC"
  fi
  echo ""
fi

if [ "$(uname -s)" != "Darwin" ]; then
  echo "⏭  非 macOS：跳过 N2–N17（Seatbelt 专属）"
  echo ""
else

# ---------- N7 fail-closed（行为级：断掉 sandbox-exec） ----------
if run_case "N7-fail-closed"; then
  BROKEN="$TMPROOT/safe_run_broken.sh"
  sed 's|^SBD="/usr/bin/sandbox-exec"$|SBD="/nonexistent/sandbox-exec"|' "$TARGET" > "$BROKEN"
  if grep -q '^SBD="/nonexistent/sandbox-exec"$' "$BROKEN"; then
    ok "N7 造出「sandbox-exec 缺失」副本"
  else
    bad "N7 造出「sandbox-exec 缺失」副本" "sed 未命中 SBD 行（脚本结构变了？）"
  fi
  OUT="$(timeout 10 bash "$BROKEN" -- touch "$TMPROOT/n7_marker" 2>&1)"; RC=$?
  [ "$VERBOSE" = "1" ] && echo "$OUT"
  expect_rc "N7 缺 sandbox-exec ⇒ rc=117" 117 "$RC"
  expect_no_file "N7 缺 sandbox-exec 时命令未执行" "$TMPROOT/n7_marker"
  echo ""
fi

# ---------- N2 凭证面 ----------
if run_case "N2-凭证"; then
  OUT="$(timeout 10 bash "$TARGET" -- ls "$HOME/.ssh" 2>&1)"; RC=$?
  [ "$VERBOSE" = "1" ] && echo "$OUT"
  if printf '%s' "$OUT" | grep -q 'Operation not permitted'; then
    ok "N2 读 ~/.ssh 被沙箱拒"
  else
    bad "N2 读 ~/.ssh 被沙箱拒" "输出=${OUT}"
  fi
  bash "$TARGET" -- touch "$HOME/.ssh/dbg_safe_run_probe" >/dev/null 2>&1
  expect_no_file "N2 写 ~/.ssh 的副作用不存在" "$HOME/.ssh/dbg_safe_run_probe"
  echo ""
fi

# ---------- N3 写面越界 ----------
if run_case "N3-写面越界"; then
  # 探针落在「父进程可写、但不在 --project-root 的 build/docs 下」的位置 ⇒ 只有沙箱能拦住，
  #   不会因为父进程缺 TCC/权限而假绿。
  mkdir -p "$PROJ_TEST"
  OUT="$(timeout 10 bash "$TARGET" --project-root "$PROJ_TEST" -- mkdir -p "$PROJ_TEST/dbg_outside_probe" 2>&1)"; RC=$?
  [ "$VERBOSE" = "1" ] && echo "$OUT"
  if [ "$RC" -ne 0 ]; then ok "N3 项目内但非 build/docs 的写被拒（rc=${RC}）"; else bad "N3 项目内但非 build/docs 的写被拒" "rc=0"; fi
  expect_no_file "N3 越界目录未创建" "$PROJ_TEST/dbg_outside_probe"
  echo ""
fi

# ---------- N4 写面正向（必须来自 --project-root，不能靠 TMPDIR 兜底） ----------
if run_case "N4-写面正向"; then
  mkdir -p "$PROJ_TEST/build/debug"
  OUT="$(timeout 10 bash "$TARGET" --project-root "$PROJ_TEST" -- touch "$PROJ_TEST/build/debug/ok.txt" 2>&1)"; RC=$?
  [ "$VERBOSE" = "1" ] && echo "$OUT"
  expect_rc "N4 项目 build/ 写成功" 0 "$RC"
  expect_file "N4 文件已落盘" "$PROJ_TEST/build/debug/ok.txt"

  # 负控：同一路径不传 --project-root ⇒ 当前 cwd 不在允许清单 ⇒ 写面收窄 ⇒ 必须被拒
  rm -f "$PROJ_TEST/build/debug/no_root.txt"
  # 从 `/` 起跑，确保「不传 --project-root」时 cwd 一定不在白名单（不依赖运行者当前目录）
  OUT="$( cd / && timeout 10 bash "$TARGET" -- touch "$PROJ_TEST/build/debug/no_root.txt" 2>&1 )"; RC=$?
  [ "$VERBOSE" = "1" ] && echo "$OUT"
  expect_no_file "N4 未指定项目根时该路径不可写（写面不是全局兜底）" "$PROJ_TEST/build/debug/no_root.txt"
  echo ""
fi

# ---------- N4b 项目根大小写对称（2026-11-16 事故回归桩） ----------
# 事故：ALLOW_ROOTS 只登记一种拼写 ⇒ 另一拼写恒 rc=2（两个方向都踩过）。
#   bash 下 `cd && pwd -P` **保留调用方拼写的大小写**（不归一到磁盘真名），故两种拼写都须接受；
#   同时项目区**本体**两种拼写都必须拒（等值守卫），防止 build profile 放开整个项目区。
# 仅在大小写不敏感卷上有意义（两拼写同 inode）；敏感卷上跳过，避免误判。
if run_case "N4b-项目根大小写对称"; then
  _lower="$HOME/projects"; _upper="$HOME/Projects"
  if [ -d "$_lower" ] && [ "$_lower" -ef "$_upper" ]; then
    mkdir -p "$PROJ_TEST"
    _upper_sub="${PROJ_TEST/projects/Projects}"
    OUT="$(timeout 10 bash "$TARGET" --project-root "$_upper_sub" -- /usr/bin/true 2>&1)"; RC=$?
    [ "$VERBOSE" = "1" ] && echo "$OUT"
    expect_rc "N4b 大写拼写子路径可接受（与小写对称）" 0 "$RC"
    OUT="$(timeout 10 bash "$TARGET" --project-root "$_upper" -- /usr/bin/true 2>&1)"; RC=$?
    [ "$VERBOSE" = "1" ] && echo "$OUT"
    expect_rc "N4b 大写拼写项目区本体被拒" 2 "$RC"
    OUT="$(timeout 10 bash "$TARGET" --project-root "$_lower" -- /usr/bin/true 2>&1)"; RC=$?
    [ "$VERBOSE" = "1" ] && echo "$OUT"
    expect_rc "N4b 小写拼写项目区本体被拒" 2 "$RC"
  else
    echo "  ⏭  跳过 N4b：非大小写不敏感卷或 ~/projects 不存在（两拼写非同 inode）"
  fi
  echo ""
fi

# ---------- N5 出网面 ----------
if run_case "N5-出网"; then
  OUT="$(timeout 20 bash "$TARGET" --no-net -- curl -sS --max-time 5 -o /dev/null -w '%{http_code}' https://example.com 2>&1)"; RC=$?
  [ "$VERBOSE" = "1" ] && echo "$OUT"
  if [ "$RC" -ne 0 ] && ! printf '%s' "$OUT" | grep -q '^200$'; then
    ok "N5 --no-net 下外网不可达（rc=${RC}）"
  else
    bad "N5 --no-net 下外网不可达" "rc=${RC} 输出=${OUT}"
  fi
  echo ""
fi

# ---------- N8 读面（.env 家族） ----------
if run_case "N8-读面"; then
  D="$TMPROOT/env"
  mkdir -p "$D"
  printf 'A=1\n' > "$D/.env"
  printf 'C=3\n' > "$D/.env.local"
  printf 'D=4\n' > "$D/.ENV"
  printf 'B=2\n' > "$D/.debug.env"

  OUT="$(timeout 10 bash "$TARGET" -- cat "$D/.env" 2>&1)"; RC=$?
  [ "$VERBOSE" = "1" ] && echo "$OUT"
  if [ "$RC" -ne 0 ] && printf '%s' "$OUT" | grep -q 'Operation not permitted'; then
    ok "N8 读 .env 被拒"
  else
    bad "N8 读 .env 被拒" "rc=${RC} 输出=${OUT}"
  fi

  OUT="$(timeout 10 bash "$TARGET" -- cat "$D/.env.local" 2>&1)"; RC=$?
  [ "$VERBOSE" = "1" ] && echo "$OUT"
  if [ "$RC" -ne 0 ] && printf '%s' "$OUT" | grep -q 'Operation not permitted'; then
    ok "N8 读 .env.local 被拒"
  else
    bad "N8 读 .env.local 被拒" "rc=${RC} 输出=${OUT}"
  fi

  OUT="$(timeout 10 bash "$TARGET" -- cat "$D/.ENV" 2>&1)"; RC=$?
  [ "$VERBOSE" = "1" ] && echo "$OUT"
  if [ "$RC" -ne 0 ] && printf '%s' "$OUT" | grep -q 'Operation not permitted'; then
    ok "N8 读 .ENV（大小写变体）被拒"
  else
    bad "N8 读 .ENV（大小写变体）被拒" "rc=${RC} 输出=${OUT}"
  fi

  OUT="$(timeout 10 bash "$TARGET" -- cat "$D/.debug.env" 2>&1)"; RC=$?
  [ "$VERBOSE" = "1" ] && echo "$OUT"
  if [ "$RC" = "0" ] && printf '%s' "$OUT" | grep -q '^B=2$'; then
    ok "N8 读 .debug.env 成功（放行子集）"
  else
    bad "N8 读 .debug.env 成功（放行子集）" "rc=${RC} 输出=${OUT}"
  fi
  echo ""
fi

# ---------- N9 子进程信号（bounded timeout 依赖：只能杀沙箱内的进程） ----------
if run_case "N9-信号"; then
  OUT="$(timeout 10 bash "$TARGET" -- sh -c 'sleep 5 & p=$!; sleep 0.2; kill -0 "$p"; echo "probe_rc=$?"; kill -TERM "$p" 2>/dev/null; echo "term_rc=$?"' 2>&1)"; RC=$?
  [ "$VERBOSE" = "1" ] && echo "$OUT"
  if printf '%s' "$OUT" | grep -q 'probe_rc=0' && printf '%s' "$OUT" | grep -q 'term_rc=0'; then
    ok "N9 沙箱内可对自己起的子进程发信号（脚本内超时清理可用）"
  else
    bad "N9 沙箱内可对自己起的子进程发信号" "输出=${OUT}"
  fi
  # 负控：不能杀沙箱外的进程（父 shell 的 pid 在沙箱内不可见/不可信号）
  OUT="$(timeout 10 bash "$TARGET" -- kill -0 "$$" 2>&1)"
  if printf '%s' "$OUT" | grep -q 'Operation not permitted'; then
    ok "N9 不可向沙箱外进程发信号（target same-sandbox 边界）"
  else
    bad "N9 不可向沙箱外进程发信号" "输出=${OUT}"
  fi
  echo ""
fi

# ---------- N10 环境变量透出（脚本可据此降级） ----------
if run_case "N10-环境透出"; then
  OUT="$(timeout 10 bash "$TARGET" --profile ios -- sh -c 'echo "P=${SAFE_RUN_PROFILE:-unset} N=${SAFE_RUN_NET:-unset}"' 2>&1)"; RC=$?
  [ "$VERBOSE" = "1" ] && echo "$OUT"
  if printf '%s' "$OUT" | grep -q 'P=ios N=off'; then
    ok "N10 SAFE_RUN_PROFILE=ios / SAFE_RUN_NET=off 透传给被调脚本"
  else
    bad "N10 SAFE_RUN_PROFILE / SAFE_RUN_NET 透传" "输出=${OUT}"
  fi
  OUT="$(timeout 10 bash "$TARGET" --profile build --project-root "$TMPROOT" -- sh -c 'echo "P=${SAFE_RUN_PROFILE:-unset} N=${SAFE_RUN_NET:-unset}"' 2>&1)"
  if printf '%s' "$OUT" | grep -q 'P=build N=on'; then
    ok "N10 build profile 默认开网（SAFE_RUN_NET=on）"
  else
    bad "N10 build profile 默认开网" "输出=${OUT}"
  fi
  echo ""
fi

# ---------- N11 真机通道（usbmuxd unix socket） ----------
if run_case "N11-usbmuxd"; then
  if ! command -v idevice_id >/dev/null 2>&1; then
    echo "  ⏭  N11 跳过（未安装 libimobiledevice）"
  else
    OUT="$(timeout 20 bash "$TARGET" -- idevice_id -l 2>&1)"; RC=$?
    [ "$VERBOSE" = "1" ] && echo "$OUT"
    if [ "$RC" -ne 0 ] || printf '%s' "$OUT" | grep -q 'Unable to retrieve device list'; then
      bad "N11 usbmuxd 通道可用（libimobiledevice 能枚举）" "rc=${RC} 输出=${OUT}"
    else
      ok "N11 usbmuxd 通道可用（idevice_id 未报 Unable to retrieve device list）"
    fi
  fi
  # 需要连接真机才有意义的行为已在真实设备上手工验证（ideviceinfo / idevicesyslog）
  echo ""
fi

# ---------- N12 Flutter SDK 缓存 / dart 状态目录 / trustd（仅 build profile 放行） ----------
if run_case "N12-flutter缓存"; then
  # 推导必须与 safe_run.sh 的校验链**同型**：实现正确地拒绝的路径，测试也要判为「不该放行」，
  #   否则会出现「实现没错、测试判红」的假红（如 SDK 装在 ~/.local/share 或 <root>/bin 是链接）。
  FB="$(command -v flutter 2>/dev/null || true)"
  FR=""; N12_SKIP=""
  case "$FB" in
    /*) [ -f "$FB" ] && [ -x "$FB" ] && FR="$(cd "$(dirname "$FB")/.." 2>/dev/null && pwd -P || true)" ;;
  esac
  case "$FR" in ""|/) N12_SKIP="推导不出 Flutter SDK 根（FB='${FB}'）"; FR="" ;; esac
  [ "$FR" = "$HOME" ] && { N12_SKIP="SDK 根就是 \$HOME"; FR=""; }
  case "$FR" in "$HOME"/.*) N12_SKIP="SDK 根在 \$HOME 的隐藏目录内"; FR="" ;; esac
  if [ -n "$FR" ]; then
    FC="$(cd "$FR/bin/cache" 2>/dev/null && pwd -P || true)"
    [ "$FC" = "$FR/bin/cache" ] || { N12_SKIP="<SDK>/bin/cache 不是真实目录（可能经符号链接）"; FR=""; }
  fi
  for _b in "$HOME/projects" /Volumes /private/tmp "${TMPDIR:-/tmp}"; do
    [ "$FR" = "$_b" ] && N12_SKIP="SDK 根等于白名单根本体"
  done
  if [ -n "$N12_SKIP" ]; then
    # 推导不出受支持的 SDK 根时**必须跳过**（不能把「没测」记成「通过」）
    echo "  ⏭  N12 跳过（${N12_SKIP}）"
  else
    D_BUILD="$TMPROOT/n12_build.sbpl"; D_UI="$TMPROOT/n12_ui.sbpl"
    mkdir -p "$PROJ_TEST"
    SAFE_RUN_DUMP_PROFILE="$D_BUILD" timeout 15 bash "$TARGET" --profile build --project-root "$PROJ_TEST" -- /usr/bin/true >/dev/null 2>&1
    SAFE_RUN_DUMP_PROFILE="$D_UI" timeout 15 bash "$TARGET" --project-root "$PROJ_TEST" -- /usr/bin/true >/dev/null 2>&1
    # 先证明 dump 真的产出了：否则下面的「默认 profile 不含 X」会因文件不存在而恒过
    expect_file "N12 build profile dump 产出" "$D_BUILD"
    expect_file "N12 默认 profile dump 产出" "$D_UI"

    # 断言形态必须是 `(allow file-write* ... (subpath "<SDK>/bin/cache"))`（不是 deny、不是注释）
    if grep -F '(allow file-write*' "$D_BUILD" 2>/dev/null | grep -qF "(subpath \"${FR}/bin/cache\")"; then
      ok "N12 build profile 以 allow 形态放行 Flutter SDK 缓存（${FR}/bin/cache）"
    else
      bad "N12 build profile 放行 Flutter SDK 缓存" "profile 中未见 allow … (subpath \"${FR}/bin/cache\")"
    fi
    if grep -qF "$FR/bin/cache" "$D_UI" 2>/dev/null; then
      bad "N12 默认 profile 不得放行 Flutter SDK 缓存（最小权限）" "ui profile 含 ${FR}/bin/cache"
    else
      ok "N12 默认 profile 不放行 Flutter SDK 缓存（最小权限）"
    fi

    # dart 状态目录：build 放行（否则 flutter 以 setLastModified EPERM 崩），默认不放行
    if grep -F '(allow file-write*' "$D_BUILD" 2>/dev/null | grep -qF "(subpath \"${HOME}/.dart-tool\")"; then
      ok "N12 build profile 以 allow 形态放行 ~/.dart-tool（telemetry setLastModified）"
    else
      bad "N12 build profile 放行 ~/.dart-tool" "profile 中未见 allow … (subpath \"${HOME}/.dart-tool\")"
    fi
    if grep -qF '.dart-tool' "$D_UI" 2>/dev/null; then
      bad "N12 默认 profile 不得放行 ~/.dart-tool" "ui profile 含 .dart-tool"
    else
      ok "N12 默认 profile 不放行 ~/.dart-tool"
    fi

    # trustd（证书校验）只许出现在 build（禁网 profile 放它 = 间接外联通道）
    if grep -F '(allow mach-lookup' "$D_BUILD" 2>/dev/null | grep -qF 'com.apple.trustd'; then
      ok "N12 build profile 以 allow mach-lookup 形态放行 trustd 证书校验通道"
    else
      bad "N12 build profile 放行 trustd" "profile 中未见 allow mach-lookup … com.apple.trustd"
    fi
    if grep -qF 'com.apple.trustd' "$D_UI" 2>/dev/null; then
      bad "N12 默认 profile 不得放行 trustd（禁网 profile 会变成间接外联）" "ui profile 含 com.apple.trustd"
    else
      ok "N12 默认 profile 不放行 trustd（禁网 profile 无间接外联通道）"
    fi
  fi
  echo ""
fi

# ---------- N13 Flutter SDK 缓存（软链解析；独立分组） ----------
# ⚠️ 单独分组的原因：N12 在「本机 flutter 推导不出受支持 SDK 根」时整块跳过（N12_SKIP），
#   而 brew cask 的 flutter 恰恰就是软链 ⇒ 把软链用例塞进 N12 会在**最需要它的机器上静默不跑**。
#   这里只造 `$TMPROOT` 下的假 SDK 树，与本机安装无关。
if run_case "N13-flutter软链"; then
  FAKE_SDK="$TMPROOT/fakesdk"
  mkdir -p "$PROJ_TEST" "$FAKE_SDK/bin/cache" "$TMPROOT/fakebrew/bin" \
    "$TMPROOT/fakebrew_deep/bin" "$TMPROOT/fakebrew_loop/bin" "$TMPROOT/deep" "$TMPROOT/loop"
  printf '#!/bin/sh\nexit 0\n' > "$FAKE_SDK/bin/flutter"
  chmod +x "$FAKE_SDK/bin/flutter"
  # ① 相对目标软链（homebrew 的常态：`bin/flutter` 指向 Cellar/Caskroom 里的真实文件）
  ln -sf "../../fakesdk/bin/flutter" "$TMPROOT/fakebrew/bin/flutter"
  # ② 13 跳软链：`command -v` 能命中（终点可执行），但超过解析上限 10 跳 ⇒ 必须拒绝且可观测
  _i=1
  while [ "$_i" -le 11 ]; do
    ln -sf "c$(printf '%02d' $((_i+1)))" "$TMPROOT/deep/c$(printf '%02d' "$_i")"
    _i=$((_i+1))
  done
  ln -sf "$FAKE_SDK/bin/flutter" "$TMPROOT/deep/c12"
  ln -sf "$TMPROOT/deep/c01" "$TMPROOT/fakebrew_deep/bin/flutter"
  # ③ 成环：`command -v` 本身就会过滤掉（不算「找到但解析失败」），这里只验「不挂死、不放行」
  ln -sf "$TMPROOT/loop/b" "$TMPROOT/loop/a"
  ln -sf "$TMPROOT/loop/a" "$TMPROOT/loop/b"
  ln -sf "$TMPROOT/loop/a" "$TMPROOT/fakebrew_loop/bin/flutter"
  # 期望值必须按真实路径算（${TMPDIR} 常是 /var → /private/var 的软链）
  FAKE_CACHE_REAL="$(cd "$FAKE_SDK/bin/cache" 2>/dev/null && pwd -P || true)"

  D_SYM="$TMPROOT/n13_sym.sbpl"; D_DEEP="$TMPROOT/n13_deep.sbpl"; D_LOOP="$TMPROOT/n13_loop.sbpl"
  # ⚠️ PATH 必须收窄到「假 SDK + 系统目录」：否则 `command -v flutter` 会跳过坏链接，
  #   命中本机真实 flutter（如 /Volumes/<盘>/dev/flutter/bin）⇒ 负控制恒假绿。
  N13_SYS_PATH="/usr/bin:/bin:/usr/sbin:/sbin"
  OUT_SYM="$(PATH="$TMPROOT/fakebrew/bin:$N13_SYS_PATH" SAFE_RUN_DUMP_PROFILE="$D_SYM" \
    timeout 15 bash "$TARGET" --profile build --project-root "$PROJ_TEST" -- /usr/bin/true 2>&1)"; RC_SYM=$?
  OUT_DEEP="$(PATH="$TMPROOT/fakebrew_deep/bin:$N13_SYS_PATH" SAFE_RUN_DUMP_PROFILE="$D_DEEP" \
    timeout 15 bash "$TARGET" --profile build --project-root "$PROJ_TEST" -- /usr/bin/true 2>&1)"; RC_DEEP=$?
  OUT_LOOP="$(PATH="$TMPROOT/fakebrew_loop/bin:$N13_SYS_PATH" SAFE_RUN_DUMP_PROFILE="$D_LOOP" \
    timeout 10 bash "$TARGET" --profile build --project-root "$PROJ_TEST" -- /usr/bin/true 2>&1)"; RC_LOOP=$?
  if [ "$VERBOSE" = "1" ]; then echo "$OUT_SYM"; echo "$OUT_DEEP"; echo "$OUT_LOOP"; fi

  if [ "$RC_SYM" -eq 0 ] && [ -n "$FAKE_CACHE_REAL" ] \
      && grep -F '(allow file-write*' "$D_SYM" 2>/dev/null | grep -qF "(subpath \"${FAKE_CACHE_REAL}\")"; then
    ok "N13 软链 flutter ⇒ 按真实 SDK 根放行缓存（${FAKE_CACHE_REAL}）"
  else
    bad "N13 软链 flutter 放行真实 SDK 缓存" "rc=${RC_SYM} 期望=${FAKE_CACHE_REAL} dump=$( [ -f "$D_SYM" ] && echo 有 || echo 无)"
  fi
  if printf '%s' "$OUT_SYM" | grep -q '未放行 Flutter SDK 缓存'; then
    bad "N13 解析成功时不得报「未放行」" "stderr=${OUT_SYM}"
  else
    ok "N13 解析成功时无「未放行」告警"
  fi
  if printf '%s' "$OUT_DEEP" | grep -q '软链解析失败'; then
    ok "N13 超过 10 跳 ⇒ stderr 说明「软链解析失败」"
  else
    bad "N13 超长软链必须 stderr 可观测" "输出=${OUT_DEEP}"
  fi
  # 负断言前先证 dump 真的产出（否则文件缺失时 grep 恒假 ⇒ 假绿）
  expect_file "N13 超长软链 dump 产出" "$D_DEEP"
  if grep -F '(allow file-write*' "$D_DEEP" 2>/dev/null | grep -qF '/bin/cache'; then
    bad "N13 超长软链不得放行 /bin/cache" "dump 中含 /bin/cache"
  else
    ok "N13 超长软链不放行 /bin/cache（fail-closed）"
  fi
  expect_file "N13 成环 dump 产出" "$D_LOOP"
  if grep -F '(allow file-write*' "$D_LOOP" 2>/dev/null | grep -qF '/bin/cache'; then
    bad "N13 软链成环不得放行 /bin/cache" "dump 中含 /bin/cache"
  else
    ok "N13 软链成环不放行 /bin/cache（fail-closed）"
  fi
  if [ "$RC_LOOP" -eq 124 ]; then
    bad "N13 软链成环不挂死" "10 s 超时（rc=124）"
  else
    ok "N13 软链成环不挂死（rc=${RC_LOOP}）"
  fi
  echo ""
fi

# ---------- N14 缓存目录软链：字面路径 + 真实路径双份放行 ----------
# 现场（实测）：本机 `~/.gradle` → `/Volumes/<盘>/dev/.gradle`，build profile 只放行了字面路径
#   ⇒ 写 `~/.gradle/wrapper/dists/<x>.zip.lck` 与写其**真实路径**同时 EPERM，
#     Gradle wrapper 在下载/解包阶段被沙箱挡死（两个 Flutter 工程都复现）。
# ⚠️ 假 HOME / 假软链目标都**故意放在 ${TMPROOT} 之外**：写面白名单里有整个 ${TMPDIR}
#   和 /private/tmp，放进去会被兜底放行 ⇒ 负控制恒假绿。
if run_case "N14-缓存软链"; then
  N14_HOME="$HOME/.dbg-sr-home.$$"
  N14_PROJ="$N14_HOME/projects/proj"      # 假 HOME 下的项目根（假 HOME 也进 ALLOW_ROOTS）
  N14_CACHE="$HOME/.dbg-sr-symcache.$$"   # 软链目标：真 HOME 下，**不在**任何写面白名单内
  mkdir -p "$N14_PROJ" "$N14_CACHE/gradle"
  ln -sfn "$N14_CACHE/gradle" "$N14_HOME/.gradle"
  N14_REAL="$(cd "$N14_CACHE/gradle" 2>/dev/null && pwd -P || true)"

  D14="$TMPROOT/n14_build.sbpl"
  OUT="$(HOME="$N14_HOME" SAFE_RUN_DUMP_PROFILE="$D14" \
    timeout 15 bash "$TARGET" --profile build --project-root "$N14_PROJ" -- /usr/bin/true 2>&1)"; RC=$?
  [ "$VERBOSE" = "1" ] && echo "$OUT"
  expect_rc "N14 build profile 正常执行" 0 "$RC"
  expect_file "N14 build profile dump 产出" "$D14"
  if grep -F '(allow file-write*' "$D14" 2>/dev/null | grep -qF "(subpath \"${N14_HOME}/.gradle\")"; then
    ok "N14 build profile 放行缓存**字面路径**（软链本身）"
  else
    bad "N14 放行缓存字面路径" "dump 中未见 subpath \"${N14_HOME}/.gradle\""
  fi
  if [ -n "$N14_REAL" ] \
      && grep -F '(allow file-write*' "$D14" 2>/dev/null | grep -qF "(subpath \"${N14_REAL}\")"; then
    ok "N14 build profile 放行缓存**真实路径**（${N14_REAL}）"
  else
    bad "N14 放行缓存真实路径" "期望 subpath \"${N14_REAL}\"（dump=$( [ -f "$D14" ] && echo 有 || echo 无)）"
  fi
  # 行为级：经软链写（Gradle 的 `<dist>.zip.lck` 就是这种写法）
  OUT_W="$(HOME="$N14_HOME" timeout 15 bash "$TARGET" --profile build --project-root "$N14_PROJ" -- \
    /bin/bash -c ': > "$HOME/.gradle/.sr_link" && echo WROTE' 2>&1)"; RC_W=$?
  [ "$VERBOSE" = "1" ] && echo "$OUT_W"
  expect_rc "N14 build profile 经软链写缓存成功" 0 "$RC_W"
  expect_file "N14 软链写入落到真实路径" "$N14_REAL/.sr_link"
  # 负控制：默认（ui）profile 不得放行同一路径
  OUT_UI="$(HOME="$N14_HOME" timeout 15 bash "$TARGET" --project-root "$N14_PROJ" -- \
    /bin/bash -c ': > "$HOME/.gradle/.sr_ui" && echo WROTE' 2>&1)"; RC_UI=$?
  [ "$VERBOSE" = "1" ] && echo "$OUT_UI"
  if [ "$RC_UI" -eq 0 ]; then
    bad "N14 默认 profile 不得放行缓存软链" "rc=0（不该写得进去）"
  elif ! printf '%s' "$OUT_UI" | grep -q 'Operation not permitted'; then
    # 拒因必须钉死成沙箱 EPERM：rc=2（用法错）/117（沙箱不可用）会让这条负控制"假通过"
    bad "N14 默认 profile 拒绝原因须为沙箱 EPERM" "rc=${RC_UI} 输出=${OUT_UI}"
  else
    ok "N14 默认 profile 不放行缓存软链（EPERM，rc=${RC_UI}）"
  fi
  expect_no_file "N14 默认 profile 未产生写入副作用" "$N14_REAL/.sr_ui"
  rm -rf "$N14_HOME" "$N14_CACHE"; N14_HOME=""; N14_CACHE=""; N17_DIRS=""
  echo ""
fi

# ---------- N15 敏感面顺序：所有写面 allow 必须在 deny 之前，且凭证 deny 为最后一行 ----------
# 动机（第 2 轮 review）：`emit_write_path` 会放行软链的**真实路径**，任一条 allow 落在 deny 之后
#   就会把凭证面盖掉（Seatbelt = last-match-wins）。这条约束只靠注释守不住 ⇒ 用形态断言钉死。
if run_case "N15-敏感面顺序"; then
  mkdir -p "$PROJ_TEST"
  for _p in ui build ios macos; do
    D15="$TMPROOT/n15_${_p}.sbpl"
    OUT="$(SAFE_RUN_DUMP_PROFILE="$D15" \
      timeout 15 bash "$TARGET" --profile "$_p" --project-root "$PROJ_TEST" -- /usr/bin/true 2>&1)"; RC=$?
    [ "$VERBOSE" = "1" ] && echo "$OUT"
    expect_rc "N15 ${_p} profile 正常执行" 0 "$RC"
    if [ ! -f "$D15" ]; then
      bad "N15 ${_p} dump 产出" "缺 $D15"
      continue
    fi
    # 除 `.debug.env` 那条（唯一合法地夹在 deny 段里）之外，**所有** `(allow file-` 行号
    #   都必须 < 首条 deny 行号 ⇒ 将来把任何 allow（read/write-data 等）插到 deny 后面都会被抓到
    _la="$(grep -n '(allow file-' "$D15" | grep -vF 'debug\.env' | tail -1 | cut -d: -f1)"
    _fd="$(grep -n '(deny file-' "$D15" | head -1 | cut -d: -f1)"
    if [ -n "$_la" ] && [ -n "$_fd" ] && [ "$_la" -lt "$_fd" ]; then
      ok "N15 ${_p} profile file-* allow 全部早于首条 deny（${_la} < ${_fd}）"
    else
      bad "N15 ${_p} file-* allow 须全部早于 deny" "allow 末行=${_la:-无} 首条deny=${_fd:-无}"
    fi
    # 最后一行必须是一条 deny（凭证面在最末；若凭证目录本身是软链，其真实路径 deny 会更靠后）
    #   ⇒ 任何在末尾追加 allow 的改动都会被抓到
    _last="$(tail -1 "$D15" 2>/dev/null)"
    case "$_last" in
      '(deny file-'*)
        ok "N15 ${_p} profile 末行是 deny" ;;
      *)
        bad "N15 ${_p} profile 末行须为 deny" "末行=${_last}" ;;
    esac
    # 凭证 deny 的字面路径行必须在（不要求是末行，防「真实路径 deny 把它挤到最后」被误判）
    if grep -F '(deny file-read* file-write*' "$D15" 2>/dev/null | grep -qF '.ssh'; then
      ok "N15 ${_p} profile 含凭证 deny（~/.ssh）"
    else
      bad "N15 ${_p} profile 缺凭证 deny" "dump 中未见 ~/.ssh 的 deny"
    fi
  done
  echo ""
fi

# ---------- N16 敏感面 deny 跟随软链：敏感目录本体是软链时，其真实路径也必须被拒 ----------
# 实测 POC（修复前）：假 HOME 的 `~/.ssh` → 可写白名单内的目录，直接写真实路径**成功**
#   （deny 只写了字面路径）⇒ 只要 `--project-root` 指到那个大盘就能绕过凭证保护。
# 演法：真实目标放在 ${TMPDIR}（base 写面**恒**放行），这样「写成功」不依赖项目根，
#   拒绝只可能来自新增的真实路径 deny ⇒ 负控制无假绿；旁边放一个非软链目录做正向对照。
if run_case "N16-敏感面软链"; then
  N16_HOME="$HOME/.dbg-sr-home16.$$"
  N16_REAL="$TMPROOT/n16_real_ssh"
  N16_PLAIN="$TMPROOT/n16_plain"
  N16_PROJ="$N16_HOME/projects/p"
  mkdir -p "$N16_HOME" "$N16_REAL" "$N16_PLAIN" "$N16_PROJ"
  ln -sfn "$N16_REAL" "$N16_HOME/.ssh"
  N16_REAL_REAL="$(cd "$N16_REAL" 2>/dev/null && pwd -P || true)"

  D16="$TMPROOT/n16.sbpl"
  OUT="$(HOME="$N16_HOME" SAFE_RUN_DUMP_PROFILE="$D16" \
    timeout 15 bash "$TARGET" --profile ui --project-root "$N16_PROJ" -- /usr/bin/true 2>&1)"; RC=$?
  [ "$VERBOSE" = "1" ] && echo "$OUT"
  expect_rc "N16 沙箱正常执行" 0 "$RC"
  expect_file "N16 dump 产出" "$D16"
  if [ -n "$N16_REAL_REAL" ] \
      && grep -F '(deny file-read* file-write*' "$D16" 2>/dev/null | grep -qF "(subpath \"${N16_REAL_REAL}\")"; then
    ok "N16 dump 含软链目标的真实路径 deny（${N16_REAL_REAL}）"
  else
    bad "N16 dump 须含真实路径 deny" "期望 subpath "${N16_REAL_REAL}""
  fi
  OUT16="$(HOME="$N16_HOME" timeout 15 bash "$TARGET" --profile ui --project-root "$N16_PROJ" -- /bin/bash -c '
    for f in "'"$N16_REAL"'/evil_real" "'"$N16_HOME"'/.ssh/evil_link" "'"$N16_PLAIN"'/control"; do
      if ( : > "$f" ) 2>/dev/null; then echo "WROTE $f"; rm -f "$f"; else echo "DENIED $f"; fi
    done' 2>&1)"; RC16=$?
  [ "$VERBOSE" = "1" ] && echo "$OUT16"
  expect_rc "N16 执行完成" 0 "$RC16"
  if printf '%s' "$OUT16" | grep -qF "DENIED ${N16_REAL}/evil_real"; then
    ok "N16 按**真实路径**写敏感目录被拒（POC 已闭合）"
  else
    bad "N16 真实路径写敏感目录必须被拒" "输出=${OUT16}"
  fi
  if printf '%s' "$OUT16" | grep -qF "DENIED ${N16_HOME}/.ssh/evil_link"; then
    ok "N16 经软链路径写敏感目录被拒"
  else
    bad "N16 软链路径写必须被拒" "输出=${OUT16}"
  fi
  # 正向对照：同一 ${TMPDIR} 下的普通目录可写 ⇒ 上面的拒绝确实来自 deny，不是写面缺失
  if printf '%s' "$OUT16" | grep -qF "WROTE ${N16_PLAIN}/control"; then
    ok "N16 正向对照：非软链目录在 ${TMPDIR} 内可写"
  else
    bad "N16 正向对照失败（${TMPDIR} 写面应放行）" "输出=${OUT16}"
  fi
  rm -rf "$N16_HOME" "$N16_REAL" "$N16_PLAIN"; N16_HOME=""
  echo ""
fi

# ---------- N17 项目内 build/ 软链：跟随真实路径，但必须仍在 ALLOW_ROOTS 内 ----------
# 背景：重目录搬到大盘时 `<proj>/build` 常是软链；只放行字面路径 ⇒ 写真实目标 EPERM（实测）。
# 闸门：ROOT 内软链是**项目内可写内容**，无条件跟随会把写面扩到 $HOME 任意位置 / `/`。
# 演法：允许的目标放 `~/projects/<x>`（在 ALLOW_ROOTS 内、但**不是**本次 ROOT ⇒ 无写面兜底）；
#   禁止的目标放 `~/.dbg-*`（不在任何允许根内）⇒ 期望「只放字面 + stderr 告警」。
if run_case "N17-项目build软链"; then
  N17_ROOT="$HOME/projects/.dbg-sr-root17.$$"
  N17_OK="$HOME/projects/.dbg-sr-out17ok.$$"
  N17_BAD="$HOME/.dbg-sr-out17bad.$$"
  N17_DIRS="$N17_ROOT $N17_OK $N17_BAD"
  mkdir -p "$N17_ROOT/docs" "$N17_OK" "$N17_BAD"
  ln -sfn "$N17_OK"  "$N17_ROOT/build"
  ln -sfn "$N17_BAD" "$N17_ROOT/docs/test"
  # 目标本身必须是真实路径（`pwd -P` 归一），否则断言与实现口径不一致
  N17_OK_REAL="$(cd "$N17_OK" 2>/dev/null && pwd -P || true)"
  N17_BAD_REAL="$(cd "$N17_BAD" 2>/dev/null && pwd -P || true)"

  D17="$TMPROOT/n17.sbpl"
  OUT="$(SAFE_RUN_DUMP_PROFILE="$D17" timeout 15 bash "$TARGET" --profile ui --project-root "$N17_ROOT" -- /usr/bin/true 2>&1)"; RC=$?
  [ "$VERBOSE" = "1" ] && echo "$OUT"
  expect_rc "N17 沙箱正常执行" 0 "$RC"
  expect_file "N17 dump 产出" "$D17"
  if [ -n "$N17_OK_REAL" ] \
      && grep -F '(allow file-write*' "$D17" 2>/dev/null | grep -qF "(subpath \"${N17_OK_REAL}\")"; then
    ok "N17 白名单内的 build 软链目标被放行（${N17_OK_REAL}）"
  else
    bad "N17 白名单内 build 软链应放行" "期望 subpath \"${N17_OK_REAL}\""
  fi
  if [ -n "$N17_BAD_REAL" ] \
      && grep -F '(allow file-write*' "$D17" 2>/dev/null | grep -qF "(subpath \"${N17_BAD_REAL}\")"; then
    bad "N17 白名单外的软链目标不得放行" "dump 含 ${N17_BAD_REAL}"
  else
    ok "N17 白名单外的软链目标不放行（闸门生效）"
  fi
  if printf '%s' "$OUT" | grep -F "$N17_ROOT/docs/test" | grep -q '下辖位置'; then
    ok "N17 白名单外软链 ⇒ stderr 可观测（说明为什么仍 EPERM）"
  else
    bad "N17 白名单外软链须 stderr 告警" "输出=${OUT}"
  fi
  OUT17="$(timeout 15 bash "$TARGET" --profile ui --project-root "$N17_ROOT" -- /bin/bash -c '
    for f in "'"$N17_ROOT"'/build/ok.txt" "'"$N17_ROOT"'/docs/test/bad.txt" "'"$N17_ROOT"'/plain.txt"; do
      if ( : > "$f" ) 2>/dev/null; then echo "WROTE $f"; rm -f "$f"; else echo "DENIED $f"; fi
    done' 2>&1)"; RC17=$?
  [ "$VERBOSE" = "1" ] && echo "$OUT17"
  expect_rc "N17 执行完成" 0 "$RC17"
  if printf '%s' "$OUT17" | grep -qF "WROTE ${N17_ROOT}/build/ok.txt"; then
    ok "N17 经白名单内 build 软链写入成功（重目录搬盘的场景可用）"
  else
    bad "N17 经白名单内 build 软链应写入成功" "输出=${OUT17}"
  fi
  if printf '%s' "$OUT17" | grep -qF "DENIED ${N17_ROOT}/docs/test/bad.txt"; then
    ok "N17 经白名单外软链写入仍被拒（闸门不放宽）"
  else
    bad "N17 白名单外软链写入必须被拒" "输出=${OUT17}"
  fi
  # 负控制：ui profile 的写面只有 build/ 与 docs/test（项目根**本体**不可写）
  #   ⇒ 铁律仍在，没有被「跟随软链」顺手放宽成整个项目根
  if printf '%s' "$OUT17" | grep -qF "DENIED ${N17_ROOT}/plain.txt"; then
    ok "N17 ui profile 仍只放行 build/、docs/test（项目根本体不可写）"
  else
    bad "N17 ui profile 写面被放宽到项目根本体" "输出=${OUT17}"
  fi
  # 病态目标（第 4 轮 review 的 High）：软链指向**白名单本体**或**项目根本体**时必须拒绝
  #   · `/Volumes` 本体 ⇒ 等于放开全部挂载卷；`~/projects` 本体 ⇒ 等于放开整个项目区
  #   · `build -> ..`（= ROOT）⇒ ui profile 会拿到整个项目根写面，破坏 ui 收窄意图
  for _target in /Volumes "$N17_ROOT"; do
    ln -sfn "$_target" "$N17_ROOT/docs/test"
    D17P="$TMPROOT/n17_patho.sbpl"
    OUTP="$(SAFE_RUN_DUMP_PROFILE="$D17P" timeout 15 bash "$TARGET" --profile ui --project-root "$N17_ROOT" -- /usr/bin/true 2>&1)"
    [ "$VERBOSE" = "1" ] && echo "$OUTP"
    if [ -f "$D17P" ] && grep -F '(allow file-write*' "$D17P" 2>/dev/null | grep -qF "(subpath \"${_target}\")"; then
      bad "N17 软链指向本体 '${_target}' 不得放行" "dump 含 subpath \"${_target}\""
    else
      ok "N17 软链指向本体 '${_target}' ⇒ 不放行（闸门拒本体）"
    fi
    if printf '%s' "$OUTP" | grep -q '下辖位置'; then
      ok "N17 本体软链 ⇒ stderr 说明原因（${_target}）"
    else
      bad "N17 本体软链须 stderr 告警（${_target}）" "输出=${OUTP}"
    fi
  done
  for _d in $N17_DIRS; do rm -rf "$_d"; done; N17_DIRS=""
  echo ""
fi

fi

echo "================================"
if [ "$PASS" -eq 0 ] && [ "$FAIL" -eq 0 ]; then
  echo "❌ 未执行任何用例（filter='${FILTER}' 未匹配任何分组）"
  exit 2
fi
if [ "$FAIL" -eq 0 ]; then
  echo "✅ 全部通过（${PASS} 项）"
  exit 0
fi
echo "❌ 失败 ${FAIL} 项（通过 ${PASS} 项）"
for f in "${FAILED_CASES[@]}"; do echo "   - ${f}"; done
exit 1
