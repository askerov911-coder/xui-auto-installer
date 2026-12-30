#!/usr/bin/env bash

readonly RED='\033[0;31m'
readonly GREEN='\033[0;32m'
readonly YELLOW='\033[1;33m'
readonly BLUE='\033[0;34m'
readonly NC='\033[0m'

log_info()  { printf "${BLUE}[INFO]${NC} %s\n" "$*"; }
log_ok()    { printf "${GREEN}[ OK ]${NC} %s\n" "$*"; }
log_warn()  { printf "${YELLOW}[WARN]${NC} %s\n" "$*" >&2; }
log_error() { printf "${RED}[ERR ]${NC} %s\n" "$*" >&2; }

require_root() {
  if [[ "${EUID}" -ne 0 ]]; then
    log_error "Run this script as root (sudo -i)."
    exit 1
  fi
}

check_supported_os() {
  [[ -r /etc/os-release ]] || { log_error "Cannot identify operating system."; exit 1; }
  # shellcheck disable=SC1091
  source /etc/os-release
  case "${ID:-}" in
    debian)
      [[ "${VERSION_ID%%.*}" =~ ^(12|13)$ ]] || {
        log_error "Supported Debian versions: 12 and 13."; exit 1;
      }
      ;;
    ubuntu)
      [[ "${VERSION_ID:-}" == "22.04" || "${VERSION_ID:-}" == "24.04" ]] || {
        log_error "Supported Ubuntu versions: 22.04 and 24.04."; exit 1;
      }
      ;;
    *)
      log_error "Supported systems: Debian 12/13 and Ubuntu 22.04/24.04."
      exit 1
      ;;
  esac
  log_ok "Detected supported OS: ${PRETTY_NAME:-$ID}"
}

confirm() {
  local prompt="${1:-Continue?}"
  local answer
  read -r -p "${prompt} [y/N]: " answer
  [[ "${answer}" =~ ^([yY]|[yY][eE][sS])$ ]]
}

require_commands() {
  local missing=()
  local cmd
  for cmd in "$@"; do
    command -v "$cmd" >/dev/null 2>&1 || missing+=("$cmd")
  done
  if (("${#missing[@]}" > 0)); then
    log_error "Missing required command(s): ${missing[*]}"
    return 1
  fi
}
