# Account list, passwords, sudo, lock, SSH password, delete.

cloud_login_user() {
  case "$1" in
    ubuntu|debian|ec2-user|admin|fedora|centos|rocky|almalinux|cloud-user) return 0 ;;
  esac
  return 1
}

remote_account_list() {
  remote_root_stdin "$1" <<'EOF'
awk -F: '$1 == "root" || $3 >= 1000 { print $1 ":" $3 ":" $7 }' /etc/passwd | while IFS=: read -r user_name user_id login_shell; do
  [ -n "$user_name" ] || continue
  case "$login_shell" in
    */nologin|*/false) continue ;;
  esac
  sudo_flag=no
  if [ "$user_name" = root ]; then
    sudo_flag=yes
  elif id -nG "$user_name" 2>/dev/null | grep -Eq '(^| )(sudo|wheel)( |$)'; then
    sudo_flag=yes
  fi
  locked=no
  if command -v passwd >/dev/null 2>&1; then
    pass_state="$(passwd -S "$user_name" 2>/dev/null | awk '{ print $2 }')"
    case "$pass_state" in
      L|LK) locked=yes ;;
    esac
  fi
  home_dir="$(getent passwd "$user_name" | awk -F: '{ print $6 }')"
  keys=0
  if [ -n "$home_dir" ] && [ -f "$home_dir/.ssh/authorized_keys" ]; then
    keys="$(grep -Ec '^(ssh-|ecdsa-|sk-)' "$home_dir/.ssh/authorized_keys" 2>/dev/null || true)"
    [ -n "$keys" ] || keys=0
  fi
  sshpw=unknown
  sshlogin=unknown
  if command -v sshd >/dev/null 2>&1; then
    ssh_policy="$(sshd -T -C user="$user_name",host=localhost,addr=127.0.0.1 2>/dev/null || true)"
    sshpw="$(printf '%s\n' "$ssh_policy" | awk 'tolower($1)=="passwordauthentication" { print $2; exit }')"
    pk="$(printf '%s\n' "$ssh_policy" | awk 'tolower($1)=="pubkeyauthentication" { print $2; exit }')"
    kbd="$(printf '%s\n' "$ssh_policy" | awk 'tolower($1)=="kbdinteractiveauthentication" { print $2; exit }')"
    if [ "$user_name" = root ]; then
      rootlogin="$(printf '%s\n' "$ssh_policy" | awk 'tolower($1)=="permitrootlogin" { print $2; exit }')"
      if [ "$rootlogin" = no ]; then
        sshlogin=no
        sshpw=no
      else
        sshlogin=yes
        if [ "$rootlogin" != yes ]; then
          sshpw=no
        fi
      fi
    else
      if [ "$pk" = no ] && [ "$sshpw" != yes ] && [ "$kbd" != yes ]; then
        sshlogin=no
      else
        sshlogin=yes
      fi
    fi
  fi
  [ -n "$sshpw" ] || sshpw=unknown
  [ -n "$sshlogin" ] || sshlogin=unknown
  printf 'ACCOUNT %s SUDO %s LOCKED %s KEYS %s SSHPW %s SSHLOGIN %s\n' "$user_name" "$sudo_flag" "$locked" "$keys" "$sshpw" "$sshlogin"
done
EOF
}

pick_account() {
  _pa_alias="$1"
  _pa_prompt="$2"
  _pa_list=""
  _pa_count=0

  ensure_remote_sudo "$_pa_alias" || return 1
  _pa_list="$(remote_account_list "$_pa_alias" || true)"
  if [ -z "$_pa_list" ]; then
    bad "Could not read the account list."
    return 1
  fi

  hint "Choose an account by number. Type 0 to go back."
  while IFS= read -r _pa_line; do
    set -- $_pa_line
    [ "$1" = "ACCOUNT" ] || continue
    _pa_count=$((_pa_count + 1))
    eval "_pa_item_${_pa_count}=\$2"
    menu_item "$_pa_count" "$2  sudo=$4  locked=$6  keys=$8  ssh=${12}  sshpw=${10}"
  done <<EOF
$_pa_list
EOF
  menu_back

  ask "$_pa_prompt" "1"
  if is_back "$REPLY"; then
    cancelled
    return 1
  fi
  case "$REPLY" in
    ''|*[!0-9]*)
      warn "Unknown account."
      return 1
      ;;
  esac
  if [ "$REPLY" -ge 1 ] && [ "$REPLY" -le "$_pa_count" ]; then
    eval "PICKED_ACCOUNT=\$_pa_item_${REPLY}"
    return 0
  fi
  warn "Unknown account."
  return 1
}

load_picked_account_state() {
  _lpas_alias="$1"
  _lpas_list=""

  ACCOUNT_SUDO=""
  ACCOUNT_LOCKED=""
  ACCOUNT_KEYS=""
  ACCOUNT_SSHPW=""
  ACCOUNT_SSHLOGIN=""

  [ -n "${PICKED_ACCOUNT-}" ] || return 1
  _lpas_list="$(remote_account_list "$_lpas_alias" || true)"
  [ -n "$_lpas_list" ] || return 1

  while IFS= read -r _lpas_line; do
    set -- $_lpas_line
    [ "$1" = "ACCOUNT" ] || continue
    if [ "$2" = "$PICKED_ACCOUNT" ]; then
      ACCOUNT_SUDO="$4"
      ACCOUNT_LOCKED="$6"
      ACCOUNT_KEYS="$8"
      ACCOUNT_SSHPW="${10}"
      ACCOUNT_SSHLOGIN="${12}"
      return 0
    fi
  done <<EOF
$_lpas_list
EOF
  return 1
}

ask_new_account_password() {
  while :; do
    ask_secret "New password"
    _anap_pw1="$REPLY"
    ask_secret "Confirm password"
    _anap_pw2="$REPLY"
    if [ -z "$_anap_pw1" ]; then
      warn "Password is required for sudo and console login."
      continue
    fi
    if [ "$_anap_pw1" != "$_anap_pw2" ]; then
      warn "Passwords do not match."
      continue
    fi
    NEW_ACCOUNT_PASSWORD="$_anap_pw1"
    _anap_pw1=""
    _anap_pw2=""
    return 0
  done
}

manage_change_account_password() {
  _mcap_alias="$1"
  step "Change password  ${PICKED_ACCOUNT}"
  hint "This password is for sudo and the provider Recovery Console. It is not stored."
  ask_new_account_password
  remote_root_stdin "$_mcap_alias" <<EOF || { bad "Could not change the password for ${PICKED_ACCOUNT}."; NEW_ACCOUNT_PASSWORD=""; return 1; }
login=$(shell_quote "$PICKED_ACCOUNT")
password=$(shell_quote "$NEW_ACCOUNT_PASSWORD")
printf '%s:%s\n' "\$login" "\$password" | chpasswd
EOF
  NEW_ACCOUNT_PASSWORD=""
  ok "Password updated for ${PICKED_ACCOUNT}."
}

manage_grant_account_sudo() {
  _mgas_alias="$1"
  step "Grant sudo  ${PICKED_ACCOUNT}"
  if [ "$PICKED_ACCOUNT" = "root" ]; then
    info "root already has full access."
    return 0
  fi
  ask_yn "Grant sudo to ${PICKED_ACCOUNT}?" "y" || return 0
  remote_root_stdin "$_mgas_alias" <<EOF || { bad "Could not grant sudo to ${PICKED_ACCOUNT}."; return 1; }
login=$(shell_quote "$PICKED_ACCOUNT")
if getent group sudo >/dev/null 2>&1; then
  usermod -aG sudo "\$login"
elif getent group wheel >/dev/null 2>&1; then
  usermod -aG wheel "\$login"
else
  exit 1
fi
EOF
  ok "Sudo granted to ${PICKED_ACCOUNT}."
}

manage_remove_account_sudo() {
  _mras_alias="$1"
  _mras_current="$(config_value "$_mras_alias" User)"
  step "Remove sudo  ${PICKED_ACCOUNT}"
  if [ "$PICKED_ACCOUNT" = "root" ]; then
    warn "root sudo cannot be removed."
    return 0
  fi
  if [ "$PICKED_ACCOUNT" = "$_mras_current" ]; then
    warn_box \
      "This is the saved login for this server." \
      "If you remove sudo, this program will no longer be able to change SSH settings from this connection."
    ask_yn "Remove sudo from ${_mras_current} anyway?" "n" || return 0
  else
    ask_yn "Remove sudo from ${PICKED_ACCOUNT}?" "n" || return 0
  fi
  remote_root_stdin "$_mras_alias" <<EOF || { bad "Could not remove sudo from ${PICKED_ACCOUNT}."; return 1; }
login=$(shell_quote "$PICKED_ACCOUNT")
if getent group sudo >/dev/null 2>&1; then
  gpasswd -d "\$login" sudo >/dev/null 2>&1 || deluser "\$login" sudo >/dev/null 2>&1 || true
fi
if getent group wheel >/dev/null 2>&1; then
  gpasswd -d "\$login" wheel >/dev/null 2>&1 || deluser "\$login" wheel >/dev/null 2>&1 || true
fi
EOF
  ok "Sudo removed from ${PICKED_ACCOUNT}."
}

manage_lock_account() {
  _mla_alias="$1"
  _mla_current="$(config_value "$_mla_alias" User)"
  step "Lock password  ${PICKED_ACCOUNT}"
  hint "A locked password cannot be used for console login or sudo."
  hint "SSH key login can still work."
  if [ "$PICKED_ACCOUNT" = "root" ]; then
    warn "Locking root can block Recovery Console login."
    ask_yn "Lock the root password anyway?" "n" || return 0
  elif [ "$PICKED_ACCOUNT" = "$_mla_current" ]; then
    warn "This is the saved login. Locking it can block sudo and Recovery Console login for this user."
    ask_yn "Lock ${PICKED_ACCOUNT} anyway?" "n" || return 0
  else
    ask_yn "Lock ${PICKED_ACCOUNT}?" "n" || return 0
  fi
  remote_root_stdin "$_mla_alias" <<EOF || { bad "Could not lock ${PICKED_ACCOUNT}."; return 1; }
passwd -l $(shell_quote "$PICKED_ACCOUNT")
EOF
  ok "Password locked for ${PICKED_ACCOUNT}."
}

manage_unlock_account() {
  _mua_alias="$1"
  step "Unlock password  ${PICKED_ACCOUNT}"
  ask_yn "Unlock ${PICKED_ACCOUNT}?" "y" || return 0
  remote_root_stdin "$_mua_alias" <<EOF || { bad "Could not unlock ${PICKED_ACCOUNT}."; return 1; }
passwd -u $(shell_quote "$PICKED_ACCOUNT")
EOF
  ok "Password unlocked for ${PICKED_ACCOUNT}."
}

manage_set_account_ssh_login() {
  _msasl_alias="$1"
  _msasl_mode="$2"
  _msasl_current="$(config_value "$_msasl_alias" User)"
  _msasl_pw="deny"

  if [ "$_msasl_mode" = "on" ]; then
    step "Open SSH login  ${PICKED_ACCOUNT}"
    hint "This lets the account connect over SSH."
    if [ "$PICKED_ACCOUNT" = "root" ]; then
      hint "Root SSH will open for keys only. Password login stays a separate choice."
    else
      hint "Key login becomes available. Password login stays closed unless you open it separately."
    fi
    ask_yn "Open SSH login for ${PICKED_ACCOUNT}?" "y" || return 0
  else
    step "Close SSH login  ${PICKED_ACCOUNT}"
    hint "This blocks SSH for the account. The account itself stays on the server."
    hint "The password still works for sudo and the provider Recovery Console."
    if [ "$PICKED_ACCOUNT" = "$_msasl_current" ]; then
      bad "This is the saved login for this server. Switch the alias to another user first."
      return 0
    fi
    if [ "$PICKED_ACCOUNT" = "root" ]; then
      warn_box \
        "Closing root SSH also blocks provider Web Consoles that sign in as root." \
        "DigitalOcean Web Console needs root SSH. Recovery Console does not."
      ask_yn "Close SSH login for root anyway?" "n" || return 0
    else
      ask_yn "Close SSH login for ${PICKED_ACCOUNT}?" "n" || return 0
    fi
  fi

  if [ "$_msasl_mode" = "on" ] && [ "${ACCOUNT_SSHPW-}" = "yes" ]; then
    _msasl_pw="allow"
  fi

  remote_root_stdin "$_msasl_alias" <<EOF || { bad "Could not update SSH login for ${PICKED_ACCOUNT}."; return 1; }
login=$(shell_quote "$PICKED_ACCOUNT")
ssh_mode=$(shell_quote "$_msasl_mode")
pw_mode=$(shell_quote "$_msasl_pw")
dropin=/etc/ssh/sshd_config.d/01-ssh-setup-accounts.conf
cfg=/etc/ssh/sshd_config
mkdir -p /etc/ssh/sshd_config.d
if ! grep -Eq '^[[:space:]]*Include[[:space:]]+/etc/ssh/sshd_config\\.d/\\*\\.conf' "\$cfg"; then
  bak="\${cfg}.bak.ssh-setup.\$(date +%Y%m%d%H%M%S)"
  cp "\$cfg" "\$bak"
  printf '\nInclude /etc/ssh/sshd_config.d/*.conf\n' >> "\$cfg"
  printf '%s\n' "\$bak" > /etc/ssh/sshd_config.ssh-setup-backup
fi
rules="\${dropin}.rules"
: > "\$rules"
if [ -f "\$dropin" ]; then
  awk -v skip="\$login" '
    /^# ssh-setup-account / && \$3 != skip {
      user=\$3
      if (\$4 == "allow" || \$4 == "deny") { ssh="on"; pw=\$4 }
      else { ssh=\$4; pw=\$5; if (pw == "") pw="deny" }
      print user, ssh, pw
    }
  ' "\$dropin" >> "\$rules"
fi
printf '%s %s %s\n' "\$login" "\$ssh_mode" "\$pw_mode" >> "\$rules"
tmp="\${dropin}.tmp"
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
} > "\$tmp"
rm -f "\$rules"
if [ -f "\$dropin" ]; then
  cp "\$dropin" "\${dropin}.bak"
fi
mv "\$tmp" "\$dropin"
chmod 644 "\$dropin"
restore_accounts_dropin() {
  if [ -f "\${dropin}.bak" ]; then
    mv "\${dropin}.bak" "\$dropin"
  else
    rm -f "\$dropin"
  fi
}
if ! sshd -t; then
  restore_accounts_dropin
  exit 1
fi
if [ "\$ssh_mode" = on ]; then
  if [ "\$login" = root ]; then
    sshd -T -C user=root,host=localhost,addr=127.0.0.1 2>/dev/null | grep -Eqi '^permitrootlogin (yes|prohibit-password|without-password)\$' || {
      restore_accounts_dropin
      exit 1
    }
  else
    sshd -T -C user="\$login",host=localhost,addr=127.0.0.1 2>/dev/null | grep -qi '^pubkeyauthentication yes\$' || {
      restore_accounts_dropin
      exit 1
    }
  fi
else
  if [ "\$login" = root ]; then
    sshd -T -C user=root,host=localhost,addr=127.0.0.1 2>/dev/null | grep -qi '^permitrootlogin no\$' || {
      restore_accounts_dropin
      exit 1
    }
  else
    sshd -T -C user="\$login",host=localhost,addr=127.0.0.1 2>/dev/null | grep -qi '^pubkeyauthentication no\$' || {
      restore_accounts_dropin
      exit 1
    }
  fi
fi
rm -f "\${dropin}.bak"
if command -v systemctl >/dev/null 2>&1 && systemctl cat ssh.service >/dev/null 2>&1; then
  systemctl reload ssh
elif command -v systemctl >/dev/null 2>&1 && systemctl cat sshd.service >/dev/null 2>&1; then
  systemctl reload sshd
elif command -v service >/dev/null 2>&1; then
  service ssh reload || service sshd reload
else
  restore_accounts_dropin
  exit 1
fi
EOF

  if [ "$_msasl_mode" = "on" ]; then
    ok "SSH login is open for ${PICKED_ACCOUNT}."
  else
    ok "SSH login is closed for ${PICKED_ACCOUNT}."
  fi
}

manage_set_account_ssh_password() {
  _msasp_alias="$1"
  _msasp_mode="$2"
  _msasp_current="$(config_value "$_msasp_alias" User)"

  if [ "$_msasp_mode" = "allow" ]; then
    step "Open SSH password login  ${PICKED_ACCOUNT}"
    hint "This lets the selected account sign in over SSH with its password."
    hint "Key login stays available. The account password itself is not changed."
  else
    step "Close SSH password login  ${PICKED_ACCOUNT}"
    hint "This blocks SSH password login for the selected account."
    hint "Key login stays available. The account password still works for sudo and Recovery Console."
  fi

  if [ "$_msasp_mode" = "allow" ]; then
    if [ "${ACCOUNT_LOCKED-}" = "yes" ]; then
      warn "This account password is locked. SSH password login will not work until the password is unlocked."
    fi
    if [ "$PICKED_ACCOUNT" = "root" ]; then
      warn_box \
        "Allowing root SSH password login is unsafe." \
        "Anyone who knows the root password could try to sign in over the network."
      ask_yn "Allow SSH password login for root anyway?" "n" || return 0
    else
      warn "Password SSH is weaker than key login."
      hint "Audit will report this account as still able to sign in without a key."
      ask_yn "Allow SSH password login for ${PICKED_ACCOUNT}?" "n" || return 0
    fi
  else
    if [ "$PICKED_ACCOUNT" = "$_msasp_current" ]; then
      hint "This saved connection already uses a key, so it can keep working."
    fi
    ask_yn "Deny SSH password login for ${PICKED_ACCOUNT}?" "y" || return 0
  fi

  remote_root_stdin "$_msasp_alias" <<EOF || { bad "Could not update SSH password login for ${PICKED_ACCOUNT}."; return 1; }
login=$(shell_quote "$PICKED_ACCOUNT")
mode=$(shell_quote "$_msasp_mode")
dropin=/etc/ssh/sshd_config.d/01-ssh-setup-accounts.conf
cfg=/etc/ssh/sshd_config
mkdir -p /etc/ssh/sshd_config.d
if ! grep -Eq '^[[:space:]]*Include[[:space:]]+/etc/ssh/sshd_config\\.d/\\*\\.conf' "\$cfg"; then
  bak="\${cfg}.bak.ssh-setup.\$(date +%Y%m%d%H%M%S)"
  cp "\$cfg" "\$bak"
  printf '\nInclude /etc/ssh/sshd_config.d/*.conf\n' >> "\$cfg"
  printf '%s\n' "\$bak" > /etc/ssh/sshd_config.ssh-setup-backup
fi
rules="\${dropin}.rules"
: > "\$rules"
if [ -f "\$dropin" ]; then
  awk -v skip="\$login" '
    /^# ssh-setup-account / && \$3 != skip {
      user=\$3
      if (\$4 == "allow" || \$4 == "deny") { ssh="on"; pw=\$4 }
      else { ssh=\$4; pw=\$5; if (pw == "") pw="deny" }
      print user, ssh, pw
    }
  ' "\$dropin" >> "\$rules"
fi
printf '%s on %s\n' "\$login" "\$mode" >> "\$rules"
tmp="\${dropin}.tmp"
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
} > "\$tmp"
rm -f "\$rules"
if [ -f "\$dropin" ]; then
  cp "\$dropin" "\${dropin}.bak"
fi
mv "\$tmp" "\$dropin"
chmod 644 "\$dropin"
restore_accounts_dropin() {
  if [ -f "\${dropin}.bak" ]; then
    mv "\${dropin}.bak" "\$dropin"
  else
    rm -f "\$dropin"
  fi
}
if ! sshd -t; then
  restore_accounts_dropin
  exit 1
fi
if [ "\$mode" = allow ]; then
  sshd -T -C user="\$login",host=localhost,addr=127.0.0.1 2>/dev/null | grep -qi '^passwordauthentication yes\$' || {
    restore_accounts_dropin
    exit 1
  }
  if [ "\$login" = root ]; then
    sshd -T -C user=root,host=localhost,addr=127.0.0.1 2>/dev/null | grep -qi '^permitrootlogin yes\$' || {
      restore_accounts_dropin
      exit 1
    }
  fi
else
  sshd -T -C user="\$login",host=localhost,addr=127.0.0.1 2>/dev/null | grep -qi '^passwordauthentication no\$' || {
    restore_accounts_dropin
    exit 1
  }
fi
rm -f "\${dropin}.bak"
if command -v systemctl >/dev/null 2>&1 && systemctl cat ssh.service >/dev/null 2>&1; then
  systemctl reload ssh
elif command -v systemctl >/dev/null 2>&1 && systemctl cat sshd.service >/dev/null 2>&1; then
  systemctl reload sshd
elif command -v service >/dev/null 2>&1; then
  service ssh reload || service sshd reload
else
  restore_accounts_dropin
  exit 1
fi
EOF

  if [ "$_msasp_mode" = "allow" ]; then
    ok "SSH password login is allowed for ${PICKED_ACCOUNT}."
  else
    ok "SSH password login is denied for ${PICKED_ACCOUNT}."
  fi
}

manage_delete_account() {
  _mda_alias="$1"
  _mda_current="$(config_value "$_mda_alias" User)"
  _mda_home="no"

  step "Delete account  ${PICKED_ACCOUNT}"
  if [ "$PICKED_ACCOUNT" = "root" ]; then
    bad "root cannot be deleted."
    return 0
  fi
  if [ "$PICKED_ACCOUNT" = "$_mda_current" ]; then
    bad "This is the saved login for this server. Switch the alias to another user first."
    return 0
  fi
  if cloud_login_user "$PICKED_ACCOUNT"; then
    warn_box \
      "${PICKED_ACCOUNT} is a common cloud login." \
      "Provider docs and Recovery Console often use this account." \
      "Delete it only if you are sure you no longer need it."
  fi
  hint "Type the account name to confirm deletion."
  ask "Account name" ""
  if [ "$REPLY" != "$PICKED_ACCOUNT" ]; then
    warn "The name did not match. The account was not deleted."
    return 0
  fi
  ask_yn "Also delete the home directory of ${PICKED_ACCOUNT}?" "n" && _mda_home="yes"
  remote_root_stdin "$_mda_alias" <<EOF || { bad "Could not delete ${PICKED_ACCOUNT}. The account may still be logged in."; return 1; }
login=$(shell_quote "$PICKED_ACCOUNT")
remove_home=$(shell_quote "$_mda_home")
if command -v userdel >/dev/null 2>&1; then
  if [ "\$remove_home" = yes ]; then
    userdel -r "\$login"
  else
    userdel "\$login"
  fi
elif command -v deluser >/dev/null 2>&1; then
  if [ "\$remove_home" = yes ]; then
    deluser --remove-home "\$login"
  else
    deluser "\$login"
  fi
else
  exit 1
fi
dropin=/etc/ssh/sshd_config.d/01-ssh-setup-accounts.conf
if [ -f "\$dropin" ]; then
  rules="\${dropin}.rules"
  : > "\$rules"
  awk -v skip="\$login" '
    /^# ssh-setup-account / && \$3 != skip {
      user=\$3
      if (\$4 == "allow" || \$4 == "deny") { ssh="on"; pw=\$4 }
      else { ssh=\$4; pw=\$5; if (pw == "") pw="deny" }
      print user, ssh, pw
    }
  ' "\$dropin" >> "\$rules"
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
    } > "\$dropin"
    chmod 644 "\$dropin"
  else
    rm -f "\$dropin"
  fi
  rm -f "\$rules"
  sshd -t
  if command -v systemctl >/dev/null 2>&1 && systemctl cat ssh.service >/dev/null 2>&1; then
    systemctl reload ssh
  elif command -v systemctl >/dev/null 2>&1 && systemctl cat sshd.service >/dev/null 2>&1; then
    systemctl reload sshd
  elif command -v service >/dev/null 2>&1; then
    service ssh reload || service sshd reload
  fi
fi
EOF
  ok "Deleted account ${PICKED_ACCOUNT}."
}

manage_account_menu() {
  _macm_alias="$1"
  _macm_current="$(config_value "$_macm_alias" User)"
  _macm_count=0
  _macm_action=""

  while :; do
    if ! load_picked_account_state "$_macm_alias"; then
      bad "Could not read ${PICKED_ACCOUNT}."
      pause
      return 0
    fi

    page "Account  ${PICKED_ACCOUNT}" "$(alias_login "$_macm_alias")"
    kv "Sudo" "$ACCOUNT_SUDO"
    kv "Password locked" "$ACCOUNT_LOCKED"
    kv "Keys" "$ACCOUNT_KEYS"
    kv "SSH login" "$ACCOUNT_SSHLOGIN"
    kv "SSH password" "$ACCOUNT_SSHPW"
    if [ "$PICKED_ACCOUNT" = "$_macm_current" ]; then
      hint "This is the saved login for this server."
    fi
    hint "Account passwords are for sudo and the provider Recovery Console."
    hint "SSH login controls whether this account can connect at all. Password login is a separate switch."
    blank
    show_menu_error

    _macm_count=0
    _macm_count=$((_macm_count + 1))
    eval "_macm_act_${_macm_count}=password"
    menu_item "$_macm_count" "Change password" default

    if [ "$PICKED_ACCOUNT" != "root" ]; then
      _macm_count=$((_macm_count + 1))
      if [ "$ACCOUNT_SUDO" = "yes" ]; then
        eval "_macm_act_${_macm_count}=remove_sudo"
        menu_item "$_macm_count" "Remove sudo"
      else
        eval "_macm_act_${_macm_count}=grant_sudo"
        menu_item "$_macm_count" "Grant sudo"
      fi
    fi

    _macm_count=$((_macm_count + 1))
    if [ "$ACCOUNT_LOCKED" = "yes" ]; then
      eval "_macm_act_${_macm_count}=unlock"
      menu_item "$_macm_count" "Unlock password"
    else
      eval "_macm_act_${_macm_count}=lock"
      menu_item "$_macm_count" "Lock password"
    fi

    if [ "$ACCOUNT_SSHLOGIN" = "yes" ]; then
      _macm_count=$((_macm_count + 1))
      eval "_macm_act_${_macm_count}=ssh_close"
      menu_item "$_macm_count" "Close SSH login"
    else
      _macm_count=$((_macm_count + 1))
      eval "_macm_act_${_macm_count}=ssh_open"
      menu_item "$_macm_count" "Open SSH login"
    fi

    if [ "$ACCOUNT_SSHLOGIN" = "yes" ]; then
      if [ "$ACCOUNT_SSHPW" = "yes" ]; then
        _macm_count=$((_macm_count + 1))
        eval "_macm_act_${_macm_count}=ssh_deny"
        menu_item "$_macm_count" "Close SSH password login"
      elif [ "$ACCOUNT_SSHPW" = "no" ]; then
        _macm_count=$((_macm_count + 1))
        eval "_macm_act_${_macm_count}=ssh_allow"
        menu_item "$_macm_count" "Open SSH password login"
      else
        _macm_count=$((_macm_count + 1))
        eval "_macm_act_${_macm_count}=ssh_allow"
        menu_item "$_macm_count" "Open SSH password login"
        _macm_count=$((_macm_count + 1))
        eval "_macm_act_${_macm_count}=ssh_deny"
        menu_item "$_macm_count" "Close SSH password login"
      fi
    fi

    if [ "$PICKED_ACCOUNT" != "root" ]; then
      _macm_count=$((_macm_count + 1))
      eval "_macm_act_${_macm_count}=delete"
      menu_item "$_macm_count" "Delete this account"
    fi

    menu_back
    menu_help
    ask "Select" "1"
    if is_back "$REPLY"; then
      UI_READY_CLEAR=1
      return 0
    fi
    case "$REPLY" in
      ''|*[!0-9]*)
        unknown
        continue
        ;;
    esac
    if [ "$REPLY" -lt 1 ] || [ "$REPLY" -gt "$_macm_count" ]; then
      unknown
      continue
    fi
    eval "_macm_action=\$_macm_act_${REPLY}"
    case "$_macm_action" in
      password) manage_change_account_password "$_macm_alias" || true; pause ;;
      grant_sudo) manage_grant_account_sudo "$_macm_alias" || true; pause ;;
      remove_sudo) manage_remove_account_sudo "$_macm_alias" || true; pause ;;
      lock) manage_lock_account "$_macm_alias" || true; pause ;;
      unlock) manage_unlock_account "$_macm_alias" || true; pause ;;
      ssh_open) manage_set_account_ssh_login "$_macm_alias" "on" || true; pause ;;
      ssh_close) manage_set_account_ssh_login "$_macm_alias" "off" || true; pause ;;
      ssh_allow) manage_set_account_ssh_password "$_macm_alias" "allow" || true; pause ;;
      ssh_deny) manage_set_account_ssh_password "$_macm_alias" "deny" || true; pause ;;
      delete)
        manage_delete_account "$_macm_alias" || true
        if ! load_picked_account_state "$_macm_alias"; then
          pause
          return 0
        fi
        pause
        ;;
      *) unknown ;;
    esac
  done
}

manage_accounts_menu() {
  _mam_alias="$1"

  if ! ensure_remote_sudo "$_mam_alias"; then
    warn "Account management needs sudo."
    pause
    return 0
  fi

  while :; do
    page "Manage accounts  ${_mam_alias}" "$(alias_login "$_mam_alias")"
    hint "Choose an account. The next screen shows only the actions that fit that account."
    blank
    show_menu_error
    if ! pick_account "$_mam_alias" "Account number"; then
      if is_back "$REPLY"; then
        UI_READY_CLEAR=1
        return 0
      fi
      pause
      continue
    fi
    manage_account_menu "$_mam_alias"
  done
}

write_accounts_dropin() {
  _wad_path="$1"
  _wad_rules="$2"
  _wad_user=""
  _wad_ssh=""
  _wad_pw=""
  _wad_rule=""

  if [ ! -s "$_wad_rules" ]; then
    rm -f "$_wad_path"
    return 0
  fi

  {
    printf '%s\n' '# Generated by ssh-setup. Per-account SSH rules.'
    while read -r _wad_user _wad_ssh _wad_pw; do
      [ -n "$_wad_user" ] || continue
      if [ "$_wad_ssh" = allow ] || [ "$_wad_ssh" = deny ]; then
        _wad_pw="$_wad_ssh"
        _wad_ssh="on"
      fi
      [ -n "$_wad_pw" ] || _wad_pw="deny"
      printf '# ssh-setup-account %s %s %s\n' "$_wad_user" "$_wad_ssh" "$_wad_pw"
    done < "$_wad_rules"
    while read -r _wad_user _wad_ssh _wad_pw; do
      [ -n "$_wad_user" ] || continue
      if [ "$_wad_ssh" = allow ] || [ "$_wad_ssh" = deny ]; then
        _wad_pw="$_wad_ssh"
        _wad_ssh="on"
      fi
      [ -n "$_wad_pw" ] || _wad_pw="deny"
      printf 'Match User %s\n' "$_wad_user"
      if [ "$_wad_ssh" = off ]; then
        if [ "$_wad_user" = root ]; then
          printf '%s\n' '    PermitRootLogin no'
        fi
        printf '%s\n' '    PubkeyAuthentication no'
        printf '%s\n' '    PasswordAuthentication no'
        printf '%s\n' '    KbdInteractiveAuthentication no'
      else
        if [ "$_wad_user" = root ]; then
          if [ "$_wad_pw" = allow ]; then
            printf '%s\n' '    PermitRootLogin yes'
          else
            printf '%s\n' '    PermitRootLogin prohibit-password'
          fi
        fi
        printf '%s\n' '    PubkeyAuthentication yes'
        if [ "$_wad_pw" = allow ]; then
          printf '%s\n' '    PasswordAuthentication yes'
          printf '%s\n' '    KbdInteractiveAuthentication yes'
        else
          printf '%s\n' '    PasswordAuthentication no'
          printf '%s\n' '    KbdInteractiveAuthentication no'
        fi
      fi
    done < "$_wad_rules"
  } > "$_wad_path"
  chmod 644 "$_wad_path"
}
