# gl-router-src-latest

GL.iNet 路由器工具箱（动态源版）。目标：保留原架构（`main.sh` 机型分发 → 各机型脚本），只把写死的版本号与源地址改成运行时从官方解析。

当前仓库含单元 1 的 `sources.sh` 与测试 `tests/`，以及单元 2 的 `gl-inet-op25-dynamic.sh`（原 `gl-inet-op25.sh` 的动态源版本，函数名与菜单结构不变）。

## 单元进度

| 单元 | 内容 | 状态 |
| --- | --- | --- |
| 1 | `sources.sh` 源解析 | 已完成（只读，已云端与真机实测） |
| 2 | `gl-inet-op25-dynamic.sh`（原 op25 脚本接入解析结果） | 已交付；真机 `--check` 通过，完整安装未跑 |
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

### 实测（2026-12-05，云主机 + 真机）

以 MT6000 固件样本（`DISTRIB_RELEASE=25.12.6`、`aarch64_cortex-a53`、`mediatek/filogic`）运行：

```
OWRT_LATEST=25.12.6
IMWRT_LATEST=25.12.2
IMWRT_PACKAGES=packages-25.12
GL_CHANNEL=25.12
GL_VERSION=25.12.6
```

真机（GL-MT6000 / 25.12.6）实跑结果为 `MODEL=mt6000 GL.iNet GL-MT6000`、`PKG=apk`，五个源字段与上表一致。

耗时：常规 3.4–4.1 s（首轮 5 次连跑 3,972 / 3,757 / 3,708 / 4,021 / 4,039 ms，输出零抖动）。单次包含三家列表拉取 + GL 向上探测 3 次 Range 请求（`v25.12.6` → 206 命中，`v25.12.7`、`v25.12.8` → 404 停止）。偶发单次抖动：实测出现过 5,737 ms、6,825 ms、14,107 ms 各一次，这三次输出均与相邻运行逐字段相同，脚本未挂起、未报错，判定为公网波动而非逻辑缺陷。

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
| `wget .../25-luci-app-store.run` 后 `sh` 执行 | iStore 官方 apk 源（`all/store`、`all/compat` 两个索引，带 `packages.adb` 文件名）+ 公钥 `istore-apk.pem` 的 sha256 钉校验（不符即中止），再 `apk add --repository` |
| `is-opkg install luci-i18n-quickstart-zh-cn` | `apk add --repository=<完整 packages.adb 索引 URL>`：GL 侧 `base`/`packages`/`luci`/`routing`/`telephony`/`video` 六个 + 目标板级 `<版本>/<target>/packages`，逐个探测存在性；索引必须带 `packages.adb` 文件名，只给目录时 apk 会自行拼 `/<arch>/APKINDEX.tar.gz` 而 404 |
| `is-opkg install luci-i18n-ttyd-zh-cn` / `app-meta-sftp` | 同上，纯 apk；包不存在时打印提示并跳过，不整段中断 |
| `theme/apk/uihelper/uihelper.apk` 固定产物 | 不变：wkdaily 独有产物，无上游动态源 |

版本与架构不写死，来自 `sources.sh`（每次运行现拉）。`--check` 为只读预检：打印解析出的 GL 版本、命中的源、将要执行的每条 apk 命令，不安装任何东西。

### 真机实测（2026-12-05，GL-MT6000 / OpenWrt 25.12.6 / apk-tools 3.0.5）

首次在路由器上选“3. 安装iStore商店”失败：`wget: exited with error 8`，随后 `updating ... /all/store/aarch64_cortex-a53/APKINDEX.tar.gz: unexpected end of file`，最终 `luci-app-store (no such package)`。根因：

- 该机没有 `/etc/apk/repositories`，配置在 `/etc/apk/repositories.d/distfeeds.list`，每条都是完整索引 URL（`.../base/packages.adb`），不是目录
- 原脚本把 `--repository` 传成目录，apk 3.0.5 会自行拼 `/<arch>/APKINDEX.tar.gz`，iStore 该路径不存在 → 404
- 修复后 GL 侧补上 `video` 与板级 `mediatek/filogic/packages` 两条索引，共 7 条；iStore 两条索引也改成带文件名的 URL

修复后在真机跑 `--check`：7 条 GL 索引全部命中，Argon 解析到 `v3.2.0`，iStore 索引 URL 正确。

包可用性在真机上用 `apk add -s --cache-dir /tmp/glc*`（模拟，不落地）确认：

| 包 | 结果 |
| --- | --- |
| `luci-app-store` | 可解析，0.2.1-r1，连带 16 个依赖；`apk info -e` 事后仍返回未安装 |
| `luci-i18n-ttyd-zh-cn` | 可解析（连带 ttyd 1.7.7-r1） |
| `luci-i18n-quickstart-zh-cn` | 不存在：`apk search "*quickstart*"` 全源无结果 |
| `app-meta-sftp` | 不存在：`apk list "*meta*"` / `"*sftp*"` 无此包（只有 openssh-sftp-*） |

即：选 3 会装 iStore + ttyd 中文包，`app-meta-sftp` 跳过；选 4（首页/网络向导）在 25.12.6 上装不到包（该项是 GL 24.x 时代的包名），脚本会打印“该包在当前源里不存在”并继续。

### 仍未验证

- 未在真机执行完整安装（只做了 `--check` 与 `apk add -s` 模拟），`init_luci.sh` 与 uci 风扇设置的实际效果未跑。
