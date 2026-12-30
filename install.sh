#!/usr/bin/env bash
set -Eeuo pipefail

readonly BASE_URL="https://raw.githubusercontent.com/askerov911-coder/xui-auto-installer/main"
SCRIPT_PATH="${BASH_SOURCE[0]}"
SCRIPT_DIR=""

# If run from a cloned/downloaded repository, use the local modules.
if [[ -f "${SCRIPT_PATH}" ]]; then
  candidate_dir="$(cd -- "$(dirname -- "${SCRIPT_PATH}")" && pwd -P)"
  if [[ -f "${candidate_dir}/lib/common.sh" && -f "${candidate_dir}/modules/3x-ui.sh" ]]; then
    SCRIPT_DIR="${candidate_dir}"
  fi
fi

# Process substitution (bash <(curl ...)) has no adjacent project files.
if [[ -z "${SCRIPT_DIR}" ]]; then
  require_cmd() {
    command -v "$1" >/dev/null 2>&1 || {
      printf '[ERROR] Required command not found: %s\n' "$1" >&2
      exit 1
    }
  }
  require_cmd curl
  SCRIPT_DIR="$(mktemp -d)"
  cleanup() { rm -rf -- "${SCRIPT_DIR}"; }
  trap cleanup EXIT

  mkdir -p "${SCRIPT_DIR}/lib" "${SCRIPT_DIR}/modules"
  curl --fail --location --silent --show-error --proto '=https' --tlsv1.2 \
    "${BASE_URL}/lib/common.sh" -o "${SCRIPT_DIR}/lib/common.sh"
  curl --fail --location --silent --show-error --proto '=https' --tlsv1.2 \
    "${BASE_URL}/modules/3x-ui.sh" -o "${SCRIPT_DIR}/modules/3x-ui.sh"
fi

# shellcheck source=lib/common.sh
source "${SCRIPT_DIR}/lib/common.sh"
# shellcheck source=modules/3x-ui.sh
source "${SCRIPT_DIR}/modules/3x-ui.sh"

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
