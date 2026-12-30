# Local keys, SSH checks, and login tests.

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

  if ! ensure_known_host "$_ik_host" "$_ik_port"; then
    bad "The key was not copied."
    hint "The server host key was not accepted, so the password was not requested."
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

known_hosts_name() {
  if [ "$2" = "22" ]; then
    printf '%s' "$1"
  else
    printf '[%s]:%s' "$1" "$2"
  fi
}

scan_host_keys() {
  _shk_host="$1"
  _shk_port="$2"
  _shk_out="$3"
  ssh-keyscan -T 8 -p "$_shk_port" "$_shk_host" > "$_shk_out" 2>/dev/null
  [ -s "$_shk_out" ]
}

save_host_keys() {
  _svh_scan="$1"
  ensure_ssh_dir
  touch "${SSH_DIR}/known_hosts"
  cat "$_svh_scan" >> "${SSH_DIR}/known_hosts"
  chmod 600 "${SSH_DIR}/known_hosts"
}

forget_host_keys() {
  _fhk_host="$1"
  _fhk_port="$2"
  ssh-keygen -R "$_fhk_host" >/dev/null 2>&1 || true
  if [ "$_fhk_port" != "22" ]; then
    ssh-keygen -R "[${_fhk_host}]:${_fhk_port}" >/dev/null 2>&1 || true
  fi
}

show_key_fingerprints() {
  _skf_file="$1"
  ssh-keygen -lf "$_skf_file" 2>/dev/null | while IFS= read -r _skf_line; do
    hint "$_skf_line"
  done
}

host_identity_state() {
  _his_host="$1"
  _his_port="$2"
  _his_scan="$3"
  _his_known=""
  _his_match=0
  _his_changed=0

  if ! host_is_known "$_his_host" "$_his_port"; then
    printf 'unknown'
    return 0
  fi

  _his_known="$(mktemp "${TMPDIR:-/tmp}/ssh-setup-known.XXXXXX")"
  ssh-keygen -F "$(known_hosts_name "$_his_host" "$_his_port")" 2>/dev/null | grep -v '^#' > "$_his_known" || true
  if [ ! -s "$_his_known" ]; then
    rm -f "$_his_known"
    printf 'unknown'
    return 0
  fi

  while IFS= read -r _his_line; do
    set -- $_his_line
    [ -n "${2-}" ] && [ -n "${3-}" ] || continue
    _his_type="$2"
    _his_key="$3"
    _his_now="$(awk -v type="$_his_type" '$2 == type { print $3; exit }' "$_his_scan")"
    if [ -z "$_his_now" ]; then
      continue
    fi
    if [ "$_his_now" = "$_his_key" ]; then
      _his_match=1
    else
      _his_changed=1
    fi
  done < "$_his_known"
  rm -f "$_his_known"

  if [ "$_his_changed" -eq 1 ] || [ "$_his_match" -eq 0 ]; then
    printf 'changed'
  else
    printf 'match'
  fi
}

show_changed_host_key() {
  _sch_host="$1"
  _sch_port="$2"
  _sch_scan="$3"
  _sch_known=""

  warn_box \
    "This computer already knows a different SSH identity for ${_sch_host}." \
    "The saved server fingerprint does not match the server that answered now." \
    "This often happens after a VPS rebuild or reinstall." \
    "It can also mean the address now belongs to another machine."
  blank
  hint "Old saved fingerprints:"
  _sch_known="$(mktemp "${TMPDIR:-/tmp}/ssh-setup-known.XXXXXX")"
  ssh-keygen -F "$(known_hosts_name "$_sch_host" "$_sch_port")" 2>/dev/null | grep -v '^#' > "$_sch_known" || true
  if [ -s "$_sch_known" ]; then
    show_key_fingerprints "$_sch_known"
  fi
  rm -f "$_sch_known"
  blank
  hint "Fingerprints from the server now:"
  show_key_fingerprints "$_sch_scan"
}

ensure_known_host() {
  _ekh_host="$1"
  _ekh_port="$2"
  _ekh_scan=""
  _ekh_state=""

  [ -n "$_ekh_port" ] || _ekh_port="22"
  _ekh_scan="$(mktemp "${TMPDIR:-/tmp}/ssh-setup-host.XXXXXX")"
  if ! scan_host_keys "$_ekh_host" "$_ekh_port" "$_ekh_scan"; then
    rm -f "$_ekh_scan"
    bad "Could not read the server host key."
    return 1
  fi

  _ekh_state="$(host_identity_state "$_ekh_host" "$_ekh_port" "$_ekh_scan")"
  case "$_ekh_state" in
    match)
      rm -f "$_ekh_scan"
      return 0
      ;;
    unknown)
      step "First connection to ${_ekh_host}"
      hint "SSH needs you to confirm the server fingerprint before it continues."
      section "Server fingerprints"
      show_key_fingerprints "$_ekh_scan"
      if ! ask_yn "Trust this server and save its host key?" "y"; then
        rm -f "$_ekh_scan"
        warn "Host key was not saved."
        return 1
      fi
      save_host_keys "$_ekh_scan"
      rm -f "$_ekh_scan"
      ok "Host key saved."
      return 0
      ;;
    changed)
      show_changed_host_key "$_ekh_host" "$_ekh_port" "$_ekh_scan"
      blank
      hint "Replace the saved host key only if this is your server after a rebuild or reinstall."
      if ! ask_yn "Replace the saved host key for ${_ekh_host} and continue?" "n"; then
        rm -f "$_ekh_scan"
        warn "The old host key was kept. Setup stopped."
        return 1
      fi
      forget_host_keys "$_ekh_host" "$_ekh_port"
      save_host_keys "$_ekh_scan"
      rm -f "$_ekh_scan"
      ok "Saved the new host key for ${_ekh_host}."
      return 0
      ;;
  esac

  rm -f "$_ekh_scan"
  bad "Could not check the server host key."
  return 1
}

confirm_new_host_key() {
  _cnh_alias="$1"
  _cnh_host="$(config_value "$_cnh_alias" HostName)"
  _cnh_port="$(config_value "$_cnh_alias" Port)"
  [ -n "$_cnh_host" ] || return 1
  [ -n "$_cnh_port" ] || _cnh_port="22"
  ensure_known_host "$_cnh_host" "$_cnh_port"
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
    bad "Key login failed: this computer has a different saved identity for this server."
    hint "This often happens after a VPS rebuild. Confirm the new fingerprint before replacing the saved host key."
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

client_ssh_as_user() {
  _csu_alias="$1"
  _csu_user="$2"
  shift 2
  _csu_host="$(config_value "$_csu_alias" HostName)"
  _csu_port="$(config_value "$_csu_alias" Port)"
  _csu_key="$(expand_identity_path "$(config_value "$_csu_alias" IdentityFile)")"
  [ -n "$_csu_port" ] || _csu_port="22"
  [ -n "$_csu_key" ] || _csu_key="${SSH_DIR}/${_csu_alias}_key"

  if ssh -o BatchMode=yes -o ConnectTimeout=10 -o IdentitiesOnly=yes -i "$_csu_key" -p "$_csu_port" "${_csu_user}@${_csu_host}" "$@" >/dev/null 2>&1; then
    return 0
  fi
  unlock_key_file "$_csu_key" || return 1
  ssh -o BatchMode=yes -o ConnectTimeout=10 -o IdentitiesOnly=yes -i "$_csu_key" -p "$_csu_port" "${_csu_user}@${_csu_host}" "$@" >/dev/null 2>&1 || return 1
}

remote_user_sudo_password_ok() {
  _rusp_alias="$1"
  _rusp_user="$2"
  _rusp_pass="$3"
  _rusp_host="$(config_value "$_rusp_alias" HostName)"
  _rusp_port="$(config_value "$_rusp_alias" Port)"
  _rusp_key="$(expand_identity_path "$(config_value "$_rusp_alias" IdentityFile)")"
  [ -n "$_rusp_port" ] || _rusp_port="22"
  [ -n "$_rusp_key" ] || _rusp_key="${SSH_DIR}/${_rusp_alias}_key"

  printf '%s\n' "$_rusp_pass" | ssh -o ConnectTimeout=10 -o IdentitiesOnly=yes -i "$_rusp_key" -p "$_rusp_port" "${_rusp_user}@${_rusp_host}" "sudo -S -p '' true" >/dev/null 2>&1
}

ask_sudo_retry() {
  while :; do
    blank
    hint "If you mistyped the password, try again."
    menu_item 1 "Try the sudo password again" default
    menu_back
    ask "Select" "1"
    if is_back "$REPLY"; then
      cancelled
      return 1
    fi
    if [ "$REPLY" = "1" ]; then
      return 0
    fi
    warn "Unknown option."
  done
}

remote_user_can_sudo() {
  _rucs_alias="$1"
  _rucs_user="$2"
  _rucs_known="${3-}"

  if [ "$_rucs_user" = "root" ]; then
    return 0
  fi

  info "Checking sudo for ${_rucs_user}..."
  if client_ssh_as_user "$_rucs_alias" "$_rucs_user" "sudo -n true"; then
    REMOTE_SUDO_PASS=""
    ok "Sudo works for ${_rucs_user}."
    return 0
  fi

  if [ -n "$_rucs_known" ] && remote_user_sudo_password_ok "$_rucs_alias" "$_rucs_user" "$_rucs_known"; then
    REMOTE_SUDO_PASS="$_rucs_known"
    ok "Sudo works for ${_rucs_user}."
    return 0
  fi

  if [ -n "$REMOTE_SUDO_PASS" ]; then
    if remote_user_sudo_password_ok "$_rucs_alias" "$_rucs_user" "$REMOTE_SUDO_PASS"; then
      ok "Sudo works for ${_rucs_user}."
      return 0
    fi
    REMOTE_SUDO_PASS=""
  fi

  while :; do
    step "Sudo password"
    hint "This saved connection should stay on a user who can use sudo."
    hint "Enter the sudo password for ${_rucs_user}. It is not stored."
    ask_secret "Sudo password"
    REMOTE_SUDO_PASS="$REPLY"
    if [ -z "$REMOTE_SUDO_PASS" ]; then
      warn "Sudo password is required."
      continue
    fi
    if remote_user_sudo_password_ok "$_rucs_alias" "$_rucs_user" "$REMOTE_SUDO_PASS"; then
      ok "Sudo works for ${_rucs_user}."
      return 0
    fi
    REMOTE_SUDO_PASS=""
    bad "Sudo failed for ${_rucs_user}."
    hint "A user without sudo cannot close password login, reload SSH, or run a full audit."
    ask_sudo_retry || return 1
  done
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
    hint "To copy that server's public key, go back and choose Show a public key I already created."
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

key_choice_label() {
  _kcl_key="$1"
  _kcl_path="$(display_home_path "$_kcl_key")"
  _kcl_aliases=""
  _kcl_first=""
  for _kcl_alias in $(aliases_using_identity "$_kcl_key"); do
    if [ -z "$_kcl_first" ]; then
      _kcl_first="$_kcl_alias"
    fi
    if [ -n "$_kcl_aliases" ]; then
      _kcl_aliases="${_kcl_aliases}, ${_kcl_alias}"
    else
      _kcl_aliases="$_kcl_alias"
    fi
  done
  if [ -z "$_kcl_aliases" ]; then
    printf '%s  (not saved as a server)' "$_kcl_path"
    return 0
  fi
  _kcl_login="$(alias_login "$_kcl_first")"
  _kcl_desc="$(alias_description_label "$_kcl_first")"
  if [ "$_kcl_desc" = "-" ]; then
    printf '%s  (%s  %s)' "$_kcl_path" "$_kcl_aliases" "$_kcl_login"
  else
    printf '%s  (%s  %s  %s)' "$_kcl_path" "$_kcl_aliases" "$_kcl_login" "$_kcl_desc"
  fi
}

pick_private_key() {
  _ppk_count=0
  for _ppk_file in $(list_private_keys); do
    _ppk_count=$((_ppk_count + 1))
    eval "_ppk_item_${_ppk_count}=\$_ppk_file"
    menu_item "$_ppk_count" "$(key_choice_label "$_ppk_file")"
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

rename_private_key() {
  _rpk_old="$1"
  _rpk_dir="$(dirname "$_rpk_old")"
  _rpk_base="$(basename "$_rpk_old")"
  _rpk_aliases="$(aliases_using_identity "$_rpk_old" | tr '\n' ' ')"

  step "Rename key file"
  kv "Current file" "$(display_home_path "$_rpk_old")"
  if [ -n "$_rpk_aliases" ]; then
    kv "Used by" "$_rpk_aliases"
    hint "Saved aliases will keep working. Their IdentityFile paths will be updated."
  else
    hint "This key is not used by a saved server."
  fi
  hint "Type 0 to go back."
  ask "New file name" "$_rpk_base"
  is_back "$REPLY" && { cancelled; return 1; }
  _rpk_new_base="$REPLY"
  valid_key_filename "$_rpk_new_base" || { warn "Use a file name with letters, digits, dot, _ or -."; return 1; }
  if [ "$_rpk_new_base" = "$_rpk_base" ]; then
    hint "The file name is unchanged."
    return 0
  fi

  _rpk_new="${_rpk_dir}/${_rpk_new_base}"
  if [ -e "$_rpk_new" ] || [ -e "${_rpk_new}.pub" ]; then
    bad "A key with that name already exists. Existing keys are never overwritten."
    return 1
  fi

  if have_cmd ssh-add; then
    ssh-add -d "$_rpk_old" >/dev/null 2>&1 || true
  fi
  mv "$_rpk_old" "$_rpk_new"
  chmod 600 "$_rpk_new"
  if [ -f "${_rpk_old}.pub" ]; then
    mv "${_rpk_old}.pub" "${_rpk_new}.pub"
    chmod 644 "${_rpk_new}.pub"
  fi
  replace_identity_path "$_rpk_old" "$_rpk_new"
  PICKED_KEY="$_rpk_new"
  ok "Renamed key file to $(display_home_path "$_rpk_new")."
  if [ -n "$_rpk_aliases" ]; then
    ok "Updated saved aliases: ${_rpk_aliases}"
  fi
  return 0
}

copy_private_key_clipboard() {
  _cpk_key="$1"
  [ -f "$_cpk_key" ] || { warn "Key file not found."; return 1; }

  warn_box \
    "This copies the PRIVATE key." \
    "Anyone with this key can sign in to servers that accept it." \
    "Clipboard history and other apps may keep a copy."
  if ! ask_yn "Copy the private key to the clipboard?" "n"; then
    cancelled
    return 0
  fi
  if copy_file_to_clipboard "$_cpk_key"; then
    ok "The private key is copied to the clipboard."
    warn "Paste it only where you intend to store this key. Clear the clipboard afterwards."
  else
    bad "Clipboard copy is not available."
    hint "The private key was not printed."
  fi
  return 0
}

manage_one_key() {
  _mok_key="$1"
  while :; do
    page "Manage key" "$(display_home_path "$_mok_key")"
    show_menu_error
    menu_item 1 "Rename this key file" default
    menu_item 2 "Copy the private key to the clipboard"
    menu_back
    menu_help
    ask "Select" "1"
    case "$REPLY" in
      1)
        rename_private_key "$_mok_key" || true
        [ -n "${PICKED_KEY-}" ] && [ -f "$PICKED_KEY" ] && _mok_key="$PICKED_KEY"
        pause
        ;;
      2)
        copy_private_key_clipboard "$_mok_key" || true
        pause
        ;;
      0) UI_READY_CLEAR=1; return 0 ;;
      *) unknown ;;
    esac
  done
}

client_manage_keys() {
  while :; do
    page "Manage local keys" "Rename a key file, or copy a private key to the clipboard."
    show_menu_error
    hint "Pick a key. Type 0 to go back."
    blank
    pick_private_key || return 0
    manage_one_key "$PICKED_KEY"
  done
}
