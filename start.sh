#!/usr/bin/env bash
# ssh-setup — numbered-menu wizard for SSH keys, Host aliases, and server hardening.
# Compatible with bash 3.2+ (macOS default) and typical Linux servers.
# No extra TUI libraries required.

set -eu

SCRIPT_NAME="ssh-setup"
SSH_DIR="${HOME}/.ssh"
SSH_CONFIG="${SSH_DIR}/config"
HARDENING_DROPIN="/etc/ssh/sshd_config.d/00-ssh-setup.conf"
HARDENING_DROPIN_LEGACY="/etc/ssh/sshd_config.d/99-hardening.conf"
SSHD_CONFIG="/etc/ssh/sshd_config"

CHALLENGE1_PASSED=0
CHALLENGE_CODE=""
TARGET_USER=""
TARGET_ALIAS=""
HARDENING_APPLIED=0

# ---------------------------------------------------------------------------
# UI helpers
# ---------------------------------------------------------------------------

UI_WIDTH=64
UI_READY_CLEAR=1
UI_LAST_ERROR=""
UI_COLOR=0

say() {
  printf '%s\n' "$*"
}

use_color() {
  [ "$UI_COLOR" = "1" ]
}

use_unicode() {
  case "${LC_ALL-}${LC_CTYPE-}${LANG-}" in
    *UTF-8*|*utf8*|*UTF8*|*utf-8*) return 0 ;;
  esac
  return 1
}

ui_can_clear() {
  [ -t 1 ] || return 1
  [ -n "${TERM-}" ] || return 1
  [ "$TERM" != "dumb" ] || return 1
  return 0
}

ui_init() {
  UI_WIDTH="${COLUMNS:-64}"
  case "$UI_WIDTH" in
    ''|*[!0-9]*) UI_WIDTH=64 ;;
  esac
  if [ "$UI_WIDTH" -gt 72 ]; then
    UI_WIDTH=72
  fi
  if [ "$UI_WIDTH" -lt 52 ]; then
    UI_WIDTH=52
  fi
  UI_COLOR=0
  if [ -t 1 ] && [ -z "${NO_COLOR-}" ] && [ "${TERM-}" != "dumb" ]; then
    UI_COLOR=1
  fi
}

paint() {
  _paint_code="$1"
  shift
  if use_color; then
    printf '\033[%sm%s\033[0m' "$_paint_code" "$*"
  else
    printf '%s' "$*"
  fi
}

icon_ok() {
  if use_unicode; then
    printf '✓'
  else
    printf '+'
  fi
}

icon_bad() {
  if use_unicode; then
    printf '✗'
  else
    printf 'x'
  fi
}

icon_warn() {
  if use_unicode; then
    printf '!'
  else
    printf '!'
  fi
}

ok() {
  if use_color; then
    printf '  %s %s\n' "$(paint '1;32' "$(icon_ok)")" "$*"
  else
    printf '  %s %s\n' "$(icon_ok)" "$*"
  fi
}

bad() {
  if use_color; then
    printf '  %s %s\n' "$(paint '1;31' "$(icon_bad)")" "$*"
  else
    printf '  %s %s\n' "$(icon_bad)" "$*"
  fi
}

warn() {
  if use_color; then
    printf '  %s %s\n' "$(paint '1;33' "$(icon_warn)")" "$*"
  else
    printf '  %s %s\n' "$(icon_warn)" "$*"
  fi
}

info() {
  if use_unicode; then
    _info_mark='·'
  else
    _info_mark='-'
  fi
  if use_color; then
    printf '  %s %s\n' "$(paint '36' "$_info_mark")" "$*"
  else
    printf '  %s %s\n' "$_info_mark" "$*"
  fi
}

blank() {
  printf '\n'
}

repeat_char() {
  _rc_char="$1"
  _rc_count="$2"
  _rc_i=0
  while [ "$_rc_i" -lt "$_rc_count" ]; do
    printf '%s' "$_rc_char"
    _rc_i=$((_rc_i + 1))
  done
}

ui_clear() {
  if ui_can_clear; then
    printf '\033[2J\033[H'
  fi
}

unknown() {
  UI_LAST_ERROR="${1:-Unknown option.}"
  UI_READY_CLEAR=1
}

pause() {
  blank
  if use_color; then
    printf '  %s' "$(paint '2' 'Press Enter to continue')"
  else
    printf '  Press Enter to continue'
  fi
  # shellcheck disable=SC2034
  IFS= read -r _pause_unused || true
  UI_READY_CLEAR=1
}

ask() {
  _ask_prompt="$1"
  _ask_default="${2-}"
  blank
  if use_color; then
    printf '  %s' "$(paint '1' "$_ask_prompt")"
    if [ -n "$_ask_default" ]; then
      printf ' %s' "$(paint '2' "[$_ask_default]")"
    fi
    if use_unicode; then
      printf ' %s ' "$(paint '1;36' '›')"
    else
      printf ' %s ' "$(paint '1;36' '>')"
    fi
  else
    if [ -n "$_ask_default" ]; then
      printf '  %s [%s]: ' "$_ask_prompt" "$_ask_default"
    else
      printf '  %s: ' "$_ask_prompt"
    fi
  fi
  IFS= read -r _ask_value || true
  if [ -z "$_ask_value" ] && [ -n "$_ask_default" ]; then
    _ask_value="$_ask_default"
  fi
  REPLY="$_ask_value"
}

ask_secret() {
  _ask_prompt="$1"
  blank
  if use_color; then
    printf '  %s' "$(paint '1' "$_ask_prompt")"
    if use_unicode; then
      printf ' %s ' "$(paint '1;36' '›')"
    else
      printf ' %s ' "$(paint '1;36' '>')"
    fi
  else
    printf '  %s: ' "$_ask_prompt"
  fi
  IFS= read -r -s REPLY || true
  printf '\n'
}

ask_yn() {
  _yn_prompt="$1"
  _yn_default="${2:-y}"
  while :; do
    blank
    if use_color; then
      printf '  %s' "$(paint '1' "$_yn_prompt")"
      if [ "$_yn_default" = "y" ]; then
        printf ' %s' "$(paint '2' '[Y/n]')"
      else
        printf ' %s' "$(paint '2' '[y/N]')"
      fi
      if use_unicode; then
        printf ' %s ' "$(paint '1;36' '›')"
      else
        printf ' %s ' "$(paint '1;36' '>')"
      fi
    else
      if [ "$_yn_default" = "y" ]; then
        printf '  %s [Y/n]: ' "$_yn_prompt"
      else
        printf '  %s [y/N]: ' "$_yn_prompt"
      fi
    fi
    IFS= read -r _yn_value || true
    if [ -z "$_yn_value" ]; then
      _yn_value="$_yn_default"
    fi
    case "$_yn_value" in
      y|Y|yes|YES) return 0 ;;
      n|N|no|NO) return 1 ;;
      0|b|B|back|Back|BACK) return 1 ;;
    esac
    warn "Please answer y or n. 0 means Back."
  done
}

hint() {
  if use_color; then
    printf '  %s\n' "$(paint '2' "$*")"
  else
    printf '  %s\n' "$*"
  fi
}

is_back() {
  case "${1-}" in
    0|b|B|back|Back|BACK) return 0 ;;
  esac
  return 1
}

cancelled() {
  info "Cancelled."
}

step() {
  blank
  if use_unicode; then
    _step_rule='─'
  else
    _step_rule='-'
  fi
  if use_color; then
    printf '  %s\n' "$(paint '1;36' "$*")"
    printf '  %s\n' "$(paint '2;36' "$(repeat_char "$_step_rule" "$UI_WIDTH")")"
  else
    printf '  %s\n' "$*"
    printf '  %s\n' "$(repeat_char "$_step_rule" "$UI_WIDTH")"
  fi
}

section() {
  blank
  if use_color; then
    printf '  %s\n' "$(paint '1' "$*")"
  else
    printf '  %s\n' "$*"
  fi
}

kv() {
  _kv_key="$1"
  _kv_val="$2"
  if use_color; then
    printf '  %s  %s\n' "$(paint '2' "$(printf '%-16s' "$_kv_key")")" "$_kv_val"
  else
    printf '  %-16s  %s\n' "$_kv_key" "$_kv_val"
  fi
}

menu_item() {
  _mi_num="$1"
  _mi_label="$2"
  _mi_default="${3-}"
  if [ -n "$_mi_default" ]; then
    if use_color; then
      printf '  %s  %s\n' "$(paint '1;36' "$(printf '%2s' "$_mi_num")")" "$(paint '1' "$_mi_label")"
    else
      printf '  %2s. %s  (default)\n' "$_mi_num" "$_mi_label"
    fi
  else
    if use_color; then
      printf '  %s  %s\n' "$(paint '36' "$(printf '%2s' "$_mi_num")")" "$_mi_label"
    else
      printf '  %2s. %s\n' "$_mi_num" "$_mi_label"
    fi
  fi
}

menu_back() {
  _mb_label="${1:-Back}"
  if use_color; then
    printf '  %s  %s\n' "$(paint '2' "$(printf '%2s' '0')")" "$(paint '2' "$_mb_label")"
  else
    printf '  %2s. %s\n' "0" "$_mb_label"
  fi
}

menu_help() {
  blank
  hint "Enter a number. Enter keeps the default."
}

banner() {
  if use_unicode; then
    _bn_tl='╭' _bn_tr='╮' _bn_bl='╰' _bn_br='╯' _bn_h='─' _bn_v='│'
  else
    _bn_tl='+' _bn_tr='+' _bn_bl='+' _bn_br='+' _bn_h='-' _bn_v='|'
  fi
  _bn_inner=$((UI_WIDTH - 2))
  _bn_title="  ${SCRIPT_NAME}"
  _bn_tag="  Keys, aliases, and safe server access"
  printf '%s' "$_bn_tl"
  repeat_char "$_bn_h" "$_bn_inner"
  printf '%s\n' "$_bn_tr"
  if use_color; then
    printf '%s' "$_bn_v"
    printf ' %s' "$(paint '1;36' "$_bn_title")"
    _bn_pad=$((_bn_inner - ${#_bn_title} - 1))
    [ "$_bn_pad" -gt 0 ] && repeat_char ' ' "$_bn_pad"
    printf '%s\n' "$_bn_v"
    printf '%s' "$_bn_v"
    printf ' %s' "$(paint '2' "$_bn_tag")"
    _bn_pad=$((_bn_inner - ${#_bn_tag} - 1))
    [ "$_bn_pad" -gt 0 ] && repeat_char ' ' "$_bn_pad"
    printf '%s\n' "$_bn_v"
  else
    printf '%s' "$_bn_v"
    printf ' %s' "$_bn_title"
    _bn_pad=$((_bn_inner - ${#_bn_title} - 1))
    [ "$_bn_pad" -gt 0 ] && repeat_char ' ' "$_bn_pad"
    printf '%s\n' "$_bn_v"
    printf '%s' "$_bn_v"
    printf ' %s' "$_bn_tag"
    _bn_pad=$((_bn_inner - ${#_bn_tag} - 1))
    [ "$_bn_pad" -gt 0 ] && repeat_char ' ' "$_bn_pad"
    printf '%s\n' "$_bn_v"
  fi
  printf '%s' "$_bn_bl"
  repeat_char "$_bn_h" "$_bn_inner"
  printf '%s\n' "$_bn_br"
}

page() {
  _page_title="${1-}"
  _page_sub="${2-}"
  ui_init
  if ui_can_clear && [ "$UI_READY_CLEAR" = "1" ]; then
    ui_clear
  else
    blank
  fi
  UI_READY_CLEAR=0
  banner
  if [ -n "$_page_title" ]; then
    blank
    if use_color; then
      printf '  %s\n' "$(paint '1' "$_page_title")"
    else
      printf '  %s\n' "$_page_title"
    fi
  fi
  if [ -n "$_page_sub" ]; then
    hint "$_page_sub"
  fi
  blank
}

show_menu_error() {
  [ -n "$UI_LAST_ERROR" ] || return 0
  warn "$UI_LAST_ERROR"
  UI_LAST_ERROR=""
  blank
}

warn_box() {
  blank
  if use_unicode; then
    _wb_h='─'
  else
    _wb_h='-'
  fi
  if use_color; then
    printf '  %s\n' "$(paint '1;31' "WARNING")"
    printf '  %s\n' "$(paint '31' "$(repeat_char "$_wb_h" 40)")"
  else
    printf '  WARNING\n'
    printf '  %s\n' "$(repeat_char "$_wb_h" 40)"
  fi
  while [ "$#" -gt 0 ]; do
    warn "$1"
    shift
  done
}

alias_port() {
  _aprt="$(config_value "$1" Port)"
  [ -n "$_aprt" ] || _aprt="22"
  printf '%s' "$_aprt"
}

alias_login() {
  printf '%s@%s:%s' "$(config_value "$1" User)" "$(config_value "$1" HostName)" "$(alias_port "$1")"
}

alias_description_label() {
  _adl_alias="$1"
  _adl_desc="$(alias_description "$_adl_alias")"
  if [ -z "$_adl_desc" ] || [ "$_adl_desc" = "$_adl_alias" ]; then
    printf '%s' '-'
  else
    printf '%s' "$_adl_desc"
  fi
}

alias_name_width() {
  _anw=12
  for _anw_alias in $(list_aliases); do
    if [ "${#_anw_alias}" -gt "$_anw" ]; then
      _anw="${#_anw_alias}"
    fi
  done
  if [ "$_anw" -gt 24 ]; then
    _anw=24
  fi
  printf '%s' "$_anw"
}

alias_login_width() {
  _alw=16
  for _alw_alias in $(list_aliases); do
    _alw_login="$(alias_login "$_alw_alias")"
    if [ "${#_alw_login}" -gt "$_alw" ]; then
      _alw="${#_alw_login}"
    fi
  done
  if [ "$_alw" -gt 32 ]; then
    _alw=32
  fi
  printf '%s' "$_alw"
}

print_alias_header() {
  _pah_name_width="$1"
  _pah_login_width="$2"
  if use_color; then
    printf '      %s  %s  %s\n' \
      "$(paint '2' "$(printf "%-${_pah_name_width}s" "Name")")" \
      "$(paint '2' "$(printf "%-${_pah_login_width}s" "Login")")" \
      "$(paint '2' "Description")"
  else
    printf '      %-*s  %-*s  %s\n' "$_pah_name_width" "Name" "$_pah_login_width" "Login" "Description"
  fi
}

print_alias_row() {
  _par_num="$1"
  _par_alias="$2"
  _par_width="$3"
  _par_login_width="${4:-$(alias_login_width)}"
  _par_login="$(alias_login "$_par_alias")"
  _par_desc="$(alias_description_label "$_par_alias")"
  if [ -n "$_par_num" ]; then
    if use_color; then
      printf '  %s  %s  %s  %s\n' \
        "$(paint '36' "$(printf '%2s' "$_par_num")")" \
        "$(paint '1' "$(printf "%-${_par_width}s" "$_par_alias")")" \
        "$(paint '2' "$(printf "%-${_par_login_width}s" "$_par_login")")" \
        "$_par_desc"
    else
      printf '  %2s. %-*s  %-*s  %s\n' "$_par_num" "$_par_width" "$_par_alias" "$_par_login_width" "$_par_login" "$_par_desc"
    fi
  else
    if use_color; then
      printf '      %s  %s  %s\n' \
        "$(paint '1' "$(printf "%-${_par_width}s" "$_par_alias")")" \
        "$(paint '2' "$(printf "%-${_par_login_width}s" "$_par_login")")" \
        "$_par_desc"
    else
      printf '      %-*s  %-*s  %s\n' "$_par_width" "$_par_alias" "$_par_login_width" "$_par_login" "$_par_desc"
    fi
  fi
}

pick_alias() {
  _pick_prompt="$1"
  _pick_count=0
  _pick_aliases="$(list_aliases)"
  if [ -z "$_pick_aliases" ]; then
    warn "No saved servers yet."
    return 1
  fi

  _pick_width="$(alias_name_width)"
  _pick_login_width="$(alias_login_width)"
  print_alias_header "$_pick_width" "$_pick_login_width"
  for _pick_alias in $_pick_aliases; do
    _pick_count=$((_pick_count + 1))
    eval "_pick_item_${_pick_count}=\$_pick_alias"
    print_alias_row "$_pick_count" "$_pick_alias" "$_pick_width" "$_pick_login_width"
  done
  menu_back

  ask "$_pick_prompt" "1"
  if is_back "$REPLY"; then
    cancelled
    return 1
  fi
  case "$REPLY" in
    ''|*[!0-9]*)
      if alias_exists "$REPLY"; then
        PICKED_ALIAS="$REPLY"
        return 0
      fi
      warn "Unknown server."
      return 1
      ;;
  esac

  if [ "$REPLY" -ge 1 ] && [ "$REPLY" -le "$_pick_count" ]; then
    eval "PICKED_ALIAS=\$_pick_item_${REPLY}"
    return 0
  fi
  warn "Unknown server."
  return 1
}

pick_aliases_multi() {
  _pam_count=0
  _pam_aliases="$(list_aliases)"
  PICKED_ALIASES=""
  if [ -z "$_pam_aliases" ]; then
    warn "No saved servers yet."
    return 1
  fi

  _pam_width="$(alias_name_width)"
  _pam_login_width="$(alias_login_width)"
  print_alias_header "$_pam_width" "$_pam_login_width"
  for _pam_alias in $_pam_aliases; do
    _pam_count=$((_pam_count + 1))
    eval "_pam_item_${_pam_count}=\$_pam_alias"
    print_alias_row "$_pam_count" "$_pam_alias" "$_pam_width" "$_pam_login_width"
  done
  menu_item "a" "All saved servers"
  menu_back
  hint "Enter numbers separated by space, for example: 1 3 4"
  ask "Select" "a"
  if is_back "$REPLY"; then
    cancelled
    return 1
  fi
  if [ "$REPLY" = "a" ] || [ "$REPLY" = "A" ] || [ "$REPLY" = "all" ]; then
    PICKED_ALIASES="$_pam_aliases"
    return 0
  fi

  for _pam_choice in $REPLY; do
    case "$_pam_choice" in
      ''|*[!0-9]*)
        warn "Unknown server."
        return 1
        ;;
    esac
    if [ "$_pam_choice" -ge 1 ] && [ "$_pam_choice" -le "$_pam_count" ]; then
      eval "_pam_picked=\$_pam_item_${_pam_choice}"
      PICKED_ALIASES="${PICKED_ALIASES} ${_pam_picked}"
    else
      warn "Unknown server."
      return 1
    fi
  done
  PICKED_ALIASES="$(printf '%s\n' $PICKED_ALIASES)"
  [ -n "$PICKED_ALIASES" ] || { warn "No servers selected."; return 1; }
  return 0
}

die() {
  blank
  bad "Error: $*"
  exit 1
}

need_cmd() {
  command -v "$1" >/dev/null 2>&1 || die "Required command not found: $1"
}

have_cmd() {
  command -v "$1" >/dev/null 2>&1
}

shell_quote() {
  printf "'%s'" "$(printf '%s' "$1" | sed "s/'/'\\\\''/g")"
}

copy_to_clipboard() {
  _ctc_text="$1"
  if have_cmd pbcopy; then
    printf '%s' "$_ctc_text" | pbcopy && return 0
  fi
  if have_cmd wl-copy; then
    printf '%s' "$_ctc_text" | wl-copy && return 0
  fi
  if have_cmd xclip; then
    printf '%s' "$_ctc_text" | xclip -selection clipboard && return 0
  fi
  return 1
}

alias_pubkey() {
  _ap_alias="$1"
  _ap_key="$(expand_identity_path "$(config_value "$_ap_alias" IdentityFile)")"
  [ -n "$_ap_key" ] || _ap_key="${SSH_DIR}/${_ap_alias}_key"
  if [ -f "${_ap_key}.pub" ]; then
    cat "${_ap_key}.pub"
    return 0
  fi
  if [ -f "${SSH_DIR}/${_ap_alias}_key.pub" ]; then
    cat "${SSH_DIR}/${_ap_alias}_key.pub"
    return 0
  fi
  return 1
}

show_public_key() {
  _spk_key="$1"
  step "Public key"
  hint "Copy this PUBLIC key. It is one long line."
  blank
  if use_color; then
    printf '  %s\n' "$(paint '1;32' "$_spk_key")"
  else
    printf '  %s\n' "$_spk_key"
  fi
  blank
  warn "Do not copy the private key. The private key stays on this computer."
  if copy_to_clipboard "$_spk_key"; then
    ok "The public key is also copied to the clipboard."
  else
    info "Select the line above with the mouse and copy it."
  fi
}

is_root() {
  [ "$(id -u)" -eq 0 ]
}

file_mode() {
  _mode_path="$1"
  if stat -c '%a' "$_mode_path" >/dev/null 2>&1; then
    stat -c '%a' "$_mode_path"
  else
    stat -f '%OLp' "$_mode_path"
  fi
}

tolower() {
  printf '%s' "$1" | tr '[:upper:]' '[:lower:]'
}

valid_alias() {
  printf '%s' "$1" | grep -Eq '^[A-Za-z0-9][A-Za-z0-9._-]*$'
}

valid_login() {
  _login="$1"
  [ "$_login" != "root" ] || return 1
  printf '%s' "$_login" | grep -Eq '^[a-z_][a-z0-9_-]*$'
}

valid_pubkey() {
  printf '%s' "$1" | grep -Eq '^(ssh-(ed25519|rsa)|ecdsa-sha2-nistp(256|384|521)|sk-ssh-ed25519@openssh.com|sk-ecdsa-sha2-nistp256@openssh.com) [A-Za-z0-9+/=]+'
}

random_code() {
  _rand="$(dd if=/dev/urandom bs=2 count=1 2>/dev/null | od -An -tx1 | tr -d ' \n')"
  _rand="$(printf '%s' "$_rand" | tr '[:lower:]' '[:upper:]')"
  printf 'SSH-OK-%s' "$_rand"
}

ensure_ssh_dir() {
  mkdir -p "$SSH_DIR"
  chmod 700 "$SSH_DIR"
}

# ---------------------------------------------------------------------------
# Client: ~/.ssh/config
# ---------------------------------------------------------------------------

alias_exists() {
  _alias="$1"
  [ -f "$SSH_CONFIG" ] || return 1
  grep -Eq "^Host[[:space:]]+${_alias}([[:space:]]|$)" "$SSH_CONFIG"
}

list_aliases() {
  [ -f "$SSH_CONFIG" ] || return 0
  awk '
    $1 == "Host" {
      for (i = 2; i <= NF; i++) {
        if ($i !~ /[*?]/) print $i
      }
    }
  ' "$SSH_CONFIG"
}

config_value() {
  _cv_alias="$1"
  _cv_key="$2"
  [ -f "$SSH_CONFIG" ] || return 0
  awk -v alias="$_cv_alias" -v key="$_cv_key" '
    $1 == "Host" {
      inblock = 0
      for (i = 2; i <= NF; i++) if ($i == alias) inblock = 1
      next
    }
    inblock && tolower($1) == tolower(key) {
      $1 = ""
      sub(/^[[:space:]]+/, "")
      print
      exit
    }
  ' "$SSH_CONFIG"
}

alias_description() {
  _ad_alias="$1"
  [ -f "$SSH_CONFIG" ] || return 0
  awk -v alias="$_ad_alias" '
    /^# ssh-setup:/ {
      desc = $0
      sub(/^# ssh-setup:[[:space:]]*/, "", desc)
      pending = 1
      next
    }
    /^[[:space:]]*$/ { next }
    $1 == "Host" {
      if (pending) {
        for (i = 2; i <= NF; i++) {
          if ($i == alias) {
            print desc
            exit
          }
        }
      }
      pending = 0
      next
    }
    { pending = 0 }
  ' "$SSH_CONFIG"
}

write_alias_block() {
  _wa_alias="$1"
  _wa_host="$2"
  _wa_user="$3"
  _wa_port="$4"
  _wa_identity="$5"
  _wa_comment="$6"

  ensure_ssh_dir
  touch "$SSH_CONFIG"
  chmod 600 "$SSH_CONFIG"

  if alias_exists "$_wa_alias"; then
    remove_alias_block "$_wa_alias"
  fi

  {
    printf '\n'
    if [ -n "$_wa_comment" ]; then
      printf '# ssh-setup: %s\n' "$_wa_comment"
    else
      printf '# ssh-setup: %s\n' "$_wa_alias"
    fi
    printf 'Host %s\n' "$_wa_alias"
    printf '    HostName %s\n' "$_wa_host"
    printf '    User %s\n' "$_wa_user"
    printf '    Port %s\n' "$_wa_port"
    printf '    IdentityFile %s\n' "$_wa_identity"
    printf '    IdentitiesOnly yes\n'
  } >> "$SSH_CONFIG"
  chmod 600 "$SSH_CONFIG"
}

update_alias_user() {
  _uu_alias="$1"
  _uu_user="$2"
  _uu_host="$(config_value "$_uu_alias" HostName)"
  _uu_port="$(config_value "$_uu_alias" Port)"
  _uu_identity="$(config_value "$_uu_alias" IdentityFile)"
  [ -n "$_uu_host" ] || return 1
  [ -n "$_uu_port" ] || _uu_port="22"
  [ -n "$_uu_identity" ] || return 1
  _uu_desc="$(alias_description "$_uu_alias")"
  [ -n "$_uu_desc" ] || _uu_desc="$_uu_alias"
  write_alias_block "$_uu_alias" "$_uu_host" "$_uu_user" "$_uu_port" "$_uu_identity" "$_uu_desc"
}

display_or_dash() {
  if [ -n "${1-}" ]; then
    printf '%s' "$1"
  else
    printf '%s' '-'
  fi
}

show_alias_block() {
  _sa_alias="$1"
  step "Saved connection  ${_sa_alias}"
  kv "HostName" "$(display_or_dash "$(config_value "$_sa_alias" HostName)")"
  kv "User" "$(display_or_dash "$(config_value "$_sa_alias" User)")"
  kv "Port" "$(alias_port "$_sa_alias")"
  kv "IdentityFile" "$(display_or_dash "$(config_value "$_sa_alias" IdentityFile)")"
  kv "IdentitiesOnly" "yes"
  kv "Description" "$(alias_description_label "$_sa_alias")"
}

expand_identity_path() {
  _eip_path="$1"
  case "$_eip_path" in
    "~/"*) printf '%s/%s' "$HOME" "${_eip_path#~/}" ;;
    *) printf '%s' "$_eip_path" ;;
  esac
}

remove_alias_block() {
  _rab_alias="$1"
  [ -f "$SSH_CONFIG" ] || return 0
  _tmp="${SSH_CONFIG}.ssh-setup.tmp"
  awk -v alias="$_rab_alias" '
    $0 ~ /^# ssh-setup:/ {
      pending = $0
      next
    }
    $1 == "Host" {
      inblock = 0
      for (i = 2; i <= NF; i++) if ($i == alias) inblock = 1
      if (inblock) {
        pending = ""
        next
      }
    }
    pending != "" {
      print pending
      pending = ""
    }
    inblock && $1 ~ /^(Host|Match)$/ { inblock = 0 }
    inblock { next }
    { print }
    END {
      if (pending != "") print pending
    }
  ' "$SSH_CONFIG" > "$_tmp"
  mv "$_tmp" "$SSH_CONFIG"
  chmod 600 "$SSH_CONFIG"
}

identity_used_by_other_alias() {
  _iuo_skip="$1"
  _iuo_identity="$2"
  for _iuo_alias in $(list_aliases); do
    [ "$_iuo_alias" = "$_iuo_skip" ] && continue
    _iuo_other="$(expand_identity_path "$(config_value "$_iuo_alias" IdentityFile)")"
    [ "$_iuo_other" = "$_iuo_identity" ] && return 0
  done
  return 1
}


# ---------------------------------------------------------------------------
# Client helpers
# ---------------------------------------------------------------------------

client_generate_key() {
  _gk_alias="$1"
  _gk_passphrase="$2"
  _gk_key="${SSH_DIR}/${_gk_alias}_key"

  if [ -e "$_gk_key" ] || [ -e "${_gk_key}.pub" ]; then
    warn "A key for this name already exists: ${_gk_key}"
    hint "The program never overwrites keys."
    blank
    menu_item 1 "Use the existing key and continue" default
    menu_item 2 "Remove the old local key and create a new one"
    menu_back
    ask "Select" "1"
    case "$REPLY" in
      1)
        KEY_PATH="$_gk_key"
        if [ ! -f "${_gk_key}.pub" ]; then
          if ! PUBKEY="$(ssh-keygen -y -f "$_gk_key")"; then
            bad "Public key file is missing and cannot be read from the private key."
            return 1
          fi
          printf '%s\n' "$PUBKEY" > "${_gk_key}.pub"
          chmod 644 "${_gk_key}.pub"
        else
          PUBKEY="$(cat "${_gk_key}.pub")"
        fi
        return 0
        ;;
      2)
        if identity_used_by_other_alias "$_gk_alias" "$_gk_key"; then
          bad "This key is used by another saved server. Choose another name."
          return 1
        fi
        rm -f "$_gk_key" "${_gk_key}.pub"
        ;;
      *)
        cancelled
        return 1
        ;;
    esac
  fi

  ensure_ssh_dir
  if [ "$_gk_passphrase" = "yes" ]; then
    hint "ssh-keygen will ask for a passphrase. Empty is allowed but not recommended."
    if ! ssh-keygen -t ed25519 -C "${USER:-user}-$(hostname)-${_gk_alias}" -f "$_gk_key"; then
      bad "The key was not created."
      return 1
    fi
  else
    if ! ssh-keygen -t ed25519 -C "${USER:-user}-$(hostname)-${_gk_alias}" -f "$_gk_key" -N ""; then
      bad "The key was not created."
      return 1
    fi
  fi
  chmod 600 "$_gk_key"
  chmod 644 "${_gk_key}.pub"
  KEY_PATH="$_gk_key"
  PUBKEY="$(cat "${_gk_key}.pub")"
}

client_install_key() {
  _ik_alias="$1"
  _ik_host="$2"
  _ik_user="$3"
  _ik_port="$4"
  _ik_pubfile="$5"

  step "Copy the public key to the server"
  hint "The program copies the key for you."
  hint "You only type the current password of ${_ik_user}."
  blank
  menu_item 1 "Copy the key now with the server password" default
  menu_back
  ask "Select" "1"
  if is_back "$REPLY"; then
    cancelled
    return 1
  fi
  if [ "$REPLY" != "1" ]; then
    warn "Unknown option."
    return 1
  fi

  need_cmd ssh-copy-id
  info "The server will ask for the login password of ${_ik_user}."
  hint "This program does not store the password."
  if ssh-copy-id -i "$_ik_pubfile" -p "$_ik_port" "${_ik_user}@${_ik_host}"; then
    ok "Public key installed."
    return 0
  fi
  bad "The key was not copied."
  hint "Check the IP, login user, and password. The login user must already exist."
  return 1
}

key_is_encrypted() {
  _kie_key="$1"
  [ -f "$_kie_key" ] || return 1
  ssh-keygen -y -P "" -f "$_kie_key" >/dev/null 2>&1 && return 1
  return 0
}

key_loaded_in_agent() {
  _kla_key="$1"
  have_cmd ssh-add || return 1
  have_cmd ssh-keygen || return 1
  if [ -f "${_kla_key}.pub" ]; then
    _kla_fp="$(ssh-keygen -lf "${_kla_key}.pub" 2>/dev/null | awk '{ print $2 }')"
  else
    _kla_fp="$(ssh-keygen -lf "$_kla_key" 2>/dev/null | awk '{ print $2 }')"
  fi
  [ -n "${_kla_fp:-}" ] || return 1
  ssh-add -l 2>/dev/null | grep -q "$_kla_fp"
}

unlock_key_file() {
  _uk_key="$1"
  [ -f "$_uk_key" ] || return 1
  have_cmd ssh-add || return 1
  if key_loaded_in_agent "$_uk_key"; then
    return 0
  fi
  if ! key_is_encrypted "$_uk_key"; then
    ssh-add "$_uk_key" >/dev/null 2>&1 || true
    return 0
  fi
  info "The key is locked. Enter the key passphrase to unlock it."
  ssh-add "$_uk_key" || return 1
}

unlock_alias_key() {
  _uk_alias="$1"
  _uk_key="$(expand_identity_path "$(config_value "$_uk_alias" IdentityFile)")"
  [ -n "$_uk_key" ] || _uk_key="${SSH_DIR}/${_uk_alias}_key"
  unlock_key_file "$_uk_key"
}

client_ssh() {
  _cs_alias="$1"
  shift
  if ssh -o BatchMode=yes -o ConnectTimeout=10 "$_cs_alias" "$@" >/dev/null 2>&1; then
    return 0
  fi
  unlock_alias_key "$_cs_alias" || return 1
  ssh -o BatchMode=yes -o ConnectTimeout=10 "$_cs_alias" "$@" >/dev/null 2>&1 || return 1
}

client_ssh_output() {
  _cso_alias="$1"
  shift
  if _cso_out="$(ssh -o BatchMode=yes -o ConnectTimeout=10 "$_cso_alias" "$@" 2>/dev/null)"; then
    printf '%s' "$_cso_out"
    return 0
  fi
  unlock_alias_key "$_cso_alias" || return 1
  ssh -o BatchMode=yes -o ConnectTimeout=10 "$_cso_alias" "$@" 2>/dev/null || return 1
}

host_is_known() {
  _hik_host="$1"
  _hik_port="$2"
  if [ "$_hik_port" = "22" ]; then
    ssh-keygen -F "$_hik_host" >/dev/null 2>&1
  else
    ssh-keygen -F "[${_hik_host}]:${_hik_port}" >/dev/null 2>&1
  fi
}

confirm_new_host_key() {
  _cnh_alias="$1"
  _cnh_host="$(config_value "$_cnh_alias" HostName)"
  _cnh_port="$(config_value "$_cnh_alias" Port)"
  [ -n "$_cnh_host" ] || return 1
  [ -n "$_cnh_port" ] || _cnh_port="22"

  if host_is_known "$_cnh_host" "$_cnh_port"; then
    return 0
  fi

  step "First connection to ${_cnh_host}"
  hint "SSH needs you to confirm the server fingerprint before key login can be tested."
  _cnh_scan="$(mktemp "${TMPDIR:-/tmp}/ssh-setup-host.XXXXXX")"
  if ! ssh-keyscan -T 8 -p "$_cnh_port" "$_cnh_host" > "$_cnh_scan" 2>/dev/null; then
    rm -f "$_cnh_scan"
    bad "Could not read the server host key."
    return 1
  fi
  if [ ! -s "$_cnh_scan" ]; then
    rm -f "$_cnh_scan"
    bad "Could not read the server host key."
    return 1
  fi

  section "Server fingerprints"
  ssh-keygen -lf "$_cnh_scan" | while IFS= read -r _cnh_line; do
    hint "$_cnh_line"
  done
  if ! ask_yn "Trust this server and save its host key?" "y"; then
    rm -f "$_cnh_scan"
    warn "Host key was not saved. Key login was not tested."
    return 1
  fi

  ensure_ssh_dir
  touch "${SSH_DIR}/known_hosts"
  cat "$_cnh_scan" >> "${SSH_DIR}/known_hosts"
  chmod 600 "${SSH_DIR}/known_hosts"
  rm -f "$_cnh_scan"
  ok "Host key saved."
  return 0
}

client_test_key() {
  _tk_alias="$1"

  step "Checking key login"
  info "Checking key login to ${_tk_alias}..."
  hint "This program does the check. You do not need to type SSH commands."

  if ! confirm_new_host_key "$_tk_alias"; then
    bad "Key login failed."
    warn "Do not turn passwords off yet."
    return 1
  fi

  if client_ssh "$_tk_alias" "echo key-login-ok"; then
    ok "Key login works."
    return 0
  fi

  _tk_err="$(ssh -v -o BatchMode=yes -o ConnectTimeout=10 "$_tk_alias" "true" 2>&1 || true)"
  if printf '%s' "$_tk_err" | grep -q 'REMOTE HOST IDENTIFICATION HAS CHANGED'; then
    bad "Key login failed: the server host key has changed."
    hint "This often happens after a VPS rebuild. The program will not replace known_hosts by itself."
    hint "If you rebuilt this server, remove the saved host first, then set it up again."
    return 1
  fi
  if printf '%s' "$_tk_err" | grep -q 'Permission denied'; then
    bad "Key login failed: the server rejected this key."
    hint "Check that this public key was pasted in the provider panel."
  elif printf '%s' "$_tk_err" | grep -q 'Host key verification failed'; then
    bad "Key login failed: the server host key was not accepted."
  else
    bad "Key login failed."
  fi
  warn "Do not turn passwords off yet."
  return 1
}

client_test_key_as_user() {
  _tku_alias="$1"
  _tku_user="$2"
  _tku_host="$(config_value "$_tku_alias" HostName)"
  _tku_port="$(config_value "$_tku_alias" Port)"
  _tku_key="$(expand_identity_path "$(config_value "$_tku_alias" IdentityFile)")"

  info "Checking key login as ${_tku_user}..."
  if ssh -o BatchMode=yes -o ConnectTimeout=10 -o IdentitiesOnly=yes -i "$_tku_key" -p "$_tku_port" "${_tku_user}@${_tku_host}" "echo key-login-ok" >/dev/null 2>&1; then
    ok "Key login works for ${_tku_user}."
    return 0
  fi
  unlock_key_file "$_tku_key" || true
  if ssh -o BatchMode=yes -o ConnectTimeout=10 -o IdentitiesOnly=yes -i "$_tku_key" -p "$_tku_port" "${_tku_user}@${_tku_host}" "echo key-login-ok" >/dev/null 2>&1; then
    ok "Key login works for ${_tku_user}."
    return 0
  fi
  bad "Key login failed for ${_tku_user}."
  return 1
}

client_test_password_rejected() {
  _tp_alias="$1"
  _tp_out="$(ssh -v -o PreferredAuthentications=password -o PubkeyAuthentication=no -o BatchMode=yes -o ConnectTimeout=10 "$_tp_alias" "true" 2>&1 || true)"
  if printf '%s' "$_tp_out" | grep -Eq 'REMOTE HOST IDENTIFICATION HAS CHANGED|Connection timed out|Could not resolve|No route to host|Connection refused'; then
    return 2
  fi
  _tp_methods="$(printf '%s\n' "$_tp_out" | awk '/Authentications that can continue:/ { line = $0 } END { print line }')"
  if [ -n "$_tp_methods" ]; then
    if printf '%s' "$_tp_methods" | grep -Eqi 'password|keyboard-interactive'; then
      return 1
    fi
    if printf '%s' "$_tp_methods" | grep -qi 'publickey'; then
      return 0
    fi
  fi
  if printf '%s' "$_tp_out" | grep -q 'Permission denied (publickey)\.'; then
    return 0
  fi
  return 2
}

client_test_password_as_user() {
  _tpau_alias="$1"
  _tpau_user="$2"
  _tpau_host="$(config_value "$_tpau_alias" HostName)"
  _tpau_port="$(config_value "$_tpau_alias" Port)"
  _tpau_out="$(ssh -v -o PreferredAuthentications=password -o PubkeyAuthentication=no -o BatchMode=yes -o ConnectTimeout=10 -p "$_tpau_port" "${_tpau_user}@${_tpau_host}" "true" 2>&1 || true)"
  if printf '%s' "$_tpau_out" | grep -Eq 'REMOTE HOST IDENTIFICATION HAS CHANGED|Connection timed out|Could not resolve|No route to host|Connection refused'; then
    return 2
  fi
  _tpau_methods="$(printf '%s\n' "$_tpau_out" | awk '/Authentications that can continue:/ { line = $0 } END { print line }')"
  if [ -n "$_tpau_methods" ]; then
    if printf '%s' "$_tpau_methods" | grep -Eqi 'password|keyboard-interactive'; then
      return 1
    fi
    if printf '%s' "$_tpau_methods" | grep -qi 'publickey'; then
      return 0
    fi
  fi
  if printf '%s' "$_tpau_out" | grep -q 'Permission denied (publickey)\.'; then
    return 0
  fi
  return 2
}

client_test_root_rejected() {
  _tr_alias="$1"
  _tr_host="$(config_value "$_tr_alias" HostName)"
  _tr_port="$(config_value "$_tr_alias" Port)"
  _tr_key="$(expand_identity_path "$(config_value "$_tr_alias" IdentityFile)")"
  _tr_out="$(ssh -v -o BatchMode=yes -o ConnectTimeout=10 -o IdentitiesOnly=yes -i "$_tr_key" -p "$_tr_port" "root@${_tr_host}" "true" 2>&1 || true)"
  printf '%s' "$_tr_out" | grep -Eq 'Permission denied|Connection closed'
}

ask_passphrase_choice() {
  step "Passphrase"
  hint "A passphrase protects the private key if this computer is copied or stolen."
  blank
  menu_item 1 "Yes, protect the key" default
  menu_item 2 "No passphrase"
  menu_back
  ask "Select" "1"
  if is_back "$REPLY"; then
    cancelled
    return 1
  fi
  case "$REPLY" in
    1) PASSPHRASE_CHOICE="yes" ;;
    2) PASSPHRASE_CHOICE="no" ;;
    *)
      warn "Unknown option."
      return 1
      ;;
  esac
  return 0
}

ask_alias_name() {
  ask "Short name for this server" "my_server"
  ALIAS_NAME="$REPLY"
  is_back "$ALIAS_NAME" && { cancelled; return 1; }
  valid_alias "$ALIAS_NAME" || { warn "Use letters, digits, dot, _ or -."; return 1; }
  if alias_exists "$ALIAS_NAME"; then
    warn "This name is already saved."
    ask_yn "Replace the existing saved connection?" "n" || return 1
  fi
  ask "Description" "$ALIAS_NAME"
  ALIAS_DESC="$REPLY"
  is_back "$ALIAS_DESC" && { cancelled; return 1; }
  [ -n "$ALIAS_DESC" ] || ALIAS_DESC="$ALIAS_NAME"
  return 0
}

list_private_keys() {
  [ -d "$SSH_DIR" ] || return 0
  for _lpk_file in "$SSH_DIR"/*; do
    [ -f "$_lpk_file" ] || continue
    case "$_lpk_file" in
      *.pub|*/config|*/known_hosts|*/known_hosts.old|*/authorized_keys|*.ssh-setup.tmp) continue ;;
    esac
    printf '%s\n' "$_lpk_file"
  done
}

pick_private_key() {
  _ppk_count=0
  for _ppk_file in $(list_private_keys); do
    _ppk_count=$((_ppk_count + 1))
    eval "_ppk_item_${_ppk_count}=\$_ppk_file"
    menu_item "$_ppk_count" "$_ppk_file"
  done
  menu_item "m" "Type a path"
  menu_back
  [ "$_ppk_count" -gt 0 ] || warn "No private keys found in ${SSH_DIR}."
  ask "Select" "1"
  if is_back "$REPLY"; then
    cancelled
    return 1
  fi
  if [ "$REPLY" = "m" ] || [ "$REPLY" = "M" ]; then
    ask "Private key path" ""
    is_back "$REPLY" && { cancelled; return 1; }
    PICKED_KEY="$(expand_identity_path "$REPLY")"
    [ -f "$PICKED_KEY" ] || { warn "Key file not found."; return 1; }
    return 0
  fi
  case "$REPLY" in
    ''|*[!0-9]*) warn "Unknown key."; return 1 ;;
  esac
  if [ "$REPLY" -ge 1 ] && [ "$REPLY" -le "$_ppk_count" ]; then
    eval "PICKED_KEY=\$_ppk_item_${REPLY}"
    return 0
  fi
  warn "Unknown key."
  return 1
}

pubkey_from_private() {
  _pfp_key="$1"
  if [ -f "${_pfp_key}.pub" ]; then
    cat "${_pfp_key}.pub"
    return 0
  fi
  ssh-keygen -y -f "$_pfp_key" 2>/dev/null && return 0
  unlock_key_file "$_pfp_key" || return 1
  ssh-keygen -y -f "$_pfp_key"
}

offer_configure_now() {
  _ocn_alias="$1"
  blank
  ok "Key login works for ${_ocn_alias}."
  blank
  menu_item 1 "Configure this server now" default
  menu_item 2 "Finish for now"
  menu_back
  ask "Select" "1"
  case "$REPLY" in
    1) setup_guided_flow "$_ocn_alias" ;;
    0) cancelled ;;
    *) ;;
  esac
}

finish_new_connection() {
  _fnc_alias="$1"
  if ! client_test_key "$_fnc_alias"; then
    warn "The connection is saved, but key login is not working yet."
    hint "Do not configure or harden the server until key login works."
    hint "On this computer, also check User, IdentityFile, HostName, and Port."
    pause
    return 0
  fi
  offer_configure_now "$_fnc_alias"
}

# ---------------------------------------------------------------------------
# Remote execution from the computer
# ---------------------------------------------------------------------------

REMOTE_SUDO_PASS=""

remote_user() {
  config_value "$1" User
}

ensure_remote_sudo() {
  _ers_alias="$1"
  _ers_user="$(remote_user "$_ers_alias")"
  if [ "$_ers_user" = "root" ]; then
    return 0
  fi
  if client_ssh "$_ers_alias" "sudo -n true"; then
    REMOTE_SUDO_PASS=""
    return 0
  fi
  if [ -n "$REMOTE_SUDO_PASS" ]; then
    if printf '%s\n' "$REMOTE_SUDO_PASS" | ssh -o ConnectTimeout=10 "$_ers_alias" "sudo -S -p '' true" >/dev/null 2>&1; then
      return 0
    fi
    REMOTE_SUDO_PASS=""
  fi
  step "Sudo password"
  hint "This action needs sudo on the server."
  hint "The current login ${_ers_user} must be root or have sudo."
  hint "Enter the sudo password for ${_ers_user}. It is not stored."
  ask_secret "Sudo password"
  REMOTE_SUDO_PASS="$REPLY"
  if printf '%s\n' "$REMOTE_SUDO_PASS" | ssh -o ConnectTimeout=10 "$_ers_alias" "sudo -S -p '' true" >/dev/null 2>&1; then
    return 0
  fi
  REMOTE_SUDO_PASS=""
  bad "Sudo failed."
  hint "A user without sudo cannot close password login, reload SSH, or run a full audit."
  return 1
}

remote_root_script() {
  _rrs_alias="$1"
  _rrs_script="$2"
  _rrs_user="$(remote_user "$_rrs_alias")"
  _rrs_tmp="$(mktemp "${TMPDIR:-/tmp}/ssh-setup.XXXXXX")"
  printf '%s\n' "$_rrs_script" > "$_rrs_tmp"

  need_cmd scp
  if ! scp -o BatchMode=yes -o ConnectTimeout=10 "$_rrs_tmp" "${_rrs_alias}:/tmp/ssh-setup-remote.sh" >/dev/null 2>&1; then
    unlock_alias_key "$_rrs_alias" || true
    if ! scp -o BatchMode=yes -o ConnectTimeout=10 "$_rrs_tmp" "${_rrs_alias}:/tmp/ssh-setup-remote.sh" >/dev/null 2>&1; then
      rm -f "$_rrs_tmp"
      bad "Could not upload the remote action."
      return 1
    fi
  fi
  rm -f "$_rrs_tmp"

  if [ "$_rrs_user" = "root" ]; then
    ssh -o BatchMode=yes -o ConnectTimeout=10 "$_rrs_alias" "bash /tmp/ssh-setup-remote.sh; _rc=\$?; rm -f /tmp/ssh-setup-remote.sh; exit \$_rc" || return 1
    return 0
  fi

  if [ -z "$REMOTE_SUDO_PASS" ] && client_ssh "$_rrs_alias" "sudo -n true"; then
    ssh -o BatchMode=yes -o ConnectTimeout=10 "$_rrs_alias" "sudo -n bash /tmp/ssh-setup-remote.sh; _rc=\$?; rm -f /tmp/ssh-setup-remote.sh; exit \$_rc" || return 1
    return 0
  fi

  if [ -z "$REMOTE_SUDO_PASS" ]; then
    ensure_remote_sudo "$_rrs_alias" || return 1
  fi
  printf '%s\n' "$REMOTE_SUDO_PASS" | ssh -o ConnectTimeout=10 "$_rrs_alias" "sudo -S -p '' bash /tmp/ssh-setup-remote.sh; _rc=\$?; rm -f /tmp/ssh-setup-remote.sh; exit \$_rc" || return 1
  return 0
}

remote_root_output() {
  remote_root_script "$1" "$2"
}

remote_root_stdin() {
  _rrin_alias="$1"
  _rrin_tmp="$(mktemp "${TMPDIR:-/tmp}/ssh-setup.XXXXXX")"
  cat > "$_rrin_tmp"
  _rrin_script="$(cat "$_rrin_tmp")"
  rm -f "$_rrin_tmp"
  remote_root_script "$_rrin_alias" "$_rrin_script"
}

# ---------------------------------------------------------------------------
# Setup flows
# ---------------------------------------------------------------------------

client_setup_password() {
  step "Login and password"
  hint "Press Enter to keep the value in [brackets]. Type 0 to go back."
  ask_alias_name || return 0
  _alias="$ALIAS_NAME"
  _desc="$ALIAS_DESC"

  ask "Server IP or hostname" ""
  _host="$REPLY"
  is_back "$_host" && { cancelled; return 0; }
  [ -n "$_host" ] || { warn "Server IP or hostname is required."; return 0; }

  ask "Port" "22"
  _port="$REPLY"
  is_back "$_port" && { cancelled; return 0; }
  hint "Use a user that already exists. For a new VPS this is often root."
  ask "Login user on the server" "root"
  _user="$REPLY"
  is_back "$_user" && { cancelled; return 0; }

  ask_passphrase_choice || return 0
  client_generate_key "$_alias" "$PASSPHRASE_CHOICE" || return 0
  show_public_key "$PUBKEY"

  while :; do
    if client_install_key "$_alias" "$_host" "$_user" "$_port" "${KEY_PATH}.pub"; then
      break
    fi
    blank
    menu_item 1 "Try again" default
    menu_item 2 "Change the login user"
    menu_back
    ask "Select" "1"
    is_back "$REPLY" && { cancelled; return 0; }
    if [ "$REPLY" = "2" ]; then
      hint "Use a user that already exists. For a new VPS this is often root."
      ask "Login user on the server" "$_user"
      is_back "$REPLY" && { cancelled; return 0; }
      [ -n "$REPLY" ] && _user="$REPLY"
    fi
  done

  write_alias_block "$_alias" "$_host" "$_user" "$_port" "$KEY_PATH" "$_desc"
  ok "Saved connection ${_alias}."
  finish_new_connection "$_alias"
}

client_setup_pubkey_first() {
  step "Public key first"
  hint "Create the key now. IP and port can wait until the VPS exists."
  hint "Type 0 to go back."
  ask_alias_name || return 0
  _alias="$ALIAS_NAME"
  _desc="$ALIAS_DESC"

  ask_passphrase_choice || return 0
  client_generate_key "$_alias" "$PASSPHRASE_CHOICE" || return 0
  show_public_key "$PUBKEY"

  blank
  ok "Public key is ready."
  hint "Create the VPS in the provider panel and paste this public key there."
  hint "The private key stays on this computer."
  while :; do
    blank
    hint "Copy the public key into the provider panel, then continue when the VPS exists."
    blank
    menu_item 1 "Copy the public key to the clipboard" default
    menu_item 2 "Continue, the VPS server is created"
    menu_back
    ask "Select" "1"
    if is_back "$REPLY"; then
      cancelled
      return 0
    fi
    if [ "$REPLY" = "1" ]; then
      if copy_to_clipboard "$PUBKEY"; then
        ok "The public key is copied to the clipboard."
        warn "Paste it into the provider panel. Do not paste the private key."
      else
        warn "Clipboard copy is not available."
        show_public_key "$PUBKEY"
      fi
      continue
    fi
    if [ "$REPLY" = "2" ]; then
      break
    fi
    warn "Unknown option."
  done

  ask "Server IP or hostname" ""
  _host="$REPLY"
  is_back "$_host" && { cancelled; return 0; }
  [ -n "$_host" ] || { warn "Server IP or hostname is required."; return 0; }
  ask "Port" "22"
  _port="$REPLY"
  is_back "$_port" && { cancelled; return 0; }
  hint "Use the login given by the provider: root, ubuntu, debian, ec2-user..."
  ask "Login user on the server" ""
  _user="$REPLY"
  is_back "$_user" && { cancelled; return 0; }
  [ -n "$_user" ] || { warn "Login user is required."; return 0; }

  write_alias_block "$_alias" "$_host" "$_user" "$_port" "$KEY_PATH" "$_desc"
  ok "Saved connection ${_alias}."
  while :; do
    if client_test_key "$_alias"; then
      offer_configure_now "$_alias"
      return 0
    fi
    hint "If this is a new VPS, confirm the host fingerprint when asked."
    hint "Also check IP, login user, and that this public key was pasted in the provider panel."
    blank
    menu_item 1 "Retry the key login" default
    menu_back
    ask "Select" "1"
    is_back "$REPLY" && { cancelled; return 0; }
  done
}

client_setup_existing_key() {
  step "Existing working key"
  hint "Type 0 to go back."
  ask_alias_name || return 0
  _alias="$ALIAS_NAME"
  _desc="$ALIAS_DESC"

  ask "Server IP or hostname" ""
  _host="$REPLY"
  is_back "$_host" && { cancelled; return 0; }
  [ -n "$_host" ] || { warn "Server IP or hostname is required."; return 0; }
  ask "Port" "22"
  _port="$REPLY"
  is_back "$_port" && { cancelled; return 0; }
  ask "Login user on the server" ""
  _user="$REPLY"
  is_back "$_user" && { cancelled; return 0; }
  [ -n "$_user" ] || { warn "Login user is required."; return 0; }

  while :; do
    blank
    hint "Choose the private key that already works for this server."
    pick_private_key || return 0
    _identity="$PICKED_KEY"
    _pub="$(pubkey_from_private "$_identity" || true)"
    [ -n "$_pub" ] || { warn "Cannot read the public key."; continue; }

    write_alias_block "$_alias" "$_host" "$_user" "$_port" "$_identity" "$_desc"
    ok "Saved connection ${_alias}."
    if client_test_key "$_alias"; then
      offer_configure_now "$_alias"
      return 0
    fi
    bad "This key did not log in."
    hint "Choose another key, or go back and use login+password or a new public key."
    blank
    menu_item 1 "Choose another key" default
    menu_back
    ask "Select" "1"
    is_back "$REPLY" && { cancelled; return 0; }
  done
}

client_setup_new_host() {
  need_cmd ssh-keygen
  need_cmd ssh

  step "Set up a new server connection"
  hint "How can you sign in to this server now?"
  blank
  menu_item 1 "I have a login and password" default
  menu_item 2 "I need a public SSH key first"
  menu_item 3 "I already have a working SSH key for this server"
  menu_back
  ask "Select" "1"
  case "$REPLY" in
    1) client_setup_password ;;
    2) client_setup_pubkey_first ;;
    3) client_setup_existing_key ;;
    0) cancelled ;;
    *) warn "Unknown option." ;;
  esac
}

client_show_hosts() {
  step "Saved servers"
  _found=0
  _show_width="$(alias_name_width)"
  _show_login_width="$(alias_login_width)"
  if [ -n "$(list_aliases)" ]; then
    print_alias_header "$_show_width" "$_show_login_width"
  fi
  for _alias in $(list_aliases); do
    _found=1
    print_alias_row "" "$_alias" "$_show_width" "$_show_login_width"
  done
  [ "$_found" -eq 1 ] || warn "No servers saved yet."
  pause
}

client_edit_host() {
  step "Edit a saved server"
  pick_alias "Server number" || return 0
  _alias="$PICKED_ALIAS"

  show_alias_block "$_alias"
  blank
  hint "Press Enter to keep the current value. Type 0 to go back."
  ask "HostName" "$(config_value "$_alias" HostName)"
  _host="$REPLY"
  is_back "$_host" && { cancelled; return 0; }
  ask "User" "$(config_value "$_alias" User)"
  _user="$REPLY"
  is_back "$_user" && { cancelled; return 0; }
  ask "Port" "$(config_value "$_alias" Port)"
  _port="$REPLY"
  is_back "$_port" && { cancelled; return 0; }
  ask "IdentityFile" "$(config_value "$_alias" IdentityFile)"
  _identity="$REPLY"
  is_back "$_identity" && { cancelled; return 0; }
  _desc="$(alias_description "$_alias")"
  [ -n "$_desc" ] || _desc="$_alias"
  ask "Description" "$_desc"
  _desc="$REPLY"
  is_back "$_desc" && { cancelled; return 0; }
  [ -n "$_desc" ] || _desc="$_alias"

  write_alias_block "$_alias" "$_host" "$_user" "$_port" "$_identity" "$_desc"
  ok "Updated Host ${_alias}."

  if ask_yn "Test key login now?" "y"; then
    client_test_key "$_alias" || true
  fi
  pause
}

client_remove_host() {
  step "Remove a server and its keys"
  hint "This deletes the saved connection and the matching local key files."
  hint "The public key on the server is not removed."
  hint "0 = Back"

  _aliases="$(list_aliases)"
  if [ -n "$_aliases" ]; then
    pick_alias "Server number" || return 0
    _alias="$PICKED_ALIAS"
  else
    warn "No saved servers. You can still remove leftover key files."
    ask "Short name to remove" ""
    _alias="$REPLY"
    is_back "$_alias" && { cancelled; return 0; }
    valid_alias "$_alias" || { warn "Invalid name."; pause; return 0; }
  fi

  _host=""
  _port=""
  _identity=""
  _managed_key="${SSH_DIR}/${_alias}_key"

  if alias_exists "$_alias"; then
    show_alias_block "$_alias"
    _host="$(config_value "$_alias" HostName)"
    _port="$(config_value "$_alias" Port)"
    _identity="$(expand_identity_path "$(config_value "$_alias" IdentityFile)")"
  elif [ ! -e "$_managed_key" ] && [ ! -e "${_managed_key}.pub" ]; then
    warn "Unknown alias and no matching key files."
    pause
    return 0
  else
    warn "No Host alias found. Leftover key files exist:"
  fi

  if [ -z "$_identity" ]; then
    _identity="$_managed_key"
  fi

  section "Will remove"
  if alias_exists "$_alias"; then
    info "Host ${_alias} from ${SSH_CONFIG}"
  fi
  if [ -e "$_identity" ] || [ -e "${_identity}.pub" ]; then
    if identity_used_by_other_alias "$_alias" "$_identity"; then
      warn "Key files kept: ${_identity} is used by another alias"
      _delete_keys=0
    else
      info "$_identity"
      info "${_identity}.pub"
      _delete_keys=1
    fi
  else
    hint "No local key files found for this alias"
    _delete_keys=0
  fi
  if [ "$_managed_key" != "$_identity" ]; then
    if [ -e "$_managed_key" ] || [ -e "${_managed_key}.pub" ]; then
      info "$_managed_key"
      info "${_managed_key}.pub"
      _delete_managed=1
    else
      _delete_managed=0
    fi
  else
    _delete_managed=0
  fi

  ask_yn "Delete this host and its local keys?" "n" || { cancelled; return 0; }

  if alias_exists "$_alias"; then
    remove_alias_block "$_alias"
    ok "Removed Host ${_alias}."
  fi

  if [ "${_delete_keys:-0}" -eq 1 ]; then
    if have_cmd ssh-add && [ -f "$_identity" ]; then
      ssh-add -d "$_identity" >/dev/null 2>&1 || true
    fi
    rm -f "$_identity" "${_identity}.pub"
    ok "Removed key files for ${_alias}."
  fi
  if [ "${_delete_managed:-0}" -eq 1 ]; then
    if have_cmd ssh-add && [ -f "$_managed_key" ]; then
      ssh-add -d "$_managed_key" >/dev/null 2>&1 || true
    fi
    rm -f "$_managed_key" "${_managed_key}.pub"
  fi

  if [ -n "$_host" ] && have_cmd ssh-keygen; then
    ssh-keygen -R "$_host" >/dev/null 2>&1 || true
    if [ -n "$_port" ] && [ "$_port" != "22" ]; then
      ssh-keygen -R "[${_host}]:${_port}" >/dev/null 2>&1 || true
    fi
    ok "Removed matching known_hosts entries for ${_host}."
  fi

  blank
  hint "You can set up ${_alias} again from Set up a new server connection."
  pause
}

# ---------------------------------------------------------------------------
# Manage a saved server from the computer
# ---------------------------------------------------------------------------

manage_status() {
  _ms_alias="$1"
  _ms_pub="$(alias_pubkey "$_ms_alias" || true)"
  step "Access status  ${_ms_alias}"
  kv "Login" "$(alias_login "$_ms_alias")"

  if ! ensure_remote_sudo "$_ms_alias"; then
    warn "Full server status needs sudo. Showing the computer-side check only."
  else
    section "Server"
    _ms_status="$(remote_root_stdin "$_ms_alias" <<EOF
echo "Remote user          \$(id -un)"
if command -v sshd >/dev/null 2>&1; then
  sshd -T 2>/dev/null | awk '
    tolower(\$1)=="passwordauthentication" { print "Password login       " \$2 }
    tolower(\$1)=="kbdinteractiveauthentication" { print "Keyboard login       " \$2 }
    tolower(\$1)=="pubkeyauthentication" { print "Public key login     " \$2 }
    tolower(\$1)=="permitrootlogin" { print "Root login           " \$2 }
  ' || true
fi
if [ -f /etc/ssh/sshd_config.d/00-ssh-setup.conf ] || [ -f /etc/ssh/sshd_config.d/99-hardening.conf ]; then
  echo "Hardening drop-in    present"
else
  echo "Hardening drop-in    absent"
fi
if command -v systemctl >/dev/null 2>&1 && systemctl cat ssh.service >/dev/null 2>&1; then
  echo "Reload service       ssh"
elif command -v systemctl >/dev/null 2>&1 && systemctl cat sshd.service >/dev/null 2>&1; then
  echo "Reload service       sshd"
else
  echo "Reload service       ssh or sshd"
fi
echo "Users with a key"
awk -F: '\$3 >= 1000 || \$1 == "root" { print \$1 ":" \$6 }' /etc/passwd | while IFS=: read -r u h; do
  ak="\$h/.ssh/authorized_keys"
  if [ -f "\$ak" ]; then
    echo "  \$u"
  fi
done
EOF
)" || {
      bad "Could not read remote status."
      _ms_status=""
    }
    if [ -n "$_ms_status" ]; then
      printf '%s\n' "$_ms_status" | while IFS= read -r _ms_line; do
        hint "$_ms_line"
      done
    fi
  fi

  if [ -n "$_ms_pub" ]; then
    if client_ssh "$_ms_alias" "grep -qxF '$_ms_pub' ~/.ssh/authorized_keys"; then
      ok "This computer key is installed for the current alias user."
    else
      bad "This computer key is not installed for the current alias user."
    fi
  fi
  pause
}

manage_install_key_for_user() {
  _mik_alias="$1"
  _mik_user="$2"
  _mik_pub="$(alias_pubkey "$_mik_alias" || true)"
  [ -n "$_mik_pub" ] || { bad "Public key for this alias was not found."; return 1; }

  ensure_remote_sudo "$_mik_alias" || return 1
  remote_root_stdin "$_mik_alias" <<EOF || { bad "Could not install the public key for ${_mik_user}."; return 1; }
user=$(shell_quote "$_mik_user")
key=$(shell_quote "$_mik_pub")
home=\$(getent passwd "\$user" | awk -F: '{ print \$6 }')
[ -n "\$home" ] || exit 1
mkdir -p "\$home/.ssh"
touch "\$home/.ssh/authorized_keys"
grep -qxF "\$key" "\$home/.ssh/authorized_keys" || printf '%s\n' "\$key" >> "\$home/.ssh/authorized_keys"
chown -R "\$user:\$user" "\$home/.ssh" 2>/dev/null || chown -R "\$user" "\$home/.ssh"
chmod 700 "\$home/.ssh"
chmod 600 "\$home/.ssh/authorized_keys"
EOF
  ok "Public key installed for ${_mik_user}."
}

pubkey_blob() {
  printf '%s\n' "$1" | awk 'NF >= 2 { print $1 " " $2; exit }'
}

root_has_alias_key() {
  _rhk_alias="$1"
  _rhk_pub="$(alias_pubkey "$_rhk_alias" || true)"
  _rhk_blob="$(pubkey_blob "$_rhk_pub")"
  [ -n "$_rhk_blob" ] || return 1
  ensure_remote_sudo "$_rhk_alias" || return 1
  _rhk_out="$(remote_root_stdin "$_rhk_alias" <<EOF
blob=$(shell_quote "$_rhk_blob")
ak=/root/.ssh/authorized_keys
if [ -f "\$ak" ] && awk -v blob="\$blob" 'NF >= 2 && (\$1 " " \$2) == blob { found = 1 } END { exit found ? 0 : 1 }' "\$ak"; then
  printf 'yes\n'
else
  printf 'no\n'
fi
EOF
)" || return 1
  printf '%s\n' "$_rhk_out" | grep -qx 'yes'
}

remove_alias_key_from_root() {
  _rak_alias="$1"
  _rak_pub="$(alias_pubkey "$_rak_alias" || true)"
  _rak_blob="$(pubkey_blob "$_rak_pub")"
  [ -n "$_rak_blob" ] || { bad "Public key for this alias was not found."; return 1; }

  ensure_remote_sudo "$_rak_alias" || return 1
  remote_root_stdin "$_rak_alias" <<EOF || { bad "Could not remove this computer's key from root."; return 1; }
blob=$(shell_quote "$_rak_blob")
ak=/root/.ssh/authorized_keys
[ -f "\$ak" ] || exit 0
tmp="\${ak}.ssh-setup.tmp"
awk -v blob="\$blob" 'NF < 2 || (\$1 " " \$2) != blob { print }' "\$ak" > "\$tmp"
mv "\$tmp" "\$ak"
chmod 600 "\$ak"
EOF
  ok "Removed this computer's key from root."
}

offer_remove_root_key() {
  _orr_alias="$1"
  _orr_user="$(config_value "$_orr_alias" User)"

  if [ "$_orr_user" = "root" ]; then
    warn "Keep the root key until this alias logs in as a sudo user."
    return 0
  fi
  if ! client_test_key "$_orr_alias"; then
    warn "Root key removal is blocked until the new login works."
    return 1
  fi
  if ! ensure_remote_sudo "$_orr_alias"; then
    warn "Root key removal needs sudo."
    return 1
  fi
  if ! root_has_alias_key "$_orr_alias"; then
    info "This computer's key is already absent from root."
    return 0
  fi

  step "Root key"
  hint "The new user can already sign in with a key."
  hint "Keeping the root key is only useful as emergency access."
  blank
  menu_item 1 "Remove this computer's key from root" default
  menu_item 2 "Keep the root key as emergency access"
  menu_back
  ask "Select" "1"
  if is_back "$REPLY" || [ "$REPLY" = "2" ]; then
    info "Root key kept as emergency access."
    return 0
  fi
  if [ "$REPLY" != "1" ]; then
    warn "Unknown option. Root key was not removed."
    return 0
  fi

  remove_alias_key_from_root "$_orr_alias" || return 1
  if ! client_test_key "$_orr_alias"; then
    bad "The new login failed after removing the root key."
    return 1
  fi
  if client_test_key_as_user "$_orr_alias" "root"; then
    warn "Root still accepts this computer's key."
    return 1
  fi
  ok "Root no longer accepts this computer's key."
  return 0
}

manage_create_user() {
  _mcu_alias="$1"
  step "Create a sudo user"
  hint "Type 0 to go back."
  ask "New login name" "deploy"
  _login="$REPLY"
  is_back "$_login" && { cancelled; return 0; }
  valid_login "$_login" || { warn "Use a Unix name: lowercase, digits, _ or -, not root."; pause; return 0; }

  if client_ssh_output "$_mcu_alias" "id -u '${_login}'" >/dev/null 2>&1; then
    warn "User ${_login} already exists."
    ask_yn "Use the existing user?" "y" || return 0
  else
    while :; do
      ask_secret "Password"
      _pw1="$REPLY"
      ask_secret "Confirm password"
      _pw2="$REPLY"
      if [ -z "$_pw1" ]; then
        warn "Password is required for sudo and console login."
        continue
      fi
      if [ "$_pw1" != "$_pw2" ]; then
        warn "Passwords do not match."
        continue
      fi
      break
    done
    _grant="no"
    ask_yn "Grant sudo?" "y" && _grant="yes"

    ensure_remote_sudo "$_mcu_alias" || { pause; return 0; }
    remote_root_stdin "$_mcu_alias" <<EOF || { bad "Could not create user ${_login}."; _pw1=""; _pw2=""; pause; return 0; }
login=$(shell_quote "$_login")
password=$(shell_quote "$_pw1")
grant=$(shell_quote "$_grant")
if ! id "\$login" >/dev/null 2>&1; then
  if command -v useradd >/dev/null 2>&1; then
    useradd -m -s /bin/bash "\$login"
  elif command -v adduser >/dev/null 2>&1; then
    adduser --disabled-password --gecos "" "\$login"
  else
    exit 1
  fi
fi
printf '%s:%s\n' "\$login" "\$password" | chpasswd
if [ "\$grant" = yes ]; then
  if getent group sudo >/dev/null 2>&1; then
    usermod -aG sudo "\$login"
  elif getent group wheel >/dev/null 2>&1; then
    usermod -aG wheel "\$login"
  fi
fi
EOF
    _pw1=""
    _pw2=""
    ok "Created user: ${_login}"
  fi

  if ask_yn "Install this computer's public key for ${_login}?" "y"; then
    manage_install_key_for_user "$_mcu_alias" "$_login" || { pause; return 0; }
  fi
  if [ "${_grant:-yes}" = "no" ]; then
    warn "${_login} has no sudo. Keep a root or sudo login if this program still needs to change SSH settings."
    ask_yn "Switch this saved connection to ${_login} anyway?" "n" && manage_switch_user "$_mcu_alias" "$_login"
  elif ask_yn "Switch this saved connection to ${_login}?" "y"; then
    manage_switch_user "$_mcu_alias" "$_login"
  fi
  if [ "$(config_value "$_mcu_alias" User)" != "root" ]; then
    offer_remove_root_key "$_mcu_alias" || true
  fi
  pause
}

manage_switch_user() {
  _msu_alias="$1"
  _msu_new="$2"
  _msu_old="$(config_value "$_msu_alias" User)"

  if [ -z "$_msu_new" ]; then
    ask "Login user" "$_msu_old"
    _msu_new="$REPLY"
    is_back "$_msu_new" && { cancelled; return 0; }
  fi

  update_alias_user "$_msu_alias" "$_msu_new" || { bad "Could not update the saved connection."; return 1; }
  if client_test_key "$_msu_alias"; then
    ok "This connection now logs in as ${_msu_new}."
    return 0
  fi
  update_alias_user "$_msu_alias" "$_msu_old" || true
  bad "Key login as ${_msu_new} failed. Restored user ${_msu_old}."
  hint "Install this computer key for ${_msu_new} first."
  return 1
}

remote_alternative_key_users() {
  _raku_alias="$1"
  _raku_current="$(config_value "$_raku_alias" User)"
  client_ssh_output "$_raku_alias" "awk -F: '\$3 >= 1000 || \$1 == \"root\" { print \$1 \":\" \$6 }' /etc/passwd | while IFS=: read -r u h; do
    [ \"\$u\" = '${_raku_current}' ] && continue
    ak=\"\$h/.ssh/authorized_keys\"
    if [ -r \"\$ak\" ] && grep -Eq '^(ssh-|ecdsa-|sk-)' \"\$ak\"; then
      printf '%s\n' \"\$u\"
    fi
  done"
}

warn_root_hardening() {
  _wrh_alias="$1"
  _wrh_users=""

  warn_box \
    "You can lose access to the VPS." \
    "This saved connection still logs in as root." \
    "Hardening turns off password login and root login." \
    "After that, this root connection will stop working." \
    "If there is no other user who can sign in with a key, recovery needs the provider console."
  blank
  info "Checking whether another login user already has a key..."

  _wrh_users="$(remote_alternative_key_users "$_wrh_alias" || true)"
  if [ -z "$_wrh_users" ]; then
    bad "No alternative login user with a key was found."
    warn "Hardening is blocked."
    hint "Create a sudo user, install this computer key, switch this alias, and test that login first."
    blank
    menu_item 1 "Create a sudo user now" default
    menu_back
    ask "Select" "1"
    if is_back "$REPLY"; then
      cancelled
      return 1
    fi
    if [ "$REPLY" = "1" ]; then
      manage_create_user "$_wrh_alias"
    fi
    return 1
  fi

  section "Users that already have authorized keys"
  printf '%s\n' "$_wrh_users" | while IFS= read -r _wrh_user; do
    [ -n "$_wrh_user" ] && info "$_wrh_user"
  done
  hint "Switch this alias to one of those users and test key login before hardening."
  warn "Hardening stays blocked while the saved login is still root."
  blank
  menu_item 1 "Switch this alias to another login user" default
  menu_back
  ask "Select" "1"
  if is_back "$REPLY"; then
    cancelled
    return 1
  fi
  if [ "$REPLY" = "1" ]; then
    manage_switch_user "$_wrh_alias" ""
  fi
  return 1
}

manage_apply_hardening() {
  _mah_alias="$1"
  _mah_user="$(config_value "$_mah_alias" User)"

  if ! client_test_key "$_mah_alias"; then
    warn "Hardening is blocked until key login works."
    pause
    return 0
  fi

  if [ "$_mah_user" = "root" ]; then
    warn_root_hardening "$_mah_alias" || true
    pause
    return 0
  fi

  step "Turn off password and root login"
  hint "The current key login will stay open as a spare path until the new checks finish."
  ask_yn "Apply hardening now?" "y" || return 0

  if ! ssh -o BatchMode=yes -o ConnectTimeout=10 -o ControlMaster=yes -o ControlPath="${SSH_DIR}/ssh-setup-%C" -o ControlPersist=10m -Nf "$_mah_alias" >/dev/null 2>&1; then
    unlock_alias_key "$_mah_alias" || true
    ssh -o BatchMode=yes -o ConnectTimeout=10 -o ControlMaster=yes -o ControlPath="${SSH_DIR}/ssh-setup-%C" -o ControlPersist=10m -Nf "$_mah_alias" >/dev/null 2>&1 || true
  fi

  ensure_remote_sudo "$_mah_alias" || { pause; return 0; }
  if ! remote_root_stdin "$_mah_alias" <<'EOF'
dropin=/etc/ssh/sshd_config.d/00-ssh-setup.conf
legacy=/etc/ssh/sshd_config.d/99-hardening.conf
cfg=/etc/ssh/sshd_config
content='# Generated by ssh-setup. Remove this file and reload ssh/sshd to undo.
PermitRootLogin no
PasswordAuthentication no
KbdInteractiveAuthentication no
PubkeyAuthentication yes'
mkdir -p /etc/ssh/sshd_config.d
printf '%s\n' "$content" > "$dropin"
chmod 644 "$dropin"
rm -f "$legacy"
if ! grep -Eq '^[[:space:]]*Include[[:space:]]+/etc/ssh/sshd_config\.d/\*\.conf' "$cfg"; then
  bak="${cfg}.bak.ssh-setup.$(date +%Y%m%d%H%M%S)"
  cp "$cfg" "$bak"
  printf '\nInclude /etc/ssh/sshd_config.d/*.conf\n' >> "$cfg"
  printf '%s\n' "$bak" > /etc/ssh/sshd_config.ssh-setup-backup
fi
sshd -t
if ! sshd -T 2>/dev/null | grep -qi '^passwordauthentication no$'; then
  rm -f "$dropin"
  exit 1
fi
if ! sshd -T 2>/dev/null | grep -qi '^permitrootlogin no$'; then
  rm -f "$dropin"
  exit 1
fi
if command -v systemctl >/dev/null 2>&1 && systemctl cat ssh.service >/dev/null 2>&1; then
  systemctl reload ssh
elif command -v systemctl >/dev/null 2>&1 && systemctl cat sshd.service >/dev/null 2>&1; then
  systemctl reload sshd
elif command -v service >/dev/null 2>&1; then
  service ssh reload || service sshd reload
else
  exit 1
fi
EOF
  then
    bad "Hardening did not finish. Password login should still be available."
    pause
    return 0
  fi

  ok "Hardening applied. Checking from this computer..."
  _ok=1
  client_test_key "$_mah_alias" || _ok=0
  _pw_status=0
  client_test_password_rejected "$_mah_alias" || _pw_status=$?
  if [ "$_pw_status" -eq 0 ]; then
    ok "Password login is rejected."
  elif [ "$_pw_status" -eq 1 ]; then
    bad "Password login still looks possible."
    _ok=0
  else
    warn "Password check could not finish."
    _ok=0
  fi
  if client_test_root_rejected "$_mah_alias"; then
    ok "Direct root login is rejected or closed."
  else
    warn "Direct root login still looks possible, or the check was inconclusive."
    _ok=0
  fi

  if [ "$_ok" -eq 1 ]; then
    ok "Setup checks passed."
  else
    warn "A check failed. Trying to undo hardening through the spare connection..."
    manage_undo_hardening "$_mah_alias" "auto"
  fi
  ssh -o ControlPath="${SSH_DIR}/ssh-setup-%C" -O exit "$_mah_alias" >/dev/null 2>&1 || true
  pause
}

manage_undo_hardening() {
  _muh_alias="$1"
  _muh_mode="${2-}"
  if [ "$_muh_mode" != "auto" ]; then
    step "Undo hardening"
    ask_yn "Remove hardening and reload SSH?" "n" || return 0
  fi
  ensure_remote_sudo "$_muh_alias" || return 1
  remote_root_stdin "$_muh_alias" <<'EOF' || { bad "Undo failed. Use the provider console if SSH no longer works."; return 1; }
dropin=/etc/ssh/sshd_config.d/00-ssh-setup.conf
legacy=/etc/ssh/sshd_config.d/99-hardening.conf
cfg=/etc/ssh/sshd_config
rm -f "$dropin" "$legacy"
if [ -f /etc/ssh/sshd_config.ssh-setup-backup ]; then
  bak="$(cat /etc/ssh/sshd_config.ssh-setup-backup)"
  if [ -f "$bak" ]; then
    cp "$bak" "$cfg"
  fi
  rm -f /etc/ssh/sshd_config.ssh-setup-backup
fi
sshd -t
if command -v systemctl >/dev/null 2>&1 && systemctl cat ssh.service >/dev/null 2>&1; then
  systemctl reload ssh
elif command -v systemctl >/dev/null 2>&1 && systemctl cat sshd.service >/dev/null 2>&1; then
  systemctl reload sshd
elif command -v service >/dev/null 2>&1; then
  service ssh reload || service sshd reload
fi
EOF
  ok "Hardening undo finished."
}

apply_password_policy() {
  _app_alias="$1"
  _app_lock_user="$2"
  _app_lock_root="$3"

  if ! client_test_key "$_app_alias"; then
    warn "Password lock is blocked until key login works."
    return 1
  fi
  if [ -n "$_app_lock_user" ] && [ "$_app_lock_user" != "$(config_value "$_app_alias" User)" ]; then
    if ! client_test_key_as_user "$_app_alias" "$_app_lock_user"; then
      warn "Password lock for ${_app_lock_user} is blocked until that user can sign in with a key."
      return 1
    fi
  fi

  ensure_remote_sudo "$_app_alias" || return 1
  remote_root_stdin "$_app_alias" <<EOF || { bad "Could not apply the password policy."; return 1; }
dropin=/etc/ssh/sshd_config.d/00-ssh-setup.conf
legacy=/etc/ssh/sshd_config.d/99-hardening.conf
cfg=/etc/ssh/sshd_config
lock_user=$(shell_quote "$_app_lock_user")
lock_root=$(shell_quote "$_app_lock_root")
mkdir -p /etc/ssh/sshd_config.d
{
  printf '%s\n' '# Generated by ssh-setup. Remove this file and reload ssh/sshd to undo.'
  printf '%s\n' 'PubkeyAuthentication yes'
  if [ "\$lock_root" = yes ] && [ -n "\$lock_user" ] && [ "\$lock_user" != root ]; then
    printf '%s\n' 'PasswordAuthentication no'
    printf '%s\n' 'KbdInteractiveAuthentication no'
    printf '%s\n' 'PermitRootLogin prohibit-password'
  elif [ "\$lock_root" = yes ]; then
    printf '%s\n' 'PermitRootLogin prohibit-password'
  fi
  if [ -n "\$lock_user" ]; then
    printf 'Match User %s\n' "\$lock_user"
    printf '%s\n' '    PasswordAuthentication no'
    printf '%s\n' '    KbdInteractiveAuthentication no'
  fi
  if [ "\$lock_root" = yes ]; then
    printf '%s\n' 'Match User root'
    printf '%s\n' '    PasswordAuthentication no'
    printf '%s\n' '    KbdInteractiveAuthentication no'
  fi
} > "\$dropin"
chmod 644 "\$dropin"
rm -f "\$legacy"
if ! grep -Eq '^[[:space:]]*Include[[:space:]]+/etc/ssh/sshd_config\\.d/\\*\\.conf' "\$cfg"; then
  bak="\${cfg}.bak.ssh-setup.\$(date +%Y%m%d%H%M%S)"
  cp "\$cfg" "\$bak"
  printf '\nInclude /etc/ssh/sshd_config.d/*.conf\n' >> "\$cfg"
  printf '%s\n' "\$bak" > /etc/ssh/sshd_config.ssh-setup-backup
fi
sshd -t
if [ -n "\$lock_user" ]; then
  sshd -T -C user="\$lock_user",host=localhost,addr=127.0.0.1 2>/dev/null | grep -qi '^passwordauthentication no\$' || { rm -f "\$dropin"; exit 1; }
fi
if [ "\$lock_root" = yes ]; then
  sshd -T -C user=root,host=localhost,addr=127.0.0.1 2>/dev/null | grep -qi '^passwordauthentication no\$' || { rm -f "\$dropin"; exit 1; }
fi
if command -v systemctl >/dev/null 2>&1 && systemctl cat ssh.service >/dev/null 2>&1; then
  systemctl reload ssh
elif command -v systemctl >/dev/null 2>&1 && systemctl cat sshd.service >/dev/null 2>&1; then
  systemctl reload sshd
elif command -v service >/dev/null 2>&1; then
  service ssh reload || service sshd reload
else
  exit 1
fi
EOF

  if [ -n "$_app_lock_user" ]; then
    _app_pw=0
    client_test_password_as_user "$_app_alias" "$_app_lock_user" || _app_pw=$?
    if [ "$_app_pw" -eq 0 ]; then
      ok "Password login is closed for ${_app_lock_user}."
    else
      bad "Password login still looks possible for ${_app_lock_user}."
      return 1
    fi
  fi
  if [ "$_app_lock_root" = "yes" ]; then
    _app_pw=0
    client_test_password_as_user "$_app_alias" "root" || _app_pw=$?
    if [ "$_app_pw" -eq 0 ]; then
      ok "Password login is closed for root."
    else
      bad "Password login still looks possible for root."
      return 1
    fi
  fi
  client_test_key "$_app_alias" || return 1
  return 0
}

setup_create_and_switch() {
  _scs_alias="$1"
  _grant="yes"
  step "Create a separate user"
  hint "Type 0 to go back."
  ask "New login name" "deploy"
  _login="$REPLY"
  is_back "$_login" && { cancelled; return 1; }
  valid_login "$_login" || { warn "Use a Unix name: lowercase, digits, _ or -, not root."; return 1; }

  if client_ssh_output "$_scs_alias" "id -u '${_login}'" >/dev/null 2>&1; then
    warn "User ${_login} already exists."
    ask_yn "Use the existing user?" "y" || return 1
  else
    while :; do
      ask_secret "Password"
      _pw1="$REPLY"
      ask_secret "Confirm password"
      _pw2="$REPLY"
      if [ -z "$_pw1" ]; then
        warn "Password is required for sudo and console login."
        continue
      fi
      if [ "$_pw1" != "$_pw2" ]; then
        warn "Passwords do not match."
        continue
      fi
      break
    done
    _grant="yes"
    ask_yn "Grant sudo?" "y" || _grant="no"
    ensure_remote_sudo "$_scs_alias" || return 1
    remote_root_stdin "$_scs_alias" <<EOF || { bad "Could not create user ${_login}."; _pw1=""; _pw2=""; return 1; }
login=$(shell_quote "$_login")
password=$(shell_quote "$_pw1")
grant=$(shell_quote "$_grant")
if ! id "\$login" >/dev/null 2>&1; then
  if command -v useradd >/dev/null 2>&1; then
    useradd -m -s /bin/bash "\$login"
  elif command -v adduser >/dev/null 2>&1; then
    adduser --disabled-password --gecos "" "\$login"
  else
    exit 1
  fi
fi
printf '%s:%s\n' "\$login" "\$password" | chpasswd
if [ "\$grant" = yes ]; then
  if getent group sudo >/dev/null 2>&1; then
    usermod -aG sudo "\$login"
  elif getent group wheel >/dev/null 2>&1; then
    usermod -aG wheel "\$login"
  fi
fi
EOF
    _pw1=""
    _pw2=""
    ok "Created user: ${_login}"
  fi

  manage_install_key_for_user "$_scs_alias" "$_login" || return 1
  if ! client_test_key_as_user "$_scs_alias" "$_login"; then
    bad "Key login for ${_login} failed. The saved connection was not switched."
    return 1
  fi
  SETUP_NEW_USER="$_login"
  SETUP_NEW_USER_SUDO="${_grant:-yes}"
  if [ "$SETUP_NEW_USER_SUDO" = "no" ]; then
    warn "${_login} has no sudo."
    hint "Password lock and audit need root or sudo, so this connection stays on $(config_value "$_scs_alias" User) for now."
    return 0
  fi
  manage_switch_user "$_scs_alias" "$_login" || return 1
  offer_remove_root_key "$_scs_alias" || true
  return 0
}

setup_guided_flow() {
  _sgf_alias="$1"
  _sgf_user="$(config_value "$_sgf_alias" User)"
  _sgf_new=""
  SETUP_NEW_USER=""
  SETUP_NEW_USER_SUDO=""
  REMOTE_SUDO_PASS=""

  if ! client_test_key "$_sgf_alias"; then
    warn "Server setup is blocked until key login works."
    pause
    return 0
  fi

  step "Configure server  ${_sgf_alias}"
  kv "Login" "$(alias_login "$_sgf_alias")"

  if [ "$_sgf_user" = "root" ]; then
    ask_yn "Create a separate user?" "y" && {
      setup_create_and_switch "$_sgf_alias" || true
    }
  else
    ask_yn "Create a separate user?" "n" && {
      setup_create_and_switch "$_sgf_alias" || true
    }
  fi

  _sgf_user="$(config_value "$_sgf_alias" User)"
  _sgf_new="${SETUP_NEW_USER:-}"
  if [ -z "$_sgf_new" ] && [ "$_sgf_user" != "root" ]; then
    _sgf_new="$_sgf_user"
  fi

  _sgf_lock_user=""
  if [ -n "$_sgf_new" ]; then
    blank
    hint "The new login must already work with a key before password SSH is closed."
    if ask_yn "Close SSH password login for ${_sgf_new}, keys only?" "y"; then
      _sgf_lock_user="$_sgf_new"
    fi
  elif [ "$_sgf_user" != "root" ]; then
    if ask_yn "Close SSH password login for ${_sgf_user}, keys only?" "y"; then
      _sgf_lock_user="$_sgf_user"
    fi
  fi

  _sgf_lock_root="no"
  blank
  if [ "$_sgf_user" = "root" ] && [ -z "$_sgf_lock_user" ]; then
    warn_box \
      "You can lose access to the VPS." \
      "This connection still logs in as root." \
      "If root password login is closed and the root key later fails, you will need the provider console."
  fi
  if ask_yn "Close SSH password login for root?" "y"; then
    _sgf_lock_root="yes"
  fi

  if [ -n "$_sgf_lock_user" ] || [ "$_sgf_lock_root" = "yes" ]; then
    apply_password_policy "$_sgf_alias" "$_sgf_lock_user" "$_sgf_lock_root" || {
      warn "The password policy was not kept as a finished setup."
    }
  fi

  step "Final audit"
  audit_alias "$_sgf_alias" || true

  if [ -n "${SETUP_NEW_USER:-}" ] && [ "$(config_value "$_sgf_alias" User)" != "$SETUP_NEW_USER" ]; then
    blank
    info "Switching this saved connection to ${SETUP_NEW_USER}."
    manage_switch_user "$_sgf_alias" "$SETUP_NEW_USER" || true
  fi
  pause
}

audit_policy_value() {
  printf '%s\n' "$1" | tr ';' '\n' | awk -v key="$2" 'tolower($1)==key { print $2; exit }'
}

show_audit_global() {
  _sag="$1"
  _sag_pw="$(audit_policy_value "$_sag" passwordauthentication)"
  _sag_kbd="$(audit_policy_value "$_sag" kbdinteractiveauthentication)"
  _sag_pk="$(audit_policy_value "$_sag" pubkeyauthentication)"
  _sag_root="$(audit_policy_value "$_sag" permitrootlogin)"
  section "Server policy"
  kv "Password login" "${_sag_pw:-unknown}"
  kv "Keyboard login" "${_sag_kbd:-unknown}"
  kv "Public key login" "${_sag_pk:-unknown}"
  kv "Root login" "${_sag_root:-unknown}"
  if [ "$_sag_pw" = "yes" ] || [ "$_sag_kbd" = "yes" ]; then
    bad "Server still allows SSH without a key."
    AUDIT_POLICY_UNSAFE=1
    return 0
  fi
  ok "Server password login is closed."
  AUDIT_POLICY_UNSAFE=0
  return 0
}

audit_alias() {
  _aa_alias="$1"
  _aa_user="$(config_value "$_aa_alias" User)"
  _aa_host="$(config_value "$_aa_alias" HostName)"
  _aa_port="$(alias_port "$_aa_alias")"
  _aa_unsafe=0

  step "Audit  ${_aa_alias}"
  kv "Login" "${_aa_user}@${_aa_host}:${_aa_port}"

  if client_ssh "$_aa_alias" "echo key-login-ok"; then
    ok "Key login for ${_aa_user} works."
  else
    bad "Key login for ${_aa_user} failed."
    _aa_unsafe=1
    return 1
  fi

  if ! ensure_remote_sudo "$_aa_alias"; then
    bad "Cannot read server SSH policy without sudo."
    return 1
  fi

  _aa_tmp="$(mktemp "${TMPDIR:-/tmp}/ssh-setup-audit.XXXXXX")"
  remote_root_stdin "$_aa_alias" <<'EOF' > "$_aa_tmp" || true
echo "GLOBAL $(sshd -T 2>/dev/null | grep -Ei '^(passwordauthentication|permitrootlogin|pubkeyauthentication|kbdinteractiveauthentication) ' | tr '\n' ';')"
awk -F: '$1 == "root" || $3 >= 1000 { print $1 ":" $6 ":" $7 }' /etc/passwd | while IFS=: read -r user_name home_dir login_shell; do
  [ -n "$user_name" ] || continue
  [ -n "$home_dir" ] || continue
  case "$login_shell" in
    */nologin|*/false)
      [ -f "$home_dir/.ssh/authorized_keys" ] || continue
      ;;
  esac
  keys=0
  if [ -f "$home_dir/.ssh/authorized_keys" ]; then
    keys="$(grep -Ec '^(ssh-|ecdsa-|sk-)' "$home_dir/.ssh/authorized_keys" 2>/dev/null || printf '0')"
  fi
  eval "$(sshd -T -C user="$user_name",host=localhost,addr=127.0.0.1 2>/dev/null | awk '
    tolower($1)=="passwordauthentication" { print "pw=" $2 }
    tolower($1)=="kbdinteractiveauthentication" { print "kbd=" $2 }
    tolower($1)=="permitrootlogin" { print "rootlogin=" $2 }
    tolower($1)=="pubkeyauthentication" { print "pk=" $2 }
  ')"
  printf 'USER %s PW %s KBD %s PK %s KEYS %s ROOTLOGIN %s\n' "$user_name" "${pw:-unknown}" "${kbd:-unknown}" "${pk:-unknown}" "$keys" "${rootlogin:-unknown}"
done
EOF

  if [ ! -s "$_aa_tmp" ]; then
    rm -f "$_aa_tmp"
    bad "Audit could not read the server policy."
    return 1
  fi

  while IFS= read -r _aa_line; do
    case "$_aa_line" in
      GLOBAL\ *)
        show_audit_global "${_aa_line#GLOBAL }"
        if [ "${AUDIT_POLICY_UNSAFE:-0}" -eq 1 ]; then
          _aa_unsafe=1
        fi
        section "Users"
        ;;
      USER\ *)
        set -- $_aa_line
        _u="$2"
        _pw="$4"
        _kbd="$6"
        _pk="$8"
        _keys="$10"
        _rootlogin="$12"
        _bad=0
        _msg="${_u}: "
        if [ "$_pw" = "yes" ] || [ "$_kbd" = "yes" ] || [ "$_pw" = "unknown" ]; then
          _bad=1
          _msg="${_msg}SSH without a key is possible"
        else
          _msg="${_msg}SSH password login is closed"
        fi
        if [ "$_pk" != "yes" ]; then
          _bad=1
          _msg="${_msg}; pubkey login is off"
        fi
        if [ "$_keys" = "0" ]; then
          _msg="${_msg}; no authorized key"
          [ "$_pw" = "yes" ] && _bad=1
        else
          _msg="${_msg}; keys=${_keys}"
        fi
        if [ "$_u" = "root" ]; then
          _msg="${_msg}; root login=${_rootlogin}"
          case "$_rootlogin" in
            yes) _bad=1 ;;
          esac
        fi
        if [ "$_bad" -eq 1 ]; then
          bad "$_msg"
          _aa_unsafe=1
        else
          ok "$_msg"
        fi
        ;;
    esac
  done < "$_aa_tmp"
  rm -f "$_aa_tmp"

  section "Live checks"
  _aa_pw=0
  client_test_password_as_user "$_aa_alias" "$_aa_user" || _aa_pw=$?
  if [ "$_aa_pw" -eq 0 ]; then
    ok "Password login rejected for ${_aa_user}."
  elif [ "$_aa_pw" -eq 1 ]; then
    bad "Password login still possible for ${_aa_user}."
    _aa_unsafe=1
  else
    bad "Password login for ${_aa_user} could not be confirmed."
    _aa_unsafe=1
  fi

  _aa_root=0
  client_test_password_as_user "$_aa_alias" "root" || _aa_root=$?
  if [ "$_aa_root" -eq 0 ]; then
    ok "Password login rejected for root."
  elif [ "$_aa_root" -eq 1 ]; then
    bad "Password login still possible for root."
    _aa_unsafe=1
  else
    warn "Root password login could not be confirmed."
  fi

  blank
  if [ "$_aa_unsafe" -eq 0 ]; then
    ok "Audit result: no password SSH risk found for the saved login."
  else
    bad "Audit result: unsafe SSH password access is still possible."
  fi
}

audit_aliases() {
  _aas_list="$1"
  for _aas_alias in $_aas_list; do
    audit_alias "$_aas_alias" || true
  done
}

client_audit_menu() {
  step "Audit SSH access"
  menu_item 1 "Check one saved server" default
  menu_item 2 "Check several saved servers"
  menu_item 3 "Check all saved servers"
  menu_back
  ask "Select" "1"
  case "$REPLY" in
    1)
      pick_alias "Server number" || return 0
      audit_alias "$PICKED_ALIAS" || true
      pause
      ;;
    2)
      pick_aliases_multi || return 0
      audit_aliases "$PICKED_ALIASES"
      pause
      ;;
    3)
      _cam_all="$(list_aliases)"
      if [ -z "$_cam_all" ]; then
        warn "No saved servers yet."
        pause
        return 0
      fi
      audit_aliases "$_cam_all"
      pause
      ;;
    0) cancelled ;;
    *) warn "Unknown option." ;;
  esac
}

manage_server_menu() {
  _msm_alias="$1"
  REMOTE_SUDO_PASS=""

  if ! client_test_key "$_msm_alias"; then
    bad "Server actions are blocked until key login works."
    hint "Check the saved user, key, IP, and port."
    hint "On this computer, also check User, IdentityFile, HostName, and Port."
    hint "If SSH is already closed, use the provider console and Remote server → Repair access."
    pause
    return 0
  fi

  while :; do
    page "Manage server  ${_msm_alias}" "$(alias_login "$_msm_alias")"
    show_menu_error
    menu_item 1 "Show access status" default
    menu_item 2 "Create a sudo user"
    menu_item 3 "Install this computer's public key for a user"
    menu_item 4 "Switch this alias to another login user"
    menu_item 5 "Test key login"
    menu_item 6 "Test that password login is rejected"
    menu_item 7 "Apply hardening"
    menu_item 8 "Undo hardening"
    menu_item 9 "Audit SSH access"
    menu_item 10 "Remove this computer's key from root"
    menu_back
    menu_help
    ask "Select" "1"
    case "$REPLY" in
      1) manage_status "$_msm_alias" ;;
      2) manage_create_user "$_msm_alias" ;;
      3)
        ask "Login user" "$(config_value "$_msm_alias" User)"
        if is_back "$REPLY"; then
          cancelled
        else
          manage_install_key_for_user "$_msm_alias" "$REPLY" || true
          pause
        fi
        ;;
      4) manage_switch_user "$_msm_alias" ""; pause ;;
      5) client_test_key "$_msm_alias" || true; pause ;;
      6)
        _pw_status=0
        client_test_password_rejected "$_msm_alias" || _pw_status=$?
        if [ "$_pw_status" -eq 0 ]; then
          ok "Password login is rejected."
        elif [ "$_pw_status" -eq 1 ]; then
          bad "Password login still looks possible."
        else
          warn "Password check could not finish."
        fi
        pause
        ;;
      7) manage_apply_hardening "$_msm_alias" ;;
      8) manage_undo_hardening "$_msm_alias"; pause ;;
      9) audit_alias "$_msm_alias" || true; pause ;;
      10) offer_remove_root_key "$_msm_alias" || true; pause ;;
      0) REMOTE_SUDO_PASS=""; UI_READY_CLEAR=1; return 0 ;;
      *) unknown ;;
    esac
  done
}

client_manage_saved() {
  step "Manage a saved server"
  pick_alias "Server number" || return 0
  manage_server_menu "$PICKED_ALIAS"
}

connect_alias() {
  _ca_alias="$1"
  if ! alias_exists "$_ca_alias"; then
    bad "Unknown server: ${_ca_alias}"
    return 1
  fi
  need_cmd ssh
  blank
  info "Connecting to ${_ca_alias}  $(alias_login "$_ca_alias")"
  hint "Type exit to return here."
  blank
  if ssh "$_ca_alias"; then
    UI_READY_CLEAR=1
    return 0
  fi
  warn "Connection to ${_ca_alias} ended with an error."
  pause
  return 1
}

connect_menu() {
  need_cmd ssh
  while :; do
    page "Connect" "Pick a saved server and sign in."
    show_menu_error
    _cm_aliases="$(list_aliases)"
    if [ -z "$_cm_aliases" ]; then
      warn "No saved servers yet."
      hint "Use Setup to create the first connection."
      pause
      return 0
    fi

    _cm_count=0
    _cm_width="$(alias_name_width)"
    _cm_login_width="$(alias_login_width)"
    print_alias_header "$_cm_width" "$_cm_login_width"
    for _cm_alias in $_cm_aliases; do
      _cm_count=$((_cm_count + 1))
      eval "_cm_item_${_cm_count}=\$_cm_alias"
      print_alias_row "$_cm_count" "$_cm_alias" "$_cm_width" "$_cm_login_width"
    done
    menu_back
    menu_help
    ask "Server number" "1"
    if is_back "$REPLY"; then
      UI_READY_CLEAR=1
      return 0
    fi
    case "$REPLY" in
      ''|*[!0-9]*)
        if alias_exists "$REPLY"; then
          connect_alias "$REPLY" || true
          continue
        fi
        unknown "Unknown server."
        continue
        ;;
    esac
    if [ "$REPLY" -ge 1 ] && [ "$REPLY" -le "$_cm_count" ]; then
      eval "_cm_picked=\$_cm_item_${REPLY}"
      connect_alias "$_cm_picked" || true
    else
      unknown "Unknown server."
    fi
  done
}

setup_entry() {
  while :; do
    page "Setup" "First-time setup starts on this computer."
    hint "The remote server menu is for local management and repair."
    blank
    show_menu_error
    menu_item 1 "This computer" default
    menu_item 2 "Remote server"
    menu_back
    menu_help
    ask "Select" "1"
    case "$REPLY" in
      1) client_menu ;;
      2) server_menu ;;
      0) UI_READY_CLEAR=1; return 0 ;;
      *) unknown ;;
    esac
  done
}

client_menu() {
  while :; do
    page "This computer" "Keys, saved servers, and remote setup from this machine."
    show_menu_error
    menu_item 1 "Set up a new server connection" default
    menu_item 2 "Manage a saved server"
    menu_item 3 "Show saved servers"
    menu_item 4 "Edit a saved server"
    menu_item 5 "Remove a server and its keys"
    menu_item 6 "Audit SSH access"
    menu_back
    menu_help
    ask "Select" "1"
    case "$REPLY" in
      1) client_setup_new_host ;;
      2) client_manage_saved ;;
      3) client_show_hosts ;;
      4) client_edit_host ;;
      5) client_remove_host ;;
      6) client_audit_menu ;;
      0) UI_READY_CLEAR=1; return 0 ;;
      *) unknown ;;
    esac
  done
}

# ---------------------------------------------------------------------------
# Local server helpers
# ---------------------------------------------------------------------------

require_server_root() {
  if is_root; then
    return 0
  fi
  if have_cmd sudo; then
    info "Server setup needs root. Re-running with sudo..."
    exec sudo -E bash "$0" --server
  fi
  die "Run the server wizard as root."
}

user_home() {
  _uh_user="$1"
  if have_cmd getent; then
    getent passwd "$_uh_user" | awk -F: '{ print $6 }'
  else
    awk -F: -v u="$_uh_user" '$1 == u { print $6 }' /etc/passwd
  fi
}

sudo_group() {
  if getent group sudo >/dev/null 2>&1; then
    printf 'sudo'
  elif getent group wheel >/dev/null 2>&1; then
    printf 'wheel'
  else
    printf ''
  fi
}

detect_ssh_service() {
  if have_cmd systemctl; then
    if systemctl list-unit-files ssh.service >/dev/null 2>&1 && systemctl cat ssh.service >/dev/null 2>&1; then
      printf 'ssh'
      return 0
    fi
    if systemctl list-unit-files sshd.service >/dev/null 2>&1 && systemctl cat sshd.service >/dev/null 2>&1; then
      printf 'sshd'
      return 0
    fi
  fi
  if [ -x /etc/init.d/ssh ]; then
    printf 'ssh'
  else
    printf 'sshd'
  fi
}

reload_ssh_service() {
  _svc="$(detect_ssh_service)"
  info "Detected service: ${_svc}"
  if have_cmd systemctl; then
    systemctl reload "$_svc"
  elif have_cmd service; then
    service "$_svc" reload
  else
    die "Cannot reload SSH service automatically."
  fi
}

sshd_include_supported() {
  [ -f "$SSHD_CONFIG" ] || return 1
  grep -Eq '^[[:space:]]*Include[[:space:]]+/etc/ssh/sshd_config\.d/\*\.conf' "$SSHD_CONFIG"
}

install_authorized_key() {
  _iak_user="$1"
  _iak_key="$2"
  _iak_home="$(user_home "$_iak_user")"
  [ -n "$_iak_home" ] || die "Cannot resolve home for ${_iak_user}"

  mkdir -p "${_iak_home}/.ssh"
  touch "${_iak_home}/.ssh/authorized_keys"
  if ! grep -qxF "$_iak_key" "${_iak_home}/.ssh/authorized_keys"; then
    printf '%s\n' "$_iak_key" >> "${_iak_home}/.ssh/authorized_keys"
  fi
  chown -R "${_iak_user}:${_iak_user}" "${_iak_home}/.ssh" 2>/dev/null || chown -R "$_iak_user" "${_iak_home}/.ssh"
  chmod 700 "${_iak_home}/.ssh"
  chmod 600 "${_iak_home}/.ssh/authorized_keys"
}

user_has_any_authorized_keys() {
  awk -F: '$3 >= 1000 || $1 == "root" { print $6 }' /etc/passwd | while IFS= read -r _home; do
    if [ -f "${_home}/.ssh/authorized_keys" ] && grep -Eq '^(ssh-|ecdsa-|sk-)' "${_home}/.ssh/authorized_keys"; then
      printf 'yes\n'
      return 0
    fi
  done | grep -q yes
}

read_pubkey() {
  step "Public key"
  hint "Paste the PUBLIC key from the computer."
  hint "Type 0 to go back."
  ask "Public key" ""
  if is_back "$REPLY"; then
    cancelled
    return 1
  fi
  PUBKEY="$REPLY"
  valid_pubkey "$PUBKEY" || { warn "That does not look like a public key. Copy the line that starts with ssh-ed25519."; return 1; }
  return 0
}

write_hardening_config() {
  _content="$(cat <<'EOF'
# Generated by ssh-setup. Remove this file and reload ssh/sshd to undo.
PermitRootLogin no
PasswordAuthentication no
KbdInteractiveAuthentication no
PubkeyAuthentication yes
EOF
)"

  if sshd_include_supported; then
    mkdir -p /etc/ssh/sshd_config.d
    printf '%s\n' "$_content" > "$HARDENING_DROPIN"
    chmod 644 "$HARDENING_DROPIN"
    ok "Wrote ${HARDENING_DROPIN}"
  else
    _bak="${SSHD_CONFIG}.bak.ssh-setup.$(date +%Y%m%d%H%M%S)"
    cp "$SSHD_CONFIG" "$_bak"
    printf '%s\n' "$_bak" > /etc/ssh/sshd_config.ssh-setup-backup
    warn "No sshd_config.d Include found. Backup: ${_bak}"
    mkdir -p /etc/ssh/sshd_config.d
    printf '%s\n' "$_content" > "$HARDENING_DROPIN"
    chmod 644 "$HARDENING_DROPIN"
    printf '\nInclude /etc/ssh/sshd_config.d/*.conf\n' >> "$SSHD_CONFIG"
    ok "Added Include and wrote ${HARDENING_DROPIN}"
  fi
}

server_create_user() {
  step "Create a sudo user"
  hint "Type 0 to go back."
  while :; do
    ask "New login name" "deploy"
    _login="$REPLY"
    is_back "$_login" && { cancelled; return 0; }
    if ! valid_login "$_login"; then
      warn "Use a Unix name: lowercase, digits, _ or -, not root."
      continue
    fi
    if id "$_login" >/dev/null 2>&1; then
      warn "User ${_login} already exists."
      ask_yn "Use the existing user?" "y" && { TARGET_USER="$_login"; return 0; }
      continue
    fi

    while :; do
      ask_secret "Password"
      _pw1="$REPLY"
      ask_secret "Confirm password"
      _pw2="$REPLY"
      if [ -z "$_pw1" ]; then
        warn "Password is required for sudo and console login."
        continue
      fi
      if [ "$_pw1" != "$_pw2" ]; then
        warn "Passwords do not match."
        continue
      fi
      break
    done

    if have_cmd useradd; then
      useradd -m -s /bin/bash "$_login"
    elif have_cmd adduser; then
      adduser --disabled-password --gecos "" "$_login"
    else
      die "Neither useradd nor adduser is available."
    fi
    printf '%s:%s\n' "$_login" "$_pw1" | chpasswd
    _pw1=""
    _pw2=""

    if ask_yn "Grant sudo?" "y"; then
      _grp="$(sudo_group)"
      [ -n "$_grp" ] || die "Neither sudo nor wheel group exists."
      usermod -aG "$_grp" "$_login"
    fi

    TARGET_USER="$_login"
    ok "Created user: ${_login}"
    hint "Install a public key for this user before disabling passwords."
    return 0
  done
}

server_install_key() {
  step "Install a public key"
  ask "Login user" "${TARGET_USER:-root}"
  TARGET_USER="$REPLY"
  is_back "$TARGET_USER" && { cancelled; return 0; }
  id "$TARGET_USER" >/dev/null 2>&1 || { warn "Unknown user."; pause; return 0; }
  read_pubkey || return 0
  install_authorized_key "$TARGET_USER" "$PUBKEY"
  ok "Public key installed for ${TARGET_USER}."
  pause
}

server_status() {
  step "Access status"
  kv "Reload unit" "$(detect_ssh_service)"
  if [ -f "$HARDENING_DROPIN" ] || [ -f "$HARDENING_DROPIN_LEGACY" ]; then
    kv "Hardening" "present"
  else
    kv "Hardening" "absent"
  fi
  if have_cmd sshd; then
    _ss_policy="$(sshd -T 2>/dev/null | awk '
      tolower($1)=="passwordauthentication" { print "passwordauthentication " $2 }
      tolower($1)=="kbdinteractiveauthentication" { print "kbdinteractiveauthentication " $2 }
      tolower($1)=="pubkeyauthentication" { print "pubkeyauthentication " $2 }
      tolower($1)=="permitrootlogin" { print "permitrootlogin " $2 }
    ' | tr '\n' ';')"
    if [ -n "$_ss_policy" ]; then
      show_audit_global "$_ss_policy"
    else
      warn "sshd -T requires root."
    fi
  fi
  section "Users with authorized_keys"
  awk -F: '$3 >= 1000 || $1 == "root" { print $1 ":" $6 }' /etc/passwd | while IFS=: read -r _user _home; do
    _ak="${_home}/.ssh/authorized_keys"
    if [ -f "$_ak" ]; then
      info "${_user}  keys=$(grep -cve '^[[:space:]]*$' -e '^#' "$_ak" 2>/dev/null || printf '0')  mode=$(file_mode "$_ak")"
    fi
  done
  pause
}

server_apply_hardening() {
  step "Apply hardening"
  if ! user_has_any_authorized_keys; then
    bad "No authorized_keys found. Install a public key first."
    pause
    return 0
  fi
  hint "Do this only after a key login from the computer already works."
  ask_yn "Have you already signed in with a key from the computer?" "n" || {
    warn "Hardening stays blocked."
    pause
    return 0
  }
  ask_yn "Turn off password and root login now?" "n" || { pause; return 0; }

  write_hardening_config
  if ! sshd -t; then
    bad "sshd -t failed. Not reloading."
    pause
    return 0
  fi
  ok "sshd -t: syntax ok"
  reload_ssh_service
  ok "SSH service reloaded. Keep this session open and test key login from the computer."
  pause
}

server_undo_hardening() {
  step "Undo hardening"
  ask_yn "Remove hardening and reload SSH?" "n" || { pause; return 0; }
  rm -f "$HARDENING_DROPIN" "$HARDENING_DROPIN_LEGACY"
  if [ -f /etc/ssh/sshd_config.ssh-setup-backup ]; then
    _bak="$(cat /etc/ssh/sshd_config.ssh-setup-backup)"
    if [ -f "$_bak" ]; then
      cp "$_bak" "$SSHD_CONFIG"
      ok "Restored ${SSHD_CONFIG} from backup."
    fi
    rm -f /etc/ssh/sshd_config.ssh-setup-backup
  fi
  if ! sshd -t; then
    bad "sshd -t failed after undo."
    pause
    return 0
  fi
  reload_ssh_service
  ok "Hardening undo finished."
  pause
}

server_repair() {
  while :; do
    page "Repair access" "Password login is not turned off here. Use the computer TUI after key login works."
    hint "On the computer, check User, IdentityFile, HostName, and Port if the alias still fails."
    blank
    show_menu_error
    menu_item 1 "Show access status" default
    menu_item 2 "Install a public key"
    menu_item 3 "Fix key file permissions"
    menu_item 4 "Undo hardening"
    menu_back
    menu_help
    ask "Select" "1"
    case "$REPLY" in
      1) server_status ;;
      2) server_install_key ;;
      3)
        ask "Login user" "root"
        _user="$REPLY"
        if is_back "$_user"; then
          cancelled
        else
          _home="$(user_home "$_user")"
          if [ -n "$_home" ] && [ -d "${_home}/.ssh" ]; then
            chmod 700 "${_home}/.ssh"
            [ -f "${_home}/.ssh/authorized_keys" ] && chmod 600 "${_home}/.ssh/authorized_keys"
            chown -R "${_user}:${_user}" "${_home}/.ssh" 2>/dev/null || chown -R "$_user" "${_home}/.ssh"
            ok "Permissions updated for ${_user}."
          else
            warn "No .ssh directory for ${_user}."
          fi
          pause
        fi
        ;;
      4) server_undo_hardening ;;
      0) UI_READY_CLEAR=1; return 0 ;;
      *) unknown ;;
    esac
  done
}

server_audit() {
  step "Audit SSH access on this server"
  _sa_tmp="$(mktemp "${TMPDIR:-/tmp}/ssh-setup-audit.XXXXXX")"
  bash -c '
echo "GLOBAL $(sshd -T 2>/dev/null | grep -Ei "^(passwordauthentication|permitrootlogin|pubkeyauthentication|kbdinteractiveauthentication) " | tr "\n" ";")"
awk -F: "\$1 == \"root\" || \$3 >= 1000 { print \$1 \":\" \$6 \":\" \$7 }" /etc/passwd | while IFS=: read -r u h sh; do
  case "$sh" in
    */nologin|*/false)
      [ -f "$h/.ssh/authorized_keys" ] || continue
      ;;
  esac
  keys=0
  if [ -f "$h/.ssh/authorized_keys" ]; then
    keys="$(grep -Ec "^(ssh-|ecdsa-|sk-)" "$h/.ssh/authorized_keys" 2>/dev/null || printf "0")"
  fi
  eval "$(sshd -T -C user="$u",host=localhost,addr=127.0.0.1 2>/dev/null | awk "
    tolower(\$1)==\"passwordauthentication\" { print \"pw=\" \$2 }
    tolower(\$1)==\"kbdinteractiveauthentication\" { print \"kbd=\" \$2 }
    tolower(\$1)==\"permitrootlogin\" { print \"rootlogin=\" \$2 }
    tolower(\$1)==\"pubkeyauthentication\" { print \"pk=\" \$2 }
  ")"
  printf "USER %s PW %s KBD %s PK %s KEYS %s ROOTLOGIN %s\n" "$u" "${pw:-unknown}" "${kbd:-unknown}" "${pk:-unknown}" "$keys" "${rootlogin:-unknown}"
done
' > "$_sa_tmp" || true

  if [ ! -s "$_sa_tmp" ]; then
    rm -f "$_sa_tmp"
    bad "Audit could not read the server policy."
    pause
    return 0
  fi

  _sa_unsafe=0
  while IFS= read -r _sa_line; do
    case "$_sa_line" in
      GLOBAL\ *)
        show_audit_global "${_sa_line#GLOBAL }"
        if [ "${AUDIT_POLICY_UNSAFE:-0}" -eq 1 ]; then
          _sa_unsafe=1
        fi
        section "Users"
        ;;
      USER\ *)
        set -- $_sa_line
        _u="$2"
        _pw="$4"
        _kbd="$6"
        _pk="$8"
        _keys="$10"
        _rootlogin="$12"
        _bad=0
        _msg="${_u}: "
        if [ "$_pw" = "yes" ] || [ "$_kbd" = "yes" ] || [ "$_pw" = "unknown" ]; then
          _bad=1
          _msg="${_msg}SSH without a key is possible"
        else
          _msg="${_msg}SSH password login is closed"
        fi
        if [ "$_pk" != "yes" ]; then
          _bad=1
          _msg="${_msg}; pubkey login is off"
        fi
        if [ "$_keys" = "0" ]; then
          _msg="${_msg}; no authorized key"
        else
          _msg="${_msg}; keys=${_keys}"
        fi
        if [ "$_u" = "root" ]; then
          _msg="${_msg}; root login=${_rootlogin}"
          [ "$_rootlogin" = "yes" ] && _bad=1
        fi
        if [ "$_bad" -eq 1 ]; then
          bad "$_msg"
          _sa_unsafe=1
        else
          ok "$_msg"
        fi
        ;;
    esac
  done < "$_sa_tmp"
  rm -f "$_sa_tmp"

  blank
  if [ "$_sa_unsafe" -eq 0 ]; then
    ok "Audit result: password SSH looks closed."
  else
    bad "Audit result: unsafe SSH password access is still possible."
  fi
  pause
}

server_menu() {
  require_server_root
  while :; do
    page "Remote server" "Local management and repair. First-time setup can stay on the computer."
    show_menu_error
    menu_item 1 "Show access status" default
    menu_item 2 "Create a sudo user"
    menu_item 3 "Install a public key"
    menu_item 4 "Apply hardening"
    menu_item 5 "Undo hardening"
    menu_item 6 "Repair access"
    menu_item 7 "Audit SSH access"
    menu_back
    menu_help
    ask "Select" "1"
    case "$REPLY" in
      1) server_status ;;
      2) server_create_user; pause ;;
      3) server_install_key ;;
      4) server_apply_hardening ;;
      5) server_undo_hardening ;;
      6) server_repair ;;
      7) server_audit ;;
      0) UI_READY_CLEAR=1; return 0 ;;
      *) unknown ;;
    esac
  done
}

usage() {
  ui_init
  say "Usage: $0 [--connect [alias]|--setup|--client|--server|--help]"
  say "Connect to saved SSH servers, or set up keys and aliases."
}

main() {
  ui_init
  need_cmd ssh
  case "${1-}" in
    --help|-h) usage; exit 0 ;;
    --connect)
      if [ -n "${2-}" ]; then
        connect_alias "$2"
        exit $?
      fi
      connect_menu
      exit 0
      ;;
    --setup) setup_entry; exit 0 ;;
    --client) client_menu; exit 0 ;;
    --server) server_menu; exit 0 ;;
  esac

  while :; do
    page "ssh-setup" "Connect to a saved server, or set one up."
    show_menu_error
    menu_item 1 "Connect" default
    menu_item 2 "Setup"
    menu_back "Exit"
    menu_help
    ask "Select" "1"
    case "$REPLY" in
      1) connect_menu ;;
      2) setup_entry ;;
      0) blank; ok "Bye."; exit 0 ;;
      *) unknown ;;
    esac
  done
}

main "$@"
