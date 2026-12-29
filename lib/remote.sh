# Run privileged actions on a saved server.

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
  while :; do
    step "Sudo password"
    hint "This action needs sudo on the server."
    hint "The current login ${_ers_user} must be root or have sudo."
    hint "Enter the sudo password for ${_ers_user}. It is not stored."
    ask_secret "Sudo password"
    REMOTE_SUDO_PASS="$REPLY"
    if [ -z "$REMOTE_SUDO_PASS" ]; then
      warn "Sudo password is required."
      continue
    fi
    if printf '%s\n' "$REMOTE_SUDO_PASS" | ssh -o ConnectTimeout=10 "$_ers_alias" "sudo -S -p '' true" >/dev/null 2>&1; then
      return 0
    fi
    REMOTE_SUDO_PASS=""
    bad "Sudo failed."
    hint "A user without sudo cannot close password login, reload SSH, or run a full audit."
    ask_sudo_retry || return 1
  done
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
