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
grep -Fq 'print_title "检测 VPS 网络环境"' "${BANDWIDTH}" \
    || fail "bandwidth_test.sh should use print_title for network env detection to avoid stacked banners"
grep -Fq -- '--accept-license --accept-gdpr' "${BANDWIDTH}" \
    || fail "bandwidth_test.sh missing non-interactive speedtest EULA flags"
grep -Fq 'https://api.ip.sb/geoip' "${BANDWIDTH}" \
    || fail "bandwidth_test.sh missing GeoIP fallback source"
if grep -Fq 'grep -oP' "${BANDWIDTH}"; then
    fail "bandwidth_test.sh still uses non-POSIX grep -oP"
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

# Behavioral mock: bandwidth_test.sh (--quick + GeoIP fallback + EULA flags + zero-Mbps resilience)
BW_BIN="${TEST_ROOT}/bw_bin"
BW_LOGS="${TEST_ROOT}/bw_logs"
BW_OUT="${TEST_ROOT}/bw_out.txt"
BW_COUNT="${TEST_ROOT}/bw_speedtest_calls.log"
mkdir -p "${BW_BIN}" "${BW_LOGS}"

cat > "${BW_BIN}/ping" <<'STUB'
#!/bin/bash
exit 1
STUB

cat > "${BW_BIN}/curl" <<'STUB'
#!/bin/bash
fmt=""; url=""
while [ "$#" -gt 0 ]; do
    case "$1" in
        -o|-w|--connect-timeout|--max-time|-H|-A|-r)
            [ "$1" = "-w" ] && fmt="$2"
            shift 2
            ;;
        -*) shift ;;
        *) url="$1"; shift ;;
    esac
done
case "${url}" in
    *ipapi.co/json/*)
        # Simulate datacenter rate limit so fallback must engage
        printf '%s\n' '{"error":true,"reason":"RateLimited"}'
        exit 0
        ;;
    *api.ip.sb/geoip*)
        printf '%s\n' '{"country":"United States","country_code":"US","organization":"Mock Cloud ISP"}'
        exit 0
        ;;
    https://speed.cloudflare.com/*|https://proof.ovh.net/*|https://*.vultr.com/*)
        if [ "${MOCK_CDN_FAIL:-0}" = "1" ]; then
            printf '000 0 0'
            exit 28
        fi
        res="${fmt//\%\{http_code\}/200}"
        res="${res//\%\{size_download\}/10000000}"
        res="${res//\%\{speed_download\}/12500000}"
        printf '%s' "${res}"
        exit 0
        ;;
    *)
        # Fail loudly if a broken URL like "https" was passed due to bad IFS splitting
        exit 6
        ;;
esac
STUB

cat > "${BW_BIN}/speedtest" <<'STUB'
#!/bin/bash
for arg in "$@"; do
    if [ "$arg" = "--version" ]; then
        echo "Speedtest by Ookla 1.2.0"
        exit 0
    fi
done
has_license=0
has_gdpr=0
for arg in "$@"; do
    [ "$arg" = "--accept-license" ] && has_license=1
    [ "$arg" = "--accept-gdpr" ] && has_gdpr=1
done
if [ "${has_license}" -ne 1 ] || [ "${has_gdpr}" -ne 1 ]; then
    echo "missing EULA flags" >&2
    exit 99
fi
printf '%s\n' "$*" >> "${BW_COUNT_FILE}"
if [ "${MOCK_ST_FAIL:-0}" = "1" ]; then
    exit 1
fi
printf '%s\n' '{"type":"result","ping":{"jitter":0.4,"latency":12.34},"download":{"bandwidth":62500000},"upload":{"bandwidth":31250000},"server":{"id":1234,"location":"San Jose"}}'
exit 0
STUB
chmod +x "${BW_BIN}/ping" "${BW_BIN}/curl" "${BW_BIN}/speedtest"

# Case A: GeoIP fallback + 5-node quick limit + Ookla JSON + CDN parsing
: > "${BW_COUNT}"
PATH="${BW_BIN}:${PATH}" VPS_LOG_DIR="${BW_LOGS}" BW_COUNT_FILE="${BW_COUNT}" \
    bash "${BANDWIDTH}" --quick --skip-install </dev/null >"${BW_OUT}" 2>&1 \
    || fail "bandwidth_test.sh --quick --skip-install exited non-zero"
grep -Fq 'United States (US)' "${BW_OUT}" || fail "bandwidth_test.sh GeoIP fallback country missing"
grep -Fq 'Mock Cloud ISP' "${BW_OUT}" || fail "bandwidth_test.sh GeoIP fallback ISP missing"
grep -Fq '500.00 Mbps' "${BW_OUT}" || fail "bandwidth_test.sh Ookla download Mbps missing"
grep -Fq '250.00 Mbps' "${BW_OUT}" || fail "bandwidth_test.sh Ookla upload Mbps missing"
grep -Fq 'Cloudflare Global' "${BW_OUT}" || fail "bandwidth_test.sh CDN test output missing"
grep -Fq '100.00 Mbps' "${BW_OUT}" || fail "bandwidth_test.sh CDN speed parsing missing"
bw_calls=$(wc -l < "${BW_COUNT}" | tr -d ' ')
[ "${bw_calls}" -eq 5 ] || fail "bandwidth_test.sh --quick ran ${bw_calls} speedtest calls (expected 5)"

# Case B: All speedtests & CDNs fail -> generate_summary must still exit 0
: > "${BW_COUNT}"
PATH="${BW_BIN}:${PATH}" VPS_LOG_DIR="${BW_LOGS}" BW_COUNT_FILE="${BW_COUNT}" \
MOCK_ST_FAIL=1 MOCK_CDN_FAIL=1 \
    bash "${BANDWIDTH}" --quick --skip-install </dev/null >"${BW_OUT}" 2>&1 \
    || fail "bandwidth_test.sh --quick failed when all endpoints timed out"
grep -Fq '暂无有效测速数据' "${BW_OUT}" || fail "bandwidth_test.sh summary missing empty-data notice"

# Case C: Interactive menu exits cleanly on EOF
PATH="${BW_BIN}:${PATH}" VPS_LOG_DIR="${BW_LOGS}" BW_COUNT_FILE="${BW_COUNT}" \
    bash "${BANDWIDTH}" --skip-install </dev/null >"${BW_OUT}" 2>&1 \
    || fail "bandwidth_test.sh interactive menu did not exit cleanly on EOF"

# Behavioral mock: ip_quality_test.sh (GeoIP + DNSBL hit + open port + Tor + EOF menu)
IPQ_BIN="${TEST_ROOT}/ipq_bin"
IPQ_LOGS="${TEST_ROOT}/ipq_logs"
IPQ_OUT="${TEST_ROOT}/ipq_out.txt"
mkdir -p "${IPQ_BIN}" "${IPQ_LOGS}"

cat > "${IPQ_BIN}/curl" <<'STUB'
#!/bin/bash
url=""
for a in "$@"; do
    case "$a" in
        http://*|https://*) url="$a" ;;
    esac
done
case "${url}" in
    *api.ip.sb/ip*) printf '203.0.113.42\n' ;;
    *api.ip.sb/geoip/*) printf '%s\n' '{"country":"United States","region":"California","city":"San Jose","isp":"Example Cloud Hosting","organization":"Example Cloud Hosting","asn_organization":"AS64512 Example"}' ;;
    *check.torproject.org/torbulkexitlist*) printf '198.51.100.1\n' ;;
    *) exit 1 ;;
esac
STUB

cat > "${IPQ_BIN}/dig" <<'STUB'
#!/bin/bash
case "$*" in
    *-x\ 203.0.113.42*) printf 'host.example.test.\n' ;;
    *host.example.test*) printf '203.0.113.42\n' ;;
    *zen.spamhaus.org*)
        case "$*" in
            *TXT*) printf '"Listed for test"\n' ;;
            *) printf '127.0.0.2\n' ;;
        esac
        ;;
    *) printf '' ;;
esac
exit 0
STUB

cat > "${IPQ_BIN}/whois" <<'STUB'
#!/bin/bash
printf 'OrgName: Example Vultr Cloud\n'
exit 0
STUB

cat > "${IPQ_BIN}/timeout" <<'STUB'
#!/bin/bash
case "$*" in
    */22*) exit 0 ;;
    *whois*) shift; exec "$@" ;;
    *) exit 1 ;;
esac
STUB
chmod +x "${IPQ_BIN}/curl" "${IPQ_BIN}/dig" "${IPQ_BIN}/whois" "${IPQ_BIN}/timeout"

PATH="${IPQ_BIN}:${PATH}" VPS_LOG_DIR="${IPQ_LOGS}" \
    bash "${IP_QUALITY}" 203.0.113.42 </dev/null >"${IPQ_OUT}" 2>&1 \
    || fail "ip_quality_test.sh 203.0.113.42 exited non-zero"
sed 's/\x1b\[[0-9;]*m//g' "${IPQ_OUT}" > "${IPQ_OUT}.plain"
grep -Fq '数据中心IP' "${IPQ_OUT}.plain" || fail "ip_quality_test.sh missing datacenter IP classification"
grep -Fq '命中: 1' "${IPQ_OUT}.plain" || fail "ip_quality_test.sh missing expected DNSBL hit count"
grep -Fq '发现 1 个开放端口' "${IPQ_OUT}.plain" || fail "ip_quality_test.sh missing expected open port count"
grep -Fq '风险评分:' "${IPQ_OUT}.plain" || fail "ip_quality_test.sh missing risk score"

PATH="${IPQ_BIN}:${PATH}" VPS_LOG_DIR="${IPQ_LOGS}" \
    bash "${IP_QUALITY}" </dev/null >"${IPQ_OUT}" 2>&1 \
    || fail "ip_quality_test.sh interactive menu did not exit cleanly on EOF"

# Behavioral mock: network_quality_test.sh (--basic with empty public_ip + accurate avg latency score + EOF menu)
NQ_BIN="${TEST_ROOT}/nq_bin"
NQ_LOGS="${TEST_ROOT}/nq_logs"
NQ_OUT="${TEST_ROOT}/nq_out.txt"
mkdir -p "${NQ_BIN}" "${NQ_LOGS}"

cat > "${NQ_BIN}/curl" <<'STUB'
#!/bin/bash
# Return empty to verify unbound $country regression stays fixed
exit 1
STUB

cat > "${NQ_BIN}/ping" <<'STUB'
#!/bin/bash
printf '6 packets transmitted, 6 received, 0%% packet loss, time 100ms\n'
printf 'rtt min/avg/max/mdev = 10.0/20.0/30.0/2.0 ms\n'
exit 0
STUB

cat > "${NQ_BIN}/dig" <<'STUB'
#!/bin/bash
printf ';; Query time: 15 msec\n'
printf '93.184.216.34\n'
exit 0
STUB

cat > "${NQ_BIN}/timeout" <<'STUB'
#!/bin/bash
exit 0
STUB
chmod +x "${NQ_BIN}/curl" "${NQ_BIN}/ping" "${NQ_BIN}/dig" "${NQ_BIN}/timeout"

NQ_SCRIPT="${NETWORK_DIR}/network_quality_test.sh"
PATH="${NQ_BIN}:${PATH}" VPS_LOG_DIR="${NQ_LOGS}" \
    bash "${NQ_SCRIPT}" --basic --skip-install </dev/null >"${NQ_OUT}" 2>&1 \
    || fail "network_quality_test.sh --basic --skip-install exited non-zero"
sed 's/\x1b\[[0-9;]*m//g' "${NQ_OUT}" > "${NQ_OUT}.plain"
grep -Fq '平均延迟: 20.00 ms' "${NQ_OUT}.plain" || fail "network_quality_test.sh avg latency scoring broken"
grep -Fq '综合评分: 100/100' "${NQ_OUT}.plain" || fail "network_quality_test.sh expected 100/100 score"
grep -Fq '平均响应: ' "${NQ_OUT}.plain" || fail "network_quality_test.sh DNS response summary missing"

PATH="${NQ_BIN}:${PATH}" VPS_LOG_DIR="${NQ_LOGS}" \
    bash "${NQ_SCRIPT}" --skip-install </dev/null >"${NQ_OUT}" 2>&1 \
    || fail "network_quality_test.sh interactive menu did not exit cleanly on EOF"

# Behavioral mock: backhaul_route_test.sh (--fast runs without root + POSIX ping/GeoIP + EOF menu)
BH_LOGS="${TEST_ROOT}/bh_logs"
BH_OUT="${TEST_ROOT}/bh_out.txt"
mkdir -p "${BH_LOGS}"
PATH="${NQ_BIN}:${PATH}" VPS_LOG_DIR="${BH_LOGS}" \
    bash "${BACKHAUL}" --fast --skip-install </dev/null >"${BH_OUT}" 2>&1 \
    || fail "backhaul_route_test.sh --fast --skip-install exited non-zero"
grep -Fq '北京电信' "${BH_OUT}" || fail "backhaul_route_test.sh --fast missing CN target output"
grep -Fq '20.0ms' "${BH_OUT}" || fail "backhaul_route_test.sh --fast missing parsed ping latency"

PATH="${NQ_BIN}:${PATH}" VPS_LOG_DIR="${BH_LOGS}" \
    bash "${BACKHAUL}" --skip-install </dev/null >"${BH_OUT}" 2>&1 \
    || fail "backhaul_route_test.sh interactive menu did not exit cleanly on EOF"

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
