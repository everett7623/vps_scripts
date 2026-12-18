#!/bin/bash
set -euo pipefail

#==============================================================================
# 脚本名称: streaming_unlock_test.sh
# 描述: VPS流媒体解锁测试脚本 - 测试Netflix、Disney+、YouTube等流媒体服务解锁情况
# 作者: everettlabs
# 路径: vps_scripts/scripts/network_test/streaming_unlock_test.sh
# 使用方法: bash streaming_unlock_test.sh [选项]
# 选项: --basic (基础测试) --full (完整测试) --region (地区检测)
# 更新日期: 2026-12-19
#==============================================================================

# 颜色定义
RED='\033[1;91m'
GREEN='\033[1;92m'
YELLOW='\033[1;93m'
BLUE='\033[1;94m'
PURPLE='\033[1;95m'
CYAN='\033[1;96m'
WHITE='\033[1;97m'
NC='\033[0m' # No Color

# 配置变量
CURRENT_TIME=$(date +%Y%m%d_%H%M%S)
SCRIPT_PATH=$(readlink -f "$0" 2>/dev/null || echo "$0")
SCRIPT_DIR=$(dirname "$SCRIPT_PATH")
PROJECT_ROOT=$(dirname "$(dirname "$SCRIPT_DIR")")
LIB_FILE="$PROJECT_ROOT/lib/common_functions.sh"
CONFIG_FILE="$PROJECT_ROOT/config/vps_scripts.conf"

if [ -f "$LIB_FILE" ]; then
    # shellcheck source=/dev/null
    source "$LIB_FILE"
    if [ -f "$CONFIG_FILE" ]; then
        # shellcheck source=/dev/null
        source "$CONFIG_FILE"
    fi
else
    safe_mkdir() { local dir="${1}"; [ -d "${dir}" ] || mkdir -p -- "${dir}"; }
    init_script_dirs() {
        local script_name="${1:-vps_script}"
        local stamp="${2:-$(date +%Y%m%d_%H%M%S)}"
        local preferred="${VPS_LOG_DIR:-/var/log/vps_scripts}"
        local fallback="${TMPDIR:-/tmp}/vps_scripts_$(id -u 2>/dev/null || echo nobody)"
        local base=""
        if safe_mkdir "${preferred}" 2>/dev/null && [ -w "${preferred}" ]; then
            base="${preferred}"
        else
            base="${fallback}"
            safe_mkdir "${base}" || return 1
        fi
        LOG_DIR="${base}"
        REPORT_DIR="${base}/reports"
        safe_mkdir "${REPORT_DIR}" || return 1
        LOG_FILE="${LOG_DIR}/${script_name}_${stamp}.log"
        REPORT_FILE="${REPORT_DIR}/${script_name}_report_${stamp}.txt"
        : > "${LOG_FILE}" || true
        : > "${REPORT_FILE}" || true
    }
fi

# 临时目录在加载配置后创建，避免被配置默认值覆盖
TEMP_DIR=$(mktemp -d "/tmp/streaming_test.XXXXXX") || { echo "Failed to create temp dir" >&2; exit 1; }

# 测试模式
BASIC_MODE=false
FULL_MODE=false
REGION_CHECK=false

# 统计计数（避免正则反解析报告导致的计数错漏与除零风险）
TOTAL_SERVICES=0
UNLOCKED_SERVICES=0
PARTIAL_SERVICES=0
BLOCKED_SERVICES=0
UNKNOWN_SERVICES=0
REPORT_BODY_FILE=""

# User-Agent
UA_BROWSER="Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36"

# 创建目录（可写路径回退，避免 set -e / 非 root 崩溃）
create_directories() {
    init_script_dirs "streaming_unlock" "${CURRENT_TIME}"
    REPORT_BODY_FILE="${TEMP_DIR}/report_body.txt"
    : > "${REPORT_BODY_FILE}"
}

# 清理（显式 return 0，避免 EXIT trap 触发非零退出码）
cleanup() {
    if [ -n "${TEMP_DIR:-}" ] && [ -d "${TEMP_DIR}" ]; then
        rm -rf -- "$TEMP_DIR"
    fi
    return 0
}

trap cleanup EXIT

clear_screen_safe() {
    if [ -t 1 ] && [ -n "${TERM:-}" ] && [ "${TERM}" != "dumb" ] && command -v clear >/dev/null 2>&1; then
        clear || true
    fi
}

# 日志记录
log() {
    if [ -n "${LOG_FILE:-}" ]; then
        echo "[$(date '+%Y-%m-%d %H:%M:%S')] $1" >> "$LOG_FILE" 2>/dev/null || true
    fi
}

# 打印消息
print_msg() {
    local color="$1"
    local msg="$2"
    echo -e "${color}${msg}${NC}"
    log "$msg"
}

# POSIX 兼容 JSON 字符串/数字提取（不依赖 GNU grep -P）
extract_json_string() {
    local key="$1"
    local content="$2"
    printf '%s' "${content}" \
        | sed -n "s/.*\"${key}\"[[:space:]]*:[[:space:]]*\"\([^\"]*\)\".*/\1/p" \
        | head -n 1 || true
}

extract_json_number() {
    local key="$1"
    local content="$2"
    printf '%s' "${content}" \
        | sed -n "s/.*\"${key}\"[[:space:]]*:[[:space:]]*\([0-9][0-9]*\).*/\1/p" \
        | head -n 1 || true
}

reset_report_state() {
    TOTAL_SERVICES=0
    UNLOCKED_SERVICES=0
    PARTIAL_SERVICES=0
    BLOCKED_SERVICES=0
    UNKNOWN_SERVICES=0
    {
        echo "========== 流媒体解锁测试 =========="
        echo "开始时间: $(date '+%Y-%m-%d %H:%M:%S')"
        echo ""
    } > "${REPORT_BODY_FILE}"
}

record_service_result() {
    local service_name="$1"
    local category="$2"
    local status_text="$3"
    local region="${4:-}"
    local detail="${5:-}"

    TOTAL_SERVICES=$((TOTAL_SERVICES + 1))
    case "${category}" in
        unlocked) UNLOCKED_SERVICES=$((UNLOCKED_SERVICES + 1)) ;;
        partial)  PARTIAL_SERVICES=$((PARTIAL_SERVICES + 1)) ;;
        blocked)  BLOCKED_SERVICES=$((BLOCKED_SERVICES + 1)) ;;
        *)        UNKNOWN_SERVICES=$((UNKNOWN_SERVICES + 1)) ;;
    esac

    {
        echo "${service_name}:"
        echo "  状态: ${status_text}"
        if [ -n "${region}" ]; then
            echo "  地区: ${region}"
        fi
        if [ -n "${detail}" ]; then
            echo "  说明: ${detail}"
        fi
        echo ""
    } >> "${REPORT_BODY_FILE}"
}

# 获取IP信息
get_ip_location() {
    print_msg "$BLUE" "========== IP地理位置信息 =========="

    local public_ip=""
    public_ip=$(curl -s -4 --connect-timeout 5 --max-time 8 https://api.ip.sb/ip 2>/dev/null || true)
    if [ -z "${public_ip}" ]; then
        public_ip=$(curl -s -4 --connect-timeout 5 --max-time 8 https://ip.sb 2>/dev/null || true)
    fi

    if [ -z "${public_ip}" ]; then
        print_msg "$RED" "无法获取公网IP"
        return 0
    fi

    local ip_info=""
    ip_info=$(curl -s --connect-timeout 5 --max-time 8 "http://ip-api.com/json/${public_ip}?fields=country,countryCode,regionName,city,isp,as" 2>/dev/null || true)

    if [ -n "${ip_info}" ]; then
        local country=""
        local country_code=""
        local region=""
        local city=""
        local isp=""

        country=$(extract_json_string "country" "${ip_info}")
        country_code=$(extract_json_string "countryCode" "${ip_info}")
        region=$(extract_json_string "regionName" "${ip_info}")
        city=$(extract_json_string "city" "${ip_info}")
        isp=$(extract_json_string "isp" "${ip_info}")

        echo -e "${CYAN}IP地址:${NC} ${public_ip}"
        echo -e "${CYAN}位置:${NC} ${country:-未知} (${country_code:-未知}) - ${region:-未知} - ${city:-未知}"
        echo -e "${CYAN}ISP:${NC} ${isp:-未知}"
        echo ""

        if [ -d "${TEMP_DIR}" ]; then
            printf '%s\n' "${country_code}" > "${TEMP_DIR}/country_code"
        fi

        {
            echo "========== IP信息 =========="
            echo "IP: ${public_ip}"
            echo "位置: ${country:-未知} - ${region:-未知} - ${city:-未知}"
            echo "ISP: ${isp:-未知}"
            echo ""
        } >> "${REPORT_BODY_FILE}"
    else
        echo -e "${CYAN}IP地址:${NC} ${public_ip}"
        echo -e "${YELLOW}地理位置查询超时，继续执行流媒体测试。${NC}"
        echo ""
    fi
}

# Netflix测试
test_netflix() {
    print_msg "$BLUE" "\n========== Netflix 测试 =========="

    local orig_hdr="${TEMP_DIR}/nf_orig.hdr"
    local orig_body="${TEMP_DIR}/nf_orig.body"
    local orig_code=""
    local lic_code=""
    local region=""

    orig_code=$(curl -sSL --connect-timeout 5 --max-time 10 \
        -H "User-Agent: ${UA_BROWSER}" \
        -D "${orig_hdr}" -o "${orig_body}" -w '%{http_code}' \
        "https://www.netflix.com/title/80018499" 2>/dev/null || echo "000")

    if [ "${orig_code}" = "000" ]; then
        print_msg "$YELLOW" "Netflix: 连接超时或网络不可达"
        record_service_result "Netflix" "unknown" "连接超时"
        return 0
    fi

    if [ "${orig_code}" = "403" ] || grep -qiE "Not Available|NSEZ-403|不可用" "${orig_body}" 2>/dev/null; then
        print_msg "$RED" "Netflix: 不支持 ✗ (HTTP ${orig_code})"
        record_service_result "Netflix" "blocked" "不支持" "" "HTTP ${orig_code}"
        return 0
    fi

    # 优先从 X-Originating-URL 或页面 JSON 中解析地区
    local orig_url=""
    orig_url=$(grep -i '^x-originating-url:' "${orig_hdr}" 2>/dev/null | head -n 1 | tr -d '\r' || true)
    if [[ "${orig_url}" =~ netflix\.com/([a-zA-Z]{2})(-[a-zA-Z]+)?/title/ ]]; then
        region=$(printf '%s' "${BASH_REMATCH[1]}" | tr '[:lower:]' '[:upper:]')
    elif [[ "${orig_url}" =~ netflix\.com/title/ ]]; then
        region="US"
    fi
    if [ -z "${region}" ]; then
        region=$(sed -n 's/.*"country"[[:space:]]*:[[:space:]]*"\([A-Z][A-Z]\)".*/\1/p' "${orig_body}" 2>/dev/null | head -n 1 || true)
    fi

    # 测试非自制剧（Breaking Bad: 70143836）
    lic_code=$(curl -sSL --connect-timeout 5 --max-time 10 \
        -H "User-Agent: ${UA_BROWSER}" \
        -o /dev/null -w '%{http_code}' \
        "https://www.netflix.com/title/70143836" 2>/dev/null || echo "000")

    if [ "${orig_code}" = "200" ] && [ "${lic_code}" = "200" ]; then
        print_msg "$GREEN" "Netflix: 完全解锁 ✓ (地区: ${region:-未知})"
        record_service_result "Netflix" "unlocked" "完全解锁" "${region}" "完整剧集"
    elif [ "${orig_code}" = "200" ] && [ "${lic_code}" = "404" ]; then
        print_msg "$YELLOW" "Netflix: 仅解锁自制剧 (地区: ${region:-未知})"
        record_service_result "Netflix" "partial" "仅解锁自制剧" "${region}" "自制剧"
    elif [ "${orig_code}" = "200" ]; then
        print_msg "$YELLOW" "Netflix: 部分解锁 (地区: ${region:-未知})"
        record_service_result "Netflix" "partial" "部分解锁" "${region}" "非自制剧 HTTP ${lic_code}"
    else
        print_msg "$RED" "Netflix: 不支持 ✗ (HTTP ${orig_code})"
        record_service_result "Netflix" "blocked" "不支持" "${region}" "HTTP ${orig_code}"
    fi
}

# YouTube Premium测试
test_youtube() {
    print_msg "$BLUE" "\n========== YouTube Premium 测试 =========="

    local yt_body="${TEMP_DIR}/yt_premium.body"
    local yt_code=""
    local yt_region=""

    yt_code=$(curl -sSL --connect-timeout 5 --max-time 10 \
        -H "User-Agent: ${UA_BROWSER}" \
        -H "Accept-Language: en-US,en;q=0.9" \
        -o "${yt_body}" -w '%{http_code}' \
        "https://www.youtube.com/premium" 2>/dev/null || echo "000")

    if [ "${yt_code}" = "000" ] || [ ! -s "${yt_body}" ]; then
        print_msg "$YELLOW" "YouTube Premium: 连接超时或网络不可达"
        record_service_result "YouTube Premium" "unknown" "连接超时"
        return 0
    fi

    if grep -q "www.google.cn" "${yt_body}" 2>/dev/null; then
        print_msg "$RED" "YouTube Premium: 不支持 (中国大陆) ✗"
        record_service_result "YouTube Premium" "blocked" "不支持 (中国大陆)" "CN"
        return 0
    fi

    yt_region=$(sed -n 's/.*"GL":"\([A-Z][A-Z]\)".*/\1/p' "${yt_body}" 2>/dev/null | head -n 1 || true)
    if [ -z "${yt_region}" ]; then
        yt_region=$(sed -n 's/.*"INNERTUBE_CONTEXT_GL":"\([A-Z][A-Z]\)".*/\1/p' "${yt_body}" 2>/dev/null | head -n 1 || true)
    fi

    if grep -qi "is not available in your country" "${yt_body}" 2>/dev/null; then
        print_msg "$YELLOW" "YouTube Premium: 不支持 Premium (地区: ${yt_region:-未知})"
        record_service_result "YouTube Premium" "blocked" "不支持 Premium" "${yt_region}"
    elif [ "${yt_code}" = "200" ] && grep -q "YouTube Premium" "${yt_body}" 2>/dev/null; then
        print_msg "$GREEN" "YouTube Premium: 支持 ✓ (地区: ${yt_region:-未知})"
        record_service_result "YouTube Premium" "unlocked" "支持" "${yt_region}"
    else
        print_msg "$YELLOW" "YouTube Premium: 状态未知 (HTTP ${yt_code})"
        record_service_result "YouTube Premium" "unknown" "状态未知" "${yt_region}" "HTTP ${yt_code}"
    fi
}

# Disney+测试
test_disney_plus() {
    print_msg "$BLUE" "\n========== Disney+ 测试 =========="

    local dp_hdr="${TEMP_DIR}/disney.hdr"
    local dp_meta=""
    local dp_code=""
    local dp_url=""
    local region=""

    dp_meta=$(curl -sSLI --connect-timeout 5 --max-time 10 \
        -H "User-Agent: ${UA_BROWSER}" \
        -H "Accept-Language: en-US,en;q=0.9" \
        -D "${dp_hdr}" -o /dev/null -w '%{http_code} %{url_effective}' \
        "https://www.disneyplus.com/" 2>/dev/null || echo "000 ")
    dp_code="${dp_meta%% *}"
    dp_url="${dp_meta#* }"

    if [ "${dp_code}" = "000" ]; then
        print_msg "$YELLOW" "Disney+: 连接超时或网络不可达"
        record_service_result "Disney+" "unknown" "连接超时"
        return 0
    fi

    region=$(grep -i '^physical-location:' "${dp_hdr}" 2>/dev/null | tail -n 1 | awk '{print $2}' | tr -d '\r' || true)

    if [[ "${dp_url}" == *unavailable* ]] || [[ "${dp_url}" == *unsupported* ]] || [ "${dp_code}" = "403" ] || [ "${dp_code}" = "451" ]; then
        print_msg "$RED" "Disney+: 不支持 ✗ (HTTP ${dp_code})"
        record_service_result "Disney+" "blocked" "不支持" "${region}" "HTTP ${dp_code}"
    elif [ "${dp_code}" = "200" ] && [ -n "${region}" ]; then
        print_msg "$GREEN" "Disney+: 解锁 ✓ (地区: ${region})"
        record_service_result "Disney+" "unlocked" "解锁" "${region}"
    elif [ "${dp_code}" = "200" ]; then
        print_msg "$YELLOW" "Disney+: 部分解锁（未识别地区）"
        record_service_result "Disney+" "partial" "部分解锁"
    else
        print_msg "$RED" "Disney+: 不支持 ✗ (HTTP ${dp_code})"
        record_service_result "Disney+" "blocked" "不支持" "${region}" "HTTP ${dp_code}"
    fi
}

# Amazon Prime Video测试
test_prime_video() {
    print_msg "$BLUE" "\n========== Amazon Prime Video 测试 =========="

    local pv_body="${TEMP_DIR}/prime_video.body"
    local pv_code=""
    local region=""

    pv_code=$(curl -sSL --connect-timeout 5 --max-time 10 \
        -H "User-Agent: ${UA_BROWSER}" \
        -o "${pv_body}" -w '%{http_code}' \
        "https://www.primevideo.com/" 2>/dev/null || echo "000")

    if [ "${pv_code}" = "000" ] || [ ! -s "${pv_body}" ]; then
        print_msg "$YELLOW" "Prime Video: 连接超时或网络不可达"
        record_service_result "Amazon Prime Video" "unknown" "连接超时"
        return 0
    fi

    region=$(sed -n 's/.*"currentTerritory":"\([A-Z][A-Z]\)".*/\1/p' "${pv_body}" 2>/dev/null | head -n 1 || true)
    if grep -qi "isPrimeVideoAvailable\":false\|not available in your location" "${pv_body}" 2>/dev/null; then
        print_msg "$RED" "Prime Video: 不支持 ✗"
        record_service_result "Amazon Prime Video" "blocked" "不支持" "${region}"
    elif [ -n "${region}" ]; then
        print_msg "$GREEN" "Prime Video: 解锁 ✓ (地区: ${region})"
        record_service_result "Amazon Prime Video" "unlocked" "解锁" "${region}"
    elif [ "${pv_code}" = "200" ]; then
        print_msg "$YELLOW" "Prime Video: 部分解锁（未识别地区）"
        record_service_result "Amazon Prime Video" "partial" "部分解锁"
    else
        print_msg "$RED" "Prime Video: 不支持 ✗ (HTTP ${pv_code})"
        record_service_result "Amazon Prime Video" "blocked" "不支持" "" "HTTP ${pv_code}"
    fi
}

# HBO Max测试
test_hbo_max() {
    print_msg "$BLUE" "\n========== HBO Max 测试 =========="

    local hbo_body="${TEMP_DIR}/hbomax.body"
    local hbo_meta=""
    local hbo_code=""
    local hbo_url=""
    local region=""

    hbo_meta=$(curl -sSL --connect-timeout 5 --max-time 10 \
        -H "User-Agent: ${UA_BROWSER}" \
        -o "${hbo_body}" -w '%{http_code} %{url_effective}' \
        "https://www.hbomax.com/" 2>/dev/null || echo "000 ")
    hbo_code="${hbo_meta%% *}"
    hbo_url="${hbo_meta#* }"

    if [ "${hbo_code}" = "000" ]; then
        print_msg "$YELLOW" "HBO Max: 连接超时或网络不可达"
        record_service_result "HBO Max" "unknown" "连接超时"
        return 0
    fi

    if [[ "${hbo_url}" == *geo-availability* ]] || grep -qiE "not available in your region|geo-availability" "${hbo_body}" 2>/dev/null || [ "${hbo_code}" = "403" ]; then
        print_msg "$RED" "HBO Max: 不支持 ✗"
        record_service_result "HBO Max" "blocked" "不支持"
    elif [ "${hbo_code}" = "200" ]; then
        region=$(sed -n 's/.*"countryCode":"\([A-Z][A-Z]\)".*/\1/p' "${hbo_body}" 2>/dev/null | head -n 1 || true)
        print_msg "$GREEN" "HBO Max: 解锁 ✓ (地区: ${region:-未知})"
        record_service_result "HBO Max" "unlocked" "解锁" "${region}"
    else
        print_msg "$RED" "HBO Max: 不支持 ✗ (HTTP ${hbo_code})"
        record_service_result "HBO Max" "blocked" "不支持" "" "HTTP ${hbo_code}"
    fi
}

# Spotify测试
test_spotify() {
    print_msg "$BLUE" "\n========== Spotify 测试 =========="

    local sp_body="${TEMP_DIR}/spotify.body"
    local sp_code=""
    local region=""

    sp_code=$(curl -sSL --connect-timeout 5 --max-time 10 \
        -H "User-Agent: ${UA_BROWSER}" \
        -H "Accept-Language: en-US,en;q=0.9" \
        -o "${sp_body}" -w '%{http_code}' \
        "https://open.spotify.com/" 2>/dev/null || echo "000")

    if [ "${sp_code}" = "000" ]; then
        print_msg "$YELLOW" "Spotify: 连接超时或网络不可达"
        record_service_result "Spotify" "unknown" "连接超时"
        return 0
    fi

    if [ "${sp_code}" = "403" ] || grep -qiE "errorInvalidCountry|not available in your country" "${sp_body}" 2>/dev/null; then
        print_msg "$RED" "Spotify: 不支持 ✗"
        record_service_result "Spotify" "blocked" "不支持"
    elif [ "${sp_code}" = "200" ]; then
        region=$(sed -n 's/.*"market":"\([A-Z][A-Z]\)".*/\1/p' "${sp_body}" 2>/dev/null | head -n 1 || true)
        if [ -z "${region}" ] && [ -f "${TEMP_DIR}/country_code" ]; then
            region=$(tr -d '[:space:]' < "${TEMP_DIR}/country_code" 2>/dev/null || true)
        fi
        print_msg "$GREEN" "Spotify: 支持 ✓ (地区: ${region:-未知})"
        record_service_result "Spotify" "unlocked" "支持" "${region}"
    else
        print_msg "$YELLOW" "Spotify: 状态未知 (HTTP ${sp_code})"
        record_service_result "Spotify" "unknown" "状态未知" "" "HTTP ${sp_code}"
    fi
}

# BBC iPlayer测试
test_bbc_iplayer() {
    print_msg "$BLUE" "\n========== BBC iPlayer 测试 =========="

    local bbc_body="${TEMP_DIR}/bbc.body"
    local bbc_code=""

    bbc_code=$(curl -sSL --connect-timeout 5 --max-time 10 \
        -H "User-Agent: ${UA_BROWSER}" \
        -o "${bbc_body}" -w '%{http_code}' \
        "https://www.bbc.co.uk/iplayer" 2>/dev/null || echo "000")

    if [ "${bbc_code}" = "000" ]; then
        print_msg "$YELLOW" "BBC iPlayer: 连接超时或网络不可达"
        record_service_result "BBC iPlayer" "unknown" "连接超时"
        return 0
    fi

    if grep -qiE "only works in the UK|available in the UK" "${bbc_body}" 2>/dev/null || [ "${bbc_code}" = "403" ]; then
        print_msg "$RED" "BBC iPlayer: 不支持 (仅限英国) ✗"
        record_service_result "BBC iPlayer" "blocked" "不支持 (仅限英国)"
    elif [ "${bbc_code}" = "200" ] && grep -qi "BBC iPlayer" "${bbc_body}" 2>/dev/null; then
        print_msg "$GREEN" "BBC iPlayer: 解锁 ✓ (英国)"
        record_service_result "BBC iPlayer" "unlocked" "解锁" "GB"
    else
        print_msg "$YELLOW" "BBC iPlayer: 状态未知 (HTTP ${bbc_code})"
        record_service_result "BBC iPlayer" "unknown" "状态未知" "" "HTTP ${bbc_code}"
    fi
}

# 亚洲流媒体测试
test_asian_streaming() {
    print_msg "$BLUE" "\n========== 亚洲流媒体 测试 =========="

    # Bilibili测试
    echo -e "${CYAN}测试 Bilibili...${NC}"
    local bili_response=""
    bili_response=$(curl -sSL --connect-timeout 5 --max-time 10 \
        -H "User-Agent: ${UA_BROWSER}" \
        "https://api.bilibili.com/x/web-interface/zone" 2>/dev/null || true)

    local bili_code=""
    bili_code=$(extract_json_number "country_code" "${bili_response}")
    if [ "${bili_code}" = "86" ]; then
        print_msg "$GREEN" "  Bilibili: 中国大陆解锁 ✓"
        record_service_result "Bilibili" "unlocked" "中国大陆解锁" "CN"
    elif [ "${bili_code}" = "852" ] || [ "${bili_code}" = "853" ] || [ "${bili_code}" = "886" ]; then
        print_msg "$GREEN" "  Bilibili: 港澳台解锁 ✓ (区号: ${bili_code})"
        record_service_result "Bilibili" "unlocked" "港澳台解锁" "${bili_code}"
    elif [ -n "${bili_code}" ]; then
        print_msg "$YELLOW" "  Bilibili: 海外访问受限 (区号: ${bili_code})"
        record_service_result "Bilibili" "partial" "海外访问受限" "${bili_code}"
    else
        print_msg "$RED" "  Bilibili: 不支持或请求失败 ✗"
        record_service_result "Bilibili" "blocked" "不支持"
    fi

    # 爱奇艺测试
    echo -e "${CYAN}测试 爱奇艺...${NC}"
    local iqiyi_body="${TEMP_DIR}/iqiyi.body"
    local iqiyi_code=""
    iqiyi_code=$(curl -sSL --connect-timeout 5 --max-time 10 \
        -H "User-Agent: ${UA_BROWSER}" \
        -o "${iqiyi_body}" -w '%{http_code}' \
        "https://www.iqiyi.com/" 2>/dev/null || echo "000")

    if [ "${iqiyi_code}" = "200" ] && grep -qi "territory\|iqiyi" "${iqiyi_body}" 2>/dev/null; then
        print_msg "$GREEN" "  爱奇艺: 可访问 ✓"
        record_service_result "爱奇艺" "unlocked" "可访问"
    elif [ "${iqiyi_code}" = "000" ]; then
        print_msg "$YELLOW" "  爱奇艺: 连接超时"
        record_service_result "爱奇艺" "unknown" "连接超时"
    else
        print_msg "$RED" "  爱奇艺: 不支持 ✗"
        record_service_result "爱奇艺" "blocked" "不支持"
    fi

    # 腾讯视频测试
    echo -e "${CYAN}测试 腾讯视频...${NC}"
    local qq_body="${TEMP_DIR}/qq_video.body"
    local qq_code=""
    qq_code=$(curl -sSL --connect-timeout 5 --max-time 10 \
        -H "User-Agent: ${UA_BROWSER}" \
        -o "${qq_body}" -w '%{http_code}' \
        "https://v.qq.com/" 2>/dev/null || echo "000")

    if [ "${qq_code}" = "000" ]; then
        print_msg "$YELLOW" "  腾讯视频: 连接超时"
        record_service_result "腾讯视频" "unknown" "连接超时"
    elif [ "${qq_code}" = "200" ] && ! grep -qiE "地区限制|geo_block" "${qq_body}" 2>/dev/null; then
        print_msg "$GREEN" "  腾讯视频: 可访问 ✓"
        record_service_result "腾讯视频" "unlocked" "可访问"
    else
        print_msg "$RED" "  腾讯视频: 不支持 ✗"
        record_service_result "腾讯视频" "blocked" "不支持"
    fi
}

# 游戏平台测试
test_gaming_platforms() {
    print_msg "$BLUE" "\n========== 游戏平台 测试 =========="

    echo -e "${CYAN}测试 Steam...${NC}"
    local steam_hdr="${TEMP_DIR}/steam.hdr"
    local steam_code=""
    local steam_region=""

    steam_code=$(curl -sSLI --connect-timeout 5 --max-time 10 \
        -H "User-Agent: ${UA_BROWSER}" \
        -D "${steam_hdr}" -o /dev/null -w '%{http_code}' \
        "https://store.steampowered.com/" 2>/dev/null || echo "000")

    steam_region=$(sed -n 's/.*steamCountry=\([A-Z][A-Z]\).*/\1/p' "${steam_hdr}" 2>/dev/null | head -n 1 || true)

    if [ "${steam_code}" = "200" ]; then
        print_msg "$GREEN" "  Steam: 可用 ✓ (地区: ${steam_region:-未知})"
        record_service_result "Steam" "unlocked" "可用" "${steam_region}"
    elif [ "${steam_code}" = "000" ]; then
        print_msg "$YELLOW" "  Steam: 连接超时"
        record_service_result "Steam" "unknown" "连接超时"
    else
        print_msg "$RED" "  Steam: 受限 ✗ (HTTP ${steam_code})"
        record_service_result "Steam" "blocked" "受限" "" "HTTP ${steam_code}"
    fi
}

# 生成测试总结
generate_summary() {
    print_msg "$BLUE" "\n========== 流媒体解锁总结 =========="

    local unlock_rate=0
    if [ "${TOTAL_SERVICES}" -gt 0 ]; then
        unlock_rate=$(( (UNLOCKED_SERVICES * 100) / TOTAL_SERVICES ))
    fi

    echo -e "${CYAN}测试统计:${NC}"
    echo -e "  测试服务总数: ${TOTAL_SERVICES}"
    echo -e "  ${GREEN}完全解锁: ${UNLOCKED_SERVICES}${NC}"
    echo -e "  ${YELLOW}部分解锁: ${PARTIAL_SERVICES}${NC}"
    echo -e "  ${RED}不支持: ${BLOCKED_SERVICES}${NC}"
    if [ "${UNKNOWN_SERVICES}" -gt 0 ]; then
        echo -e "  ${YELLOW}超时/未知: ${UNKNOWN_SERVICES}${NC}"
    fi

    echo -e "\n${CYAN}推荐用途:${NC}"
    if [ "${TOTAL_SERVICES}" -eq 0 ]; then
        echo -e "${YELLOW}  ! 本轮未完成有效服务测试${NC}"
    elif [ "${unlock_rate}" -ge 80 ]; then
        echo -e "${GREEN}  ✓ 非常适合作为流媒体服务器${NC}"
        echo -e "${GREEN}  ✓ 支持大部分主流流媒体平台${NC}"
    elif [ "${unlock_rate}" -ge 50 ]; then
        echo -e "${YELLOW}  ⚡ 适合部分流媒体服务${NC}"
        echo -e "${YELLOW}  ⚡ 可能需要配合其他工具使用${NC}"
    else
        echo -e "${RED}  ✗ 不适合作为流媒体服务器${NC}"
        echo -e "${RED}  ✗ 大部分服务受地理限制${NC}"
    fi

    {
        echo ""
        echo "========== 测试总结 =========="
        echo "测试时间: $(date '+%Y-%m-%d %H:%M:%S')"
        echo "测试服务: ${TOTAL_SERVICES}"
        echo "完全解锁: ${UNLOCKED_SERVICES}"
        echo "部分解锁: ${PARTIAL_SERVICES}"
        echo "不支持: ${BLOCKED_SERVICES}"
        echo "超时/未知: ${UNKNOWN_SERVICES}"
        echo "解锁率: ${unlock_rate}%"
    } >> "${REPORT_BODY_FILE}"
}

# 生成详细报告
generate_detailed_report() {
    print_msg "$BLUE" "\n生成详细报告..."

    {
        echo "=========================================="
        echo "       流媒体解锁测试报告"
        echo "=========================================="
        echo "测试时间: $(date '+%Y-%m-%d %H:%M:%S')"
        echo "测试主机: $(hostname 2>/dev/null || echo unknown)"
        echo ""

        cat "${REPORT_BODY_FILE}"

        echo ""
        echo "=========================================="
        echo "说明:"
        echo "1. 测试结果仅供参考，实际可用性可能因时间和地区而异"
        echo "2. 部分服务可能需要有效账户才能完全测试"
        echo "3. 解锁不代表可以观看所有内容，部分内容可能有额外限制"
        echo ""
        echo "详细日志: ${LOG_FILE}"
        echo "=========================================="
    } | tee "${REPORT_FILE}"

    print_msg "$GREEN" "\n详细报告已保存到: ${REPORT_FILE}"
}

# 基础测试
basic_test() {
    reset_report_state
    get_ip_location
    test_netflix
    test_youtube
    test_disney_plus
    test_spotify
}

# 标准测试
standard_test() {
    reset_report_state
    get_ip_location
    test_netflix
    test_disney_plus
    test_youtube
    test_prime_video
    test_hbo_max
    test_spotify
}

# 完整测试
full_test() {
    reset_report_state
    get_ip_location
    test_netflix
    test_disney_plus
    test_youtube
    test_prime_video
    test_hbo_max
    test_spotify
    test_bbc_iplayer
    test_asian_streaming
    test_gaming_platforms
}

# 单项测试菜单
single_service_menu() {
    local service_choice=""

    while true; do
        clear_screen_safe
        echo -e "${CYAN}选择要测试的流媒体服务:${NC}"
        echo -e "${GREEN}1)${NC} Netflix"
        echo -e "${GREEN}2)${NC} Disney+"
        echo -e "${GREEN}3)${NC} YouTube Premium"
        echo -e "${GREEN}4)${NC} Amazon Prime Video"
        echo -e "${GREEN}5)${NC} HBO Max"
        echo -e "${GREEN}6)${NC} Spotify"
        echo -e "${GREEN}7)${NC} BBC iPlayer"
        echo -e "${GREEN}8)${NC} 亚洲流媒体 (Bilibili/爱奇艺/腾讯视频)"
        echo -e "${GREEN}9)${NC} Steam 游戏平台"
        echo -e "${GREEN}0)${NC} 返回上级菜单"
        echo ""

        if ! read -r -p "请输入选项 [0-9]: " service_choice; then
            return 0
        fi

        case "${service_choice}" in
            1) reset_report_state; test_netflix; generate_summary; generate_detailed_report; return 0 ;;
            2) reset_report_state; test_disney_plus; generate_summary; generate_detailed_report; return 0 ;;
            3) reset_report_state; test_youtube; generate_summary; generate_detailed_report; return 0 ;;
            4) reset_report_state; test_prime_video; generate_summary; generate_detailed_report; return 0 ;;
            5) reset_report_state; test_hbo_max; generate_summary; generate_detailed_report; return 0 ;;
            6) reset_report_state; test_spotify; generate_summary; generate_detailed_report; return 0 ;;
            7) reset_report_state; test_bbc_iplayer; generate_summary; generate_detailed_report; return 0 ;;
            8) reset_report_state; test_asian_streaming; generate_summary; generate_detailed_report; return 0 ;;
            9) reset_report_state; test_gaming_platforms; generate_summary; generate_detailed_report; return 0 ;;
            0) return 0 ;;
            *)
                print_msg "$RED" "无效选项"
                sleep 1
                ;;
        esac
    done
}

# 交互式菜单
interactive_menu() {
    local ip=""
    local choice=""

    ip=$(curl -s -4 --connect-timeout 5 --max-time 6 https://api.ip.sb/ip 2>/dev/null || true)

    while true; do
        clear_screen_safe
        echo -e "${PURPLE}╔════════════════════════════════════════════════════════════════════════════╗${NC}"
        echo -e "${PURPLE}║                       VPS 流媒体解锁测试工具 v1.1                          ║${NC}"
        echo -e "${PURPLE}╚════════════════════════════════════════════════════════════════════════════╝${NC}"
        echo ""
        echo -e "${CYAN}当前IP:${NC} ${ip:-获取失败}"
        echo ""
        echo -e "${CYAN}请选择测试模式:${NC}"
        echo -e "${GREEN}1)${NC} 基础测试 (Netflix/YouTube/Disney+/Spotify)"
        echo -e "${GREEN}2)${NC} 标准测试 (主流欧美流媒体)"
        echo -e "${GREEN}3)${NC} 完整测试 (所有流媒体平台)"
        echo -e "${GREEN}4)${NC} 亚洲流媒体测试"
        echo -e "${GREEN}5)${NC} 单项测试"
        echo -e "${GREEN}0)${NC} 退出"
        echo ""

        if ! read -r -p "请输入选项 [0-5]: " choice; then
            return 0
        fi

        case "${choice}" in
            1)
                BASIC_MODE=true
                basic_test
                generate_summary
                generate_detailed_report
                return 0
                ;;
            2)
                standard_test
                generate_summary
                generate_detailed_report
                return 0
                ;;
            3)
                FULL_MODE=true
                full_test
                generate_summary
                generate_detailed_report
                return 0
                ;;
            4)
                reset_report_state
                get_ip_location
                test_asian_streaming
                generate_summary
                generate_detailed_report
                return 0
                ;;
            5)
                single_service_menu
                return 0
                ;;
            0)
                print_msg "$YELLOW" "退出程序"
                return 0
                ;;
            *)
                print_msg "$RED" "无效选项"
                sleep 1
                ;;
        esac
    done
}

# 显示帮助
show_help() {
    cat << EOF
使用方法: $0 [选项]

选项:
  --basic     基础测试模式
  --full      完整测试模式
  --region    包含地区检测
  --help, -h  显示此帮助信息

示例:
  $0              # 交互式菜单
  $0 --basic      # 运行基础测试
  $0 --full       # 运行完整测试

测试服务:
  欧美流媒体:
    - Netflix
    - Disney+
    - YouTube Premium
    - Amazon Prime Video
    - HBO Max
    - Spotify
    - BBC iPlayer

  亚洲流媒体:
    - Bilibili
    - 爱奇艺
    - 腾讯视频

  游戏平台:
    - Steam

注意:
  - 测试需要网络连接
  - 结果可能因时间和地区而异
  - 仅测试解锁状态，不测试播放质量
EOF
}

# 解析参数
parse_arguments() {
    while [[ $# -gt 0 ]]; do
        case "$1" in
            --basic)
                BASIC_MODE=true
                shift
                ;;
            --full)
                FULL_MODE=true
                shift
                ;;
            --region)
                REGION_CHECK=true
                shift
                ;;
            --help|-h)
                show_help
                exit 0
                ;;
            *)
                print_msg "$RED" "未知选项: $1"
                show_help
                exit 1
                ;;
        esac
    done
}

# 主函数
main() {
    parse_arguments "$@"
    create_directories
    log "开始流媒体解锁测试"

    if [ "$BASIC_MODE" = true ]; then
        basic_test
        generate_summary
        generate_detailed_report
    elif [ "$FULL_MODE" = true ]; then
        full_test
        generate_summary
        generate_detailed_report
    else
        interactive_menu
    fi

    print_msg "$GREEN" "\n流媒体解锁测试完成！"
    return 0
}

# 运行主函数
main "$@"
