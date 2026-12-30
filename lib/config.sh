# ~/.ssh/config aliases and saved-server lists.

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
    "~/"*) printf '%s/%s' "$HOME" "${_eip_path#"~/"}" ;;
    "~") printf '%s' "$HOME" ;;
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

aliases_using_identity() {
  _aui_identity="$(expand_identity_path "$1")"
  for _aui_alias in $(list_aliases); do
    _aui_other="$(expand_identity_path "$(config_value "$_aui_alias" IdentityFile)")"
    [ "$_aui_other" = "$_aui_identity" ] && printf '%s\n' "$_aui_alias"
  done
}

identity_file_for_alias() {
  _ifa_alias="$1"
  _ifa_key="$(expand_identity_path "$(config_value "$_ifa_alias" IdentityFile)")"
  [ -n "$_ifa_key" ] || _ifa_key="${SSH_DIR}/${_ifa_alias}_key"
  printf '%s' "$_ifa_key"
}

stored_identity_path() {
  _sip_new="$1"
  _sip_old_stored="$2"
  case "$_sip_old_stored" in
    "~/"*) display_home_path "$_sip_new" ;;
    *) printf '%s' "$_sip_new" ;;
  esac
}

replace_identity_path() {
  _rip_old="$1"
  _rip_new="$2"
  _rip_old="$(expand_identity_path "$_rip_old")"
  _rip_new="$(expand_identity_path "$_rip_new")"
  for _rip_alias in $(aliases_using_identity "$_rip_old"); do
    _rip_host="$(config_value "$_rip_alias" HostName)"
    _rip_user="$(config_value "$_rip_alias" User)"
    _rip_port="$(alias_port "$_rip_alias")"
    _rip_stored="$(config_value "$_rip_alias" IdentityFile)"
    _rip_desc="$(alias_description "$_rip_alias")"
    [ -n "$_rip_desc" ] || _rip_desc="$_rip_alias"
    write_alias_block "$_rip_alias" "$_rip_host" "$_rip_user" "$_rip_port" "$(stored_identity_path "$_rip_new" "$_rip_stored")" "$_rip_desc"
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
