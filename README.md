# gl-router-src-latest

GL.iNet 路由器工具箱（动态源版）。目标：保留原架构（`main.sh` 机型分发 → 各机型脚本），只把写死的版本号与源地址改成运行时从官方解析。

当前仓库含单元 1 的 `sources.sh` 与测试 `tests/`，以及单元 2 的 `gl-inet-op25-dynamic.sh`（原 `gl-inet-op25.sh` 的动态源版本，函数名与菜单结构不变）。

## 单元进度

| 单元 | 内容 | 状态 |
| --- | --- | --- |
| 1 | `sources.sh` 源解析 | 已完成（只读，已云端实测） |
| 2 | `gl-inet-op25-dynamic.sh`（原 op25 脚本接入解析结果） | 已交付，云端预检通过；路由器未验收 |
| 3 | 代理插件菜单接入 | 未开始 |

`main.sh` 机型分发这一层尚未迁入，仍是原脚本负责；单元 2 只动 op25 分支的取源方式。

## 单元 1：sources.sh

```sh
sh sources.sh            # KEY=VALUE
sh sources.sh --json     # JSON
sh sources.sh --from ./some_openwrt_release   # 用样本文件模拟，便于非路由器环境验证
```

输出字段：

- `MODEL` `FW_VERSION` `ARCH` `TARGET` `PKG`：本机固件、架构、目标平台、包管理器（`apk` / `opkg` / `unknown`，按 PATH 里是否存在对应命令判定；`apk` 与 `opkg` 两个分支均已在云主机用临时 PATH 实测命中）
- `OWRT_LATEST`：OpenWrt 官方 releases 目录里的最新稳定版（只取 `X.Y.Z` 形式的目录，`-rc` / `beta` / `SNAPSHOT` 天然不匹配；已用本地伪造目录页含 `25.12.7-rc1`、`25.12-SNAPSHOT` 实测，取到 `25.12.6`）
- `IMWRT_LATEST` / `IMWRT_PACKAGES`：ImmortalWrt 最新稳定版与对应 `packages-XX.YY`
- `GL_CHANNEL` / `GL_VERSION`：GL 官方（fw.gl-inet.cn）探测到的最高可用 patch

只读：不安装、不改系统文件、不落缓存。

### 实测（2026-12-05，云主机）

以 MT6000 固件样本（`DISTRIB_RELEASE=25.12.6`、`aarch64_cortex-a53`、`mediatek/filogic`）运行：

```
OWRT_LATEST=25.12.6
IMWRT_LATEST=25.12.2
IMWRT_PACKAGES=packages-25.12
GL_CHANNEL=25.12
GL_VERSION=25.12.6
```

耗时：常规 3.4–4.1 s（首轮 5 次连跑 3,972 / 3,757 / 3,708 / 4,021 / 4,039 ms，输出零抖动；后续回跑大多落在 3.4–4.1 s）。单次包含三家列表拉取 + GL 向上探测 3 次 Range 请求（`v25.12.6` → 206 命中，`v25.12.7`、`v25.12.8` → 404 停止）。偶发单次抖动：实测出现过 5,737 ms、6,825 ms、14,107 ms 各一次，这三次输出均与相邻运行逐字段相同，脚本未挂起、未报错，判定为公网波动而非逻辑缺陷。

最慢一跳是 ImmortalWrt 的 releases 目录页（约 1.1–1.4 s）。

### 测试

`tests/run_tests.sh` 是本单元的行为矩阵（只读），用法 `sh tests/run_tests.sh ./sources.sh`，覆盖：MT6000/25.12.6、MT3000/24.10.7（GL 无 24.x → 空值不崩）、通用 x86/23.05.5、`openwrt_release` 缺失、畸形文件、三家源不可达（`127.0.0.1:9`）、连续 3 次一致性。云主机实测 10 项通过、0 失败，记录见 `tests/RESULTS.md`。

### 已知边界

- `fw.gl-inet.cn` 不提供目录索引：`/releases/` 实测 404，只能按“已知通道 + 版本号”向上探测。
- GL 24.x：抽查 3 条候选路径均为 404（`v24.x/v24.10.1/{aarch64_cortex-a53,mediatek/filogic}`、`v25.x/v24.10.1/aarch64_cortex-a53`），因此 24.10 固件会返回空 `GL_VERSION`，调用方必须回退。该结论仅覆盖本次抽样，不代表 GL 历史上从未发布 24.x。
- OpenWrt / ImmortalWrt 依赖 releases 目录页结构，页面改版需同步调整。

## 单元 2：gl-inet-op25-dynamic.sh

沿用原 `gl-inet-op25.sh` 的函数名（`do_install_argon_apk` / `do_install_istore` / `do_install_quickstart` / `do_install_needs` / `do_install_ui_helper_apk` / `do_setup_default_temp` / `run_quick_install`）与菜单文字、选项编号，只把取源这层换掉：

| 原做法 | 动态做法 |
| --- | --- |
| `wget` 固定路径的 `25-argon.run`，解包后 `apk add` 旧版 | 解析 jerrykuku 仓库最新 release，只取主题包、argon-config、zh-cn 汉化三个 apk，`apk add --allow-untrusted` |
| `wget .../25-luci-app-store.run` 后 `sh` 执行 | iStore 官方 apk 源 + 公钥 `istore-apk.pem` 的 sha256 钉校验（不符即中止），再 `apk add --repository` |
| `is-opkg install luci-i18n-quickstart-zh-cn` | `apk add` 走 GL 官方 `v<通道>.x/v<版本>/<arch>` 下 `base`/`packages`/`luci`/`routing`/`telephony` 五个子仓库，逐个探测 `packages.adb`，只用真实存在的 |
| `is-opkg install luci-i18n-ttyd-zh-cn` / `app-meta-sftp` | 同上，纯 apk |
| `theme/apk/uihelper/uihelper.apk` 固定产物 | 不变：wkdaily 独有产物，无上游动态源 |

版本与架构不写死，来自 `sources.sh`（每次运行现拉）。`--check` 为只读预检：打印解析出的 GL 版本、命中的源、将要执行的每条 apk 命令，不安装任何东西。

### 云端预检实测（2026-12-05）

以 MT6000 样本（25.12.6 / aarch64_cortex-a53）驱动，`PATH` 里放假 `apk` 记录参数：

- GL 五个子仓库 `packages.adb` 全部 206，命中 5 条源
- Argon 解析出 `v3.2.0`，过滤后正好 3 个 apk（305,875 / 848 / 4,156 字节，magic `ADBd`）
- iStore 公钥 `istore-apk.pem` 178 字节，sha256 与钉值一致；`all/store`、`all/compat` 索引 206，`aarch64_cortex-a53` 索引 404（该目录是 ipk 旧仓，被自动排除）
- 无 `apk` 命令时直接提示“这是 opkg 老固件，本脚本不适用”并退出

### 未验证的部分（必须说清）

- 三个包名（`luci-i18n-quickstart-zh-cn`、`luci-i18n-ttyd-zh-cn`、`app-meta-sftp`）是否真在 GL 这五个子仓库里，云端无法判定：`packages.adb` 是 apk v3 二进制索引（magic `ADBd`，非 zstd/gzip/xz，`grep`/`strings` 读不出包名）。这项只能由设备上的 `apk add` 当场给出答案。
- 安装流程与 `init_luci.sh`、uci 风扇设置未在真机跑过；单元 2 交付的是脚本本身，不是你路由器上的验收结果。
