#!/bin/bash
# ==============================================================================
# Script: scripts/system_tools/optimize_system.sh
# Purpose: Conservative VPS tuning with backups, logging, and safer defaults.
# ==============================================================================

set -euo pipefail

SCRIPT_PATH=$(readlink -f "$0")
SCRIPT_DIR=$(dirname "$SCRIPT_PATH")
PROJECT_ROOT=$(dirname "$(dirname "$SCRIPT_DIR")")

LIB_FILE="${PROJECT_ROOT}/lib/common_functions.sh"
CONFIG_FILE="${PROJECT_ROOT}/config/vps_scripts.conf"

LOG_DIR="/var/log/vps_scripts"
LOG_FILE="${LOG_DIR}/optimize_system.log"
BACKUP_DIR="${VPS_OPTIMIZE_BACKUP_DIR:-/var/backups/system_optimize}"
SYSCTL_FILE="${VPS_OPTIMIZE_SYSCTL_FILE:-/etc/sysctl.d/99-vps-optimize.conf}"
LIMITS_FILE="${VPS_OPTIMIZE_LIMITS_FILE:-/etc/security/limits.d/99-vps-scripts.conf}"
SYSTEMD_LIMITS_FILE="${VPS_OPTIMIZE_SYSTEMD_LIMITS_FILE:-/etc/systemd/system.conf.d/99-vps-scripts.conf}"

AUTO_CONFIRM=false
DRY_RUN=false
RUN_ALL=false
RUN_KERNEL=false
RUN_LIMITS=false
RUN_MEMORY=false
RUN_SERVICES=false
RUN_SECURITY=false

if [ -f "${LIB_FILE}" ]; then
    # shellcheck source=/dev/null
    source "${LIB_FILE}"
    [ -f "${CONFIG_FILE}" ] && source "${CONFIG_FILE}"
    [ -n "${LOG_DIR:-}" ] && LOG_FILE="${LOG_DIR}/optimize_system.log"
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
    get_total_memory() { free -m | awk '/^Mem:/ {print $2}'; }
fi

ensure_runtime_dirs() {
    if declare -F resolve_log_dir >/dev/null 2>&1; then
        resolve_log_dir "${VPS_LOG_DIR:-/var/log/vps_scripts}" || true
        LOG_FILE="${LOG_DIR}/optimize_system.log"
    else
        safe_mkdir "${LOG_DIR}"
    fi
    safe_mkdir "${BACKUP_DIR}" 2>/dev/null || BACKUP_DIR="${TMPDIR:-/tmp}/vps_backups_optimize"
    safe_mkdir "${BACKUP_DIR}"
}

log() {
    local level="$1"
    shift
    [ "${DRY_RUN}" = true ] && return 0
    ensure_runtime_dirs
    printf '[%s] [%s] %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "${level}" "$*" >> "${LOG_FILE}"
}

show_help() {
    cat <<'EOF'
用法：bash optimize_system.sh [选项]

选项：
  --auto, -a       执行全部保守优化模块
  --yes, -y        跳过确认提示
  --kernel         应用安全的 sysctl 优化
  --limits         提高文件与进程限制
  --memory         在低内存环境中配置 Swap 保护
  --services       禁用已知的低价值桌面服务
  --security       应用 SSH 延迟与安全基线
  --dry-run        仅预览将写入的文件与命令，不修改系统（无需 root）
  --help, -h       显示此帮助信息
EOF
}

preview() {
    printf '[DRY-RUN] %s\n' "$*"
}

backup_target() {
    local target="$1"
    local destination=""

    [ -e "${target}" ] || return 0

    ensure_runtime_dirs
    destination="${BACKUP_DIR}/$(basename "${target}")_$(date +%Y%m%d_%H%M%S)"
    cp -a "${target}" "${destination}"
    log "BACKUP" "Saved backup ${destination}"
}

run_logged_command() {
    local description="$1"
    shift

    log "INFO" "Running: ${description}"
    "$@" >> "${LOG_FILE}" 2>&1
}

write_file_atomically() {
    local target="$1"
    local temp_file="$2"

    cat "${temp_file}" > "${target}"
    rm -f -- "${temp_file}"
}

apply_kernel_tuning() {
    local sysctl_file="${SYSCTL_FILE}"
    local temp_file=""
    local sysctl_dir=""

    print_title "内核参数优化"
    if [ "${DRY_RUN}" = true ]; then
        preview "备份并写入 ${sysctl_file}（tcp/bbr/fq、vm.swappiness=10 等保守参数）"
        preview "sysctl -p ${sysctl_file}"
        return 0
    fi
    ensure_runtime_dirs
    sysctl_dir=$(dirname -- "${sysctl_file}")
    safe_mkdir "${sysctl_dir}"
    backup_target "${sysctl_file}"
    if [ "${sysctl_file}" = "/etc/sysctl.d/99-vps-optimize.conf" ] && [ -f /etc/sysctl.conf ]; then
        backup_target "/etc/sysctl.conf"
    fi

    temp_file=$(mktemp "/tmp/vps_sysctl.XXXXXX") || {
        print_error "无法创建临时 sysctl 文件。"
        return 1
    }

    cat > "${temp_file}" <<'EOF'
# Managed by vps_scripts optimize_system.sh
net.ipv4.tcp_syncookies = 1
net.ipv4.tcp_tw_reuse = 1
net.ipv4.tcp_fin_timeout = 30
net.ipv4.tcp_keepalive_time = 1200
net.ipv4.ip_local_port_range = 10000 65000
net.core.default_qdisc = fq
net.ipv4.tcp_congestion_control = bbr
vm.swappiness = 10
vm.min_free_kbytes = 65536
net.ipv4.icmp_echo_ignore_broadcasts = 1
net.ipv4.icmp_ignore_bogus_error_responses = 1
EOF

    write_file_atomically "${sysctl_file}" "${temp_file}"

    if run_logged_command "apply sysctl tuning" sysctl -p "${sysctl_file}"; then
        print_success "内核参数优化已应用。"
        return 0
    fi

    print_warn "内核优化文件已写入，但重新加载 sysctl 时出现问题。"
    return 1
}

apply_limits_tuning() {
    local limits_file="${LIMITS_FILE}"
    local systemd_file="${SYSTEMD_LIMITS_FILE}"
    local systemd_dir=""
    local temp_file=""

    print_title "系统限制优化"
    systemd_dir=$(dirname -- "${systemd_file}")
    if [ "${DRY_RUN}" = true ]; then
        preview "备份并写入 ${limits_file}（nofile/nproc = 65535）"
        preview "写入 ${systemd_file} 并执行 systemctl daemon-reexec"
        return 0
    fi
    ensure_runtime_dirs
    safe_mkdir "$(dirname -- "${limits_file}")"
    backup_target "${limits_file}"
    backup_target "${systemd_file}"

    temp_file=$(mktemp "/tmp/vps_limits.XXXXXX") || {
        print_error "无法创建临时 limits 文件。"
        return 1
    }

    cat > "${temp_file}" <<'EOF'
# Managed by vps_scripts optimize_system.sh
* soft nproc 65535
* hard nproc 65535
* soft nofile 65535
* hard nofile 65535
root soft nproc 65535
root hard nproc 65535
root soft nofile 65535
root hard nofile 65535
EOF

    write_file_atomically "${limits_file}" "${temp_file}"

    safe_mkdir "${systemd_dir}"
    temp_file=$(mktemp "/tmp/vps_systemd_limits.XXXXXX") || {
        print_error "无法创建临时 systemd limits 文件。"
        return 1
    }

    cat > "${temp_file}" <<'EOF'
[Manager]
DefaultLimitNOFILE=65535
DefaultLimitNPROC=65535
EOF

    write_file_atomically "${systemd_file}" "${temp_file}"
    run_logged_command "reload systemd manager" systemctl daemon-reexec || true

    print_success "系统限制优化已应用。"
}

recommended_swap_size_mb() {
    local total_memory_mb="${1:-0}"

    if [ "${total_memory_mb}" -le 1024 ]; then
        echo 1024
    elif [ "${total_memory_mb}" -le 2048 ]; then
        echo 2048
    else
        echo 0
    fi
}

ensure_swap_protection() {
    local current_swap_mb
    local total_memory_mb
    local new_swap_mb

    print_title "内存保护"

    current_swap_mb=$(free -m 2>/dev/null | awk '/^Swap:/ {print $2}')
    current_swap_mb=${current_swap_mb:-0}

    total_memory_mb=$(get_total_memory 2>/dev/null || true)
    total_memory_mb=${total_memory_mb:-0}

    new_swap_mb=$(recommended_swap_size_mb "${total_memory_mb:-0}")

    if [ "${current_swap_mb}" -gt 0 ]; then
        print_success "Swap 已启用（${current_swap_mb}MB）。"
        return 0
    fi

    if [ "${new_swap_mb}" -eq 0 ]; then
        print_info "当前未启用 Swap，但内存充足，不自动创建 Swap 文件。"
        return 0
    fi

    print_warn "低内存主机未启用 Swap（内存 ${total_memory_mb}MB）。"
    if [ "${DRY_RUN}" = true ]; then
        if [ -f /swapfile ]; then
            preview "/swapfile 已存在，将跳过自动创建"
        else
            preview "创建 ${new_swap_mb}MB /swapfile（chmod 600、mkswap、swapon）并追加 /etc/fstab 条目"
        fi
        return 0
    fi
    if [ "${AUTO_CONFIRM}" = false ] && ! ask_yes_no "Create a ${new_swap_mb}MB swap file at /swapfile?"; then
        print_info "已跳过 Swap 创建。"
        return 0
    fi

    if [ -f /swapfile ]; then
        print_warn "/swapfile 已存在，跳过自动创建。"
        return 0
    fi

    run_logged_command "allocate swap file" dd if=/dev/zero of=/swapfile bs=1M count="${new_swap_mb}" status=none || {
        print_error "分配 Swap 文件失败。"
        return 1
    }
    run_logged_command "lock down swap file permissions" chmod 600 /swapfile || {
        print_error "设置 Swap 文件权限失败。"
        return 1
    }
    run_logged_command "initialize swap file" mkswap /swapfile || {
        print_error "执行 mkswap 失败。"
        return 1
    }
    run_logged_command "enable swap file" swapon /swapfile || {
        print_error "执行 swapon 失败。"
        return 1
    }

    if ! grep -q '^/swapfile ' /etc/fstab 2>/dev/null; then
        printf '%s\n' '/swapfile none swap sw 0 0' >> /etc/fstab
    fi
    print_success "Swap 文件已创建并启用。"
    return 0
}

disable_low_value_services() {
    local services=("bluetooth" "cups" "avahi-daemon")
    local service=""

    print_title "低价值服务清理"

    if ! command_exists systemctl; then
        print_warn "systemctl 不可用，跳过服务清理。"
        return 0
    fi

    for service in "${services[@]}"; do
        if systemctl list-unit-files "${service}.service" >/dev/null 2>&1; then
            if systemctl is-enabled "${service}" >/dev/null 2>&1 || systemctl is-active "${service}" >/dev/null 2>&1; then
                if [ "${DRY_RUN}" = true ]; then
                    preview "systemctl stop ${service} && systemctl disable ${service}"
                    continue
                fi
                run_logged_command "stop ${service}" systemctl stop "${service}" || true
                run_logged_command "disable ${service}" systemctl disable "${service}" || true
                print_success "已禁用服务 ${service}。"
            else
                print_info "服务 ${service} 已处于非活动状态。"
            fi
        fi
    done
}

apply_ssh_baseline() {
    local sshd_root="${VPS_SSHD_DIR:-/etc/ssh}"
    local sshd_main="${sshd_root}/sshd_config"
    local sshd_dropin_dir="${sshd_root}/sshd_config.d"
    local sshd_dropin_file="${sshd_dropin_dir}/99-vps-scripts.conf"
    local temp_file=""
    local changed_file=""
    local previous_copy=""

    print_title "SSH 安全基线"

    if [ "${DRY_RUN}" = true ]; then
        if [ -d "${sshd_dropin_dir}" ]; then
            preview "写入 ${sshd_dropin_file}（UseDNS no）"
        elif [ -f "${sshd_main}" ]; then
            preview "在 ${sshd_main} 中设置 UseDNS no"
        else
            preview "未找到 SSH 配置文件，将跳过"
            return 0
        fi
        preview "sshd -t 校验，失败则自动还原；通过后 reload ssh/sshd"
        return 0
    fi

    if [ -d "${sshd_dropin_dir}" ]; then
        changed_file="${sshd_dropin_file}"
    elif [ -f "${sshd_main}" ]; then
        changed_file="${sshd_main}"
    fi
    if [ -n "${changed_file}" ] && [ -e "${changed_file}" ]; then
        previous_copy=$(mktemp "/tmp/vps_sshd_prev.XXXXXX") || {
            print_error "无法创建 SSH 配置回滚副本。"
            return 1
        }
        cp -a -- "${changed_file}" "${previous_copy}"
    fi

    if [ -d "${sshd_dropin_dir}" ]; then
        backup_target "${sshd_dropin_file}"
        temp_file=$(mktemp "/tmp/vps_sshd_dropin.XXXXXX") || {
            print_error "无法创建临时 SSH 配置文件。"
            return 1
        }

        cat > "${temp_file}" <<'EOF'
# Managed by vps_scripts optimize_system.sh
UseDNS no
EOF

        write_file_atomically "${sshd_dropin_file}" "${temp_file}"
    elif [ -f "${sshd_main}" ]; then
        backup_target "${sshd_main}"
        if grep -q '^UseDNS' "${sshd_main}" 2>/dev/null; then
            sed -i 's/^UseDNS.*/UseDNS no/' "${sshd_main}"
        else
            printf '\nUseDNS no\n' >> "${sshd_main}"
        fi
    else
        print_warn "未找到 SSH 配置文件，跳过 SSH 优化。"
        return 0
    fi

    if command_exists sshd && ! sshd -t >> "${LOG_FILE}" 2>&1; then
        if [ -n "${previous_copy}" ]; then
            cp -a -- "${previous_copy}" "${changed_file}"
        else
            rm -f -- "${changed_file}"
        fi
        if [ -n "${previous_copy}" ]; then
            rm -f -- "${previous_copy}"
        fi
        print_error "sshd -t 校验失败，已还原 ${changed_file}，未重载 SSH。"
        return 1
    fi
    if [ -n "${previous_copy}" ]; then
        rm -f -- "${previous_copy}"
    fi

    if command_exists systemctl; then
        run_logged_command "reload sshd" systemctl reload sshd || run_logged_command "reload ssh" systemctl reload ssh || true
    fi

    print_success "SSH 安全基线已应用。"
}

run_selected_modules() {
    local executed_any=false
    local result=0

    if [ "${RUN_ALL}" = true ]; then
        RUN_KERNEL=true
        RUN_LIMITS=true
        RUN_MEMORY=true
        RUN_SERVICES=true
        RUN_SECURITY=true
    fi

    if [ "${RUN_KERNEL}" = true ]; then
        executed_any=true
        apply_kernel_tuning || result=1
    fi

    if [ "${RUN_LIMITS}" = true ]; then
        executed_any=true
        apply_limits_tuning || result=1
    fi

    if [ "${RUN_MEMORY}" = true ]; then
        executed_any=true
        ensure_swap_protection || result=1
    fi

    if [ "${RUN_SERVICES}" = true ]; then
        executed_any=true
        disable_low_value_services || result=1
    fi

    if [ "${RUN_SECURITY}" = true ]; then
        executed_any=true
        apply_ssh_baseline || result=1
    fi

    if [ "${executed_any}" = false ]; then
        interactive_menu
        return $?
    fi

    echo ""
    print_separator
    if [ "${DRY_RUN}" = true ]; then
        print_warn "DRY-RUN 完成，未实际修改系统。"
    elif [ "${result}" -eq 0 ]; then
        print_success "所选优化模块已完成。"
    else
        print_warn "优化已完成，但存在警告，请查看 ${LOG_FILE}。"
    fi
    return "${result}"
}

interactive_menu() {
    local selection=""

    while true; do
        clear 2>/dev/null || true
        print_header "VPS 安全优化"
        print_menu_item 1 "执行全部保守优化" "内核、限制、内存、服务与 SSH"
        print_menu_item 2 "仅优化内核参数" "sysctl 基线"
        print_menu_item 3 "仅优化系统限制" "limits 调整"
        print_menu_item 4 "仅优化内存保护" "内存相关保护项"
        print_menu_item 5 "仅清理低价值服务" "可选服务收敛"
        print_menu_item 6 "仅应用 SSH 安全基线" "sshd 基线"
        print_menu_item 0 "退出"
        echo ""
        read_menu_choice "请选择 [0-6]: " || exit 0
        selection="${MENU_CHOICE}"

        case "${selection}" in
            1) RUN_ALL=true; break ;;
            2) RUN_KERNEL=true; break ;;
            3) RUN_LIMITS=true; break ;;
            4) RUN_MEMORY=true; break ;;
            5) RUN_SERVICES=true; break ;;
            6) RUN_SECURITY=true; break ;;
            0) exit 0 ;;
            *) invalid_choice ;;
        esac
    done

    run_selected_modules
}

parse_args() {
    while [ $# -gt 0 ]; do
        case "$1" in
            --auto|-a)
                RUN_ALL=true
                ;;
            --yes|-y)
                AUTO_CONFIRM=true
                ;;
            --dry-run)
                DRY_RUN=true
                ;;
            --kernel)
                RUN_KERNEL=true
                ;;
            --limits)
                RUN_LIMITS=true
                ;;
            --memory)
                RUN_MEMORY=true
                ;;
            --services)
                RUN_SERVICES=true
                ;;
            --security)
                RUN_SECURITY=true
                ;;
            --help|-h)
                show_help
                exit 0
                ;;
            *)
                print_error "未知选项：$1"
                show_help
                exit 1
                ;;
        esac
        shift
    done
}

main() {
    parse_args "$@"
    if [ "${DRY_RUN}" = true ]; then
        print_warn "DRY-RUN：以下仅为预览，不会修改系统。"
        run_selected_modules
        return $?
    fi
    check_root
    ensure_runtime_dirs
    run_selected_modules
}

main "$@"
