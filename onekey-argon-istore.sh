#!/bin/sh
# ============================================================================
# onekey-argon-istore.sh —— 纯 SSH 一键：Argon 主题 + iStore
#   不依赖本地文件；只调用 gl-inet-op25-dynamic.sh 的菜单 2/3，跑完自动退出。
#   用法（在路由器上）：
#     curl -fsSL https://raw.githubusercontent.com/tqbing123/gl-router-src-latest/main/onekey-argon-istore.sh | sh
# ============================================================================
set -u

BASE="https://raw.githubusercontent.com/tqbing123/gl-router-src-latest/main/gl-inet-op25-dynamic.sh"
TMP="/tmp/glop25-onekey.sh"

if ! command -v apk >/dev/null 2>&1; then
    echo "本机没有 apk：仅适用 OpenWrt 25.x / GL op25 固件"
    exit 1
fi

curl -fsSL -m 30 "$BASE" -o "$TMP" || { echo "下载 $BASE 失败"; exit 1; }

# 菜单 2 = Argon，3 = iStore；空行用于“按 Enter 继续”，q 退出
printf '2\n\n3\n\nq\n' | sh "$TMP"

# 旧版脚本在 app-meta-sftp 缺失时可能把它留在 world，收尾清掉
sed -i '/^app-meta-sftp/d' /etc/apk/world 2>/dev/null
rm -f "$TMP"

ok=0
apk info -e luci-theme-argon >/dev/null 2>&1 || ok=1
apk info -e luci-app-store >/dev/null 2>&1 || ok=1
if [ "$ok" = "0" ]; then
    echo "一键完成：Argon + iStore 均已安装"
    exit 0
fi
echo "未全部安装成功：请检查上方日志"
exit 3
