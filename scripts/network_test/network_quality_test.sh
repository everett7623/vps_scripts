#!/bin/bash
set -euo pipefail
export DEBIAN_FRONTEND="${DEBIAN_FRONTEND:-noninteractive}"
# ==============================================================================
# 脚本名称: network_quality_test.sh
# 仓库地址: https://github.com/everett7623/vps_scripts
# 脚本路径: scripts/network_test/network_quality_test.sh
# 描述: VPS 综合网络质量测试工具 (v2.0.0 稳定加固版)
#       包含多源 HTTPS 网络信息、去重延迟/丢包测试、DNS 响应测试、
#       TCP/UDP 连通性、MTU 探测、本地端口/防火墙与路由质量分析。
# 使用方法: bash network_quality_test.sh [--basic | --full] [--port] [--skip-install]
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

# 测试模式与参数
BASIC_MODE=false
FULL_MODE=false
PORT_SCAN=false
SKIP_INSTALL=false

PING_COUNT="${PING_COUNT:-6}"
PING_TIMEOUT="${PING_TIMEOUT:-3}"
MTR_COUNT="${MTR_COUNT:-10}"
PORT_TIMEOUT="${PORT_TIMEOUT:-2}"

# 结构化延迟/丢包累计器（用于准确评分，不再反向 grep 报告文本）
LATENCY_SUM="0"
LATENCY_COUNT=0
LOSS_SUM="0"
LOSS_COUNT=0

# 去重后的代表性目标（有序数组）
PING_TARGETS=(
    "8.8.8.8|Google DNS"
    "1.1.1.1|Cloudflare DNS"
    "9.9.9.9|Quad9 DNS"
    "223.5.5.5|阿里 DNS"
    "119.29.29.29|腾讯 DNSPod"
    "baidu.com|百度"
    "github.com|GitHub"
)

COMMON_PORTS=(
    "22|SSH"
    "80|HTTP"
    "443|HTTPS"
    "21|FTP"
    "25|SMTP"
    "110|POP3"
    "143|IMAP"
    "465|SMTPS"
    "587|Submission"
    "993|IMAPS"
    "995|POP3S"
    "3306|MySQL"
    "5432|PostgreSQL"
    "6379|Redis"
    "27017|MongoDB"
    "3389|RDP"
    "5900|VNC"
)

create_directories() {
    init_script_dirs "network_quality" "${CURRENT_TIME}"
}

cleanup() {
    if [ -n "${TEMP_DIR:-}" ] && [ -d "${TEMP_DIR}" ]; then
        rm -rf -- "$TEMP_DIR"
    fi
    return 0
}

TEMP_DIR=$(mktemp -d "/tmp/network_quality.XXXXXX") || { echo "Failed to create temp dir"; exit 1; }
trap cleanup EXIT

clear_screen() {
    if [ -t 1 ] && command -v clear >/dev/null 2>&1; then
        clear || true
    fi
}

log() {
    printf '[%s] %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$1" >> "$LOG_FILE"
}

extract_json_string() {
    local json="$1"
    local key="$2"
    printf '%s' "$json" | tr '\r\n' '  ' \
        | sed -n "s/.*\"${key}\"[[:space:]]*:[[:space:]]*\"\([^\"]*\)\".*/\1/p" \
        | head -n 1
}

reset_metrics() {
    LATENCY_SUM="0"
    LATENCY_COUNT=0
    LOSS_SUM="0"
    LOSS_COUNT=0
}

init_report_header() {
    {
        echo "=========================================="
        echo "         VPS 网络质量测试报告"
        echo "=========================================="
        echo "测试时间: $(date '+%Y-%m-%d %H:%M:%S')"
        echo "主机名: $(hostname 2>/dev/null || echo unknown)"
        echo ""
    } > "$REPORT_FILE"
}

check_dependencies() {
    local deps=("ping" "dig" "mtr" "ss" "curl")
    local missing=()
    local dep=""

    for dep in "${deps[@]}"; do
        if ! command -v "$dep" >/dev/null 2>&1; then
            missing+=("$dep")
        fi
    done

    if [ "${#missing[@]}" -eq 0 ]; then
        return 0
    fi

    if [ "${SKIP_INSTALL}" = true ]; then
        print_warn "缺少工具（已跳过安装）: ${missing[*]}"
        return 0
    fi

    print_warn "缺少工具: ${missing[*]}，尝试安装..."
    if command -v apt-get >/dev/null 2>&1; then
        apt-get update -qq >> "$LOG_FILE" 2>&1 || true
        apt-get install -y iputils-ping dnsutils mtr-tiny iproute2 curl >> "$LOG_FILE" 2>&1 || true
    elif command -v yum >/dev/null 2>&1; then
        yum install -y iputils bind-utils mtr iproute curl >> "$LOG_FILE" 2>&1 || true
    elif command -v apk >/dev/null 2>&1; then
        apk add --no-cache iputils bind-tools mtr iproute2 curl >> "$LOG_FILE" 2>&1 || true
    fi
}

# ------------------------------------------------------------------------------
# 2. 核心测试模块
# ------------------------------------------------------------------------------

get_network_info() {
    print_title "网络基本信息"

    local public_ip="" public_ip6=""
    local country="未知" city="未知" isp="未知" org="未知"

    if command -v curl >/dev/null 2>&1; then
        public_ip=$(curl -fsSL -4 --connect-timeout 3 --max-time 5 "https://api.ip.sb/ip" 2>/dev/null | tr -d '[:space:]' || true)
        [ -n "$public_ip" ] || public_ip=$(curl -fsSL -4 --connect-timeout 3 --max-time 5 "https://ifconfig.me/ip" 2>/dev/null | tr -d '[:space:]' || true)
        public_ip6=$(curl -fsSL -6 --connect-timeout 3 --max-time 5 "https://api.ip.sb/ip" 2>/dev/null | tr -d '[:space:]' || true)

        if [ -n "$public_ip" ]; then
            local raw=""
            raw=$(curl -fsSL --connect-timeout 3 --max-time 5 "https://api.ip.sb/geoip/${public_ip}" 2>/dev/null || true)
            if [ -n "$raw" ]; then
                country=$(extract_json_string "$raw" "country")
                city=$(extract_json_string "$raw" "city")
                isp=$(extract_json_string "$raw" "isp")
                org=$(extract_json_string "$raw" "organization")
            fi
            if [ -z "$country" ]; then
                raw=$(curl -fsSL --connect-timeout 3 --max-time 5 "https://ipapi.co/${public_ip}/json/" 2>/dev/null || true)
                if [ -n "$raw" ]; then
                    country=$(extract_json_string "$raw" "country_name")
                    city=$(extract_json_string "$raw" "city")
                    org=$(extract_json_string "$raw" "org")
                    isp="$org"
                fi
            fi
            country="${country:-未知}"
            city="${city:-未知}"
            isp="${isp:-未知}"
            org="${org:-未知}"
        fi
    fi

    echo -e "  IPv4: ${GREEN}${public_ip:-未检测到}${NC} | IPv6: ${CYAN}${public_ip6:-未检测到}${NC}"
    echo -e "  位置: ${country} - ${city} | ISP: ${isp} | 组织: ${org}"

    if command -v ip >/dev/null 2>&1; then
        echo -e "\n  ${CYAN}网络接口:${NC}"
        ip -o link show 2>/dev/null | grep -v ' lo:' | while IFS= read -r line; do
            local iface="" state="" mtu=""
            iface=$(printf '%s' "$line" | awk -F': ' '{print $2}')
            state=$(printf '%s' "$line" | sed -n 's/.*state \([^[:space:]]*\).*/\1/p')
            mtu=$(printf '%s' "$line" | sed -n 's/.*mtu \([0-9][0-9]*\).*/\1/p')
            echo "    ${iface:-unknown}: 状态=${state:-UNKNOWN}, MTU=${mtu:-未知}"
        done || true
    fi

    if [ -f /etc/resolv.conf ]; then
        echo -e "\n  ${CYAN}DNS 服务器:${NC}"
        awk '/^nameserver[[:space:]]+/ { print "    " $2 }' /etc/resolv.conf || true
    fi

    {
        echo "[网络基本信息]"
        echo "  IPv4: ${public_ip:-未检测到}"
        echo "  IPv6: ${public_ip6:-未检测到}"
        echo "  位置: ${country} - ${city}"
        echo "  ISP: ${isp}"
        echo ""
    } >> "$REPORT_FILE"
}

latency_test() {
    print_title "延迟与丢包测试"

    if ! command -v ping >/dev/null 2>&1; then
        print_warn "未安装 ping，已跳过延迟测试"
        return 0
    fi

    local -a results=()
    local entry="" target="" name="" ping_result="" stats="" loss="" loss_int=""
    local min="" avg="" max="" avg_int="" quality=""

    for entry in "${PING_TARGETS[@]}"; do
        IFS='|' read -r target name <<< "$entry"
        ping_result=$(ping -c "${PING_COUNT}" -W "${PING_TIMEOUT}" "$target" 2>&1 || true)
        stats=$(printf '%s\n' "$ping_result" | awk -F'=' '/min\/avg\/max/ { gsub(/^[[:space:]]+|[[:space:]]+ms.*/, "", $2); print $2; exit }')
        loss=$(printf '%s\n' "$ping_result" | sed -n 's/.* \([0-9][0-9.]*\)% packet loss.*/\1/p' | head -n 1)
        loss="${loss:-100}"
        loss_int="${loss%%.*}"
        loss_int="${loss_int:-100}"

        LOSS_SUM=$(awk -v s="$LOSS_SUM" -v v="$loss" 'BEGIN { printf "%.4f", s + v }')
        LOSS_COUNT=$((LOSS_COUNT + 1))

        if [ -n "$stats" ]; then
            IFS='/' read -r min avg max _ <<< "$stats"
            avg_int="${avg%%.*}"
            avg_int="${avg_int:-999}"

            LATENCY_SUM=$(awk -v s="$LATENCY_SUM" -v v="$avg" 'BEGIN { printf "%.4f", s + v }')
            LATENCY_COUNT=$((LATENCY_COUNT + 1))

            if [ "$loss_int" -eq 0 ] && [ "$avg_int" -lt 50 ]; then
                quality="${GREEN}优秀${NC}"
            elif [ "$loss_int" -lt 5 ] && [ "$avg_int" -lt 100 ]; then
                quality="${YELLOW}良好${NC}"
            elif [ "$loss_int" -lt 10 ] && [ "$avg_int" -lt 200 ]; then
                quality="${YELLOW}一般${NC}"
            else
                quality="${RED}较差${NC}"
            fi

            printf "  %-16s (%-12s) | 平均: ${CYAN}%-8s${NC} | 丢包: %-5s | %b\n" \
                "$name" "$target" "${avg}ms" "${loss}%" "$quality"
            results+=("${name}|${avg}ms|${loss}%")

            {
                echo "${name} (${target}): min=${min}ms avg=${avg}ms max=${max}ms loss=${loss}%"
            } >> "$REPORT_FILE"
        else
            printf "  %-16s (%-12s) | ${RED}无法连接 (丢包 100%%)${NC}\n" "$name" "$target"
            results+=("${name}|超时|100%")
            echo "${name} (${target}): 无法连接 (loss=100%)" >> "$REPORT_FILE"
        fi
    done

    echo "" >> "$REPORT_FILE"
}

mtu_discovery() {
    print_title "MTU 路径探测"

    if ! command -v ping >/dev/null 2>&1; then
        print_warn "未安装 ping，已跳过 MTU 探测"
        return 0
    fi

    local target="8.8.8.8"
    if ! ping -c 1 -W 2 -M do -s 500 "$target" >/dev/null 2>&1; then
        print_warn "当前环境 ping 不支持 DF(-M do) 或 ICMP 受限，已跳过 MTU 探测"
        echo "[MTU 探测] 跳过" >> "$REPORT_FILE"
        return 0
    fi

    local max_mtu=1500 min_mtu=528 current_mtu=1500 optimal_mtu=528
    while [ $((max_mtu - min_mtu)) -gt 1 ]; do
        if ping -c 1 -W 2 -M do -s $((current_mtu - 28)) "$target" >/dev/null 2>&1; then
            min_mtu="$current_mtu"
            optimal_mtu="$current_mtu"
        else
            max_mtu="$current_mtu"
        fi
        current_mtu=$(((max_mtu + min_mtu) / 2))
    done

    echo -e "  ${GREEN}最佳 MTU:${NC} ${optimal_mtu}"
    echo "[MTU 探测] 最佳 MTU: ${optimal_mtu}" >> "$REPORT_FILE"
}

port_scan() {
    print_title "本地端口与防火墙状态"

    if command -v ss >/dev/null 2>&1; then
        echo -e "  ${CYAN}本地 TCP 监听端口:${NC}"
        local listening_ports=""
        listening_ports=$(ss -tln 2>/dev/null | awk 'NR>1 { n=split($4,a,":"); if (a[n] ~ /^[0-9]+$/) print a[n] }' | sort -nu || true)
        local port="" entry="" p="" s="" service=""
        for port in $listening_ports; do
            service=""
            for entry in "${COMMON_PORTS[@]}"; do
                IFS='|' read -r p s <<< "$entry"
                if [ "$p" = "$port" ]; then
                    service=" (${s})"
                    break
                fi
            done
            echo "    ${port}${service}"
        done
    else
        print_warn "未安装 ss，跳过本地监听端口扫描"
    fi

    if [ "$PORT_SCAN" = true ]; then
        local test_host="${1:-scanme.nmap.org}"
        echo -e "\n  ${CYAN}出站端口可达性测试 (${test_host}):${NC}"
        local entry="" port="" service=""
        for entry in "80|HTTP" "443|HTTPS" "22|SSH" "53|DNS"; do
            IFS='|' read -r port service <<< "$entry"
            if timeout "${PORT_TIMEOUT}" bash -c "echo >/dev/tcp/${test_host}/${port}" 2>/dev/null; then
                echo -e "    ${GREEN}✓${NC} ${service} (${port}): 可达"
            else
                echo -e "    ${RED}✗${NC} ${service} (${port}): 不可达"
            fi
        done
    fi

    echo -e "\n  ${CYAN}防火墙状态:${NC}"
    if command -v ufw >/dev/null 2>&1; then
        echo "    UFW: $(ufw status 2>/dev/null | head -n 1 || echo 未知)"
    elif command -v firewall-cmd >/dev/null 2>&1; then
        echo "    Firewalld: $(firewall-cmd --state 2>/dev/null || echo 未运行)"
    elif command -v iptables >/dev/null 2>&1; then
        local rules=""
        rules=$(iptables -L -n 2>/dev/null | wc -l | tr -d ' ' || echo 0)
        echo "    iptables: ${rules} 行规则"
    else
        echo "    未检测到常见防火墙工具"
    fi
}

dns_test() {
    print_title "DNS 解析响应测试"

    if ! command -v dig >/dev/null 2>&1; then
        print_warn "未安装 dig，已跳过 DNS 解析测试"
        return 0
    fi

    local -a test_domains=("google.com" "baidu.com" "cloudflare.com" "github.com")
    local -a dns_servers=("8.8.8.8|Google DNS" "1.1.1.1|Cloudflare" "223.5.5.5|阿里 DNS" "119.29.29.29|腾讯 DNSPod")
    local entry="" dns="" name="" domain="" dig_out="" qms=""

    for entry in "${dns_servers[@]}"; do
        IFS='|' read -r dns name <<< "$entry"
        echo -e "  ${GREEN}${name} (${dns}):${NC}"
        local total_ms=0 success=0

        for domain in "${test_domains[@]}"; do
            dig_out=$(dig @"$dns" "$domain" +stats +time=2 +tries=1 2>/dev/null || true)
            qms=$(printf '%s\n' "$dig_out" | awk '/;; Query time:/ { print $4; exit }')
            if [ -n "$qms" ] && [[ "$qms" =~ ^[0-9]+$ ]]; then
                printf "    %-18s: %4s ms\n" "$domain" "$qms"
                total_ms=$((total_ms + qms))
                success=$((success + 1))
            else
                printf "    %-18s: %s\n" "$domain" "失败"
            fi
        done

        if [ "$success" -gt 0 ]; then
            local avg_ms=""
            avg_ms=$(awk -v t="$total_ms" -v n="$success" 'BEGIN { printf "%.1f", t / n }')
            echo -e "    平均响应: ${CYAN}${avg_ms} ms${NC} (${success}/${#test_domains[@]})"
            echo "DNS ${name} (${dns}): avg=${avg_ms}ms (${success}/${#test_domains[@]})" >> "$REPORT_FILE"
        fi
    done
}

connectivity_test() {
    print_title "TCP / UDP 连通性测试"

    local -a tcp_targets=(
        "google.com|80|HTTP"
        "google.com|443|HTTPS"
        "1.1.1.1|53|DNS"
        "github.com|443|GitHub HTTPS"
    )

    local entry="" host="" port="" service=""
    for entry in "${tcp_targets[@]}"; do
        IFS='|' read -r host port service <<< "$entry"
        if timeout 3 bash -c "echo >/dev/tcp/${host}/${port}" 2>/dev/null; then
            echo -e "  ${GREEN}✓${NC} TCP ${service} (${host}:${port})"
        else
            echo -e "  ${RED}✗${NC} TCP ${service} (${host}:${port})"
        fi
    done

    if command -v dig >/dev/null 2>&1; then
        if timeout 3 dig @8.8.8.8 google.com +short >/dev/null 2>&1; then
            echo -e "  ${GREEN}✓${NC} UDP DNS (8.8.8.8:53)"
        else
            echo -e "  ${RED}✗${NC} UDP DNS (8.8.8.8:53)"
        fi
    fi
}

route_quality_test() {
    print_title "路由质量分析 (MTR)"

    if ! command -v mtr >/dev/null 2>&1; then
        print_warn "未安装 mtr，已跳过路由质量分析"
        return 0
    fi

    local -a targets=("8.8.8.8|Google DNS" "1.1.1.1|Cloudflare" "223.5.5.5|阿里 DNS")
    local entry="" ip="" name="" mtr_result="" hop_count=""

    for entry in "${targets[@]}"; do
        IFS='|' read -r ip name <<< "$entry"
        echo -e "  ${CYAN}到 ${name} (${ip}) 的路由:${NC}"
        mtr_result=$(mtr -r -c "${MTR_COUNT}" -n "$ip" 2>/dev/null || true)
        hop_count=$(printf '%s\n' "$mtr_result" | grep -c "^[[:space:]]*[0-9]" || true)
        echo "    总跳数: ${hop_count:-0}"
        {
            echo "路由到 ${name} (${ip}):"
            echo "$mtr_result"
            echo ""
        } >> "$REPORT_FILE"
    done
}

calculate_network_score() {
    print_title "综合网络质量评分"

    local score=100
    local deductions=""
    local avg_latency="0"
    local avg_loss="0"

    if [ "$LATENCY_COUNT" -gt 0 ]; then
        avg_latency=$(awk -v s="$LATENCY_SUM" -v n="$LATENCY_COUNT" 'BEGIN { printf "%.2f", s / n }')
        if awk -v a="$avg_latency" 'BEGIN { exit !(a > 200) }'; then
            score=$((score - 20))
            deductions+="\n  - 平均延迟偏高 (${avg_latency}ms, -20分)"
        elif awk -v a="$avg_latency" 'BEGIN { exit !(a > 100) }'; then
            score=$((score - 10))
            deductions+="\n  - 中等延迟 (${avg_latency}ms, -10分)"
        fi
    elif [ "$LOSS_COUNT" -gt 0 ]; then
        score=$((score - 40))
        deductions+="\n  - 全部 Ping 目标不可达 (-40分)"
    fi

    if [ "$LOSS_COUNT" -gt 0 ]; then
        avg_loss=$(awk -v s="$LOSS_SUM" -v n="$LOSS_COUNT" 'BEGIN { printf "%.2f", s / n }')
        if awk -v l="$avg_loss" 'BEGIN { exit !(l > 5) }'; then
            score=$((score - 25))
            deductions+="\n  - 丢包率偏高 (${avg_loss}%, -25分)"
        elif awk -v l="$avg_loss" 'BEGIN { exit !(l > 1) }'; then
            score=$((score - 10))
            deductions+="\n  - 轻微丢包 (${avg_loss}%, -10分)"
        fi
    fi

    [ "$score" -lt 0 ] && score=0

    local grade="较差" grade_color="$RED"
    if [ "$score" -ge 90 ]; then
        grade="优秀"; grade_color="$GREEN"
    elif [ "$score" -ge 75 ]; then
        grade="良好"; grade_color="$GREEN"
    elif [ "$score" -ge 60 ]; then
        grade="一般"; grade_color="$YELLOW"
    fi

    echo -e "  ${CYAN}综合评分:${NC} ${score}/100 | ${CYAN}等级:${NC} ${grade_color}${grade}${NC}"
    if [ "$LATENCY_COUNT" -gt 0 ]; then
        echo -e "  平均延迟: ${CYAN}${avg_latency} ms${NC} | 平均丢包: ${CYAN}${avg_loss}%${NC}"
    fi
    if [ -n "$deductions" ]; then
        echo -e "\n  扣分项:${deductions}"
    fi

    {
        echo ""
        echo "[网络质量评分]"
        echo "  综合评分: ${score}/100 (${grade})"
        echo "  平均延迟: ${avg_latency} ms | 平均丢包: ${avg_loss}%"
        echo "  详细日志: ${LOG_FILE}"
        echo "=========================================="
    } >> "$REPORT_FILE"

    print_success "测试报告已保存到: ${REPORT_FILE}"
}

basic_test() {
    reset_metrics
    init_report_header
    get_network_info || true
    latency_test || true
    dns_test || true
    connectivity_test || true
}

full_test() {
    reset_metrics
    init_report_header
    get_network_info || true
    latency_test || true
    mtu_discovery || true
    dns_test || true
    connectivity_test || true
    port_scan || true
    route_quality_test || true
}

# ------------------------------------------------------------------------------
# 3. 交互菜单与入口
# ------------------------------------------------------------------------------

interactive_menu() {
    while true; do
        clear_screen
        print_header "VPS 综合网络质量测试工具 (v2.0.0)"
        echo -e "${CYAN}请选择测试类型:${NC}"
        print_menu_item "1" "基础测试" "网络信息 + 延迟/丢包 + DNS + 连通性"
        print_menu_item "2" "标准测试" "基础测试 + MTU + 端口/防火墙"
        print_menu_item "3" "完整测试" "全部检测项目 + MTR 路由分析"
        print_menu_item "4" "延迟测试" "多目标 Ping 延迟与丢包"
        print_menu_item "5" "DNS 测试" "主流公共 DNS 响应时间"
        print_menu_item "6" "端口与防火墙" "本地监听端口与防火墙状态"
        print_menu_item "7" "路由质量分析" "MTR 路径跳数统计"
        print_menu_item "0" "退出" ""
        echo ""

        if ! read_menu_choice "请输入选项 [0-7]: "; then
            return 0
        fi
        local choice="${MENU_CHOICE}"

        case "$choice" in
            1)
                basic_test
                calculate_network_score
                pause_for_menu
                ;;
            2)
                basic_test
                mtu_discovery || true
                port_scan || true
                calculate_network_score
                pause_for_menu
                ;;
            3)
                PORT_SCAN=true
                full_test
                calculate_network_score
                pause_for_menu
                ;;
            4)
                reset_metrics
                init_report_header
                latency_test || true
                calculate_network_score
                pause_for_menu
                ;;
            5)
                init_report_header
                dns_test || true
                pause_for_menu
                ;;
            6)
                PORT_SCAN=true
                init_report_header
                port_scan || true
                pause_for_menu
                ;;
            7)
                init_report_header
                route_quality_test || true
                pause_for_menu
                ;;
            0)
                return 0
                ;;
            *)
                print_error "无效选项，请输入 0-7"
                sleep 1
                ;;
        esac
    done
}

show_help() {
    cat <<EOF
使用方法: $0 [选项]

选项:
  --basic         基础测试模式
  --full          完整测试模式
  --port          包含出站端口测试
  --skip-install  不自动安装缺失依赖
  --help, -h      显示此帮助信息

示例:
  $0                          # 交互式菜单
  $0 --basic --skip-install   # 非交互基础测试
  $0 --full                   # 完整测试
EOF
}

parse_arguments() {
    while [ $# -gt 0 ]; do
        case "$1" in
            --basic)
                BASIC_MODE=true
                shift
                ;;
            --full)
                FULL_MODE=true
                PORT_SCAN=true
                shift
                ;;
            --port)
                PORT_SCAN=true
                shift
                ;;
            --skip-install)
                SKIP_INSTALL=true
                shift
                ;;
            --help|-h)
                show_help
                exit 0
                ;;
            *)
                print_error "未知选项: $1"
                show_help
                exit 1
                ;;
        esac
    done
}

main() {
    parse_arguments "$@"
    create_directories
    check_dependencies
    log "开始网络质量测试"

    if [ "$BASIC_MODE" = true ]; then
        basic_test
        calculate_network_score
    elif [ "$FULL_MODE" = true ]; then
        full_test
        calculate_network_score
    else
        interactive_menu
    fi

    print_success "网络质量测试完成！"
    return 0
}

main "$@"
