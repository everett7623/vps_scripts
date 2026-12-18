#!/bin/bash
set -euo pipefail
export DEBIAN_FRONTEND="${DEBIAN_FRONTEND:-noninteractive}"
# ==============================================================================
# 脚本名称: bandwidth_test.sh
# 仓库地址: https://github.com/everett7623/vps_scripts
# 脚本路径: scripts/network_test/bandwidth_test.sh
# 描述: VPS 带宽性能测试工具 (v2.1.0 稳定加固版)
#       【功能列表】
#       1. 智能区域检测：多源 HTTPS GeoIP 回退，自动识别国内/海外 VPS。
#       2. Speedtest：自动最近节点 + 区域代表节点 + 自定义 ID，非交互 EULA 护栏。
#       3. iperf3：集成公网 iperf3 服务器，测试纯净带宽。
#       4. 回程质量：针对海外 VPS，提供中国方向（电信/联通/移动/香港）延迟丢包测试。
#       5. CDN 测速：主流在服 CDN 节点下载速度测试。
#       6. 稳定性测试：连续 5 次采样计算平均速率与波动率。
# 作者: everettlabs
# 更新日期: 2026-12-19
# ==============================================================================

# ------------------------------------------------------------------------------
# 1. 环境初始化
# ------------------------------------------------------------------------------

SCRIPT_PATH=$(readlink -f "$0")
SCRIPT_DIR=$(dirname "$SCRIPT_PATH")
PROJECT_ROOT=$(dirname "$(dirname "$SCRIPT_DIR")")

CURRENT_TIME=$(date +%Y%m%d_%H%M%S)

# 默认参数
TEST_MODE="unknown"
VPS_LOCATION="unknown"
VPS_COUNTRY="未知"
VPS_ISP="未知"
SKIP_INSTALL=false
SPEEDTEST_TIMEOUT="${SPEEDTEST_TIMEOUT:-30}"
CDN_TIMEOUT="${CDN_TIMEOUT:-12}"
SPEEDTEST_CLI_CHECKED=false
SPEEDTEST_CLI_OK=false
ENV_INITIALIZED=false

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
    # [远程模式回退] 定义必需的 UI 和辅助函数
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

TEMP_DIR=$(mktemp -d "/tmp/bandwidth_test.XXXXXX") || { echo "Failed to create temp dir"; exit 1; }
init_script_dirs "bandwidth" "${CURRENT_TIME}"
trap cleanup EXIT

clear_screen() {
    if [ -t 1 ] && command -v clear >/dev/null 2>&1; then
        clear || true
    fi
}

# ------------------------------------------------------------------------------
# 2. POSIX 文本提取与辅助工具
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

extract_json_section_number() {
    local json="$1"
    local section="$2"
    local key="$3"
    printf '%s' "$json" | tr '\r\n' '  ' \
        | sed -n "s/.*\"${section}\"[[:space:]]*:[[:space:]]*{[^}]*\"${key}\"[[:space:]]*:[[:space:]]*\([0-9][0-9.]*\).*/\1/p" \
        | head -n 1
}

run_repo_setup_script() {
    local url="$1"
    local script_file=""

    script_file=$(mktemp "${TEMP_DIR}/repo-setup.XXXXXX") || return 1
    if ! curl -fsSL "${url}" -o "${script_file}" || ! bash -n "${script_file}"; then
        rm -f -- "${script_file}"
        return 1
    fi
    local exit_code=0
    bash "${script_file}" || exit_code=$?
    rm -f -- "${script_file}"
    return "${exit_code}"
}

# ------------------------------------------------------------------------------
# 3. 节点配置与初始化
# ------------------------------------------------------------------------------
declare -A SPEEDTEST_SERVERS=()
declare -a SPEEDTEST_ORDER=()
declare -a QUICK_SERVER_KEYS=()

detect_geoip() {
    local raw=""
    local country=""
    local country_code=""
    local isp=""

    if command -v curl >/dev/null 2>&1; then
        # 1) 主源: ipapi.co (可能对部分数据中心 IP 限流)
        raw=$(curl -fsSL --connect-timeout 3 --max-time 5 "https://ipapi.co/json/" 2>/dev/null || true)
        if [ -n "$raw" ]; then
            country=$(extract_json_string "$raw" "country_name")
            country_code=$(extract_json_string "$raw" "country_code")
            isp=$(extract_json_string "$raw" "org")
        fi

        # 2) 回退源 1: api.ip.sb
        if [ -z "$country" ]; then
            raw=$(curl -fsSL --connect-timeout 3 --max-time 5 "https://api.ip.sb/geoip" 2>/dev/null || true)
            if [ -n "$raw" ]; then
                country=$(extract_json_string "$raw" "country")
                country_code=$(extract_json_string "$raw" "country_code")
                isp=$(extract_json_string "$raw" "organization")
                [ -n "$isp" ] || isp=$(extract_json_string "$raw" "isp")
            fi
        fi

        # 3) 回退源 2: ipinfo.io
        if [ -z "$country" ]; then
            raw=$(curl -fsSL --connect-timeout 3 --max-time 5 "https://ipinfo.io/json" 2>/dev/null || true)
            if [ -n "$raw" ]; then
                country=$(extract_json_string "$raw" "country")
                country_code="$country"
                isp=$(extract_json_string "$raw" "org")
            fi
        fi
    fi

    if [ -n "$country" ] && [ -n "$country_code" ] && [ "$country" != "$country_code" ]; then
        VPS_COUNTRY="${country} (${country_code})"
    elif [ -n "$country" ]; then
        VPS_COUNTRY="${country}"
    else
        VPS_COUNTRY="未知"
    fi
    VPS_ISP="${isp:-未知}"
}

# 智能检测 VPS 位置并加载对应节点
detect_and_init_servers() {
    print_title "检测 VPS 网络环境"

    # 检测到中国 DNS 的连通性
    local cn_check="0"
    if command -v ping >/dev/null 2>&1; then
        cn_check=$(ping -c 2 -W 2 114.114.114.114 2>/dev/null | grep -c "time=" || true)
    fi

    detect_geoip
    echo -e "  位置: ${GREEN}${VPS_COUNTRY}${NC} | 运营商: ${BLUE}${VPS_ISP}${NC}"

    # 判断逻辑：Ping 通 114 且 IP 归属中国 -> 国内模式，否则 -> 海外模式
    if [ "${cn_check:-0}" -ge 1 ] && printf '%s' "$VPS_COUNTRY" | grep -qiE "(China|\(CN\)|^CN$)"; then
        TEST_MODE="domestic"
        VPS_LOCATION="CN"
        print_info "当前模式: 国内 VPS (加载国内优化节点)"

        SPEEDTEST_SERVERS=(
            [cn_ct_js]="5396|江苏电信"
            [cn_ct_sc]="23844|四川电信"
            [cn_cu_sh]="24447|上海联通"
            [cn_cu_hn]="4870|湖南联通"
            [cn_cm_js]="27249|江苏移动"
            [cn_cm_bj]="25858|北京移动"
        )
        SPEEDTEST_ORDER=(cn_ct_js cn_ct_sc cn_cu_sh cn_cu_hn cn_cm_js cn_cm_bj)
        QUICK_SERVER_KEYS=(cn_ct_js cn_cu_sh cn_cm_js cn_cm_bj)
    else
        TEST_MODE="international"
        VPS_LOCATION="OVERSEAS"
        print_info "当前模式: 海外 VPS (加载回程优化节点)"

        SPEEDTEST_SERVERS=(
            # 亚洲优化
            [hk_hgc]="32155|香港 HGC"
            [hk_stc]="13538|香港 STC"
            [tw_cht]="3417|台湾中华电信"
            [jp_tokyo]="48463|日本东京 (IPA)"
            [jp_osaka]="44950|日本大阪 (Rakuten)"
            [sg_singtel]="18458|新加坡 Singtel"
            [kr_seoul]="6527|韩国首尔 (KISTI)"
            # 欧美核心
            [us_la]="18531|美国洛杉矶 (Wave)"
            [us_sj]="35055|美国圣何塞 (GSL)"
            [us_ny]="5029|美国纽约 (AT&T)"
            [uk_london]="51838|英国伦敦 (Community)"
            [de_frankfurt]="31622|德国法兰克福"
            [au_sydney]="2225|澳洲悉尼"
        )
        SPEEDTEST_ORDER=(
            hk_hgc hk_stc tw_cht jp_tokyo jp_osaka sg_singtel kr_seoul
            us_la us_sj us_ny uk_london de_frankfurt au_sydney
        )
        QUICK_SERVER_KEYS=(jp_tokyo sg_singtel us_la de_frankfurt)
    fi

    ENV_INITIALIZED=true
}

install_tools() {
    if [ "${SKIP_INSTALL}" = true ]; then
        print_info "已跳过自动安装依赖（--skip-install）"
        return 0
    fi

    # Speedtest
    if ! command -v speedtest >/dev/null 2>&1; then
        print_info "安装 Speedtest CLI..."
        if command -v apt-get >/dev/null 2>&1; then
            run_repo_setup_script "https://packagecloud.io/install/repositories/ookla/speedtest-cli/script.deb.sh" >> "$LOG_FILE" 2>&1 || true
            apt-get install -y speedtest >> "$LOG_FILE" 2>&1 || true
        elif command -v yum >/dev/null 2>&1; then
            run_repo_setup_script "https://packagecloud.io/install/repositories/ookla/speedtest-cli/script.rpm.sh" >> "$LOG_FILE" 2>&1 || true
            yum install -y speedtest >> "$LOG_FILE" 2>&1 || true
        else
            local arch
            arch=$(uname -m)
            if [ "$arch" = "x86_64" ]; then
                arch="x86_64"
            else
                arch="aarch64"
            fi
            curl -fsSL --connect-timeout 10 --max-time 60 -o "$TEMP_DIR/speedtest.tgz" \
                "https://install.speedtest.net/app/cli/ookla-speedtest-1.2.0-linux-${arch}.tgz" >> "$LOG_FILE" 2>&1 || true
            if [ -f "$TEMP_DIR/speedtest.tgz" ]; then
                tar -xzf "$TEMP_DIR/speedtest.tgz" -C "$TEMP_DIR" >> "$LOG_FILE" 2>&1 || true
                if [ -f "$TEMP_DIR/speedtest" ]; then
                    case "$(od -An -N4 -tx1 "$TEMP_DIR/speedtest" | tr -d ' \n')" in
                        7f454c46)
                            install -m 0755 "$TEMP_DIR/speedtest" /usr/local/bin/speedtest || true
                            ;;
                        *)
                            print_warn "Speedtest CLI 下载内容不是 ELF 二进制，已跳过安装"
                            ;;
                    esac
                fi
            fi
        fi
        if command -v speedtest >/dev/null 2>&1; then
            speedtest --accept-license --accept-gdpr --version </dev/null >> "$LOG_FILE" 2>&1 || true
        else
            print_warn "Speedtest CLI 安装失败，将跳过相关测速"
        fi
    fi

    # iperf3 & 基础工具
    if ! command -v iperf3 >/dev/null 2>&1 || ! command -v curl >/dev/null 2>&1; then
        print_info "安装 iperf3 及基础工具..."
        if command -v apt-get >/dev/null 2>&1; then
            apt-get install -y iperf3 curl >> "$LOG_FILE" 2>&1 || true
        elif command -v yum >/dev/null 2>&1; then
            yum install -y iperf3 curl >> "$LOG_FILE" 2>&1 || true
        elif command -v apk >/dev/null 2>&1; then
            apk add iperf3 curl >> "$LOG_FILE" 2>&1 || true
        fi
    fi
}

check_speedtest_cli() {
    if [ "${SPEEDTEST_CLI_CHECKED}" = true ]; then
        [ "${SPEEDTEST_CLI_OK}" = true ]
        return $?
    fi

    SPEEDTEST_CLI_CHECKED=true
    if ! command -v speedtest >/dev/null 2>&1; then
        SPEEDTEST_CLI_OK=false
        return 1
    fi

    local ver_out=""
    ver_out=$(speedtest --version </dev/null 2>&1 || true)
    if printf '%s' "$ver_out" | grep -qi "speedtest-cli"; then
        print_warn "检测到不兼容的 Python 版 speedtest-cli，请安装官方 Ookla Speedtest CLI"
        SPEEDTEST_CLI_OK=false
        return 1
    fi

    SPEEDTEST_CLI_OK=true
    return 0
}

# ------------------------------------------------------------------------------
# 4. 核心测试模块
# ------------------------------------------------------------------------------

# [模块1] Speedtest 测速
run_speedtest_single() {
    local id="$1"
    local name="$2"

    if ! check_speedtest_cli; then
        echo -e "  ${YELLOW}[跳过]${NC} $name - speedtest 不可用"
        return 0
    fi

    if [ "$id" = "auto" ]; then
        echo -ne "  正在测试: ${CYAN}${name}${NC} ... "
    else
        echo -ne "  正在测试: ${CYAN}${name}${NC} (ID:${id}) ... "
    fi

    local res=""
    local -a cmd=(speedtest --accept-license --accept-gdpr --format=json)
    if [ "$id" != "auto" ]; then
        cmd+=(--server-id="$id")
    fi

    if command -v timeout >/dev/null 2>&1; then
        res=$(timeout "${SPEEDTEST_TIMEOUT}" "${cmd[@]}" </dev/null 2>/dev/null || true)
    else
        res=$("${cmd[@]}" </dev/null 2>/dev/null || true)
    fi

    if [ -n "$res" ]; then
        local dl_bps=""
        local ul_bps=""
        local ping=""
        local dl="0.00"
        local ul="0.00"
        local server_name=""

        dl_bps=$(extract_json_section_number "$res" "download" "bandwidth")
        ul_bps=$(extract_json_section_number "$res" "upload" "bandwidth")
        ping=$(extract_json_section_number "$res" "ping" "latency")

        if [ -n "$dl_bps" ]; then
            dl=$(awk -v b="$dl_bps" 'BEGIN { printf "%.2f", (b * 8) / 1000000 }')
        fi
        if [ -n "$ul_bps" ]; then
            ul=$(awk -v b="$ul_bps" 'BEGIN { printf "%.2f", (b * 8) / 1000000 }')
        fi

        if [ "$id" = "auto" ]; then
            server_name=$(extract_json_string "$res" "location")
            if [ -n "$server_name" ]; then
                name="${name} (${server_name})"
            fi
        fi

        if [ -n "$ping" ]; then
            echo -ne "\r"
            printf "  %-24s | 延迟: ${CYAN}%-8s${NC} | 下行: ${GREEN}%-11s${NC} | 上行: ${BLUE}%-11s${NC}\n" \
                "${name:0:24}" "${ping}ms" "${dl} Mbps" "${ul} Mbps"
            printf '%s | Ping: %sms | DL: %s Mbps | UL: %s Mbps\n' "$name" "$ping" "$dl" "$ul" >> "$REPORT_FILE"
            return 0
        fi
    fi

    echo -e "\r  ${RED}[失败]${NC} $name - 节点不可用或超时                    "
    log "Speedtest failed or timed out: $name (ID:$id)"
    # 单点失败不终止整轮测试（set -e 兼容）
    return 0
}

run_quick_speedtest() {
    local id="auto"
    local name="自动最近节点"
    run_speedtest_single "$id" "$name" || true

    local k=""
    for k in "${QUICK_SERVER_KEYS[@]}"; do
        IFS='|' read -r id name <<< "${SPEEDTEST_SERVERS[$k]}"
        run_speedtest_single "$id" "$name" || true
    done
}

run_all_speedtest() {
    local id="auto"
    local name="自动最近节点"
    run_speedtest_single "$id" "$name" || true

    local k=""
    for k in "${SPEEDTEST_ORDER[@]}"; do
        IFS='|' read -r id name <<< "${SPEEDTEST_SERVERS[$k]}"
        run_speedtest_single "$id" "$name" || true
    done
}

# [模块2] iperf3 测速
test_iperf3_batch() {
    print_title "iperf3 公网带宽测试"

    if ! command -v iperf3 >/dev/null 2>&1; then
        print_warn "未安装 iperf3，已跳过公网带宽测试"
        return 0
    fi

    local -a iperf_servers=(
        "ping.online.net|5200|法国 Online.net"
        "iperf.he.net|5201|美国 HE.net"
        "bouygues.iperf.fr|5206|法国 Bouygues"
    )

    local entry="" host="" port="" name="" result="" bps="" mbps=""
    for entry in "${iperf_servers[@]}"; do
        IFS='|' read -r host port name <<< "$entry"
        echo -ne "  测试: ${CYAN}${name}${NC} ... "

        if command -v timeout >/dev/null 2>&1; then
            result=$(timeout 15 iperf3 -c "$host" -p "$port" -t 5 -J </dev/null 2>/dev/null || true)
        else
            result=$(iperf3 -c "$host" -p "$port" -t 5 -J </dev/null 2>/dev/null || true)
        fi
        bps=$(printf '%s\n' "$result" | awk -F':' '/"bits_per_second"/ { gsub(/[^0-9.]/, "", $2); if ($2 != "") val=$2 } END { print val }')

        if [ -n "$bps" ]; then
            mbps=$(awk -v b="$bps" 'BEGIN { printf "%.2f", b / 1000000 }')
            echo -e "${GREEN}${mbps} Mbps${NC}"
            printf 'iperf3 - %s | DL: %s Mbps\n' "$name" "$mbps" >> "$REPORT_FILE"
        else
            echo -e "${RED}连接超时${NC}"
        fi
    done
}

# [模块3] CDN 节点测速
test_cdn_download() {
    print_title "CDN 节点下载测速"

    if ! command -v curl >/dev/null 2>&1; then
        print_warn "未安装 curl，已跳过 CDN 测速"
        return 0
    fi

    local -a cdn_nodes=(
        "https://speed.cloudflare.com/__down?bytes=25000000|Cloudflare Global"
        "https://proof.ovh.net/files/10Mb.dat|OVH France"
        "https://hnd-jp-ping.vultr.com/vultr.com.100MB.bin|Vultr Tokyo"
        "https://sgp-ping.vultr.com/vultr.com.100MB.bin|Vultr Singapore"
        "https://lax-ca-us-ping.vultr.com/vultr.com.100MB.bin|Vultr Los Angeles"
    )

    local entry="" url="" name="" metrics="" code="" size="" speed_bps="" mbps=""
    for entry in "${cdn_nodes[@]}"; do
        IFS='|' read -r url name <<< "$entry"
        echo -ne "  ${CYAN}${name}${NC} ... "

        metrics=$(curl -sSL --connect-timeout 5 --max-time "${CDN_TIMEOUT}" \
            -o /dev/null -w '%{http_code} %{size_download} %{speed_download}' "$url" 2>/dev/null || true)
        code=$(printf '%s' "$metrics" | awk '{print $1}')
        size=$(printf '%s' "$metrics" | awk '{print $2}')
        speed_bps=$(printf '%s' "$metrics" | awk '{print $3}')

        if [[ "${code:-}" =~ ^20[06]$ ]] && [ -n "${size:-}" ] && awk -v s="${size:-0}" -v sp="${speed_bps:-0}" 'BEGIN { exit !((s + 0) > 0 && (sp + 0) > 0) }'; then
            mbps=$(awk -v sp="$speed_bps" 'BEGIN { printf "%.2f", (sp * 8) / 1000000 }')
            echo -e "${GREEN}${mbps} Mbps${NC}"
            printf 'CDN - %s | DL: %s Mbps\n' "$name" "$mbps" >> "$REPORT_FILE"
        else
            echo -e "${RED}超时或不可用${NC}"
        fi
    done
}

# [模块4] 回程质量测试 (海外特供)
test_china_route() {
    if [ "$TEST_MODE" != "international" ]; then
        print_info "国内模式无需执行海外回程质量测试"
        return 0
    fi

    print_title "回程线路质量测试 (Ping/丢包)"

    if ! command -v ping >/dev/null 2>&1; then
        print_warn "未安装 ping，已跳过回程质量测试"
        return 0
    fi

    local -a cn_targets=(
        "202.101.172.35|上海电信"
        "123.123.123.123|北京联通"
        "120.196.165.24|广东移动"
        "47.52.0.1|阿里云香港"
    )

    local entry="" ip="" name="" res="" loss="" loss_int="" avg="" color=""
    for entry in "${cn_targets[@]}"; do
        IFS='|' read -r ip name <<< "$entry"
        echo -ne "  测试: ${CYAN}${name}${NC} ... "

        res=$(ping -c 10 -W 2 "$ip" 2>/dev/null || true)
        loss=$(printf '%s\n' "$res" | sed -n 's/.* \([0-9][0-9.]*\)% packet loss.*/\1/p' | head -n 1)
        avg=$(printf '%s\n' "$res" | awk -F'/' '/min\/avg\/max/ { print $5; exit }')
        loss="${loss:-100}"
        loss_int="${loss%%.*}"
        loss_int="${loss_int:-100}"

        if [ "$loss_int" -lt 100 ] && [ -n "$avg" ]; then
            color="$GREEN"
            [ "$loss_int" -gt 0 ] && color="$YELLOW"
            [ "$loss_int" -gt 10 ] && color="$RED"

            echo -e "延迟: ${CYAN}${avg}ms${NC} | 丢包: ${color}${loss}%${NC}"
            printf 'Route - %s | Latency: %sms | Loss: %s%%\n' "$name" "$avg" "$loss" >> "$REPORT_FILE"
        else
            echo -e "${RED}无法连接${NC}"
        fi
    done
}

# [模块5] 稳定性测试
test_stability() {
    print_title "带宽稳定性波动测试 (5次)"

    if ! command -v curl >/dev/null 2>&1; then
        print_warn "未安装 curl，已跳过稳定性测试"
        return 0
    fi

    local url="https://speed.cloudflare.com/__down?bytes=10000000"
    local total="0" min="999999" max="0" ok_count=0
    local i="" metrics="" code="" size="" speed_bps="" speed=""

    for i in 1 2 3 4 5; do
        metrics=$(curl -sSL --connect-timeout 5 --max-time 15 \
            -o /dev/null -w '%{http_code} %{size_download} %{speed_download}' "$url" 2>/dev/null || true)
        code=$(printf '%s' "$metrics" | awk '{print $1}')
        size=$(printf '%s' "$metrics" | awk '{print $2}')
        speed_bps=$(printf '%s' "$metrics" | awk '{print $3}')

        if [[ "${code:-}" =~ ^20[06]$ ]] && awk -v s="${size:-0}" -v sp="${speed_bps:-0}" 'BEGIN { exit !((s + 0) > 0 && (sp + 0) > 0) }'; then
            speed=$(awk -v sp="$speed_bps" 'BEGIN { printf "%.2f", (sp * 8) / 1000000 }')
            printf "  [%d/5] 采样: ${CYAN}%s Mbps${NC}\n" "$i" "$speed"
            ok_count=$((ok_count + 1))
            total=$(awk -v t="$total" -v s="$speed" 'BEGIN { printf "%.4f", t + s }')
            min=$(awk -v m="$min" -v s="$speed" 'BEGIN { print (s < m) ? s : m }')
            max=$(awk -v m="$max" -v s="$speed" 'BEGIN { print (s > m) ? s : m }')
        else
            printf "  [%d/5] 采样: ${RED}失败${NC}\n" "$i"
        fi
    done

    if [ "$ok_count" -eq 0 ]; then
        print_warn "全部采样失败，无法计算稳定性指标"
        return 0
    fi

    local avg="" jitter=""
    avg=$(awk -v t="$total" -v n="$ok_count" 'BEGIN { printf "%.2f", t / n }')
    jitter=$(awk -v mx="$max" -v mn="$min" -v a="$avg" 'BEGIN { printf "%.2f", ((mx - mn) / (a + 0.01)) * 100 }')
    echo -e "\n  平均: ${GREEN}${avg} Mbps${NC} | 抖动: ${YELLOW}${jitter}%${NC} (成功 ${ok_count}/5 次)"
    printf 'Stability | Avg: %s Mbps | Jitter: %s%%\n' "$avg" "$jitter" >> "$REPORT_FILE"
}

# [模块6] 自定义节点
custom_speedtest() {
    print_title "自定义 Speedtest 节点"
    install_tools

    if ! check_speedtest_cli; then
        print_error "Speedtest CLI 不可用，无法执行自定义节点测速"
        return 0
    fi

    echo -e "${CYAN}正在搜索附近的节点...${NC}"
    speedtest --accept-license --accept-gdpr --servers </dev/null 2>/dev/null | head -n 15 || true
    echo ""

    local sid="" sname=""
    read -r -p "请输入 Server ID: " sid || return 0
    read -r -p "请输入备注名称 (可选): " sname || true
    [ -z "$sname" ] && sname="Custom-$sid"

    if [[ "$sid" =~ ^[0-9]+$ ]]; then
        run_speedtest_single "$sid" "$sname" || true
    else
        print_error "ID必须为数字"
    fi
}

# ------------------------------------------------------------------------------
# 5. 交互菜单与入口
# ------------------------------------------------------------------------------

init_report_header() {
    {
        echo "VPS Bandwidth Test Report"
        echo "Test Mode: ${TEST_MODE} | Location: ${VPS_COUNTRY} | ISP: ${VPS_ISP} | Time: $(date '+%Y-%m-%d %H:%M:%S')"
    } > "$REPORT_FILE"
}

generate_summary() {
    print_title "测试报告摘要"
    echo -e "  ${CYAN}报告路径:${NC} $REPORT_FILE"
    echo ""
    if [ -f "$REPORT_FILE" ]; then
        local ranked=""
        ranked=$(grep "Mbps" "$REPORT_FILE" 2>/dev/null | grep -v "Stability" \
            | awk '{
                mbps = 0
                for (i = 1; i <= NF; i++) {
                    if ($i == "Mbps" && i > 1) {
                        val = $(i - 1) + 0
                        if (val > mbps) mbps = val
                    }
                }
                printf "%012.2f\t%s\n", mbps, $0
            }' | sort -rn | head -n 3 | cut -f2- || true)

        if [ -n "$ranked" ]; then
            echo -e "  ${GREEN}性能排行 (Top 3):${NC}"
            printf '%s\n' "$ranked" | sed 's/^/    /'
        else
            echo -e "  ${YELLOW}暂无有效测速数据${NC}"
        fi
    fi
    echo ""
}

show_menu() {
    if [ "${ENV_INITIALIZED}" != true ]; then
        clear_screen
        print_header "VPS 全能带宽测试工具 (v2.1.0)"
        detect_and_init_servers
        install_tools
    fi

    while true; do
        clear_screen
        print_header "VPS 全能带宽测试工具 (v2.1.0)"
        echo -e "  位置: ${GREEN}${VPS_COUNTRY}${NC} | 运营商: ${BLUE}${VPS_ISP}${NC} | 模式: ${CYAN}${TEST_MODE}${NC}"
        echo ""
        echo -e "${CYAN}请选择测试类型:${NC}"
        print_menu_item "1" "快速测试" "Speedtest 自动 + 4 节点 + CDN"
        print_menu_item "2" "完整测试" "全节点 + iperf3 + 回程 + CDN + 稳定性"
        print_menu_item "3" "Speedtest 专项测试" "自动最近 + 全区域预设节点"
        print_menu_item "4" "iperf3 专项测试" "公网 iperf3 服务器"
        print_menu_item "5" "CDN 下载测速" "主流全球 CDN 节点"
        print_menu_item "6" "回程质量测试" "国内三网与香港 Ping/丢包"
        print_menu_item "7" "稳定性测试" "5 次连续采样波动率"
        print_menu_item "8" "自定义节点测速" "按 Speedtest Server ID 指定"
        print_menu_item "0" "退出" ""
        echo ""

        if ! read_menu_choice "请输入选项 [0-8]: "; then
            return 0
        fi
        local choice="${MENU_CHOICE}"

        if [ "$choice" = "0" ]; then
            return 0
        fi

        init_report_header

        case "$choice" in
            1)
                print_info "开始快速测试..."
                run_quick_speedtest
                test_cdn_download || true
                ;;
            2)
                print_info "开始完整测试..."
                run_all_speedtest
                test_iperf3_batch || true
                test_china_route || true
                test_cdn_download || true
                test_stability || true
                ;;
            3)
                print_info "开始 Speedtest 专项测试..."
                run_all_speedtest
                ;;
            4) test_iperf3_batch || true ;;
            5) test_cdn_download || true ;;
            6) test_china_route || true ;;
            7) test_stability || true ;;
            8) custom_speedtest || true ;;
            *)
                print_error "无效输入，请输入 0-8"
                sleep 1
                continue
                ;;
        esac

        generate_summary
        pause_for_menu
    done
}

main() {
    local mode=""

    while [ $# -gt 0 ]; do
        case "${1}" in
            --help|-h)
                echo "Usage: bash bandwidth_test.sh [--quick | --full] [--skip-install]"
                return 0
                ;;
            --skip-install)
                SKIP_INSTALL=true
                shift
                ;;
            --quick|--full)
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

    if [ -n "${mode}" ]; then
        detect_and_init_servers
        install_tools
        init_report_header
        case "${mode}" in
            --quick)
                run_quick_speedtest
                test_cdn_download || true
                generate_summary
                return 0
                ;;
            --full)
                run_all_speedtest
                test_iperf3_batch || true
                test_china_route || true
                test_cdn_download || true
                test_stability || true
                generate_summary
                return 0
                ;;
        esac
    else
        show_menu
    fi
}

main "$@"
