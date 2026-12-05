# gl-router-src-latest

GL.iNet 路由器工具箱（动态源版）。保留原架构（`main.sh` 机型分发 → 各机型脚本），只把写死的版本号与源地址改成运行时从官方解析。

## 单元进度

| 单元 | 内容 | 状态 |
| --- | --- | --- |
| 1 | `sources.sh` 源解析 | 已完成，只读，已云端实测 |
| 2 | `gl-inet-op25.sh` 接入解析结果 | 未开始 |
| 3 | 代理插件菜单接入 | 未开始 |

## 单元 1：sources.sh

```sh
sh sources.sh            # KEY=VALUE
sh sources.sh --json     # JSON
sh sources.sh --from ./some_openwrt_release   # 用样本文件模拟，便于非路由器环境验证
```

输出字段：

- `MODEL` `FW_VERSION` `ARCH` `TARGET` `PKG`：本机固件、架构、目标平台、包管理器
- `OWRT_LATEST`：OpenWrt 官方 releases 最新稳定版
- `IMWRT_LATEST` / `IMWRT_PACKAGES`：ImmortalWrt 最新稳定版与对应 `packages-XX.YY`
- `GL_CHANNEL` / `GL_VERSION`：GL 官方（fw.gl-inet.cn）可用的最新 patch，按版本号向上探测

只读，不安装、不改系统文件。

### 实测（2026-12-05，云主机）

以 MT6000 固件样本（`DISTRIB_RELEASE=25.12.6`、`aarch64_cortex-a53`、`mediatek/filogic`）运行：

```
OWRT_LATEST=25.12.6
IMWRT_LATEST=25.12.2
IMWRT_PACKAGES=packages-25.12
GL_CHANNEL=25.12
GL_VERSION=25.12.6
```

耗时约 3.8 秒（含 1 次 GL 向上探测）。

### 已知边界

- GL 只发布 `v25.x` 通道，`v24.x` 实测 404，因此 24.10 固件会返回空 `GL_VERSION`，调用方需做回退。
- OpenWrt / ImmortalWrt 依赖 releases 目录页，若页面结构变化需同步调整。
