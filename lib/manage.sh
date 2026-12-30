# Manage a saved server from this computer.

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
if [ -f /etc/ssh/sshd_config.d/01-ssh-setup-accounts.conf ]; then
  echo "Account SSH rules    present"
else
  echo "Account SSH rules    absent"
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
  hint "The new user can already sign in with a key and use sudo."
  hint "The next step asks whether to close root SSH. The recommended choice is to close it."
  hint "The provider Recovery Console remains the emergency path even if root SSH is closed."
  blank
  menu_item 1 "Remove this computer's key from root" default
  menu_item 2 "Keep the root key on the server"
  menu_back
  ask "Select" "1"
  if is_back "$REPLY" || [ "$REPLY" = "2" ]; then
    info "Root key kept on the server."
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
  if root_has_alias_key "$_orr_alias"; then
    warn "This computer's key is still in the root account."
    return 1
  fi
  ok "This computer's key is no longer in the root account."
  return 0
}

manage_create_user() {
  _mcu_alias="$1"
  _grant="yes"
  _pw1=""
  _pw2=""
  step "Create a user"
  hint "This creates a normal login. Sudo can be granted now or later in Manage accounts."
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
    _pw2=""
    ok "Created user: ${_login}"
    if [ "$_grant" = "yes" ]; then
      hint "Sudo was granted. You can remove it later in Manage accounts."
    else
      hint "Sudo was not granted. You can add it later in Manage accounts."
    fi
  fi

  _key_ready="no"
  if ask_yn "Install this computer's public key for ${_login}?" "y"; then
    manage_install_key_for_user "$_mcu_alias" "$_login" || { _pw1=""; pause; return 0; }
    _key_ready="yes"
  fi

  _has_sudo="no"
  if [ "$_grant" != "no" ] && [ "$_key_ready" = "yes" ] && client_test_key_as_user "$_mcu_alias" "$_login"; then
    if remote_user_can_sudo "$_mcu_alias" "$_login" "$_pw1"; then
      _has_sudo="yes"
    fi
  fi
  _pw1=""

  if [ "$_has_sudo" = "yes" ]; then
    if ask_yn "Switch this saved connection to ${_login}?" "y"; then
      manage_switch_user "$_mcu_alias" "$_login" "strict" || true
    fi
  else
    warn "${_login} has no confirmed sudo, or this computer key is not ready."
    hint "Keep a root or sudo login if this program still needs to change SSH settings."
    if [ "$_key_ready" = "yes" ]; then
      ask_yn "Switch this saved connection to ${_login} anyway?" "n" && manage_switch_user "$_mcu_alias" "$_login" "allow-nonsudo"
    fi
  fi
  if [ "$(config_value "$_mcu_alias" User)" != "root" ]; then
    offer_remove_root_key "$_mcu_alias" || true
  fi
  pause
}

manage_switch_user() {
  _msu_alias="$1"
  _msu_new="$2"
  _msu_mode="${3-}"
  _msu_old="$(config_value "$_msu_alias" User)"

  if [ -z "$_msu_new" ]; then
    ask "Login user" "$_msu_old"
    _msu_new="$REPLY"
    is_back "$_msu_new" && { cancelled; return 0; }
  fi

  if ! client_test_key_as_user "$_msu_alias" "$_msu_new"; then
    bad "Key login as ${_msu_new} failed. The saved connection was not switched."
    hint "Install this computer key for ${_msu_new} first."
    return 1
  fi

  if [ "$_msu_new" != "root" ] && ! remote_user_can_sudo "$_msu_alias" "$_msu_new"; then
    if [ "$_msu_mode" = "allow-nonsudo" ]; then
      warn "Switching to ${_msu_new} without sudo. This saved connection will not be able to change SSH settings."
    elif [ "$_msu_mode" = "strict" ]; then
      bad "The saved connection stays on ${_msu_old} because ${_msu_new} cannot use sudo."
      return 1
    else
      warn "${_msu_new} cannot use sudo."
      hint "Password lock, hardening, and audit need a sudo user."
      if ! ask_yn "Switch this saved connection to ${_msu_new} anyway?" "n"; then
        info "The saved connection stays on ${_msu_old}."
        return 1
      fi
    fi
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
    hint "Create a user, install this computer key, switch this alias, and test that login first."
    hint "The new login needs sudo before this program can change SSH settings."
    blank
    menu_item 1 "Create a user now" default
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
  hint "Switch this alias to a sudo user that already has a key, then test that login before hardening."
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

ask_hardening_choices() {
  HARDENING_LOCK_PASSWORD="no"
  HARDENING_LOCK_ROOT="no"

  step "SSH login policy"
  hint "Recommended choices close password SSH and root SSH."
  hint "You can leave either one open. Services keep running either way."
  hint "Account passwords still work on the provider Recovery Console."
  blank
  hint "Password SSH lets anyone try a login password over the network."
  hint "Closing it still leaves key login working for every user, including ubuntu or debian."
  hint "This also removes any per-account SSH password allows."
  if ask_yn "Close password SSH for every user, keys only?" "y"; then
    HARDENING_LOCK_PASSWORD="yes"
  else
    warn "Password SSH will stay open."
  fi

  blank
  hint "Closing root SSH is the safer default."
  hint "Some provider Web Consoles, including DigitalOcean, sign in as root over SSH."
  hint "If you keep root SSH, root can still sign in with a key, and that Web Console can keep working."
  hint "The Recovery Console does not need root SSH."
  if ask_yn "Close root SSH login?" "y"; then
    HARDENING_LOCK_ROOT="yes"
  else
    warn "Root SSH will stay available for key login."
  fi

  if [ "$HARDENING_LOCK_PASSWORD" = "no" ] && [ "$HARDENING_LOCK_ROOT" = "no" ]; then
    info "SSH login policy was left unchanged."
    return 1
  fi
  return 0
}

root_login_keys_only() {
  case "$1" in
    prohibit-password|without-password) return 0 ;;
  esac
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

  hint "The current key login will stay open as a spare path until the new checks finish."
  hint "You can reopen SSH later from Manage servers."
  ask_hardening_choices || { pause; return 0; }

  ensure_remote_sudo "$_mah_alias" || { pause; return 0; }
  apply_server_hardening "$_mah_alias" || true
  pause
}

manage_undo_hardening() {
  _muh_alias="$1"
  _muh_mode="${2-}"
  if [ "$_muh_mode" != "auto" ]; then
    step "Reopen password and root SSH"
    hint "Services on the server keep running. This only changes SSH login."
    hint "Root and user account passwords were never locked. They still work on the provider console."
    hint "This reopens SSH password login and root SSH, using the settings from before hardening."
    hint "It does not put this computer's key back into the root account."
    hint "If that key was removed and the current login fails, use the provider console."
    if ensure_remote_sudo "$_muh_alias" && ! root_has_alias_key "$_muh_alias"; then
      warn "This computer's key is not in root. Reopening SSH will not restore it."
    fi
    ask_yn "Reopen password SSH and root SSH now?" "n" || return 0
  fi
  ensure_remote_sudo "$_muh_alias" || return 1
  remote_root_stdin "$_muh_alias" <<'EOF' || { bad "Undo failed. Use the provider console if SSH no longer works."; return 1; }
dropin=/etc/ssh/sshd_config.d/00-ssh-setup.conf
legacy=/etc/ssh/sshd_config.d/99-hardening.conf
accounts=/etc/ssh/sshd_config.d/01-ssh-setup-accounts.conf
cfg=/etc/ssh/sshd_config
rm -f "$dropin" "$legacy" "$accounts"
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
  ok "Password SSH and root SSH are open again."
  hint "You can close them later with Apply hardening."
}

apply_server_hardening() {
  _ash_alias="$1"
  _ash_user="$(config_value "$_ash_alias" User)"
  _ash_ok=1

  if [ "$_ash_user" = "root" ]; then
    warn "Hardening is blocked while this connection still logs in as root."
    return 1
  fi
  if ! client_test_key "$_ash_alias"; then
    warn "Hardening is blocked until key login works."
    return 1
  fi
  if ! ensure_remote_sudo "$_ash_alias"; then
    warn "Hardening needs a sudo user."
    return 1
  fi

  if ! ssh -o BatchMode=yes -o ConnectTimeout=10 -o ControlMaster=yes -o ControlPath="${SSH_DIR}/ssh-setup-%C" -o ControlPersist=10m -Nf "$_ash_alias" >/dev/null 2>&1; then
    unlock_alias_key "$_ash_alias" || true
    ssh -o BatchMode=yes -o ConnectTimeout=10 -o ControlMaster=yes -o ControlPath="${SSH_DIR}/ssh-setup-%C" -o ControlPersist=10m -Nf "$_ash_alias" >/dev/null 2>&1 || true
  fi

  if ! remote_root_stdin "$_ash_alias" <<EOF
dropin=/etc/ssh/sshd_config.d/00-ssh-setup.conf
legacy=/etc/ssh/sshd_config.d/99-hardening.conf
cfg=/etc/ssh/sshd_config
lock_pw=$(shell_quote "$HARDENING_LOCK_PASSWORD")
lock_root=$(shell_quote "$HARDENING_LOCK_ROOT")
mkdir -p /etc/ssh/sshd_config.d
{
  printf '%s\n' '# Generated by ssh-setup. Remove this file and reload ssh/sshd to undo.'
  printf '%s\n' 'PubkeyAuthentication yes'
  if [ "\$lock_pw" = yes ]; then
    printf '%s\n' 'PasswordAuthentication no'
    printf '%s\n' 'KbdInteractiveAuthentication no'
  fi
  if [ "\$lock_root" = yes ]; then
    printf '%s\n' 'PermitRootLogin no'
  elif [ "\$lock_pw" = yes ]; then
    printf '%s\n' 'PermitRootLogin prohibit-password'
  fi
} > "\$dropin"
chmod 644 "\$dropin"
rm -f "\$legacy"
accounts=/etc/ssh/sshd_config.d/01-ssh-setup-accounts.conf
if [ -f "\$accounts" ] && { [ "\$lock_pw" = yes ] || [ "\$lock_root" = yes ]; }; then
  rules="\${accounts}.rules"
  : > "\$rules"
  awk -v lock_pw="\$lock_pw" -v lock_root="\$lock_root" '
    /^# ssh-setup-account / {
      user=\$3
      if (\$4 == "allow" || \$4 == "deny") { ssh="on"; pw=\$4 }
      else { ssh=\$4; pw=\$5; if (pw == "") pw="deny" }
      if (lock_pw == "yes") pw="deny"
      if (lock_root == "yes" && user == "root" && ssh != "off") next
      print user, ssh, pw
    }
  ' "\$accounts" >> "\$rules"
  if [ -s "\$rules" ]; then
    {
      printf '%s\n' '# Generated by ssh-setup. Per-account SSH rules.'
      while read -r user_name ssh_rule pw_rule; do
        [ -n "\$user_name" ] || continue
        printf '# ssh-setup-account %s %s %s\n' "\$user_name" "\$ssh_rule" "\$pw_rule"
      done < "\$rules"
      while read -r user_name ssh_rule pw_rule; do
        [ -n "\$user_name" ] || continue
        printf 'Match User %s\n' "\$user_name"
        if [ "\$ssh_rule" = off ]; then
          if [ "\$user_name" = root ]; then
            printf '%s\n' '    PermitRootLogin no'
          fi
          printf '%s\n' '    PubkeyAuthentication no'
          printf '%s\n' '    PasswordAuthentication no'
          printf '%s\n' '    KbdInteractiveAuthentication no'
        else
          if [ "\$user_name" = root ]; then
            if [ "\$pw_rule" = allow ]; then
              printf '%s\n' '    PermitRootLogin yes'
            else
              printf '%s\n' '    PermitRootLogin prohibit-password'
            fi
          fi
          printf '%s\n' '    PubkeyAuthentication yes'
          if [ "\$pw_rule" = allow ]; then
            printf '%s\n' '    PasswordAuthentication yes'
            printf '%s\n' '    KbdInteractiveAuthentication yes'
          else
            printf '%s\n' '    PasswordAuthentication no'
            printf '%s\n' '    KbdInteractiveAuthentication no'
          fi
        fi
      done < "\$rules"
    } > "\$accounts"
    chmod 644 "\$accounts"
  else
    rm -f "\$accounts"
  fi
  rm -f "\$rules"
fi
if ! grep -Eq '^[[:space:]]*Include[[:space:]]+/etc/ssh/sshd_config\\.d/\\*\\.conf' "\$cfg"; then
  bak="\${cfg}.bak.ssh-setup.\$(date +%Y%m%d%H%M%S)"
  cp "\$cfg" "\$bak"
  printf '\nInclude /etc/ssh/sshd_config.d/*.conf\n' >> "\$cfg"
  printf '%s\n' "\$bak" > /etc/ssh/sshd_config.ssh-setup-backup
fi
sshd -t
if [ "\$lock_pw" = yes ]; then
  sshd -T 2>/dev/null | grep -qi '^passwordauthentication no\$' || { rm -f "\$dropin"; exit 1; }
fi
if [ "\$lock_root" = yes ]; then
  sshd -T 2>/dev/null | grep -qi '^permitrootlogin no\$' || { rm -f "\$dropin"; exit 1; }
elif [ "\$lock_pw" = yes ]; then
  sshd -T 2>/dev/null | grep -Eqi '^permitrootlogin (prohibit-password|without-password)\$' || { rm -f "\$dropin"; exit 1; }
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
    ssh -o ControlPath="${SSH_DIR}/ssh-setup-%C" -O exit "$_ash_alias" >/dev/null 2>&1 || true
    return 1
  fi

  ok "SSH policy applied. Checking from this computer..."
  client_test_key "$_ash_alias" || _ash_ok=0
  if [ "$HARDENING_LOCK_PASSWORD" = "yes" ]; then
    _ash_pw=0
    client_test_password_rejected "$_ash_alias" || _ash_pw=$?
    if [ "$_ash_pw" -eq 0 ]; then
      ok "Password login is rejected."
    elif [ "$_ash_pw" -eq 1 ]; then
      bad "Password login still looks possible."
      _ash_ok=0
    else
      warn "Password check could not finish."
      _ash_ok=0
    fi
  else
    warn "Password SSH was left open by choice."
  fi
  if [ "$HARDENING_LOCK_ROOT" = "yes" ]; then
    if client_test_root_rejected "$_ash_alias"; then
      ok "Direct root login is closed."
    else
      warn "Direct root login still looks possible, or the check was inconclusive."
      _ash_ok=0
    fi
  else
    warn "Root SSH was left available for key login."
    hint "Provider Web Consoles that sign in as root can keep working."
  fi

  if [ "$_ash_ok" -eq 1 ]; then
    if [ "$HARDENING_LOCK_PASSWORD" = "yes" ]; then
      ok "Password SSH is closed for every user."
    fi
    if [ "$HARDENING_LOCK_ROOT" = "yes" ]; then
      ok "Root SSH login is closed."
    fi
    hint "Accounts such as ubuntu stay on the server. Their passwords still work on the provider Recovery Console."
    ssh -o ControlPath="${SSH_DIR}/ssh-setup-%C" -O exit "$_ash_alias" >/dev/null 2>&1 || true
    return 0
  fi

  warn "A check failed. Trying to undo hardening through the spare connection..."
  manage_undo_hardening "$_ash_alias" "auto"
  ssh -o ControlPath="${SSH_DIR}/ssh-setup-%C" -O exit "$_ash_alias" >/dev/null 2>&1 || true
  return 1
}

setup_create_and_switch() {
  _scs_alias="$1"
  _grant="yes"
  _pw1=""
  _pw2=""
  step "Create a separate user"
  hint "This creates a normal login. Sudo can be granted now or later in Manage accounts."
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
    _pw2=""
    ok "Created user: ${_login}"
    if [ "$_grant" = "yes" ]; then
      hint "Sudo was granted. You can remove it later in Manage accounts."
    else
      hint "Sudo was not granted. You can add it later in Manage accounts."
    fi
  fi

  manage_install_key_for_user "$_scs_alias" "$_login" || { _pw1=""; return 1; }
  if ! client_test_key_as_user "$_scs_alias" "$_login"; then
    _pw1=""
    bad "Key login for ${_login} failed. The saved connection was not switched."
    return 1
  fi
  SETUP_NEW_USER="$_login"
  if [ "$_grant" = "no" ] || ! remote_user_can_sudo "$_scs_alias" "$_login" "$_pw1"; then
    _pw1=""
    SETUP_NEW_USER_SUDO="no"
    warn "${_login} has no sudo."
    hint "Password lock and audit need root or sudo, so this connection stays on $(config_value "$_scs_alias" User) for now."
    return 0
  fi
  _pw1=""
  SETUP_NEW_USER_SUDO="yes"
  manage_switch_user "$_scs_alias" "$_login" "strict" || return 1
  offer_remove_root_key "$_scs_alias" || true
  return 0
}

setup_guided_flow() {
  _sgf_alias="$1"
  _sgf_user="$(config_value "$_sgf_alias" User)"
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

  if [ "$_sgf_user" = "root" ]; then
    warn_box \
      "Setup is not finished." \
      "This connection still logs in as root." \
      "Create a separate user with sudo first, otherwise you can lose access to the VPS." \
      "Password login and root SSH were left unchanged."
    setup_offer_packages "$_sgf_alias"
    step "Final audit"
    audit_alias "$_sgf_alias" || true
    pause
    return 0
  fi

  if ! ensure_remote_sudo "$_sgf_alias"; then
    warn "Setup is not finished. The current login cannot use sudo."
    hint "Keep a root or sudo connection if this program still needs to change SSH settings."
    pause
    return 0
  fi

  blank
  hint "The current login already works with a key and sudo."
  hint "Those accounts stay on the server. Their passwords still work on the provider Recovery Console."
  hint "Services keep running. SSH login can be reopened later from Manage servers."
  if ask_hardening_choices; then
    apply_server_hardening "$_sgf_alias" || {
      warn "The chosen SSH policy was not kept as a finished setup."
    }
  fi

  setup_offer_packages "$_sgf_alias"

  step "Final audit"
  audit_alias "$_sgf_alias" || true
  pause
}

manage_show_login_logs() {
  _msl_alias="$1"
  _msl_logs=""

  if ! ensure_remote_sudo "$_msl_alias"; then
    warn "Login logs need sudo."
    pause
    return 0
  fi
  # bash 3.2 cannot keep a quoted heredoc intact inside $(...).
  _msl_tmp="$(mktemp "${TMPDIR:-/tmp}/ssh-setup-logs.XXXXXX")"
  if ! remote_root_stdin "$_msl_alias" <<'EOF' > "$_msl_tmp"
_msl_out=""
if command -v journalctl >/dev/null 2>&1; then
  _msl_out="$(journalctl -u ssh -u sshd --no-pager -n 200 -o short-iso 2>/dev/null || true)"
  if [ -n "$_msl_out" ] && ! printf '%s\n' "$_msl_out" | grep -qi 'No journal files\|-- No entries --'; then
    printf '%s\n' "$_msl_out"
    exit 0
  fi
fi
if [ -f /var/log/auth.log ]; then
  grep -E 'sshd(\[|:)' /var/log/auth.log | tail -n 200 || true
  exit 0
fi
if [ -f /var/log/secure ]; then
  grep -E 'sshd(\[|:)' /var/log/secure | tail -n 200 || true
  exit 0
fi
exit 0
EOF
  then
    rm -f "$_msl_tmp"
    bad "Could not read SSH login logs."
    pause
    return 0
  fi
  _msl_logs="$(cat "$_msl_tmp")"
  rm -f "$_msl_tmp"
  login_logs_menu "$_msl_alias" "$_msl_logs"
}

monitor_value() {
  _mv_raw="$1"
  _mv_key="$2"
  printf '%s\n' "$_mv_raw" | awk -F= -v key="$_mv_key" '$1 == key { print substr($0, length(key) + 2); exit }'
}

monitor_upload() {
  _mu_alias="$1"
  _mu_tmp="$(mktemp "${TMPDIR:-/tmp}/ssh-setup-monitor.XXXXXX")"
  cat > "$_mu_tmp" <<'EOF'
host="$(hostname 2>/dev/null || uname -n)"
now="$(date '+%Y-%m-%d %H:%M:%S %Z' 2>/dev/null || date)"
uptime_text="$(uptime -p 2>/dev/null || uptime)"
load1=0; load5=0; load15=0
if [ -r /proc/loadavg ]; then
  set -- $(cat /proc/loadavg)
  load1="$1"; load5="$2"; load15="$3"
fi
cpus=1
if command -v nproc >/dev/null 2>&1; then
  cpus="$(nproc)"
elif [ -r /proc/cpuinfo ]; then
  cpus="$(grep -c '^processor' /proc/cpuinfo)"
fi
[ -n "$cpus" ] || cpus=1
mem_total=0; mem_avail=0; swap_total=0; swap_free=0
if [ -r /proc/meminfo ]; then
  mem_total="$(awk '/^MemTotal:/ { print $2 }' /proc/meminfo)"
  mem_avail="$(awk '/^MemAvailable:/ { print $2 }' /proc/meminfo)"
  swap_total="$(awk '/^SwapTotal:/ { print $2 }' /proc/meminfo)"
  swap_free="$(awk '/^SwapFree:/ { print $2 }' /proc/meminfo)"
fi
disk_total=0; disk_used=0; disk_avail=0
if command -v df >/dev/null 2>&1; then
  set -- $(df -Pk / | awk 'NR==2 { print $2, $3, $4 }')
  disk_total="${1:-0}"; disk_used="${2:-0}"; disk_avail="${3:-0}"
fi
procs=0
if command -v ps >/dev/null 2>&1; then
  procs="$(ps -e 2>/dev/null | awk 'NR>1 { n++ } END { print n+0 }')"
fi
printf 'HOST=%s\n' "$host"
printf 'TIME=%s\n' "$now"
printf 'UPTIME=%s\n' "$uptime_text"
printf 'LOAD1=%s\n' "$load1"
printf 'LOAD5=%s\n' "$load5"
printf 'LOAD15=%s\n' "$load15"
printf 'CPUS=%s\n' "$cpus"
printf 'MEM_TOTAL=%s\n' "$mem_total"
printf 'MEM_AVAIL=%s\n' "$mem_avail"
printf 'SWAP_TOTAL=%s\n' "$swap_total"
printf 'SWAP_FREE=%s\n' "$swap_free"
printf 'DISK_TOTAL=%s\n' "$disk_total"
printf 'DISK_USED=%s\n' "$disk_used"
printf 'DISK_AVAIL=%s\n' "$disk_avail"
printf 'PROCS=%s\n' "$procs"
EOF
  if ! scp -o BatchMode=yes -o ConnectTimeout=10 "$_mu_tmp" "${_mu_alias}:/tmp/ssh-setup-monitor.sh" >/dev/null 2>&1; then
    unlock_alias_key "$_mu_alias" || true
    if ! scp -o BatchMode=yes -o ConnectTimeout=10 "$_mu_tmp" "${_mu_alias}:/tmp/ssh-setup-monitor.sh" >/dev/null 2>&1; then
      rm -f "$_mu_tmp"
      return 1
    fi
  fi
  rm -f "$_mu_tmp"
  return 0
}

monitor_collect() {
  client_ssh_output "$1" "bash /tmp/ssh-setup-monitor.sh"
}

monitor_cleanup() {
  client_ssh "$1" "rm -f /tmp/ssh-setup-monitor.sh" || true
}

monitor_render() {
  _mr_alias="$1"
  _mr_raw="$2"
  _mr_host="$(monitor_value "$_mr_raw" HOST)"
  _mr_time="$(monitor_value "$_mr_raw" TIME)"
  _mr_uptime="$(monitor_value "$_mr_raw" UPTIME)"
  _mr_load1="$(monitor_value "$_mr_raw" LOAD1)"
  _mr_load5="$(monitor_value "$_mr_raw" LOAD5)"
  _mr_load15="$(monitor_value "$_mr_raw" LOAD15)"
  _mr_cpus="$(monitor_value "$_mr_raw" CPUS)"
  _mr_mem_total="$(monitor_value "$_mr_raw" MEM_TOTAL)"
  _mr_mem_avail="$(monitor_value "$_mr_raw" MEM_AVAIL)"
  _mr_swap_total="$(monitor_value "$_mr_raw" SWAP_TOTAL)"
  _mr_swap_free="$(monitor_value "$_mr_raw" SWAP_FREE)"
  _mr_disk_total="$(monitor_value "$_mr_raw" DISK_TOTAL)"
  _mr_disk_used="$(monitor_value "$_mr_raw" DISK_USED)"
  _mr_disk_avail="$(monitor_value "$_mr_raw" DISK_AVAIL)"
  _mr_procs="$(monitor_value "$_mr_raw" PROCS)"
  _mr_mem_used=0
  _mr_swap_used=0
  _mr_load_pct=0
  _mr_mem_pct=0
  _mr_swap_pct=0
  _mr_disk_pct=0

  ui_init
  if [ "${MONITOR_LIVE:-0}" = "1" ]; then
    printf '\033[H\033[J'
  else
    blank
  fi
  banner
  blank
  if use_color; then
    printf '  %s\n' "$(paint '1' "Server monitor  ${_mr_alias}")"
  else
    printf '  %s\n' "Server monitor  ${_mr_alias}"
  fi
  hint "$(alias_login "$_mr_alias")"
  blank
  hint "Live load, memory, and disk on the server."
  blank
  kv "Local time" "$(date '+%Y-%m-%d %H:%M:%S')"
  kv "Server time" "$(display_or_dash "$_mr_time")"
  kv "Host" "$(display_or_dash "$_mr_host")"
  kv "Uptime" "$(display_or_dash "$_mr_uptime")"
  kv "CPU cores" "$(display_or_dash "$_mr_cpus")"
  kv "Processes" "$(display_or_dash "$_mr_procs")"
  blank

  _mr_load_pct="$(awk -v load="${_mr_load1:-0}" -v cpus="${_mr_cpus:-1}" 'BEGIN {
    if (cpus < 1) cpus = 1
    pct = int((load / cpus) * 100 + 0.5)
    if (pct < 0) pct = 0
    print pct
  }')"
  print_meter "Load" "$_mr_load_pct" "${_mr_load1:-0}  ${_mr_load5:-0}  ${_mr_load15:-0}"

  if [ -n "$_mr_mem_total" ] && [ "$_mr_mem_total" -gt 0 ] 2>/dev/null; then
    _mr_mem_used=$((_mr_mem_total - ${_mr_mem_avail:-0}))
    [ "$_mr_mem_used" -ge 0 ] || _mr_mem_used=0
    _mr_mem_pct=$((_mr_mem_used * 100 / _mr_mem_total))
    print_meter "Memory" "$_mr_mem_pct" "$((_mr_mem_used / 1024)) / $((_mr_mem_total / 1024)) MB"
  else
    print_meter "Memory" "-" "not available"
  fi

  if [ -n "$_mr_swap_total" ] && [ "$_mr_swap_total" -gt 0 ] 2>/dev/null; then
    _mr_swap_used=$((_mr_swap_total - ${_mr_swap_free:-0}))
    [ "$_mr_swap_used" -ge 0 ] || _mr_swap_used=0
    _mr_swap_pct=$((_mr_swap_used * 100 / _mr_swap_total))
    print_meter "Swap" "$_mr_swap_pct" "$((_mr_swap_used / 1024)) / $((_mr_swap_total / 1024)) MB"
  else
    kv "Swap" "none"
  fi

  if [ -n "$_mr_disk_total" ] && [ "$_mr_disk_total" -gt 0 ] 2>/dev/null; then
    _mr_disk_pct=$((_mr_disk_used * 100 / _mr_disk_total))
    print_meter "Disk /" "$_mr_disk_pct" "$((_mr_disk_used / 1024)) / $((_mr_disk_total / 1024)) MB, $((_mr_disk_avail / 1024)) MB free"
  else
    print_meter "Disk /" "-" "not available"
  fi

  blank
  hint "Green is comfortable. Yellow is getting busy. Red is high."
  hint "Refreshing every 5 seconds. Press any key to go back."
}

monitor_live_start() {
  MONITOR_LIVE=0
  if ui_can_clear && [ -t 0 ]; then
    MONITOR_LIVE=1
    printf '\033[?1049h\033[?25l\033[H'
  fi
}

monitor_live_stop() {
  if [ "${MONITOR_LIVE:-0}" = "1" ]; then
    printf '\033[?25h\033[?1049l'
    MONITOR_LIVE=0
  fi
  UI_READY_CLEAR=1
}

manage_monitor() {
  _mm_alias="$1"
  _mm_raw=""
  _mm_key=""

  if ! monitor_upload "$_mm_alias"; then
    bad "Could not upload the monitor check."
    pause
    return 0
  fi

  monitor_live_start
  trap 'monitor_live_stop; monitor_cleanup "'"$_mm_alias"'"; trap - INT; exit 130' INT
  while :; do
    _mm_raw="$(monitor_collect "$_mm_alias" || true)"
    if [ -z "$_mm_raw" ]; then
      trap - INT
      monitor_live_stop
      monitor_cleanup "$_mm_alias"
      bad "Could not read server monitor data."
      pause
      return 0
    fi
    monitor_render "$_mm_alias" "$_mm_raw"
    if [ "${MONITOR_LIVE:-0}" != "1" ]; then
      trap - INT
      monitor_cleanup "$_mm_alias"
      pause
      return 0
    fi
    _mm_key=""
    if IFS= read -r -n 1 -t 5 _mm_key; then
      break
    fi
  done

  trap - INT
  monitor_live_stop
  monitor_cleanup "$_mm_alias"
}

manage_test_password() {
  _mtp_alias="$1"
  _mtp_status=0
  client_test_password_rejected "$_mtp_alias" || _mtp_status=$?
  if [ "$_mtp_status" -eq 0 ]; then
    ok "Password login is rejected."
  elif [ "$_mtp_status" -eq 1 ]; then
    bad "Password login still looks possible."
  else
    warn "Password check could not finish."
  fi
}

manage_users_menu() {
  _mum_alias="$1"
  while :; do
    page "Users and keys  ${_mum_alias}" "$(alias_login "$_mum_alias")"
    show_menu_error
    menu_item 1 "Create a user" default
    menu_item 2 "Manage accounts"
    menu_item 3 "Install this computer's public key for a user"
    menu_item 4 "Switch this alias to another login user"
    menu_item 5 "Remove this computer's key from root"
    menu_back
    menu_help
    ask "Select" "1"
    case "$REPLY" in
      1) manage_create_user "$_mum_alias" ;;
      2) manage_accounts_menu "$_mum_alias" ;;
      3)
        ask "Login user" "$(config_value "$_mum_alias" User)"
        if is_back "$REPLY"; then
          cancelled
        else
          manage_install_key_for_user "$_mum_alias" "$REPLY" || true
          pause
        fi
        ;;
      4) manage_switch_user "$_mum_alias" ""; pause ;;
      5) offer_remove_root_key "$_mum_alias" || true; pause ;;
      0) UI_READY_CLEAR=1; return 0 ;;
      *) unknown ;;
    esac
  done
}

manage_ssh_menu() {
  _msm2_alias="$1"
  while :; do
    page "SSH access  ${_msm2_alias}" "$(alias_login "$_msm2_alias")"
    show_menu_error
    menu_item 1 "Apply hardening" default
    menu_item 2 "Reopen password and root SSH"
    menu_back
    menu_help
    ask "Select" "1"
    case "$REPLY" in
      1) manage_apply_hardening "$_msm2_alias" ;;
      2) manage_undo_hardening "$_msm2_alias"; pause ;;
      0) UI_READY_CLEAR=1; return 0 ;;
      *) unknown ;;
    esac
  done
}

manage_test_menu() {
  _mtm_alias="$1"
  while :; do
    page "Test / Audit  ${_mtm_alias}" "$(alias_login "$_mtm_alias")"
    show_menu_error
    menu_item 1 "Test key login" default
    menu_item 2 "Test that password login is rejected"
    menu_item 3 "Audit SSH access"
    menu_back
    menu_help
    ask "Select" "1"
    case "$REPLY" in
      1) client_test_key "$_mtm_alias" || true; pause ;;
      2) manage_test_password "$_mtm_alias"; pause ;;
      3) audit_alias "$_mtm_alias" || true; pause ;;
      0) UI_READY_CLEAR=1; return 0 ;;
      *) unknown ;;
    esac
  done
}

manage_server_menu() {
  _msm_alias="$1"
  REMOTE_SUDO_PASS=""

  if ! client_test_key "$_msm_alias"; then
    bad "Server actions are blocked until key login works."
    hint "Check the saved user, key, IP, and port."
    hint "On this computer, also check User, IdentityFile, HostName, and Port."
    hint "If SSH is already closed, use the provider console and Setup → On VPS."
    pause
    return 0
  fi

  while :; do
    page "Manage server  ${_msm_alias}" "$(alias_login "$_msm_alias")"
    show_menu_error
    menu_item 1 "Show access status" default
    menu_item 2 "Edit this saved server"
    menu_item 3 "Users and keys"
    menu_item 4 "SSH access"
    menu_item 5 "Test / Audit"
    menu_item 6 "Show login logs"
    menu_item 7 "Server monitor"
    menu_item 8 "Updates and packages"
    menu_back
    menu_help
    ask "Select" "1"
    case "$REPLY" in
      1) manage_status "$_msm_alias" ;;
      2)
        step "Edit this saved server"
        edit_saved_alias "$_msm_alias"
        [ -n "${EDITED_ALIAS-}" ] && _msm_alias="$EDITED_ALIAS"
        ;;
      3) manage_users_menu "$_msm_alias" ;;
      4) manage_ssh_menu "$_msm_alias" ;;
      5) manage_test_menu "$_msm_alias" ;;
      6) manage_show_login_logs "$_msm_alias" ;;
      7) manage_monitor "$_msm_alias" ;;
      8) manage_packages_menu "$_msm_alias" ;;
      0) REMOTE_SUDO_PASS=""; UI_READY_CLEAR=1; return 0 ;;
      *) unknown ;;
    esac
  done
}
