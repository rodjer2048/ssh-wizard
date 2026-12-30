# Ubuntu/Debian package updates, auto-updates, and installs.

PACKAGES_OS_ID=""
PACKAGES_OS_NAME=""
PACKAGES_OS_LIKE=""
PACKAGES_OS_APT=""
PACKAGES_REBOOT_REQUIRED="no"
PACKAGES_PENDING_COUNT=0
PACKAGES_OUT=""

packages_value() {
  _pv_raw="$1"
  _pv_key="$2"
  printf '%s\n' "$_pv_raw" | awk -F= -v key="$_pv_key" '$1 == key { print substr($0, length(key) + 2); exit }'
}

packages_supported_id() {
  _psi_id="$1"
  _psi_like="$2"
  case "$_psi_id" in
    ubuntu|debian) return 0 ;;
  esac
  case " ${_psi_like} " in
    *" ubuntu "*|*" debian "*) return 0 ;;
  esac
  return 1
}

packages_capture() {
  _pc_alias="$1"
  _pc_tmp="$(mktemp "${TMPDIR:-/tmp}/ssh-setup-pkg.XXXXXX")"
  if ! remote_root_stdin "$_pc_alias" > "$_pc_tmp"; then
    PACKAGES_OUT="$(cat "$_pc_tmp" 2>/dev/null || true)"
    rm -f "$_pc_tmp"
    return 1
  fi
  PACKAGES_OUT="$(cat "$_pc_tmp")"
  rm -f "$_pc_tmp"
  return 0
}

packages_detect() {
  _pd_alias="$1"
  PACKAGES_OS_ID=""
  PACKAGES_OS_NAME=""
  PACKAGES_OS_LIKE=""
  PACKAGES_OS_APT="no"

  if ! packages_capture "$_pd_alias" <<'EOF'
id=unknown
name=unknown
like=""
apt=no
if [ -f /etc/os-release ]; then
  . /etc/os-release
  id="${ID:-unknown}"
  name="${PRETTY_NAME:-$id}"
  like="${ID_LIKE:-}"
fi
if command -v apt-get >/dev/null 2>&1; then
  apt=yes
fi
printf 'ID=%s\n' "$id"
printf 'NAME=%s\n' "$name"
printf 'LIKE=%s\n' "$like"
printf 'APT=%s\n' "$apt"
EOF
  then
    bad "Could not detect the server operating system."
    return 1
  fi

  PACKAGES_OS_ID="$(packages_value "$PACKAGES_OUT" ID)"
  PACKAGES_OS_NAME="$(packages_value "$PACKAGES_OUT" NAME)"
  PACKAGES_OS_LIKE="$(packages_value "$PACKAGES_OUT" LIKE)"
  PACKAGES_OS_APT="$(packages_value "$PACKAGES_OUT" APT)"
  [ -n "$PACKAGES_OS_ID" ] || PACKAGES_OS_ID="unknown"
  [ -n "$PACKAGES_OS_NAME" ] || PACKAGES_OS_NAME="$PACKAGES_OS_ID"
  [ -n "$PACKAGES_OS_APT" ] || PACKAGES_OS_APT="no"
  return 0
}

packages_require_supported() {
  _prs_alias="$1"

  if ! ensure_remote_sudo "$_prs_alias"; then
    warn "Package actions need sudo."
    return 1
  fi
  if ! packages_detect "$_prs_alias"; then
    return 1
  fi
  if [ "$PACKAGES_OS_APT" != "yes" ] || ! packages_supported_id "$PACKAGES_OS_ID" "$PACKAGES_OS_LIKE"; then
    bad "This first version supports Ubuntu and Debian only."
    kv "Detected" "$PACKAGES_OS_NAME"
    hint "Alpine, RHEL, and other systems are not supported yet."
    return 1
  fi
  return 0
}

packages_print_reboot_state() {
  _pprs_raw="$1"
  _pprs_required="$(packages_value "$_pprs_raw" REBOOT)"
  _pprs_pkgs="$(packages_value "$_pprs_raw" REBOOT_PKGS)"

  PACKAGES_REBOOT_REQUIRED="no"
  if [ "$_pprs_required" = "yes" ]; then
    PACKAGES_REBOOT_REQUIRED="yes"
    warn "A reboot is required before some updates take effect."
    hint "The server is still running the old kernel or libraries until it restarts."
    if [ -n "$_pprs_pkgs" ]; then
      kv "Packages" "$_pprs_pkgs"
    fi
    hint "The provider console remains the emergency path if SSH does not return."
  else
    ok "No reboot is required right now."
  fi
}

packages_read_reboot_state() {
  _prrs_alias="$1"
  if ! packages_capture "$_prrs_alias" <<'EOF'
if [ -f /var/run/reboot-required ]; then
  printf 'REBOOT=yes\n'
else
  printf 'REBOOT=no\n'
fi
if [ -f /var/run/reboot-required.pkgs ]; then
  pkgs="$(tr '\n' ' ' < /var/run/reboot-required.pkgs | sed 's/[[:space:]]*$//')"
  printf 'REBOOT_PKGS=%s\n' "$pkgs"
else
  printf 'REBOOT_PKGS=\n'
fi
EOF
  then
    bad "Could not check whether a reboot is needed."
    return 1
  fi
  packages_print_reboot_state "$PACKAGES_OUT"
  return 0
}

packages_wait_for_server() {
  _pwfs_alias="$1"
  _pwfs_i=0

  info "Waiting for the server to come back..."
  hint "This can take a minute after a reboot."
  while [ "$_pwfs_i" -lt 36 ]; do
    sleep 5
    if ssh -o BatchMode=yes -o ConnectTimeout=5 "$_pwfs_alias" "echo ssh-setup-up" >/dev/null 2>&1; then
      ok "The server is back."
      if client_ssh "$_pwfs_alias" "echo key-login-ok"; then
        ok "Key login works after the reboot."
        return 0
      fi
      bad "The server answered, but key login failed."
      return 1
    fi
    _pwfs_i=$((_pwfs_i + 1))
  done
  bad "The server did not come back in time."
  hint "If SSH does not return, use the provider console."
  return 1
}

packages_reboot_now() {
  _prn_alias="$1"

  warn_box \
    "The server will reboot now." \
    "This SSH session will drop." \
    "Keep the provider console available in case SSH does not return."
  if ! ask_yn "Reboot ${_prn_alias} now?" "n"; then
    info "Reboot skipped. The server still needs a restart later."
    return 0
  fi

  info "Rebooting ${_prn_alias}..."
  remote_root_stdin "$_prn_alias" <<'EOF' || true
if command -v systemctl >/dev/null 2>&1; then
  systemctl reboot
elif command -v shutdown >/dev/null 2>&1; then
  shutdown -r now
else
  reboot
fi
EOF
  packages_wait_for_server "$_prn_alias"
}

packages_offer_reboot() {
  _por_alias="$1"
  if ! packages_read_reboot_state "$_por_alias"; then
    return 1
  fi
  if [ "$PACKAGES_REBOOT_REQUIRED" = "yes" ]; then
    packages_reboot_now "$_por_alias" || true
  fi
  return 0
}

packages_show_pending() {
  _psp_alias="$1"

  step "Pending updates  ${_psp_alias}"
  hint "Refreshing package lists on the server."
  if ! packages_capture "$_psp_alias" <<'EOF'
export DEBIAN_FRONTEND=noninteractive
export NEEDRESTART_MODE=a
if ! apt-get update -qq; then
  echo 'UPDATE=fail'
  exit 1
fi
echo 'UPDATE=ok'
count="$(apt-get -s -o Debug::NoLocking=1 upgrade 2>/dev/null | awk '/^Inst / { n++ } END { print n+0 }')"
printf 'COUNT=%s\n' "$count"
if [ -x /usr/lib/update-notifier/apt-check ]; then
  check="$(/usr/lib/update-notifier/apt-check 2>&1 || true)"
  printf 'APT_CHECK=%s\n' "$check"
fi
echo 'LIST_BEGIN'
if apt list --upgradable >/dev/null 2>&1; then
  apt list --upgradable 2>/dev/null | awk 'NR>1 && NF { print }'
else
  apt-get -s upgrade 2>/dev/null | awk '/^Inst / { print $2 }'
fi
echo 'LIST_END'
avail="$(df -Pk / | awk 'NR==2 { print $4 }')"
printf 'DISK_KB=%s\n' "${avail:-0}"
EOF
  then
    bad "Could not refresh or read pending updates."
    if [ -n "$PACKAGES_OUT" ]; then
      printf '%s\n' "$PACKAGES_OUT" | while IFS= read -r _psp_line; do
        hint "$_psp_line"
      done
    fi
    return 1
  fi

  _psp_count="$(packages_value "$PACKAGES_OUT" COUNT)"
  _psp_check="$(packages_value "$PACKAGES_OUT" APT_CHECK)"
  _psp_disk="$(packages_value "$PACKAGES_OUT" DISK_KB)"
  case "$_psp_count" in
    ''|*[!0-9]*) _psp_count=0 ;;
  esac
  PACKAGES_PENDING_COUNT="$_psp_count"
  case "$_psp_disk" in
    ''|*[!0-9]*) _psp_disk=0 ;;
  esac

  kv "Server" "$PACKAGES_OS_NAME"
  if [ "$_psp_count" -eq 0 ]; then
    ok "No pending package updates."
  elif [ "$_psp_count" -eq 1 ]; then
    warn "1 package can be updated."
  else
    warn "${_psp_count} packages can be updated."
  fi

  if [ -n "$_psp_check" ]; then
    _psp_sec="$(printf '%s' "$_psp_check" | awk -F';' '{ print $2 }')"
    case "$_psp_sec" in
      ''|*[!0-9]*) ;;
      0) ok "No security updates are waiting." ;;
      1) warn "1 security update is waiting." ;;
      *) warn "${_psp_sec} security updates are waiting." ;;
    esac
  fi

  if [ -n "$_psp_disk" ] && [ "$_psp_disk" -lt 204800 ] 2>/dev/null; then
    warn "Root disk has less than 200 MB free. Updates may fail."
  fi

  if [ "$_psp_count" -gt 0 ]; then
    section "Packages"
    printf '%s\n' "$PACKAGES_OUT" | awk '
      $0 == "LIST_BEGIN" { show=1; next }
      $0 == "LIST_END" { show=0; next }
      show { print }
    ' | awk 'NR<=40 { print }'
    if [ "$_psp_count" -gt 40 ]; then
      hint "Showing the first 40 packages."
    fi
  fi

  hint "Install now applies all pending updates."
  hint "Security auto-updates later apply security updates only."
  return 0
}

packages_install_updates() {
  _piu_alias="$1"

  step "Install updates  ${_piu_alias}"
  hint "This installs the pending Ubuntu/Debian updates on the server."
  hint "It does not reboot by itself."
  if ! ask_yn "Install updates on ${_piu_alias} now?" "y"; then
    cancelled
    return 1
  fi

  info "Installing updates. This can take a few minutes."
  if ! remote_root_stdin "$_piu_alias" <<'EOF'
export DEBIAN_FRONTEND=noninteractive
export NEEDRESTART_MODE=a
apt-get update
apt-get -y -o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold upgrade
EOF
  then
    bad "Package updates did not finish."
    hint "Another package manager may be running, or the server may be out of disk space."
    return 1
  fi
  ok "Updates installed."
  return 0
}

packages_unattended_status() {
  _pus_alias="$1"

  step "Auto-update status  ${_pus_alias}"
  if ! packages_capture "$_pus_alias" <<'EOF'
installed=no
if dpkg -s unattended-upgrades >/dev/null 2>&1; then
  installed=yes
fi
printf 'INSTALLED=%s\n' "$installed"
lists="$(apt-config dump 2>/dev/null | awk -F\" '/APT::Periodic::Update-Package-Lists/ { print $2; exit }')"
auto="$(apt-config dump 2>/dev/null | awk -F\" '/APT::Periodic::Unattended-Upgrade/ { print $2; exit }')"
reboot="$(apt-config dump 2>/dev/null | awk -F\" '/Unattended-Upgrade::Automatic-Reboot / { print $2; exit }')"
reboot_time="$(apt-config dump 2>/dev/null | awk -F\" '/Unattended-Upgrade::Automatic-Reboot-Time/ { print $2; exit }')"
printf 'LISTS=%s\n' "${lists:-0}"
printf 'AUTO=%s\n' "${auto:-0}"
printf 'REBOOT_AUTO=%s\n' "${reboot:-false}"
printf 'REBOOT_TIME=%s\n' "${reboot_time:-}"
if [ -f /var/log/unattended-upgrades/unattended-upgrades.log ]; then
  last="$(tail -n 1 /var/log/unattended-upgrades/unattended-upgrades.log 2>/dev/null || true)"
  printf 'LAST_LOG=%s\n' "$last"
else
  printf 'LAST_LOG=\n'
fi
if [ -f /var/run/reboot-required ]; then
  printf 'REBOOT=yes\n'
else
  printf 'REBOOT=no\n'
fi
if [ -f /var/run/reboot-required.pkgs ]; then
  pkgs="$(tr '\n' ' ' < /var/run/reboot-required.pkgs | sed 's/[[:space:]]*$//')"
  printf 'REBOOT_PKGS=%s\n' "$pkgs"
else
  printf 'REBOOT_PKGS=\n'
fi
EOF
  then
    bad "Could not read auto-update status."
    return 1
  fi

  kv "Server" "$PACKAGES_OS_NAME"
  if [ "$(packages_value "$PACKAGES_OUT" INSTALLED)" = "yes" ]; then
    ok "unattended-upgrades is installed."
  else
    warn "unattended-upgrades is not installed."
  fi

  if [ "$(packages_value "$PACKAGES_OUT" AUTO)" = "1" ] && [ "$(packages_value "$PACKAGES_OUT" LISTS)" = "1" ]; then
    ok "Security auto-updates are enabled."
  else
    warn "Security auto-updates are not fully enabled."
    kv "Package lists" "$(packages_value "$PACKAGES_OUT" LISTS)"
    kv "Unattended upgrade" "$(packages_value "$PACKAGES_OUT" AUTO)"
  fi

  case "$(packages_value "$PACKAGES_OUT" REBOOT_AUTO)" in
    true|True|1|yes)
      warn "Automatic reboot is enabled."
      _pus_time="$(packages_value "$PACKAGES_OUT" REBOOT_TIME)"
      if [ -n "$_pus_time" ]; then
        kv "Reboot time" "$_pus_time"
      fi
      hint "After a kernel update the server may reboot by itself."
      ;;
    *)
      ok "Automatic reboot is off."
      hint "Kernel updates still need a later manual reboot."
      ;;
  esac

  _pus_last="$(packages_value "$PACKAGES_OUT" LAST_LOG)"
  if [ -n "$_pus_last" ]; then
    kv "Last log" "$_pus_last"
  else
    hint "No unattended-upgrades log was found yet."
  fi

  packages_print_reboot_state "$PACKAGES_OUT"
  return 0
}

packages_enable_unattended() {
  _peu_alias="$1"
  _peu_reboot="$2"
  _peu_time="${3:-04:00}"

  if [ "$_peu_reboot" = "yes" ]; then
    step "Security auto-updates with auto-reboot"
    warn_box \
      "The server may reboot by itself after a kernel update." \
      "SSH will drop during that reboot." \
      "Use this only if an unattended restart is acceptable."
    hint "Default reboot time is 04:00 server time."
    ask "Reboot time HH:MM" "$_peu_time"
    _peu_time="$REPLY"
    if is_back "$_peu_time"; then
      cancelled
      return 1
    fi
    if ! printf '%s' "$_peu_time" | grep -Eq '^([01][0-9]|2[0-3]):[0-5][0-9]$'; then
      warn "Use a 24-hour time such as 04:00."
      return 1
    fi
    if ! ask_yn "Enable security auto-updates and automatic reboot at ${_peu_time}?" "n"; then
      cancelled
      return 1
    fi
  else
    step "Security auto-updates"
    hint "This installs security updates automatically."
    hint "It does not reboot the server. Kernel updates still need a later restart."
    if ! ask_yn "Enable security auto-updates without automatic reboot?" "y"; then
      cancelled
      return 1
    fi
  fi

  if ! remote_root_stdin "$_peu_alias" <<EOF
export DEBIAN_FRONTEND=noninteractive
export NEEDRESTART_MODE=a
reboot_mode=$(shell_quote "$_peu_reboot")
reboot_time=$(shell_quote "$_peu_time")
apt-get update
apt-get -y install unattended-upgrades
mkdir -p /etc/apt/apt.conf.d
cat > /etc/apt/apt.conf.d/20auto-upgrades <<'CONF'
APT::Periodic::Update-Package-Lists "1";
APT::Periodic::Download-Upgradeable-Packages "1";
APT::Periodic::Unattended-Upgrade "1";
APT::Periodic::AutocleanInterval "7";
CONF
if [ "\$reboot_mode" = yes ]; then
  cat > /etc/apt/apt.conf.d/51ssh-setup-unattended.conf <<CONF
// Generated by ssh-setup.
Unattended-Upgrade::Automatic-Reboot "true";
Unattended-Upgrade::Automatic-Reboot-WithUsers "true";
Unattended-Upgrade::Automatic-Reboot-Time "\$reboot_time";
CONF
else
  cat > /etc/apt/apt.conf.d/51ssh-setup-unattended.conf <<'CONF'
// Generated by ssh-setup.
Unattended-Upgrade::Automatic-Reboot "false";
Unattended-Upgrade::Automatic-Reboot-WithUsers "false";
CONF
fi
chmod 644 /etc/apt/apt.conf.d/20auto-upgrades /etc/apt/apt.conf.d/51ssh-setup-unattended.conf
if command -v systemctl >/dev/null 2>&1; then
  systemctl enable unattended-upgrades >/dev/null 2>&1 || true
  systemctl start unattended-upgrades >/dev/null 2>&1 || true
fi
EOF
  then
    bad "Could not enable security auto-updates."
    return 1
  fi

  if [ "$_peu_reboot" = "yes" ]; then
    warn "Security auto-updates are on, with automatic reboot at ${_peu_time}."
  else
    ok "Security auto-updates are on. Automatic reboot is off."
  fi
  return 0
}

packages_recommended() {
  _pr_alias="$1"

  step "Recommended updates  ${_pr_alias}"
  hint "This installs pending updates, then turns on security auto-updates."
  hint "Automatic reboot stays off. If a reboot is needed, this program will ask."
  if ! packages_show_pending "$_pr_alias"; then
    pause
    return 0
  fi
  blank
  if [ "${PACKAGES_PENDING_COUNT:-0}" -gt 0 ]; then
    if ! packages_install_updates "$_pr_alias"; then
      pause
      return 0
    fi
  else
    ok "No updates to install right now."
  fi
  if ! packages_enable_unattended "$_pr_alias" "no"; then
    packages_offer_reboot "$_pr_alias" || true
    pause
    return 0
  fi
  packages_offer_reboot "$_pr_alias" || true
  pause
}

packages_pkg_installed() {
  _ppi_alias="$1"
  _ppi_pkg="$2"
  client_ssh "$_ppi_alias" "dpkg -s $(shell_quote "$_ppi_pkg") >/dev/null 2>&1"
}

packages_install_named() {
  _pin_alias="$1"
  _pin_pkg="$2"
  _pin_label="${3:-$2}"

  if packages_pkg_installed "$_pin_alias" "$_pin_pkg"; then
    ok "${_pin_label} is already installed."
    return 0
  fi
  info "Installing ${_pin_label}..."
  if ! remote_root_stdin "$_pin_alias" <<EOF
export DEBIAN_FRONTEND=noninteractive
export NEEDRESTART_MODE=a
pkg=$(shell_quote "$_pin_pkg")
apt-get update
apt-get -y install "\$pkg"
EOF
  then
    bad "Could not install ${_pin_label}."
    return 1
  fi
  ok "Installed ${_pin_label}."
  return 0
}

packages_basic_status() {
  _pbs_alias="$1"
  _pbs_user="$(config_value "$_pbs_alias" User)"
  if ! packages_capture "$_pbs_alias" <<EOF
user=$(shell_quote "$_pbs_user")
for pkg in git gh vim python3-pip htop tmux curl ca-certificates zsh; do
  if dpkg -s "\$pkg" >/dev/null 2>&1; then
    printf 'PKG %s installed\n' "\$pkg"
  else
    printf 'PKG %s missing\n' "\$pkg"
  fi
done
home="\$(getent passwd "\$user" | awk -F: '{ print \$6 }')"
shell="\$(getent passwd "\$user" | awk -F: '{ print \$7 }')"
printf 'ZSH_HOME=%s\n' "\$home"
printf 'ZSH_SHELL=%s\n' "\$shell"
if [ -n "\$home" ] && [ -f "\$home/.zshrc" ] && grep -q '^# ssh-setup zsh' "\$home/.zshrc"; then
  printf 'ZSH_CONFIG=ready\n'
elif [ -n "\$home" ] && [ -f "\$home/.zshrc" ]; then
  printf 'ZSH_CONFIG=kept\n'
else
  printf 'ZSH_CONFIG=missing\n'
fi
if [ -n "\$home" ] && [ -f "\$home/.vimrc" ] && grep -q '^" ssh-setup vim' "\$home/.vimrc"; then
  printf 'VIM_CONFIG=ready\n'
elif [ -n "\$home" ] && [ -f "\$home/.vimrc" ]; then
  printf 'VIM_CONFIG=kept\n'
else
  printf 'VIM_CONFIG=missing\n'
fi
if [ -f /usr/local/share/zsh/plugins/zsh-vi-mode/zsh-vi-mode.plugin.zsh ]; then
  printf 'ZSH_VIMODE=yes\n'
else
  printf 'ZSH_VIMODE=no\n'
fi
EOF
  then
    return 1
  fi
  printf '%s\n' "$PACKAGES_OUT"
}

packages_basic_state() {
  _pbst_raw="$1"
  _pbst_pkg="$2"
  printf '%s\n' "$_pbst_raw" | awk -v pkg="$_pbst_pkg" '$1 == "PKG" && $2 == pkg { print $3; exit }'
}

packages_install_basic_list() {
  _pibl_alias="$1"
  shift
  _pibl_failed=0
  for _pibl_pkg in "$@"; do
    packages_install_named "$_pibl_alias" "$_pibl_pkg" "$_pibl_pkg" || _pibl_failed=1
  done
  if [ "$_pibl_failed" -eq 0 ]; then
    ok "Basic package install finished."
  else
    warn "Some basic packages were not installed."
  fi
}

packages_install_basic_all() {
  _piba_alias="$1"
  step "Install all basic packages"
  hint "git, gh, vim, pip, htop, tmux, curl, ca-certificates, zsh with vi-mode"
  if ! ask_yn "Install all basic packages on ${_piba_alias}?" "y"; then
    cancelled
    return 0
  fi
  packages_install_basic_list "$_piba_alias" git vim python3-pip python3-venv htop tmux curl ca-certificates
  packages_ensure_gh "$_piba_alias" || true
  packages_setup_vim "$_piba_alias" || true
  packages_setup_zsh "$_piba_alias" || true
}

packages_basic_menu() {
  _pbm_alias="$1"
  _pbm_status=""

  while :; do
    page "Basic packages  ${_pbm_alias}" "Install one package, or all of them."
    show_menu_error
    _pbm_status="$(packages_basic_status "$_pbm_alias" || true)"
    menu_item 1 "git  ($(packages_basic_state "$_pbm_status" git))"
    menu_item 2 "gh  ($(packages_basic_state "$_pbm_status" gh))"
    menu_item 3 "vim  ($(packages_vim_state "$_pbm_status"))"
    menu_item 4 "pip  ($(packages_basic_state "$_pbm_status" python3-pip))"
    menu_item 5 "htop  ($(packages_basic_state "$_pbm_status" htop))"
    menu_item 6 "tmux  ($(packages_basic_state "$_pbm_status" tmux))"
    menu_item 7 "curl  ($(packages_basic_state "$_pbm_status" curl))"
    menu_item 8 "ca-certificates  ($(packages_basic_state "$_pbm_status" ca-certificates))"
    menu_item 9 "zsh with vi-mode  ($(packages_zsh_state "$_pbm_status"))"
    menu_item 10 "Install all basic packages" default
    menu_back
    menu_help
    ask "Select" "10"
    case "$REPLY" in
      1) packages_install_named "$_pbm_alias" git git || true; pause ;;
      2) packages_install_gh "$_pbm_alias" || true; pause ;;
      3) packages_install_vim "$_pbm_alias" || true; pause ;;
      4) packages_install_pip "$_pbm_alias" || true; pause ;;
      5) packages_install_named "$_pbm_alias" htop htop || true; pause ;;
      6) packages_install_named "$_pbm_alias" tmux tmux || true; pause ;;
      7) packages_install_named "$_pbm_alias" curl curl || true; pause ;;
      8) packages_install_named "$_pbm_alias" ca-certificates ca-certificates || true; pause ;;
      9) packages_install_zsh "$_pbm_alias" || true; pause ;;
      10) packages_install_basic_all "$_pbm_alias" || true; pause ;;
      0) UI_READY_CLEAR=1; return 0 ;;
      *) unknown ;;
    esac
  done
}

packages_vim_state() {
  _pvs_raw="$1"
  _pvs_pkg="$(packages_basic_state "$_pvs_raw" vim)"
  _pvs_config="$(packages_value "$_pvs_raw" VIM_CONFIG)"
  if [ "$_pvs_pkg" != "installed" ]; then
    printf 'missing'
    return 0
  fi
  if [ "$_pvs_config" = "ready" ]; then
    printf 'ready'
    return 0
  fi
  printf 'installed'
}

packages_setup_vim() {
  _psv_alias="$1"
  _psv_user="$(config_value "$_psv_alias" User)"
  _psv_config=""

  if [ -z "$_psv_user" ]; then
    bad "The saved connection has no login user."
    return 1
  fi

  info "Writing a minimal vim config for ${_psv_user}..."
  if ! remote_root_stdin "$_psv_alias" <<EOF
user=$(shell_quote "$_psv_user")
home="\$(getent passwd "\$user" | awk -F: '{ print \$6 }')"
if [ -z "\$home" ] || [ ! -d "\$home" ]; then
  echo "Home directory for \$user was not found." >&2
  exit 1
fi
if [ -f "\$home/.vimrc" ]; then
  if grep -q '^" ssh-setup vim' "\$home/.vimrc"; then
    printf 'VIMRC=ready\n'
  else
    printf 'VIMRC=kept\n'
  fi
  exit 0
fi
cat > "\$home/.vimrc" <<'VIMRC'
" ssh-setup vim
" Minimal visual and editing defaults for a server.

set nocompatible
syntax enable
filetype plugin indent on

set background=dark
if &t_Co < 256
  set t_Co=256
endif
silent! colorscheme desert

set number
set ruler
set laststatus=2
set showcmd
set showmode
set cursorline
set showmatch
set wildmenu
set scrolloff=4

set hlsearch
set incsearch
set ignorecase
set smartcase

set tabstop=4
set shiftwidth=4
set softtabstop=4
set expandtab
set autoindent
set smartindent

set backspace=indent,eol,start
set hidden
set history=1000

" Keep mouse off so terminal copy still works without Shift.
set mouse=

nnoremap <silent> <Esc> :nohlsearch<CR><Esc>
VIMRC
chown "\$user" "\$home/.vimrc"
chmod 644 "\$home/.vimrc"
printf 'VIMRC=written\n'
EOF
  then
    bad "Could not write a vim config for ${_psv_user}."
    return 1
  fi

  if packages_basic_status "$_psv_alias" >/dev/null; then
    _psv_config="$(packages_value "$PACKAGES_OUT" VIM_CONFIG)"
  fi
  case "$_psv_config" in
    ready) ok "vim config is ready for ${_psv_user}." ;;
    kept)
      warn "${_psv_user} already has a .vimrc. It was left unchanged."
      ;;
    *)
      warn "vim is installed, but the config file was not written."
      ;;
  esac
  return 0
}

packages_install_vim() {
  _piv_alias="$1"
  _piv_user="$(config_value "$_piv_alias" User)"

  step "Install vim"
  hint "This installs vim and, if needed, a small visual .vimrc for ${_piv_user}."
  hint "An existing .vimrc is never overwritten."
  if ! packages_install_named "$_piv_alias" vim vim; then
    return 1
  fi
  packages_setup_vim "$_piv_alias"
}

packages_install_pip() {
  _pip_alias="$1"

  step "Install pip"
  hint "This installs python3-pip and python3-venv."
  hint "On current Ubuntu/Debian, project packages should go into a virtualenv."
  if ! packages_install_named "$_pip_alias" python3-pip pip; then
    return 1
  fi
  packages_install_named "$_pip_alias" python3-venv python3-venv || true
}

packages_ensure_gh() {
  _peg_alias="$1"

  if packages_pkg_installed "$_peg_alias" gh; then
    ok "gh is already installed."
    return 0
  fi

  info "Installing gh from the official GitHub CLI repository..."
  hint "The Ubuntu/Debian gh package is too old for current GitHub APIs."
  if ! remote_root_stdin "$_peg_alias" <<'EOF'
export DEBIAN_FRONTEND=noninteractive
export NEEDRESTART_MODE=a
arch="$(dpkg --print-architecture)"
apt-get update
apt-get -y install ca-certificates curl
mkdir -p -m 755 /etc/apt/keyrings
curl -fsSL https://cli.github.com/packages/githubcli-archive-keyring.gpg -o /etc/apt/keyrings/githubcli-archive-keyring.gpg
chmod go+r /etc/apt/keyrings/githubcli-archive-keyring.gpg
mkdir -p -m 755 /etc/apt/sources.list.d
printf 'deb [arch=%s signed-by=/etc/apt/keyrings/githubcli-archive-keyring.gpg] https://cli.github.com/packages stable main\n' "$arch" > /etc/apt/sources.list.d/github-cli.list
apt-get update
apt-get -y install gh
gh --version
EOF
  then
    bad "Could not install gh."
    return 1
  fi
  ok "Installed gh."
  return 0
}

packages_install_gh() {
  _pigh_alias="$1"

  step "Install gh"
  hint "gh is the GitHub CLI. After install, sign in on the server with: gh auth login"
  packages_ensure_gh "$_pigh_alias"
}

packages_zsh_state() {
  _pzs_raw="$1"
  _pzs_pkg="$(packages_basic_state "$_pzs_raw" zsh)"
  _pzs_config="$(packages_value "$_pzs_raw" ZSH_CONFIG)"
  _pzs_plugin="$(packages_value "$_pzs_raw" ZSH_VIMODE)"
  if [ "$_pzs_pkg" != "installed" ]; then
    printf 'missing'
    return 0
  fi
  if [ "$_pzs_config" = "ready" ] && [ "$_pzs_plugin" = "yes" ]; then
    printf 'ready'
    return 0
  fi
  printf 'installed'
}

packages_setup_zsh() {
  _psz_alias="$1"
  _psz_user="$(config_value "$_psz_alias" User)"
  _psz_shell=""
  _psz_config=""

  if [ -z "$_psz_user" ]; then
    bad "The saved connection has no login user."
    return 1
  fi

  info "Setting up zsh for ${_psz_user}..."
  if ! remote_root_stdin "$_psz_alias" <<EOF
export DEBIAN_FRONTEND=noninteractive
export NEEDRESTART_MODE=a
user=$(shell_quote "$_psz_user")
plugin_dir=/usr/local/share/zsh/plugins/zsh-vi-mode
plugin_tag=v0.14.0

apt-get update
apt-get -y install zsh git
apt-get -y install zsh-autosuggestions zsh-syntax-highlighting || true

if [ ! -f "\$plugin_dir/zsh-vi-mode.plugin.zsh" ]; then
  rm -rf "\$plugin_dir"
  mkdir -p /usr/local/share/zsh/plugins
  git clone --depth 1 --branch "\$plugin_tag" https://github.com/jeffreytse/zsh-vi-mode.git "\$plugin_dir"
fi
if [ ! -f "\$plugin_dir/zsh-vi-mode.plugin.zsh" ]; then
  echo 'Could not install zsh-vi-mode.' >&2
  exit 1
fi

home="\$(getent passwd "\$user" | awk -F: '{ print \$6 }')"
if [ -z "\$home" ] || [ ! -d "\$home" ]; then
  echo "Home directory for \$user was not found." >&2
  exit 1
fi

if [ -f "\$home/.zshrc" ]; then
  if grep -q '^# ssh-setup zsh' "\$home/.zshrc"; then
    printf 'ZSHRC=ready\n'
  else
    printf 'ZSHRC=kept\n'
  fi
else
  cat > "\$home/.zshrc" <<'ZSHRC'
# ssh-setup zsh
# Minimal interactive config: history, completion, prompt, vi-mode.

HISTFILE="\$HOME/.zsh_history"
HISTSIZE=10000
SAVEHIST=10000
setopt APPEND_HISTORY SHARE_HISTORY HIST_IGNORE_DUPS HIST_IGNORE_SPACE
setopt AUTO_CD INTERACTIVE_COMMENTS EXTENDED_GLOB

autoload -Uz colors && colors
autoload -Uz compinit && compinit
zstyle ':completion:*' menu select
zstyle ':completion:*' matcher-list 'm:{a-zA-Z}={A-Za-z}'
zstyle ':completion:*' list-colors ''

PROMPT='%F{green}%n@%m%f:%F{blue}%~%f %# '
RPROMPT='%F{yellow}%D{%H:%M}%f'

if [ -f /usr/local/share/zsh/plugins/zsh-vi-mode/zsh-vi-mode.plugin.zsh ]; then
  source /usr/local/share/zsh/plugins/zsh-vi-mode/zsh-vi-mode.plugin.zsh
fi

zvm_after_init() {
  if [ -f /usr/share/zsh-autosuggestions/zsh-autosuggestions.zsh ]; then
    source /usr/share/zsh-autosuggestions/zsh-autosuggestions.zsh
  fi
  if [ -f /usr/share/zsh-syntax-highlighting/zsh-syntax-highlighting.zsh ]; then
    source /usr/share/zsh-syntax-highlighting/zsh-syntax-highlighting.zsh
  fi
}
ZSHRC
  chown "\$user" "\$home/.zshrc"
  chmod 644 "\$home/.zshrc"
  printf 'ZSHRC=written\n'
fi

if ! grep -qx '/usr/bin/zsh' /etc/shells 2>/dev/null; then
  printf '/usr/bin/zsh\n' >> /etc/shells
fi
printf 'ZSH_SHELL=%s\n' "\$(getent passwd "\$user" | awk -F: '{ print \$7 }')"
EOF
  then
    bad "Could not set up zsh for ${_psz_user}."
    hint "The server needs network access to install packages and download zsh-vi-mode."
    return 1
  fi

  if packages_basic_status "$_psz_alias" >/dev/null; then
    _psz_config="$(packages_value "$PACKAGES_OUT" ZSH_CONFIG)"
    _psz_shell="$(packages_value "$PACKAGES_OUT" ZSH_SHELL)"
  fi

  case "$_psz_config" in
    ready) ok "zsh config is ready for ${_psz_user}." ;;
    kept)
      warn "${_psz_user} already has a .zshrc. It was left unchanged."
      hint "Add zsh-vi-mode to that file if you want the vi keys there."
      ;;
    *)
      warn "zsh is installed, but the config file was not written."
      ;;
  esac
  if [ "$_psz_shell" = "/usr/bin/zsh" ] || [ "$_psz_shell" = "/bin/zsh" ]; then
    ok "${_psz_user} already uses zsh as the login shell."
  elif ask_yn "Make zsh the login shell for ${_psz_user}?" "y"; then
    if remote_root_stdin "$_psz_alias" <<EOF
user=$(shell_quote "$_psz_user")
usermod -s /usr/bin/zsh "\$user"
EOF
    then
      ok "Login shell for ${_psz_user} is now zsh."
      hint "Open a new SSH session to use it."
    else
      bad "Could not change the login shell for ${_psz_user}."
      return 1
    fi
  else
    hint "The login shell was left unchanged. Start zsh with: zsh"
  fi

  if [ "$_psz_config" = "ready" ]; then
    hint "In zsh, Esc enters vi command mode. i returns to insert mode."
  fi
  return 0
}

packages_install_zsh() {
  _piz_alias="$1"
  _piz_user="$(config_value "$_piz_alias" User)"

  step "Set up zsh"
  hint "This installs zsh, a small prompt, and zsh-vi-mode for ${_piz_user}."
  hint "An existing .zshrc is never overwritten."
  if ! ask_yn "Set up zsh for ${_piz_user} on ${_piz_alias}?" "y"; then
    cancelled
    return 0
  fi
  packages_setup_zsh "$_piz_alias"
}

packages_install_kitty_terminfo() {
  _pikt_alias="$1"
  step "Install kitty-terminfo"
  hint "This installs the xterm-kitty terminal description."
  hint "It does not install the kitty desktop terminal."
  hint "Use it when you SSH to this server from the kitty terminal."
  if ! ask_yn "Install kitty-terminfo on ${_pikt_alias}?" "n"; then
    cancelled
    return 0
  fi
  packages_install_named "$_pikt_alias" kitty-terminfo kitty-terminfo || true
}

packages_node_status() {
  _pns_alias="$1"
  if ! packages_capture "$_pns_alias" <<'EOF'
if command -v node >/dev/null 2>&1; then
  printf 'NODE=%s\n' "$(node -v 2>/dev/null || true)"
elif command -v nodejs >/dev/null 2>&1; then
  printf 'NODE=%s\n' "$(nodejs -v 2>/dev/null || true)"
else
  printf 'NODE=\n'
fi
if command -v npm >/dev/null 2>&1; then
  printf 'NPM=%s\n' "$(npm -v 2>/dev/null || true)"
else
  printf 'NPM=\n'
fi
EOF
  then
    return 1
  fi
  return 0
}

packages_install_nodejs() {
  _pinode_alias="$1"
  _pinode_ver=""
  _pinode_npm=""

  step "Install Node.js"
  hint "This installs Node.js 24 LTS and npm from the NodeSource repository."
  hint "The Ubuntu/Debian nodejs package is often too old for current apps."
  if packages_node_status "$_pinode_alias"; then
    _pinode_ver="$(packages_value "$PACKAGES_OUT" NODE)"
    _pinode_npm="$(packages_value "$PACKAGES_OUT" NPM)"
    if [ -n "$_pinode_ver" ]; then
      kv "node" "$_pinode_ver"
      [ -n "$_pinode_npm" ] && kv "npm" "$_pinode_npm"
      ok "Node.js is already installed."
      if ! ask_yn "Install or refresh Node.js 24 LTS anyway?" "n"; then
        return 0
      fi
    elif ! ask_yn "Install Node.js 24 LTS on ${_pinode_alias}?" "y"; then
      cancelled
      return 0
    fi
  elif ! ask_yn "Install Node.js 24 LTS on ${_pinode_alias}?" "y"; then
    cancelled
    return 0
  fi

  info "Installing Node.js 24 LTS..."
  if ! remote_root_stdin "$_pinode_alias" <<'EOF'
export DEBIAN_FRONTEND=noninteractive
export NEEDRESTART_MODE=a
arch="$(dpkg --print-architecture)"
case "$arch" in
  amd64|arm64) ;;
  *)
    echo "NodeSource packages are available for amd64 and arm64 only." >&2
    exit 1
    ;;
esac
apt-get update
apt-get -y install ca-certificates curl gnupg
mkdir -p /usr/share/keyrings /etc/apt/sources.list.d /etc/apt/preferences.d
curl -fsSL https://deb.nodesource.com/gpgkey/nodesource-repo.gpg.key | gpg --dearmor --yes -o /usr/share/keyrings/nodesource.gpg
chmod 644 /usr/share/keyrings/nodesource.gpg
cat > /etc/apt/sources.list.d/nodesource.sources <<SOURCES
Types: deb
URIs: https://deb.nodesource.com/node_24.x
Suites: nodistro
Components: main
Architectures: ${arch}
Signed-By: /usr/share/keyrings/nodesource.gpg
SOURCES
cat > /etc/apt/preferences.d/nodejs <<'PIN'
Package: nodejs
Pin: origin deb.nodesource.com
Pin-Priority: 600
PIN
apt-get update
apt-get -y install nodejs
node -v
npm -v
EOF
  then
    bad "Could not install Node.js."
    return 1
  fi
  if packages_node_status "$_pinode_alias"; then
    _pinode_ver="$(packages_value "$PACKAGES_OUT" NODE)"
    _pinode_npm="$(packages_value "$PACKAGES_OUT" NPM)"
    [ -n "$_pinode_ver" ] && kv "node" "$_pinode_ver"
    [ -n "$_pinode_npm" ] && kv "npm" "$_pinode_npm"
  fi
  ok "Node.js is installed."
  return 0
}

packages_compose_ready() {
  _pcr_alias="$1"
  client_ssh "$_pcr_alias" "docker compose version >/dev/null 2>&1 || command -v docker-compose >/dev/null 2>&1"
}

packages_ensure_compose() {
  _pec_alias="$1"

  if packages_compose_ready "$_pec_alias"; then
    ok "Docker Compose is already available."
    return 0
  fi
  if remote_root_stdin "$_pec_alias" <<'EOF' >/dev/null
docker compose version >/dev/null 2>&1 || command -v docker-compose >/dev/null 2>&1
EOF
  then
    ok "Docker Compose is already available."
    return 0
  fi

  info "Installing Docker Compose..."
  if ! remote_root_stdin "$_pec_alias" <<'EOF'
export DEBIAN_FRONTEND=noninteractive
export NEEDRESTART_MODE=a
apt-get update
if apt-cache show docker-compose-v2 >/dev/null 2>&1; then
  apt-get -y install docker-compose-v2
elif apt-cache show docker-compose-plugin >/dev/null 2>&1; then
  apt-get -y install docker-compose-plugin
elif apt-cache show docker-compose >/dev/null 2>&1; then
  apt-get -y install docker-compose
else
  exit 1
fi
EOF
  then
    bad "Could not install Docker Compose."
    return 1
  fi
  if packages_compose_ready "$_pec_alias"; then
    ok "Docker Compose is available."
    return 0
  fi
  if remote_root_stdin "$_pec_alias" <<'EOF' >/dev/null
docker compose version >/dev/null 2>&1 || command -v docker-compose >/dev/null 2>&1
EOF
  then
    ok "Docker Compose is available."
    return 0
  fi
  warn "The Compose package was installed, but the compose command is not ready yet."
  return 1
}

packages_install_docker() {
  _pid_alias="$1"
  _pid_user="$(config_value "$_pid_alias" User)"
  _pid_have_docker=0
  _pid_have_compose=0

  step "Install docker and docker compose"
  hint "This installs the Ubuntu/Debian docker.io package, Docker Compose, and starts the service."
  if client_ssh "$_pid_alias" "command -v docker >/dev/null 2>&1"; then
    _pid_have_docker=1
    ok "Docker is already installed."
  fi
  if packages_compose_ready "$_pid_alias"; then
    _pid_have_compose=1
    ok "Docker Compose is already available."
  fi

  if [ "$_pid_have_docker" -eq 0 ] || [ "$_pid_have_compose" -eq 0 ]; then
    if ! ask_yn "Install docker and docker compose on ${_pid_alias}?" "y"; then
      cancelled
      return 0
    fi
  fi

  if [ "$_pid_have_docker" -eq 0 ]; then
    if ! packages_install_named "$_pid_alias" docker.io docker; then
      return 1
    fi
  fi
  if ! remote_root_stdin "$_pid_alias" <<'EOF'
if command -v systemctl >/dev/null 2>&1; then
  systemctl enable docker >/dev/null 2>&1 || systemctl enable docker.io >/dev/null 2>&1 || true
  systemctl start docker >/dev/null 2>&1 || systemctl start docker.io >/dev/null 2>&1 || true
fi
EOF
  then
    warn "Docker was installed, but the service may not be running."
  else
    ok "Docker service is enabled."
  fi

  packages_ensure_compose "$_pid_alias" || return 1

  if [ -n "$_pid_user" ] && [ "$_pid_user" != "root" ]; then
    warn "The docker group is almost the same as root access."
    if ask_yn "Add ${_pid_user} to the docker group?" "n"; then
      if remote_root_stdin "$_pid_alias" <<EOF
user=$(shell_quote "$_pid_user")
getent group docker >/dev/null 2>&1 || groupadd docker
usermod -aG docker "\$user"
EOF
      then
        ok "Added ${_pid_user} to the docker group."
        hint "Sign out and back in before using docker without sudo."
      else
        bad "Could not add ${_pid_user} to the docker group."
      fi
    fi
  fi
  return 0
}

packages_enable_ufw() {
  _peu_alias="$1"
  _peu_port="$(alias_port "$_peu_alias")"

  step "UFW basic config"
  warn_box \
    "A firewall mistake can close SSH." \
    "This program allows the current SSH port first, then enables UFW." \
    "Keep the provider console available."
  kv "SSH port" "$_peu_port"
  hint "The saved port for this connection will be allowed before UFW is enabled."
  hint "After UFW is enabled, incoming traffic is denied unless a port is allowed."
  if ! ask_yn "Allow SSH port ${_peu_port} and enable UFW?" "n"; then
    cancelled
    return 0
  fi
  _peu_web="no"
  if ask_yn "Also allow HTTP and HTTPS ports 80 and 443?" "n"; then
    _peu_web="yes"
  fi

  if ! packages_install_named "$_peu_alias" ufw ufw; then
    return 1
  fi

  if ! remote_root_stdin "$_peu_alias" <<EOF
port=$(shell_quote "$_peu_port")
web=$(shell_quote "$_peu_web")
sshd_port=""
if command -v sshd >/dev/null 2>&1; then
  sshd_port="\$(sshd -T 2>/dev/null | awk 'tolower(\$1)=="port" { print \$2; exit }')"
fi
ufw allow "\${port}/tcp"
if [ -n "\$sshd_port" ] && [ "\$sshd_port" != "\$port" ]; then
  ufw allow "\${sshd_port}/tcp"
fi
if [ "\$web" = yes ]; then
  ufw allow 80/tcp
  ufw allow 443/tcp
fi
ufw default deny incoming
ufw default allow outgoing
ufw --force enable
ufw status
EOF
  then
    bad "UFW setup did not finish."
    hint "If SSH no longer works, use the provider console and disable UFW."
    return 1
  fi
  ok "UFW is enabled. SSH port ${_peu_port} is allowed."
  if ! client_ssh "$_peu_alias" "echo key-login-ok"; then
    bad "Key login failed after enabling UFW."
    hint "Use the provider console and run: ufw disable"
    return 1
  fi
  ok "Key login still works."
  return 0
}

packages_install_menu() {
  _pim_alias="$1"
  while :; do
    page "Install packages  ${_pim_alias}" "${PACKAGES_OS_NAME}"
    show_menu_error
    menu_item 1 "Basic packages" default
    menu_item 2 "kitty-terminfo"
    menu_item 3 "node.js"
    menu_item 4 "docker and docker compose"
    menu_item 5 "ufw with basic config"
    menu_back
    menu_help
    ask "Select" "1"
    case "$REPLY" in
      1) packages_basic_menu "$_pim_alias" ;;
      2) packages_install_kitty_terminfo "$_pim_alias"; pause ;;
      3) packages_install_nodejs "$_pim_alias" || true; pause ;;
      4) packages_install_docker "$_pim_alias" || true; pause ;;
      5) packages_enable_ufw "$_pim_alias" || true; pause ;;
      0) UI_READY_CLEAR=1; return 0 ;;
      *) unknown ;;
    esac
  done
}

packages_updates_menu() {
  _pum_alias="$1"
  while :; do
    page "Updates  ${_pum_alias}" "${PACKAGES_OS_NAME}. Security auto-updates stay separate from a reboot."
    show_menu_error
    menu_item 1 "Install updates and enable security auto-updates" default
    menu_item 2 "Show pending updates"
    menu_item 3 "Install updates now"
    menu_item 4 "Check if reboot is needed"
    menu_item 5 "Show auto-update status"
    menu_item 6 "Enable security auto-updates, no auto-reboot"
    menu_item 7 "Enable security auto-updates with auto-reboot (careful)"
    menu_back
    menu_help
    ask "Select" "1"
    case "$REPLY" in
      1) packages_recommended "$_pum_alias" ;;
      2) packages_show_pending "$_pum_alias" || true; pause ;;
      3)
        packages_install_updates "$_pum_alias" || true
        packages_offer_reboot "$_pum_alias" || true
        pause
        ;;
      4) packages_offer_reboot "$_pum_alias" || true; pause ;;
      5) packages_unattended_status "$_pum_alias" || true; pause ;;
      6) packages_enable_unattended "$_pum_alias" "no" || true; pause ;;
      7) packages_enable_unattended "$_pum_alias" "yes" || true; pause ;;
      0) UI_READY_CLEAR=1; return 0 ;;
      *) unknown ;;
    esac
  done
}

packages_audit_status() {
  _pas_alias="$1"
  AUDIT_UPDATES_ATTENTION=0

  section "Updates"
  if ! packages_detect "$_pas_alias"; then
    warn "Could not read update status."
    AUDIT_UPDATES_ATTENTION=1
    return 0
  fi
  kv "Server" "$PACKAGES_OS_NAME"
  if [ "$PACKAGES_OS_APT" != "yes" ] || ! packages_supported_id "$PACKAGES_OS_ID" "$PACKAGES_OS_LIKE"; then
    hint "Update checks are available for Ubuntu and Debian only."
    return 0
  fi

  info "Refreshing package lists on the server."
  if ! packages_capture "$_pas_alias" <<'EOF'
export DEBIAN_FRONTEND=noninteractive
export NEEDRESTART_MODE=a
if apt-get update -qq; then
  echo 'UPDATE=ok'
  count="$(apt-get -s -o Debug::NoLocking=1 upgrade 2>/dev/null | awk '/^Inst / { n++ } END { print n+0 }')"
  printf 'COUNT=%s\n' "$count"
  if [ -x /usr/lib/update-notifier/apt-check ]; then
    check="$(/usr/lib/update-notifier/apt-check 2>&1 || true)"
    printf 'APT_CHECK=%s\n' "$check"
  fi
else
  echo 'UPDATE=fail'
  printf 'COUNT=\n'
  printf 'APT_CHECK=\n'
fi
if [ -f /var/run/reboot-required ]; then
  printf 'REBOOT=yes\n'
else
  printf 'REBOOT=no\n'
fi
if [ -f /var/run/reboot-required.pkgs ]; then
  pkgs="$(tr '\n' ' ' < /var/run/reboot-required.pkgs | sed 's/[[:space:]]*$//')"
  printf 'REBOOT_PKGS=%s\n' "$pkgs"
else
  printf 'REBOOT_PKGS=\n'
fi
installed=no
if dpkg -s unattended-upgrades >/dev/null 2>&1; then
  installed=yes
fi
printf 'INSTALLED=%s\n' "$installed"
lists="$(apt-config dump 2>/dev/null | awk -F\" '/APT::Periodic::Update-Package-Lists/ { print $2; exit }')"
auto="$(apt-config dump 2>/dev/null | awk -F\" '/APT::Periodic::Unattended-Upgrade/ { print $2; exit }')"
reboot_auto="$(apt-config dump 2>/dev/null | awk -F\" '/Unattended-Upgrade::Automatic-Reboot / { print $2; exit }')"
printf 'LISTS=%s\n' "${lists:-0}"
printf 'AUTO=%s\n' "${auto:-0}"
printf 'REBOOT_AUTO=%s\n' "${reboot_auto:-false}"
EOF
  then
    warn "Could not read update status."
    AUDIT_UPDATES_ATTENTION=1
    return 0
  fi

  if [ "$(packages_value "$PACKAGES_OUT" UPDATE)" != "ok" ]; then
    warn "Could not refresh pending updates."
    AUDIT_UPDATES_ATTENTION=1
  else
    _pas_count="$(packages_value "$PACKAGES_OUT" COUNT)"
    case "$_pas_count" in
      ''|*[!0-9]*) _pas_count=0 ;;
    esac
    if [ "$_pas_count" -eq 0 ]; then
      ok "No pending package updates."
    elif [ "$_pas_count" -eq 1 ]; then
      warn "1 package can be updated."
      AUDIT_UPDATES_ATTENTION=1
    else
      warn "${_pas_count} packages can be updated."
      AUDIT_UPDATES_ATTENTION=1
    fi
    _pas_check="$(packages_value "$PACKAGES_OUT" APT_CHECK)"
    if [ -n "$_pas_check" ]; then
      _pas_sec="$(printf '%s' "$_pas_check" | awk -F';' '{ print $2 }')"
      case "$_pas_sec" in
        ''|*[!0-9]*) ;;
        0) ok "No security updates are waiting." ;;
        1)
          warn "1 security update is waiting."
          AUDIT_UPDATES_ATTENTION=1
          ;;
        *)
          warn "${_pas_sec} security updates are waiting."
          AUDIT_UPDATES_ATTENTION=1
          ;;
      esac
    fi
  fi

  if [ "$(packages_value "$PACKAGES_OUT" INSTALLED)" = "yes" ] &&
     [ "$(packages_value "$PACKAGES_OUT" AUTO)" = "1" ] &&
     [ "$(packages_value "$PACKAGES_OUT" LISTS)" = "1" ]; then
    ok "Security auto-updates are enabled."
  else
    warn "Security auto-updates are not enabled."
    hint "Use Manage servers → Updates and packages to turn them on."
    AUDIT_UPDATES_ATTENTION=1
  fi

  case "$(packages_value "$PACKAGES_OUT" REBOOT_AUTO)" in
    true|True|1|yes)
      warn "Automatic reboot after updates is enabled."
      ;;
    *)
      ok "Automatic reboot is off."
      ;;
  esac

  if [ "$(packages_value "$PACKAGES_OUT" REBOOT)" = "yes" ]; then
    warn "A reboot is required before some updates take effect."
    _pas_pkgs="$(packages_value "$PACKAGES_OUT" REBOOT_PKGS)"
    [ -n "$_pas_pkgs" ] && kv "Packages" "$_pas_pkgs"
    AUDIT_UPDATES_ATTENTION=1
  else
    ok "No reboot is required right now."
  fi
  return 0
}

setup_offer_packages() {
  _sop_alias="$1"

  step "Updates and packages  ${_sop_alias}"
  hint "This step is optional. You can do the same later in Manage servers."
  if ! packages_require_supported "$_sop_alias"; then
    hint "Skip this step if the server is not Ubuntu or Debian."
    return 0
  fi

  kv "Server" "$PACKAGES_OS_NAME"
  hint "The recommended action installs pending updates and turns on security auto-updates."
  hint "Automatic reboot stays off. If a reboot is needed, this program will ask."
  if ask_yn "Install updates and enable security auto-updates?" "y"; then
    packages_recommended "$_sop_alias"
  fi

  blank
  hint "Packages can wait. UFW can close SSH if the saved port is wrong."
  hint "Other update actions stay in Manage servers."
  if ask_yn "Install packages now?" "n"; then
    packages_install_menu "$_sop_alias"
  fi
  return 0
}

manage_packages_menu() {
  _mpm_alias="$1"

  if ! packages_require_supported "$_mpm_alias"; then
    pause
    return 0
  fi

  while :; do
    page "Updates and packages  ${_mpm_alias}" "${PACKAGES_OS_NAME}"
    show_menu_error
    menu_item 1 "Updates" default
    menu_item 2 "Install packages"
    menu_back
    menu_help
    ask "Select" "1"
    case "$REPLY" in
      1) packages_updates_menu "$_mpm_alias" ;;
      2) packages_install_menu "$_mpm_alias" ;;
      0) UI_READY_CLEAR=1; return 0 ;;
      *) unknown ;;
    esac
  done
}
