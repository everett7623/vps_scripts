#!/bin/bash
# ==============================================================================
# Script: tests/validate_network_test_resilience.sh
# Purpose: Regression checks for network_test Issue #2 hardening.
# ==============================================================================

set -euo pipefail

SCRIPT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
REPO_ROOT_DEFAULT=$(cd "${SCRIPT_DIR}/.." && pwd)
REPO_ROOT="${REPO_ROOT_OVERRIDE:-${REPO_ROOT_DEFAULT}}"
NETWORK_DIR="${REPO_ROOT}/scripts/network_test"
COMMON_LIB="${REPO_ROOT}/lib/common_functions.sh"

FILES=(
    "scripts/network_test/backhaul_route_test.sh"
    "scripts/network_test/bandwidth_test.sh"
    "scripts/network_test/ip_quality_test.sh"
    "scripts/network_test/network_quality_test.sh"
    "scripts/network_test/streaming_unlock_test.sh"
)

fail() {
    echo "$1" >&2
    exit 1
}

grep -Fq 'init_script_dirs()' "${COMMON_LIB}" || fail "Missing init_script_dirs() in common_functions.sh"
grep -Fq 'run_soft()' "${COMMON_LIB}" || fail "Missing run_soft() in common_functions.sh"
grep -Eq 'export -f safe_mkdir .*init_script_dirs .*run_soft' "${COMMON_LIB}" || fail "init_script_dirs/run_soft not exported"

for relative_path in "${FILES[@]}"; do
    target="${REPO_ROOT}/${relative_path}"
    [ -f "${target}" ] || fail "Missing file: ${relative_path}"
    bash -n "${target}"

    if grep -Eq '\[ ! -d .* \] && mkdir' "${target}"; then
        fail "${relative_path} still uses set -e unsafe [ ! -d ] && mkdir"
    fi

    if ! grep -Eq 'init_script_dirs' "${target}"; then
        fail "${relative_path} does not call init_script_dirs"
    fi
done

BACKHAUL="${NETWORK_DIR}/backhaul_route_test.sh"
grep -Fq 'while [ $# -gt 0 ]' "${BACKHAUL}" || fail "backhaul_route_test.sh missing safe CLI while-loop"
if grep -Eq 'if \[ -n "\$1" \]' "${BACKHAUL}"; then
    fail "backhaul_route_test.sh still reads unbound \$1"
fi

BANDWIDTH="${NETWORK_DIR}/bandwidth_test.sh"
grep -Fq '单点失败不终止整轮测试' "${BANDWIDTH}" || fail "bandwidth_test.sh missing soft-fail comment for speedtest"
# Soft-fail calls at menu / CLI entry points
grep -Fq 'run_speedtest_single "$id" "$name" || true' "${BANDWIDTH}" || fail "bandwidth_test.sh missing || true around speedtest calls"
# Function body must return 0 after logging node failure
awk '/^run_speedtest_single\(\)/,/^}/ { if ($0 ~ /return 1/) bad=1 } END { exit bad ? 1 : 0 }' "${BANDWIDTH}" \
    || fail "bandwidth_test.sh run_speedtest_single still returns 1"
grep -Fq -- '--skip-install' "${BANDWIDTH}" || fail "bandwidth_test.sh missing --skip-install"
grep -Fq '7f454c46' "${BANDWIDTH}" || fail "bandwidth_test.sh missing Speedtest ELF magic check"
grep -Fq 'Speedtest CLI 下载内容不是 ELF 二进制' "${BANDWIDTH}" \
    || fail "bandwidth_test.sh missing Speedtest non-ELF warning"
if grep -Eq 'mv "\$TEMP_DIR/speedtest" /usr/local/bin/' "${BANDWIDTH}"; then
    fail "bandwidth_test.sh still installs Speedtest CLI without an ELF magic check"
fi
grep -Fq -- '--skip-install' "${BACKHAUL}" || fail "backhaul_route_test.sh missing --skip-install"
grep -Fq -- '--skip-install' "${NETWORK_DIR}/network_quality_test.sh" \
    || fail "network_quality_test.sh missing --skip-install"

IP_QUALITY="${NETWORK_DIR}/ip_quality_test.sh"
grep -Fq 'local arg1="${1:-}"' "${IP_QUALITY}" || fail "ip_quality_test.sh missing arg1=\${1:-} guard"

STREAMING="${NETWORK_DIR}/streaming_unlock_test.sh"
# get_ip_location must not abort the script on missing public IP
if grep -A3 '无法获取公网IP' "${STREAMING}" | grep -Fq 'return 1'; then
    fail "streaming_unlock_test.sh get_ip_location still returns 1"
fi

# config/vps_scripts.conf must not clobber a caller's mktemp TEMP_DIR
grep -Fq 'TEMP_DIR="${TEMP_DIR:-/tmp/vps_scripts_cache}"' "${REPO_ROOT}/config/vps_scripts.conf" \
    || fail "vps_scripts.conf still overwrites caller TEMP_DIR unconditionally"

# TEMP_DIR must be created after sourcing CONFIG_FILE, and cleanup() must not return 1
for rel in \
    "scripts/network_test/bandwidth_test.sh" \
    "scripts/network_test/ip_quality_test.sh" \
    "scripts/network_test/network_quality_test.sh" \
    "scripts/network_test/streaming_unlock_test.sh"; do
    t="${REPO_ROOT}/${rel}"
    cfg_line=$(grep -n 'source "$CONFIG_FILE"' "${t}" | head -n 1 | cut -d: -f1)
    tmp_line=$(grep -n 'TEMP_DIR=$(mktemp -d' "${t}" | head -n 1 | cut -d: -f1)
    if [ -z "${cfg_line}" ] || [ -z "${tmp_line}" ] || [ "${tmp_line}" -le "${cfg_line}" ]; then
        fail "${rel} creates TEMP_DIR before sourcing CONFIG_FILE"
    fi
    if grep -Eq '\[ -d "\$\{TEMP_DIR:-\}" \] && rm -rf' "${t}"; then
        fail "${rel} cleanup() still uses set -e unsafe [ -d ] && rm"
    fi
done

# Behavioral smoke: init_script_dirs falls back when preferred cannot be created
# shellcheck source=/dev/null
source "${COMMON_LIB}"
TEST_ROOT=$(mktemp -d "/tmp/vps-net-resilience.XXXXXX")
cleanup() { rm -rf -- "${TEST_ROOT}"; }
trap cleanup EXIT

# Behavioral mock: streaming_unlock_test.sh --basic exits 0 with accurate counts
STUB_BIN="${TEST_ROOT}/bin"
STREAM_LOGS="${TEST_ROOT}/stream_logs"
STREAM_OUT="${TEST_ROOT}/stream_out.txt"
mkdir -p "${STUB_BIN}" "${STREAM_LOGS}"
cat > "${STUB_BIN}/curl" <<'STUB'
#!/bin/bash
hdr=""; out=""; fmt=""; url=""
while [ "$#" -gt 0 ]; do
    case "$1" in
        -D) hdr="$2"; shift 2 ;;
        -o) out="$2"; shift 2 ;;
        -w) fmt="$2"; shift 2 ;;
        -H|-A|--connect-timeout|--max-time) shift 2 ;;
        -*) shift ;;
        *) url="$1"; shift ;;
    esac
done
write_body() {
    if [ -n "${out}" ] && [ "${out}" != "/dev/null" ]; then
        printf '%s\n' "$1" > "${out}"
    elif [ -z "${out}" ]; then
        printf '%s\n' "$1"
    fi
}
case "${url}" in
    *api.ip.sb/ip*)
        write_body "203.0.113.10"
        ;;
    *ip-api.com/json/*)
        write_body '{"country":"United States","countryCode":"US","regionName":"California","city":"San Jose","isp":"Example ISP"}'
        ;;
    *netflix.com/title/80018499*)
        [ -n "${hdr}" ] && printf 'HTTP/1.1 200 OK\r\nX-Originating-URL: http://www.netflix.com/title/80018499\r\n' > "${hdr}"
        write_body '{"country":"US"}'
        printf '%s' "${fmt//\%\{http_code\}/200}"
        ;;
    *netflix.com/title/70143836*)
        code="${MOCK_NF_LIC_CODE:-200}"
        printf '%s' "${fmt//\%\{http_code\}/${code}}"
        ;;
    *youtube.com/premium*)
        if [ "${MOCK_YT_BLOCKED:-0}" = "1" ]; then
            write_body '"GL":"RU" Premium is not available in your country'
        else
            write_body '"GL":"US" YouTube Premium'
        fi
        printf '%s' "${fmt//\%\{http_code\}/200}"
        ;;
    *disneyplus.com*)
        code="${MOCK_DP_CODE:-200}"
        [ -n "${hdr}" ] && printf 'HTTP/1.1 %s OK\r\nphysical-location: US\r\n' "${code}" > "${hdr}"
        res="${fmt//\%\{http_code\}/${code}}"
        printf '%s' "${res//\%\{url_effective\}/https://www.disneyplus.com/}"
        ;;
    *open.spotify.com*)
        write_body '{"market":"US"}'
        printf '%s' "${fmt//\%\{http_code\}/200}"
        ;;
    *)
        printf '%s' "${fmt//\%\{http_code\}/200}"
        ;;
esac
exit 0
STUB
chmod +x "${STUB_BIN}/curl"

# Case 1: all 4 basic services unlocked
PATH="${STUB_BIN}:${PATH}" VPS_LOG_DIR="${STREAM_LOGS}" \
    bash "${STREAMING}" --basic </dev/null >"${STREAM_OUT}" 2>&1 \
    || fail "streaming_unlock_test.sh --basic exited non-zero (full-unlock case)"
if grep -Fq 'No such file or directory' "${STREAM_OUT}"; then
    fail "streaming_unlock_test.sh hit missing TEMP_DIR path"
fi
grep -Fq '测试服务总数: 4' "${STREAM_OUT}" || fail "streaming summary missing total=4"
grep -Fq '完全解锁: 4' "${STREAM_OUT}" || fail "streaming summary missing unlocked=4"
grep -Fq '不支持: 0' "${STREAM_OUT}" || fail "streaming summary missing blocked=0"
grep -Fq '解锁率: 100%' "${STREAM_OUT}" || fail "streaming summary missing 100% rate"

# Case 2: mixed results (1 unlocked, 1 partial, 2 blocked)
PATH="${STUB_BIN}:${PATH}" VPS_LOG_DIR="${STREAM_LOGS}" \
MOCK_NF_LIC_CODE=404 MOCK_YT_BLOCKED=1 MOCK_DP_CODE=403 \
    bash "${STREAMING}" --basic </dev/null >"${STREAM_OUT}" 2>&1 \
    || fail "streaming_unlock_test.sh --basic exited non-zero (mixed case)"
grep -Fq '测试服务总数: 4' "${STREAM_OUT}" || fail "streaming mixed summary missing total=4"
grep -Fq '完全解锁: 1' "${STREAM_OUT}" || fail "streaming mixed summary missing unlocked=1"
grep -Fq '部分解锁: 1' "${STREAM_OUT}" || fail "streaming mixed summary missing partial=1"
grep -Fq '不支持: 2' "${STREAM_OUT}" || fail "streaming mixed summary missing blocked=2"
grep -Fq '解锁率: 25%' "${STREAM_OUT}" || fail "streaming mixed summary missing 25% rate"

# Preferred path is under a regular file so mkdir must fail → fallback
touch "${TEST_ROOT}/blocker"
export VPS_LOG_DIR="${TEST_ROOT}/blocker/nested_logs"
init_script_dirs "resilience_smoke" "testrun"
case "${LOG_DIR}" in
    "${TEST_ROOT}/blocker"/*) fail "init_script_dirs used blocked preferred dir" ;;
esac
[ -d "${REPORT_DIR}" ] || fail "REPORT_DIR not created"
[ -f "${LOG_FILE}" ] || fail "LOG_FILE not created"

# Preferred writable path is used when available
export VPS_LOG_DIR="${TEST_ROOT}/writable"
mkdir -p "${VPS_LOG_DIR}"
init_script_dirs "resilience_ok" "testrun2"
[ "${LOG_DIR}" = "${TEST_ROOT}/writable" ] || fail "init_script_dirs did not prefer writable VPS_LOG_DIR"

echo "Network test resilience checks are valid."
