#!/usr/bin/env bash

readonly UPSTREAM_INSTALL_URL="https://raw.githubusercontent.com/MHSanaei/3x-ui/master/install.sh"
readonly UPSTREAM_REPO_URL="https://github.com/MHSanaei/3x-ui"

install_or_update_3xui() {
  require_commands curl
  local tmp_script
  tmp_script="$(mktemp)"
  log_info "Downloading the official installer from:"
  printf '  %s\n' "${UPSTREAM_INSTALL_URL}"

  if ! curl --fail --location --silent --show-error \
      --proto '=https' --tlsv1.2 \
      "${UPSTREAM_INSTALL_URL}" -o "${tmp_script}"; then
    rm -f -- "${tmp_script}"
    log_error "Download failed."
    return 1
  fi

  if ! head -n 1 "${tmp_script}" | grep -q '^#!'; then
    rm -f -- "${tmp_script}"
    log_error "Downloaded file does not look like a shell script."
    return 1
  fi

  printf '\nThe upstream project is maintained at: %s\n' "${UPSTREAM_REPO_URL}"
  log_warn "The official installer will run with root privileges."
  if ! confirm "Run the downloaded official 3X-UI installer now?"; then
    rm -f -- "${tmp_script}"
    log_info "Cancelled."
    return 0
  fi

  local status=0
  bash "${tmp_script}" || status=$?
  rm -f -- "${tmp_script}"
  if (( status == 0 )); then
    log_ok "Upstream installer finished."
  else
    log_error "Upstream installer exited with status ${status}."
  fi
  return "${status}"
}

show_3xui_status() {
  if command -v systemctl >/dev/null 2>&1; then
    systemctl --no-pager --full status x-ui || true
  else
    log_warn "systemctl is not available."
  fi
}

restart_3xui() {
  require_commands systemctl
  systemctl restart x-ui
  log_ok "Restart command sent to x-ui."
}

show_3xui_logs() {
  require_commands journalctl
  journalctl -u x-ui -n 80 --no-pager
}

open_3xui_menu() {
  local candidates=(
    /usr/local/x-ui/x-ui
    /usr/bin/x-ui
  )
  local candidate
  for candidate in "${candidates[@]}"; do
    if [[ -x "${candidate}" ]]; then
      "${candidate}"
      return
    fi
  done
  log_warn "Could not find the x-ui management command. Run the official installer first."
  return 1
}
