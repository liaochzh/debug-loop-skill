# iOS 真机 debug 包：启动与取证唯一通路（速判）

> **何时必读**：iOS 真机单，且任一成立 ——
> ① 需要 debug(JIT) 包（如运行中注入 / `[Tag]` 注入日志 / 压测环境变量）；
> ② App 停在「In iOS 14+, debug mode Flutter apps can only be launched from Flutter tooling…」页；
> ③ `source.sh` / Appium page source 只有限制页或空树；
> ④ 直觉想用「`flutter-run.log` / Appium `:4723` / `devicectl` 拷 `Documents/` 文件日志」取证但拿不到。
> 本文件把「为什么这三条通道会同时断」与「唯一能做什么」钉死，避免子代理在沙箱里空转三四个通道。

## 一、先判包类型（30 秒，决定后面所有分支）

只在一条判据：**`kernel_blob.bin` 存在 ⇒ debug(JIT)；不存在 ⇒ AOT（profile/release）**。

```
build/ios/iphoneos/<Scheme>.app/Frameworks/App.framework/flutter_assets/kernel_blob.bin
```

（Flutter 的 debug 与 release 都可能落在 `build/ios/iphoneos/`，AOT 也可能在 `build/ios/Release-iphoneos/`，所以**别看目录名，看这个文件**。）

## 二、debug 包唯一启动方式：宿主 `flutter run`

iOS 14+ 的 debug 包**只能由 Flutter 工具链或 Xcode 启动**（JIT 拉起调试通道）。**沙箱子代理做不到**：

- `xcodebuild`：嵌套 `sandbox-exec` 被系统拒；
- `devicectl install`：沙箱内能力缺失（`sandbox_extension_issue_file` 被拒）；
- `flutter run` 内部两样都要用 ⇒ **只能由主 agent（primary 态）或用户在真实终端执行**。

```
cd <项目根>
flutter run -d <udid> --debug --flavor <flavor> | tee docs/test/<批次>/flutter-run.log
```

> `flutter-run.log` **只有执行方显式 `| tee` 时才会存在**。不要假设它存在，更不要因「文件不存在」判定工具链有问题。

`devicectl process launch` / `ios/run.sh --device` **冷启动 debug 包**必然停在限制页
（console：`Cannot create a FlutterEngine instance in debug mode without Flutter tooling or Xcode.`），
**不是崩溃、不是被测代码 bug**，不要重装、不要改 profile、不要反复 launch。

## 三、看到限制页 = 终止信号（不要继续试通道）

若 App 已停在该限制页（典型：设备上有旧 debug 包、被 `devicectl install` 或 `process launch` 冷启过，进程在跑但无调试器）：
**本会话的「运行中取证」已不可能完成**，立即按下文第七节回报，交执行方起 `flutter run`。
**禁止**为了「再试试」转去：起 Appium 会话、`devicectl copy Documents`、反复 `process launch`、换 profile 重装 —— 这些都不会让限制页消失。

## 四、三条取证通道的真前提（缺一即无效，不是「传输失败」）

| 通道 | 真前提 | 拿不到时的表现 | 处置 |
|---|---|---|---|
| `flutter-run.log` | 执行方用 `flutter run … \| tee <log>` 留了日志 | 文件不存在 | 不要假设存在；请执行方补跑 |
| Appium `:4723` | 主 agent 已**在宿主** `host_server.sh ensure` | 连接被拒 / `/status` 不通 | 子代理**不能**在沙箱起服务（残废服务）；交回主 agent |
| 设备 `Documents/logs/` 文件日志 | App **内显式开启文件日志**并写该目录，且经 `flutter run` 启动 | 目录只有 DB（如 `objectbox/`）、无 `logs/` | 通道可用但内容未产生 ⇒ 不是拷贝失败；需 App 侧开启，或改走 `flutter run` stdout |
| 设备 syslog | 包为 profile/release 且已超时采集 | `print()` 不进 syslog（debug 包尤甚） | debug 包 stdout 只进 flutter 工具日志 |

> 结论：**debug 包要拿到「运行中」证据，几乎只有 `flutter run` 一条路**——stdout 进 flutter 工具日志，可 `tail -F` 镜像到 `build/debug/app_device.log` 供 `logs.sh` 读。

## 五、Appium 想驱动 debug 包的两个附加前提（若执行方已起 `flutter run`）

1. App 必须**已经由 `flutter run` 启动并停在目标页**（Appium 只 attach，不重启）；
2. `.debug.env` 设 `IOS_ATTACH_ONLY="1"` ⇒ caps 带 `autoLaunch=false`（+ `forceAppLaunch=false` / `shouldTerminateApp=false` / `noReset=true`），Appium **只 attach**；否则建会话即重启 App，直接掉回限制页。

## 六、判据读法（注入 / 运行中日志类，通用要点）

- 判据字符串**先在源码 `grep` 确认存在**再用（沿用全局规则，勿凭方法名猜）。
- 关键布尔/枚举字段要看清真值：例如「识别成功」类字段，`apple=true` 才是过，`apple=false` 是**平台识别错**，二者都不是「未注入」。
- **整行缺失 ≠ 必然未注入**，至少有三种可能，回报时要分开列：① 上游请求失败（后端/渲染）② 入口权限缺失（测试账号进不去该页，根本没触发）③ 真的没注入。
- 同一功能不同入口可能对应**不同 label / 事件名**（如「我的订单」vs「首页入口」），grep 前先确认「入口 → label」映射，别拿一个入口的关键词去 grep 另一个。

## 七、回报模板（未验证，但把「为何做不到」钉死）

> 结论：**未验证**。原因已定位，不是没跑，是当前执行边界做不到。

| 通道 | 状态 | 根因 |
|---|---|---|
| `<通道1>` | 不存在 / 连不上 / 有目录无内容 | `<前提缺失，见第四节>` |
| … | … | … |

- App 现状：`<停在限制页 / 已在跑 pid … / 已退出>`（debug 包脱离工具链启动⇒引擎主动拦截，不是崩溃）。
- 唯一通路：请执行方在**真实终端 / primary 态**执行
  `cd <项目根> && flutter run -d <udid> --debug --flavor <flavor> | tee docs/test/<批次>/flutter-run.log`，
  等 `Flutter run key commands` → 操作目标页 → 回灌终端日志（或告知日志已生成，由本会话读取）。
- 需要回灌：`flutter-run.log`（或终端里判据那几行）。

## 八、与其它文档的关系

- 包类型判据、Appium attach 细节、`ios/run.sh --device` 冷启限制 → `references/appium-ios-device.md`；
- 构建必须在宿主、`devicectl install` 沙箱缺失 → `references/permission-discipline.md`；
- 故障表「源里只有 In iOS 14+…」一行 → `references/troubleshooting.md`。
