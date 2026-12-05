# gl-router-src-latest

GL.iNet 路由器工具箱（动态源版）。目标：保留原架构（`main.sh` 机型分发 → 各机型脚本），只把写死的版本号与源地址改成运行时从官方解析。

当前仓库只有单元 1 的 `sources.sh`，原架构脚本尚未迁入（见单元 2）。

## 单元进度

| 单元 | 内容 | 状态 |
| --- | --- | --- |
| 1 | `sources.sh` 源解析 | 已完成（只读，已云端实测） |
| 2 | `main.sh` + `gl-inet-op25.sh` 接入解析结果 | 未开始 |
| 3 | 代理插件菜单接入 | 未开始 |

## 单元 1：sources.sh

```sh
sh sources.sh            # KEY=VALUE
sh sources.sh --json     # JSON
sh sources.sh --from ./some_openwrt_release   # 用样本文件模拟，便于非路由器环境验证
```

输出字段：

- `MODEL` `FW_VERSION` `ARCH` `TARGET` `PKG`：本机固件、架构、目标平台、包管理器（`apk` / `opkg` / `unknown`）
- `OWRT_LATEST`：OpenWrt 官方 releases 目录里的最新稳定版（自动排除 `-rc` 等预发布）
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

耗时 3,834 ms（含三家列表拉取 + GL 向上探测 3 次 Range 请求：.6 命中、.7/.8 未命中）。

### 已知边界

- `fw.gl-inet.cn` 不提供目录索引：`/releases/` 实测 404，只能按“已知通道 + 版本号”向上探测。
- GL 24.x：抽查 3 条候选路径均为 404（`v24.x/v24.10.1/{aarch64_cortex-a53,mediatek/filogic}`、`v25.x/v24.10.1/aarch64_cortex-a53`），因此 24.10 固件会返回空 `GL_VERSION`，调用方必须回退。该结论仅覆盖本次抽样，不代表 GL 历史上从未发布 24.x。
- OpenWrt / ImmortalWrt 依赖 releases 目录页结构，页面改版需同步调整。
