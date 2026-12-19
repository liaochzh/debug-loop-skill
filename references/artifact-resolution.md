# 产物解析（debug-loop 正文迁入）

## 产物解析（多 flavor/ABI/mode 通用）

- `build.sh` 参数透传给 `flutter build`（如 `build.sh --flavor dev --split-per-abi`）；**未显式指定 `--release`/`--profile` 时一律补 `--debug`**（`flutter build apk` 的内置缺省是 release，不补会静默变 release 构建）；无参时用默认 `--debug`，若 `.debug.env` 配了 `ANDROID_FLAVOR`/`IOS_SCHEME` 则自动加 `--flavor`。
- 构建成功后解析实际产物（兼容 `app-<flavor>-<mode>.apk` / `app-<abi>-<flavor>-<mode>.apk` / `<Scheme>.app`），写入 `build/debug/.last_<platform>_*` 锁文件。
- `install.sh`/`run.sh` 按「显式覆盖（`ANDROID_APK_PATH`/`IOS_APP_PATH`/`MACOS_APP_BUNDLE`/`WINDOWS_EXE_PATH`）> 锁文件 > 输出目录最新发现」三级解析；多候选时按设备 ABI 优先（Android）+ mtime 取最新并警告；`flutter clean` 后锁失效自动回退目录发现。
- 运行时 ID 以产物为准：Android 从 APK 提取 package（覆盖 `applicationIdSuffix`），iOS 从 `.app/Info.plist` 读 BundleID；提取失败回退 `.debug.env` 并告警。

> 内测埋点包（`INTERNAL_METRICS` 注入 → 构建 → `strings` 判据 → 还原）的状态机、`--mode` 约束、pending 与 runbook 见
> `references/ios-metrics.md`（须宿主机执行，沙箱内 rc=3）。
