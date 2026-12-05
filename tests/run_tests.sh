#!/bin/sh
# 单元 1 云实测：源解析脚本的行为矩阵（只读，除联网外无副作用）
# 用法: sh tests/run_tests.sh <sources.sh 路径>
set -u
S="${1:-./sources.sh}"
T="$(mktemp -d /tmp/st.XXXXXX)"
trap 'rm -rf "$T"' EXIT
PASS=0
FAIL=0
ok() { PASS=$((PASS + 1)); printf '  [PASS] %s\n' "$1"; }
no() { FAIL=$((FAIL + 1)); printf '  [FAIL] %s\n' "$1"; }

mk() { printf '%s\n' "$2" > "$T/$1"; }

mk mt6000 "DISTRIB_ID='OpenWrt'
DISTRIB_RELEASE='25.12.6'
DISTRIB_ARCH='aarch64_cortex-a53'
DISTRIB_TARGET='mediatek/filogic'"

mk mt3000 "DISTRIB_ID='OpenWrt'
DISTRIB_RELEASE='24.10.7'
DISTRIB_ARCH='aarch64_cortex-a53'
DISTRIB_TARGET='mediatek/filogic'"

mk generic "DISTRIB_ID='OpenWrt'
DISTRIB_RELEASE='23.05.5'
DISTRIB_ARCH='x86_64'
DISTRIB_TARGET='x86/64'"

printf 'this is not a release file\n' > "$T/malformed"

check_json() {
    case_name="$1"
    file="$2"
    shift 2
    out="$T/out.json"
    sh "$S" --json --from "$file" > "$out" 2>/dev/null
    rc=$?
    [ "$rc" -eq 0 ] || { no "$case_name (退出码 $rc)"; return; }
    python3 -c "import json,sys; d=json.load(open('$out')); assert isinstance(d,dict) and len(d)==10" 2>/dev/null \
        || { no "$case_name (JSON 不合法)"; return; }
    okh=1
    for kv in "$@"; do
        k="${kv%%=*}"
        v="${kv#*=}"
        got=$(python3 -c "import json;print(json.load(open('$out')).get('$k',''))")
        [ "$got" = "$v" ] || { okh=0; printf '         %s 期望[%s] 实际[%s]\n' "$k" "$v" "$got"; }
    done
    [ "$okh" = 1 ] && ok "$case_name" || no "$case_name"
}

echo "== 用例 1：MT6000 / 25.12.6 =="
check_json "MT6000-25.12.6" "$T/mt6000" \
    "ARCH=aarch64_cortex-a53" "TARGET=mediatek/filogic" \
    "GL_CHANNEL=25.12" "GL_VERSION=25.12.6" "IMWRT_PACKAGES=packages-25.12"

echo "== 用例 2：MT3000 / 24.10.7（GL 24.x 应为空且不崩） =="
check_json "MT3000-24.10.7" "$T/mt3000" \
    "FW_VERSION=24.10.7" "GL_VERSION=" "OWRT_LATEST=25.12.6"

echo "== 用例 3：通用 x86 / 23.05.5 =="
check_json "x86-23.05.5" "$T/generic" \
    "ARCH=x86_64" "TARGET=x86/64" "FW_VERSION=23.05.5"

echo "== 用例 4：文件不存在 =="
sh "$S" --json --from "$T/not-exist" > "$T/o4.json" 2>/dev/null
[ $? -eq 0 ] && ok "缺失文件 rc=0" || no "缺失文件非 0"
python3 -c "import json;json.load(open('$T/o4.json'))" 2>/dev/null && ok "缺失文件 JSON 合法" || no "缺失文件 JSON 非法"

echo "== 用例 5：畸形文件 =="
sh "$S" --json --from "$T/malformed" > "$T/o5.json" 2>/dev/null
[ $? -eq 0 ] && ok "畸形文件 rc=0" || no "畸形文件非 0"
python3 -c "import json;json.load(open('$T/o5.json'))" 2>/dev/null && ok "畸形文件 JSON 合法" || no "畸形文件 JSON 非法"

echo "== 用例 6：源不可达（域名替换为 127.0.0.1:9） =="
sed -e 's|https://fw.gl-inet.cn|http://127.0.0.1:9|g' \
    -e 's|https://downloads.openwrt.org|http://127.0.0.1:9|g' \
    -e 's|https://downloads.immortalwrt.org|http://127.0.0.1:9|g' "$S" > "$T/offline.sh"
sh "$T/offline.sh" --json --from "$T/mt6000" > "$T/o6.json" 2>/dev/null
[ $? -eq 0 ] && ok "源不可达 rc=0（不挂起）" || no "源不可达非 0"
got=$(python3 -c "import json;d=json.load(open('$T/o6.json'));print(d['OWRT_LATEST']+d['IMWRT_LATEST']+d['GL_VERSION'])")
[ -z "$got" ] && ok "源不可达时源字段为空（未编造）" || no "源不可达却给出数据[$got]"

echo "== 用例 7：稳定性（连续 3 次） =="
i=1
while [ $i -le 3 ]; do
    s=$(date +%s%N)
    sh "$S" --from "$T/mt6000" > "$T/r$i.txt" 2>/dev/null
    e=$(date +%s%N)
    echo "  第 $i 次: $(((e - s) / 1000000)) ms  输出 $(grep -c . "$T/r$i.txt") 行"
    i=$((i + 1))
done
same=$(cat "$T/r1.txt" "$T/r2.txt" "$T/r3.txt" | sort -u | wc -l)
[ "$same" -eq 10 ] && ok "3 次结果一致（10 字段无抖动）" || no "3 次结果不一致（sort -u 后 $same 行）"

echo
echo "== 汇总: PASS=$PASS FAIL=$FAIL =="
[ "$FAIL" -eq 0 ]
