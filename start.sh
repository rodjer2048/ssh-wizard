#!/usr/bin/env bash
# ssh-setup — numbered-menu wizard for SSH keys, Host aliases, and server hardening.
# Compatible with bash 3.2+ (macOS default) and typical Linux servers.
# No extra TUI libraries required.
# Keep this file and the lib/ folder together.

set -eu

SCRIPT_NAME="ssh-setup"
SSH_DIR="${HOME}/.ssh"
SSH_CONFIG="${SSH_DIR}/config"
HARDENING_DROPIN="/etc/ssh/sshd_config.d/00-ssh-setup.conf"
HARDENING_DROPIN_LEGACY="/etc/ssh/sshd_config.d/99-hardening.conf"
ACCOUNTS_DROPIN="/etc/ssh/sshd_config.d/01-ssh-setup-accounts.conf"
SSHD_CONFIG="/etc/ssh/sshd_config"

CHALLENGE1_PASSED=0
CHALLENGE_CODE=""
TARGET_USER=""
TARGET_ALIAS=""
HARDENING_APPLIED=0
HARDENING_LOCK_PASSWORD="yes"
HARDENING_LOCK_ROOT="yes"

SSH_SETUP_ROOT="$(cd "$(dirname "$0")" && pwd)"
SSH_SETUP_SELF="${SSH_SETUP_ROOT}/$(basename "$0")"

ssh_setup_load() {
  _ssl_file="${SSH_SETUP_ROOT}/lib/$1"
  if [ ! -f "$_ssl_file" ]; then
    printf 'Missing library: %s\n' "$_ssl_file" >&2
    printf 'Keep start.sh and the lib/ folder together.\n' >&2
    exit 1
  fi
  # shellcheck disable=SC1090
  . "$_ssl_file"
}

ssh_setup_load ui.sh
ssh_setup_load common.sh
ssh_setup_load config.sh
ssh_setup_load ssh.sh
ssh_setup_load remote.sh
ssh_setup_load setup.sh
ssh_setup_load manage.sh
ssh_setup_load audit.sh
ssh_setup_load accounts.sh
ssh_setup_load packages.sh
ssh_setup_load server.sh
ssh_setup_load menus.sh

usage() {
  ui_init
  say "Usage: $0 [--connect [alias]|--setup|--client|--server|--help]"
  say "Connect to saved SSH servers, set one up, or manage servers."
}

main() {
  ui_init
  need_cmd ssh
  case "${1-}" in
    --help|-h) usage; exit 0 ;;
    --connect)
      if [ -n "${2-}" ]; then
        connect_alias "$2"
        exit $?
      fi
      connect_menu
      exit 0
      ;;
    --setup) setup_entry; exit 0 ;;
    --client) servers_menu; exit 0 ;;
    --server) server_menu; exit 0 ;;
  esac

  while :; do
    page "ssh-setup" "Connect to a saved server, set one up, or manage servers."
    show_menu_error
    menu_item 1 "Connect" default
    menu_item 2 "Setup"
    menu_item 3 "Manage servers"
    menu_back "Exit"
    menu_help
    ask "Select" "1"
    case "$REPLY" in
      1) connect_menu ;;
      2) setup_entry ;;
      3) servers_menu ;;
      0) blank; ok "Bye."; exit 0 ;;
      *) unknown ;;
    esac
  done
}

main "$@"
