#!/usr/bin/env bash
# ssh-setup — numbered-menu wizard for SSH keys, Host aliases, and server hardening.
# Compatible with bash 3.2+ (macOS default) and typical Linux servers.
# No extra TUI libraries required.

set -eu

SCRIPT_NAME="ssh-setup"
SSH_DIR="${HOME}/.ssh"
SSH_CONFIG="${SSH_DIR}/config"
HARDENING_DROPIN="/etc/ssh/sshd_config.d/99-hardening.conf"
SSHD_CONFIG="/etc/ssh/sshd_config"

CHALLENGE1_PASSED=0
CHALLENGE_CODE=""
TARGET_USER=""
TARGET_ALIAS=""
HARDENING_APPLIED=0

# ---------------------------------------------------------------------------
# UI helpers
# ---------------------------------------------------------------------------

say() {
  printf '%s\n' "$*"
}

blank() {
  printf '\n'
}

pause() {
  blank
  printf 'Press Enter to continue...'
  # shellcheck disable=SC2034
  IFS= read -r _pause_unused || true
}

ask() {
  _ask_prompt="$1"
  _ask_default="${2-}"
  if [ -n "$_ask_default" ]; then
    printf '%s [%s]: ' "$_ask_prompt" "$_ask_default"
  else
    printf '%s: ' "$_ask_prompt"
  fi
  IFS= read -r _ask_value || true
  if [ -z "$_ask_value" ] && [ -n "$_ask_default" ]; then
    _ask_value="$_ask_default"
  fi
  REPLY="$_ask_value"
}

hint() {
  say "$*"
}

step() {
  blank
  say "---- $* ----"
}

pick_alias() {
  _pick_prompt="$1"
  _pick_count=0
  _pick_aliases="$(list_aliases)"
  [ -n "$_pick_aliases" ] || return 1

  for _pick_alias in $_pick_aliases; do
    _pick_count=$((_pick_count + 1))
    eval "_pick_item_${_pick_count}=\$_pick_alias"
    say "${_pick_count}. ${_pick_alias}  $(config_value "$_pick_alias" User)@$(config_value "$_pick_alias" HostName)"
  done

  ask "$_pick_prompt" "1"
  case "$REPLY" in
    ''|*[!0-9]*)
      if alias_exists "$REPLY"; then
        PICKED_ALIAS="$REPLY"
        return 0
      fi
      say "Unknown server."
      return 1
      ;;
  esac

  if [ "$REPLY" -ge 1 ] && [ "$REPLY" -le "$_pick_count" ]; then
    eval "PICKED_ALIAS=\$_pick_item_${REPLY}"
    return 0
  fi
  say "Unknown server."
  return 1
}

ask_secret() {
  _ask_prompt="$1"
  printf '%s: ' "$_ask_prompt"
  IFS= read -r -s REPLY || true
  printf '\n'
}

ask_yn() {
  _yn_prompt="$1"
  _yn_default="${2:-y}"
  while :; do
    if [ "$_yn_default" = "y" ]; then
      printf '%s [Y/n]: ' "$_yn_prompt"
    else
      printf '%s [y/N]: ' "$_yn_prompt"
    fi
    IFS= read -r _yn_value || true
    if [ -z "$_yn_value" ]; then
      _yn_value="$_yn_default"
    fi
    case "$_yn_value" in
      y|Y|yes|YES) return 0 ;;
      n|N|no|NO) return 1 ;;
    esac
    say "Please answer y or n."
  done
}

banner() {
  blank
  say "========================================"
  say "  $SCRIPT_NAME"
  say "========================================"
}

die() {
  say "Error: $*"
  exit 1
}

need_cmd() {
  command -v "$1" >/dev/null 2>&1 || die "Required command not found: $1"
}

have_cmd() {
  command -v "$1" >/dev/null 2>&1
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
  blank
  say "Copy this PUBLIC key. It is one long line:"
  blank
  say "$_spk_key"
  blank
  say "Do not copy the private key. The private key stays on this computer."
  if copy_to_clipboard "$_spk_key"; then
    say "The public key is also copied to the clipboard."
  else
    say "Select the line above with the mouse and copy it."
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

  _tmp="${SSH_CONFIG}.ssh-setup.tmp"
  if alias_exists "$_wa_alias"; then
    awk -v alias="$_wa_alias" '
      $1 == "Host" {
        inblock = 0
        for (i = 2; i <= NF; i++) if ($i == alias) inblock = 1
        if (inblock) next
      }
      inblock && $1 ~ /^(Host|Match)$/ { inblock = 0 }
      inblock { next }
      { print }
    ' "$SSH_CONFIG" > "$_tmp"
    mv "$_tmp" "$SSH_CONFIG"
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
  write_alias_block "$_uu_alias" "$_uu_host" "$_uu_user" "$_uu_port" "$_uu_identity" "$_uu_alias"
}

show_alias_block() {
  _sa_alias="$1"
  say "Host ${_sa_alias}"
  say "    HostName $(config_value "$_sa_alias" HostName)"
  say "    User $(config_value "$_sa_alias" User)"
  say "    Port $(config_value "$_sa_alias" Port)"
  say "    IdentityFile $(config_value "$_sa_alias" IdentityFile)"
  say "    IdentitiesOnly yes"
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
# Client flows
# ---------------------------------------------------------------------------

client_generate_key() {
  _gk_alias="$1"
  _gk_passphrase="$2"
  _gk_key="${SSH_DIR}/${_gk_alias}_key"

  if [ -e "$_gk_key" ] || [ -e "${_gk_key}.pub" ]; then
    say "Key already exists: ${_gk_key}"
    say "Refusing to overwrite. Choose another Host alias."
    return 1
  fi

  ensure_ssh_dir
  if [ "$_gk_passphrase" = "yes" ]; then
    say "ssh-keygen will ask for a passphrase. Empty is allowed but not recommended."
    ssh-keygen -t ed25519 -C "${USER:-user}-$(hostname)-${_gk_alias}" -f "$_gk_key"
  else
    ssh-keygen -t ed25519 -C "${USER:-user}-$(hostname)-${_gk_alias}" -f "$_gk_key" -N ""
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
  _ik_pub="$5"

  blank
  say "Install the public key on the server"
  hint "Press Enter to use the recommended option."
  say "1. Copy automatically. You type the server password once."
  say "2. I will paste the key later in this program on the server"
  say "3. Other ways"
  say "0. Back"
  ask "Select" "1"
  case "$REPLY" in
    1)
      need_cmd ssh-copy-id
      say "The server will ask for the login password of ${_ik_user}."
      say "If you just created ${_ik_user} on the server, type that new password."
      say "This program does not store the password."
      if ssh-copy-id -i "${SSH_DIR}/${_ik_alias}_key.pub" -p "$_ik_port" "${_ik_user}@${_ik_host}"; then
        say "Public key installed."
        return 0
      fi
      say "Automatic copy failed. Choose another way."
      return 1
      ;;
    2)
      blank
      say "On the server, start this same program and choose Remote server."
      say "When it asks for the public key, paste this one line:"
      blank
      say "$_ik_pub"
      blank
      hint "A public key starts with ssh-ed25519. Never paste the private key."
      ask_yn "Is the public key installed on the server now?" "y" || return 1
      return 0
      ;;
    3)
      blank
      say "Public key, safe to copy:"
      say "$_ik_pub"
      say "Install it for user ${_ik_user} on the server, then come back here."
      ask_yn "Is the public key installed on the server now?" "n" || return 1
      return 0
      ;;
    0) return 1 ;;
    *) say "Unknown option."; return 1 ;;
  esac
}

unlock_alias_key() {
  _uk_alias="$1"
  _uk_key="$(expand_identity_path "$(config_value "$_uk_alias" IdentityFile)")"
  [ -n "$_uk_key" ] || _uk_key="${SSH_DIR}/${_uk_alias}_key"
  [ -f "$_uk_key" ] || return 1
  say "The key is locked. Enter the key passphrase to unlock it."
  ssh-add "$_uk_key"
}

client_ssh() {
  _cs_alias="$1"
  shift
  if ssh -o BatchMode=yes -o ConnectTimeout=10 "$_cs_alias" "$@" >/dev/null 2>&1; then
    return 0
  fi
  unlock_alias_key "$_cs_alias" || return 1
  ssh -o BatchMode=yes -o ConnectTimeout=10 "$_cs_alias" "$@" >/dev/null 2>&1
}

client_ssh_output() {
  _cso_alias="$1"
  shift
  _cso_out="$(ssh -o BatchMode=yes -o ConnectTimeout=10 "$_cso_alias" "$@" 2>/dev/null || true)"
  if [ -n "$_cso_out" ]; then
    printf '%s' "$_cso_out"
    return 0
  fi
  unlock_alias_key "$_cso_alias" || return 1
  ssh -o BatchMode=yes -o ConnectTimeout=10 "$_cso_alias" "$@" 2>/dev/null
}

client_test_key() {
  _tk_alias="$1"

  blank
  say "Checking key login to ${_tk_alias}..."
  hint "This program does the check. You do not need to type SSH commands."

  if client_ssh "$_tk_alias" "echo key-login-ok"; then
    say "Key login works."
    return 0
  fi

  say "Key login failed."
  say "Password login is still available. Do not turn passwords off yet."
  return 1
}

client_test_password_rejected() {
  _tp_alias="$1"
  _tp_out="$(ssh -v -o PreferredAuthentications=password -o PubkeyAuthentication=no -o BatchMode=yes -o ConnectTimeout=10 "$_tp_alias" "true" 2>&1 || true)"
  if printf '%s' "$_tp_out" | grep -q 'Permission denied (publickey)'; then
    return 0
  fi
  if printf '%s' "$_tp_out" | grep -qi 'Authentications that can continue:.*password'; then
    return 1
  fi
  printf '%s' "$_tp_out" | grep -q 'Permission denied (publickey)'
}

client_setup_new_host() {
  need_cmd ssh-keygen
  need_cmd ssh

  blank
  say "Set up a new server connection"
  hint "Press Enter to keep the value in [brackets]."
  ask "Short name for this server" "my_server"
  _alias="$REPLY"
  valid_alias "$_alias" || { say "Use letters, digits, dot, _ or -."; return 0; }
  if alias_exists "$_alias"; then
    say "This name is already saved."
    ask_yn "Replace the existing saved connection?" "n" || return 0
  fi

  ask "Server IP or hostname" ""
  _host="$REPLY"
  [ -n "$_host" ] || { say "Server IP or hostname is required."; return 0; }

  ask "Port" "22"
  _port="$REPLY"
  hint "If the server program created a user, for example test_user, type that name here."
  ask "Login user on the server" "root"
  _user="$REPLY"
  ask "Description" "$_alias"
  _desc="$REPLY"

  if ask_yn "Protect the private key with a passphrase?" "y"; then
    _pass="yes"
  else
    _pass="no"
  fi

  client_generate_key "$_alias" "$_pass" || return 0

  blank
  say "Key created."
  say "The private key stays on this computer and is never shown."
  show_public_key "$PUBKEY"
  hint "If the server later asks for a public key, paste this same line there."

  while :; do
    if client_install_key "$_alias" "$_host" "$_user" "$_port" "$PUBKEY"; then
      break
    fi
    ask_yn "Try another way to install the key?" "y" || return 0
  done

  write_alias_block "$_alias" "$_host" "$_user" "$_port" "$KEY_PATH" "$_desc"
  blank
  say "Saved connection ${_alias}."

  if ! client_test_key "$_alias"; then
    pause
    return 0
  fi

  blank
  say "This computer can already log in with the key."
  say "Next:"
  say "  1. Leave this program as is."
  say "  2. On the server, start this same program."
  say "  3. Choose Remote server, then Quick harden."
  say "  4. Keep the server window open until this program finishes the checks."
  pause
}

client_show_hosts() {
  blank
  say "Saved servers"
  _found=0
  for _alias in $(list_aliases); do
    _found=1
    say "${_alias}  $(config_value "$_alias" User)@$(config_value "$_alias" HostName):$(config_value "$_alias" Port)"
  done
  [ "$_found" -eq 1 ] || say "No servers saved yet."
  pause
}

client_show_pubkey() {
  blank
  say "Show the public key to copy"
  hint "Use this when the server program asks you to paste a public key."
  pick_alias "Server number" || { say "No saved servers yet. First choose Set up a new server connection."; pause; return 0; }
  _alias="$PICKED_ALIAS"
  _pub="$(alias_pubkey "$_alias" || true)"
  if [ -z "$_pub" ]; then
    say "Public key file not found for ${_alias}."
    pause
    return 0
  fi
  say "Server: ${_alias}"
  say "Login user: $(config_value "$_alias" User)"
  say "IP: $(config_value "$_alias" HostName)"
  show_public_key "$_pub"
  blank
  say "Now go back to the server window and paste this public key there."
  pause
}

client_edit_host() {
  blank
  say "Edit a saved server"
  pick_alias "Server number" || { pause; return 0; }
  _alias="$PICKED_ALIAS"

  show_alias_block "$_alias"
  blank
  ask "HostName" "$(config_value "$_alias" HostName)"
  _host="$REPLY"
  ask "User" "$(config_value "$_alias" User)"
  _user="$REPLY"
  ask "Port" "$(config_value "$_alias" Port)"
  _port="$REPLY"
  ask "IdentityFile" "$(config_value "$_alias" IdentityFile)"
  _identity="$REPLY"

  write_alias_block "$_alias" "$_host" "$_user" "$_port" "$_identity" "$_alias"
  say "Updated Host ${_alias}."

  if ask_yn "Test key login now?" "y"; then
    client_test_key "$_alias" || true
  fi
  pause
}

client_remove_host() {
  blank
  say "Remove host and local keys"
  say "This deletes the Host alias and the matching local key files."
  say "The public key on the server is not removed."

  _aliases="$(list_aliases)"
  if [ -n "$_aliases" ]; then
    pick_alias "Server number" || { pause; return 0; }
    _alias="$PICKED_ALIAS"
  else
    say "No saved servers. You can still remove leftover key files."
    ask "Short name to remove" ""
    _alias="$REPLY"
    valid_alias "$_alias" || { say "Invalid name."; pause; return 0; }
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
    say "Unknown alias and no matching key files."
    pause
    return 0
  else
    say "No Host alias found. Leftover key files exist:"
  fi

  if [ -z "$_identity" ]; then
    _identity="$_managed_key"
  fi

  blank
  say "Will remove:"
  if alias_exists "$_alias"; then
    say "  Host ${_alias} from ${SSH_CONFIG}"
  fi
  if [ -e "$_identity" ] || [ -e "${_identity}.pub" ]; then
    if identity_used_by_other_alias "$_alias" "$_identity"; then
      say "  Key files kept: ${_identity} is used by another alias"
      _delete_keys=0
    else
      say "  ${_identity}"
      say "  ${_identity}.pub"
      _delete_keys=1
    fi
  else
    say "  No local key files found for this alias"
    _delete_keys=0
  fi
  if [ "$_managed_key" != "$_identity" ]; then
    if [ -e "$_managed_key" ] || [ -e "${_managed_key}.pub" ]; then
      say "  ${_managed_key}"
      say "  ${_managed_key}.pub"
      _delete_managed=1
    else
      _delete_managed=0
    fi
  else
    _delete_managed=0
  fi

  blank
  ask_yn "Delete this host and its local keys?" "n" || { say "Cancelled."; pause; return 0; }

  if alias_exists "$_alias"; then
    remove_alias_block "$_alias"
    say "Removed Host ${_alias}."
  fi

  if [ "${_delete_keys:-0}" -eq 1 ]; then
    if have_cmd ssh-add && [ -f "$_identity" ]; then
      ssh-add -d "$_identity" >/dev/null 2>&1 || true
    fi
    rm -f "$_identity" "${_identity}.pub"
    say "Removed key files for ${_alias}."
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
    say "Removed matching known_hosts entries for ${_host}."
  fi

  blank
  say "You can set up ${_alias} again from Set up a new server connection."
  say "If you create a new key, install the new public key on the server."
  pause
}

client_get_challenge_code() {
  blank
  say "Get the server check code"
  hint "Do this while the server program is waiting for the code."
  pick_alias "Server number" || { say "No saved servers yet."; pause; return 0; }
  _alias="$PICKED_ALIAS"

  say "Connecting to ${_alias} and reading the check code..."
  _code="$(client_ssh_output "$_alias" "cat ~/.ssh-setup-challenge" || true)"
  _code="$(printf '%s' "$_code" | tr -d '\r' | awk 'NF { print; exit }')"

  if [ -z "$_code" ]; then
    say "No check code found."
    say "On the server, start Quick harden and wait at the check-code question."
    say "Then come back here and try again."
    pause
    return 0
  fi

  blank
  say "Key login works."
  say "Your check code is:"
  blank
  say "  ${_code}"
  blank
  say "Type this code in the server program. Do not type any other commands."
  pause
}

client_verify_hardening() {
  blank
  say "Check that password login is off"
  hint "This program runs the checks. You do not need to type SSH commands."
  pick_alias "Server number" || { say "No saved servers yet."; pause; return 0; }
  _alias="$PICKED_ALIAS"

  if client_test_key "$_alias"; then
    say "Key login still works."
  else
    say "Key login failed. Keep the original server session open."
    pause
    return 0
  fi

  if client_test_password_rejected "$_alias"; then
    say "Password login is rejected."
  else
    say "Password login still looks possible. Do not close the server session."
  fi

  _host="$(config_value "$_alias" HostName)"
  _port="$(config_value "$_alias" Port)"
  _root_out="$(ssh -v -o BatchMode=yes -o ConnectTimeout=10 -p "$_port" "root@${_host}" "true" 2>&1 || true)"
  if printf '%s' "$_root_out" | grep -Eq 'Permission denied|Connection closed'; then
    say "Direct root login is rejected or closed."
  else
    say "Direct root login still looks possible, or the check was inconclusive."
    say "Keep the server session open."
  fi

  blank
  say "If all three checks passed, go back to the server program and press Enter."
  pause
}

client_menu() {
  while :; do
    banner
    say "This computer"
    hint "Press Enter to choose the first option."
    say "1. Set up a new server connection"
    say "2. Show public key to copy"
    say "3. Get the server check code"
    say "4. Check that password login is off"
    say "5. Show saved servers"
    say "6. Edit a saved server"
    say "7. Remove a server and its keys"
    say "0. Back"
    ask "Select" "1"
    case "$REPLY" in
      1) client_setup_new_host ;;
      2) client_show_pubkey ;;
      3) client_get_challenge_code ;;
      4) client_verify_hardening ;;
      5) client_show_hosts ;;
      6) client_edit_host ;;
      7) client_remove_host ;;
      0) return 0 ;;
      *) say "Unknown option." ;;
    esac
  done
}

# ---------------------------------------------------------------------------
# Server helpers
# ---------------------------------------------------------------------------

require_server_root() {
  if is_root; then
    return 0
  fi
  if have_cmd sudo; then
    say "Server setup needs root. Re-running with sudo..."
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
  say "Detected service: ${_svc}"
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

user_has_authorized_keys() {
  _uhk_user="$1"
  _uhk_home="$(user_home "$_uhk_user")"
  _uhk_file="${_uhk_home}/.ssh/authorized_keys"
  [ -f "$_uhk_file" ] || return 1
  grep -Eq '^(ssh-|ecdsa-|sk-)' "$_uhk_file"
}

read_pubkey() {
  blank
  say "Now paste the PUBLIC key from YOUR computer."
  say "Do not create a key on the server. The key is created on the computer."
  blank
  say "On your computer, do this:"
  say "  1. Open this same program."
  say "  2. Choose: This computer"
  say "  3. If this server is not saved yet:"
  say "       Choose: Set up a new server connection"
  say "       Short name: any name, for example test_server"
  say "       IP: the IP of THIS server"
  say "       Login user: ${TARGET_USER}"
  say "       Password: the password you just created for ${TARGET_USER}"
  say "  4. If this server is already saved:"
  say "       Choose: Show public key to copy"
  say "       Select this server"
  say "       If the saved login user is not ${TARGET_USER}, edit the saved server first"
  say "  5. Copy the long line that starts with ssh-ed25519"
  say "  6. Come back to THIS server window"
  say "  7. Paste that line below and press Enter"
  blank
  say "The public key looks like this:"
  say "  ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIExamplePublicKeyData user@host"
  say "Do not paste the private key, the fingerprint, or the picture of the key."
  blank
  ask "Public key" ""
  PUBKEY="$REPLY"
  valid_pubkey "$PUBKEY" || { say "That does not look like a public key. Copy the line that starts with ssh-ed25519."; return 1; }
  return 0
}

create_or_select_user() {
  _csu_current="${SUDO_USER:-}"
  if [ -z "$_csu_current" ] && ! is_root; then
    _csu_current="$(id -un)"
  fi

  blank
  say "Who should log in after setup?"
  hint "Press Enter to keep the recommended choice."

  if [ -n "$_csu_current" ] && [ "$_csu_current" != "root" ] && id "$_csu_current" >/dev/null 2>&1; then
    say "1. Use the current user: ${_csu_current}"
    say "2. Create a new user"
    say "3. Choose another existing user"
    ask "Select" "1"
    case "$REPLY" in
      1)
        TARGET_USER="$_csu_current"
        say "Using user ${TARGET_USER}."
        return 0
        ;;
      3)
        ask "Login user" "$_csu_current"
        TARGET_USER="$REPLY"
        id "$TARGET_USER" >/dev/null 2>&1 || { say "Unknown user."; return 1; }
        return 0
        ;;
      2) ;;
      *) say "Unknown option."; return 1 ;;
    esac
  else
    say "1. Create a new user"
    say "2. Choose an existing user"
    ask "Select" "1"
    case "$REPLY" in
      2)
        ask "Login user" "${_csu_current:-root}"
        TARGET_USER="$REPLY"
        id "$TARGET_USER" >/dev/null 2>&1 || { say "Unknown user."; return 1; }
        return 0
        ;;
      1) ;;
      *) say "Unknown option."; return 1 ;;
    esac
  fi

  while :; do
      ask "New login name" "deploy"
      _login="$REPLY"
      if ! valid_login "$_login"; then
        say "Use a Unix name: lowercase, digits, _ or -, not root."
        continue
      fi
      if id "$_login" >/dev/null 2>&1; then
        say "User ${_login} already exists."
        if ask_yn "Use the existing user?" "y"; then
          TARGET_USER="$_login"
          return 0
        fi
        continue
      fi

      while :; do
        ask_secret "Password"
        _pw1="$REPLY"
        ask_secret "Confirm password"
        _pw2="$REPLY"
        if [ -z "$_pw1" ]; then
          say "Password is required for sudo and console login."
          continue
        fi
        if [ "$_pw1" != "$_pw2" ]; then
          say "Passwords do not match."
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
      blank
      say "Created user: ${_login}"
      say "Remember these details. You will type them on your computer:"
      say "  Login user: ${_login}"
      say "  Password: the password you just entered"
      say "This password is for sudo, the server console, and the first key copy."
      say "After setup, SSH will accept only the key."
      return 0
    done
}

server_install_key_step() {
  [ -n "$TARGET_USER" ] || { say "Choose a target user first."; return 1; }

  if user_has_authorized_keys "$TARGET_USER"; then
    blank
    say "User ${TARGET_USER} already has an SSH key installed."
    hint "If you already copied the key from your computer, press Enter."
    say "1. Keep the current key and continue"
    say "2. Paste another public key"
    ask "Select" "1"
    case "$REPLY" in
      1)
        say "Keeping the installed key."
        return 0
        ;;
      2) ;;
      *) say "Unknown option."; return 1 ;;
    esac
  fi

  read_pubkey || return 1
  install_authorized_key "$TARGET_USER" "$PUBKEY"
  say "Public key installed for ${TARGET_USER}."
  return 0
}

server_challenge1() {
  blank
  say "Prove that key login works"
  hint "Keep this server window open."
  [ -n "$TARGET_USER" ] || { say "Choose a target user first."; return 1; }

  CHALLENGE_CODE="$(random_code)"
  _ch_home="$(user_home "$TARGET_USER")"
  _ch_file="${_ch_home}/.ssh-setup-challenge"
  printf '%s\n' "$CHALLENGE_CODE" > "$_ch_file"
  chown "${TARGET_USER}:${TARGET_USER}" "$_ch_file" 2>/dev/null || chown "$TARGET_USER" "$_ch_file"
  chmod 600 "$_ch_file"

  blank
  say "On YOUR computer, in this same program:"
  say "  1. Choose This computer"
  say "  2. Choose Get the server check code"
  say "  3. Type the code shown there into this window"
  say "A plain yes is not accepted."
  while :; do
    blank
    ask "Enter the check code" ""
    if [ "$REPLY" = "$CHALLENGE_CODE" ]; then
      rm -f "$_ch_file"
      CHALLENGE1_PASSED=1
      say "Check code accepted. Key login is proven."
      return 0
    fi
    say "That code is not correct."
    if ! ask_yn "Try again?" "y"; then
      rm -f "$_ch_file"
      CHALLENGE1_PASSED=0
      return 1
    fi
  done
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
    say "Wrote ${HARDENING_DROPIN}"
  else
    _bak="${SSHD_CONFIG}.bak.ssh-setup.$(date +%Y%m%d%H%M%S)"
    cp "$SSHD_CONFIG" "$_bak"
    say "No sshd_config.d Include found. Backup: ${_bak}"
    mkdir -p /etc/ssh/sshd_config.d
    printf '%s\n' "$_content" > "$HARDENING_DROPIN"
    chmod 644 "$HARDENING_DROPIN"
    printf '\nInclude /etc/ssh/sshd_config.d/*.conf\n' >> "$SSHD_CONFIG"
    say "Added Include and wrote ${HARDENING_DROPIN}"
  fi
}

server_apply_hardening() {
  if [ "$CHALLENGE1_PASSED" -ne 1 ]; then
    say "Hardening is locked until Challenge 1 passes."
    return 1
  fi

  blank
  say "Turn off password and root login"
  say "After this, SSH will accept only a key."
  say "Keep this window open until the computer check finishes."
  ask_yn "Turn off password and root login now?" "y" || return 1

  write_hardening_config
  if ! sshd -t; then
    say "sshd -t failed. Not reloading."
    return 1
  fi
  say "sshd -t: syntax ok"
  reload_ssh_service
  HARDENING_APPLIED=1
  say "SSH service reloaded. Current session should stay open."
  return 0
}

server_challenge2() {
  blank
  say "Final check from your computer"
  hint "Keep this server window open."
  say "On YOUR computer, in this same program:"
  say "  1. Choose This computer"
  say "  2. Choose Check that password login is off"
  say "  3. Come back here when that check finishes"
  blank
  say "Current server SSH settings:"
  sshd -T 2>/dev/null | grep -Ei '^(passwordauthentication|permitrootlogin|pubkeyauthentication|kbdinteractiveauthentication) ' || true
  blank
  ask_yn "Did the computer check say that key login works and password login is off?" "n" || {
    say "Keep this session open."
    say "To undo protection, delete ${HARDENING_DROPIN}, then reload SSH from this program if needed."
    return 1
  }
  say "Setup finished. You may close this server session."
  return 0
}

server_audit() {
  blank
  say "Audit current SSH access"
  say "Reload unit: $(detect_ssh_service)"
  if [ -f "$HARDENING_DROPIN" ]; then
    say "Drop-in 99-hardening.conf: present"
  else
    say "Drop-in 99-hardening.conf: absent"
  fi
  if have_cmd sshd; then
    sshd -T 2>/dev/null | grep -Ei '^(passwordauthentication|permitrootlogin|pubkeyauthentication|kbdinteractiveauthentication) ' || say "sshd -T requires root."
  fi
  blank
  say "Users with authorized_keys:"
  awk -F: '$3 >= 1000 || $1 == "root" { print $1 ":" $6 }' /etc/passwd | while IFS=: read -r _user _home; do
    _ak="${_home}/.ssh/authorized_keys"
    if [ -f "$_ak" ]; then
      say "  ${_user}  keys=$(grep -cve '^[[:space:]]*$' -e '^#' "$_ak" 2>/dev/null || printf '0')  mode=$(file_mode "$_ak")"
    fi
  done
  pause
}

server_quick_harden() {
  blank
  say "Quick harden"
  hint "Press Enter to keep the recommended choice on each question."
  say "Keep this window open until the end."
  say "You will switch between this server window and the same program on your computer."
  say "You will not need to type SSH commands."

  create_or_select_user || { pause; return 0; }
  server_install_key_step || { pause; return 0; }
  server_challenge1 || { pause; return 0; }
  server_apply_hardening || { pause; return 0; }
  server_challenge2 || true
  pause
}

server_manual() {
  while :; do
    banner
    say "Manual steps"
    hint "Press Enter to choose the first option."
    say "1. Choose or create a login user"
    say "2. Install public key"
    say "3. Get and confirm the check code"
    if [ "$CHALLENGE1_PASSED" -eq 1 ]; then
      say "4. Turn off password and root login"
    else
      say "4. Turn off password and root login  [locked]"
    fi
    say "5. Final check from your computer"
    say "0. Back"
    ask "Select" "1"
    case "$REPLY" in
      1) create_or_select_user || true; pause ;;
      2) server_install_key_step || true; pause ;;
      3) server_challenge1 || true; pause ;;
      4)
        if [ "$CHALLENGE1_PASSED" -ne 1 ]; then
          say "Locked until Challenge 1 passes."
        else
          server_apply_hardening || true
        fi
        pause
        ;;
      5)
        if [ "$HARDENING_APPLIED" -ne 1 ]; then
          say "Apply hardening first."
        else
          server_challenge2 || true
        fi
        pause
        ;;
      0) return 0 ;;
      *) say "Unknown option." ;;
    esac
  done
}

server_menu() {
  require_server_root
  while :; do
    banner
    say "Remote server"
    hint "Press Enter to start the recommended setup."
    say "1. Quick harden"
    say "2. Manual steps"
    say "3. Show current SSH access"
    say "0. Back"
    ask "Select" "1"
    case "$REPLY" in
      1) server_quick_harden ;;
      2) server_manual ;;
      3) server_audit ;;
      0) return 0 ;;
      *) say "Unknown option." ;;
    esac
  done
}

usage() {
  say "Usage: $0 [--client|--server|--help]"
  say "Numbered-menu wizard for SSH keys and server hardening."
}

main() {
  need_cmd ssh
  case "${1-}" in
    --help|-h) usage; exit 0 ;;
    --client) client_menu; exit 0 ;;
    --server) server_menu; exit 0 ;;
  esac

  while :; do
    banner
    say "Where are you running this?"
    hint "Press Enter to choose the first option."
    say "1. This computer  — set up a connection to a server"
    say "2. Remote server  — I am already logged into the server"
    say "0. Exit"
    ask "Select" "1"
    case "$REPLY" in
      1) client_menu ;;
      2) server_menu ;;
      0) say "Bye."; exit 0 ;;
      *) say "Unknown option." ;;
    esac
  done
}

main "$@"
