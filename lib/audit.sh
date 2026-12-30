# SSH access audit for one or more saved servers.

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
  AUDIT_POLICY_UNSAFE=0
  AUDIT_ROOT_LOGIN="${_sag_root:-unknown}"
  if [ "$_sag_pw" = "yes" ] || [ "$_sag_kbd" = "yes" ]; then
    bad "Server still allows SSH without a key."
    AUDIT_POLICY_UNSAFE=1
  else
    ok "Server password login is closed."
  fi
  if [ "$_sag_root" = "no" ]; then
    ok "Root SSH login is closed."
  elif root_login_keys_only "$_sag_root"; then
    warn "Root SSH is open for keys only."
    hint "This keeps provider Web Consoles that sign in as root working, including DigitalOcean."
  else
    bad "Root SSH login is still allowed."
    AUDIT_POLICY_UNSAFE=1
  fi
  return 0
}

offer_fix_audit_holes() {
  _ofah_alias="$1"
  _ofah_user="$(config_value "$_ofah_alias" User)"

  blank
  step "Fix SSH holes"
  hint "The audit found SSH access that is still open."
  hint "Services keep running. This only changes SSH login."

  if [ "$_ofah_user" = "root" ]; then
    warn "This saved connection still logs in as root."
    hint "Create a user with sudo and switch this connection before closing root SSH."
    if ask_yn "Create a user now?" "y"; then
      manage_create_user "$_ofah_alias"
    fi
    return 0
  fi

  if ask_hardening_choices; then
    apply_server_hardening "$_ofah_alias" || true
  fi

  if [ "$(config_value "$_ofah_alias" User)" != "root" ] && root_has_alias_key "$_ofah_alias"; then
    offer_remove_root_key "$_ofah_alias" || true
  fi
}

audit_alias() {
  _aa_alias="$1"
  _aa_offer="${2-yes}"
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

  if [ "$_aa_user" = "root" ]; then
    bad "This saved connection still logs in as root."
    _aa_unsafe=1
  fi
  if ! ensure_remote_sudo "$_aa_alias"; then
    bad "Cannot read server SSH policy without sudo."
    bad "The current login cannot use sudo."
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
    keys="$(grep -Ec '^(ssh-|ecdsa-|sk-)' "$home_dir/.ssh/authorized_keys" 2>/dev/null || true)"
    [ -n "$keys" ] || keys=0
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
        _keys="${10}"
        _rootlogin="${12}"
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
          if [ "$_rootlogin" != "no" ] && ! root_login_keys_only "$_rootlogin"; then
            _bad=1
          fi
        fi
        if [ "$_bad" -eq 1 ]; then
          bad "$_msg"
          _aa_unsafe=1
        elif [ "$_u" = "root" ] && root_login_keys_only "$_rootlogin"; then
          warn "$_msg"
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

  if [ "${AUDIT_ROOT_LOGIN:-unknown}" = "no" ]; then
    if client_test_root_rejected "$_aa_alias"; then
      ok "Direct root login is closed."
    else
      bad "Direct root login still looks possible, or the check was inconclusive."
      _aa_unsafe=1
    fi
  elif root_login_keys_only "${AUDIT_ROOT_LOGIN:-}"; then
    warn "Root SSH is open for keys only."
    hint "DigitalOcean Web Console can keep working. Recovery Console does not need this."
  else
    bad "Direct root login is still allowed by server policy."
    _aa_unsafe=1
  fi

  if [ "$_aa_user" != "root" ] && root_has_alias_key "$_aa_alias"; then
    warn "This computer's key is still in the root account."
    hint "Removing it is the recommended choice after the new sudo login works."
  fi

  packages_audit_status "$_aa_alias"

  blank
  if [ "$_aa_unsafe" -eq 0 ]; then
    if root_login_keys_only "${AUDIT_ROOT_LOGIN:-}"; then
      ok "Audit result: sudo key login works and password SSH is closed. Root SSH stays open for keys only."
    else
      ok "Audit result: sudo key login works, password SSH is closed, root SSH is closed."
    fi
    if [ "${AUDIT_UPDATES_ATTENTION:-0}" -eq 1 ]; then
      warn "Updates or security auto-updates still need attention."
    fi
    return 0
  fi

  bad "Audit result: this server is not fully locked down yet."
  if [ "$_aa_offer" = "yes" ]; then
    offer_fix_audit_holes "$_aa_alias"
    blank
    hint "Checking the server again after the repair offer."
    audit_alias "$_aa_alias" "no" || true
  fi
  return 1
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
