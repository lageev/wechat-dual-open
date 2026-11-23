#!/bin/bash
# WeChat Dual-Open Manager for macOS
# Manages a second WeChat instance
# 图形界面：./gui/build.sh && open gui/WeChatDual.app
# 或：./wechat-dual.sh gui

set -euo pipefail

SRC_APP="/Applications/WeChat.app"
BUNDLE_ID_PREFIX="com.fring.wechat"
ORIGINAL_BUNDLE_ID="com.tencent.xinWeChat"
CONF="$HOME/.wechat-dual.conf"

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
CYAN='\033[0;36m'
BOLD='\033[1m'
DIM='\033[2m'
NC='\033[0m'

have_gum() { command -v gum >/dev/null 2>&1; }

hr() {
    echo -e "  ${DIM}────────────────────────────────────${NC}"
}

banner() {
    clear
    echo ""
    echo -e "  ${BOLD}${CYAN}WeChat Dual-Open${NC}  ${DIM}·  macOS 微信双开管理${NC}"
    hr
}

info()    { echo -e "  ${GREEN}[✓]${NC} $1"; }
warn()    { echo -e "  ${YELLOW}[!]${NC} $1"; }
error()   { echo -e "  ${RED}[✗]${NC} $1"; }
step()    { echo -e "  ${CYAN}[→]${NC} $1"; }

# 确认提示：有 gum 用方向键确认，否则 y/N
ask_confirm() {
    local prompt="$1"
    if have_gum; then
        gum confirm "$prompt"
        return $?
    fi
    local ans
    read -rp "  ${prompt} (y/N): " ans
    [[ "$(echo "$ans" | tr '[:upper:]' '[:lower:]')" == "y" ]]
}

# 文本输入：有 gum 用输入框，否则 read；空输入回退到默认值
ask_input() {
    local prompt="$1"
    local default="$2"
    local value=""
    if have_gum; then
        value=$(gum input --prompt "  ${prompt}: " --placeholder "$default" --value "$default") || true
        echo "${value:-$default}"
        return 0
    fi
    read -rp "  ${prompt}（直接回车使用默认 ${default}）: " value
    echo "${value:-$default}"
}

pause_return() {
    echo ""
    if have_gum; then
        gum confirm --default=true "返回主菜单？" || true
    else
        read -rp "  按 Enter 返回主菜单..."
    fi
}

# 读取最后一条记录的应用名（向后兼容旧格式）
load_name() {
    if [[ -f "$CONF" ]]; then
        local last_line
        last_line=$(tail -1 "$CONF")
        APP_NAME="${last_line%%:*}"
    else
        APP_NAME="wechat2"
    fi
}

# 保存实例记录（追加 name:bundleID）
save_instance() {
    echo "${1}:${2}" >> "$CONF"
}

# 更新实例记录（替换同名记录，不存在则追加）
set_instance() {
    local name="$1"
    local bundle_id="$2"
    if [[ -f "$CONF" ]]; then
        local tmp="${CONF}.tmp"
        awk -F: -v name="$name" '$1 != name { print }' "$CONF" > "$tmp"
        mv "$tmp" "$CONF"
    fi
    save_instance "$name" "$bundle_id"
}

# 删除实例记录
remove_instance() {
    local name="$1"
    if [[ -f "$CONF" ]]; then
        local tmp="${CONF}.tmp"
        grep -v "^${name}:" "$CONF" > "$tmp" 2>/dev/null && mv "$tmp" "$CONF"
    fi
}

# 检查名称是否已存在于配置中
name_exists() {
    local name="$1"
    if [[ -f "$CONF" ]]; then
        grep -q "^${name}:" "$CONF"
    else
        return 1
    fi
}

# 根据名称获取 bundle ID
get_bundle_id() {
    local name="$1"
    if [[ -f "$CONF" ]]; then
        local line
        line=$(grep "^${name}:" "$CONF" | head -1)
        echo "${line#*:}"
    fi
}

# 从配置记录中获取下一个可用编号（进阶多开使用 wc 前缀）
find_next_number() {
    local max_num=1
    if [[ -f "$CONF" ]]; then
        while IFS= read -r line; do
            local name="${line%%:*}"
            if [[ "$name" =~ ^wc([0-9]+)$ ]]; then
                local n="${BASH_REMATCH[1]}"
                [[ $n -ge $max_num ]] && max_num=$((n + 1))
            fi
        done < "$CONF"
    fi
    echo "$max_num"
}

dst_app() {
    echo "/Applications/${APP_NAME}.app"
}

plist() {
    echo "$(dst_app)/Contents/Info.plist"
}

ask_name() {
    local default_name="$1"
    local name
    name=$(ask_input "为双开微信取个名字" "$default_name")
    # 移除 .app 后缀（如果用户误加了）
    name="${name%.app}"
    echo "$name"
}

check_src() {
    if [[ ! -d "$SRC_APP" ]]; then
        error "未找到微信: $SRC_APP"
        echo "         请先安装微信应用。"
        return 1
    fi
    return 0
}

check_dst() {
    [[ -d "$(dst_app)" ]]
}

# 根据编号生成 bundle ID
gen_bundle_id() {
    local num=$1
    if [[ $num -eq 1 ]]; then
        echo "$BUNDLE_ID_PREFIX"
    else
        echo "${BUNDLE_ID_PREFIX}${num}"
    fi
}

is_valid_bundle_id() {
    local bid="$1"
    [[ -n "$bid" && "$bid" =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]]
}

# 检查指定 bundle ID 是否已被其他实例使用，若有则输出占用者名称
bundle_id_owner() {
    local target="$1"
    local exclude="${2:-}"
    if [[ -f "$CONF" ]]; then
        local line n b
        while IFS= read -r line || [[ -n "$line" ]]; do
            [[ -z "$line" ]] && continue
            n="${line%%:*}"
            b="${line#*:}"
            if [[ "$n" != "$exclude" && "$b" == "$target" ]]; then
                echo "$n"
                return 0
            fi
        done < "$CONF"
    fi
    return 1
}

# 交互式输入并校验 Bundle ID，结果写入 CHOSEN_BUNDLE_ID
prompt_bundle_id() {
    local default_bid="$1"
    local exclude_name="${2:-}"
    local candidate owner
    while true; do
        candidate=$(ask_input "指定 Bundle ID" "$default_bid")
        candidate=$(echo "$candidate" | xargs)
        if ! is_valid_bundle_id "$candidate"; then
            error "Bundle ID 格式无效（仅支持字母、数字、点、横线和下划线，且以字母或数字开头）"
            continue
        fi
        if [[ "$candidate" == "$ORIGINAL_BUNDLE_ID" ]]; then
            error "不能使用原版微信的 Bundle ID (${ORIGINAL_BUNDLE_ID})，否则无法同时打开"
            continue
        fi
        if owner=$(bundle_id_owner "$candidate" "$exclude_name"); then
            error "Bundle ID '${candidate}' 已被 ${owner}.app 使用，请换一个"
            continue
        fi
        CHOSEN_BUNDLE_ID="$candidate"
        return 0
    done
}

check_bundle_id() {
    local p
    p="$(plist)"
    if [[ ! -f "$p" ]]; then
        return 1
    fi
    local current expected
    current=$(plutil -extract CFBundleIdentifier raw "$p" 2>/dev/null || echo "")
    expected=$(get_bundle_id "$APP_NAME")
    [[ "$current" == "$expected" ]]
}

choose_bundle_id() {
    local old_bid="$1"
    local new_bid="$2"
    local old_desc="$3"
    local new_desc="$4"
    local ans

    warn "检测到 Bundle ID 不一致，请选择要使用的 ID："

    if [[ -z "$new_bid" ]]; then
        warn "当前应用 Bundle ID 为空，无法选择新 ID。"
        CHOSEN_BUNDLE_ID="$old_bid"
        return 0
    fi

    if have_gum; then
        local selected=""
        selected=$(gum choose --header "请选择 Bundle ID" \
            "1) ${old_desc}: ${old_bid:-未知}" \
            "2) ${new_desc}: ${new_bid:-未知}") || true
        if [[ "$selected" == 2* ]]; then
            CHOSEN_BUNDLE_ID="$new_bid"
        else
            CHOSEN_BUNDLE_ID="$old_bid"
        fi
        return 0
    fi

    echo "         1) ${old_desc}: ${old_bid:-未知}"
    echo "         2) ${new_desc}: ${new_bid:-未知}"
    read -rp "  请选择 [1/2]（默认 1）: " ans
    if [[ "$ans" == "2" ]]; then
        CHOSEN_BUNDLE_ID="$new_bid"
    else
        CHOSEN_BUNDLE_ID="$old_bid"
    fi
}

do_install() {
    echo ""
    if ! check_src; then
        return 1
    fi

    APP_NAME="wechat2"

    if name_exists "$APP_NAME"; then
        warn "${APP_NAME} 已存在于安装记录中，无需重复安装。"
        return 0
    fi

    if check_dst; then
        warn "${APP_NAME}.app 已存在但未被本脚本管理（可能是此前自行双开的）。"
        echo "         请使用菜单的【修复双开】接管现有应用，避免覆盖丢失数据。"
        return 0
    fi

    local CHOSEN_BUNDLE_ID=""
    prompt_bundle_id "$BUNDLE_ID_PREFIX" "$APP_NAME"
    local bundle_id="$CHOSEN_BUNDLE_ID"

    echo ""
    step "[1/3] 复制 WeChat.app → ${APP_NAME}.app ..."
    sudo cp -R "$SRC_APP" "$(dst_app)"
    info "复制完成"

    step "[2/3] 修改 Bundle Identifier → $bundle_id ..."
    sudo /usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier $bundle_id" "$(plist)"
    info "标识符修改完成"

    step "[3/3] 重新签名应用..."
    sudo chmod -R a+rX "$(dst_app)"
    sudo codesign --force --deep --sign - "$(dst_app)"
    info "签名完成"

    save_instance "$APP_NAME" "$bundle_id"
    echo ""
    info "安装完成！你可以从 Launchpad 或 $(dst_app) 启动第二个微信。"
}

do_multi_install() {
    echo ""
    info "安装多个双开实例（仅供学习调试）"
    echo ""

    if have_gum; then
        gum style --border rounded --border-foreground 220 --padding "0 1" --margin "0 2" \
            "免责声明" \
            "" \
            "多开功能仅供学习调试使用。" \
            "双开（2个实例）的稳定性已经过验证，" \
            "更多数量可能存在无法预知的风险，" \
            "包括客户端数据异常、账号风险等，" \
            "请自行验证并承担后果。" \
            "" \
            "继续即表示您已了解并接受上述风险。"
        echo ""
        ask_confirm "是否继续？" || return 0
    else
        echo -e "  ${YELLOW}╔═══════════════════════════════════════════════╗${NC}"
        echo -e "  ${YELLOW}║  免责声明                                     ║${NC}"
        echo -e "  ${YELLOW}║                                               ║${NC}"
        echo -e "  ${YELLOW}║  多开功能仅供学习调试使用。                    ║${NC}"
        echo -e "  ${YELLOW}║  双开（2个实例）的稳定性已经过验证，           ║${NC}"
        echo -e "  ${YELLOW}║  更多数量可能存在无法预知的风险，              ║${NC}"
        echo -e "  ${YELLOW}║  包括客户端数据异常、账号风险等，              ║${NC}"
        echo -e "  ${YELLOW}║  请自行验证并承担后果。                        ║${NC}"
        echo -e "  ${YELLOW}║                                               ║${NC}"
        echo -e "  ${YELLOW}║  继续即表示您已了解并接受上述风险。            ║${NC}"
        echo -e "  ${YELLOW}╚═══════════════════════════════════════════════╝${NC}"
        echo ""
        ask_confirm "是否继续？" || return 0
    fi

    echo ""
    if ! check_src; then
        return 1
    fi

    local next_num bundle_id
    next_num=$(find_next_number)
    bundle_id=$(gen_bundle_id "$next_num")

    local default_name="wc${next_num}"
    info "检测到下一个可用编号: $next_num"
    info "将使用应用名: ${default_name}，Bundle ID: $bundle_id"
    echo ""

    local name
    name=$(ask_name "$default_name")
    APP_NAME="$name"

    # 用户自定义名称时，需要分配一个 bundle ID
    if [[ ! "$name" =~ ^wc([0-9]+)$ ]]; then
        bundle_id="${BUNDLE_ID_PREFIX}.${name}"
    elif [[ "$name" != "$default_name" ]]; then
        local user_num="${BASH_REMATCH[1]}"
        bundle_id=$(gen_bundle_id "$user_num")
    fi

    local CHOSEN_BUNDLE_ID=""
    prompt_bundle_id "$bundle_id" "$APP_NAME"
    bundle_id="$CHOSEN_BUNDLE_ID"

    if name_exists "$name"; then
        warn "名称 '$name' 已存在于安装记录中。"
        ask_confirm "是否覆盖？" || return 0
        step "删除旧的 ${APP_NAME}.app..."
        sudo rm -rf "$(dst_app)"
        remove_instance "$name"
    fi

    echo ""
    step "[1/3] 复制 WeChat.app → ${APP_NAME}.app ..."
    sudo cp -R "$SRC_APP" "$(dst_app)"
    info "复制完成"

    step "[2/3] 修改 Bundle Identifier → $bundle_id ..."
    sudo /usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier $bundle_id" "$(plist)"
    info "标识符修改完成"

    step "[3/3] 重新签名应用..."
    sudo chmod -R a+rX "$(dst_app)"
    sudo codesign --force --deep --sign - "$(dst_app)"
    info "签名完成"

    save_instance "$APP_NAME" "$bundle_id"
    echo ""
    info "安装完成！你可以从 Launchpad 或 $(dst_app) 启动双开微信。"
}

do_resign() {
    echo ""

    # 默认锁定 Bundle ID 为 com.fring.wechat 的标准双开实例（且应用存在）
    local found_standard=0
    if [[ -f "$CONF" ]]; then
        local line n b
        while IFS= read -r line || [[ -n "$line" ]]; do
            [[ -z "$line" ]] && continue
            n="${line%%:*}"
            b="${line#*:}"
            if [[ "$b" == "$BUNDLE_ID_PREFIX" && -d "/Applications/${n}.app" ]]; then
                APP_NAME="$n"
                found_standard=1
                break
            fi
        done < "$CONF"
    fi

    if [[ $found_standard -eq 0 && -d "/Applications/wechat2.app" ]]; then
        APP_NAME="wechat2"
    fi

    if ! check_dst; then
        error "${APP_NAME}.app 不存在，请先执行安装。"
        return 1
    fi

    local expected_bid="" current_bid="" bundle_name="" executable_name="" should_register=0 should_update_config=0
    expected_bid=$(get_bundle_id "$APP_NAME")
    current_bid=$(plutil -extract CFBundleIdentifier raw "$(plist)" 2>/dev/null || echo "")
    bundle_name=$(plutil -extract CFBundleName raw "$(plist)" 2>/dev/null || echo "")
    executable_name=$(plutil -extract CFBundleExecutable raw "$(plist)" 2>/dev/null || echo "")

    if [[ -z "$expected_bid" ]]; then
        if [[ "$APP_NAME" != "wechat2" ]]; then
            warn "配置中未找到 ${APP_NAME} 的记录，仅重新签名"
            expected_bid="$current_bid"
        elif [[ "$current_bid" != "com.tencent.xinWeChat" &&
                "$current_bid" != "$BUNDLE_ID_PREFIX" &&
                "$bundle_name" != "WeChat" &&
                "$bundle_name" != "微信" &&
                "$executable_name" != "WeChat" ]]; then
            warn "${APP_NAME}.app 不是可接管的微信双开实例（当前 Bundle ID: ${current_bid:-未知}）"
            echo "         为避免误修改其他应用，请先确认该应用来自 WeChat.app 副本。"
            return 1
        else
            warn "检测到未管理的 ${APP_NAME}.app（当前 Bundle ID: ${current_bid:-未知}）"
            should_register=1
            local CHOSEN_BUNDLE_ID=""
            choose_bundle_id "$BUNDLE_ID_PREFIX" "$current_bid" "使用标准双开 ID" "保留当前应用 ID"
            expected_bid="$CHOSEN_BUNDLE_ID"
        fi
    fi

    if [[ $should_register -eq 1 ]]; then
        step "接管 ${APP_NAME}.app → $expected_bid ..."
    elif [[ "${current_bid:-}" != "$expected_bid" ]]; then
        local CHOSEN_BUNDLE_ID=""
        choose_bundle_id "$expected_bid" "$current_bid" "使用配置中的旧 ID" "使用当前应用的新 ID"
        if [[ "$CHOSEN_BUNDLE_ID" == "$current_bid" ]]; then
            expected_bid="$current_bid"
            should_update_config=1
        else
            expected_bid="$CHOSEN_BUNDLE_ID"
        fi
    fi

    if [[ "${current_bid:-}" == "$expected_bid" ]]; then
        info "Bundle ID 正常: ${current_bid:-未知}"
    else
        warn "Bundle ID 不匹配: 当前 ${current_bid:-未知}，应为 $expected_bid"
        step "恢复 Bundle Identifier → $expected_bid ..."
        sudo /usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier $expected_bid" "$(plist)"
        info "标识符已恢复"
    fi

    step "重新签名应用..."
    sudo chmod -R a+rX "$(dst_app)"
    sudo codesign --force --deep --sign - "$(dst_app)"
    info "签名完成"

    if [[ $should_register -eq 1 ]]; then
        save_instance "$APP_NAME" "$expected_bid"
        info "已写入配置记录"
    elif [[ $should_update_config -eq 1 ]]; then
        set_instance "$APP_NAME" "$expected_bid"
        info "已更新配置记录"
    fi

    echo ""
    info "修复完成！${APP_NAME}.app 可以正常使用了。"
}

# 自动收编磁盘上 Bundle ID 合规、但配置中尚未记录的双开实例（兼容旧版本残留）
register_orphans() {
    shopt -s nullglob
    local app p bid base name
    for app in /Applications/*.app; do
        [[ "$app" == "$SRC_APP" ]] && continue
        p="$app/Contents/Info.plist"
        [[ -f "$p" ]] || continue
        bid=$(plutil -extract CFBundleIdentifier raw "$p" 2>/dev/null || echo "")
        [[ "$bid" == "$BUNDLE_ID_PREFIX"* ]] || continue
        if [[ -f "$CONF" ]] && grep -q ":${bid}$" "$CONF"; then
            continue
        fi
        base="${app##*/}"
        name="${base%.app}"
        save_instance "$name" "$bid"
    done
    shopt -u nullglob
}

# 显示单个已存在双开实例的状态（始终展示当前 Bundle ID）
print_instance_status() {
    local name="$1"
    local app="/Applications/${name}.app"
    local p="$app/Contents/Info.plist"

    local ver cur_id expected_id sig_ok=1 bid_state="ok"
    ver=$(plutil -extract CFBundleShortVersionString raw "$p" 2>/dev/null || echo "未知")
    cur_id=$(plutil -extract CFBundleIdentifier raw "$p" 2>/dev/null || echo "未知")
    expected_id=$(get_bundle_id "$name")

    [[ -n "$expected_id" && "$cur_id" != "$expected_id" ]] && bid_state="mismatch"
    codesign -v "$app" 2>/dev/null || sig_ok=0

    local issues="" sep=""
    [[ "$bid_state" == "mismatch" ]] && { issues+="${sep}Bundle ID 待修复"; sep=" · "; }
    [[ $sig_ok -eq 0 ]]              && { issues+="${sep}签名失效";         sep=" · "; }

    local head
    head=$(printf '%-22s v%-10s' "${name}.app" "$ver")

    if [[ -z "$issues" ]]; then
        info "${head} ${DIM}${cur_id}${NC}"
    else
        warn "${head} ${issues}"
        if [[ "$bid_state" == "mismatch" ]]; then
            echo -e "         ${YELLOW}└─${NC} 当前 Bundle ID: ${cur_id}  (应为 ${expected_id})"
        else
            echo -e "         ${DIM}└─ 当前 Bundle ID: ${cur_id}${NC}"
        fi
    fi
}

do_status() {
    echo ""

    if check_src; then
        local src_ver src_bid
        src_ver=$(plutil -extract CFBundleShortVersionString raw "/Applications/WeChat.app/Contents/Info.plist" 2>/dev/null || echo "未知")
        src_bid=$(plutil -extract CFBundleIdentifier raw "/Applications/WeChat.app/Contents/Info.plist" 2>/dev/null || echo "未知")
        info "$(printf '%-22s v%-10s' 'WeChat.app' "$src_ver") 原版   ${DIM}${src_bid}${NC}"
    else
        error "WeChat.app 未安装"
    fi

    local present_count=0 missing_list=""
    if [[ -f "$CONF" ]]; then
        local line name
        while IFS= read -r line || [[ -n "$line" ]]; do
            [[ -z "$line" ]] && continue
            name="${line%%:*}"
            if [[ -d "/Applications/${name}.app" ]]; then
                present_count=$((present_count + 1))
                print_instance_status "$name"
            else
                missing_list+="${name}"$'\n'
            fi
        done < "$CONF"
    fi

    if ! name_exists "wechat2" && [[ -d "/Applications/wechat2.app" ]]; then
        present_count=$((present_count + 1))
        local w_ver w_bid
        w_ver=$(plutil -extract CFBundleShortVersionString raw "/Applications/wechat2.app/Contents/Info.plist" 2>/dev/null || echo "未知")
        w_bid=$(plutil -extract CFBundleIdentifier raw "/Applications/wechat2.app/Contents/Info.plist" 2>/dev/null || echo "未知")
        warn "$(printf '%-22s v%-10s' 'wechat2.app' "$w_ver") 未纳入管理   ${DIM}${w_bid}${NC}"
    fi

    if [[ -n "$missing_list" ]]; then
        local m
        while IFS= read -r m; do
            [[ -z "$m" ]] && continue
            error "$(printf '%-22s' "${m}.app") 已删除  (配置残留，建议清理)"
        done <<< "${missing_list%$'\n'}"
    fi

    if [[ $present_count -eq 0 && -z "$missing_list" ]]; then
        warn "未发现双开微信实例"
    fi
}

# 指定/修改已存在双开应用的 Bundle ID
do_set_bundle_id() {
    echo ""

    local installed_apps=()
    if [[ -f "$CONF" ]]; then
        local line name
        while IFS= read -r line || [[ -n "$line" ]]; do
            [[ -z "$line" ]] && continue
            name="${line%%:*}"
            if [[ -d "/Applications/${name}.app" ]]; then
                installed_apps+=("$name")
            fi
        done < "$CONF"
    fi
    if ! name_exists "wechat2" && [[ -d "/Applications/wechat2.app" ]]; then
        installed_apps+=("wechat2")
    fi

    if [[ ${#installed_apps[@]} -eq 0 ]]; then
        error "未发现已安装的双开微信实例，请先执行安装。"
        return 1
    fi

    local target_name=""
    if [[ ${#installed_apps[@]} -eq 1 ]]; then
        target_name="${installed_apps[0]}"
    else
        if have_gum; then
            local options=() n cur
            for n in "${installed_apps[@]}"; do
                cur=$(plutil -extract CFBundleIdentifier raw "/Applications/${n}.app/Contents/Info.plist" 2>/dev/null || echo "未知")
                options+=("${n}  (${cur})")
            done
            local selected=""
            selected=$(gum choose --header "选择要修改 Bundle ID 的应用" "${options[@]}") || true
            if [[ -z "$selected" ]]; then
                warn "已取消"
                return 0
            fi
            target_name="${selected%%  (*}"
        else
            echo -e "  ${BOLD}选择要修改 Bundle ID 的应用${NC}"
            echo ""
            local i=1 n cur
            for n in "${installed_apps[@]}"; do
                cur=$(plutil -extract CFBundleIdentifier raw "/Applications/${n}.app/Contents/Info.plist" 2>/dev/null || echo "未知")
                echo -e "  ${CYAN}${BOLD}${i})${NC} ${n}.app   ${DIM}${cur}${NC}"
                i=$((i + 1))
            done
            echo ""
            local idx
            read -rp "  请输入序号 [1-${#installed_apps[@]}]（回车取消）: " idx
            if [[ -z "$idx" ]]; then
                warn "已取消"
                return 0
            fi
            if [[ ! "$idx" =~ ^[0-9]+$ ]] || [[ "$idx" -lt 1 || "$idx" -gt ${#installed_apps[@]} ]]; then
                error "无效序号"
                return 1
            fi
            target_name="${installed_apps[$((idx - 1))]}"
        fi
    fi

    APP_NAME="$target_name"
    local current_bid expected_bid default_bid
    current_bid=$(plutil -extract CFBundleIdentifier raw "$(plist)" 2>/dev/null || echo "")
    expected_bid=$(get_bundle_id "$APP_NAME")
    default_bid="${current_bid:-${expected_bid:-$BUNDLE_ID_PREFIX}}"

    info "目标应用: ${APP_NAME}.app"
    info "当前 Bundle ID: ${current_bid:-未知}"
    echo ""

    local CHOSEN_BUNDLE_ID=""
    prompt_bundle_id "$default_bid" "$APP_NAME"
    local new_bid="$CHOSEN_BUNDLE_ID"

    if [[ "$new_bid" == "$current_bid" && "$new_bid" == "$expected_bid" ]]; then
        info "Bundle ID 未发生变化 (${new_bid})。"
        return 0
    fi

    echo ""
    if [[ "$new_bid" != "$current_bid" ]]; then
        step "[1/2] 修改 Bundle Identifier → $new_bid ..."
        sudo /usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier $new_bid" "$(plist)"
        info "标识符修改完成"

        step "[2/2] 重新签名应用..."
        sudo chmod -R a+rX "$(dst_app)"
        sudo codesign --force --deep --sign - "$(dst_app)"
        info "签名完成"
    fi

    set_instance "$APP_NAME" "$new_bid"
    info "已更新配置记录"
    echo ""
    info "修改完成！${APP_NAME}.app 当前 Bundle ID 为 ${new_bid}。"
}

do_uninstall() {
    echo ""

    if ! check_dst; then
        warn "${APP_NAME}.app 不存在，无需卸载。"
        return 0
    fi

    ask_confirm "确认卸载 ${APP_NAME}.app？" || return 0

    sudo rm -rf "$(dst_app)"
    remove_instance "$APP_NAME"
    info "${APP_NAME}.app 已卸载，配置记录已清除。"
}

# 清理 CONF 中应用已不存在的残留记录（即状态里 [✗] 那一类）
do_cleanup() {
    echo ""

    if [[ ! -f "$CONF" ]]; then
        info "配置文件不存在，无需清理。"
        return 0
    fi

    local removed="" tmp="${CONF}.tmp"
    : > "$tmp"
    local line name
    while IFS= read -r line || [[ -n "$line" ]]; do
        [[ -z "$line" ]] && continue
        name="${line%%:*}"
        if [[ -d "/Applications/${name}.app" ]]; then
            echo "$line" >> "$tmp"
        else
            removed+="${name}"$'\n'
        fi
    done < "$CONF"

    if [[ -z "$removed" ]]; then
        rm -f "$tmp"
        info "未发现配置残留，无需清理。"
        return 0
    fi

    warn "以下配置记录将被清除（应用已不存在）："
    local r
    while IFS= read -r r; do
        [[ -z "$r" ]] && continue
        echo -e "      ${YELLOW}-${NC} ${r}.app"
    done <<< "${removed%$'\n'}"
    echo ""
    if ! ask_confirm "确认清理？"; then
        rm -f "$tmp"
        warn "已取消"
        return 0
    fi

    mv "$tmp" "$CONF"
    info "清理完成。"
}

show_menu() {
    echo -e "  ${BOLD}请选择操作${NC}"
    echo ""
    echo -e "  ${CYAN}${BOLD}1)${NC} 安装双开   ${DIM}首次配置双开微信${NC}"
    echo -e "  ${CYAN}${BOLD}2)${NC} 修复双开   ${DIM}更新后重设标识符并签名${NC}"
    echo -e "  ${CYAN}${BOLD}3)${NC} 刷新状态   ${DIM}重新扫描并显示当前状态${NC}"
    echo -e "  ${CYAN}${BOLD}4)${NC} 卸载双开   ${DIM}删除双开微信${NC}"
    echo -e "  ${CYAN}${BOLD}5)${NC} 清理残留   ${DIM}清除已删除应用的配置记录${NC}"
    echo -e "  ${CYAN}${BOLD}6)${NC} 进阶更多   ${DIM}安装更多实例（学习调试）${NC}"
    echo -e "  ${CYAN}${BOLD}7)${NC} 修改标识   ${DIM}为已有双开应用指定 Bundle ID${NC}"
    echo -e "  ${CYAN}${BOLD}0)${NC} 退出"
    echo ""
    echo -e "  ${DIM}个人主页: https://me.yayalu.top  ·  微信: hellogeekv${NC}"
    echo ""
}

# 有 gum 时用方向键选择，返回选项数字；取消则返回空
menu_choose() {
    local selected=""
    selected=$(gum choose --header "请选择操作" \
        "1) 安装双开" \
        "2) 修复双开" \
        "3) 刷新状态" \
        "4) 卸载双开" \
        "5) 清理残留" \
        "6) 进阶更多" \
        "7) 修改标识" \
        "0) 退出") || true
    if [[ -z "$selected" ]]; then
        echo ""
        return 0
    fi
    echo "${selected%%)*}"
}

script_dir() {
    local source="${BASH_SOURCE[0]}"
    while [[ -L "$source" ]]; do
        local dir
        dir=$(cd -P "$(dirname "$source")" && pwd)
        source=$(readlink "$source")
        [[ "$source" != /* ]] && source="$dir/$source"
    done
    cd -P "$(dirname "$source")" && pwd
}

main() {
    if [[ "${1:-}" == "gui" || "${1:-}" == "--gui" ]]; then
        local app
        app="$(script_dir)/gui/WeChatDual.app"
        if [[ ! -d "$app" ]]; then
            error "图形界面尚未构建。请先运行: $(script_dir)/gui/build.sh"
            exit 1
        fi
        open "$app"
        exit 0
    fi

    register_orphans
    load_name
    while true; do
        banner
        do_status
        echo ""
        hr
        echo ""
        local choice
        if have_gum; then
            echo -e "  ${DIM}个人主页: https://me.yayalu.top  ·  微信: hellogeekv${NC}"
            echo ""
            choice=$(menu_choose)
        else
            show_menu
            read -rp "  输入选项 [0-7]: " choice
        fi
        case "${choice}" in
            1) do_install ;;
            2) do_resign ;;
            3) continue ;;
            4) do_uninstall ;;
            5) do_cleanup ;;
            6) do_multi_install ;;
            7) do_set_bundle_id ;;
            0) echo ""; info "再见！"; exit 0 ;;
            "") continue ;;
            *) warn "无效选项" ;;
        esac
        pause_return
    done
}

main
