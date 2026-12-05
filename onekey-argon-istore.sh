#!/bin/sh
# ============================================================================
# onekey-argon-istore.sh —— 交互式入口（不再自动安装任何项）
#   只负责下载 gl-inet-op25-dynamic.sh 并原样启动；菜单出现后等待键盘选择。
#   用法（在路由器本机 shell）：
#     sh -c "$(curl -fsSL https://raw.githubusercontent.com/tqbing123/gl-router-src-latest/main/onekey-argon-istore.sh)"
#   或先落盘再执行：
#     curl -fsSL .../onekey-argon-istore.sh -o /tmp/gl-menu.sh && sh /tmp/gl-menu.sh
# ============================================================================
set -u

BASE="https://raw.githubusercontent.com/tqbing123/gl-router-src-latest/main/gl-inet-op25-dynamic.sh"
TMP="/tmp/glop25-menu.sh"

if ! command -v apk >/dev/null 2>&1; then
    echo "本机没有 apk：仅适用 OpenWrt 25.x / GL op25 固件"
    exit 1
fi

curl -fsSL -m 30 "$BASE" -o "$TMP" || { echo "下载 $BASE 失败"; exit 1; }

# 原样启动：stdin 保持终端，菜单会停在“请选择一个选项”等待输入
sh "$TMP"
rc=$?

# 旧版脚本在 app-meta-sftp 缺失时可能把它留在 world，退出后统一清掉
sed -i '/^app-meta-sftp/d' /etc/apk/world 2>/dev/null
rm -f "$TMP"
exit "$rc"
