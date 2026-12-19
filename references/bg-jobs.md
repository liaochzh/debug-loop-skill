# 长任务后台模式 bg.sh 细则（debug-loop 正文迁入）

## 长任务后台模式（bg.sh）

`flutter build`（Android 常 >120s / iOS 常 >300s）、`adb install`、Maestro 冷启动（60~180s）会超过 shell 工具 **120s 前台默认超时**被强杀。**前台超时不是「变慢」，是事故**：命令被 harness 转成后台 shell 后，该进程在**本会话内**没有任何回收手段，本会话会永久停在 `running`，只能由父会话经服务端 API（`DELETE /api/shell/<id>?location[directory]=<cwd>`，见 troubleshooting Z）或用户手动终止。

凡预估 >60s、或耗时不稳（安装 / 首次启动 / 驱动握手）的命令，一律 `bg.sh`，**禁止前台直调**：`build.sh`、`install.sh`、`run.sh`（内含安装）、`maestro/*`、`appium/*`、`driver.py`、`integration_test`。

```bash
bash <S>/scripts/bg.sh start android/build.sh --debug   # 立即返回 job_id（<1s）
bash <S>/scripts/bg.sh wait <job_id> --timeout 100      # 短轮询，尾附 60 行日志
bash <S>/scripts/bg.sh status <job_id>                   # RUNNING / DONE / FAILED / LOST
bash <S>/scripts/bg.sh logs <job_id> -n 50               # 观察进度
bash <S>/scripts/bg.sh list                              # 最近 10 个 job
bash <S>/scripts/bg.sh kill <job_id>                     # 终止仍在跑的 job（TERM→KILL）
```

**退出码契约**：`0`=成功 / `1`=任务失败 / `2`=用法错误(参数非法/job 不存在) / `3`=被强杀(LOST) / `10`=仍在执行。
`kill`：`0`=已终止或已结束 / `1`=终止失败（进程仍存活）/ `2`=用法错误或 job 不存在。

### ⚠️ 轮询规范（两条，务必遵守）

1. **`wait` 必须短轮询**：`--timeout ≤ 100`，返回 10 就再 `wait`，循环到 0/1/3。`wait` 自身受 shell 120s 前台超时约束（`--timeout 600` 会在 120s 被外层强杀，job 本身不受影响），单次长 wait 只会拿到误导性返回。
2. **日志长时间无新增 ≠ 卡死**：`flutter build` 可能只有一行 `Running Gradle task …` 持续 8 分钟以上（实测 Android debug 473s，CPU 极低、无文件写入属 Gradle 依赖解析的正常表现）。判定卡死的唯一依据是 `status` 返回 `LOST` 或进程消失，不要因日志静止提前终止或降级。

可包装任意脚本（`android/build.sh`、`maestro/flow.sh <flow.yaml>`、`macos/smart_tap.sh "<kw>"` 等），job 元数据落 `build/debug/jobs/`。
⚠️ `ios/build.sh` **除外**：iOS 构建须在宿主机跑（沙箱内 SwiftPM 嵌套 `sandbox-exec` 被拒），见「权限纪律」。

### 收尾自检（强制，回报前）

1. `bg.sh list`：只允许出现 `DONE` / `FAILED` / `LOST`；仍有 `RUNNING` ⇒ 先 `bg.sh wait <job_id> --timeout 100` 短轮询到终态。
2. 确认无用途的 `RUNNING`（例：已改用 `am start` 冷启、原 `run.sh` 仍在跑）⇒ `bg.sh kill <job_id>`，**不得留着结束会话**。
3. 若某条前台命令已被 harness 转成后台 shell（工具返回 shell id 而非输出）⇒ 该进程无法在会话内回收：立即停止等待，
   在回报里写明「遗留后台 shell（id + cwd + 命令）交由父会话或用户终止」，并继续完成其余可完成步骤。
   **不要**据此反复 follow-up 等待——那只会让本会话一直显示 running。
