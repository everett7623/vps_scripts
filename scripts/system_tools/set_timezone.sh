#!/bin/bash
# ==============================================================================
# Script: scripts/system_tools/set_timezone.sh
# Purpose: Structured timezone management with backup, validation, and NTP setup.
# ==============================================================================

set -euo pipefail

SCRIPT_PATH=$(readlink -f "$0")
SCRIPT_DIR=$(dirname "$SCRIPT_PATH")
PROJECT_ROOT=$(dirname "$(dirname "$SCRIPT_DIR")")

LIB_FILE="${PROJECT_ROOT}/lib/common_functions.sh"
CONFIG_FILE="${PROJECT_ROOT}/config/vps_scripts.conf"

LOG_DIR="/var/log/vps_scripts"
LOG_FILE="${LOG_DIR}/set_timezone.log"

OS_TYPE="unknown"
OS_VERSION="unknown"
CURRENT_TIMEZONE=""
NEW_TIMEZONE=""
USE_TIMEDATECTL=false
NTP_ENABLED=false
SYNC_TIME=true
AUTO_CONFIRM=false
DRY_RUN=false
SEARCH_KEYWORD=""
SHOW_LIST=false
SHOW_COMMON=false
SHOW_INFO=false
CONFIGURE_NTP_ONLY=false
SYNC_ONLY=false

NTP_SERVERS=(
    "ntp.aliyun.com"
    "cn.pool.ntp.org"
    "time.cloudflare.com"
    "time.google.com"
    "pool.ntp.org"
)

COMMON_TIMEZONE_ROWS=(
    "1|Asia/Shanghai|Shanghai"
    "2|Asia/Hong_Kong|Hong Kong"
    "3|Asia/Taipei|Taipei"
    "4|Asia/Tokyo|Tokyo"
    "5|Asia/Seoul|Seoul"
    "6|Asia/Singapore|Singapore"
    "7|Asia/Bangkok|Bangkok"
    "8|Asia/Kolkata|Kolkata"
    "9|Asia/Dubai|Dubai"
    "10|Asia/Ho_Chi_Minh|Ho Chi Minh City"
    "11|Asia/Jakarta|Jakarta"
    "12|Asia/Manila|Manila"
    "13|Asia/Riyadh|Riyadh"
    "14|Asia/Tehran|Tehran"
    "15|Asia/Jerusalem|Jerusalem"
    "16|Asia/Kuala_Lumpur|Kuala Lumpur"
    "17|Asia/Yangon|Yangon"
    "18|Asia/Tashkent|Tashkent"
    "20|Europe/London|London"
    "21|Europe/Paris|Paris"
    "22|Europe/Berlin|Berlin"
    "23|Europe/Moscow|Moscow"
    "24|Europe/Amsterdam|Amsterdam"
    "25|Europe/Rome|Rome"
    "26|Europe/Madrid|Madrid"
    "27|Europe/Zurich|Zurich"
    "28|Europe/Kyiv|Kyiv"
    "29|Europe/Istanbul|Istanbul"
    "30|Europe/Stockholm|Stockholm"
    "31|Europe/Warsaw|Warsaw"
    "32|Europe/Vienna|Vienna"
    "33|Europe/Athens|Athens"
    "34|Europe/Brussels|Brussels"
    "40|America/New_York|New York"
    "41|America/Chicago|Chicago"
    "42|America/Los_Angeles|Los Angeles"
    "43|America/Toronto|Toronto"
    "44|America/Vancouver|Vancouver"
    "45|America/Sao_Paulo|Sao Paulo"
    "46|America/Mexico_City|Mexico City"
    "47|America/Argentina/Buenos_Aires|Buenos Aires"
    "48|America/Santiago|Santiago"
    "50|Australia/Sydney|Sydney"
    "60|Africa/Johannesburg|Johannesburg"
    "0|UTC|UTC"
)

if [ -f "${LIB_FILE}" ]; then
    # shellcheck source=/dev/null
    source "${LIB_FILE}"
    [ -f "${CONFIG_FILE}" ] && source "${CONFIG_FILE}"
    [ -n "${LOG_DIR:-}" ] && LOG_FILE="${LOG_DIR}/set_timezone.log"
else
    RED='\033[1;91m'; GREEN='\033[1;92m'; YELLOW='\033[1;93m'; BLUE='\033[1;94m'; PURPLE='\033[1;95m'; CYAN='\033[1;96m'; WHITE='\033[1;97m'; NC='\033[0m'; BOLD='\033[1m'; DIM='\033[2m'
    MENU_CHOICE=""
    print_msg() { echo -e "${1}${2}${NC}"; }
    print_info() { print_msg "${CYAN}" "[信息] $1"; }
    print_success() { print_msg "${GREEN}" "[完成] $1"; }
    print_warn() { print_msg "${YELLOW}" "[警告] $1"; }
    print_error() { print_msg "${RED}" "[错误] $1"; }
    print_separator() { printf '%b%s%b\n' "${YELLOW}" "$(printf '%*s' "${2:-80}" '' | tr ' ' "${1:-=}")" "${NC}"; }
    print_header() { echo ""; print_separator "=" 80; printf "%b  [ %s ]%b\n" "${BOLD}${WHITE}" "$1" "${NC}"; print_separator "=" 80; echo ""; }
    print_title() { echo ""; printf "%b  [ %s ]%b\n" "${BOLD}${WHITE}" "$1" "${NC}"; printf '%b%s%b\n' "${PURPLE}" "$(printf '%*s' 80 '' | tr ' ' '-')" "${NC}"; }
    print_menu_item() { printf "%b%2s%b. %b%s%b\n" "${YELLOW}" "$1" "${NC}" "${BOLD}" "$2" "${NC}"; [ -n "${3:-}" ] && printf "%b     └─ %s%b\n" "${DIM}" "$3" "${NC}"; }
    read_menu_choice() { MENU_CHOICE=""; if ! read -r -p "$1" MENU_CHOICE; then echo ""; print_warn "输入已结束，返回上级菜单。"; return 1; fi; return 0; }
    invalid_choice() { print_error "无效选项，请重新输入。"; sleep 1; }
    pause_for_menu() { echo ""; printf '%b[按任意键返回]%b\n' "${CYAN}" "${NC}"; read -n 1 -s -r || true; }
    command_exists() { command -v "$1" >/dev/null 2>&1; }
    safe_mkdir() { [ -d "$1" ] || mkdir -p "$1"; }
    check_root() {
        [ "${VPS_SKIP_ROOT_CHECK:-0}" = 1 ] && return 0
        [[ ${EUID} -ne 0 ]] && { print_error "此脚本需要 root 权限。"; exit 1; }
        return 0
    }
    ask_yes_no() { local prompt="$1"; local answer=""; read -r -p "${prompt} [y/N]: " answer; [[ "${answer}" =~ ^[Yy]$ ]]; }
    read_input() { local prompt="$1"; local default="${2:-}"; local var_name="${3:-REPLY}"; local input=""; if [ -n "${default}" ]; then read -r -p "${prompt} [${default}]: " input || return 1; input=${input:-$default}; else read -r -p "${prompt}: " input || return 1; fi; printf -v "${var_name}" '%s' "${input}"; }
fi

# Apply after config source: vps_scripts.conf also defines BACKUP_DIR.
BACKUP_DIR="${VPS_TIMEZONE_BACKUP_DIR:-/var/backups/timezone_change}"
TIMEZONE_FILE="${VPS_TIMEZONE_FILE:-/etc/timezone}"
LOCALTIME_FILE="${VPS_LOCALTIME_FILE:-/etc/localtime}"
ZONEINFO_DIR="${VPS_ZONEINFO_DIR:-/usr/share/zoneinfo}"

ensure_runtime_dirs() {
    if declare -F resolve_log_dir >/dev/null 2>&1; then
        resolve_log_dir "${VPS_LOG_DIR:-/var/log/vps_scripts}" || true
        LOG_FILE="${LOG_DIR}/set_timezone.log"
    else
        safe_mkdir "${LOG_DIR}"
    fi
    safe_mkdir "${BACKUP_DIR}" 2>/dev/null || BACKUP_DIR="${TMPDIR:-/tmp}/vps_backups_timezone"
    safe_mkdir "${BACKUP_DIR}"
}

log() {
    local level="$1"
    shift
    ensure_runtime_dirs
    printf '[%s] [%s] %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "${level}" "$*" >> "${LOG_FILE}"
}

check_root_or_exit() {
    check_root || exit 1
}

show_help() {
    cat <<'EOF'
用法：bash set_timezone.sh [选项] [时区或别名]

选项：
  --list              列出全部可用时区
  --common            显示常用时区表
  --search <关键词>   搜索可用时区
  --ntp               配置 NTP 后退出
  --sync              强制同步时间后退出
  --info              显示当前时区和时钟信息
  --yes, -y           跳过确认提示
  --dry-run           仅预览时区/NTP/同步将执行的操作，不修改系统（无需 root）
  --help, -h          显示此帮助信息

常用别名：
  cn, china, shanghai
  hk, hongkong
  tw, taiwan, taipei
  jp, japan, tokyo
  sg, singapore
  kr, korea, seoul
  us, usa, ny, newyork
  la, losangeles
  uk, london
  de, berlin
  fr, paris
  utc, gmt
EOF
}

detect_os() {
    if [ -f /etc/os-release ]; then
        . /etc/os-release
        OS_TYPE="${ID:-unknown}"
        OS_VERSION="${VERSION_ID:-unknown}"
    elif [ -f /etc/redhat-release ]; then
        OS_TYPE="centos"
        OS_VERSION=$(rpm -q --queryformat '%{VERSION}' centos-release 2>/dev/null || echo "unknown")
    fi

    # Path overrides force the traditional file-based path so tests never
    # call host timedatectl against real /etc.
    if [ -n "${VPS_TIMEZONE_FILE:-}${VPS_LOCALTIME_FILE:-}${VPS_ZONEINFO_DIR:-}" ]; then
        USE_TIMEDATECTL=false
    elif command_exists timedatectl; then
        USE_TIMEDATECTL=true
    fi
}

get_current_timezone() {
    CURRENT_TIMEZONE=""
    if [ "${USE_TIMEDATECTL}" = true ]; then
        CURRENT_TIMEZONE=$(timedatectl show -p Timezone --value 2>/dev/null || true)
    fi

    if [ -z "${CURRENT_TIMEZONE}" ] && [ -f "${TIMEZONE_FILE}" ]; then
        CURRENT_TIMEZONE=$(tr -d '[:space:]' < "${TIMEZONE_FILE}")
    fi

    if [ -z "${CURRENT_TIMEZONE}" ] && [ -L "${LOCALTIME_FILE}" ]; then
        CURRENT_TIMEZONE=$(readlink "${LOCALTIME_FILE}" | sed 's|.*zoneinfo/||')
    fi

    CURRENT_TIMEZONE=${CURRENT_TIMEZONE:-unknown}
}

show_time_info() {
    print_header "时区与时间信息"
    printf "%b当前时区:%b %s\n" "${CYAN}" "${NC}" "${CURRENT_TIMEZONE}"
    printf "%b本地时间:%b %s\n" "${CYAN}" "${NC}" "$(date '+%Y-%m-%d %H:%M:%S %Z')"
    printf "%bUTC 时间:%b  %s\n" "${CYAN}" "${NC}" "$(date -u '+%Y-%m-%d %H:%M:%S UTC')"
    printf "%bUTC 偏移:%b  %s\n" "${CYAN}" "${NC}" "$(date '+%z')"

    if [ "${USE_TIMEDATECTL}" = true ]; then
        printf "%bNTP 同步:%b  %s\n" "${CYAN}" "${NC}" "$(timedatectl show -p NTPSynchronized --value 2>/dev/null || echo "未知")"
    fi

    if command_exists hwclock; then
        printf "%b硬件时钟:%b %s\n" "${CYAN}" "${NC}" "$(hwclock -r 2>/dev/null || echo "不可用")"
    fi
}

get_all_timezones() {
    if [ -d /usr/share/zoneinfo ]; then
        find /usr/share/zoneinfo -type f \
            ! -path '*/posix/*' \
            ! -path '*/right/*' \
            ! -path '*/Etc/GMT*' \
            -printf '%P\n' 2>/dev/null | sort
    fi
}

show_common_timezones() {
    print_header "常用时区"
    printf "%-6s %-32s %s\n" "编号" "时区" "城市"
    print_separator "-" 80

    local row=""
    local code=""
    local timezone=""
    local city=""
    for row in "${COMMON_TIMEZONE_ROWS[@]}"; do
        IFS='|' read -r code timezone city <<<"${row}"
        printf "%-6s %-32s %s\n" "${code}" "${timezone}" "${city}"
    done
}

search_timezones() {
    local keyword="$1"
    [ -n "${keyword}" ] || return 0
    get_all_timezones | grep -i -- "${keyword}" | head -20 || true
}

get_timezone_by_number() {
    local number="$1"
    local row=""
    local code=""
    local timezone=""
    local city=""

    for row in "${COMMON_TIMEZONE_ROWS[@]}"; do
        IFS='|' read -r code timezone city <<<"${row}"
        if [ "${code}" = "${number}" ]; then
            echo "${timezone}"
            return 0
        fi
    done
    return 1
}

validate_timezone() {
    local timezone="$1"
    if [[ ! ${timezone} =~ ^[A-Za-z0-9_+-]+(/[A-Za-z0-9_+-]+)*$ ]]; then
        print_error "无效时区：${timezone}"
        return 1
    fi
    if [ -f "${ZONEINFO_DIR}/${timezone}" ]; then
        return 0
    fi
    print_error "无效时区：${timezone}"
    return 1
}

quick_set_timezone() {
    case "${1,,}" in
        cn|china|shanghai) NEW_TIMEZONE="Asia/Shanghai" ;;
        hk|hongkong) NEW_TIMEZONE="Asia/Hong_Kong" ;;
        tw|taiwan|taipei) NEW_TIMEZONE="Asia/Taipei" ;;
        jp|japan|tokyo) NEW_TIMEZONE="Asia/Tokyo" ;;
        sg|singapore) NEW_TIMEZONE="Asia/Singapore" ;;
        kr|korea|seoul) NEW_TIMEZONE="Asia/Seoul" ;;
        us|usa|newyork|ny) NEW_TIMEZONE="America/New_York" ;;
        la|losangeles) NEW_TIMEZONE="America/Los_Angeles" ;;
        uk|london) NEW_TIMEZONE="Europe/London" ;;
        de|berlin) NEW_TIMEZONE="Europe/Berlin" ;;
        fr|paris) NEW_TIMEZONE="Europe/Paris" ;;
        utc|gmt) NEW_TIMEZONE="UTC" ;;
        *) return 1 ;;
    esac
    return 0
}

backup_configs() {
    local backup_path="${BACKUP_DIR}/backup_$(date +%Y%m%d_%H%M%S)"
    local file=""
    local files_to_backup=(
        "${TIMEZONE_FILE}"
        "${LOCALTIME_FILE}"
        "/etc/sysconfig/clock"
        "/etc/ntp.conf"
        "/etc/chrony.conf"
        "/etc/systemd/timesyncd.conf"
    )

    ensure_runtime_dirs
    mkdir -p "${backup_path}"

    for file in "${files_to_backup[@]}"; do
        if [ -e "${file}" ]; then
            cp -a "${file}" "${backup_path}/$(basename "${file}")" 2>/dev/null || true
        fi
    done

    printf '%s\n' "${CURRENT_TIMEZONE}" > "${backup_path}/old_timezone.txt"
    log "BACKUP" "Saved timezone backup to ${backup_path}"
    echo "${backup_path}"
}

write_file_atomically() {
    local target="$1"
    local temp_file="$2"
    cat "${temp_file}" > "${target}"
    rm -f -- "${temp_file}"
}

set_timezone_value() {
    local timezone="$1"
    local temp_file=""

    print_title "应用时区设置"

    if [ "${USE_TIMEDATECTL}" = true ]; then
        log "INFO" "Using timedatectl to set timezone ${timezone}"
        timedatectl set-timezone "${timezone}" >> "${LOG_FILE}" 2>&1
    else
        log "INFO" "Using traditional timezone configuration for ${timezone}"
        safe_mkdir "$(dirname -- "${LOCALTIME_FILE}")"
        ln -sfn "${ZONEINFO_DIR}/${timezone}" "${LOCALTIME_FILE}"

        if [ -f "${TIMEZONE_FILE}" ] || [ -n "${VPS_TIMEZONE_FILE:-}" ] || \
           [ "${OS_TYPE}" = "ubuntu" ] || [ "${OS_TYPE}" = "debian" ]; then
            safe_mkdir "$(dirname -- "${TIMEZONE_FILE}")"
            printf '%s\n' "${timezone}" > "${TIMEZONE_FILE}"
        fi

        if [ -z "${VPS_TIMEZONE_FILE:-}" ] && \
           { [ -f /etc/sysconfig/clock ] || [[ "${OS_TYPE}" =~ ^(centos|rhel|fedora|rocky|almalinux)$ ]]; }; then
            temp_file=$(mktemp "/tmp/vps_clock.XXXXXX") || return 1
            cat > "${temp_file}" <<EOF
ZONE="${timezone}"
UTC=true
ARC=false
EOF
            write_file_atomically "/etc/sysconfig/clock" "${temp_file}"
        fi
    fi

    if [ -z "${VPS_TIMEZONE_FILE:-}" ] && command_exists hwclock; then
        hwclock --systohc >> "${LOG_FILE}" 2>&1 || true
    fi
}

preview_ntp() {
    if [ "${USE_TIMEDATECTL}" = true ] && [ -f /etc/systemd/timesyncd.conf ]; then
        printf '[DRY-RUN] 重写 /etc/systemd/timesyncd.conf（NTP=%s），重启并启用 systemd-timesyncd\n' "${NTP_SERVERS[*]}"
    elif command_exists chronyd && [ -f /etc/chrony.conf ]; then
        printf '[DRY-RUN] 备份并替换 /etc/chrony.conf 中的 server/pool 行，重启 chronyd\n'
    elif command_exists ntpd && [ -f /etc/ntp.conf ]; then
        printf '[DRY-RUN] 备份并替换 /etc/ntp.conf 中的 server/pool 行，重启 ntpd\n'
    elif [ "${USE_TIMEDATECTL}" = true ]; then
        printf '[DRY-RUN] timedatectl set-ntp true\n'
    else
        printf '[DRY-RUN] 未检测到受支持的 NTP 服务，将跳过\n'
    fi
}

preview_sync() {
    if command_exists ntpdate; then
        printf '[DRY-RUN] 依次尝试 ntpdate -u %s\n' "${NTP_SERVERS[*]}"
    elif command_exists chronyc; then
        printf '[DRY-RUN] chronyc makestep\n'
    elif [ "${USE_TIMEDATECTL}" = true ]; then
        printf '[DRY-RUN] timedatectl set-ntp false/true 触发重新同步\n'
    else
        printf '[DRY-RUN] 当前主机无法自动同步时间，将跳过\n'
    fi
}

configure_ntp() {
    local temp_file=""
    local server=""

    print_title "配置 NTP"
    if [ "${DRY_RUN}" = true ]; then
        preview_ntp
        return 0
    fi

    if [ "${USE_TIMEDATECTL}" = true ] && [ -f /etc/systemd/timesyncd.conf ]; then
        temp_file=$(mktemp "/tmp/vps_timesyncd.XXXXXX") || return 1
        cat > "${temp_file}" <<EOF
[Time]
NTP=${NTP_SERVERS[*]}
FallbackNTP=0.pool.ntp.org 1.pool.ntp.org 2.pool.ntp.org 3.pool.ntp.org
RootDistanceMaxSec=5
PollIntervalMinSec=32
PollIntervalMaxSec=2048
EOF
        write_file_atomically "/etc/systemd/timesyncd.conf" "${temp_file}"
        systemctl restart systemd-timesyncd >> "${LOG_FILE}" 2>&1 || true
        systemctl enable systemd-timesyncd >> "${LOG_FILE}" 2>&1 || true
        timedatectl set-ntp true >> "${LOG_FILE}" 2>&1 || true
        print_success "systemd-timesyncd 配置完成。"
        return 0
    fi

    if command_exists chronyd && [ -f /etc/chrony.conf ]; then
        backup_file "/etc/chrony.conf" "bak_$(date +%Y%m%d_%H%M%S)"
        sed -i '/^server /d;/^pool /d' /etc/chrony.conf
        for server in "${NTP_SERVERS[@]}"; do
            printf 'server %s iburst\n' "${server}" >> /etc/chrony.conf
        done
        systemctl restart chronyd >> "${LOG_FILE}" 2>&1 || true
        systemctl enable chronyd >> "${LOG_FILE}" 2>&1 || true
        print_success "chrony 配置完成。"
        return 0
    fi

    if command_exists ntpd && [ -f /etc/ntp.conf ]; then
        backup_file "/etc/ntp.conf" "bak_$(date +%Y%m%d_%H%M%S)"
        sed -i '/^server /d;/^pool /d' /etc/ntp.conf
        for server in "${NTP_SERVERS[@]}"; do
            printf 'server %s iburst\n' "${server}" >> /etc/ntp.conf
        done
        systemctl restart ntpd >> "${LOG_FILE}" 2>&1 || true
        systemctl enable ntpd >> "${LOG_FILE}" 2>&1 || true
        print_success "ntpd 配置完成。"
        return 0
    fi

    if [ "${USE_TIMEDATECTL}" = true ]; then
        timedatectl set-ntp true >> "${LOG_FILE}" 2>&1 || true
        print_success "已启用 timedatectl NTP 支持。"
        return 0
    fi

    print_warn "未检测到受支持的 NTP 服务。"
    return 0
}

sync_time_manual() {
    local server=""

    if [ "${SYNC_TIME}" = false ]; then
        return 0
    fi

    print_title "时间同步"
    if [ "${DRY_RUN}" = true ]; then
        preview_sync
        return 0
    fi

    if command_exists ntpdate; then
        for server in "${NTP_SERVERS[@]}"; do
            if ntpdate -u "${server}" >> "${LOG_FILE}" 2>&1; then
                print_success "已从 ${server} 同步时间。"
                return 0
            fi
        done
    elif command_exists chronyc; then
        chronyc makestep >> "${LOG_FILE}" 2>&1 || true
        print_success "已请求 chrony 立即校正时间。"
        return 0
    elif [ "${USE_TIMEDATECTL}" = true ]; then
        timedatectl set-ntp false >> "${LOG_FILE}" 2>&1 || true
        timedatectl set-ntp true >> "${LOG_FILE}" 2>&1 || true
        print_success "已请求 timedatectl 重新同步时间。"
        return 0
    fi

    print_warn "当前主机无法使用自动时间同步。"
    return 0
}

verify_timezone() {
    local expected_timezone="$1"
    local actual_timezone=""

    get_current_timezone
    actual_timezone="${CURRENT_TIMEZONE}"

    if [ "${actual_timezone}" = "${expected_timezone}" ]; then
        print_success "时区验证通过。"
        return 0
    fi

    print_error "时区验证失败，预期 ${expected_timezone}，实际 ${actual_timezone}。"
    return 1
}

generate_report() {
    local backup_path="$1"
    local report_file="${LOG_DIR}/timezone_report_$(date +%Y%m%d_%H%M%S).txt"

    ensure_runtime_dirs
    cat > "${report_file}" <<EOF
Timezone Change Report
======================
Timestamp: $(date '+%Y-%m-%d %H:%M:%S %Z')
System: ${OS_TYPE} ${OS_VERSION}
Old timezone: ${CURRENT_TIMEZONE}
New timezone: ${NEW_TIMEZONE}
NTP enabled: ${NTP_ENABLED}
Backup path: ${backup_path}
Log file: ${LOG_FILE}
Current local time: $(date '+%Y-%m-%d %H:%M:%S %Z')
Current UTC time: $(date -u '+%Y-%m-%d %H:%M:%S UTC')
EOF

    print_success "时区变更报告已写入：${report_file}"
}

confirm_change() {
    if [ "${AUTO_CONFIRM}" = true ]; then
        return 0
    fi

    echo ""
    printf "%b当前时区:%b %s\n" "${CYAN}" "${NC}" "${CURRENT_TIMEZONE}"
    printf "%b目标时区:%b %s\n" "${CYAN}" "${NC}" "${NEW_TIMEZONE}"
    ask_yes_no "是否应用此时区修改？"
}

update_ntp_choice() {
    local answer="${1:-y}"

    case "${answer,,}" in
        n|no)
            NTP_ENABLED=false
            ;;
        *)
            NTP_ENABLED=true
            ;;
    esac
}

apply_timezone_flow() {
    local backup_path=""

    validate_timezone "${NEW_TIMEZONE}" || return 1

    if [ "${NEW_TIMEZONE}" = "${CURRENT_TIMEZONE}" ]; then
        print_warn "当前时区已经是 ${NEW_TIMEZONE}。"
        return 0
    fi

    if [ "${DRY_RUN}" = true ]; then
        print_warn "DRY-RUN：以下仅为预览，不会修改系统。"
        printf '[DRY-RUN] 时区 %s -> %s\n' "${CURRENT_TIMEZONE}" "${NEW_TIMEZONE}"
        printf '[DRY-RUN] 备份 /etc/timezone、/etc/localtime 等到 %s/backup_<时间戳>\n' "${BACKUP_DIR}"
        if [ "${USE_TIMEDATECTL}" = true ]; then
            printf '[DRY-RUN] timedatectl set-timezone %s\n' "${NEW_TIMEZONE}"
        else
            printf '[DRY-RUN] ln -sfn /usr/share/zoneinfo/%s /etc/localtime\n' "${NEW_TIMEZONE}"
        fi
        if [ "${NTP_ENABLED}" = true ]; then
            preview_ntp
        fi
        preview_sync
        return 0
    fi

    confirm_change || {
        print_info "已取消时区修改。"
        return 0
    }

    backup_path=$(backup_configs)
    set_timezone_value "${NEW_TIMEZONE}" || return 1

    if [ -z "${VPS_TIMEZONE_FILE:-}" ]; then
        if [ "${NTP_ENABLED}" = true ]; then
            configure_ntp || return 1
        fi
        sync_time_manual || true
    fi

    if verify_timezone "${NEW_TIMEZONE}"; then
        generate_report "${backup_path}"
        show_time_info
        print_success "时区修改成功。"
        return 0
    fi

    print_warn "时区修改完成，但验证存在警告，请查看 ${LOG_FILE}。"
    return 1
}

interactive_menu() {
    local choice=""
    local selection=""

    while true; do
        clear 2>/dev/null || true
        show_time_info
        echo ""
        print_menu_item 1 "从常用时区中选择" "列表编号或完整名称"
        print_menu_item 2 "手动输入时区" "例如 Asia/Shanghai"
        print_menu_item 3 "搜索时区" "关键词查找"
        print_menu_item 4 "仅配置 NTP" "不改时区"
        print_menu_item 5 "立即同步时间" "触发一次对时"
        print_menu_item 0 "退出"
        echo ""
        read_menu_choice "请选择 [0-5]: " || exit 0
        choice="${MENU_CHOICE}"

        case "${choice}" in
            1)
                show_common_timezones
                echo ""
                read_input "请输入时区编号或完整时区名称" "" selection
                if [[ "${selection}" =~ ^[0-9]+$ ]] && get_timezone_by_number "${selection}" >/dev/null 2>&1; then
                    NEW_TIMEZONE=$(get_timezone_by_number "${selection}")
                else
                    NEW_TIMEZONE="${selection}"
                fi
                read_input "是否同时配置 NTP？" "y" selection
                update_ntp_choice "${selection}"
                apply_timezone_flow
                echo ""
                pause_for_menu
                ;;
            2)
                read_input "请输入时区名称（例如：Asia/Shanghai）" "" NEW_TIMEZONE
                read_input "是否同时配置 NTP？" "y" selection
                update_ntp_choice "${selection}"
                apply_timezone_flow
                echo ""
                pause_for_menu
                ;;
            3)
                read_input "请输入搜索关键词" "" selection
                echo ""
                search_timezones "${selection}"
                echo ""
                read_input "请输入完整时区名称" "" NEW_TIMEZONE
                read_input "是否同时配置 NTP？" "y" selection
                update_ntp_choice "${selection}"
                apply_timezone_flow
                echo ""
                pause_for_menu
                ;;
            4)
                check_root_or_exit
                ensure_runtime_dirs
                configure_ntp
                echo ""
                pause_for_menu
                ;;
            5)
                check_root_or_exit
                ensure_runtime_dirs
                sync_time_manual
                echo ""
                pause_for_menu
                ;;
            0)
                exit 0
                ;;
            *)
                invalid_choice
                ;;
        esac
    done
}

parse_args() {
    TIMEZONE_ARG=""

    while [ $# -gt 0 ]; do
        case "$1" in
            --list)
                SHOW_LIST=true
                ;;
            --common)
                SHOW_COMMON=true
                ;;
            --search)
                shift
                [ $# -gt 0 ] || { print_error "--search 缺少搜索关键词。"; exit 1; }
                SEARCH_KEYWORD="$1"
                ;;
            --ntp)
                CONFIGURE_NTP_ONLY=true
                NTP_ENABLED=true
                ;;
            --sync)
                SYNC_ONLY=true
                ;;
            --info)
                SHOW_INFO=true
                ;;
            --yes|-y)
                AUTO_CONFIRM=true
                NTP_ENABLED=true
                ;;
            --dry-run)
                DRY_RUN=true
                ;;
            --help|-h)
                show_help
                exit 0
                ;;
            --*)
                print_error "未知选项：$1"
                show_help
                exit 1
                ;;
            *)
                if [ -n "${TIMEZONE_ARG}" ]; then
                    print_error "只能指定一个时区参数。"
                    exit 1
                fi
                TIMEZONE_ARG="$1"
                ;;
        esac
        shift
    done
}

main() {
    parse_args "$@"
    detect_os
    get_current_timezone

    if [ "${SHOW_INFO}" = true ]; then
        show_time_info
        exit 0
    fi

    if [ "${SHOW_LIST}" = true ]; then
        get_all_timezones
        exit 0
    fi

    if [ "${SHOW_COMMON}" = true ]; then
        show_common_timezones
        exit 0
    fi

    if [ -n "${SEARCH_KEYWORD}" ]; then
        search_timezones "${SEARCH_KEYWORD}"
        exit 0
    fi

    if [ "${DRY_RUN}" != true ] && { [ "${CONFIGURE_NTP_ONLY}" = true ] || [ "${SYNC_ONLY}" = true ] || [ -n "${TIMEZONE_ARG}" ]; }; then
        check_root_or_exit
        ensure_runtime_dirs
    fi

    if [ "${CONFIGURE_NTP_ONLY}" = true ]; then
        configure_ntp
        exit 0
    fi

    if [ "${SYNC_ONLY}" = true ]; then
        sync_time_manual
        exit 0
    fi

    if [ -n "${TIMEZONE_ARG}" ]; then
        if ! quick_set_timezone "${TIMEZONE_ARG}"; then
            NEW_TIMEZONE="${TIMEZONE_ARG}"
        fi
        NTP_ENABLED=true
        apply_timezone_flow
        exit $?
    fi

    if [ "${DRY_RUN}" = true ]; then
        print_error "--dry-run 需要配合时区参数、--ntp 或 --sync 使用。"
        exit 1
    fi

    check_root_or_exit
    ensure_runtime_dirs
    interactive_menu
}

main "$@"
