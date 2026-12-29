# Numbered-menu UI helpers.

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

meter_color() {
  _mc_pct="$1"
  case "$_mc_pct" in
    ''|*[!0-9]*) printf '%s' '1;32'; return 0 ;;
  esac
  if [ "$_mc_pct" -ge 90 ]; then
    printf '%s' '1;31'
  elif [ "$_mc_pct" -ge 70 ]; then
    printf '%s' '1;33'
  else
    printf '%s' '1;32'
  fi
}

print_meter() {
  _pm_label="$1"
  _pm_pct="$2"
  _pm_detail="$3"
  _pm_width=16
  _pm_fill=0
  _pm_bar=""
  _pm_i=0
  _pm_on='#'
  _pm_off='-'
  _pm_show="$_pm_pct"

  case "$_pm_pct" in
    ''|*[!0-9]*) _pm_pct=0; _pm_show='-' ;;
  esac
  if [ "$_pm_pct" -gt 100 ]; then
    _pm_fill="$_pm_width"
  else
    _pm_fill=$((_pm_pct * _pm_width / 100))
  fi
  if use_unicode; then
    _pm_on='█'
    _pm_off='░'
  fi
  while [ "$_pm_i" -lt "$_pm_width" ]; do
    if [ "$_pm_i" -lt "$_pm_fill" ]; then
      _pm_bar="${_pm_bar}${_pm_on}"
    else
      _pm_bar="${_pm_bar}${_pm_off}"
    fi
    _pm_i=$((_pm_i + 1))
  done
  if [ "$_pm_show" != "-" ]; then
    _pm_show="${_pm_pct}%"
  fi
  if use_color; then
    printf '  %s  %s  %s  %s\n' \
      "$(paint '2' "$(printf '%-16s' "$_pm_label")")" \
      "$(paint "$(meter_color "$_pm_pct")" "$_pm_bar")" \
      "$(paint "$(meter_color "$_pm_pct")" "$(printf '%4s' "$_pm_show")")" \
      "$_pm_detail"
  else
    printf '  %-16s  %s  %4s  %s\n' "$_pm_label" "$_pm_bar" "$_pm_show" "$_pm_detail"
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
