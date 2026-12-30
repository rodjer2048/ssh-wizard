# Top-level Connect, Setup, and Manage servers menus.

client_manage_saved() {
  step "Manage a saved server"
  pick_alias "Server number" || return 0
  manage_server_menu "$PICKED_ALIAS"
}

connect_alias() {
  _ca_alias="$1"
  if ! alias_exists "$_ca_alias"; then
    bad "Unknown server: ${_ca_alias}"
    return 1
  fi
  need_cmd ssh
  blank
  info "Connecting to ${_ca_alias}  $(alias_login "$_ca_alias")"
  hint "Type exit to return here."
  blank
  if ssh "$_ca_alias"; then
    UI_READY_CLEAR=1
    return 0
  fi
  warn "Connection to ${_ca_alias} ended with an error."
  pause
  return 1
}

connect_menu() {
  need_cmd ssh
  while :; do
    page "Connect" "Pick a saved server and sign in."
    show_menu_error
    _cm_aliases="$(list_aliases)"
    if [ -z "$_cm_aliases" ]; then
      warn "No saved servers yet."
      hint "Use Setup to create the first connection."
      pause
      return 0
    fi

    _cm_count=0
    _cm_width="$(alias_name_width)"
    _cm_login_width="$(alias_login_width)"
    print_alias_header "$_cm_width" "$_cm_login_width"
    for _cm_alias in $_cm_aliases; do
      _cm_count=$((_cm_count + 1))
      eval "_cm_item_${_cm_count}=\$_cm_alias"
      print_alias_row "$_cm_count" "$_cm_alias" "$_cm_width" "$_cm_login_width"
    done
    menu_back
    menu_help
    ask "Server number" "1"
    if is_back "$REPLY"; then
      UI_READY_CLEAR=1
      return 0
    fi
    case "$REPLY" in
      ''|*[!0-9]*)
        if alias_exists "$REPLY"; then
          connect_alias "$REPLY" || true
          continue
        fi
        unknown "Unknown server."
        continue
        ;;
    esac
    if [ "$REPLY" -ge 1 ] && [ "$REPLY" -le "$_cm_count" ]; then
      eval "_cm_picked=\$_cm_item_${REPLY}"
      connect_alias "$_cm_picked" || true
    else
      unknown "Unknown server."
    fi
  done
}

setup_entry() {
  while :; do
    page "Setup" "Where are you running this program?"
    show_menu_error
    menu_item 1 "From my computer" default
    hint "    Start here. Set up keys, save a connection, or copy a public key."
    blank
    menu_item 2 "On VPS"
    hint "    You are already on the server, usually in the provider console."
    menu_back
    menu_help
    ask "Select" "1"
    case "$REPLY" in
      1) client_setup_from_computer ;;
      2) server_menu ;;
      0) UI_READY_CLEAR=1; return 0 ;;
      *) unknown ;;
    esac
  done
}

servers_menu() {
  while :; do
    page "Manage servers" "Saved servers, accounts, hardening, logs, monitor, updates, audit, and local keys."
    show_menu_error
    menu_item 1 "Manage a saved server" default
    menu_item 2 "Show saved servers"
    menu_item 3 "Edit a saved server"
    menu_item 4 "Remove a server and its keys"
    menu_item 5 "Audit SSH access"
    menu_item 6 "Manage local keys"
    menu_back
    menu_help
    ask "Select" "1"
    case "$REPLY" in
      1) client_manage_saved ;;
      2) client_show_hosts ;;
      3) client_edit_host ;;
      4) client_remove_host ;;
      5) client_audit_menu ;;
      6) client_manage_keys ;;
      0) UI_READY_CLEAR=1; return 0 ;;
      *) unknown ;;
    esac
  done
}
