#!/usr/bin/env bash
# xui-auto-installer — independent management wrapper for 3X-UI
# Copyright (c) 2026 askerov911-coder
set -u

readonly VERSION="0.2.0"
readonly UPSTREAM_URL="https://raw.githubusercontent.com/MHSanaei/3x-ui/master/install.sh"
readonly UPSTREAM_PROJECT="https://github.com/MHSanaei/3x-ui"
readonly BACKUP_DIR="/var/backups/xui-auto-installer"

C_RESET='\033[0m'; C_RED='\033[31m'; C_GREEN='\033[32m'
C_YELLOW='\033[33m'; C_BLUE='\033[36m'

color() { [[ -t 1 && -z ${NO_COLOR:-} ]]; }
info() { if color; then printf "${C_BLUE}[INFO]${C_RESET} %s\n" "$*"; else printf '[INFO] %s\n' "$*"; fi; }
ok() { if color; then printf "${C_GREEN}[ OK ]${C_RESET} %s\n' "$*"; else printf '[ OK ] %s\n' "$*"; fi; }
warn() { if color; then printf "${C_YELLOW}[WARN]${C_RESET} %s\n" "$*" >&2; else printf '[WARN] %s\n' "$*" >&2; fi; }
err() { if color; then printf "${C_RED}[ERROR]${C_RESET} %s\n" "$*" >&2; else printf '[ERROR] %s\n' "$*" >&2; fi; }

pause() { printf '\n'; read -r -p "Нажми Enter для продолжения..." _ || true; }
confirm() {
  local answer
  read -r -p "${1} [y/N]: " answer || return 1
  [[ "$answer" =~ ^([yY]|[yY][eE][sS])$ ]]
}
need_root() {
  if (( EUID != 0 )); then err "Запусти от root: sudo -i"; return 1; fi
}
check_os() {
  [[ -r /etc/os-release ]] || { err "Не удалось определить ОС."; return 1; }
  . /etc/os-release
  case "${ID:-}:${VERSION_ID:-}" in
    debian:12|debian:13|ubuntu:22.04|ubuntu:24.04) ;;
    *) warn "Пока проверены Debian 12/13 и Ubuntu 22.04/24.04. Обнаружено: ${PRETTY_NAME:-unknown}";;
  esac
}
header() {
  clear 2>/dev/null || true
  printf '\n============================================================\n'
  printf '                 3X-UI AUTO INSTALLER\n'
  printf '                       v%s\n' "$VERSION"
  printf '============================================================\n'
}
main_menu() {
  header
  printf '  [1] Установка / обновление 3X-UI\n'
  printf '  [2] Смена доменов                  [скоро]\n'
  printf '  [3] Резервные копии\n'
  printf '  [4] Telegram Web Proxy             [скоро]\n'
  printf '  [5] Каскад между VPS               [скоро]\n'
  printf '  [6] Данные и диагностика сервера\n'
  printf '\n  [0] Выход\n'
  printf '%s\n' '------------------------------------------------------------'
}
run_upstream_installer() {
  command -v curl >/dev/null 2>&1 || { err "Не найден curl."; return 1; }
  local tmp status
  tmp=$(mktemp) || { err "Не удалось создать временный файл."; return 1; }
  info "Загружаю официальный установщик: $UPSTREAM_URL"
  if ! curl -fL --retry 2 --connect-timeout 10 --max-time 180 \
      --proto '=https' --tlsv1.2 "$UPSTREAM_URL" -o "$tmp"; then
    rm -f -- "$tmp"; err "Загрузка официального установщика не удалась."; return 1
  fi
  if ! head -n 1 "$tmp" | grep -q '^#!'; then
    rm -f -- "$tmp"; err "Загруженный файл не похож на shell-скрипт."; return 1
  fi
  if ! bash -n "$tmp"; then
    rm -f -- "$tmp"; err "Синтаксическая проверка установщика не пройдена."; return 1
  fi
  printf '\nИсточник: %s\n' "$UPSTREAM_PROJECT"
  warn "Сейчас будет запущен сторонний официальный установщик с правами root."
  if ! confirm "Продолжить?"; then rm -f -- "$tmp"; info "Отменено."; return 0; fi
  bash "$tmp"; status=$?
  rm -f -- "$tmp"
  if (( status == 0 )); then ok "Установщик завершил работу."; else err "Установщик завершился с кодом $status."; fi
  return "$status"
}
backup_menu() {
  local choice
  while true; do
    header
    printf '                 РЕЗЕРВНЫЕ КОПИИ\n\n'
    printf '  [1] Создать архив конфигурации и файлов 3X-UI\n'
    printf '  [2] Показать созданные архивы\n'
    printf '  [0] Назад\n\n'
    read -r -p "Выбор: " choice || return
    case "$choice" in
      1) create_backup; pause ;;
      2) list_backups; pause ;;
      0) return ;;
      *) warn "Неверный пункт."; pause ;;
    esac
  done
}
create_backup() {
  local stamp archive item
  local -a paths=()
  command -v tar >/dev/null 2>&1 || { err "Не найден tar."; return 1; }
  for item in etc/x-ui usr/local/x-ui etc/nginx etc/letsencrypt; do
    [[ -e "/$item" ]] && paths+=("$item")
  done
  if (( ${#paths[@]} == 0 )); then warn "Не найдены каталоги 3X-UI, Nginx или Let's Encrypt."; return 1; fi
  mkdir -p "$BACKUP_DIR" || return 1
  chmod 700 "$BACKUP_DIR" || return 1
  stamp=$(date -u +%Y%m%d-%H%M%S)
  archive="$BACKUP_DIR/3x-ui-backup-$stamp.tar.gz"
  warn "Архив может содержать пароли, базу клиентов и закрытые TLS-ключи. Не передавай его посторонним."
  info "Будут сохранены: ${paths[*]}"
  confirm "Создать резервную копию?" || { info "Отменено."; return 0; }
  if tar -czpf "$archive" -C / "${paths[@]}"; then
    chmod 600 "$archive"
    ok "Архив создан: $archive"
    du -h "$archive"
  else
    rm -f -- "$archive"
    err "Не удалось создать архив."
    return 1
  fi
}
list_backups() {
  if [[ ! -d "$BACKUP_DIR" ]]; then info "Резервных копий пока нет."; return 0; fi
  find "$BACKUP_DIR" -maxdepth 1 -type f -name '*.tar.gz' -printf '%TY-%Tm-%Td %TH:%TM  %s bytes  %p\n' | sort -r
}
service_status() {
  if ! command -v systemctl >/dev/null 2>&1; then err "systemctl недоступен."; return 1; fi
  systemctl --no-pager --full status x-ui || true
}
server_details() {
  . /etc/os-release 2>/dev/null || true
  printf '\nОС: %s\n' "${PRETTY_NAME:-unknown}"
  printf 'Ядро: %s\n' "$(uname -r)"
  printf 'Архитектура: %s\n' "$(uname -m)"
  printf 'CPU: %s\n' "$(awk -F: '/model name/ {gsub(/^ +/, "", $2); print $2; exit}' /proc/cpuinfo 2>/dev/null || echo unknown)"
  printf '\nОперативная память:\n'
  free -h 2>/dev/null || true
  printf '\nДиск:\n'
  df -h / 2>/dev/null || true
  printf '\nСлужба 3X-UI:\n'
  if command -v systemctl >/dev/null 2>&1; then
    systemctl is-active x-ui 2>/dev/null || true
    systemctl is-enabled x-ui 2>/dev/null || true
  fi
  printf '\nПрослушиваемые TCP/UDP порты (первые 40 строк):\n'
  if command -v ss >/dev/null 2>&1; then ss -tulpen 2>/dev/null | head -n 41; else warn "Команда ss не найдена."; fi
  printf '\nNginx:\n'
  if command -v nginx >/dev/null 2>&1; then nginx -v 2>&1; nginx -t 2>&1 || true; else info "Nginx не установлен."; fi
}
manage_3xui() {
  local choice
  while true; do
    header
    printf '                 УПРАВЛЕНИЕ 3X-UI\n\n'
    printf '  [1] Установить / обновить через официальный скрипт\n'
    printf '  [2] Статус службы\n'
    printf '  [3] Перезапустить службу\n'
    printf '  [4] Последние 100 строк журнала\n'
    printf '  [5] Открыть меню управления 3X-UI\n'
    printf '  [0] Назад\n\n'
    read -r -p "Выбор: " choice || return
    case "$choice" in
      1) run_upstream_installer; pause ;;
      2) service_status; pause ;;
      3) systemctl restart x-ui && ok "Команда перезапуска отправлена." || err "Не удалось перезапустить x-ui."; pause ;;
      4) journalctl -u x-ui -n 100 --no-pager 2>/dev/null || err "Не удалось прочитать журнал."; pause ;;
      5)
        if [[ -x /usr/local/x-ui/x-ui ]]; then /usr/local/x-ui/x-ui
        elif command -v x-ui >/dev/null 2>&1; then x-ui
        else warn "Команда x-ui не найдена. Сначала установи 3X-UI."; fi
        pause ;;
      0) return ;;
      *) warn "Неверный пункт."; pause ;;
    esac
  done
}
main() {
  need_root || exit 1
  check_os || exit 1
  local choice
  while true; do
    main_menu
    read -r -p "Выбери пункт: " choice || exit 0
    case "$choice" in
      1) manage_3xui ;;
      2) header; warn "Модуль смены доменов и Nginx/SSL будет добавлен после реализации безопасной миграции."; pause ;;
      3) backup_menu ;;
      4) header; warn "Модуль Telegram Web Proxy пока в разработке."; pause ;;
      5) header; warn "Модуль каскада пока в разработке."; pause ;;
      6) header; server_details; pause ;;
      0) info "Выход."; exit 0 ;;
      *) warn "Неверный пункт."; sleep 1 ;;
    esac
  done
}
main "$@"
