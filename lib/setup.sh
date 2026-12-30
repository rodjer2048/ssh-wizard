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
  step "Key already on this computer"
  hint "Save a new connection. This computer already has the private key."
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
    hint "Choose the private key this computer will use for the new server."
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

show_picked_public_key() {
  _spk_source="$1"
  _spk_key="$2"
  _spk_pub=""

  if [ -n "$_spk_key" ] && [ -f "$_spk_key" ]; then
    _spk_pub="$(pubkey_from_private "$_spk_key" || true)"
  elif [ -n "$_spk_source" ]; then
    _spk_pub="$(alias_pubkey "$_spk_source" || true)"
  elif [ -n "$_spk_key" ] && [ -f "${_spk_key}.pub" ]; then
    _spk_pub="$(cat "${_spk_key}.pub")"
  fi

  [ -n "$_spk_pub" ] || { bad "Cannot read the public key."; return 1; }

  blank
  [ -n "$_spk_source" ] && kv "Server" "$_spk_source"
  [ -n "$_spk_key" ] && kv "Key" "$(display_home_path "$_spk_key")"
  show_public_key "$_spk_pub"
  hint "Paste this public key. The private key stays on this computer."
  pause
  return 0
}

client_show_existing_pubkey() {
  need_cmd ssh-keygen

  while :; do
    step "Show a public key"
    hint "Pick a saved server, a leftover local key, or type a path."
    hint "This copies the public key. It does not create a new connection."
    hint "Type 0 to go back."
    blank

    _csep_count=0
    _csep_aliases="$(list_aliases)"
    if [ -n "$_csep_aliases" ]; then
      section "Saved servers"
      _csep_width="$(alias_name_width)"
      _csep_login_width="$(alias_login_width)"
      print_alias_header "$_csep_width" "$_csep_login_width"
      for _csep_alias in $_csep_aliases; do
        _csep_count=$((_csep_count + 1))
        eval "_csep_kind_${_csep_count}=alias"
        eval "_csep_item_${_csep_count}=\$_csep_alias"
        print_alias_row "$_csep_count" "$_csep_alias" "$_csep_width" "$_csep_login_width"
      done
    fi

    _csep_leftover=0
    for _csep_key in $(list_private_keys); do
      if identity_used_by_other_alias "" "$_csep_key"; then
        continue
      fi
      if [ "$_csep_leftover" -eq 0 ]; then
        blank
        section "Keys not saved as a server"
      fi
      _csep_leftover=1
      _csep_count=$((_csep_count + 1))
      eval "_csep_kind_${_csep_count}=key"
      eval "_csep_item_${_csep_count}=\$_csep_key"
      menu_item "$_csep_count" "$(display_home_path "$_csep_key")"
    done

    blank
    menu_item "m" "Type a path"
    menu_back
    if [ "$_csep_count" -eq 0 ]; then
      warn "No saved servers or leftover keys found."
      hint "You can still type a private key path."
    fi
    ask "Select" "1"
    if is_back "$REPLY"; then
      cancelled
      return 0
    fi

    _csep_picked_key=""
    _csep_picked_alias=""
    if [ "$REPLY" = "m" ] || [ "$REPLY" = "M" ]; then
      ask "Private key path" ""
      is_back "$REPLY" && { cancelled; return 0; }
      _csep_picked_key="$(expand_identity_path "$REPLY")"
      if [ ! -f "$_csep_picked_key" ] && [ ! -f "${_csep_picked_key}.pub" ]; then
        warn "Key file not found."
        continue
      fi
    else
      case "$REPLY" in
        ''|*[!0-9]*)
          if alias_exists "$REPLY"; then
            _csep_picked_alias="$REPLY"
          else
            warn "Unknown choice."
            continue
          fi
          ;;
        *)
          if [ "$REPLY" -ge 1 ] && [ "$REPLY" -le "$_csep_count" ]; then
            eval "_csep_kind=\$_csep_kind_${REPLY}"
            eval "_csep_item=\$_csep_item_${REPLY}"
            if [ "$_csep_kind" = "alias" ]; then
              _csep_picked_alias="$_csep_item"
            else
              _csep_picked_key="$_csep_item"
            fi
          else
            warn "Unknown choice."
            continue
          fi
          ;;
      esac
    fi

    if [ -n "$_csep_picked_alias" ]; then
      _csep_picked_key="$(identity_file_for_alias "$_csep_picked_alias")"
    fi
    show_picked_public_key "$_csep_picked_alias" "$_csep_picked_key" || true
  done
}

client_setup_new_host() {
  need_cmd ssh-keygen
  need_cmd ssh

  step "Set up a new server connection"
  hint "How can you sign in to this new server?"
  blank
  menu_item 1 "I have a login and password" default
  menu_item 2 "Create a public key and paste it in the VPS panel"
  menu_item 3 "Sign in with a key already on this computer"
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

client_setup_from_computer() {
  while :; do
    page "From my computer" "Create a connection, or copy a public key you already have."
    show_menu_error
    menu_item 1 "Set up a new server connection" default
    hint "    Password, a new public key, or a key already on this computer."
    blank
    menu_item 2 "Show a public key I already created"
    hint "    Pick a saved server or leftover key and copy the public key."
    menu_back
    menu_help
    ask "Select" "1"
    case "$REPLY" in
      1) client_setup_new_host ;;
      2) client_show_existing_pubkey ;;
      0) UI_READY_CLEAR=1; return 0 ;;
      *) unknown ;;
    esac
  done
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

rename_managed_alias_keys() {
  _rmak_old="$1"
  _rmak_new="$2"
  _rmak_identity="$3"
  RENAMED_IDENTITY="$_rmak_identity"
  _rmak_old_key="${SSH_DIR}/${_rmak_old}_key"
  _rmak_new_key="${SSH_DIR}/${_rmak_new}_key"
  _rmak_expanded="$(expand_identity_path "$_rmak_identity")"

  [ "$_rmak_expanded" = "$_rmak_old_key" ] || return 0

  if identity_used_by_other_alias "$_rmak_old" "$_rmak_old_key"; then
    hint "Key files kept: ${_rmak_old}_key is used by another saved server."
    return 0
  fi
  if [ -e "$_rmak_new_key" ] || [ -e "${_rmak_new_key}.pub" ]; then
    warn "Key files kept: ${_rmak_new}_key already exists."
    return 0
  fi

  if have_cmd ssh-add && [ -f "$_rmak_old_key" ]; then
    ssh-add -d "$_rmak_old_key" >/dev/null 2>&1 || true
  fi
  if [ -e "$_rmak_old_key" ]; then
    mv "$_rmak_old_key" "$_rmak_new_key"
    chmod 600 "$_rmak_new_key"
  fi
  if [ -e "${_rmak_old_key}.pub" ]; then
    mv "${_rmak_old_key}.pub" "${_rmak_new_key}.pub"
    chmod 644 "${_rmak_new_key}.pub"
  fi
  RENAMED_IDENTITY="$_rmak_new_key"
  ok "Renamed local key files to ${_rmak_new}_key."
}

edit_saved_alias() {
  _old_alias="$1"
  _alias="$_old_alias"
  EDITED_ALIAS="$_old_alias"
  _old_host="$(config_value "$_old_alias" HostName)"
  _old_user="$(config_value "$_old_alias" User)"
  _old_port="$(alias_port "$_old_alias")"
  _old_identity="$(config_value "$_old_alias" IdentityFile)"
  _old_desc="$(alias_description "$_old_alias")"
  [ -n "$_old_desc" ] || _old_desc="$_old_alias"
  _changed_login=0

  show_alias_block "$_old_alias"
  blank
  hint "Press Enter to keep the current value. Type 0 to go back."
  while :; do
    ask "Alias" "$_old_alias"
    _new_alias="$REPLY"
    is_back "$_new_alias" && { cancelled; return 0; }
    [ -n "$_new_alias" ] || _new_alias="$_old_alias"
    if ! valid_alias "$_new_alias"; then
      warn "Use letters, digits, dot, _ or -."
      continue
    fi
    if [ "$_new_alias" != "$_old_alias" ] && alias_exists "$_new_alias"; then
      warn "This name is already saved."
      continue
    fi
    break
  done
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
  _desc_default="$_old_desc"
  if [ "$_old_desc" = "$_old_alias" ]; then
    _desc_default="$_new_alias"
  fi
  ask "Description" "$_desc_default"
  _desc="$REPLY"
  is_back "$_desc" && { cancelled; return 0; }
  [ -n "$_desc" ] || _desc="$_new_alias"
  [ -n "$_host" ] || _host="$_old_host"
  [ -n "$_user" ] || _user="$_old_user"
  [ -n "$_port" ] || _port="$_old_port"
  [ -n "$_identity" ] || _identity="$_old_identity"
  _identity_for_login="$_identity"

  if [ "$_new_alias" != "$_old_alias" ]; then
    rename_managed_alias_keys "$_old_alias" "$_new_alias" "$_identity"
    _identity="$RENAMED_IDENTITY"
    remove_alias_block "$_old_alias"
    _alias="$_new_alias"
  fi

  write_alias_block "$_alias" "$_host" "$_user" "$_port" "$_identity" "$_desc"
  EDITED_ALIAS="$_alias"
  if [ "$_alias" != "$_old_alias" ]; then
    ok "Renamed Host ${_old_alias} to ${_alias}."
  else
    ok "Updated Host ${_alias}."
  fi

  if [ "$_host" != "$_old_host" ] || [ "$_user" != "$_old_user" ] || [ "$_port" != "$_old_port" ] || [ "$_identity_for_login" != "$_old_identity" ]; then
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
