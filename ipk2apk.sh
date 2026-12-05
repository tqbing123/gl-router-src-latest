#!/bin/sh
# ipk2apk.sh — 在 OpenWrt(apk-tools) 上把 sirpdboy 风格 .ipk(tar.gz) 转成 apk v3（未压缩/无签名）
# 用法: sh ipk2apk.sh <input.ipk> <output.apk>
# 支持: arch=all 的纯文件 LuCI 包（普通文件 + 目录；无脚本、无符号链接）
# 安装: apk add --allow-untrusted <output.apk>
set -e

IN="$1"; OUT="$2"
[ -n "$IN" ] && [ -n "$OUT" ] || { echo "用法: $0 <in.ipk> <out.apk>" >&2; exit 2; }
[ -f "$IN" ] || { echo "找不到 $IN" >&2; exit 1; }

T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT INT TERM

# ---------- 1. 解包 ipk ----------
mkdir -p "$T/ipk"
tar -xzf "$IN" -C "$T/ipk"
CTRL="$T/ipk/control.tar.gz"
DATA="$T/ipk/data.tar.gz"
[ -f "$CTRL" ] || CTRL="$T/ipk/./control.tar.gz"
[ -f "$DATA" ] || DATA="$T/ipk/./data.tar.gz"
[ -f "$CTRL" ] && [ -f "$DATA" ] || { echo "ipk 内缺少 control.tar.gz / data.tar.gz" >&2; exit 1; }

tar -xzf "$CTRL" -C "$T/ipk"
CONTROL="$T/ipk/control"
[ -f "$CONTROL" ] || CONTROL="$T/ipk/./control"
[ -f "$CONTROL" ] || { echo "缺 control 文件" >&2; exit 1; }

mkdir -p "$T/data"
tar -xzf "$DATA" -C "$T/data"

# ---------- 2. 解析 control ----------
PKGNAME=$(awk -F': ' '/^Package:/{print $2; exit}' "$CONTROL")
PKGVER=$(awk -F': ' '/^Version:/{print $2; exit}' "$CONTROL")
ARCH=$(awk -F': ' '/^Architecture:/{print $2; exit}' "$CONTROL")
[ "$ARCH" = "all" ] && ARCH="noarch"
DESC=$(awk -F': ' '/^Description:/{print $2; exit}' "$CONTROL")
DEPS=$(awk -F': ' '/^Depends:/{gsub(/,/," "); print $2; exit}' "$CONTROL")

# ---------- 3. 文件与目录清单 ----------
( cd "$T/data" && find . -type f | sed 's|^\./||' | sort ) > "$T/allfiles.txt"

: > "$T/files.txt"
while IFS= read -r p; do
  d=$(dirname "$p"); n=$(basename "$p")
  sz=$(wc -c < "$T/data/$p")
  sh=$(sha256sum "$T/data/$p" | awk '{print $1}')
  printf '%s\t%s\t%s\t%s\n' "$d" "$n" "$sz" "$sh" >> "$T/files.txt"
done < "$T/allfiles.txt"

: > "$T/dirs.tmp"
while IFS= read -r p; do
  q="$p"
  while :; do
    q=$(dirname "$q")
    [ "$q" = "." ] && break
    printf '%s\n' "$q" >> "$T/dirs.tmp"
  done
done < "$T/allfiles.txt"
printf '\n' >> "$T/dirs.tmp"
sort -u "$T/dirs.tmp" > "$T/dirs.txt"

# ---------- 4. awk 生成元数据 ----------
awk -v PKGNAME="$PKGNAME" -v PKGVER="$PKGVER" -v ARCH="$ARCH" -v DESC="$DESC" -v DEPS="$DEPS" \
  -v FILES="$T/files.txt" -v DIRS="$T/dirs.txt" \
  -v BLOBS="$T/blobs.bin" -v HDR="$T/hdr.bin" -v OBJS="$T/objects.bin" -v DLIST="$T/data.list" '
BEGIN {
  T_INT = 0x10000000
  T_BLOB8 = 0x80000000
  T_OBJ = 0xe0000000

  boff = 8   # blob 偏移相对 payload，payload 前 8 字节是 adb_hdr

  # ---- 读取目录（保持排序顺序）----
  ndirs = 0
  while ((getline line < DIRS) > 0) {
    if (line == "") line = ""
    dirs[++ndirs] = line
  }
  close(DIRS)

  # ---- 读取文件列表：dir \t name \t size \t sha ----
  nfiles = 0
  while ((getline line < FILES) > 0) {
    split(line, a, "\t")
    nfiles++
    fdir[nfiles] = a[1]; fname[nfiles] = a[2]; fsize[nfiles] = a[3]; fsha[nfiles] = a[4]
    # 统计每个目录的文件数（目录顺序与 dirs 一致）
    cnt[a[1]]++
  }
  close(FILES)

  # 统计 installed_size
  isize = 0
  for (i = 1; i <= nfiles; i++) isize += fsize[i]

  # 依赖拆分
  if (DEPS == "") ndep = 0
  else ndep = split(DEPS, dep_name, " ")

  # ---- BLOB 区 ----
  name_val  = put_text(PKGNAME)
  ver_val   = put_text(PKGVER)
  desc_val  = put_text(DESC)
  arch_val  = put_text(ARCH)
  user_val  = put_text("root")
  group_val = put_text("root")

  # 目录名 blob（空串 => 0）
  for (i = 1; i <= ndirs; i++) dirn_val[i] = put_text(dirs[i])

  # 文件名 + sha blob
  for (i = 1; i <= nfiles; i++) {
    fn_val[i] = put_text(fname[i])
    sh_val[i] = put_sha(fsha[i])
  }

  # 依赖名 blob
  for (i = 1; i <= ndep; i++) depn_val[i] = put_text(dep_name[i])

  # ---- 计算各 OBJECT 偏移 ----
  cur = boff
  off_acl = cur; cur += 16                       # acl: count + 3 slots
  for (i = 1; i <= nfiles; i++) { off_file[i] = cur; cur += 24 }   # file object: count + 5 slots
  for (i = 1; i <= ndirs; i++) { off_files[i] = cur; cur += 4 + cnt[dirs[i]] * 4 }
  for (i = 1; i <= ndep; i++) { off_dep[i] = cur; cur += 8 }       # dep object: count + 1 slot
  off_deps = cur; cur += 4 + ndep * 4
  off_pkg = cur; cur += 64                        # pkginfo: count + 15 slots
  off_paths = cur; cur += 4 + ndirs * 4
  for (i = 1; i <= ndirs; i++) { off_dir[i] = cur; cur += 16 }     # dir object: count + 3 slots
  off_root = cur

  # ---- adb_hdr（8 字节）----
  r = T_OBJ + off_root
  printf "%c%c%c%c%c%c%c%c", 0, 0, 0, 0, and(r,255), and(rshift(r,8),255), and(rshift(r,16),255), and(rshift(r,24),255) > HDR

  # ---- objects 区 ----
  # acl
  w32(4); w32(T_INT + 493); w32(user_val); w32(group_val)
  # file objects
  for (i = 1; i <= nfiles; i++) {
    w32(6)
    w32(fn_val[i]); w32(T_OBJ + off_acl); w32(T_INT + fsize[i]); w32(0); w32(sh_val[i])
  }
  # files objects（每目录一个）
  for (i = 1; i <= ndirs; i++) {
    w32(cnt[dirs[i]] + 1)
    for (j = 1; j <= nfiles; j++) if (fdir[j] == dirs[i]) w32(T_OBJ + off_file[j])
  }
  # dep objects（name-only）
  for (i = 1; i <= ndep; i++) { w32(2); w32(depn_val[i]) }
  # deps object
  w32(ndep + 1)
  for (i = 1; i <= ndep; i++) w32(T_OBJ + off_dep[i])
  # pkginfo（15 槽）
  w32(16)
  w32(name_val); w32(ver_val); w32(0); w32(desc_val); w32(arch_val)
  w32(0); w32(0); w32(0); w32(0); w32(0); w32(0)   # 6..11
  w32(T_INT + isize); w32(0); w32(0)               # 12..14
  w32(ndep ? (T_OBJ + off_deps) : 0)               # 15 DEPENDS
  # paths object
  w32(ndirs + 1)
  for (i = 1; i <= ndirs; i++) w32(T_OBJ + off_dir[i])
  # dir objects
  for (i = 1; i <= ndirs; i++) {
    w32(4); w32(dirn_val[i]); w32(T_OBJ + off_acl); w32(T_OBJ + off_files[i])
  }
  # root object
  w32(3); w32(T_OBJ + off_pkg); w32(T_OBJ + off_paths)

  # ---- 输出 data.list：path_idx file_idx size 源文件相对路径 ----
  for (i = 1; i <= ndirs; i++) {
    fi = 0
    for (j = 1; j <= nfiles; j++) {
      if (fdir[j] != dirs[i]) continue
      fi++
      # 源文件路径 = dirs[i] "/" fname[j]（根目录无前缀）
      if (dirs[i] == "") src = fname[j]
      else src = dirs[i] "/" fname[j]
      printf "%d\t%d\t%d\t%s\n", i, fi, fsize[j], src > DLIST
    }
  }
}

function put_text(s,   len, v) {
  if (s == "") return 0
  len = length(s)
  v = T_BLOB8 + boff
  printf "%c", len > BLOBS
  printf "%s", s > BLOBS
  boff += 1 + len
  return v
}

function put_sha(hex,   i, v) {
  v = T_BLOB8 + boff
  printf "%c", 32 > BLOBS
  for (i = 1; i <= 64; i += 2) {
    printf "%c", hexval(substr(hex, i, 1)) * 16 + hexval(substr(hex, i+1, 1)) > BLOBS
  }
  boff += 1 + 32
  return v
}

function hexval(c) {
  return index("0123456789abcdef", c) - 1
}

function w32(v) {
  printf "%c%c%c%c", and(v,255), and(rshift(v,8),255), and(rshift(v,16),255), and(rshift(v,24),255) > OBJS
}
'

# ---------- 5. shell 拼装最终 apk ----------
u32() {
  local v=$1
  printf "\\x$(printf '%02x' $((v & 255)))\\x$(printf '%02x' $(((v>>8)&255)))\\x$(printf '%02x' $(((v>>16)&255)))\\x$(printf '%02x' $(((v>>24)&255)))"
}

blob_len=$(wc -c < "$T/blobs.bin")
obj_len=$(wc -c < "$T/objects.bin")
payload_len=$((8 + blob_len + obj_len))

: > "$OUT"
printf 'ADB.pckg' > "$OUT"
u32 $((4 + payload_len)) >> "$OUT"
cat "$T/hdr.bin" "$T/blobs.bin" "$T/objects.bin" >> "$OUT"

# ADB 块整体对齐到 8 字节
block_end=$((8 + 4 + payload_len))
pad=$(( ((block_end + 7) / 8) * 8 - block_end ))
[ "$pad" -gt 0 ] && head -c "$pad" /dev/zero >> "$OUT"

# DATA 块
while IFS="$(printf '\t')" read -r pi fi sz src; do
  ts=$((2147483648 + 12 + sz))    # (BLOCK_DATA<<30) | (4+8+sz)
  u32 "$ts" >> "$OUT"
  u32 "$pi" >> "$OUT"
  u32 "$fi" >> "$OUT"
  cat "$T/data/$src" >> "$OUT"
  # 每块对齐到 8
  n=$((4 + 8 + sz))
  p=$(( ((n + 7) / 8) * 8 - n ))
  [ "$p" -gt 0 ] && head -c "$p" /dev/zero >> "$OUT"
done < "$T/data.list"

echo "OK: $OUT ($(wc -c < "$OUT") bytes, files=$(wc -l < "$T/allfiles.txt"))"
