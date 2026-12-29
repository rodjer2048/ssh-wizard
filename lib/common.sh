# Shared command, validation, and path helpers.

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
