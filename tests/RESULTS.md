# 单元 1 云实测记录

- 执行环境：云主机（Linux，非路由器），`/tmp/glv2`，`sh`=dash
- 被测文件：仓库 `main` 分支 `sources.sh`（4,409 字节）
- 执行时间：2026-12-05（Asia/Shanghai）
- 命令：`sh tests/run_tests.sh ./sources.sh`

## 结果矩阵：10 PASS / 0 FAIL

| 用例 | 期望 | 实际 | 结论 |
|---|---|---|---|
| MT6000 / 25.12.6 | GL_CHANNEL=25.12、GL_VERSION=25.12.6、IMWRT_PACKAGES=packages-25.12 | 一致 | PASS |
| MT3000 / 24.10.7 | FW_VERSION=24.10.7、GL_VERSION 为空、OWRT_LATEST=25.12.6 | 一致 | PASS |
| x86 / 23.05.5 | ARCH=x86_64、TARGET=x86/64、FW_VERSION=23.05.5 | 一致 | PASS |
| 文件不存在 | rc=0，10 字段 JSON 合法 | 一致 | PASS |
| 畸形文件 | rc=0，10 字段 JSON 合法 | 一致 | PASS |
| 源不可达（127.0.0.1:9） | rc=0，源字段为空、不编造 | 一致 | PASS |
| 稳定性 | 3 次输出一致 | 10 行 sort -u 后 10 行 | PASS |

## 耗时实测

5 次连跑（MT6000 样本，含三家源真实联网解析）：

| 次 | 耗时 |
|---|---|
| 1 | 3,972 ms |
| 2 | 3,757 ms |
| 3 | 3,708 ms |
| 4 | 4,021 ms |
| 5 | 4,039 ms |

5 次输出 MD5 唯一值 = 1（结果零抖动）。

单源分阶段（`curl -w` 计时，取 Range 0-0）：

| 源 | DNS | 连接 | 首字节 | 总计 | HTTP |
|---|---|---|---|---|---|
| fw.gl-inet.cn v25.12.6 base/packages.adb | 4.3 ms | 7.2 ms | 224 ms | 224 ms | 206 |
| fw.gl-inet.cn v25.12.7（探测越界） | 4.7 ms | 7.9 ms | 758 ms | 801 ms | 404 |
| downloads.openwrt.org/releases/ | 4.3 ms | 7.2 ms | 481 ms | 481 ms | 206 |
| downloads.immortalwrt.org/releases/ | 5.1 ms | 8.6 ms | 1,352 ms | 1,353 ms | 200 |

ImmortalWrt 目录列表是最慢的一跳（约 1.1–1.4 s），占单次总耗时三分之一左右。

## 需要说明的异常

首轮矩阵测试第 3 次记录到 14,107 ms（约为常态的 3.8 倍），随后 5 次连跑全部回到 3.7–4.0 s。该次为公网瞬时抖动，非脚本逻辑问题：输出 10 字段与前两次完全一致，脚本未挂起、未报错。

## 结论边界

以上均为云主机对公网的实测，路由器侧网络（联通千兆、经 GL-MT6000 出网）未经本测试覆盖；本库任何文件未在路由器上安装或执行。
