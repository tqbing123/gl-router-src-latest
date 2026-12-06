#!/bin/sh
# ============================================================================
# gl-menu.sh —— GL.iNet OP25 统一一键安装工具箱
#   Argon 主题 + iStore 商店 + kucat 主题（含设置界面 + 汉化）
#   全部动态提取当时最新版；ipk-only 包自动转 apk v3
#   运行：curl -fsSL <raw>/gl-menu.sh | sh
# ============================================================================
set -u

BASE="https://raw.githubusercontent.com/tqbing123/gl-router-src-latest/main"
WORK="/tmp/glmenu"

mkdir -p "$WORK"

say() { printf '%s\n' "$*"; }

fetch() {  # fetch <url> <outfile>
    if command -v curl >/dev/null 2>&1; then
        curl -fsSL -m 40 "$1" -o "$2"
    else
        wget -q -T 40 -O "$2" "$1"
    fi
}

head_ok() {  # head_ok <url>
    if command -v curl >/dev/null 2>&1; then
        curl -fsSL -m 12 -o /dev/null -r 0-1023 "$1" 2>/dev/null
    else
        wget -q -T 12 -O /dev/null --header="Range: bytes=0-1023" "$1" 2>/dev/null
    fi
}

# GitHub release 产物 302 到 objects.githubusercontent.com，直连常超时；
# 先短超时直连，失败再穷尽镜像，直到找到源为止。
GH_MIRRORS="https://gh-proxy.com/ https://ghfast.top/ https://ghproxy.net/"
fetch_ghrel() {  # fetch_ghrel <path-on-github> <outfile>
    _p="$1"; _o="$2"
    if command -v curl >/dev/null 2>&1; then
        curl -fsSL -m 10 "https://github.com$_p" -o "$_o" 2>/dev/null && return 0
        for m in $GH_MIRRORS; do
            curl -fsSL -m 90 "${m}https://github.com$_p" -o "$_o" 2>/dev/null && return 0
        done
    else
        wget -q -T 10 -O "$_o" "https://github.com$_p" 2>/dev/null && return 0
        for m in $GH_MIRRORS; do
            wget -q -T 90 -O "$_o" "${m}https://github.com$_p" 2>/dev/null && return 0
        done
    fi
    return 1
}

# 失败时回退 world，避免 apk 留下坏约束
try_add() {
    _ws="/tmp/world-add.$$"
    cp -f /etc/apk/world "$_ws" 2>/dev/null
    if apk add "$@"; then
        rm -f "$_ws"; return 0
    fi
    [ -f "$_ws" ] && { cp -f "$_ws" /etc/apk/world; say "  world 已回退"; }
    rm -f "$_ws"; return 1
}

note_missing() { say "  $1 安装失败（源中可能不存在），已跳过"; }

refresh_luci() {
    rm -rf /tmp/luci-indexcache* /tmp/luci-modulecache 2>/dev/null
    [ -x /etc/init.d/rpcd ] && /etc/init.d/rpcd restart >/dev/null 2>&1
}

# 本地 .apk 安装会在 /etc/apk/world 留下 pkg><hash 钉扎，阻碍后续升级；
# 安装成功后把本工具箱管理的包从钉扎还原为普通包名。
unpin_world() {
    sed -i 's/\(luci-theme-kucat\|luci-app-kucat-config\|luci-i18n-kucat-config-zh-cn\|luci-theme-argon\|luci-app-argon-config\|luci-i18n-argon-config-zh-cn\)><[^[:space:]]*/\1/g' /etc/apk/world 2>/dev/null
}

# ---------- GitHub API（比 expanded_assets HTML 更稳更快） ----------
api_release() {  # api_release <owner/repo> <out.json>
    curl -fsSL -m 30 "https://api.github.com/repos/$1/releases/latest" -o "$2" 2>/dev/null
}
api_tag() {  # api_tag <json>
    grep -oE '"tag_name": *"[^"]+"' "$1" 2>/dev/null | head -1 | sed 's/.*"tag_name": *"//; s/"$//'
}
api_paths() {  # api_paths <json> <regex> — 输出 github.com 相对路径
    grep -oE '"browser_download_url": *"[^"]+"' "$1" 2>/dev/null \
        | sed 's/.*"browser_download_url": *"//; s/"$//; s|^https://github.com||' \
        | grep -E "$2"
}

# ---------- 动态源解析 ----------
load_sources() {
    fetch "$BASE/sources.sh" "$WORK/sources.sh" || { say "拉取 sources.sh 失败"; exit 1; }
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
        head_ok "$idx" && { FEEDS="$FEEDS --repository=$idx"; say "  源命中: $idx"; }
    done
    if [ -n "${S_TARGET:-}" ]; then
        tgt="https://fw.gl-inet.cn/releases/v${GL_MAJOR}.x/v${GLVER}/${S_TARGET}/packages/packages.adb"
        head_ok "$tgt" && { FEEDS="$FEEDS --repository=$tgt"; say "  源命中: $tgt"; }
    fi
    [ -n "$FEEDS" ] || say "  警告：GL 源未探到（$GL_ROOT）"
}

ISTORE_REPO="https://istore.istoreos.com/repo-apk"
ISTORE_KEY_SHA="17d39c124a39a0f0bf54601073ddb3d42bad45b40be9ad28c17e805bee04db08"
ISTORE_FEEDS=""
istore_feeds() {
    ISTORE_FEEDS=""
    for sub in "all/store" "all/compat"; do
        idx="$ISTORE_REPO/$sub/packages.adb"
        head_ok "$idx" && ISTORE_FEEDS="$ISTORE_FEEDS --repository=$idx"
    done
}

# ---------- Argon ----------
do_install_argon() {
    say "正在安装 Argon 主题（动态取最新）"
    api_release jerrykuku/luci-theme-argon "$WORK/argon.json" || { say "  取 Argon 版本失败"; return 1; }
    TAG=$(api_tag "$WORK/argon.json")
    [ -n "$TAG" ] || { say "  取 Argon 版本失败"; return 1; }
    say "  上游最新: $TAG"
    rm -rf "$WORK/argon" && mkdir -p "$WORK/argon"
    api_paths "$WORK/argon.json" \
        '(luci-theme-argon-|luci-app-argon-config-|luci-i18n-argon-config-zh-cn-)[0-9].*\.apk$' \
        | while read -r p; do fetch_ghrel "$p" "$WORK/argon/$(basename "$p")"; done
    set -- "$WORK"/argon/*.apk
    [ -f "$1" ] || { say "  Argon 产物下载失败（已穷尽镜像）"; return 1; }
    try_add --allow-untrusted "$@" && say "  Argon 安装完成（主题 + 配置 + 汉化）" && unpin_world
}

# ---------- iStore ----------
do_install_istore() {
    say "正在安装 iStore 商店（官方源 + 公钥校验）"
    fetch "$ISTORE_REPO/istore-apk.pem" "$WORK/istore-apk.pem" || { say "  公钥拉取失败"; return 1; }
    GOT=$(sha256sum "$WORK/istore-apk.pem" | cut -d' ' -f1)
    if [ "$GOT" != "$ISTORE_KEY_SHA" ]; then
        say "  公钥指纹不符：期望 $ISTORE_KEY_SHA 实际 $GOT —— 已中止"; return 1
    fi
    mkdir -p /etc/apk/keys && cp -f "$WORK/istore-apk.pem" /etc/apk/keys/istore-apk.pem
    _ok=0; _try=1
    while [ "$_try" -le 2 ]; do
        # shellcheck disable=SC2086
        if try_add $ISTORE_FEEDS luci-app-store; then _ok=1; break; fi
        say "  iStore 第 $_try 次安装失败"
        _try=$((_try+1)); [ "$_try" -le 2 ] && sleep 2
    done
    [ "$_ok" = "1" ] || { say "  iStore 安装失败"; return 1; }
    say "  iStore 安装完成"
    # shellcheck disable=SC2086
    try_add $FEEDS luci-i18n-ttyd-zh-cn || note_missing luci-i18n-ttyd-zh-cn
}

# ---------- ipk → apk v3 转换（通用，供 kucat 及任意 ipk-only 包使用） ----------
ensure_converter() {
    [ -f "$WORK/ipk2apk.sh" ] && return 0
    fetch "$BASE/ipk2apk.sh" "$WORK/ipk2apk.sh"
}
ipk2apk() {  # ipk2apk <in.ipk> <out.apk>
    ensure_converter || { say "  拉取 ipk→apk 转换器失败"; return 1; }
    sh "$WORK/ipk2apk.sh" "$1" "$2"
}

# ---------- kucat ----------
do_install_kucat() {
    say "正在安装 kucat 主题（含设置界面 + 汉化，动态取最新）"

    # 1) 主题 apk（官方只发按架构打包的 tar.gz，apk 在包内 packages_ci/）
    api_release sirpdboy/luci-theme-kucat "$WORK/kt.json" || { say "  取 kucat 主题版本失败"; return 1; }
    KTAG=$(api_tag "$WORK/kt.json")
    [ -n "$KTAG" ] || { say "  取 kucat 主题版本失败"; return 1; }
    say "  主题最新: $KTAG"
    rm -rf "$WORK/kucat" && mkdir -p "$WORK/kucat"
    KASSET=$(api_paths "$WORK/kt.json" "SNAPSHOT-${S_ARCH}\.tar\.gz$" | head -1)
    [ -n "$KASSET" ] || KASSET=$(api_paths "$WORK/kt.json" 'SNAPSHOT-.*\.tar\.gz$' | head -1)
    [ -n "$KASSET" ] || { say "  找不到 ${S_ARCH} 主题包"; return 1; }
    fetch_ghrel "$KASSET" "$WORK/kucat/theme.tar.gz" || { say "  主题包下载失败（已穷尽镜像）"; return 1; }
    tar -xzf "$WORK/kucat/theme.tar.gz" -C "$WORK/kucat" packages_ci 2>/dev/null || \
        tar -xzf "$WORK/kucat/theme.tar.gz" -C "$WORK/kucat"
    THEME_APK=$(find "$WORK/kucat" -name 'luci-theme-kucat-*.apk' | head -1)
    [ -n "$THEME_APK" ] || { say "  主题 apk 未在包内找到"; return 1; }

    # 2) 设置界面 + 汉化（官方只发 ipk，转 apk v3）
    api_release sirpdboy/luci-app-kucat-config "$WORK/kc.json" || { say "  取 kucat-config 版本失败"; return 1; }
    KTAG2=$(api_tag "$WORK/kc.json")
    [ -n "$KTAG2" ] || { say "  取 kucat-config 版本失败"; return 1; }
    say "  设置最新: $KTAG2"
    CFG_IPK=$(api_paths "$WORK/kc.json" 'luci-app-kucat-config_[^"]*_all\.ipk$' | head -1)
    I18N_IPK=$(api_paths "$WORK/kc.json" 'luci-i18n-kucat-config-zh-cn_[^"]*_all\.ipk$' | head -1)
    [ -n "$CFG_IPK" ] && fetch_ghrel "$CFG_IPK" "$WORK/kucat/config.ipk" || say "  设置 ipk 下载失败"
    [ -n "$I18N_IPK" ] && fetch_ghrel "$I18N_IPK" "$WORK/kucat/i18n.ipk" || say "  汉化 ipk 下载失败"

    CFG_APK=""; I18N_APK=""
    [ -f "$WORK/kucat/config.ipk" ] && ipk2apk "$WORK/kucat/config.ipk" "$WORK/kucat/config.apk" && CFG_APK="$WORK/kucat/config.apk"
    [ -f "$WORK/kucat/i18n.ipk" ] && ipk2apk "$WORK/kucat/i18n.ipk" "$WORK/kucat/i18n.apk" && I18N_APK="$WORK/kucat/i18n.apk"

    # 3) 安装：主题 + 设置 + 汉化（一次性交给 apk 解析依赖顺序）
    set -- "$THEME_APK"
    [ -n "$CFG_APK" ] && set -- "$@" "$CFG_APK"
    [ -n "$I18N_APK" ] && set -- "$@" "$I18N_APK"
    try_add --allow-untrusted "$@" && say "  kucat 安装完成（主题 + 设置 + 汉化）" && unpin_world
}

# ---------- 清理失败残留 ----------
do_clean() {
    say "清理本工具箱相关残留包"
    for p in luci-theme-kucat luci-app-kucat-config luci-i18n-kucat-config-zh-cn \
             luci-theme-argon luci-app-argon-config luci-i18n-argon-config-zh-cn \
             luci-app-store; do
        if apk info -e "$p" >/dev/null 2>&1; then
            say "  移除 $p"
            apk del "$p" >/dev/null 2>&1 || say "    $p 移除失败"
        fi
    done
    sed -i '/luci-theme-kucat\|luci-app-kucat-config\|luci-i18n-kucat-config-zh-cn\|luci-theme-argon\|luci-app-argon-config\|luci-i18n-argon-config-zh-cn/d' /etc/apk/world 2>/dev/null
    refresh_luci
    say "清理完成"
}

do_all() {
    do_install_argon
    do_install_istore
    do_install_kucat
    unpin_world
    say ""
    say "=== 结果核对 ==="
    for p in luci-theme-argon luci-app-store luci-theme-kucat luci-app-kucat-config luci-i18n-kucat-config-zh-cn; do
        if apk info -e "$p" >/dev/null 2>&1; then say "  [OK] $p"; else say "  [缺失] $p"; fi
    done
}

# ---------- 主流程 ----------
command -v apk >/dev/null 2>&1 || { say "本机无 apk：仅适用 OpenWrt 25.x / GL op25"; exit 1; }

load_sources
MODEL=$(cat /proc/gl-hw-info/model 2>/dev/null || echo unknown)
say "型号 $MODEL | 固件 $S_VERSION | 架构 $S_ARCH | 包管理 $S_PKG"
build_feeds
istore_feeds
say ""

while true; do
    clear 2>/dev/null
    echo "***************************************************"
    echo "*     GL.iNet OP25 一键安装工具箱（统一版）"
    echo "*     型号: $MODEL   架构: $S_ARCH"
    echo "***************************************************"
    echo
    echo " 1. 一键全套：Argon + iStore + kucat"
    echo " 2. 只装 iStore 商店"
    echo " 3. 只装 Argon 主题（含配置 + 汉化）"
    echo " 4. 只装 kucat 主题（含设置 + 汉化）"
    echo " 5. 清理本工具箱相关残留"
    echo
    echo " Q. 退出"
    echo
    printf '请选择: '
    # 关键①：curl|sh 时 stdin 是已 EOF 的管道，必须直接读真实终端 /dev/tty，否则 read
    #        立即返回空串 → 死循环刷屏。
    # 关键②：必须在“当前 shell”里 read，不能用 ( ... ) 子shell——子shell 里赋的变量不会
    #        带回父shell，set -u 下会报 "c: parameter not set"。
    # 关键③：2>/dev/null 写在 < /dev/tty 之前，tty 打开失败的报错才会被吞掉；
    #        tty 不可用（非交互）再回退读 stdin，stdin 也 EOF 则 break 退出。
    if ! read -r c 2>/dev/null < /dev/tty; then read -r c || break; fi
    case "$c" in
        1) do_all ;;
        2) do_install_istore ;;
        3) do_install_argon ;;
        4) do_install_kucat ;;
        5) do_clean ;;
        q|Q) echo "退出"; exit 0 ;;
        *) echo "无效选项" ;;
    esac
    case "$c" in 1|2|3|4|5) refresh_luci ;; esac
    printf '按 Enter 返回菜单...'
    if ! read -r _ 2>/dev/null < /dev/tty; then read -r _ || true; fi
done
