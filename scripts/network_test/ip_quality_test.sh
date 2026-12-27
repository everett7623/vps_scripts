#!/bin/bash
set -euo pipefail
export DEBIAN_FRONTEND="${DEBIAN_FRONTEND:-noninteractive}"
# ==============================================================================
# 脚本名称: ip_quality_test.sh
# 仓库地址: https://github.com/everett7623/vps_scripts
# 脚本路径: scripts/network_test/ip_quality_test.sh
# 描述: VPS IP 质量检测工具 (v2.0.0 稳定加固版)
#       检测 IP 地理位置/类型、反向 DNS、主流 DNSBL 黑名单、开放高风险端口、
#       云服务商归属、Tor 出口节点与综合风险评级。
# 使用方法: bash ip_quality_test.sh [IP地址]
# 作者: everettlabs
# 更新日期: 2026-12-27
# ==============================================================================

# ------------------------------------------------------------------------------
# 1. 环境初始化
# ------------------------------------------------------------------------------

SCRIPT_PATH=$(readlink -f "$0" 2>/dev/null || echo "$0")
SCRIPT_DIR=$(dirname "$SCRIPT_PATH")
PROJECT_ROOT=$(dirname "$(dirname "$SCRIPT_DIR")")

CURRENT_TIME=$(date +%Y%m%d_%H%M%S)

# 加载公共库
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
    RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[0;33m'; BLUE='\033[0;34m'
    PURPLE='\033[0;35m'; CYAN='\033[0;36m'; WHITE='\033[0;37m'; BOLD='\033[1m'; DIM='\033[2m'; NC='\033[0m'
    print_info() { echo -e "${CYAN}[信息] $1${NC}"; }
    print_success() { echo -e "${GREEN}[成功] $1${NC}"; }
    print_warn() { echo -e "${YELLOW}[警告] $1${NC}"; }
    print_error() { echo -e "${RED}[错误] $1${NC}"; }
    print_header() { echo -e "\n${YELLOW}=== $1 ===${NC}\n"; }
    print_title() { echo -e "\n${BOLD}${WHITE}  [ $1 ]${NC}\n${PURPLE}------------------------------------------------------------${NC}"; }
    print_menu_item() { printf "  %b%2s%b. %s  %b%s%b\n" "${YELLOW}" "$1" "${NC}" "$2" "${DIM}" "${3:-}" "${NC}"; }
    read_menu_choice() {
        MENU_CHOICE=""
        read -r -p "$1" MENU_CHOICE || return 1
    }
    pause_for_menu() {
        echo ""
        read -n 1 -s -r -p "按任意键返回菜单..." || true
        echo ""
    }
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

# 测试状态变量（结构化统计，避免脆弱的报告文本正则反查）
TARGET_IP=""
CHECK_BLACKLIST=true
CHECK_ABUSE=true
IP_TYPE="未知"
IP_IS_PROXY=false
IP_IS_HOSTING=false
RDNS_FOUND=false
BLACKLIST_CHECKED=false
BLACKLIST_COUNT=0
OPEN_PORT_COUNT=0
TOR_EXIT_FOUND=false
RISK_SCORE=0
RISK_LEVEL="未知"

# 黑名单服务器列表（有序数组）
BLACKLIST_SERVERS=(
    "spamhaus|zen.spamhaus.org"
    "barracuda|b.barracudacentral.org"
    "spamcop|bl.spamcop.net"
    "sorbs|dnsbl.sorbs.net"
    "uceprotect1|dnsbl-1.uceprotect.net"
    "cbl|cbl.abuseat.org"
    "psbl|psbl.surriel.com"
    "mailspike|bl.mailspike.net"
    "truncate|truncate.gbudb.net"
)

create_directories() {
    init_script_dirs "ip_quality" "${CURRENT_TIME}"
}

cleanup() {
    if [ -n "${TEMP_DIR:-}" ] && [ -d "${TEMP_DIR}" ]; then
        rm -rf -- "$TEMP_DIR"
    fi
    return 0
}

TEMP_DIR=$(mktemp -d "/tmp/ip_quality.XXXXXX") || { echo "Failed to create temp dir"; exit 1; }
trap cleanup EXIT

clear_screen() {
    if [ -t 1 ] && command -v clear >/dev/null 2>&1; then
        clear || true
    fi
}

log() {
    printf '[%s] %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$1" >> "$LOG_FILE"
}

print_msg() {
    local color="$1"
    local msg="$2"
    echo -e "${color}${msg}${NC}"
    log "$msg"
}

extract_json_string() {
    local json="$1"
    local key="$2"
    printf '%s' "$json" | tr '\r\n' '  ' \
        | sed -n "s/.*\"${key}\"[[:space:]]*:[[:space:]]*\"\([^\"]*\)\".*/\1/p" \
        | head -n 1
}

extract_json_bool() {
    local json="$1"
    local key="$2"
    printf '%s' "$json" | tr '\r\n' '  ' \
        | sed -n "s/.*\"${key}\"[[:space:]]*:[[:space:]]*\(true\|false\).*/\1/p" \
        | head -n 1
}

is_valid_ipv4() {
    local ip="$1"
    if ! [[ "$ip" =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}$ ]]; then
        return 1
    fi
    local o1="" o2="" o3="" o4=""
    IFS='.' read -r o1 o2 o3 o4 <<< "$ip"
    for oct in "$o1" "$o2" "$o3" "$o4"; do
        if [ "$((10#$oct))" -gt 255 ]; then
            return 1
        fi
    done
    return 0
}

detect_public_ip() {
    local ip=""
    if command -v curl >/dev/null 2>&1; then
        ip=$(curl -fsSL -4 --connect-timeout 3 --max-time 5 "https://api.ip.sb/ip" 2>/dev/null | tr -d '[:space:]' || true)
        if ! is_valid_ipv4 "$ip"; then
            ip=$(curl -fsSL -4 --connect-timeout 3 --max-time 5 "https://ifconfig.me/ip" 2>/dev/null | tr -d '[:space:]' || true)
        fi
        if ! is_valid_ipv4 "$ip"; then
            ip=$(curl -fsSL -4 --connect-timeout 3 --max-time 5 "https://icanhazip.com" 2>/dev/null | tr -d '[:space:]' || true)
        fi
    fi
    if is_valid_ipv4 "$ip"; then
        printf '%s' "$ip"
    fi
}

reset_counters() {
    IP_TYPE="未知"
    IP_IS_PROXY=false
    IP_IS_HOSTING=false
    RDNS_FOUND=false
    BLACKLIST_CHECKED=false
    BLACKLIST_COUNT=0
    OPEN_PORT_COUNT=0
    TOR_EXIT_FOUND=false
    RISK_SCORE=0
    RISK_LEVEL="未知"
}

init_report_header() {
    {
        echo "=========================================="
        echo "           IP 质量检测报告"
        echo "=========================================="
        echo "检测时间: $(date '+%Y-%m-%d %H:%M:%S')"
        echo "检测 IP: ${TARGET_IP}"
        echo ""
    } > "$REPORT_FILE"
}

# ------------------------------------------------------------------------------
# 2. 核心检测模块
# ------------------------------------------------------------------------------

get_ip_info() {
    local ip="$1"

    print_title "IP 基本信息"
    echo -e "  ${CYAN}IP 地址:${NC} $ip"

    local raw="" country="" region="" city="" isp="" org="" as_info=""
    local proxy="false" hosting="false" mobile="false"

    if command -v curl >/dev/null 2>&1; then
        # 1) 主源: api.ip.sb (HTTPS)
        raw=$(curl -fsSL --connect-timeout 3 --max-time 5 "https://api.ip.sb/geoip/${ip}" 2>/dev/null || true)
        if [ -n "$raw" ]; then
            country=$(extract_json_string "$raw" "country")
            region=$(extract_json_string "$raw" "region")
            city=$(extract_json_string "$raw" "city")
            isp=$(extract_json_string "$raw" "isp")
            org=$(extract_json_string "$raw" "organization")
            as_info=$(extract_json_string "$raw" "asn_organization")
        fi

        # 2) 回退源 1: ipapi.co (HTTPS)
        if [ -z "$country" ]; then
            raw=$(curl -fsSL --connect-timeout 3 --max-time 5 "https://ipapi.co/${ip}/json/" 2>/dev/null || true)
            if [ -n "$raw" ]; then
                country=$(extract_json_string "$raw" "country_name")
                region=$(extract_json_string "$raw" "region")
                city=$(extract_json_string "$raw" "city")
                org=$(extract_json_string "$raw" "org")
                isp="$org"
                as_info=$(extract_json_string "$raw" "asn")
            fi
        fi

        # 3) 回退源 2: ipinfo.io (HTTPS)
        if [ -z "$country" ]; then
            raw=$(curl -fsSL --connect-timeout 3 --max-time 5 "https://ipinfo.io/${ip}/json" 2>/dev/null || true)
            if [ -n "$raw" ]; then
                country=$(extract_json_string "$raw" "country")
                region=$(extract_json_string "$raw" "region")
                city=$(extract_json_string "$raw" "city")
                org=$(extract_json_string "$raw" "org")
                isp="$org"
            fi
        fi

        if [ -n "$raw" ]; then
            local p_val="" h_val="" m_val=""
            p_val=$(extract_json_bool "$raw" "proxy")
            h_val=$(extract_json_bool "$raw" "hosting")
            m_val=$(extract_json_bool "$raw" "mobile")
            [ -n "$p_val" ] && proxy="$p_val"
            [ -n "$h_val" ] && hosting="$h_val"
            [ -n "$m_val" ] && mobile="$m_val"
        fi
    fi

    if [ -n "$country" ] || [ -n "$org" ] || [ -n "$isp" ]; then
        echo -e "  位置: ${country:-未知} / ${region:-未知} / ${city:-未知}"
        echo -e "  ISP: ${isp:-未知} | 组织: ${org:-未知}"
        [ -n "$as_info" ] && echo -e "  AS: ${as_info}"

        local type_color="$GREEN"
        IP_TYPE="住宅/常规IP"
        local lower_org
        lower_org=$(printf '%s %s' "${org:-}" "${isp:-}" | tr '[:upper:]' '[:lower:]')

        if [ "$proxy" = "true" ]; then
            IP_TYPE="代理IP"
            IP_IS_PROXY=true
            type_color="$RED"
        elif [ "$hosting" = "true" ] || printf '%s' "$lower_org" | grep -qE '(hosting|vps|server|cloud|datacenter|colocation|amazon|google|microsoft|digitalocean|linode|vultr|ovh|hetzner|alibaba|tencent|oracle)'; then
            IP_TYPE="数据中心IP"
            IP_IS_HOSTING=true
            type_color="$YELLOW"
        elif [ "$mobile" = "true" ]; then
            IP_TYPE="移动网络IP"
            type_color="$CYAN"
        fi

        echo -e "  类型: ${type_color}${IP_TYPE}${NC}"

        {
            echo "[IP 基本信息]"
            echo "  国家/地区/城市: ${country:-未知} / ${region:-未知} / ${city:-未知}"
            echo "  ISP: ${isp:-未知}"
            echo "  组织: ${org:-未知}"
            echo "  IP 类型: ${IP_TYPE}"
            echo ""
        } >> "$REPORT_FILE"
    else
        print_warn "无法从 HTTPS GeoIP 接口获取 IP 信息"
        echo "[IP 基本信息] 获取失败" >> "$REPORT_FILE"
    fi
}

check_rdns() {
    local ip="$1"
    print_title "反向 DNS (PTR) 检查"

    if ! command -v dig >/dev/null 2>&1; then
        print_warn "未安装 dig，已跳过反向 DNS 检查"
        echo "[反向 DNS] 未检测（缺少 dig）" >> "$REPORT_FILE"
        return 0
    fi

    local rdns=""
    rdns=$(dig +short +time=3 +tries=1 -x "$ip" 2>/dev/null | head -n 1 | sed 's/\.$//' || true)

    if [ -n "$rdns" ]; then
        RDNS_FOUND=true
        echo -e "  ${GREEN}反向 DNS 记录:${NC} $rdns"

        local forward_ip=""
        forward_ip=$(dig +short +time=3 +tries=1 "$rdns" 2>/dev/null | grep -E '^([0-9]{1,3}\.){3}[0-9]{1,3}$' | head -n 1 || true)
        if [ "$forward_ip" = "$ip" ]; then
            echo -e "  ${GREEN}正反向 DNS 匹配 ✓${NC}"
        else
            echo -e "  ${YELLOW}正反向 DNS 不匹配 (正向: ${forward_ip:-无})${NC}"
        fi
        echo "[反向 DNS] ${rdns}" >> "$REPORT_FILE"
    else
        RDNS_FOUND=false
        echo -e "  ${YELLOW}无反向 DNS 记录${NC}"
        echo "[反向 DNS] 无" >> "$REPORT_FILE"
    fi
}

check_blacklists() {
    if [ "$CHECK_BLACKLIST" = false ]; then
        return 0
    fi

    local ip="$1"
    print_title "DNSBL 黑名单检查"

    if ! command -v dig >/dev/null 2>&1; then
        print_warn "未安装 dig，已跳过 DNSBL 黑名单检查"
        echo "[黑名单检查] 未检测（缺少 dig）" >> "$REPORT_FILE"
        return 0
    fi

    BLACKLIST_CHECKED=true
    BLACKLIST_COUNT=0
    local clean=0
    local total=${#BLACKLIST_SERVERS[@]}
    local reversed_ip=""
    reversed_ip=$(printf '%s' "$ip" | awk -F. '{print $4"."$3"."$2"."$1}')

    echo -e "  ${CYAN}正在检查 ${total} 个 DNSBL 数据库...${NC}"

    local entry="" bl_name="" bl_server="" query="" result="" reason=""
    for entry in "${BLACKLIST_SERVERS[@]}"; do
        IFS='|' read -r bl_name bl_server <<< "$entry"
        query="${reversed_ip}.${bl_server}"
        result=$(dig +short +time=2 +tries=1 "$query" 2>/dev/null | head -n 1 || true)

        if [ -n "$result" ] && [[ "$result" =~ ^127\.0\.0\. ]] && [ "$result" != "127.255.255.254" ]; then
            echo -e "  ${RED}✗ ${bl_name}${NC} - 已列入黑名单 (${result})"
            BLACKLIST_COUNT=$((BLACKLIST_COUNT + 1))
            reason=$(dig +short +time=2 +tries=1 TXT "$query" 2>/dev/null | head -n 1 | tr -d '"' || true)
            [ -n "$reason" ] && echo "      原因: $reason"
        else
            echo -e "  ${GREEN}✓ ${bl_name}${NC} - 清洁"
            clean=$((clean + 1))
        fi
    done

    local reputation="良好" rep_color="$GREEN"
    if [ "$BLACKLIST_COUNT" -eq 0 ]; then
        reputation="优秀"
    elif [ "$BLACKLIST_COUNT" -le 2 ]; then
        reputation="一般"
        rep_color="$YELLOW"
    else
        reputation="较差"
        rep_color="$RED"
    fi

    echo -e "\n  总计: ${total} | ${GREEN}清洁: ${clean}${NC} | ${RED}命中: ${BLACKLIST_COUNT}${NC} | 评级: ${rep_color}${reputation}${NC}"
    {
        echo ""
        echo "[DNSBL 黑名单]"
        echo "  检查总数: ${total} | 清洁: ${clean} | 黑名单: ${BLACKLIST_COUNT} | 声誉评级: ${reputation}"
    } >> "$REPORT_FILE"
}

check_open_ports() {
    local ip="$1"
    print_title "常见高风险端口检查"

    local -a risky_ports=(
        "22|SSH"
        "23|Telnet"
        "25|SMTP"
        "135|RPC"
        "139|NetBIOS"
        "445|SMB"
        "1433|MSSQL"
        "3306|MySQL"
        "3389|RDP"
        "5432|PostgreSQL"
        "6379|Redis"
        "27017|MongoDB"
    )

    OPEN_PORT_COUNT=0
    local risky_services=""
    local entry="" port="" service=""

    for entry in "${risky_ports[@]}"; do
        IFS='|' read -r port service <<< "$entry"
        if timeout 2 bash -c "echo >/dev/tcp/${ip}/${port}" 2>/dev/null; then
            echo -e "  ${YELLOW}${service} (端口 ${port}) - 开放${NC}"
            OPEN_PORT_COUNT=$((OPEN_PORT_COUNT + 1))
            case "$port" in
                23|135|139|445|6379|27017) risky_services+="${service}(高风险) " ;;
                22|3306|3389|5432) risky_services+="${service}(关注) " ;;
            esac
        fi
    done

    if [ "$OPEN_PORT_COUNT" -eq 0 ]; then
        echo -e "  ${GREEN}未发现开放的常见高风险端口${NC}"
    else
        echo -e "  ${YELLOW}发现 ${OPEN_PORT_COUNT} 个开放端口${NC}"
        [ -n "$risky_services" ] && echo -e "  ${RED}需关注服务: ${risky_services}${NC}"
    fi
    echo "[开放端口] 数量: ${OPEN_PORT_COUNT}" >> "$REPORT_FILE"
}

check_cloud_provider() {
    local ip="$1"
    print_title "云服务商识别"

    local as_info=""
    if command -v whois >/dev/null 2>&1; then
        as_info=$(timeout 6 whois "$ip" 2>/dev/null | grep -iE "org-name|orgname|netname|descr" | head -n 5 || true)
    fi

    local -a providers=(
        "amazon|AWS"
        "google|Google Cloud"
        "microsoft|Azure"
        "alibaba|阿里云"
        "tencent|腾讯云"
        "huawei|华为云"
        "digitalocean|DigitalOcean"
        "linode|Linode / Akamai"
        "vultr|Vultr"
        "ovh|OVH"
        "hetzner|Hetzner"
        "cloudflare|Cloudflare"
    )

    local detected_provider="" entry="" keyword="" name=""
    for entry in "${providers[@]}"; do
        IFS='|' read -r keyword name <<< "$entry"
        if printf '%s' "$as_info" | grep -iq "$keyword"; then
            detected_provider="$name"
            break
        fi
    done

    if [ -n "$detected_provider" ]; then
        echo -e "  ${CYAN}检测到云服务商:${NC} ${detected_provider}"
        echo "[云服务商] ${detected_provider}" >> "$REPORT_FILE"
    elif [ -z "$as_info" ]; then
        echo -e "  ${YELLOW}无法查询 WHOIS（未安装 whois 或查询超时）${NC}"
        echo "[云服务商] 未检测" >> "$REPORT_FILE"
    else
        echo -e "  ${GREEN}非列表主流云服务商 IP${NC}"
        echo "[云服务商] 独立/其他" >> "$REPORT_FILE"
    fi
}

check_abuse_db() {
    if [ "$CHECK_ABUSE" = false ]; then
        return 0
    fi

    local ip="$1"
    print_title "Tor 出口节点检查"

    TOR_EXIT_FOUND=false
    local tor_checked=false

    if command -v curl >/dev/null 2>&1; then
        local tor_list=""
        tor_list=$(curl -fsSL --connect-timeout 3 --max-time 6 "https://check.torproject.org/torbulkexitlist" 2>/dev/null || true)
        if [ -n "$tor_list" ]; then
            tor_checked=true
            if printf '%s\n' "$tor_list" | grep -Fxq "$ip"; then
                TOR_EXIT_FOUND=true
            fi
        fi
    fi

    if [ "$tor_checked" = true ]; then
        if [ "$TOR_EXIT_FOUND" = true ]; then
            echo -e "  ${RED}检测到 Tor 出口节点${NC}"
            echo "[Tor 出口节点] 是" >> "$REPORT_FILE"
        else
            echo -e "  ${GREEN}非 Tor 出口节点${NC}"
            echo "[Tor 出口节点] 否" >> "$REPORT_FILE"
        fi
    else
        echo -e "  ${YELLOW}无法连接 Tor 出口列表（已跳过）${NC}"
        echo "[Tor 出口节点] 未检测" >> "$REPORT_FILE"
    fi
}

calculate_risk_score() {
    print_title "IP 综合风险评估"

    RISK_SCORE=0
    local risk_factors=""

    if [ "$IP_IS_HOSTING" = true ]; then
        RISK_SCORE=$((RISK_SCORE + 20))
        risk_factors+="\n  - 数据中心 IP (+20)"
    fi
    if [ "$IP_IS_PROXY" = true ]; then
        RISK_SCORE=$((RISK_SCORE + 40))
        risk_factors+="\n  - 代理标记 (+40)"
    fi
    if [ "$BLACKLIST_COUNT" -gt 0 ]; then
        local bl_penalty=$((BLACKLIST_COUNT * 15))
        RISK_SCORE=$((RISK_SCORE + bl_penalty))
        risk_factors+="\n  - DNSBL 黑名单命中 ${BLACKLIST_COUNT} 次 (+${bl_penalty})"
    fi
    if [ "$RDNS_FOUND" = false ] && command -v dig >/dev/null 2>&1; then
        RISK_SCORE=$((RISK_SCORE + 10))
        risk_factors+="\n  - 无反向 DNS (+10)"
    fi
    if [ "$TOR_EXIT_FOUND" = true ]; then
        RISK_SCORE=$((RISK_SCORE + 25))
        risk_factors+="\n  - Tor 出口节点 (+25)"
    fi
    if [ "$RISK_SCORE" -gt 100 ]; then
        RISK_SCORE=100
    fi

    local risk_color="$GREEN"
    if [ "$RISK_SCORE" -eq 0 ]; then
        RISK_LEVEL="极低"
    elif [ "$RISK_SCORE" -le 20 ]; then
        RISK_LEVEL="低"
    elif [ "$RISK_SCORE" -le 40 ]; then
        RISK_LEVEL="中等"
        risk_color="$YELLOW"
    elif [ "$RISK_SCORE" -le 70 ]; then
        RISK_LEVEL="高"
        risk_color="$RED"
    else
        RISK_LEVEL="极高"
        risk_color="$RED"
    fi

    echo -e "  ${CYAN}风险评分:${NC} ${RISK_SCORE}/100"
    echo -e "  ${CYAN}风险等级:${NC} ${risk_color}${RISK_LEVEL}${NC}"
    if [ -n "$risk_factors" ]; then
        echo -e "\n  风险因素:${risk_factors}"
    fi

    {
        echo ""
        echo "[风险评估]"
        echo "  风险评分: ${RISK_SCORE}/100"
        echo "  风险等级: ${RISK_LEVEL}"
        echo "  详细日志: ${LOG_FILE}"
        echo "=========================================="
    } >> "$REPORT_FILE"

    print_success "检测报告已保存到: ${REPORT_FILE}"
}

run_full_check() {
    local ip="$1"
    reset_counters
    init_report_header
    get_ip_info "$ip" || true
    check_rdns "$ip" || true
    check_blacklists "$ip" || true
    check_open_ports "$ip" || true
    check_cloud_provider "$ip" || true
    check_abuse_db "$ip" || true
    calculate_risk_score || true
}

# ------------------------------------------------------------------------------
# 3. 交互菜单与入口
# ------------------------------------------------------------------------------

interactive_menu() {
    while true; do
        clear_screen
        print_header "VPS IP 质量检测工具 (v2.0.0)"
        echo -e "  ${CYAN}当前检测 IP:${NC} ${GREEN}${TARGET_IP}${NC}"
        echo ""
        echo -e "${CYAN}请选择检测项目:${NC}"
        print_menu_item "1" "完整检测" "GeoIP + PTR + DNSBL + 端口 + 云商 + Tor + 风险评分"
        print_menu_item "2" "基础信息" "GeoIP + 反向 DNS + 云服务商"
        print_menu_item "3" "黑名单检查" "主流 9 个 DNSBL 数据库"
        print_menu_item "4" "Tor 出口检查" "检测是否为 Tor 出口节点"
        print_menu_item "5" "快速风险评估" "GeoIP + PTR + DNSBL + 评分"
        print_menu_item "6" "更换检测 IP" "指定其他 IPv4 地址"
        print_menu_item "0" "退出" ""
        echo ""

        if ! read_menu_choice "请输入选项 [0-6]: "; then
            return 0
        fi
        local choice="${MENU_CHOICE}"

        case "$choice" in
            1)
                run_full_check "$TARGET_IP"
                pause_for_menu
                ;;
            2)
                reset_counters
                init_report_header
                get_ip_info "$TARGET_IP" || true
                check_rdns "$TARGET_IP" || true
                check_cloud_provider "$TARGET_IP" || true
                pause_for_menu
                ;;
            3)
                reset_counters
                init_report_header
                check_blacklists "$TARGET_IP" || true
                pause_for_menu
                ;;
            4)
                reset_counters
                init_report_header
                check_abuse_db "$TARGET_IP" || true
                pause_for_menu
                ;;
            5)
                reset_counters
                init_report_header
                get_ip_info "$TARGET_IP" >/dev/null 2>&1 || true
                check_rdns "$TARGET_IP" >/dev/null 2>&1 || true
                check_blacklists "$TARGET_IP" >/dev/null 2>&1 || true
                check_abuse_db "$TARGET_IP" >/dev/null 2>&1 || true
                calculate_risk_score || true
                pause_for_menu
                ;;
            6)
                local new_ip=""
                read -r -p "请输入要检测的 IPv4 地址: " new_ip || return 0
                if is_valid_ipv4 "$new_ip"; then
                    TARGET_IP="$new_ip"
                    print_success "已切换检测目标: ${TARGET_IP}"
                else
                    print_error "无效的 IPv4 地址格式"
                fi
                sleep 1
                ;;
            0)
                return 0
                ;;
            *)
                print_error "无效选项，请输入 0-6"
                sleep 1
                ;;
        esac
    done
}

show_help() {
    cat <<EOF
使用方法: $0 [IP地址]

说明:
  检测指定 IPv4 地址的质量，包括地理位置、反向 DNS、DNSBL 黑名单、
  高风险开放端口、云服务商、Tor 出口节点与综合风险评估。
  不指定参数时启动交互式菜单并自动探测本机公网 IPv4。

选项:
  IP地址      要检测的 IPv4 地址（传入后直接执行完整检测）
  --help, -h  显示此帮助信息

示例:
  $0              # 交互式菜单（默认本机公网 IP）
  $0 8.8.8.8      # 对指定 IP 执行完整检测
  $0 --help       # 显示帮助
EOF
}

main() {
    create_directories

    local arg1="${1:-}"

    if [ $# -eq 0 ]; then
        TARGET_IP=$(detect_public_ip || true)
        if [ -z "$TARGET_IP" ]; then
            print_warn "无法获取本机公网 IP，已设为 0.0.0.0（可在菜单选项 6 手动指定）"
            TARGET_IP="0.0.0.0"
        fi
    elif [ "$arg1" = "--help" ] || [ "$arg1" = "-h" ]; then
        show_help
        return 0
    else
        if is_valid_ipv4 "$arg1"; then
            TARGET_IP="$arg1"
        else
            print_error "无效的 IPv4 地址格式: $arg1"
            return 1
        fi
    fi

    log "开始 IP 质量检测: $TARGET_IP"

    if [ $# -gt 0 ]; then
        run_full_check "$TARGET_IP"
    else
        interactive_menu
    fi

    print_success "IP 质量检测完成！"
    return 0
}

main "$@"
