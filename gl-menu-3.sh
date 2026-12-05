#!/bin/sh
# ============================================================================
# gl-menu-3.sh —— 精简交互菜单：只保留 Argon / iStore 三项
#   1. 安装 Argon + iStore
#   2. 只安装 iStore
#   3. 只安装 Argon
#   Q. 退出
#   运行：sh gl-menu-3.sh
# ============================================================================
set -u

SRC_URL="https://raw.githubusercontent.com/tqbing123/gl-router-src-latest/main/sources.sh"
WORK="/tmp/glmenu3"

mkdir -p "$WORK"

say() { printf '%s\n' "$*"; }

fetch() {  # fetch <url> <outfile>
    if command -v curl >/dev/null 2>&1; then
        curl -fsSL -m 30 "$1" -o "$2"
    else
        wget -q -O "$2" "$1"
    fi
}

head_ok() {  # head_ok <url>
    if command -v curl >/dev/null 2>&1; then
        curl -fsSL -m 10 -o /dev/null -r 0-1023 "$1" 2>/dev/null
    else
        wget -q -O /dev/null --header="Range: bytes=0-1023" "$1" 2>/dev/null
    fi
}

# GitHub release 文件会 302 到 objects.githubusercontent.com，部分网络直连超时。
# 先短超时直连，失败再走代理镜像，保证 Argon 等 release 产物能落地。
GH_MIRRORS="https://gh-proxy.com/ https://ghfast.top/ https://ghproxy.net/"
fetch_ghrel() {  # fetch_ghrel <path-on-github> <outfile>
    _path="$1"; _out="$2"
    if command -v curl >/dev/null 2>&1; then
        curl -fsSL -m 10 "https://github.com$_path" -o "$_out" 2>/dev/null && return 0
        for m in $GH_MIRRORS; do
            curl -fsSL -m 60 "${m}https://github.com$_path" -o "$_out" 2>/dev/null && return 0
        done
    else
        wget -q -T 10 -O "$_out" "https://github.com$_path" 2>/dev/null && return 0
        for m in $GH_MIRRORS; do
            wget -q -T 60 -O "$_out" "${m}https://github.com$_path" 2>/dev/null && return 0
        done
    fi
    return 1
}

# 失败时回退 world，避免 apk 把不存在的包名留下
try_add() {
    _ws="/tmp/world-add.$$"
    cp -f /etc/apk/world "$_ws" 2>/dev/null
    if apk add "$@"; then
        rm -f "$_ws"
        return 0
    fi
    if [ -f "$_ws" ]; then
        cp -f "$_ws" /etc/apk/world
        say "  world 已回退（失败项未保留）"
    fi
    rm -f "$_ws"
    return 1
}

note_missing() { say "  $1 安装失败（可能该包在当前源不存在），已跳过"; }

refresh_luci() {
    rm -rf /tmp/luci-indexcache* /tmp/luci-modulecache 2>/dev/null
    [ -x /etc/init.d/rpcd ] && /etc/init.d/rpcd restart >/dev/null 2>&1
}

# ---------- 动态源解析 ----------
load_sources() {
    fetch "$SRC_URL" "$WORK/sources.sh" || { say "拉取 sources.sh 失败"; exit 1; }
    sh "$WORK/sources.sh" > "$WORK/src.kv" || { say "sources.sh 执行失败"; exit 1; }
    S_ARCH=$(sed -n 's/^ARCH=//p' "$WORK/src.kv")
    S_VERSION=$(sed -n 's/^FW_VERSION=//p' "$WORK/src.kv")
    S_PKG=$(sed -n 's/^PKG=//p' "$WORK/src.kv")
    S_GLCH=$(sed -n 's/^GL_CHANNEL=//p' "$WORK/src.kv")
    S_GLVER=$(sed -n 's/^GL_VERSION=//p' "$WORK/src.kv")
    S_TARGET=$(sed -n 's/^TARGET=//p' "$WORK/src.kv")
    [ -n "$S_ARCH" ] || S_ARCH="aarch64_cortex-a53"
    CH="${S_GLCH:-}"
    [ -n "$CH" ] || CH=$(echo "$S_VERSION" | sed -n 's/^\([0-9]*\.[0-9]*\).*/\1/p')
    [ -n "$CH" ] || CH="25.12"
    GLVER="${S_GLVER:-$S_VERSION}"
    GL_MAJOR="${CH%%.*}"
    GL_ROOT="https://fw.gl-inet.cn/releases/v${GL_MAJOR}.x/v${GLVER}/${S_ARCH}"
}

FEEDS=""
build_feeds() {
    for sub in base packages luci routing telephony video; do
        idx="$GL_ROOT/$sub/packages.adb"
        if head_ok "$idx"; then
            FEEDS="$FEEDS --repository=$idx"
            say "  源命中: $idx"
        fi
    done
    if [ -n "${S_TARGET:-}" ]; then
        tgt="https://fw.gl-inet.cn/releases/v${GL_MAJOR}.x/v${GLVER}/${S_TARGET}/packages/packages.adb"
        if head_ok "$tgt"; then
            FEEDS="$FEEDS --repository=$tgt"
            say "  源命中: $tgt"
        fi
    fi
    [ -n "$FEEDS" ] || say "  警告：GL 源一个都没探到（$GL_ROOT）"
}

ISTORE_REPO="https://istore.istoreos.com/repo-apk"
ISTORE_KEY_SHA="17d39c124a39a0f0bf54601073ddb3d42bad45b40be9ad28c17e805bee04db08"
ISTORE_FEEDS=""
istore_feeds() {
    ISTORE_FEEDS=""
    for sub in "all/store" "all/compat"; do
        idx="$ISTORE_REPO/$sub/packages.adb"
        if head_ok "$idx"; then
            ISTORE_FEEDS="$ISTORE_FEEDS --repository=$idx"
        fi
    done
    [ -n "$ISTORE_FEEDS" ] || say "  警告：iStore 索引一个都没探到"
}

# ---------- Argon ----------
argon_tag() {
    if command -v curl >/dev/null 2>&1; then
        curl -fsSL -m 20 -o /dev/null -w '%{url_effective}' https://github.com/jerrykuku/luci-theme-argon/releases/latest 2>/dev/null | sed 's|.*/tag/||'
    else
        wget -q -O /dev/null -S https://github.com/jerrykuku/luci-theme-argon/releases/latest 2>&1 | sed -n 's|.*[Ll]ocation: .*/tag/||p' | tr -d '\r'
    fi
}

argon_assets() {  # argon_assets <tag>
    fetch "https://github.com/jerrykuku/luci-theme-argon/releases/expanded_assets/$1" "$WORK/assets.html" || return 1
    grep -oE '/jerrykuku/luci-theme-argon/releases/download/[^"]+' "$WORK/assets.html" \
        | grep -E '(luci-theme-argon-|luci-app-argon-config-|luci-i18n-argon-config-zh-cn-)[0-9.]*-r[0-9]+\.apk$' \
        | sort -u
}

do_install_argon() {
    say "正在安装 Argon 主题（动态取最新）"
    TAG=$(argon_tag)
    if [ -z "$TAG" ]; then say "  取 Argon 版本失败，跳过"; return 1; fi
    say "  上游最新: $TAG"
    rm -rf "$WORK/argon" && mkdir -p "$WORK/argon"
    argon_assets "$TAG" | while read -r p; do
        case "$p" in
            *.apk) fetch_ghrel "$p" "$WORK/argon/$(basename "$p")" ;;
        esac
    done
    set -- "$WORK"/argon/*.apk
    if [ ! -f "$1" ]; then say "  Argon 产物下载失败，跳过"; return 1; fi
    try_add --allow-untrusted "$@" && say "  Argon 安装完成"
}

# ---------- iStore ----------
do_install_needs() {
    # shellcheck disable=SC2086
    try_add $FEEDS luci-i18n-ttyd-zh-cn || note_missing luci-i18n-ttyd-zh-cn
}

do_install_istore() {
    say "正在安装 iStore 商店（官方 apk 源，公钥 SHA256 校验）"
    fetch "$ISTORE_REPO/istore-apk.pem" "$WORK/istore-apk.pem" || { say "  公钥拉取失败，跳过"; return 1; }
    GOT=$(sha256sum "$WORK/istore-apk.pem" | cut -d' ' -f1)
    if [ "$GOT" != "$ISTORE_KEY_SHA" ]; then
        say "  公钥指纹不符：期望 $ISTORE_KEY_SHA 实际 $GOT —— 已中止"
        return 1
    fi
    mkdir -p /etc/apk/keys && cp -f "$WORK/istore-apk.pem" /etc/apk/keys/istore-apk.pem
    _ok=0
    _try=1
    while [ "$_try" -le 2 ]; do
        # shellcheck disable=SC2086
        if try_add $ISTORE_FEEDS luci-app-store; then
            _ok=1
            break
        fi
        say "  iStore 第 $_try 次安装失败"
        _try=$((_try + 1))
        [ "$_try" -le 2 ] && sleep 2
    done
    if [ "$_ok" != "1" ]; then
        say "  iStore 安装失败：请检查上方 apk 报错与 iStore 源连通性"
        return 1
    fi
    say "  iStore 安装完成"
    do_install_needs
}

do_both() {
    do_install_argon
    do_install_istore || say "  iStore 未安装成功，Argon 已处理"
    if apk info -e luci-app-store >/dev/null 2>&1; then
        say "  [检查] iStore 包已在系统中"
    else
        say "  [检查] iStore 包不存在，需查看上方错误"
        return 1
    fi
}

# ---------- 主流程 ----------
if ! command -v apk >/dev/null 2>&1; then
    say "本机没有 apk：仅适用 OpenWrt 25.x / GL op25 固件"
    exit 1
fi

load_sources
say "本机固件 $S_VERSION / $S_ARCH / 包管理器 $S_PKG"
say "解析到的源："
build_feeds
istore_feeds
say ""

while true; do
    clear 2>/dev/null
    echo "***********************************************************************"
    echo "*      一键安装工具箱(for gl-inet Router)"
    echo "*      OP25固件专用（精简菜单）"
    echo "**********************************************************************"
    echo "*      当前的路由器型号: $(cat /proc/gl-hw-info/model 2>/dev/null || echo unknown)"
    echo
    echo " 1. 安装 Argon + iStore 商店"
    echo " 2. 只安装 iStore 商店"
    echo " 3. 只安装 Argon 主题"
    echo
    echo " Q. 退出"
    echo
    printf '请选择一个选项: '
    read -r choice

    case "$choice" in
        1) do_both ;;
        2) do_install_istore ;;
        3) do_install_argon ;;
        q|Q) echo "退出"; exit 0 ;;
        *) echo "无效选项，请重新选择。" ;;
    esac

    case "$choice" in 1|2|3) refresh_luci ;; esac

    printf '按 Enter 键返回菜单...'
    read -r _
done
