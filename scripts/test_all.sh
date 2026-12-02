#!/bin/bash
# test_all.sh — 脚本层回归统一入口（离线，不需真机/模拟器）
#
# 用法:
#   bash <S>/scripts/test_all.sh           # 默认：common + bg 静态 + snapshot + safe_run + build_metrics + ios_common + interact + appium_host + flow
#   bash <S>/scripts/test_all.sh --full    # 额外跑 bg.sh 全量（含 kill 用例，较慢）
#   bash <S>/scripts/test_all.sh -v        # 显示各子脚本完整输出
#
# 退出码: 0=全部通过 / 1=有子项失败 / 2=用法错误
#
# 说明:
#   - 默认只跑 bg 的「静态」组（语法检查 + 多字节隐患），已覆盖全部 .sh；
#     bg 的行为用例（含 kill 组）与本次快照/断言改动无关，故默认不跑。
#   - test_safe_run.sh（2026-11-03）：safe_run.sh 沙箱入口的负控制（非 macOS 自动跳过）。
#   - test_build_metrics.sh（2026-11-04）：build_metrics.sh 状态机（stub 构建；非 macOS / 沙箱内跳过）。
#   - 任一子项非零即判失败，但仍跑完其余子项（便于一次看全）。
set -uo pipefail   # 故意不加 -e：单个子项失败要继续跑完其余子项

# 防御纵深：ambient ANDROID_SERIAL 会让 require_device 改选设备 ⇒ 各子套件的 adb 桩对不上。
#   子套件自己也 unset 过一遍，这里再兜一层（新增套件不必各自记得）。
unset ANDROID_SERIAL

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"

FULL=0; VERBOSE=0
while [ $# -gt 0 ]; do
  case "$1" in
    --full) FULL=1; shift ;;
    -v) VERBOSE=1; shift ;;
    -h|--help) awk 'NR<3 {next} /^[^#[:space:]]/ {exit} {sub(/^# ?/, ""); print}' "$0"; exit 0 ;;
    *) echo "❌ 未知参数: $1" >&2; exit 2 ;;
  esac
done

FAILED=()
run_one() {
  local name="$1"; shift
  local out rc
  echo "=== ${name} ==="
  if [ "$VERBOSE" = 1 ]; then
    bash "$@"
    rc=$?
  else
    out=$(bash "$@" 2>&1)
    rc=$?
    printf '%s\n' "$out" | tail -n 6
  fi
  if [ "$rc" -eq 0 ]; then
    echo "✅ ${name} 通过"
  else
    echo "❌ ${name} 失败（rc=${rc}）"
    FAILED+=("$name")
  fi
  echo ""
  return 0
}

run_one "test_common.sh" "$SCRIPT_DIR/test_common.sh"
run_one "test_bg.sh 静态" "$SCRIPT_DIR/test_bg.sh" -f 静态
run_one "test_snapshot.sh" "$SCRIPT_DIR/test_snapshot.sh"
# 2026-11-03：沙箱入口负控制（凭证面/写面/出网面/fail-closed）—— 边界必须可证伪
run_one "test_safe_run.sh" "$SCRIPT_DIR/test_safe_run.sh"
# 2026-11-04：埋点内测包状态机（注入/还原/pending/sha 守卫）——用 stub 构建，不碰真机构建
run_one "test_build_metrics.sh" "$SCRIPT_DIR/test_build_metrics.sh"
# 2026-11-04：ios/_common.sh 纯函数（syslog 行正则转义 / App 可执行名四级回退）——
#   这两个函数被 run.sh 与 logs.sh 依赖，且历史上出现过「调用未定义函数」的悬空引用
run_one "test_ios_common.sh" "$SCRIPT_DIR/test_ios_common.sh"
# 2026-11-12：输入/点击回执/坑表（input.sh / tap_verify.sh / pitfall_append.sh）——
#   adb 桩模拟设备（会真的改写 ui.xml），不碰真机；逐 rc 钉死契约
run_one "test_interact.sh" "$SCRIPT_DIR/test_interact.sh"
# 2026-11-16：宿主 Appium 服务一键管理 + 沙箱内快失败（host_server.sh / ensure_appium_server）——
#   假 /status 服务 + PATH 剥离 appium，不碰真机；钉死幂等复用、不误杀他人服务、rc 契约
run_one "test_appium_host.sh" "$SCRIPT_DIR/test_appium_host.sh"
# 2026-11-17：流程固化/回放 + 取证（flow_save / flow_run / evidence / _flow_index / 两层危险词表）——
#   adb/xcrun 桩 + FLOW_STEP_DIR 步骤桩，不碰真机；钉死分级五维、B 级 rc=6 零动作、续跑、设备注入
run_one "test_flow.sh" "$SCRIPT_DIR/test_flow.sh"

if [ "$FULL" = 1 ]; then
  run_one "test_bg.sh 全量" "$SCRIPT_DIR/test_bg.sh"
fi

echo "================================"
if [ "${#FAILED[@]}" -eq 0 ]; then
  echo "✅ 全部通过"
  exit 0
fi
echo "❌ 失败 ${#FAILED[@]} 项"
for f in "${FAILED[@]}"; do echo "   - ${f}"; done
exit 1
