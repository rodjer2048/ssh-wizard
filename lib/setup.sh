# First-time connection setup and saved-server edits.

# ---------------------------------------------------------------------------
# Setup flows
# ---------------------------------------------------------------------------

client_setup_password() {
  step "Login and password"
  hint "Press Enter to keep the value in [brackets]. Type 0 to go back."
  ask_alias_name || return 0
  _alias="$ALIAS_NAME"
  _desc="$ALIAS_DESC"

  ask "Server IP or hostname" ""
  _host="$REPLY"
  is_back "$_host" && { cancelled; return 0; }
  [ -n "$_host" ] || { warn "Server IP or hostname is required."; return 0; }

  ask "Port" "22"
  _port="$REPLY"
  is_back "$_port" && { cancelled; return 0; }
  hint "Use a user that already exists. For a new VPS this is often root."
  ask "Login user on the server" "root"
  _user="$REPLY"
  is_back "$_user" && { cancelled; return 0; }

  ask_passphrase_choice || return 0
  client_generate_key "$_alias" "$PASSPHRASE_CHOICE" || return 0
  show_public_key "$PUBKEY"

  while :; do
    if client_install_key "$_alias" "$_host" "$_user" "$_port" "${KEY_PATH}.pub"; then
      break
    fi
    blank
    menu_item 1 "Try again" default
    menu_item 2 "Change the login user"
    menu_back
    ask "Select" "1"
    is_back "$REPLY" && { cancelled; return 0; }
    if [ "$REPLY" = "2" ]; then
      hint "Use a user that already exists. For a new VPS this is often root."
      ask "Login user on the server" "$_user"
      is_back "$REPLY" && { cancelled; return 0; }
      [ -n "$REPLY" ] && _user="$REPLY"
    fi
  done

  write_alias_block "$_alias" "$_host" "$_user" "$_port" "$KEY_PATH" "$_desc"
  ok "Saved connection ${_alias}."
  finish_new_connection "$_alias"
}

client_setup_pubkey_first() {
  step "Public key first"
  hint "Create the key now. IP and port can wait until the VPS exists."
  hint "Type 0 to go back."
  ask_alias_name || return 0
  _alias="$ALIAS_NAME"
  _desc="$ALIAS_DESC"

  ask_passphrase_choice || return 0
  client_generate_key "$_alias" "$PASSPHRASE_CHOICE" || return 0
  show_public_key "$PUBKEY"

  blank
  ok "Public key is ready."
  hint "Create the VPS in the provider panel and paste this public key there."
  hint "The private key stays on this computer."
  while :; do
    blank
    hint "Copy the public key into the provider panel, then continue when the VPS exists."
    blank
    menu_item 1 "Copy the public key to the clipboard" default
    menu_item 2 "Continue, the VPS server is created"
    menu_back
    ask "Select" "1"
    if is_back "$REPLY"; then
      cancelled
      return 0
    fi
    if [ "$REPLY" = "1" ]; then
      if copy_to_clipboard "$PUBKEY"; then
        ok "The public key is copied to the clipboard."
        warn "Paste it into the provider panel. Do not paste the private key."
      else
        warn "Clipboard copy is not available."
        show_public_key "$PUBKEY"
      fi
      continue
    fi
    if [ "$REPLY" = "2" ]; then
      break
    fi
    warn "Unknown option."
  done

  ask "Server IP or hostname" ""
  _host="$REPLY"
  is_back "$_host" && { cancelled; return 0; }
  [ -n "$_host" ] || { warn "Server IP or hostname is required."; return 0; }
  ask "Port" "22"
  _port="$REPLY"
  is_back "$_port" && { cancelled; return 0; }
  hint "Use the login given by the provider: root, ubuntu, debian, ec2-user..."
  ask "Login user on the server" ""
  _user="$REPLY"
  is_back "$_user" && { cancelled; return 0; }
  [ -n "$_user" ] || { warn "Login user is required."; return 0; }

  write_alias_block "$_alias" "$_host" "$_user" "$_port" "$KEY_PATH" "$_desc"
  ok "Saved connection ${_alias}."
  while :; do
    if client_test_key "$_alias"; then
      offer_configure_now "$_alias"
      return 0
    fi
    hint "If this is a new VPS, confirm the host fingerprint when asked."
    hint "Also check IP, login user, and that this public key was pasted in the provider panel."
    blank
    menu_item 1 "Retry the key login" default
    menu_back
    ask "Select" "1"
    is_back "$REPLY" && { cancelled; return 0; }
  done
}

client_setup_existing_key() {
  step "Existing working key"
  hint "Type 0 to go back."
  ask_alias_name || return 0
  _alias="$ALIAS_NAME"
  _desc="$ALIAS_DESC"

  ask "Server IP or hostname" ""
  _host="$REPLY"
  is_back "$_host" && { cancelled; return 0; }
  [ -n "$_host" ] || { warn "Server IP or hostname is required."; return 0; }
  ask "Port" "22"
  _port="$REPLY"
  is_back "$_port" && { cancelled; return 0; }
  ask "Login user on the server" ""
  _user="$REPLY"
  is_back "$_user" && { cancelled; return 0; }
  [ -n "$_user" ] || { warn "Login user is required."; return 0; }

  while :; do
    blank
    hint "Choose the private key that already works for this server."
    pick_private_key || return 0
    _identity="$PICKED_KEY"
    _pub="$(pubkey_from_private "$_identity" || true)"
    [ -n "$_pub" ] || { warn "Cannot read the public key."; continue; }

    write_alias_block "$_alias" "$_host" "$_user" "$_port" "$_identity" "$_desc"
    ok "Saved connection ${_alias}."
    if client_test_key "$_alias"; then
      offer_configure_now "$_alias"
      return 0
    fi
    bad "This key did not log in."
    hint "Choose another key, or go back and use login+password or a new public key."
    blank
    menu_item 1 "Choose another key" default
    menu_back
    ask "Select" "1"
    is_back "$REPLY" && { cancelled; return 0; }
  done
}

client_setup_new_host() {
  need_cmd ssh-keygen
  need_cmd ssh

  step "Set up a new server connection"
  hint "How can you sign in to this server now?"
  blank
  menu_item 1 "I have a login and password" default
  menu_item 2 "I need a public SSH key first"
  menu_item 3 "I already have a working SSH key for this server"
  menu_back
  ask "Select" "1"
  case "$REPLY" in
    1) client_setup_password ;;
    2) client_setup_pubkey_first ;;
    3) client_setup_existing_key ;;
    0) cancelled ;;
    *) warn "Unknown option." ;;
  esac
}

client_show_hosts() {
  step "Saved servers"
  _found=0
  _show_width="$(alias_name_width)"
  _show_login_width="$(alias_login_width)"
  if [ -n "$(list_aliases)" ]; then
    print_alias_header "$_show_width" "$_show_login_width"
  fi
  for _alias in $(list_aliases); do
    _found=1
    print_alias_row "" "$_alias" "$_show_width" "$_show_login_width"
  done
  [ "$_found" -eq 1 ] || warn "No servers saved yet."
  pause
}

edit_saved_alias() {
  _alias="$1"
  _old_host="$(config_value "$_alias" HostName)"
  _old_user="$(config_value "$_alias" User)"
  _old_port="$(alias_port "$_alias")"
  _old_identity="$(config_value "$_alias" IdentityFile)"
  _changed_login=0

  show_alias_block "$_alias"
  blank
  hint "Press Enter to keep the current value. Type 0 to go back."
  ask "HostName" "$_old_host"
  _host="$REPLY"
  is_back "$_host" && { cancelled; return 0; }
  ask "User" "$_old_user"
  _user="$REPLY"
  is_back "$_user" && { cancelled; return 0; }
  ask "Port" "$_old_port"
  _port="$REPLY"
  is_back "$_port" && { cancelled; return 0; }
  ask "IdentityFile" "$_old_identity"
  _identity="$REPLY"
  is_back "$_identity" && { cancelled; return 0; }
  _desc="$(alias_description "$_alias")"
  [ -n "$_desc" ] || _desc="$_alias"
  ask "Description" "$_desc"
  _desc="$REPLY"
  is_back "$_desc" && { cancelled; return 0; }
  [ -n "$_desc" ] || _desc="$_alias"
  [ -n "$_host" ] || _host="$_old_host"
  [ -n "$_user" ] || _user="$_old_user"
  [ -n "$_port" ] || _port="$_old_port"
  [ -n "$_identity" ] || _identity="$_old_identity"

  write_alias_block "$_alias" "$_host" "$_user" "$_port" "$_identity" "$_desc"
  ok "Updated Host ${_alias}."

  if [ "$_host" != "$_old_host" ] || [ "$_user" != "$_old_user" ] || [ "$_port" != "$_old_port" ] || [ "$_identity" != "$_old_identity" ]; then
    _changed_login=1
  fi
  if [ "$_changed_login" -eq 1 ]; then
    if ask_yn "Login details changed. Test key login now?" "y"; then
      client_test_key "$_alias" || true
    fi
  fi
  pause
}

client_edit_host() {
  step "Edit a saved server"
  pick_alias "Server number" || return 0
  edit_saved_alias "$PICKED_ALIAS"
}

client_remove_host() {
  step "Remove a server and its keys"
  hint "This deletes the saved connection and the matching local key files."
  hint "The public key on the server is not removed."
  hint "0 = Back"

  _aliases="$(list_aliases)"
  if [ -n "$_aliases" ]; then
    pick_alias "Server number" || return 0
    _alias="$PICKED_ALIAS"
  else
    warn "No saved servers. You can still remove leftover key files."
    ask "Short name to remove" ""
    _alias="$REPLY"
    is_back "$_alias" && { cancelled; return 0; }
    valid_alias "$_alias" || { warn "Invalid name."; pause; return 0; }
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
    warn "Unknown alias and no matching key files."
    pause
    return 0
  else
    warn "No Host alias found. Leftover key files exist:"
  fi

  if [ -z "$_identity" ]; then
    _identity="$_managed_key"
  fi

  section "Will remove"
  if alias_exists "$_alias"; then
    info "Host ${_alias} from ${SSH_CONFIG}"
  fi
  if [ -e "$_identity" ] || [ -e "${_identity}.pub" ]; then
    if identity_used_by_other_alias "$_alias" "$_identity"; then
      warn "Key files kept: ${_identity} is used by another alias"
      _delete_keys=0
    else
      info "$_identity"
      info "${_identity}.pub"
      _delete_keys=1
    fi
  else
    hint "No local key files found for this alias"
    _delete_keys=0
  fi
  if [ "$_managed_key" != "$_identity" ]; then
    if [ -e "$_managed_key" ] || [ -e "${_managed_key}.pub" ]; then
      info "$_managed_key"
      info "${_managed_key}.pub"
      _delete_managed=1
    else
      _delete_managed=0
    fi
  else
    _delete_managed=0
  fi

  ask_yn "Delete this host and its local keys?" "n" || { cancelled; return 0; }

  if alias_exists "$_alias"; then
    remove_alias_block "$_alias"
    ok "Removed Host ${_alias}."
  fi

  if [ "${_delete_keys:-0}" -eq 1 ]; then
    if have_cmd ssh-add && [ -f "$_identity" ]; then
      ssh-add -d "$_identity" >/dev/null 2>&1 || true
    fi
    rm -f "$_identity" "${_identity}.pub"
    ok "Removed key files for ${_alias}."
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
    ok "Removed matching known_hosts entries for ${_host}."
  fi

  blank
  hint "You can set up ${_alias} again from Setup → From my computer."
  pause
}
