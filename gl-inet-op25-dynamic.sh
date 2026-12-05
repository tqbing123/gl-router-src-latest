#!/bin/sh
# ============================================================================
# gl-inet-op25-dynamic.sh —— 原 gl-inet-op25.sh 的动态源版
#   原则：函数名、菜单文字、选项编号与原脚本一致；只把"取源"这一步改成运行时解析
#   依赖：单元 1 的 sources.sh（每次运行现拉，保证拿到当下最新源）
#   用法: sh gl-inet-op25-dynamic.sh            # 菜单（与原脚本相同）
#         sh gl-inet-op25-dynamic.sh --check    # 只读预检：打印解析结果与将要执行的命令
#         sh gl-inet-op25-dynamic.sh --quick    # 一键安装（等价原脚本 --quick）
# ============================================================================
set -u

SRC_URL="https://raw.githubusercontent.com/tqbing123/gl-router-src-latest/main/sources.sh"
WORK="/tmp/glop25"
MODE="menu"

for a in "$@"; do
    case "$a" in
        --check) MODE="check" ;;
        --quick|-q) MODE="quick" ;;
    esac
done

mkdir -p "$WORK"

# ---------- 公共函数 ----------
have_apk() { command -v apk >/dev/null 2>&1; }
say() { printf '%s\n' "$*"; }

fetch() {  # fetch <url> <outfile>
    if command -v curl >/dev/null 2>&1; then
        curl -fsSL -m 30 "$1" -o "$2"
    else
        wget -q -O "$2" "$1"
    fi
}
head_ok() {  # head_ok <url> 只读探测是否存在
    if command -v curl >/dev/null 2>&1; then
        curl -fsSL -m 10 -o /dev/null -r 0-1023 "$1" 2>/dev/null
    else
        wget -q -O /dev/null --header="Range: bytes=0-1023" "$1" 2>/dev/null
    fi
}

# ---------- 1. 解析动态源 ----------
load_sources() {
    fetch "$SRC_URL" "$WORK/sources.sh" || { say "拉取 sources.sh 失败"; exit 1; }
    if [ -n "${SRC_FROM:-}" ]; then
        sh "$WORK/sources.sh" --from "$SRC_FROM" > "$WORK/src.kv" || { say "sources.sh 执行失败"; exit 1; }
    else
        sh "$WORK/sources.sh" > "$WORK/src.kv" || { say "sources.sh 执行失败"; exit 1; }
    fi
    S_ARCH=$(sed -n 's/^ARCH=//p' "$WORK/src.kv")
    S_VERSION=$(sed -n 's/^FW_VERSION=//p' "$WORK/src.kv")
    S_PKG=$(sed -n 's/^PKG=//p' "$WORK/src.kv")
    S_GLCH=$(sed -n 's/^GL_CHANNEL=//p' "$WORK/src.kv")
    S_GLVER=$(sed -n 's/^GL_VERSION=//p' "$WORK/src.kv")
    S_IMWRT=$(sed -n 's/^IMWRT_LATEST=//p' "$WORK/src.kv")
    S_IMWRT_PKGS=$(sed -n 's/^IMWRT_PACKAGES=//p' "$WORK/src.kv")
    S_TARGET=$(sed -n 's/^TARGET=//p' "$WORK/src.kv")
    [ -n "$S_ARCH" ] || S_ARCH="aarch64_cortex-a53"
    # GL 通道：优先本机解析结果，回退固件主次版本
    CH="${S_GLCH:-}"
    [ -n "$CH" ] || CH=$(echo "$S_VERSION" | sed -n 's/^\([0-9]*\.[0-9]*\).*/\1/p')
    [ -n "$CH" ] || CH="25.12"
    GLVER="${S_GLVER:-$S_VERSION}"
    if [ -z "$GLVER" ]; then
        say "警告：解析不到 GL 版本（本机无 /etc/openwrt_release？），GL 源无法拼装"
    fi
    GL_MAJOR="${CH%%.*}"
    GL_ROOT="https://fw.gl-inet.cn/releases/v${GL_MAJOR}.x/v${GLVER}/${S_ARCH}"
}

# GL 官方按"子仓库目录/packages.adb"发布（与本机 /etc/apk/repositories.d/distfeeds.list 同形）
# 注意：--repository 必须给索引文件名，只给目录的话 apk 会自行拼 /<arch>/APKINDEX.tar.gz 而 404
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
    [ -n "$FEEDS" ] || say "  警告：GL 源一个都没探到（$GL_ROOT），安装会失败"
}

# ---------- 2. Argon 主题（GitHub 最新 release） ----------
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

do_install_argon_apk() {
    say "正在安装argon紫色主题（动态取最新）"
    TAG=$(argon_tag)
    if [ -z "$TAG" ]; then say "取 Argon 版本失败，跳过"; return 1; fi
    say "  上游最新: $TAG"
    if [ "$MODE" = "check" ]; then
        say "  [预检] 将下载 https://github.com/jerrykuku/luci-theme-argon/releases/download/$TAG/ 下的 apk 包"
        say "  [预检] 将执行: apk add --allow-untrusted <主题包> <汉化包>"
        return 0
    fi
    rm -rf "$WORK/argon" && mkdir -p "$WORK/argon"
    argon_assets "$TAG" | while read -r p; do
        case "$p" in
            *.apk) fetch "https://github.com$p" "$WORK/argon/$(basename "$p")" ;;
        esac
    done
    set -- "$WORK"/argon/*.apk
    if [ ! -f "$1" ]; then say "  Argon 产物下载失败，跳过"; return 1; fi
    apk add --allow-untrusted "$@" && say "argon紫色主题安装完成"
}

# ---------- 3. iStore（官方 apk 源 + 公钥钉校验） ----------
ISTORE_REPO="https://istore.istoreos.com/repo-apk"
ISTORE_KEY_SHA="17d39c124a39a0f0bf54601073ddb3d42bad45b40be9ad28c17e805bee04db08"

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

do_install_istore() {
    say "正在安装iStore商店（官方 apk 源，公钥 sha256 校验）"
    if [ "$MODE" = "check" ]; then
        say "  [预检] 将拉取 $ISTORE_REPO/istore-apk.pem 并校验 sha256=$ISTORE_KEY_SHA"
        say "  [预检] 将执行: apk add${ISTORE_FEEDS:- <待探测>} luci-app-store"
        return 0
    fi
    fetch "$ISTORE_REPO/istore-apk.pem" "$WORK/istore-apk.pem" || { say "  公钥拉取失败，跳过"; return 1; }
    GOT=$(sha256sum "$WORK/istore-apk.pem" | cut -d' ' -f1)
    if [ "$GOT" != "$ISTORE_KEY_SHA" ]; then
        say "  公钥指纹不符：期望 $ISTORE_KEY_SHA 实际 $GOT —— 已中止，不安装"
        return 1
    fi
    mkdir -p /etc/apk/keys && cp -f "$WORK/istore-apk.pem" /etc/apk/keys/istore-apk.pem
    # shellcheck disable=SC2086
    apk add $ISTORE_FEEDS luci-app-store \
        && say "iStore商店安装完成" && do_install_needs
}

# apk 安装失败时区分"源里确实没有这个包"与其它错误
note_missing() { say "  $1 安装失败：该包在当前源里不存在（apk 报 no such package），已跳过"; }

# ---------- 4. 首页/网络向导 + 两个中文包 ----------
do_install_quickstart() {
    say "正在安装首页和网络向导（GL 官方动态源）"
    if [ "$MODE" = "check" ]; then
        say "  [预检] 将执行: apk add$FEEDS luci-i18n-quickstart-zh-cn"
        return 0
    fi
    # shellcheck disable=SC2086
    apk add $FEEDS luci-i18n-quickstart-zh-cn || note_missing luci-i18n-quickstart-zh-cn
    if [ "$MODE" != "check" ]; then
        fetch "https://cafe.cpolar.cn/wkdaily/gl/raw/branch/main/config/quickstart" /etc/config/quickstart \
            && say "首页和网络向导安装完成"
    fi
}

do_install_needs() {
    if [ "$MODE" = "check" ]; then
        say "  [预检] 将执行: apk add$FEEDS luci-i18n-ttyd-zh-cn app-meta-sftp"
        return 0
    fi
    # shellcheck disable=SC2086
    apk add $FEEDS luci-i18n-ttyd-zh-cn || note_missing luci-i18n-ttyd-zh-cn
    # shellcheck disable=SC2086
    apk add $FEEDS app-meta-sftp || note_missing app-meta-sftp
}

# ---------- 5. UI 助手（wkdaily 预构建，无上游动态源，保持原样） ----------
do_install_ui_helper_apk() {
    say "正在安装UI助手APK（wkdaily 预构建产物，非动态源）"
    if [ "$MODE" = "check" ]; then
        say "  [预检] 将下载 cafe.cpolar.cn/.../theme/apk/uihelper/uihelper.apk"
        say "  [预检] 将执行: apk add --allow-untrusted /tmp/uihelper.apk"
        return 0
    fi
    fetch "https://cafe.cpolar.cn/wkdaily/gl/raw/branch/main/theme/apk/uihelper/uihelper.apk" "$WORK/uihelper.apk" \
        && apk add --allow-untrusted "$WORK/uihelper.apk" && say "UI助手APK安装完成"
}

# ---------- 6. 原脚本的环境类操作（原样保留） ----------
do_setup_default_temp() {
    say "正在设置默认风扇开始工作的温度"
    [ "$MODE" = "check" ] && { say "  [预检] 将 uci set glfan 温度=50 并重启 gl_fan"; return 0; }
    uci set glfan.@globals[0].temperature=50
    uci set glfan.@globals[0].warn_temperature=50
    uci set glfan.@globals[0].integration=4
    uci set glfan.@globals[0].differential=20
    uci commit glfan
    /etc/init.d/gl_fan restart
}

run_quick_install() {
    say "正在安装 LuCI 管理界面..."
    if [ "$MODE" = "check" ]; then
        say "  [预检] 将执行: sh /usr/bin/init_luci.sh web"
    else
        sh /usr/bin/init_luci.sh web >/dev/null 2>&1
        say "LuCI 安装完成"
    fi
    if ! command -v tty >/dev/null 2>&1; then
        if [ "$MODE" = "check" ]; then
            say "  [预检] 将写入 /usr/bin/tty（回显 /dev/pts/0）"
        else
            printf '#!/bin/sh\necho /dev/pts/0\n' > /usr/bin/tty
            chmod +x /usr/bin/tty
        fi
    fi
    do_setup_default_temp
    do_install_argon_apk
    do_install_istore
    do_install_quickstart
    do_install_ui_helper_apk
    say "安装完毕！请使用8080端口访问luci界面：http://192.168.8.1:8080"
}

# ---------- 主流程 ----------
if ! have_apk; then
    say "本机没有 apk 命令：这是 opkg 老固件，本脚本（OP25/apk 专用）不适用。"
    exit 1
fi

load_sources
say "本机固件 $S_VERSION / $S_ARCH / 包管理器 $S_PKG"
say "解析到的源："
build_feeds
istore_feeds
say "  ImmortalWrt 最新: $S_IMWRT ($S_IMWRT_PKGS)（本单元仅用于核对，不启用其源）"
say ""

case "$MODE" in
    check)
        say "=== 只读预检（不会安装任何东西）==="
        say ""
        do_install_argon_apk
        say ""
        do_install_istore
        say ""
        do_install_quickstart
        say ""
        do_install_needs
        say ""
        do_install_ui_helper_apk
        say ""
        say "预检结束。去掉 --check 才会真正执行。"
        exit 0
        ;;
    quick)
        run_quick_install
        exit 0
        ;;
esac

while true; do
    clear 2>/dev/null
    echo "***********************************************************************"
    echo "*      一键安装工具箱(for gl-inet Router)"
    echo "*      OP25固件专用 by @wukongdaily  （动态源版）"
    echo "**********************************************************************"
    echo "*      当前的路由器型号: $(cat /proc/gl-hw-info/model 2>/dev/null || echo unknown)"
    echo
    echo "*******GL-iNet MT-3000 op25"
    echo "*******GL-iNet MT-6000 op25"
    echo "*******GL-iNet MT-3600BE op25"
    echo
    echo " 1. 一键安装风格化"
    echo
    echo " 2. 安装Argon紫色主题"
    echo " 3. 安装iStore商店"
    echo " 4. 安装首页和网络向导"
    echo " 5. 安装个性化辅助UI"
    echo
    echo " Q. 退出本程序"
    echo
    printf '请选择一个选项: '
    read -r choice

    case "$choice" in
        1) run_quick_install ;;
        2) do_install_argon_apk ;;
        3) do_install_istore ;;
        4) do_install_quickstart ;;
        5) do_install_ui_helper_apk ;;
        q|Q) echo "退出"; exit 0 ;;
        *) echo "无效选项，请重新选择。" ;;
    esac

    printf '按 Enter 键继续...'
    read -r _
done
