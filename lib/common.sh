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

print_ssh_login_logs() {
  _psl_lines="${1:-50}"
  _psl_out=""

  if have_cmd journalctl; then
    _psl_out="$(journalctl -u ssh -u sshd --no-pager -n "$_psl_lines" -o short-iso 2>/dev/null || true)"
    if [ -n "$_psl_out" ] && ! printf '%s\n' "$_psl_out" | grep -qi 'No journal files\|-- No entries --'; then
      printf '%s\n' "$_psl_out"
      return 0
    fi
  fi
  if [ -f /var/log/auth.log ]; then
    grep -E 'sshd(\[|:)' /var/log/auth.log | tail -n "$_psl_lines" || true
    return 0
  fi
  if [ -f /var/log/secure ]; then
    grep -E 'sshd(\[|:)' /var/log/secure | tail -n "$_psl_lines" || true
    return 0
  fi
  return 1
}

ssh_log_message() {
  _slm_line="$1"
  case "$_slm_line" in
    *"sshd["*"]:"*) printf '%s\n' "${_slm_line#*]: }" ;;
    *"sshd: "*) printf '%s\n' "${_slm_line#*sshd: }" ;;
    *) return 1 ;;
  esac
}

ssh_log_when() {
  _slw_line="$1"
  SSH_LOG_DATE=""
  SSH_LOG_TIME=""
  case "$_slw_line" in
    [0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T*)
      SSH_LOG_DATE="${_slw_line%%T*}"
      _slw_rest="${_slw_line#*T}"
      _slw_rest="${_slw_rest%% *}"
      SSH_LOG_TIME="${_slw_rest%%+*}"
      SSH_LOG_TIME="${SSH_LOG_TIME%%.*}"
      SSH_LOG_TIME="${SSH_LOG_TIME%:*}"
      ;;
    *)
      SSH_LOG_DATE="$(printf '%s' "$_slw_line" | awk '{ print $1 " " $2 }')"
      SSH_LOG_TIME="$(printf '%s' "$_slw_line" | awk '{ print $3 }')"
      SSH_LOG_TIME="${SSH_LOG_TIME%:*}"
      ;;
  esac
}

ssh_log_after() {
  _sla_text="$1"
  _sla_mark="$2"
  case "$_sla_text" in
    *"$_sla_mark"*) printf '%s\n' "${_sla_text#*"$_sla_mark"}" ;;
    *) printf '%s\n' "$_sla_text" ;;
  esac
}

ssh_log_user_ip() {
  _slu_text="$1"
  SSH_LOG_USER="-"
  SSH_LOG_IP="-"
  case "$_slu_text" in
    *" from "*)
      SSH_LOG_USER="${_slu_text%% from *}"
      _slu_rest="${_slu_text#* from }"
      SSH_LOG_IP="${_slu_rest%% *}"
      ;;
    *)
      SSH_LOG_USER="${_slu_text%% *}"
      ;;
  esac
  [ -n "$SSH_LOG_USER" ] || SSH_LOG_USER="-"
  [ -n "$SSH_LOG_IP" ] || SSH_LOG_IP="-"
}

classify_ssh_login_line() {
  _csl_msg="$1"
  SSH_LOG_KIND=""
  SSH_LOG_RESULT=""
  SSH_LOG_USER="-"
  SSH_LOG_IP="-"
  SSH_LOG_DETAIL=""

  case "$_csl_msg" in
    "Accepted publickey for "*)
      SSH_LOG_KIND="ok"
      SSH_LOG_RESULT="Signed in"
      ssh_log_user_ip "$(ssh_log_after "$_csl_msg" "Accepted publickey for ")"
      SSH_LOG_DETAIL="key"
      ;;
    "Accepted password for "*)
      SSH_LOG_KIND="ok"
      SSH_LOG_RESULT="Signed in"
      ssh_log_user_ip "$(ssh_log_after "$_csl_msg" "Accepted password for ")"
      SSH_LOG_DETAIL="password"
      ;;
    "Accepted keyboard-interactive/pam for "*|"Accepted keyboard-interactive for "*)
      SSH_LOG_KIND="ok"
      SSH_LOG_RESULT="Signed in"
      ssh_log_user_ip "$(ssh_log_after "$_csl_msg" "for ")"
      SSH_LOG_DETAIL="password"
      ;;
    "Failed password for invalid user "*)
      SSH_LOG_KIND="bad"
      SSH_LOG_RESULT="Rejected"
      ssh_log_user_ip "$(ssh_log_after "$_csl_msg" "Failed password for invalid user ")"
      SSH_LOG_DETAIL="unknown user"
      ;;
    "Failed password for "*)
      SSH_LOG_KIND="bad"
      SSH_LOG_RESULT="Rejected"
      ssh_log_user_ip "$(ssh_log_after "$_csl_msg" "Failed password for ")"
      SSH_LOG_DETAIL="password"
      ;;
    "Failed publickey for invalid user "*)
      SSH_LOG_KIND="bad"
      SSH_LOG_RESULT="Rejected"
      ssh_log_user_ip "$(ssh_log_after "$_csl_msg" "Failed publickey for invalid user ")"
      SSH_LOG_DETAIL="unknown user"
      ;;
    "Failed publickey for "*)
      SSH_LOG_KIND="bad"
      SSH_LOG_RESULT="Rejected"
      ssh_log_user_ip "$(ssh_log_after "$_csl_msg" "Failed publickey for ")"
      SSH_LOG_DETAIL="key"
      ;;
    "Invalid user "*)
      SSH_LOG_KIND="bad"
      SSH_LOG_RESULT="Rejected"
      ssh_log_user_ip "$(ssh_log_after "$_csl_msg" "Invalid user ")"
      SSH_LOG_DETAIL="unknown user"
      ;;
    "Connection closed by authenticating user "*)
      SSH_LOG_KIND="bad"
      SSH_LOG_RESULT="Rejected"
      _csl_rest="$(ssh_log_after "$_csl_msg" "Connection closed by authenticating user ")"
      SSH_LOG_USER="${_csl_rest%% *}"
      _csl_rest="${_csl_rest#* }"
      SSH_LOG_IP="${_csl_rest%% *}"
      SSH_LOG_DETAIL="stopped login"
      ;;
    "maximum authentication attempts exceeded for invalid user "*|*"maximum authentication attempts exceeded for invalid user "*)
      SSH_LOG_KIND="bad"
      SSH_LOG_RESULT="Rejected"
      ssh_log_user_ip "$(ssh_log_after "$_csl_msg" "invalid user ")"
      SSH_LOG_DETAIL="too many tries"
      ;;
    "maximum authentication attempts exceeded for "*|*"maximum authentication attempts exceeded for "*)
      SSH_LOG_KIND="bad"
      SSH_LOG_RESULT="Rejected"
      ssh_log_user_ip "$(ssh_log_after "$_csl_msg" "exceeded for ")"
      SSH_LOG_DETAIL="too many tries"
      ;;
    "User "*" not allowed because "*)
      SSH_LOG_KIND="bad"
      SSH_LOG_RESULT="Rejected"
      _csl_rest="$(ssh_log_after "$_csl_msg" "User ")"
      SSH_LOG_USER="${_csl_rest%% *}"
      _csl_rest="${_csl_rest#* from }"
      SSH_LOG_IP="${_csl_rest%% *}"
      SSH_LOG_DETAIL="not allowed"
      ;;
    *)
      return 1
      ;;
  esac
  return 0
}

print_ssh_log_row() {
  _plr_kind="$1"
  _plr_time="$2"
  _plr_result="$3"
  _plr_user="$4"
  _plr_ip="$5"
  _plr_detail="$6"
  _plr_count="$7"
  _plr_icon=""
  _plr_color=""
  _plr_extra=""

  case "$_plr_kind" in
    ok) _plr_icon="$(icon_ok)"; _plr_color="1;32" ;;
    bad) _plr_icon="$(icon_bad)"; _plr_color="1;31" ;;
    *) _plr_icon="$(icon_warn)"; _plr_color="1;33" ;;
  esac
  if [ "$_plr_count" -gt 1 ]; then
    _plr_extra="  x${_plr_count}"
  fi
  _plr_time="$(printf '%-5s' "$_plr_time")"
  _plr_result="$(printf '%-9s' "$_plr_result")"
  _plr_user="$(printf '%-10s' "$_plr_user")"
  _plr_ip="$(printf '%-15s' "$_plr_ip")"
  if use_color; then
    printf '  %s  %s  %s  %s  %s  %s%s\n' \
      "$(paint "$_plr_color" "$_plr_icon")" \
      "$_plr_time" \
      "$(paint "$_plr_color" "$_plr_result")" \
      "$_plr_user" \
      "$_plr_ip" \
      "$_plr_detail" \
      "$_plr_extra"
  else
    printf '  %s  %s  %s  %s  %s  %s%s\n' \
      "$_plr_icon" "$_plr_time" "$_plr_result" "$_plr_user" "$_plr_ip" "$_plr_detail" "$_plr_extra"
  fi
}

flush_ssh_log_row() {
  [ -n "$SSH_LOG_HOLD_KIND" ] || return 0
  print_ssh_log_row "$SSH_LOG_HOLD_KIND" "$SSH_LOG_HOLD_TIME" "$SSH_LOG_HOLD_RESULT" \
    "$SSH_LOG_HOLD_USER" "$SSH_LOG_HOLD_IP" "$SSH_LOG_HOLD_DETAIL" "$SSH_LOG_HOLD_COUNT"
  SSH_LOG_HOLD_KIND=""
}

format_ssh_login_logs() {
  _fsl_filter="${1:-all}"
  _fsl_shown=0
  _fsl_ok=0
  _fsl_bad=0
  _fsl_warn=0
  _fsl_last_date=""
  SSH_LOG_HOLD_KIND=""
  SSH_LOG_HOLD_TIME=""
  SSH_LOG_HOLD_RESULT=""
  SSH_LOG_HOLD_USER=""
  SSH_LOG_HOLD_IP=""
  SSH_LOG_HOLD_DETAIL=""
  SSH_LOG_HOLD_COUNT=0
  SSH_LOG_HOLD_DATE=""

  while IFS= read -r _fsl_line || [ -n "$_fsl_line" ]; do
    [ -n "$_fsl_line" ] || continue
    _fsl_msg="$(ssh_log_message "$_fsl_line" || true)"
    [ -n "$_fsl_msg" ] || continue
    classify_ssh_login_line "$_fsl_msg" || continue
    case "$_fsl_filter" in
      ok) [ "$SSH_LOG_KIND" = "ok" ] || continue ;;
      bad) [ "$SSH_LOG_KIND" = "bad" ] || continue ;;
    esac
    ssh_log_when "$_fsl_line"

    if [ "$_fsl_shown" -eq 0 ]; then
      case "$_fsl_filter" in
        ok) hint "Successful sign-ins only." ;;
        bad) hint "Rejected attempts only." ;;
        *)
          hint "Green is a successful sign-in. Red is a rejected attempt."
          hint "Service messages and unfinished probes are hidden."
          ;;
      esac
      blank
      _fsl_header="$(printf '     %-5s  %-9s  %-10s  %-15s  %s' "Time" "Result" "User" "Address" "Detail")"
      if use_color; then
        printf '%s\n' "$(paint '2' "$_fsl_header")"
      else
        printf '%s\n' "$_fsl_header"
      fi
    fi

    if [ -n "$SSH_LOG_HOLD_KIND" ] \
      && [ "$SSH_LOG_HOLD_KIND" = "$SSH_LOG_KIND" ] \
      && [ "$SSH_LOG_HOLD_USER" = "$SSH_LOG_USER" ] \
      && [ "$SSH_LOG_HOLD_IP" = "$SSH_LOG_IP" ] \
      && [ "$SSH_LOG_HOLD_DETAIL" = "$SSH_LOG_DETAIL" ] \
      && [ "$SSH_LOG_HOLD_DATE" = "$SSH_LOG_DATE" ]; then
      SSH_LOG_HOLD_COUNT=$((SSH_LOG_HOLD_COUNT + 1))
      case "$SSH_LOG_KIND" in
        ok) _fsl_ok=$((_fsl_ok + 1)) ;;
        bad) _fsl_bad=$((_fsl_bad + 1)) ;;
        *) _fsl_warn=$((_fsl_warn + 1)) ;;
      esac
      continue
    fi

    if [ "$SSH_LOG_DATE" != "$_fsl_last_date" ]; then
      flush_ssh_log_row
      blank
      if use_color; then
        printf '  %s\n' "$(paint '1' "$SSH_LOG_DATE")"
      else
        printf '  %s\n' "$SSH_LOG_DATE"
      fi
      _fsl_last_date="$SSH_LOG_DATE"
    else
      flush_ssh_log_row
    fi

    SSH_LOG_HOLD_KIND="$SSH_LOG_KIND"
    SSH_LOG_HOLD_TIME="$SSH_LOG_TIME"
    SSH_LOG_HOLD_RESULT="$SSH_LOG_RESULT"
    SSH_LOG_HOLD_USER="$SSH_LOG_USER"
    SSH_LOG_HOLD_IP="$SSH_LOG_IP"
    SSH_LOG_HOLD_DETAIL="$SSH_LOG_DETAIL"
    SSH_LOG_HOLD_COUNT=1
    SSH_LOG_HOLD_DATE="$SSH_LOG_DATE"
    _fsl_shown=$((_fsl_shown + 1))
    case "$SSH_LOG_KIND" in
      ok) _fsl_ok=$((_fsl_ok + 1)) ;;
      bad) _fsl_bad=$((_fsl_bad + 1)) ;;
      *) _fsl_warn=$((_fsl_warn + 1)) ;;
    esac
  done
  flush_ssh_log_row

  if [ "$_fsl_shown" -eq 0 ]; then
    return 1
  fi

  blank
  if [ "$_fsl_ok" -eq 1 ]; then
    ok "1 successful sign-in"
  elif [ "$_fsl_ok" -gt 1 ]; then
    ok "${_fsl_ok} successful sign-ins"
  fi
  if [ "$_fsl_bad" -eq 1 ]; then
    bad "1 rejected attempt"
  elif [ "$_fsl_bad" -gt 1 ]; then
    bad "${_fsl_bad} rejected attempts"
  fi
  return 0
}

show_ssh_login_logs() {
  _ssl_raw="$1"
  _ssl_filter="${2:-all}"
  if ! printf '%s\n' "$_ssl_raw" | format_ssh_login_logs "$_ssl_filter"; then
    case "$_ssl_filter" in
      ok)
        warn "No successful sign-ins were found in the latest SSH logs."
        ;;
      bad)
        warn "No rejected attempts were found in the latest SSH logs."
        ;;
      *)
        warn "No sign-in attempts were found in the latest SSH logs."
        hint "The server may only have service messages so far."
        ;;
    esac
  fi
}

print_who_sessions() {
  if have_cmd who; then
    who 2>/dev/null || true
    return 0
  fi
  return 1
}

show_who_sessions() {
  _sws_raw="$1"
  _sws_expect="${2-}"
  _sws_count=0
  _sws_other=0
  _sws_root=0

  hint "These accounts are signed in on the server right now."
  hint "Check the user and address. An unknown address can mean someone else is here."
  if [ -n "$_sws_expect" ]; then
    hint "This saved connection logs in as ${_sws_expect}."
  fi
  blank

  if [ -z "$_sws_raw" ]; then
    warn "Nobody is signed in right now, or the session list could not be read."
    return 0
  fi

  _sws_header="$(printf '  %-12s  %-16s  %-16s  %s' "User" "Address" "Since" "Terminal")"
  if use_color; then
    printf '%s\n' "$(paint '2' "$_sws_header")"
  else
    printf '%s\n' "$_sws_header"
  fi

  printf '%s\n' "$_sws_raw" | awk '
    NF < 4 { next }
    {
      user=$1
      tty=$2
      if ($3 ~ /^[0-9][0-9][0-9][0-9]-/) {
        since=$3 " " $4
        host=$5
      } else {
        since=$3 " " $4 " " $5
        host=$6
      }
      gsub(/[()]/, "", host)
      if (host == "") host="local console"
      print user "\t" host "\t" since "\t" tty
    }
  ' | while IFS="$(printf '\t')" read -r _sws_user _sws_host _sws_since _sws_tty; do
    [ -n "$_sws_user" ] || continue
    _sws_count=$((_sws_count + 1))
    _sws_line="$(printf '  %-12s  %-16s  %-16s  %s' "$_sws_user" "$_sws_host" "$_sws_since" "$_sws_tty")"
    if [ "$_sws_user" = "root" ]; then
      if use_color; then
        printf '%s\n' "$(paint '1;33' "$_sws_line")"
      else
        printf '%s\n' "$_sws_line"
      fi
    elif [ -n "$_sws_expect" ] && [ "$_sws_user" != "$_sws_expect" ]; then
      if use_color; then
        printf '%s\n' "$(paint '1;33' "$_sws_line")"
      else
        printf '%s\n' "$_sws_line"
      fi
    elif use_color; then
      printf '%s\n' "$(paint '1;32' "$_sws_line")"
    else
      printf '%s\n' "$_sws_line"
    fi
  done

  # The pipe runs in a subshell, so recount here for the summary.
  _sws_count="$(printf '%s\n' "$_sws_raw" | awk 'NF >= 4 { n++ } END { print n+0 }')"
  _sws_root="$(printf '%s\n' "$_sws_raw" | awk '$1 == "root" { n++ } END { print n+0 }')"
  if [ -n "$_sws_expect" ]; then
    _sws_other="$(printf '%s\n' "$_sws_raw" | awk -v expect="$_sws_expect" 'NF >= 4 && $1 != expect { n++ } END { print n+0 }')"
  fi

  blank
  if [ "$_sws_count" -eq 1 ]; then
    ok "1 session is open now"
  else
    ok "${_sws_count} sessions are open now"
  fi
  if [ "$_sws_root" -gt 0 ]; then
    warn "root is signed in. That can be the provider Web Console, or someone else."
  fi
  if [ "$_sws_other" -eq 1 ]; then
    warn "1 session uses a different account than this saved connection."
  elif [ "$_sws_other" -gt 1 ]; then
    warn "${_sws_other} sessions use a different account than this saved connection."
  fi
  hint "This program's own SSH checks can also appear while you are looking."
}

fetch_who_sessions() {
  _fws_alias="${1-}"
  if [ -z "$_fws_alias" ]; then
    print_who_sessions || true
    return 0
  fi
  _fws_tmp="$(mktemp "${TMPDIR:-/tmp}/ssh-setup-who.XXXXXX")"
  if ! remote_root_stdin "$_fws_alias" <<'EOF' > "$_fws_tmp"
if command -v who >/dev/null 2>&1; then
  who 2>/dev/null || true
fi
EOF
  then
    rm -f "$_fws_tmp"
    return 1
  fi
  cat "$_fws_tmp"
  rm -f "$_fws_tmp"
}

login_logs_menu() {
  _llm_alias="${1-}"
  _llm_logs="${2-}"
  _llm_title="SSH login logs"
  _llm_expect=""
  [ -n "$_llm_alias" ] && _llm_title="SSH login logs  ${_llm_alias}"
  [ -n "$_llm_alias" ] && _llm_expect="$(remote_user "$_llm_alias")"

  while :; do
    page "$_llm_title" "Successful sign-ins, rejected attempts, and who is here now."
    show_menu_error
    menu_item 1 "Successful sign-ins" default
    menu_item 2 "Rejected attempts"
    menu_item 3 "All logs"
    menu_item 4 "Who is signed in now"
    menu_back
    menu_help
    ask "Select" "1"
    case "$REPLY" in
      1)
        step "Successful sign-ins"
        if [ -z "$_llm_logs" ]; then
          warn "No SSH login logs were found."
        else
          show_ssh_login_logs "$_llm_logs" ok
        fi
        pause
        ;;
      2)
        step "Rejected attempts"
        if [ -z "$_llm_logs" ]; then
          warn "No SSH login logs were found."
        else
          show_ssh_login_logs "$_llm_logs" bad
        fi
        pause
        ;;
      3)
        step "All logs"
        if [ -z "$_llm_logs" ]; then
          warn "No SSH login logs were found."
        else
          show_ssh_login_logs "$_llm_logs" all
        fi
        pause
        ;;
      4)
        step "Who is signed in now"
        if _llm_who="$(fetch_who_sessions "$_llm_alias")"; then
          show_who_sessions "$_llm_who" "$_llm_expect"
        else
          bad "Could not read who is signed in on the server."
        fi
        pause
        ;;
      0) UI_READY_CLEAR=1; return 0 ;;
      *) unknown ;;
    esac
  done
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

copy_file_to_clipboard() {
  _cftc_file="$1"
  [ -f "$_cftc_file" ] || return 1
  if have_cmd pbcopy; then
    pbcopy < "$_cftc_file" && return 0
  fi
  if have_cmd wl-copy; then
    wl-copy < "$_cftc_file" && return 0
  fi
  if have_cmd xclip; then
    xclip -selection clipboard < "$_cftc_file" && return 0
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

display_home_path() {
  case "$1" in
    "$HOME"/*) printf '~/%s' "${1#"$HOME"/}" ;;
    *) printf '%s' "$1" ;;
  esac
}

valid_alias() {
  printf '%s' "$1" | grep -Eq '^[A-Za-z0-9][A-Za-z0-9._-]*$'
}

valid_key_filename() {
  _vkf_name="$1"
  case "$_vkf_name" in
    ''|*[!A-Za-z0-9._-]*|.*|*/*|*.pub|config|known_hosts|known_hosts.old|authorized_keys)
      return 1
      ;;
  esac
  return 0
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
