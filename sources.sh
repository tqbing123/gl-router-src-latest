#!/bin/sh
# ============================================================================
# 源解析模块（单元 1）—— 不改原架构，只负责"每次运行都取当下最新的官方源"
#   输出 KEY=VALUE（默认）或 JSON（--json）
#   用法: sh sources.sh [--json] [--from <openwrt_release 文件>]
#   只读：不安装、不写任何文件、不落缓存（每次运行现取）
# ============================================================================
set -u

MODE="kv"
FROM=""
while [ "$#" -gt 0 ]; do
    case "$1" in
        --json) MODE="json" ;;
        --from) shift; FROM="${1:-}" ;;
        -h|--help) sed -n '2,8p' "$0"; exit 0 ;;
        *) echo "未知参数: $1" >&2; exit 2 ;;
    esac
    shift
done

REL="/etc/openwrt_release"
[ -n "$FROM" ] && REL="$FROM"

# ---------- 1. 探测本机固件与架构 ----------
detect() {
    FW_VERSION=""; ARCH=""; TARGET=""; MODEL=""; PKG=""
    if [ -f "$REL" ]; then
        # shellcheck disable=SC1090
        . "$REL" 2>/dev/null || true
        FW_VERSION="${DISTRIB_RELEASE:-}"
        ARCH="${DISTRIB_ARCH:-}"
        TARGET="${DISTRIB_TARGET:-}"
    fi
    [ -f /proc/gl-hw-info/model ] && MODEL="$(cat /proc/gl-hw-info/model 2>/dev/null)"
    [ -f /tmp/sysinfo/model ] && MODEL="$MODEL $(cat /tmp/sysinfo/model 2>/dev/null)"
    MODEL="$(echo "$MODEL" | sed 's/^ *//; s/ *$//')"
    if command -v apk >/dev/null 2>&1; then PKG="apk"
    elif command -v opkg >/dev/null 2>&1; then PKG="opkg"
    else PKG="unknown"; fi
    FW_MAJOR_MINOR="$(echo "$FW_VERSION" | grep -oE '^[0-9]+\.[0-9]+' || true)"
}

# ---------- 2. 目录列表 → 最新稳定版 ----------
# 取 releases 页里所有 X.Y.Z 目录，排除 rc/beta/SNAPSHOT，按版本排序取最大
latest_from_listing() {
    lf_url="$1"
    curl -fsSL -m 25 "$lf_url" 2>/dev/null \
        | grep -oE 'href="[0-9]+\.[0-9]+\.[0-9]+/"' \
        | tr -d '/"' \
        | cut -d= -f2 \
        | grep -vE 'rc|beta' \
        | sort -t. -k1,1n -k2,2n -k3,3n | tail -1
}

# ---------- 3. GL 官方源：按版本号向上探测 ----------
# fw.gl-inet.cn 不提供目录索引，用 HEAD 逐个探测 <channel>/<version>/base/packages.adb
gl_probe() {
    gp_mm="$1"          # 形如 25.12
    gp_start="${2:-1}"  # 起始 patch 号
    gp_major="${gp_mm%%.*}"
    gp_a="${ARCH:-aarch64_cortex-a53}"
    gp_best=""
    gp_miss=0
    gp_i=$((gp_start - 1))
    while [ "$gp_i" -lt $((gp_start + 10)) ]; do
        gp_i=$((gp_i + 1))
        gp_v="${gp_mm}.${gp_i}"
        gp_url="https://fw.gl-inet.cn/releases/v${gp_major}.x/v${gp_v}/${gp_a}/base/packages.adb"
        if curl -fsSL -m 12 -o /dev/null -r 0-1023 "$gp_url" 2>/dev/null; then
            gp_best="$gp_v"
            gp_miss=0
        else
            gp_miss=$((gp_miss + 1))
            [ "$gp_miss" -ge 2 ] && break
        fi
    done
    echo "$gp_best"
}

detect

OWRT_LATEST="$(latest_from_listing https://downloads.openwrt.org/releases/ || true)"
IMWRT_LATEST="$(latest_from_listing https://downloads.immortalwrt.org/releases/ || true)"
IMWRT_PKGS=""
[ -n "$IMWRT_LATEST" ] && IMWRT_PKGS="$(echo "$IMWRT_LATEST" | grep -oE '^[0-9]+\.[0-9]+' || true)"

# GL 通道：优先按本机固件的主次版本，其次 25.12、24.10
GL_VER=""
GL_CHANNEL=""
for ch in ${FW_MAJOR_MINOR:-} 25.12 24.10; do
    [ -n "$ch" ] || continue
    start=1
    case "$FW_VERSION" in
        "$ch".*) start="$(echo "$FW_VERSION" | cut -d. -f3)"; [ -n "$start" ] || start=1 ;;
    esac
    GL_VER="$(gl_probe "$ch" "$start")"
    if [ -n "$GL_VER" ]; then GL_CHANNEL="$ch"; break; fi
done

out_kv() {
    printf 'MODEL=%s\n' "$MODEL"
    printf 'FW_VERSION=%s\n' "$FW_VERSION"
    printf 'ARCH=%s\n' "$ARCH"
    printf 'TARGET=%s\n' "$TARGET"
    printf 'PKG=%s\n' "$PKG"
    printf 'OWRT_LATEST=%s\n' "$OWRT_LATEST"
    printf 'IMWRT_LATEST=%s\n' "$IMWRT_LATEST"
    printf 'IMWRT_PACKAGES=%s\n' "${IMWRT_PKGS:+packages-${IMWRT_PKGS}}"
    printf 'GL_CHANNEL=%s\n' "${GL_CHANNEL:-}"
    printf 'GL_VERSION=%s\n' "${GL_VER:-}"
}

out_json() {
    printf '{"MODEL":"%s","FW_VERSION":"%s","ARCH":"%s","TARGET":"%s","PKG":"%s","OWRT_LATEST":"%s","IMWRT_LATEST":"%s","IMWRT_PACKAGES":"%s","GL_CHANNEL":"%s","GL_VERSION":"%s"}\n' \
        "$MODEL" "$FW_VERSION" "$ARCH" "$TARGET" "$PKG" "$OWRT_LATEST" "$IMWRT_LATEST" "${IMWRT_PKGS:+packages-${IMWRT_PKGS}}" "${GL_CHANNEL:-}" "${GL_VER:-}"
}

[ "$MODE" = "json" ] && out_json || out_kv
