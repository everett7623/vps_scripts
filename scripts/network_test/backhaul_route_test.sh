#!/bin/bash
set -euo pipefail
export DEBIAN_FRONTEND="${DEBIAN_FRONTEND:-noninteractive}"
# ==============================================================================
# 脚本名称: backhaul_route_test.sh
# 仓库地址: https://github.com/everett7623/vps_scripts
# 脚本路径: scripts/network_test/backhaul_route_test.sh
# 描述: VPS 回程路由深度测试工具 (v2.0.0 稳定加固版)
#       集成 MTR/Traceroute，支持 CN2/9929/4837/CMI 线路识别，
#       纯 HTTPS GeoIP、POSIX 文本提取与参数数组安全调用。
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

# 默认开关
TEST_MODE="standard" # standard, fast(ping only), full(include mtr)
TRACE_METHOD="icmp"  # icmp, tcp, udp
SKIP_INSTALL=false
MAX_HOPS=30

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
    check_root() { [[ $EUID -ne 0 ]] && { echo -e "${RED}需要 root 权限${NC}"; exit 1; }; }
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

cleanup() {
    if [ -n "${TEMP_DIR:-}" ] && [ -d "${TEMP_DIR}" ]; then
        rm -rf -- "$TEMP_DIR"
    fi
    return 0
}

TEMP_DIR=$(mktemp -d "/tmp/backhaul_route.XXXXXX") || { echo "Failed to create temp dir"; exit 1; }
init_script_dirs "backhaul" "${CURRENT_TIME}"
trap cleanup EXIT

clear_screen() {
    if [ -t 1 ] && command -v clear >/dev/null 2>&1; then
        clear || true
    fi
}

# ------------------------------------------------------------------------------
# 2. 测试目标库
# ------------------------------------------------------------------------------
declare -A TARGETS=(
    # 中国大陆 (核心骨干网)
    [cn_telecom_bj]="219.141.136.12|北京电信"
    [cn_telecom_sh]="202.96.209.133|上海电信"
    [cn_telecom_gz]="58.60.188.222|广州电信"
    [cn_unicom_bj]="202.106.50.1|北京联通"
    [cn_unicom_sh]="210.22.97.1|上海联通"
    [cn_unicom_gz]="221.5.203.98|广州联通"
    [cn_mobile_bj]="221.179.155.161|北京移动"
    [cn_mobile_sh]="211.136.112.200|上海移动"
    [cn_mobile_gz]="120.196.165.24|广州移动"
    [cn_edu]="202.112.0.36|教育网(CERNET)"
    # 国际热门
    [asia_hk]="1.1.1.1|香港 (Cloudflare)"
    [asia_jp]="1.0.0.1|日本 (Cloudflare)"
    [asia_sg]="8.8.8.8|新加坡 (Google)"
    [asia_kr]="168.126.63.1|韩国 (KT)"
    [na_us_la]="4.2.2.1|美国洛杉矶 (Level3)"
    [na_us_ny]="4.2.2.2|美国纽约 (Level3)"
    [eu_de]="217.79.181.1|德国 (Hetzner)"
    [eu_uk]="8.8.4.4|英国 (Google)"
)

LOCAL_INFO_LOADED=false
LOCAL_IP="未知"
LOCAL_COUNTRY="未知"
LOCAL_ISP="未知"
LOCAL_AS="未知"

# ------------------------------------------------------------------------------
# 3. 辅助函数
# ------------------------------------------------------------------------------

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

check_dependencies() {
    local deps=("traceroute" "mtr" "ping" "curl")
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
        print_warn "缺少依赖（已跳过安装）: ${missing[*]}"
        return 0
    fi

    print_warn "安装缺失依赖: ${missing[*]}"
    if command -v apt-get >/dev/null 2>&1; then
        apt-get update -qq >> "$LOG_FILE" 2>&1 || true
        apt-get install -y traceroute mtr-tiny iputils-ping dnsutils curl >> "$LOG_FILE" 2>&1 || true
    elif command -v yum >/dev/null 2>&1; then
        yum install -y traceroute mtr iputils bind-utils curl >> "$LOG_FILE" 2>&1 || true
    elif command -v apk >/dev/null 2>&1; then
        apk add --no-cache traceroute mtr iputils bind-tools curl >> "$LOG_FILE" 2>&1 || true
    fi
}

get_local_info() {
    if [ "$LOCAL_INFO_LOADED" = true ]; then
        return 0
    fi
    LOCAL_INFO_LOADED=true

    print_info "获取本机网络信息..."
    local ip="" raw="" country="" isp="" as_info=""

    if command -v curl >/dev/null 2>&1; then
        ip=$(curl -fsSL -4 --connect-timeout 3 --max-time 5 "https://api.ip.sb/ip" 2>/dev/null | tr -d '[:space:]' || true)
        [ -n "$ip" ] || ip=$(curl -fsSL -4 --connect-timeout 3 --max-time 5 "https://ifconfig.me/ip" 2>/dev/null | tr -d '[:space:]' || true)

        # 1) api.ip.sb (HTTPS)
        raw=$(curl -fsSL --connect-timeout 3 --max-time 5 "https://api.ip.sb/geoip" 2>/dev/null || true)
        if [ -n "$raw" ]; then
            country=$(extract_json_string "$raw" "country")
            isp=$(extract_json_string "$raw" "isp")
            as_info=$(extract_json_string "$raw" "asn_organization")
        fi
        # 2) ipapi.co (HTTPS)
        if [ -z "$country" ]; then
            raw=$(curl -fsSL --connect-timeout 3 --max-time 5 "https://ipapi.co/json/" 2>/dev/null || true)
            if [ -n "$raw" ]; then
                country=$(extract_json_string "$raw" "country_name")
                isp=$(extract_json_string "$raw" "org")
                as_info=$(extract_json_string "$raw" "asn")
            fi
        fi
        # 3) ipinfo.io (HTTPS)
        if [ -z "$country" ]; then
            raw=$(curl -fsSL --connect-timeout 3 --max-time 5 "https://ipinfo.io/json" 2>/dev/null || true)
            if [ -n "$raw" ]; then
                country=$(extract_json_string "$raw" "country")
                isp=$(extract_json_string "$raw" "org")
            fi
        fi
    fi

    LOCAL_IP="${ip:-未知}"
    LOCAL_COUNTRY="${country:-未知}"
    LOCAL_ISP="${isp:-未知}"
    LOCAL_AS="${as_info:-未知}"

    echo -e "  ${CYAN}本机 IP:${NC} ${LOCAL_IP} (${LOCAL_COUNTRY})"
    echo -e "  ${CYAN}运营商 :${NC} ${LOCAL_ISP} | AS: ${LOCAL_AS}"
    echo ""

    {
        echo "=== 本机信息 ==="
        echo "IP: ${LOCAL_IP}"
        echo "位置: ${LOCAL_COUNTRY}"
        echo "ISP: ${LOCAL_ISP} / ${LOCAL_AS}"
        echo "时间: $(date '+%Y-%m-%d %H:%M:%S')"
        echo ""
    } >> "$REPORT_FILE"
}

# ------------------------------------------------------------------------------
# 4. 核心路由分析
# ------------------------------------------------------------------------------

analyze_route_type() {
    local trace_output="$1"
    local type="普通线路"
    local color="$NC"

    if printf '%s' "$trace_output" | grep -qE "59\.43\."; then
        if printf '%s' "$trace_output" | grep -qE "202\.97\."; then
            type="电信 CN2 GT"
            color="$PURPLE"
        else
            type="电信 CN2 GIA"
            color="$GREEN"
        fi
    elif printf '%s' "$trace_output" | grep -qE "202\.97\."; then
        type="电信 163 骨干"
        color="$BLUE"
    elif printf '%s' "$trace_output" | grep -qE "(218\.105\.|210\.78\.|AS9929|9929)"; then
        type="联通 9929 (AS9929)"
        color="$GREEN"
    elif printf '%s' "$trace_output" | grep -qE "(219\.158\.|AS4837|4837)"; then
        type="联通 4837 (AS4837)"
        color="$BLUE"
    elif printf '%s' "$trace_output" | grep -qE "(223\.5\.|223\.6\.|CMI|cmi)"; then
        type="移动 CMI"
        color="$YELLOW"
    fi

    echo -e "${color}${type}${NC}"
}

test_single_target() {
    local ip="$1"
    local name="$2"

    if ! command -v ping >/dev/null 2>&1; then
        printf "%-16s | %-15s | ${YELLOW}%-6s${NC} | %-8s | %-6s | %-15s\n" \
            "${name:0:16}" "$ip" "跳过" "-" "-" "缺少 ping"
        return 0
    fi

    local ping_res="" loss="" latency=""
    ping_res=$(ping -c 4 -W 1 "$ip" 2>&1 || true)
    loss=$(printf '%s\n' "$ping_res" | sed -n 's/.* \([0-9][0-9.]*\)% packet loss.*/\1/p' | head -n 1)
    loss="${loss:-100}"
    latency=$(printf '%s\n' "$ping_res" | awk -F'/' '/min\/avg\/max/ { print $5; exit }')

    if [ -z "$latency" ]; then
        printf "%-16s | %-15s | ${RED}%-6s${NC} | ${RED}%-8s${NC} | %-6s | %-15s\n" \
            "${name:0:16}" "$ip" "100%" "超时" "-" "-"
        return 0
    fi

    if [ "$TEST_MODE" = "fast" ]; then
        printf "%-16s | %-15s | %-6s | %-8s | %-6s | %-15s\n" \
            "${name:0:16}" "$ip" "${loss}%" "${latency}ms" "-" "跳过"
        echo "${name} (${ip}): Loss=${loss}%, Latency=${latency}ms (Fast)" >> "$REPORT_FILE"
        return 0
    fi

    local trace_out="" hops="-" route_type="未检测"
    if command -v traceroute >/dev/null 2>&1; then
        local -a trace_cmd=(traceroute -I -n -w 1 -q 1 -m "${MAX_HOPS}" "$ip")
        case "$TRACE_METHOD" in
            tcp) trace_cmd=(traceroute -T -n -w 1 -q 1 -m "${MAX_HOPS}" "$ip") ;;
            udp) trace_cmd=(traceroute -U -n -w 1 -q 1 -m "${MAX_HOPS}" "$ip") ;;
        esac
        trace_out=$("${trace_cmd[@]}" 2>&1 || true)
        hops=$(printf '%s\n' "$trace_out" | awk '/^[[:space:]]*[0-9]+/ { last=$1 } END { print (last ? last : "-") }')
        route_type=$(analyze_route_type "$trace_out" || echo "普通线路")
    else
        route_type="缺少 traceroute"
    fi

    if [ "$TEST_MODE" = "full" ] && command -v mtr >/dev/null 2>&1; then
        mtr -r -n -c 10 "$ip" >> "$REPORT_FILE" 2>&1 || true
    fi

    local lat_color="$GREEN"
    if awk -v l="$latency" 'BEGIN { exit !((l + 0) > 300) }'; then
        lat_color="$RED"
    elif awk -v l="$latency" 'BEGIN { exit !((l + 0) > 150) }'; then
        lat_color="$YELLOW"
    fi

    printf "%-16s | %-15s | %-6s | ${lat_color}%-8s${NC} | %-6s | %b\n" \
        "${name:0:16}" "$ip" "${loss}%" "${latency}ms" "$hops" "$route_type"

    {
        echo "--- ${name} (${ip}) ---"
        echo "Loss: ${loss}%, Latency: ${latency} ms, Hops: ${hops}"
        [ -n "$trace_out" ] && echo "$trace_out"
        echo ""
    } >> "$REPORT_FILE"
}

# ------------------------------------------------------------------------------
# 5. 批量测试逻辑
# ------------------------------------------------------------------------------

run_batch_test() {
    local filter="$1"
    local title="$2"

    print_title "测试组: ${title}"
    echo "---------------------------------------------------------------------------------"
    printf "%-16s | %-15s | %-6s | %-8s | %-6s | %-15s\n" "目标" "IP地址" "丢包" "延迟" "跳数" "线路类型"
    echo "---------------------------------------------------------------------------------"

    local key="" ip="" name=""
    while IFS= read -r key; do
        if [[ "$key" == "${filter}"* ]]; then
            IFS='|' read -r ip name <<< "${TARGETS[$key]}"
            test_single_target "$ip" "$name" || true
        fi
    done < <(printf '%s\n' "${!TARGETS[@]}" | sort)

    echo "---------------------------------------------------------------------------------"
    echo ""
}

resolve_hostname() {
    local host_arg="$1"
    local resolved=""
    if command -v getent >/dev/null 2>&1; then
        resolved=$(getent ahostsv4 "$host_arg" 2>/dev/null | awk 'NR==1 { print $1 }' || true)
    fi
    if [ -z "$resolved" ] && command -v dig >/dev/null 2>&1; then
        resolved=$(dig +short +time=3 +tries=1 A "$host_arg" 2>/dev/null | grep -E '^([0-9]{1,3}\.){3}[0-9]{1,3}$' | head -n 1 || true)
    fi
    if [ -z "$resolved" ] && command -v host >/dev/null 2>&1; then
        resolved=$(host -t A "$host_arg" 2>/dev/null | awk '/has address/ { print $4; exit }' || true)
    fi
    printf '%s' "$resolved"
}

custom_test() {
    print_title "自定义目标回程测试"
    local target="" name=""
    read -r -p "请输入目标 IP 或域名: " target || return 0
    read -r -p "请输入备注名称 (可选): " name || true
    [ -z "$name" ] && name="Custom"

    if ! [[ "$target" =~ ^[A-Za-z0-9._-]+$ ]]; then
        print_error "目标格式不合法: ${target}"
        return 0
    fi

    if ! [[ "$target" =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}$ ]]; then
        print_info "正在解析域名 ${target} ..."
        local resolved=""
        resolved=$(resolve_hostname "$target")
        if [ -n "$resolved" ]; then
            print_info "解析成功: ${resolved}"
            target="$resolved"
        else
            print_error "域名解析失败: ${target}"
            return 0
        fi
    fi

    echo "---------------------------------------------------------------------------------"
    printf "%-16s | %-15s | %-6s | %-8s | %-6s | %-15s\n" "目标" "IP地址" "丢包" "延迟" "跳数" "线路类型"
    echo "---------------------------------------------------------------------------------"
    test_single_target "$target" "$name" || true
    echo "---------------------------------------------------------------------------------"

    if command -v mtr >/dev/null 2>&1; then
        print_info "正在执行 MTR 深度测试..."
        mtr -r -n -c 10 "$target" || true
    fi
}

# ------------------------------------------------------------------------------
# 6. 交互菜单与入口
# ------------------------------------------------------------------------------

interactive_menu() {
    while true; do
        clear_screen
        print_header "VPS 回程路由可视化测试 (v2.0.0)"
        get_local_info

        echo -e "${CYAN}请选择测试模式:${NC}"
        print_menu_item "1" "中国大陆三网" "电信 / 联通 / 移动 / 教育网"
        print_menu_item "2" "亚太地区" "HK / JP / SG / KR"
        print_menu_item "3" "欧美地区" "US / DE / UK"
        print_menu_item "4" "完整全量测试" "中国大陆 + 亚太 + 欧美"
        print_menu_item "5" "自定义 IP 测试" "指定 IP 或域名 + MTR"
        print_menu_item "6" "快速 Ping 模式" "仅测延迟与丢包，不跑路由追踪"
        print_menu_item "0" "退出" ""
        echo ""

        if ! read_menu_choice "请输入选项 [0-6]: "; then
            return 0
        fi
        local choice="${MENU_CHOICE}"
        TEST_MODE="standard"

        case "$choice" in
            1)
                [ "$TRACE_METHOD" = "icmp" ] && check_root
                run_batch_test "cn" "中国大陆方向"
                ;;
            2)
                [ "$TRACE_METHOD" = "icmp" ] && check_root
                run_batch_test "asia" "亚太地区"
                ;;
            3)
                [ "$TRACE_METHOD" = "icmp" ] && check_root
                run_batch_test "na" "北美地区"
                run_batch_test "eu" "欧洲地区"
                ;;
            4)
                [ "$TRACE_METHOD" = "icmp" ] && check_root
                run_batch_test "cn" "中国大陆"
                run_batch_test "asia" "亚太"
                run_batch_test "na" "北美"
                run_batch_test "eu" "欧洲"
                ;;
            5)
                [ "$TRACE_METHOD" = "icmp" ] && check_root
                custom_test
                ;;
            6)
                TEST_MODE="fast"
                run_batch_test "cn" "中国大陆 (Ping Only)"
                ;;
            0)
                return 0
                ;;
            *)
                print_error "无效输入，请输入 0-6"
                sleep 1
                continue
                ;;
        esac

        print_success "测试结束！"
        print_info "详细追踪日志已保存至: $REPORT_FILE"
        pause_for_menu
    done
}

main() {
    local mode=""

    while [ $# -gt 0 ]; do
        case "${1}" in
            --help|-h)
                echo "Usage: bash backhaul_route_test.sh [--cn | --all | --fast] [--skip-install]"
                return 0
                ;;
            --skip-install)
                SKIP_INSTALL=true
                shift
                ;;
            --cn|--all|--fast)
                if [ -n "${mode}" ]; then
                    print_error "只能指定一种测试模式"
                    return 1
                fi
                mode="$1"
                shift
                ;;
            *)
                print_error "无效参数: $1"
                return 1
                ;;
        esac
    done

    check_dependencies

    if [ -n "${mode}" ]; then
        get_local_info
        case "${mode}" in
            --cn)
                [ "$TRACE_METHOD" = "icmp" ] && check_root
                run_batch_test "cn" "China"
                return 0
                ;;
            --all)
                [ "$TRACE_METHOD" = "icmp" ] && check_root
                run_batch_test "cn" "China"
                run_batch_test "asia" "Asia"
                run_batch_test "na" "North America"
                run_batch_test "eu" "Europe"
                return 0
                ;;
            --fast)
                TEST_MODE="fast"
                run_batch_test "cn" "China (Fast)"
                return 0
                ;;
        esac
    else
        interactive_menu
    fi
}

main "$@"
