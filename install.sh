#!/usr/bin/env bash
set -Eeuo pipefail

ROOT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/common.sh
source "${ROOT_DIR}/lib/common.sh"
# shellcheck source=modules/3x-ui.sh
source "${ROOT_DIR}/modules/3x-ui.sh"

show_menu() {
  printf '\n'
  printf '%s\n' '===================================='
  printf '%s\n' '       3X-UI AUTO INSTALLER'
  printf '%s\n' '===================================='
  printf '%s\n' '1) Install / update official 3X-UI'
  printf '%s\n' '2) Show service status'
  printf '%s\n' '3) Restart 3X-UI'
  printf '%s\n' '4) Show recent logs'
  printf '%s\n' '5) Open official management menu'
  printf '%s\n' '0) Exit'
  printf '\n'
}

main() {
  require_root
  check_supported_os
  while true; do
    show_menu
    read -r -p "Select an action: " choice
    case "${choice}" in
      1) install_or_update_3xui ;;
      2) show_3xui_status ;;
      3) restart_3xui ;;
      4) show_3xui_logs ;;
      5) open_3xui_menu ;;
      0) log_info "Bye."; exit 0 ;;
      *) log_warn "Unknown option." ;;
    esac
  done
}

main "$@"
