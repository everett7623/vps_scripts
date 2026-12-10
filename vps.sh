#!/bin/bash
# ==============================================================================
# Script: vps.sh
# Project: https://github.com/everett7623/vps_scripts
# Purpose: Modular remote launcher for VPS Scripts.
# ==============================================================================

set -u

GITHUB_RAW_URL="https://raw.githubusercontent.com/everett7623/vps_scripts/main"
PROJECT_URL="https://github.com/everett7623/vps_scripts"
PROJECT_VERSION="1.1.32"
PROJECT_AUTHOR="everettlabs"
COMMUNITY_URL="https://nodeloc.com"
VPS_RECOMMEND_URL="https://vpsknow.com"
# seedloc.com is offline; point at project docs instead of a dead blog.
BLOG_URL="https://github.com/everett7623/vps_scripts/blob/main/README.md"
LAUNCHER_STYLE_VERSION="1.1.1"
LOCAL_REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" 2>/dev/null && pwd || printf '')"
DOWNLOAD_CONNECT_TIMEOUT="${VPS_DOWNLOAD_CONNECT_TIMEOUT:-6}"
DOWNLOAD_MAX_TIME="${VPS_DOWNLOAD_MAX_TIME:-60}"
DOCKER_REQUIRED_CHECK="command -v docker >/dev/null 2>&1 || { echo '请先安装 Docker（服务安装 → 1 → 1）' >&2; exit 1; };"
UI_WIDTH=80
UI_MAX_WIDTH=88
MENU_LABEL_WIDTH=20
REPO_DOWNLOAD_BASES=(
    "https://raw.githubusercontent.com/everett7623/vps_scripts/main"
    "https://github.com/everett7623/vps_scripts/raw/refs/heads/main"
    "https://cdn.jsdelivr.net/gh/everett7623/vps_scripts@main"
)

RESET='\033[0m'
RED='\033[1;91m'
GREEN='\033[1;92m'
YELLOW='\033[1;93m'
BLUE='\033[1;94m'
PURPLE='\033[1;95m'
CYAN='\033[1;96m'
WHITE='\033[1;97m'
BOLD='\033[1m'
DIM='\033[2m'
GRADIENT_COLORS=(
    '\033[38;2;0;255;0m'
    '\033[38;2;64;255;0m'
    '\033[38;2;128;255;0m'
    '\033[38;2;192;255;0m'
    '\033[38;2;255;255;0m'
)

DOWNLOAD_TOOL=""
INSTALL_PREFIX="${VPS_INSTALL_PREFIX:-/usr/local}"
INSTALL_BIN_DIR="${INSTALL_PREFIX}/bin"
INSTALL_LIB_DIR="${INSTALL_PREFIX}/lib/vps-scripts"
INSTALL_LAUNCHER="${INSTALL_LIB_DIR}/vps.sh"
INSTALL_COMMAND="${INSTALL_BIN_DIR}/vps"

check_environment() {
    if command -v curl >/dev/null 2>&1; then
        DOWNLOAD_TOOL="curl"
    elif command -v wget >/dev/null 2>&1; then
        DOWNLOAD_TOOL="wget"
    else
        echo -e "${RED}[错误] 系统需要 curl 或 wget 才能下载脚本。${RESET}"
        exit 1
    fi
}

clear_screen() {
    if [ -t 1 ] && [ -n "${TERM:-}" ] && [ "${TERM}" != "dumb" ] && command -v clear >/dev/null 2>&1; then
        clear
    fi
}

get_ui_width() {
    local terminal_width="${VPS_UI_WIDTH:-${COLUMNS:-}}"

    if ! [[ "${terminal_width}" =~ ^[0-9]+$ ]]; then
        if [ -n "${TERM:-}" ] && command -v tput >/dev/null 2>&1; then
            terminal_width=$(tput cols 2>/dev/null || printf '80')
        else
            terminal_width=80
        fi
    fi

    [[ "${terminal_width}" =~ ^[0-9]+$ ]] || terminal_width=80
    [ "${terminal_width}" -gt "${UI_MAX_WIDTH}" ] && terminal_width="${UI_MAX_WIDTH}"
    [ "${terminal_width}" -lt 24 ] && terminal_width=24
    printf '%s\n' "${terminal_width}"
}

text_display_width() {
    local text="${1:-}"
    local width=""
    local locale_name=""

    [ -z "${text}" ] && {
        printf '0\n'
        return
    }

    if command -v wc >/dev/null 2>&1; then
        width=$(printf '%s\n' "${text}" | wc -L 2>/dev/null || true)
        if ! [[ "${width}" =~ ^[1-9][0-9]*$ ]]; then
            for locale_name in C.UTF-8 C.utf8 en_US.UTF-8 en_US.utf8; do
                width=$(printf '%s\n' "${text}" | LC_ALL="${locale_name}" wc -L 2>/dev/null || true)
                [[ "${width}" =~ ^[1-9][0-9]*$ ]] && break
            done
        fi
    fi

    [[ "${width}" =~ ^[1-9][0-9]*$ ]] || width="${#text}"
    printf '%s\n' "${width}"
}

print_spaces() {
    local count="${1:-0}"
    [ "${count}" -gt 0 ] && printf '%*s' "${count}" ''
}

print_centered_line() {
    local text="${1}"
    local color="${2:-$WHITE}"
    local width="${3:-$UI_WIDTH}"
    local text_width=0
    local left_padding=0

    text_width=$(text_display_width "${text}")
    [ "${text_width}" -lt "${width}" ] && left_padding=$(((width - text_width) / 2))
    printf '%b' "${color}"
    print_spaces "${left_padding}"
    printf '%s%b\n' "${text}" "${RESET}"
}

print_labeled_value() {
    local indent="${1:-}"
    local label="${2}"
    local value="${3:-}"
    local label_width="${4:-12}"
    local current_width=0
    local value_width=0
    local total_width=0

    current_width=$(text_display_width "${label}")
    value_width=$(text_display_width "${value}")
    total_width=$(text_display_width "${indent}${label}")

    if [ $((total_width + label_width - current_width + value_width)) -gt "${UI_WIDTH}" ]; then
        printf '%b%s%s%b\n' "${CYAN}" "${indent}" "${label}" "${RESET}"
        printf '%s    %s\n' "${indent}" "${value}"
        return
    fi

    printf '%b%s%s%b' "${CYAN}" "${indent}" "${label}" "${RESET}"
    print_spaces "$((label_width > current_width ? label_width - current_width : 1))"
    printf '%s\n' "${value}"
}

draw_rule() {
    local width="${1:-$UI_WIDTH}"
    local color="${2:-$BLUE}"
    printf '%b' "${color}"
    printf '%*s' "${width}" '' | tr ' ' '='
    printf '%b\n' "${RESET}"
}

print_recommended_links() {
    local indent="${1:-}"

    print_labeled_value "${indent}" "GitHub 地址:" "${PROJECT_URL}"
    print_labeled_value "${indent}" "论坛推荐:" "${COMMUNITY_URL}"
    print_labeled_value "${indent}" "VPS 推荐:" "${VPS_RECOMMEND_URL}"
    print_labeled_value "${indent}" "项目文档:" "${BLOG_URL}"
}

print_header() {
    clear_screen
    UI_WIDTH=$(get_ui_width)

    draw_rule "${UI_WIDTH}" "${YELLOW}"
    print_centered_line "VPS 脚本集合 ${PROJECT_VERSION}" "${BOLD}${WHITE}"
    print_centered_line "模块化启动器 | 界面 ${LAUNCHER_STYLE_VERSION}" "${CYAN}"

    if [ "${UI_WIDTH}" -ge 82 ]; then
        echo ""
        echo -e "${GRADIENT_COLORS[0]} #     # #####   #####       #####   #####  #####   ### #####  #####  #####  ${RESET}"
        echo -e "${GRADIENT_COLORS[1]} #     # #    # #     #     #     # #     # #    #   #  #    #   #   #     # ${RESET}"
        echo -e "${GRADIENT_COLORS[2]} #     # #    # #           #       #       #    #   #  #    #   #   #       ${RESET}"
        echo -e "${GRADIENT_COLORS[3]} #     # #####   #####       #####  #       #####    #  #####    #    #####  ${RESET}"
        echo -e "${GRADIENT_COLORS[4]}  #   #  #            #           # #       #   #    #  #        #         # ${RESET}"
        echo -e "${GRADIENT_COLORS[3]}   # #   #      #     #     #     # #     # #    #   #  #        #   #     # ${RESET}"
        echo -e "${GRADIENT_COLORS[2]}    #    #       #####       #####   #####  #     # ### #        #    #####  ${RESET}"
    fi

    echo ""
    print_recommended_links "  "
    echo ""
    print_centered_line "安全下载 | 语法校验 | 临时隔离运行" "${GREEN}"
    print_centered_line "By'${PROJECT_AUTHOR}" "${DIM}"
    draw_rule "${UI_WIDTH}" "${YELLOW}"
    echo ""
}

print_panel_title() {
    printf '%b  [ %s ]%b\n' "${BOLD}${WHITE}" "$1" "${RESET}"
    draw_rule "${UI_WIDTH}" "${PURPLE}"
}

print_runtime_kv() {
    local key="${1}"
    local value="${2:-}"
    print_labeled_value "" "${key}:" "${value}" 14
}

print_runtime_step() {
    local current="${1}"
    local total="${2}"
    local message="${3}"
    printf "%b[%s/%s]%b %s\n" "${PURPLE}" "${current}" "${total}" "${RESET}" "${message}"
}

print_status_line() {
    if [ "${UI_WIDTH}" -ge 64 ]; then
        printf '%b下载工具:%b %s  %b|%b  %b启动器:%b 模块化  %b|%b  %b主题:%b neon-shell\n' \
            "${DIM}" "${RESET}" "${DOWNLOAD_TOOL}" "${DIM}" "${RESET}" \
            "${DIM}" "${RESET}" "${DIM}" "${RESET}" "${DIM}" "${RESET}"
    else
        print_labeled_value "" "下载工具:" "${DOWNLOAD_TOOL}" 12
        print_labeled_value "" "启动器:" "模块化" 12
        print_labeled_value "" "主题:" "neon-shell" 12
    fi
    echo ""
}

pause_for_menu() {
    echo ""
    echo -e "${CYAN}[按任意键返回]${RESET}"
    read -n 1 -s -r
}

invalid_choice() {
    echo -e "${RED}无效选项，请重新输入。${RESET}"
    sleep 1
}

read_menu_choice() {
    local prompt="${1}"

    MENU_CHOICE=""
    if ! read -r -p "${prompt}" MENU_CHOICE; then
        echo ""
        echo -e "${YELLOW}[提示] 输入已结束，返回上级菜单。${RESET}"
        sleep 1
        return 1
    fi

    return 0
}

print_menu_section() {
    local label="${1}"
    echo ""
    printf '%b── %s%b\n' "${DIM}" "${label}" "${RESET}"
}

print_menu_item() {
    local key="${1}"
    local label="${2}"
    local detail="${3:-}"
    local label_width=0
    local padding=0

    printf "%b%2s%b. %b%s%b" "${YELLOW}" "${key}" "${RESET}" "${BOLD}" "${label}" "${RESET}"
    [ -z "${detail}" ] && {
        printf "\n"
        return
    }

    if [ "${UI_WIDTH}" -lt 64 ]; then
        printf "\n%b     └─ %s%b\n" "${DIM}" "${detail}" "${RESET}"
        return
    fi

    label_width=$(text_display_width "${label}")
    padding=$((MENU_LABEL_WIDTH > label_width ? MENU_LABEL_WIDTH - label_width : 1))
    print_spaces "${padding}"
    printf "%b│ %s%b" "${DIM}" "${detail}" "${RESET}"
    printf "\n"
}

is_safe_repo_path() {
    local script_rel_path="${1}"
    [[ -n "${script_rel_path}" ]] && [[ "${script_rel_path}" != /* ]] && [[ "${script_rel_path}" != *".."* ]]
}

download_file_with_tool() {
    local url="${1}"
    local output="${2}"

    case "${DOWNLOAD_TOOL}" in
        curl)
            curl -fsSL --connect-timeout "${DOWNLOAD_CONNECT_TIMEOUT}" --max-time "${DOWNLOAD_MAX_TIME}" "${url}" -o "${output}"
            ;;
        wget)
            wget -q --connect-timeout="${DOWNLOAD_CONNECT_TIMEOUT}" --timeout="${DOWNLOAD_MAX_TIME}" -O "${output}" "${url}"
            ;;
        *)
            return 1
            ;;
    esac
}

copy_local_repo_file() {
    local relative_path="${1}"
    local output="${2}"
    local source_file=""

    [ -n "${LOCAL_REPO_ROOT}" ] || return 1
    source_file="${LOCAL_REPO_ROOT}/${relative_path}"

    if [ -f "${source_file}" ] && cp "${source_file}" "${output}" && bash -n "${output}" 2>/dev/null; then
        return 0
    fi

    return 1
}

download_repo_file() {
    local relative_path="${1}"
    local output="${2}"
    local base_url=""
    local attempt=0

    if copy_local_repo_file "${relative_path}" "${output}"; then
        return 0
    fi

    for base_url in "${REPO_DOWNLOAD_BASES[@]}"; do
        for attempt in 1 2; do
            : > "${output}"
            if download_file_with_tool "${base_url}/${relative_path}" "${output}" &&
               [ -s "${output}" ] &&
               bash -n "${output}" 2>/dev/null; then
                return 0
            fi
            [ "${attempt}" -lt 2 ] && sleep 1
        done
    done

    return 1
}

download_repo_bundle() {
    local script_rel_path="${1}"
    local script_file="${2}"
    local runtime_root="${3}"
    local status_dir=""
    local script_status=""
    local lib_status=""
    local config_status=""

    status_dir=$(mktemp -d "/tmp/vps_download_status.XXXXXX") || return 1
    script_status="${status_dir}/script"
    lib_status="${status_dir}/lib"
    config_status="${status_dir}/config"

    (download_repo_file "${script_rel_path}" "${script_file}"; echo $? > "${script_status}") &
    (download_repo_file "lib/common_functions.sh" "${runtime_root}/lib/common_functions.sh"; echo $? > "${lib_status}") &
    (download_repo_file "config/vps_scripts.conf" "${runtime_root}/config/vps_scripts.conf"; echo $? > "${config_status}") &
    wait

    if [ "$(cat "${script_status}" 2>/dev/null || echo 1)" -eq 0 ] &&
       [ "$(cat "${lib_status}" 2>/dev/null || echo 1)" -eq 0 ] &&
       [ "$(cat "${config_status}" 2>/dev/null || echo 1)" -eq 0 ]; then
        rm -rf "${status_dir}"
        return 0
    fi

    rm -rf "${status_dir}"
    return 1
}

require_install_permission() {
    if [ -n "${VPS_INSTALL_PREFIX:-}" ]; then
        return 0
    fi

    if [ -w "${INSTALL_PREFIX}" ] || { [ -d "${INSTALL_BIN_DIR}" ] && [ -w "${INSTALL_BIN_DIR}" ]; }; then
        return 0
    fi

    if [ "${EUID}" -ne 0 ]; then
        echo -e "${RED}[错误] 安装到 ${INSTALL_PREFIX} 需要 root 权限。${RESET}"
        echo -e "${DIM}请使用 sudo 重新运行，或将 VPS_INSTALL_PREFIX 设置为可写目录。${RESET}"
        return 1
    fi
}

install_vps_command() {
    local launcher_temp=""
    local command_temp=""
    local source_override="${VPS_INSTALL_SOURCE_OVERRIDE:-}"

    check_environment
    require_install_permission || return 1

    launcher_temp=$(mktemp "/tmp/vps_launcher.XXXXXX") || return 1
    command_temp=$(mktemp "/tmp/vps_command.XXXXXX") || {
        rm -f "${launcher_temp}"
        return 1
    }

    if [ -n "${source_override}" ]; then
        if [ ! -f "${source_override}" ]; then
            echo -e "${RED}[错误] 找不到安装源文件：${source_override}${RESET}"
            rm -f "${launcher_temp}" "${command_temp}"
            return 1
        fi
        cp "${source_override}" "${launcher_temp}"
    elif ! download_repo_file "vps.sh" "${launcher_temp}"; then
        echo -e "${RED}[错误] 下载最新版启动器失败。${RESET}"
        rm -f "${launcher_temp}" "${command_temp}"
        return 1
    fi

    if [ ! -s "${launcher_temp}" ] || ! bash -n "${launcher_temp}"; then
        echo -e "${RED}[错误] 下载内容为空或语法无效，已拒绝安装。${RESET}"
        rm -f "${launcher_temp}" "${command_temp}"
        return 1
    fi

    printf '%s\n' \
        '#!/bin/bash' \
        "exec bash \"${INSTALL_LAUNCHER}\" \"\$@\"" > "${command_temp}"

    if ! mkdir -p "${INSTALL_BIN_DIR}" "${INSTALL_LIB_DIR}" ||
       ! install -m 0755 "${launcher_temp}" "${INSTALL_LAUNCHER}" ||
       ! install -m 0755 "${command_temp}" "${INSTALL_COMMAND}"; then
        echo -e "${RED}[错误] 安装 vps 快捷命令失败。${RESET}"
        rm -f "${launcher_temp}" "${command_temp}"
        return 1
    fi

    rm -f "${launcher_temp}" "${command_temp}"
    echo -e "${GREEN}[完成] 快捷命令已安装：${INSTALL_COMMAND}${RESET}"
    echo -e "${WHITE}现在可在任意目录输入 ${CYAN}vps${WHITE} 重新打开脚本。${RESET}"

    case ":${PATH}:" in
        *":${INSTALL_BIN_DIR}:"*) ;;
        *)
            echo -e "${YELLOW}[提示] ${INSTALL_BIN_DIR} 当前不在 PATH 中。${RESET}"
            echo -e "${DIM}请重新登录终端，或将该目录加入 shell 的 PATH。${RESET}"
            ;;
    esac
}

is_managed_vps_command() {
    [ -f "${INSTALL_COMMAND}" ] &&
        grep -Fq "exec bash \"${INSTALL_LAUNCHER}\" \"\$@\"" "${INSTALL_COMMAND}"
}

auto_install_vps_command() {
    local policy="${VPS_AUTO_INSTALL_COMMAND:-auto}"

    case "${policy}" in
        false|no|off|0)
            return 0
            ;;
        auto)
            if [ ! -t 0 ] || [ ! -t 1 ]; then
                return 0
            fi
            ;;
        true|yes|on|1)
            ;;
        *)
            echo -e "${YELLOW}[提示] 忽略无效的 VPS_AUTO_INSTALL_COMMAND：${policy}${RESET}"
            return 0
            ;;
    esac

    if [ -x "${INSTALL_COMMAND}" ] && [ -x "${INSTALL_LAUNCHER}" ]; then
        return 0
    fi

    if [ -e "${INSTALL_COMMAND}" ] && ! is_managed_vps_command; then
        echo -e "${YELLOW}[提示] ${INSTALL_COMMAND} 已存在且不属于本项目，未自动覆盖。${RESET}"
        echo -e "${DIM}如确认可以替换，请手动执行：sudo bash vps.sh --install${RESET}"
        return 0
    fi

    if [ -z "${VPS_INSTALL_PREFIX:-}" ] && [ "${EUID}" -ne 0 ]; then
        echo -e "${YELLOW}[提示] 尚未安装 vps 快捷命令；自动安装需要 root 权限。${RESET}"
        echo -e "${DIM}请执行：sudo bash vps.sh --install${RESET}"
        return 0
    fi

    echo -e "${CYAN}[信息] 首次运行，正在自动创建 vps 快捷命令...${RESET}"
    if [ -z "${VPS_INSTALL_SOURCE_OVERRIDE:-}" ] && [ -f "${BASH_SOURCE[0]}" ]; then
        if ! VPS_INSTALL_SOURCE_OVERRIDE="${BASH_SOURCE[0]}" install_vps_command; then
            echo -e "${YELLOW}[提示] 自动创建失败，当前启动器仍可继续使用。${RESET}"
        fi
    elif ! install_vps_command; then
        echo -e "${YELLOW}[提示] 自动创建失败，当前启动器仍可继续使用。${RESET}"
    fi
}

uninstall_vps_command() {
    require_install_permission || return 1

    rm -f "${INSTALL_COMMAND}" "${INSTALL_LAUNCHER}"
    rmdir "${INSTALL_LIB_DIR}" 2>/dev/null || true
    echo -e "${GREEN}[完成] vps 快捷命令已移除。${RESET}"
}

show_help() {
    printf '%s\n' \
        "用法：bash vps.sh [选项]" \
        "" \
        "选项：" \
        "  --install            安装或更新持久化 vps 快捷命令" \
        "  --uninstall-command  移除持久化 vps 快捷命令" \
        "  --help               显示此帮助信息"
}

run_repo_script() {
    local script_rel_path="${1}"
    local temp_root=""
    local script_file=""
    local exit_code=0

    print_header
    print_panel_title "官方模块"
    print_runtime_kv "模块路径" "${script_rel_path}"
    print_runtime_kv "运行模式" "临时隔离目录"
    print_runtime_kv "安全校验" "路径校验 + bash -n"
    [ -n "${LOCAL_REPO_ROOT}" ] && [ -f "${LOCAL_REPO_ROOT}/${script_rel_path}" ] &&
        print_runtime_kv "加载来源" "本地仓库优先，远程备用"
    echo ""

    print_runtime_step 1 4 "校验模块路径"
    if ! is_safe_repo_path "${script_rel_path}"; then
        echo -e "${RED}[错误] 仓库脚本路径无效。${RESET}"
        pause_for_menu
        return 1
    fi

    temp_root=$(mktemp -d "/tmp/vps_repo_runtime.XXXXXX") || {
        echo -e "${RED}[错误] 创建临时运行目录失败。${RESET}"
        pause_for_menu
        return 1
    }
    script_file="${temp_root}/${script_rel_path}"

    print_runtime_step 2 4 "初始化运行目录"
    if ! mkdir -p "$(dirname "${script_file}")" "${temp_root}/lib" "${temp_root}/config"; then
        rm -rf "${temp_root}"
        echo -e "${RED}[错误] 初始化模块运行目录失败。${RESET}"
        pause_for_menu
        return 1
    fi

    print_runtime_step 3 4 "并发加载模块与公共依赖"
    if ! download_repo_bundle "${script_rel_path}" "${script_file}" "${temp_root}"; then
        rm -rf "${temp_root}"
        echo -e "${RED}[错误] 下载模块失败。${RESET}"
        echo -e "${DIM}已尝试 GitHub Raw、GitHub 备用路径与 jsDelivr。${RESET}"
        pause_for_menu
        return 1
    fi

    print_runtime_step 4 4 "执行模块"
    echo ""
    bash "${script_file}" || exit_code=$?
    if [ "${exit_code}" -eq 0 ]; then
        echo ""
        echo -e "${GREEN}[完成] 模块执行结束。${RESET}"
    elif [ "${exit_code}" -eq 130 ]; then
        echo ""
        echo -e "${YELLOW}[取消] 模块被中断（Ctrl+C）。${RESET}"
        echo -e "${DIM}退出码: ${exit_code} | 模块: ${script_rel_path}${RESET}"
    else
        echo ""
        echo -e "${RED}[错误] 模块执行失败。${RESET}"
        echo -e "${DIM}退出码: ${exit_code} | 模块: ${script_rel_path}${RESET}"
    fi

    rm -rf "${temp_root}"
    pause_for_menu
    return "${exit_code}"
}

run_remote_script_url() {
    local url="${1}"
    local label="${2}"
    shift 2
    local -a script_args=("$@")
    local temp_root=""
    local temp_file=""

    print_header
    print_panel_title "第三方脚本"
    echo -e "${WHITE}> ${label}${RESET}"
    echo -e "${DIM}URL:${RESET} ${url}"
    echo ""
    read -r -p "是否下载并运行此第三方脚本？[y/N]: " confirm
    if [[ ! "${confirm}" =~ ^[Yy]$ ]]; then
        echo -e "${YELLOW}已取消。${RESET}"
        pause_for_menu
        return 0
    fi

    temp_root=$(mktemp -d "/tmp/vps_remote_script.XXXXXX") || {
        echo -e "${RED}[错误] 创建临时目录失败。${RESET}"
        pause_for_menu
        return 1
    }
    temp_file="${temp_root}/script.sh"

    if ! download_file_with_tool "${url}" "${temp_file}" || [ ! -s "${temp_file}" ]; then
        rm -rf -- "${temp_root}"
        echo -e "${RED}[错误] 下载第三方脚本失败。${RESET}"
        pause_for_menu
        return 1
    fi

    if ! bash -n "${temp_file}" 2>/dev/null; then
        rm -rf -- "${temp_root}"
        echo -e "${RED}[错误] 下载内容语法检查未通过，已拒绝执行。${RESET}"
        pause_for_menu
        return 1
    fi

    chmod +x "${temp_file}" 2>/dev/null || true
    local exit_code=0
    (cd "${temp_root}" && bash "${temp_file}" "${script_args[@]}") || exit_code=$?
    if [ "${exit_code}" -ne 0 ]; then
        echo ""
        echo -e "${RED}[错误] 第三方脚本执行失败。${RESET}"
    fi

    rm -rf -- "${temp_root}"
    pause_for_menu
    return "${exit_code}"
}

run_remote_command() {
    local command_to_run="${1}"
    local description="${2:-third-party command}"
    local temp_root=""
    local temp_file=""

    print_header
    print_panel_title "第三方命令"
    echo -e "${WHITE}> ${description}${RESET}"
    echo -e "${DIM}${command_to_run}${RESET}"
    echo ""
    read -r -p "是否运行此命令？[y/N]: " confirm
    if [[ ! "${confirm}" =~ ^[Yy]$ ]]; then
        echo -e "${YELLOW}已取消。${RESET}"
        pause_for_menu
        return 0
    fi

    temp_root=$(mktemp -d "/tmp/vps_remote_command.XXXXXX") || {
        echo -e "${RED}[错误] 创建临时命令目录失败。${RESET}"
        pause_for_menu
        return 1
    }
    temp_file="${temp_root}/command.sh"

    {
        printf '%s\n' '#!/bin/bash'
        printf '%s\n' 'set -eo pipefail'
        printf '%s\n' "${command_to_run}"
    } > "${temp_file}"

    if ! bash -n "${temp_file}" 2>/dev/null; then
        rm -rf -- "${temp_root}"
        echo -e "${RED}[错误] 命令脚本语法检查未通过，已拒绝执行。${RESET}"
        pause_for_menu
        return 1
    fi

    local exit_code=0
    (cd "${temp_root}" && bash "${temp_file}") || exit_code=$?
    if [ "${exit_code}" -ne 0 ]; then
        echo ""
        echo -e "${RED}[错误] 第三方命令执行失败。${RESET}"
    fi

    rm -rf -- "${temp_root}"
    pause_for_menu
    return "${exit_code}"
}

system_tools_menu() {
    while true; do
        print_header
        print_status_line
        print_panel_title "系统工具"
        print_menu_item 1 "查看系统信息" "硬件、内核与网络"
        print_menu_item 2 "安装常用依赖" "基础运行环境软件包"
        print_menu_item 3 "更新系统软件包" "安全的软件包更新流程"
        print_menu_item 4 "清理系统垃圾" "缓存与残留文件清理"
        print_menu_item 5 "优化系统参数" "内核与运行参数调优"
        print_menu_item 6 "修改主机名" "更新服务器名称"
        print_menu_item 7 "设置系统时区" "时钟与时区同步"
        print_menu_item 8 "系统健康巡检" "负载、磁盘、内存与服务"
        print_menu_item 9 "安全基线巡检" "SSH、防火墙、端口与账号"
        print_menu_item 0 "返回"
        echo ""
        read_menu_choice "请选择 [0-9]: " || return 0
        choice="${MENU_CHOICE}"

        case "${choice}" in
            1) run_repo_script "scripts/system_tools/system_info.sh" ;;
            2) run_repo_script "scripts/system_tools/install_deps.sh" ;;
            3) run_repo_script "scripts/system_tools/update_system.sh" ;;
            4) run_repo_script "scripts/system_tools/clean_system.sh" ;;
            5) run_repo_script "scripts/system_tools/optimize_system.sh" ;;
            6) run_repo_script "scripts/system_tools/change_hostname.sh" ;;
            7) run_repo_script "scripts/system_tools/set_timezone.sh" ;;
            8) run_repo_script "scripts/system_tools/health_check.sh" ;;
            9) run_repo_script "scripts/system_tools/security_audit.sh" ;;
            0) return ;;
            *) invalid_choice ;;
        esac
    done
}

network_test_menu() {
    while true; do
        print_header
        print_status_line
        print_panel_title "网络测试"
        print_menu_item 1 "回程路由测试" "查看网络返回路径"
        print_menu_item 2 "带宽测速" "测速节点与链路"
        print_menu_item 3 "IP 质量检测" "ASN、地区与黑名单提示"
        print_menu_item 4 "网络质量检测" "路由与延迟综合检查"
        print_menu_item 5 "流媒体解锁测试" "媒体服务地区检测"
        print_menu_item 0 "返回"
        echo ""
        echo -e "${DIM}更多第三方检测工具可在“社区脚本”菜单中使用。${RESET}"
        echo ""
        read_menu_choice "请选择 [0-5]: " || return 0
        choice="${MENU_CHOICE}"

        case "${choice}" in
            1) run_repo_script "scripts/network_test/backhaul_route_test.sh" ;;
            2) run_repo_script "scripts/network_test/bandwidth_test.sh" ;;
            3) run_repo_script "scripts/network_test/ip_quality_test.sh" ;;
            4) run_repo_script "scripts/network_test/network_quality_test.sh" ;;
            5) run_repo_script "scripts/network_test/streaming_unlock_test.sh" ;;
            0) return ;;
            *) invalid_choice ;;
        esac
    done
}

performance_test_menu() {
    while true; do
        print_header
        print_status_line
        print_panel_title "性能测试"
        print_menu_item 1 "CPU 基准测试" "单核与多核性能"
        print_menu_item 2 "磁盘 I/O 测试" "fio 与存储检查"
        print_menu_item 3 "内存基准测试" "吞吐量与延迟"
        print_menu_item 4 "网络吞吐测试" "iperf 类检测"
        print_menu_item 0 "返回"
        echo ""
        read_menu_choice "请选择 [0-4]: " || return 0
        choice="${MENU_CHOICE}"

        case "${choice}" in
            1) run_repo_script "scripts/performance_test/cpu_benchmark.sh" ;;
            2) run_repo_script "scripts/performance_test/disk_io_benchmark.sh" ;;
            3) run_repo_script "scripts/performance_test/memory_benchmark.sh" ;;
            4) run_repo_script "scripts/performance_test/network_throughput_test.sh" ;;
            0) return ;;
            *) invalid_choice ;;
        esac
    done
}

service_install_containers_menu() {
    while true; do
        print_header
        print_status_line
        print_panel_title "服务安装 · 容器与编排"
        print_menu_item 1 "Docker" "容器运行环境"
        print_menu_item 2 "Kubernetes" "集群环境"
        print_menu_item 0 "返回"
        echo ""
        read_menu_choice "请选择 [0-2]: " || return 0
        choice="${MENU_CHOICE}"
        case "${choice}" in
            1) run_repo_script "scripts/service_install/docker.sh" ;;
            2) run_repo_script "scripts/service_install/kubernetes.sh" ;;
            0) return ;;
            *) invalid_choice ;;
        esac
    done
}

service_install_web_menu() {
    while true; do
        print_header
        print_status_line
        print_panel_title "服务安装 · Web 与站点"
        print_menu_item 1 "LDNMP" "轻量网站环境"
        print_menu_item 2 "Nginx" "Web 服务器"
        print_menu_item 3 "Caddy" "自动 HTTPS 服务器"
        print_menu_item 4 "WordPress" "CMS 部署"
        print_menu_item 0 "返回"
        echo ""
        read_menu_choice "请选择 [0-4]: " || return 0
        choice="${MENU_CHOICE}"
        case "${choice}" in
            1) run_repo_script "scripts/service_install/ldnmp.sh" ;;
            2) run_repo_script "scripts/service_install/nginx.sh" ;;
            3) run_remote_command "arch=\$(uname -m); case \"\${arch}\" in x86_64) arch=amd64 ;; aarch64|arm64) arch=arm64 ;; *) echo \"Unsupported architecture: \${arch}\" >&2; exit 1 ;; esac; tmp=\$(mktemp /tmp/caddy.XXXXXX) || exit 1; curl -fsSL \"https://caddyserver.com/api/download?os=linux&arch=\${arch}\" -o \"\${tmp}\" || { rm -f -- \"\${tmp}\"; exit 1; }; case \"\$(od -An -N4 -tx1 \"\${tmp}\" | tr -d ' \\n')\" in 7f454c46) ;; *) echo \"Downloaded Caddy is not an ELF binary\" >&2; rm -f -- \"\${tmp}\"; exit 1 ;; esac; install -m 0755 \"\${tmp}\" /usr/bin/caddy; rm -f -- \"\${tmp}\"; /usr/bin/caddy version" "Caddy web server" ;;
            4) run_repo_script "scripts/service_install/wordpress.sh" ;;
            0) return ;;
            *) invalid_choice ;;
        esac
    done
}

service_install_database_menu() {
    while true; do
        print_header
        print_status_line
        print_panel_title "服务安装 · 数据库与缓存"
        print_menu_item 1 "MySQL" "数据库服务器"
        print_menu_item 2 "PostgreSQL" "数据库服务器"
        print_menu_item 3 "Redis" "缓存与队列"
        print_menu_item 0 "返回"
        echo ""
        read_menu_choice "请选择 [0-3]: " || return 0
        choice="${MENU_CHOICE}"
        case "${choice}" in
            1) run_repo_script "scripts/service_install/mysql.sh" ;;
            2) run_repo_script "scripts/service_install/postgresql.sh" ;;
            3) run_repo_script "scripts/service_install/redis.sh" ;;
            0) return ;;
            *) invalid_choice ;;
        esac
    done
}

service_install_runtime_menu() {
    while true; do
        print_header
        print_status_line
        print_panel_title "服务安装 · 语言运行时"
        print_menu_item 1 "Node.js" "JavaScript 运行环境"
        print_menu_item 2 "Python" "Python 运行环境"
        print_menu_item 3 "Go" "Go 运行环境"
        print_menu_item 4 "Java" "JDK 与开发工具"
        print_menu_item 5 "Rust" "Cargo 工具链"
        print_menu_item 6 "Ruby" "Ruby 运行环境"
        print_menu_item 0 "返回"
        echo ""
        read_menu_choice "请选择 [0-6]: " || return 0
        choice="${MENU_CHOICE}"
        case "${choice}" in
            1) run_repo_script "scripts/service_install/nodejs.sh" ;;
            2) run_repo_script "scripts/service_install/python.sh" ;;
            3) run_repo_script "scripts/service_install/go.sh" ;;
            4) run_repo_script "scripts/service_install/java.sh" ;;
            5) run_repo_script "scripts/service_install/rust.sh" ;;
            6) run_repo_script "scripts/service_install/ruby.sh" ;;
            0) return ;;
            *) invalid_choice ;;
        esac
    done
}

service_install_panel_menu() {
    while true; do
        print_header
        print_status_line
        print_panel_title "服务安装 · 控制面板"
        print_menu_item 1 "1Panel" "服务器控制面板"
        print_menu_item 2 "宝塔面板" "服务器控制面板"
        print_menu_item 3 "aaPanel" "服务器控制面板"
        print_menu_item 4 "WP Panel" "WordPress 面板"
        print_menu_item 5 "AMH" "小众控制面板"
        print_menu_item 6 "CyberPanel" "小众控制面板"
        print_menu_item 0 "返回"
        echo ""
        read_menu_choice "请选择 [0-6]: " || return 0
        choice="${MENU_CHOICE}"
        case "${choice}" in
            1) run_repo_script "scripts/service_install/1panel.sh" ;;
            2) run_repo_script "scripts/service_install/btpanel.sh" ;;
            3) run_repo_script "scripts/service_install/aapanel.sh" ;;
            4) run_repo_script "scripts/service_install/wppanel.sh" ;;
            5) run_repo_script "scripts/service_install/amh.sh" ;;
            6) run_repo_script "scripts/service_install/cyberpanel.sh" ;;
            0) return ;;
            *) invalid_choice ;;
        esac
    done
}

service_install_paas_menu() {
    while true; do
        print_header
        print_status_line
        print_panel_title "服务安装 · 自托管平台"
        print_menu_item 1 "Coolify" "自托管 PaaS 部署平台"
        print_menu_item 2 "Dokploy" "自托管 PaaS 部署平台"
        print_menu_item 3 "Portainer" "Docker 可视化面板"
        print_menu_item 4 "Dockge" "Compose 栈管理面板"
        print_menu_item 5 "Nginx Proxy Manager" "可视化反代与证书"
        print_menu_item 0 "返回"
        echo ""
        read_menu_choice "请选择 [0-5]: " || return 0
        choice="${MENU_CHOICE}"
        case "${choice}" in
            1) run_remote_script_url "https://cdn.coollabs.io/coolify/install.sh" "Coolify self-hosted PaaS" ;;
            2) run_remote_script_url "https://dokploy.com/install.sh" "Dokploy self-hosted PaaS" ;;
            3) run_remote_command "${DOCKER_REQUIRED_CHECK} docker volume create portainer_data && docker run -d -p 9443:9443 --name portainer --restart=always -v /var/run/docker.sock:/var/run/docker.sock -v portainer_data:/data portainer/portainer-ce:latest && echo 'Portainer: https://<服务器IP>:9443'" "Portainer CE" ;;
            4) run_remote_command "${DOCKER_REQUIRED_CHECK} mkdir -p /opt/stacks /opt/dockge && curl -fsSL https://raw.githubusercontent.com/louislam/dockge/master/compose.yaml -o /opt/dockge/compose.yaml && docker compose -f /opt/dockge/compose.yaml up -d && echo 'Dockge: http://<服务器IP>:5001'" "Dockge compose manager" ;;
            5) run_remote_command "${DOCKER_REQUIRED_CHECK} docker run -d --name nginx-proxy-manager --restart=unless-stopped -p 80:80 -p 81:81 -p 443:443 -v npm_data:/data -v npm_letsencrypt:/etc/letsencrypt jc21/nginx-proxy-manager:latest && echo 'Nginx Proxy Manager: http://<服务器IP>:81（需占用 80/443 端口）'" "Nginx Proxy Manager" ;;
            0) return ;;
            *) invalid_choice ;;
        esac
    done
}

service_install_cicd_menu() {
    while true; do
        print_header
        print_status_line
        print_panel_title "服务安装 · CI/CD"
        print_menu_item 1 "Jenkins" "自动化服务"
        print_menu_item 0 "返回"
        echo ""
        read_menu_choice "请选择 [0-1]: " || return 0
        choice="${MENU_CHOICE}"
        case "${choice}" in
            1) run_repo_script "scripts/service_install/jenkins.sh" ;;
            0) return ;;
            *) invalid_choice ;;
        esac
    done
}

service_install_menu() {
    while true; do
        print_header
        print_status_line
        print_panel_title "服务安装"
        print_menu_item 1 "容器与编排" "Docker、Kubernetes"
        print_menu_item 2 "Web 与站点" "LDNMP、Nginx、Caddy、WordPress"
        print_menu_item 3 "数据库与缓存" "MySQL、PostgreSQL、Redis"
        print_menu_item 4 "语言运行时" "Node、Python、Go、Java、Rust、Ruby"
        print_menu_item 5 "控制面板" "1Panel、宝塔、aaPanel 等"
        print_menu_item 6 "自托管平台" "Coolify、Portainer、Dockge 等"
        print_menu_item 7 "CI/CD" "Jenkins"
        print_menu_item 0 "返回"
        echo ""
        read_menu_choice "请选择 [0-7]: " || return 0
        choice="${MENU_CHOICE}"
        case "${choice}" in
            1) service_install_containers_menu ;;
            2) service_install_web_menu ;;
            3) service_install_database_menu ;;
            4) service_install_runtime_menu ;;
            5) service_install_panel_menu ;;
            6) service_install_paas_menu ;;
            7) service_install_cicd_menu ;;
            0) return ;;
            *) invalid_choice ;;
        esac
    done
}

community_bench_menu() {
    while true; do
        print_header
        print_status_line
        print_panel_title "社区脚本 · 性能基准"
        print_menu_item 1 "YABS 性能测试" "综合基准脚本"
        print_menu_item 2 "Bench.sh 快速测试" "经典快速基准"
        print_menu_item 3 "XY 硬件质量体检" "CPU/IO 性能评估"
        print_menu_item 4 "spiritLHLS ecs" "综合性能测试"
        print_menu_item 5 "超售检测" "内存压力测试"
        print_menu_item 0 "返回"
        echo ""
        read_menu_choice "请选择 [0-5]: " || return 0
        choice="${MENU_CHOICE}"
        case "${choice}" in
            1) run_remote_script_url "https://raw.githubusercontent.com/masonr/yet-another-bench-script/master/yabs.sh" "YABS benchmark" ;;
            2) run_remote_script_url "https://raw.githubusercontent.com/teddysun/across/master/bench.sh" "Bench.sh quick benchmark" ;;
            3) run_remote_script_url "https://Check.Place" "XY hardware check" "-H" ;;
            4) run_remote_script_url "https://gitlab.com/spiritysdx/za/-/raw/main/ecs.sh" "spiritLHLS ecs" ;;
            5) run_remote_script_url "https://raw.githubusercontent.com/uselibrary/memoryCheck/main/memoryCheck.sh" "Oversell check" ;;
            0) return ;;
            *) invalid_choice ;;
        esac
    done
}

community_network_menu() {
    while true; do
        print_header
        print_status_line
        print_panel_title "社区脚本 · 网络与 IP"
        print_menu_item 1 "XY-IP 质量检测" "IP 风险与黑名单"
        print_menu_item 2 "XY 网络质量检测" "路由与延迟"
        print_menu_item 3 "NextTrace 回程路由" "可视化路由追踪"
        print_menu_item 4 "Nodequality" "节点质量评分"
        print_menu_item 5 "流媒体解锁测试" "流媒体服务检测"
        print_menu_item 6 "响应时间测试" "curl 请求耗时"
        print_menu_item 7 "AutoTrace" "路由追踪工具"
        print_menu_item 0 "返回"
        echo ""
        read_menu_choice "请选择 [0-7]: " || return 0
        choice="${MENU_CHOICE}"
        case "${choice}" in
            1) run_remote_script_url "https://Check.Place" "XY IP quality check" "-I" ;;
            2) run_remote_script_url "https://Check.Place" "XY network quality check" "-N" ;;
            3) run_remote_script_url "https://raw.githubusercontent.com/nxtrace/NTrace-core/main/nt_install.sh" "NextTrace installer" ;;
            4) run_remote_script_url "https://run.NodeQuality.com" "Nodequality test" ;;
            5) run_remote_script_url "https://media.ispvps.com" "Media unlock test" ;;
            6) run_remote_script_url "https://nodebench.mereith.com/scripts/curltime.sh" "Response time test" ;;
            7) run_remote_script_url "https://raw.githubusercontent.com/Chennhaoo/Shell_Bash/master/AutoTrace.sh" "AutoTrace" ;;
            0) return ;;
            *) invalid_choice ;;
        esac
    done
}

community_toolbox_menu() {
    while true; do
        print_header
        print_status_line
        print_panel_title "社区脚本 · 社区工具箱"
        print_menu_item 1 "SSH 工具" "远程访问辅助"
        print_menu_item 2 "科技 Lion 工具箱" "社区综合工具箱"
        print_menu_item 3 "NodeScriptKit" "NodeSeek 测试工具"
        print_menu_item 0 "返回"
        echo ""
        read_menu_choice "请选择 [0-3]: " || return 0
        choice="${MENU_CHOICE}"
        case "${choice}" in
            1) run_remote_script_url "https://raw.githubusercontent.com/eooce/ssh_tool/main/ssh_tool.sh" "SSH tool" ;;
            2) run_remote_script_url "https://raw.githubusercontent.com/kejilion/sh/main/kejilion.sh" "KejiLion toolbox" ;;
            3) run_remote_script_url "https://sh.nodeseek.com" "NodeScriptKit" ;;
            0) return ;;
            *) invalid_choice ;;
        esac
    done
}

community_legacy_menu() {
    while true; do
        print_header
        print_status_line
        print_panel_title "社区脚本 · 旧版与归档"
        print_menu_item 1 "JCNF 工具箱" "旧版（降权保留）"
        print_menu_item 2 "BlueSkyXN 工具箱" "旧版（2023 后未更新）"
        print_menu_item 3 "多线路测速" "旧版（上游已归档）"
        print_menu_item 4 "NodeLoc 综合测试" "旧版（abc.sd 域名已失效）"
        print_menu_item 0 "返回"
        echo ""
        read_menu_choice "请选择 [0-4]: " || return 0
        choice="${MENU_CHOICE}"
        case "${choice}" in
            1) run_remote_script_url "https://raw.githubusercontent.com/Netflixxp/jcnf-box/main/jcnfbox.sh" "JCNF toolbox (legacy)" ;;
            2) run_remote_script_url "https://raw.githubusercontent.com/BlueSkyXN/SKY-BOX/main/box.sh" "BlueSkyXN toolbox (legacy)" ;;
            3) run_remote_script_url "https://raw.githubusercontent.com/i-abc/Speedtest/main/speedtest.sh" "Multi-line speedtest (upstream archived)" ;;
            4) run_remote_script_url "https://abc.sd" "NodeLoc benchmark (legacy/offline)" ;;
            0) return ;;
            *) invalid_choice ;;
        esac
    done
}

community_menu() {
    while true; do
        print_header
        print_status_line
        print_panel_title "社区脚本"
        print_menu_item 1 "性能基准" "YABS、Bench、ecs 等"
        print_menu_item 2 "网络与 IP" "质量、路由与流媒体"
        print_menu_item 3 "社区工具箱" "SSH、综合工具箱"
        print_menu_item 4 "旧版与归档" "降权保留的旧入口"
        print_menu_item 0 "返回"
        echo ""
        read_menu_choice "请选择 [0-4]: " || return 0
        choice="${MENU_CHOICE}"
        case "${choice}" in
            1) community_bench_menu ;;
            2) community_network_menu ;;
            3) community_toolbox_menu ;;
            4) community_legacy_menu ;;
            0) return ;;
            *) invalid_choice ;;
        esac
    done
}

proxy_tools_menu() {
    while true; do
        print_header
        print_status_line
        print_panel_title "代理工具"
        print_menu_section "面板"
        print_menu_item 1 "3x-ui" "Xray 多协议面板（官方）"
        print_menu_item 2 "S-UI" "sing-box 多协议面板"
        print_menu_item 3 "X-Panel" "3x-ui 中文增强版"
        print_menu_section "一键脚本"
        print_menu_item 4 "勇哥 x-ui" "x-ui 一键脚本"
        print_menu_item 5 "勇哥 sing-box" "sing-box 一键脚本"
        print_menu_item 6 "fscarmen sing-box" "sing-box 一键脚本"
        print_menu_item 7 "mack-a 八合一" "v2ray-agent 多协议脚本"
        print_menu_item 8 "Hysteria2" "hy2 一键脚本"
        print_menu_section "官方核心"
        print_menu_item 9 "Hysteria2 官方" "仅安装核心，需自行配置"
        print_menu_item 10 "Xray 官方" "仅安装核心，需自行配置"
        print_menu_item 0 "返回"
        echo ""
        read_menu_choice "请选择 [0-10]: " || return 0
        choice="${MENU_CHOICE}"

        case "${choice}" in
            1) run_remote_script_url "https://raw.githubusercontent.com/mhsanaei/3x-ui/master/install.sh" "Official 3x-ui" ;;
            2) run_remote_script_url "https://raw.githubusercontent.com/alireza0/s-ui/master/install.sh" "S-UI" ;;
            3) run_remote_script_url "https://raw.githubusercontent.com/xeefei/X-Panel/master/install.sh" "xeefei X-Panel" ;;
            4) run_remote_script_url "https://raw.githubusercontent.com/yonggekkk/x-ui-yg/main/install.sh" "yonggekkk x-ui" ;;
            5) run_remote_script_url "https://raw.githubusercontent.com/yonggekkk/sing-box-yg/main/sb.sh" "yonggekkk sing-box" ;;
            6) run_remote_script_url "https://raw.githubusercontent.com/fscarmen/sing-box/main/sing-box.sh" "fscarmen sing-box" ;;
            7) run_remote_script_url "https://raw.githubusercontent.com/mack-a/v2ray-agent/master/install.sh" "mack-a v2ray-agent" ;;
            8) run_remote_script_url "https://raw.githubusercontent.com/everett7623/hy2/main/hy2.sh" "Hysteria2 installer" ;;
            9) run_remote_script_url "https://get.hy2.sh/" "Official Hysteria2 server install" ;;
            10) run_remote_script_url "https://github.com/XTLS/Xray-install/raw/main/install-release.sh" "Official Xray-core install" install ;;
            0) return ;;
            *) invalid_choice ;;
        esac
    done
}

other_tools_system_menu() {
    while true; do
        print_header
        print_status_line
        print_panel_title "其他工具 · 系统增强"
        print_menu_item 1 "BBR" "网络加速"
        print_menu_item 2 "Fail2ban" "基础安全防护"
        print_menu_item 3 "Swap" "虚拟内存管理"
        print_menu_item 4 "WARP 一键脚本" "Cloudflare IPv6"
        print_menu_item 5 "现代 CLI 工具包" "btop、rg、fd、fzf、restic"
        print_menu_item 6 "tmux 终端复用" "防断连必备"
        print_menu_item 7 "oh-my-zsh" "Shell 增强"
        print_menu_item 0 "返回"
        echo ""
        read_menu_choice "请选择 [0-7]: " || return 0
        choice="${MENU_CHOICE}"
        case "${choice}" in
            1) run_repo_script "scripts/other_tools/bbr.sh" ;;
            2) run_repo_script "scripts/other_tools/fail2ban.sh" ;;
            3) run_repo_script "scripts/other_tools/swap.sh" ;;
            4) run_remote_script_url "https://gitlab.com/fscarmen/warp/-/raw/main/menu.sh" "Cloudflare WARP" ;;
            5) run_repo_script "scripts/other_tools/modern_cli.sh" ;;
            6) run_remote_command "DEBIAN_FRONTEND=noninteractive apt-get install -y tmux || yum install -y tmux || apk add tmux" "tmux terminal multiplexer" ;;
            7) run_remote_script_url "https://raw.githubusercontent.com/ohmyzsh/ohmyzsh/master/tools/install.sh" "oh-my-zsh" "--unattended" ;;
            0) return ;;
            *) invalid_choice ;;
        esac
    done
}

other_tools_monitor_menu() {
    while true; do
        print_header
        print_status_line
        print_panel_title "其他工具 · 监控"
        print_menu_item 1 "哪吒探针" "服务器监控"
        print_menu_item 2 "Komari 探针" "轻量级监控"
        print_menu_item 3 "Beszel Hub" "轻量监控面板"
        print_menu_item 4 "Beszel Agent" "轻量监控探针"
        print_menu_item 5 "Uptime Kuma" "自托管可用性监控"
        print_menu_item 6 "哪吒清理工具" "第三方清理脚本"
        print_menu_item 0 "返回"
        echo ""
        read_menu_choice "请选择 [0-6]: " || return 0
        choice="${MENU_CHOICE}"
        case "${choice}" in
            1) run_repo_script "scripts/other_tools/nezha.sh" ;;
            2) run_remote_script_url "https://raw.githubusercontent.com/komari-monitor/komari/main/install-komari.sh" "Komari monitor" ;;
            3) run_remote_script_url "https://get.beszel.dev/hub" "Beszel hub" ;;
            4) run_remote_script_url "https://raw.githubusercontent.com/henrygd/beszel/main/supplemental/scripts/install-agent.sh" "Beszel agent" ;;
            5) run_remote_command "${DOCKER_REQUIRED_CHECK} docker run -d --restart=always -p 3001:3001 -v uptime-kuma:/app/data --name uptime-kuma louislam/uptime-kuma:2 && echo 'Uptime Kuma: http://<服务器IP>:3001'" "Uptime Kuma monitor" ;;
            6) run_remote_script_url "https://raw.githubusercontent.com/everett7623/Nezha-cleaner/main/nezha-agent-cleaner.sh" "Nezha cleaner" ;;
            0) return ;;
            *) invalid_choice ;;
        esac
    done
}

other_tools_network_menu() {
    while true; do
        print_header
        print_status_line
        print_panel_title "其他工具 · 组网与穿透"
        print_menu_item 1 "Tailscale" "WireGuard 组网"
        print_menu_item 2 "Cloudflare Tunnel" "零IP暴露隧道"
        print_menu_item 3 "FRP 内网穿透" "官方 frpc/frps"
        print_menu_item 0 "返回"
        echo ""
        read_menu_choice "请选择 [0-3]: " || return 0
        choice="${MENU_CHOICE}"
        case "${choice}" in
            1) run_remote_script_url "https://tailscale.com/install.sh" "Tailscale mesh VPN" ;;
            2) run_remote_command "arch=\$(uname -m); case \"\${arch}\" in x86_64) arch=amd64 ;; aarch64|arm64) arch=arm64 ;; armv7l) arch=arm ;; *) echo \"Unsupported architecture: \${arch}\" >&2; exit 1 ;; esac; tmp=\$(mktemp /tmp/cloudflared.XXXXXX) || exit 1; curl -fsSL \"https://github.com/cloudflare/cloudflared/releases/latest/download/cloudflared-linux-\${arch}\" -o \"\${tmp}\" || { rm -f -- \"\${tmp}\"; exit 1; }; case \"\$(od -An -N4 -tx1 \"\${tmp}\" | tr -d ' \\n')\" in 7f454c46) ;; *) echo \"Downloaded cloudflared is not an ELF binary\" >&2; rm -f -- \"\${tmp}\"; exit 1 ;; esac; install -m 0755 \"\${tmp}\" /usr/local/bin/cloudflared; rm -f -- \"\${tmp}\"; /usr/local/bin/cloudflared --version" "Cloudflare Tunnel (cloudflared)" ;;
            3) run_repo_script "scripts/other_tools/frp.sh" ;;
            0) return ;;
            *) invalid_choice ;;
        esac
    done
}

other_tools_misc_menu() {
    while true; do
        print_header
        print_status_line
        print_panel_title "其他工具 · 证书文件与其它"
        print_menu_item 1 "acme.sh 证书" "免费 SSL 证书"
        print_menu_item 2 "FileBrowser" "Web 文件管理（上游已归档）"
        print_menu_item 3 "DD 系统重装" "一键重装系统（高风险）"
        print_menu_item 0 "返回"
        echo ""
        read_menu_choice "请选择 [0-3]: " || return 0
        choice="${MENU_CHOICE}"
        case "${choice}" in
            1) run_remote_script_url "https://get.acme.sh" "acme.sh SSL certificate tool" ;;
            2) run_remote_script_url "https://raw.githubusercontent.com/filebrowser/get/master/get.sh" "FileBrowser file manager (upstream archived)" ;;
            3) run_remote_script_url "https://raw.githubusercontent.com/leitbogioro/Tools/master/Linux_reinstall/InstallNET.sh" "DD system reinstall" ;;
            0) return ;;
            *) invalid_choice ;;
        esac
    done
}

other_tools_menu() {
    while true; do
        print_header
        print_status_line
        print_panel_title "其他工具"
        print_menu_item 1 "系统增强" "BBR、Fail2ban、Swap、CLI"
        print_menu_item 2 "监控" "哪吒、Beszel、Uptime Kuma"
        print_menu_item 3 "组网与穿透" "Tailscale、Tunnel、FRP"
        print_menu_item 4 "证书文件与其它" "acme、FileBrowser、DD"
        print_menu_item 0 "返回"
        echo ""
        read_menu_choice "请选择 [0-4]: " || return 0
        choice="${MENU_CHOICE}"
        case "${choice}" in
            1) other_tools_system_menu ;;
            2) other_tools_monitor_menu ;;
            3) other_tools_network_menu ;;
            4) other_tools_misc_menu ;;
            0) return ;;
            *) invalid_choice ;;
        esac
    done
}

update_info_menu() {
    print_header
    print_panel_title "更新说明"
    echo -e "${WHITE}启动器会在运行时获取最新的官方模块。${RESET}"
    echo -e "${DIM}如需刷新主界面，可重新运行以下命令：${RESET}"
    echo ""
    echo -e "${CYAN}curl -fsSL ${GITHUB_RAW_URL}/vps.sh -o /tmp/vps.sh && bash /tmp/vps.sh${RESET}"
    pause_for_menu
}

command_setup_menu() {
    while true; do
        print_header
        print_status_line
        print_panel_title "快捷命令管理"
        echo -e "${DIM}持久化命令:${RESET} ${INSTALL_COMMAND}"
        echo ""
        print_menu_item 1 "安装或更新命令" "可在任意目录输入 vps"
        print_menu_item 2 "移除快捷命令" "仅删除启动快捷方式"
        print_menu_item 0 "返回"
        echo ""
        read_menu_choice "请选择 [0-2]: " || return 0
        choice="${MENU_CHOICE}"

        case "${choice}" in
            1) install_vps_command; pause_for_menu ;;
            2) uninstall_vps_command; pause_for_menu ;;
            0) return ;;
            *) invalid_choice ;;
        esac
    done
}

uninstall_menu() {
    while true; do
        print_header
        print_status_line
        print_panel_title "清理与卸载"
        print_menu_item 1 "清理服务残留" "移除遗留文件"
        print_menu_item 2 "回滚系统环境" "撤销运行环境变更"
        print_menu_item 3 "清理配置文件" "移除项目配置"
        print_menu_item 4 "完整卸载" "深度清理流程"
        print_menu_item 0 "返回"
        echo ""
        read_menu_choice "请选择 [0-4]: " || return 0
        choice="${MENU_CHOICE}"

        case "${choice}" in
            1) run_repo_script "scripts/uninstall_scripts/clean_service_residues.sh" ;;
            2) run_repo_script "scripts/uninstall_scripts/rollback_system_environment.sh" ;;
            3) run_repo_script "scripts/uninstall_scripts/clear_configuration_files.sh" ;;
            4) run_repo_script "scripts/uninstall_scripts/full_uninstall.sh" ;;
            0) return ;;
            *) invalid_choice ;;
        esac
    done
}

main_menu() {
    check_environment
    auto_install_vps_command

    while true; do
        print_header
        print_status_line
        print_panel_title "主菜单"
        print_menu_item 1 "系统工具" "信息、优化与更新"
        print_menu_item 2 "网络测试" "质量、路由与流媒体"
        print_menu_item 3 "性能测试" "CPU、磁盘与内存"
        print_menu_item 4 "服务安装" "按类型进入子柜"
        print_menu_item 5 "社区脚本" "按类型进入子柜"
        print_menu_item 6 "代理工具" "面板、一键脚本与核心"
        print_menu_item 7 "其他工具" "按类型进入子柜"
        print_menu_item 8 "快捷命令管理" "安装持久化 vps 命令"
        print_menu_item 9 "更新说明" "启动器更新方式"
        print_menu_item 10 "清理与卸载" "残留清理"
        print_menu_item 0 "退出"
        echo ""
        echo -e "${DIM}官方模块会先安全下载到临时文件，通过检查后再执行。${RESET}"
        echo ""
        read_menu_choice "请选择 [0-10]: " || return 0
        choice="${MENU_CHOICE}"

        case "${choice}" in
            1) system_tools_menu ;;
            2) network_test_menu ;;
            3) performance_test_menu ;;
            4) service_install_menu ;;
            5) community_menu ;;
            6) proxy_tools_menu ;;
            7) other_tools_menu ;;
            8) command_setup_menu ;;
            9) update_info_menu ;;
            10) uninstall_menu ;;
            0)
                echo ""
                echo -e "${GREEN}已退出 VPS 综合管理脚本。${RESET}"
                exit 0
                ;;
            *) invalid_choice ;;
        esac
    done
}

trap 'echo -e "\n${GREEN}用户已中断操作。${RESET}"; exit 0' INT TERM

case "${1:-}" in
    --install)
        install_vps_command
        ;;
    --uninstall-command)
        uninstall_vps_command
        ;;
    --help|-h)
        show_help
        ;;
    "")
        main_menu
        ;;
    *)
        echo -e "${RED}[错误] 未知选项：$1${RESET}" >&2
        show_help
        exit 1
        ;;
esac
