#!/usr/bin/env bash
# xui-auto-installer — independent management wrapper for 3X-UI
# Copyright (c) 2026 askerov911-coder
set -u

readonly VERSION="0.6.0"
readonly UPSTREAM_URL="https://raw.githubusercontent.com/MHSanaei/3x-ui/master/install.sh"
readonly UPSTREAM_PROJECT="https://github.com/MHSanaei/3x-ui"
readonly BACKUP_DIR="/var/backups/xui-auto-installer"

DETECTED_WEB_PORT=""
DETECTED_WEB_BASEPATH=""

detect_3xui_settings() {
  local db="/etc/x-ui/x-ui.db" detected
  DETECTED_WEB_PORT=""
  DETECTED_WEB_BASEPATH=""
  [[ -s "$db" ]] || return 1
  command -v python3 >/dev/null 2>&1 || return 1
  detected=$(python3 - "$db" <<'PY'
import sqlite3, sys
db = sys.argv[1]
try:
    con = sqlite3.connect("file:" + db + "?mode=ro", uri=True, timeout=3)
    tables = {r[0] for r in con.execute(
        "SELECT name FROM sqlite_master WHERE type='table'"
    )}
    if "settings" not in tables:
        raise RuntimeError("settings table missing")
    cols = {r[1] for r in con.execute("PRAGMA table_info(settings)")}
    key_col = next((c for c in ("key", "name") if c in cols), None)
    val_col = next((c for c in ("value", "val") if c in cols), None)
    if not key_col or not val_col:
        raise RuntimeError("unknown settings schema")
    rows = dict(con.execute(
        f'SELECT "{key_col}", "{val_col}" FROM settings '
        f'WHERE "{key_col}" IN (?, ?)',
        ("webPort", "webBasePath")
    ))
    port = str(rows.get("webPort", "")).strip()
    path = str(rows.get("webBasePath", "")).strip()
    con.close()
    if not port.isdigit() or not (1 <= int(port) <= 65535):
        raise RuntimeError("invalid webPort")
    if not path:
        raise RuntimeError("empty webBasePath")
    print(port + "|" + path)
except Exception:
    sys.exit(1)
PY
) || return 1
  IFS='|' read -r DETECTED_WEB_PORT DETECTED_WEB_BASEPATH <<< "$detected"
  [[ "$DETECTED_WEB_PORT" =~ ^[0-9]{1,5}$ ]] || return 1
  [[ "$DETECTED_WEB_BASEPATH" == /* ]] || return 1
  [[ "$DETECTED_WEB_BASEPATH" != *"//"* && "$DETECTED_WEB_BASEPATH" != *".."* ]] || return 1
  [[ "$DETECTED_WEB_BASEPATH" == */ ]] || DETECTED_WEB_BASEPATH="$DETECTED_WEB_BASEPATH/"
  [[ "$DETECTED_WEB_BASEPATH" =~ ^/[A-Za-z0-9/_-]+/$ ]] || return 1
  return 0
}

PANEL_DB_BACKUP=""

backup_3xui_database() {
  local db="/etc/x-ui/x-ui.db" stamp
  [[ -f "$db" && ! -L "$db" ]] || { err "База 3X-UI отсутствует или является ссылкой."; return 1; }
  command -v python3 >/dev/null 2>&1 || { err "Для безопасной работы с SQLite нужен Python 3."; return 1; }
  mkdir -p "$BACKUP_DIR" || return 1
  chmod 700 "$BACKUP_DIR" || return 1
  stamp=$(date -u +%Y%m%d-%H%M%S)
  PANEL_DB_BACKUP="$BACKUP_DIR/x-ui-db-before-proxy-$stamp.db"
  if ! python3 - "$db" "$PANEL_DB_BACKUP" <<'PY'
import os, sqlite3, sys
source, target = sys.argv[1:3]
src = sqlite3.connect("file:" + source + "?mode=ro", uri=True, timeout=5)
dst = sqlite3.connect(target)
try:
    src.backup(dst)
    result = dst.execute("PRAGMA integrity_check").fetchone()
    if not result or result[0] != "ok":
        raise RuntimeError("backup integrity check failed")
finally:
    dst.close()
    src.close()
os.chmod(target, 0o600)
PY
  then
    rm -f -- "$PANEL_DB_BACKUP"
    PANEL_DB_BACKUP=""
    err "Не удалось создать проверенную резервную копию базы 3X-UI."
    return 1
  fi
  ok "Резервная копия базы: $PANEL_DB_BACKUP"
}

apply_3xui_panel_settings() {
  local port=$1 basepath=$2
  python3 - "/etc/x-ui/x-ui.db" "$port" "$basepath" <<'PY'
import re, sqlite3, sys
db, port, path = sys.argv[1:4]
if not port.isdigit() or not (1 <= int(port) <= 65535):
    sys.exit("invalid panel port")
if not re.fullmatch(r"/[A-Za-z0-9_-]{20,80}/", path):
    sys.exit("invalid generated panel path")
con = sqlite3.connect(db, timeout=10)
try:
    con.execute("BEGIN IMMEDIATE")
    tables = {r[0] for r in con.execute("SELECT name FROM sqlite_master WHERE type='table'")}
    if "settings" not in tables:
        raise RuntimeError("settings table missing")
    cols = {r[1] for r in con.execute("PRAGMA table_info(settings)")}
    if not {"key", "value"}.issubset(cols):
        raise RuntimeError("unsupported settings schema")
    current = con.execute("SELECT value FROM settings WHERE key=?", ("webPort",)).fetchall()
    if len(current) != 1 or str(current[0][0]).strip() != port:
        raise RuntimeError("webPort changed or is ambiguous")
    values = {
        "webListen": "127.0.0.1",
        "webBasePath": path,
        "webDomain": "",
        "webCertFile": "",
        "webKeyFile": "",
    }
    for key, value in values.items():
        count = con.execute("SELECT count(*) FROM settings WHERE key=?", (key,)).fetchone()[0]
        if count > 1:
            raise RuntimeError("duplicate setting: " + key)
        if count == 1:
            con.execute("UPDATE settings SET value=? WHERE key=?", (value, key))
        else:
            con.execute("INSERT INTO settings(key,value) VALUES(?,?)", (key, value))
    for key, value in values.items():
        if con.execute("SELECT value FROM settings WHERE key=?", (key,)).fetchall() != [(value,)]:
            raise RuntimeError("setting verification failed: " + key)
    con.commit()
except Exception:
    con.rollback()
    raise
finally:
    con.close()
PY
}

restore_3xui_database() {
  local db="/etc/x-ui/x-ui.db"
  [[ -n "$PANEL_DB_BACKUP" && -s "$PANEL_DB_BACKUP" ]] || {
    err "Резервная копия базы не найдена; автоматический откат невозможен."
    return 1
  }
  systemctl stop x-ui >/dev/null 2>&1 || true
  if ! cp -a -- "$PANEL_DB_BACKUP" "$db"; then
    err "Не удалось восстановить базу 3X-UI из $PANEL_DB_BACKUP."
    return 1
  fi
  rm -f -- "$db-wal" "$db-shm"
  systemctl start x-ui || {
    err "База восстановлена, но службу x-ui запустить не удалось."
    return 1
  }
  ok "Исходная база 3X-UI восстановлена."
}

post_install_setup() {
  if detect_3xui_settings; then
    ok "Настройки панели определены автоматически."
    printf '  Порт панели: %s\n  WebBasePath: %s\n' "$DETECTED_WEB_PORT" "$DETECTED_WEB_BASEPATH"
  else
    warn "Не удалось безопасно прочитать webPort/WebBasePath из базы 3X-UI."
    warn "Установку это не отменяет. Настройки можно будет указать вручную позже."
  fi
  if confirm "Настроить домен, SSL и подключение панели прямо сейчас?"; then
    domain_ssl_wizard || { warn "Настройка домена/SSL не завершена."; return 1; }
    if [[ -n "$DETECTED_WEB_PORT" && -n "$DETECTED_WEB_BASEPATH" ]]; then
      proxy_panel_wizard
    else
      warn "Автоопределение настроек панели не удалось; reverse proxy сейчас не настраивал."
    fi
  else
    info "Можно продолжить настройку позже через пункты меню 2 и 7."
  fi
}

C_RESET='\033[0m'; C_RED='\033[31m'; C_GREEN='\033[32m'
C_YELLOW='\033[33m'; C_BLUE='\033[36m'

color() { [[ -t 1 && -z ${NO_COLOR:-} ]]; }
info() { if color; then printf "${C_BLUE}[INFO]${C_RESET} %s\n" "$*"; else printf '[INFO] %s\n' "$*"; fi; }
ok() { if color; then printf "${C_GREEN}[ OK ]${C_RESET} %s\n" "$*"; else printf '[ OK ] %s\n' "$*"; fi; }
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
  printf '  [2] Домен и SSL (Nginx + Certbot)\n'
  printf '  [3] Резервные копии\n'
  printf '  [4] Telegram Web Proxy             [скоро]\n'
  printf '  [5] Каскад между VPS               [скоро]\n'
  printf '  [6] Данные и диагностика сервера\n'
  printf '  [7] Подключить панель 3X-UI к домену\n'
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
  if (( status == 0 )); then
    ok "Установщик завершил работу."
    post_install_setup || warn "Автоматическая настройка домена пропущена или завершилась с ошибкой."
  else
    err "Установщик завершился с кодом $status."
  fi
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

domain_ssl_wizard() {
  local domain email public_ip resolved config_file backup_dir stamp
  command -v apt-get >/dev/null 2>&1 || { err "Поддерживаются только Debian/Ubuntu."; return 1; }
  command -v curl >/dev/null 2>&1 || { err "Не найден curl."; return 1; }
  read -r -p "Домен (например, panel.example.com): " domain || return 1
  domain=${domain,,}
  [[ "$domain" =~ ^([a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z]{2,63}$ ]] || { err "Некорректный домен."; return 1; }
  read -r -p "Email для Let's Encrypt: " email || return 1
  [[ "$email" =~ ^[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]+$ ]] || { err "Некорректный email."; return 1; }

  public_ip=$(curl -4fsS --connect-timeout 8 --max-time 15 https://api.ipify.org) || { err "Не удалось определить публичный IPv4."; return 1; }
  resolved=$(getent ahostsv4 "$domain" 2>/dev/null | awk '{print $1}' | sort -u | paste -sd ' ' -)
  [[ -n "$resolved" ]] || { err "Для домена не найдена A-запись."; return 1; }
  tr ' ' '\n' <<< "$resolved" | grep -Fxq "$public_ip" || {
    err "A-записи ($resolved) не содержат IP VPS ($public_ip)."; return 1;
  }

  config_file="/etc/nginx/sites-available/xui-auto-${domain}.conf"
  [[ ! -e "$config_file" && ! -L "/etc/nginx/sites-enabled/xui-auto-${domain}.conf" ]] || {
    err "Конфигурация для домена уже существует."; return 1;
  }
  if grep -R -E "server_name[[:space:]]+[^;]*${domain}([[:space:];]|$)" /etc/nginx/sites-enabled /etc/nginx/conf.d 2>/dev/null | grep -q .; then
    err "Nginx уже содержит server_name для этого домена."; return 1
  fi

  printf '\nПлан: установить Nginx/Certbot, сохранить текущий конфиг, добавить HTTP-сайт и выпустить SSL.\n'
  printf 'Домен: %s\nIP VPS: %s\nA-записи: %s\n' "$domain" "$public_ip" "$resolved"
  warn "TCP-порты 80 и 443 должны быть доступны из интернета. Firewall скрипт не меняет."
  confirm "Продолжить?" || { info "Отменено."; return 0; }

  stamp=$(date -u +%Y%m%d-%H%M%S)
  backup_dir="$BACKUP_DIR/nginx-before-${domain}-${stamp}"
  mkdir -p "$backup_dir" || return 1
  chmod 700 "$BACKUP_DIR" "$backup_dir" 2>/dev/null || true
  if [[ -d /etc/nginx ]]; then
    cp -a /etc/nginx "$backup_dir/" || { err "Не удалось создать резервную копию."; return 1; }
  fi

  export DEBIAN_FRONTEND=noninteractive
  apt-get update && apt-get install -y nginx certbot python3-certbot-nginx || {
    err "Установка пакетов не удалась."; return 1;
  }
  mkdir -p /etc/nginx/sites-available /etc/nginx/sites-enabled
  cat > "$config_file" <<EOF
server {
    listen 80;
    listen [::]:80;
    server_name ${domain};
    location / {
        default_type text/plain;
        return 200 "Domain connected; HTTPS setup completed separately.\\n";
    }
}
EOF
  ln -s "$config_file" "/etc/nginx/sites-enabled/xui-auto-${domain}.conf" || {
    rm -f "$config_file"; err "Не удалось включить конфигурацию."; return 1;
  }
  if ! nginx -t; then
    rm -f "/etc/nginx/sites-enabled/xui-auto-${domain}.conf" "$config_file"
    err "Проверка Nginx не пройдена; новый сайт удалён."; return 1
  fi
  systemctl enable --now nginx || { err "Не удалось запустить Nginx."; return 1; }
  if ! certbot --nginx -d "$domain" --non-interactive --agree-tos -m "$email" --redirect; then
    warn "Сертификат не выпущен. Резервная копия: $backup_dir"
    return 1
  fi
  nginx -t && systemctl reload nginx || { err "Итоговая проверка Nginx не пройдена."; return 1; }
  ok "SSL установлен: https://$domain"
  info "Проксирование панели 3X-UI будет отдельным шагом после проверки порта и WebBasePath."
  info "Резервная копия: $backup_dir"
}


proxy_panel_wizard() {
  local domain port basepath cert_key cert_file config_file backup_dir stamp tmpconf
  local db_changed=0
  command -v nginx >/dev/null 2>&1 || { err "Nginx не установлен. Сначала выполни пункт 2."; return 1; }
  command -v systemctl >/dev/null 2>&1 || { err "systemd недоступен."; return 1; }
  command -v openssl >/dev/null 2>&1 || { err "Не найден openssl."; return 1; }
  read -r -p "Домен с установленным SSL (например, panel.example.com): " domain || return 1
  domain=${domain,,}
  [[ "$domain" =~ ^([a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z]{2,63}$ ]] || { err "Некорректный домен."; return 1; }
  if detect_3xui_settings; then
    port=$DETECTED_WEB_PORT
    printf "Найден текущий порт панели: %s\\n" "$port"
  else
    err "Не удалось прочитать webPort из базы 3X-UI. Базу не буду менять вслепую."
    return 1
  fi
  basepath="/$(openssl rand -hex 16)" || { err "Не удалось создать секретный WebBasePath."; return 1; }
  basepath="$basepath/"
  [[ "$basepath" =~ ^/[A-Za-z0-9_-]{20,80}/$ ]] || { err "Сгенерирован некорректный WebBasePath."; return 1; }

  cert_file="/etc/letsencrypt/live/$domain/fullchain.pem"
  cert_key="/etc/letsencrypt/live/$domain/privkey.pem"
  [[ -s "$cert_file" && -s "$cert_key" ]] || { err "Сертификат для $domain не найден. Сначала выпусти SSL через пункт 2."; return 1; }
  [[ -d /etc/nginx/sites-available && -d /etc/nginx/sites-enabled ]] || {
    err "Не найдены каталоги sites-available/sites-enabled. Автоматически менять структуру Nginx небезопасно."; return 1;
  }
  config_file="/etc/nginx/sites-available/xui-auto-$domain.conf"
  if [[ ! -e "$config_file" || ! -L "/etc/nginx/sites-enabled/xui-auto-$domain.conf" ]]; then
    err "Не найдена управляемая конфигурация этого установщика. Не буду перезаписывать чужие сайты."; return 1;
  fi
  if ! systemctl is-active --quiet x-ui; then
    warn "Служба x-ui не активна. Проверь её перед продолжением."; return 1
  fi
  if ! timeout 3 bash -c ":</dev/tcp/127.0.0.1/$port" 2>/dev/null; then
    err "На 127.0.0.1:$port нет доступного TCP-сервиса. Проверь порт панели."; return 1
  fi

  printf '\\nБудет настроено по схеме 3X-UI AUTO NGINX:\\n'
  printf '  Домен: https://%s%s\\n  Backend: http://127.0.0.1:%s\\n' "$domain" "$basepath" "$port"
  printf '  WebBasePath будет заменён на случайный: %s\\n' "$basepath"
  printf '  webListen будет изменён на 127.0.0.1\\n'
  printf '  webDomain/webCertFile/webKeyFile будут очищены: TLS завершает Nginx\\n'
  warn "Перезапуск x-ui вызовет кратковременный обрыв активных подключений. Настройки inbound, клиентов и Reality скрипт не меняет."
  confirm "Создать резервную копию, изменить настройки 3X-UI и применить reverse proxy?" || { info "Отменено."; return 0; }

  stamp=$(date -u +%Y%m%d-%H%M%S)
  backup_dir="$BACKUP_DIR/nginx-proxy-$stamp"
  mkdir -p "$backup_dir" || return 1
  chmod 700 "$BACKUP_DIR" "$backup_dir" 2>/dev/null || true
  cp -a "$config_file" "$backup_dir/" || { err "Не удалось сохранить текущую конфигурацию Nginx."; return 1; }
  backup_3xui_database || return 1

  if ! systemctl stop x-ui; then
    err "Не удалось остановить x-ui; база не изменена."
    return 1
  fi
  if ! apply_3xui_panel_settings "$port" "$basepath"; then
    err "Не удалось обновить настройки 3X-UI. Восстанавливаю исходную базу."
    restore_3xui_database || true
    return 1
  fi
  db_changed=1
  if ! systemctl start x-ui; then
    err "Не удалось запустить 3X-UI с новыми настройками. Выполняю откат."
    restore_3xui_database || true
    return 1
  fi
  sleep 2
  if ! systemctl is-active --quiet x-ui || ! timeout 5 bash -c ":</dev/tcp/127.0.0.1/$port" 2>/dev/null; then
    err "Панель не поднялась на loopback после изменения настроек. Выполняю откат."
    restore_3xui_database || true
    return 1
  fi

  tmpconf=$(mktemp /etc/nginx/.xui-proxy.XXXXXX) || {
    restore_3xui_database || true
    return 1
  }
  cat > "$tmpconf" <<EOF
server {
    listen 80;
    listen [::]:80;
    server_name $domain;
    return 301 https://\$host\$request_uri;
}

server {
    listen 443 ssl;
    listen [::]:443 ssl;
    server_name $domain;

    ssl_certificate $cert_file;
    ssl_certificate_key $cert_key;
    ssl_protocols TLSv1.2 TLSv1.3;

    location = / {
        return 302 $basepath;
    }

    location $basepath {
        proxy_pass http://127.0.0.1:$port;
        proxy_http_version 1.1;
        proxy_set_header Host \$host;
        proxy_set_header X-Real-IP \$remote_addr;
        proxy_set_header X-Forwarded-For \$proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto https;
        proxy_set_header Upgrade \$http_upgrade;
        proxy_set_header Connection "upgrade";
        proxy_read_timeout 86400;
        proxy_send_timeout 86400;
        proxy_buffering off;
    }
}
EOF
  if ! grep -qE '^[[:space:]]*include[[:space:]]+/etc/nginx/sites-enabled/\*' /etc/nginx/nginx.conf; then
    rm -f "$tmpconf"
    err "nginx.conf не подключает sites-enabled. Выполняю откат настроек панели."
    restore_3xui_database || true
    return 1
  fi
  if ! mv "$tmpconf" "$config_file"; then
    rm -f "$tmpconf"
    err "Не удалось записать конфигурацию Nginx. Выполняю откат настроек панели."
    restore_3xui_database || true
    return 1
  fi
  if ! nginx -t; then
    cp -a "$backup_dir/$(basename "$config_file")" "$config_file"
    nginx -t >/dev/null 2>&1 || true
    err "Новая конфигурация Nginx не прошла проверку. Выполняю откат настроек панели."
    (( db_changed )) && restore_3xui_database || true
    return 1
  fi
  if ! systemctl reload nginx; then
    cp -a "$backup_dir/$(basename "$config_file")" "$config_file"
    nginx -t >/dev/null 2>&1 && systemctl reload nginx || true
    err "Перезагрузка Nginx не удалась. Выполняю откат настроек панели."
    (( db_changed )) && restore_3xui_database || true
    return 1
  fi
  local response_code
  response_code=$(curl -q -sS --resolve "$domain:443:127.0.0.1" --connect-timeout 3 --max-time 10 \
    -o /dev/null -w '%{http_code}' "https://$domain$basepath" 2>/dev/null || true)
  if [[ "$response_code" != "200" ]]; then
    cp -a "$backup_dir/$(basename "$config_file")" "$config_file"
    nginx -t >/dev/null 2>&1 && systemctl reload nginx || true
    err "Проверка HTTPS панели не прошла (HTTP $response_code). Восстанавливаю базу 3X-UI."
    (( db_changed )) && restore_3xui_database || true
    return 1
  fi
  ok "Панель подключена: https://$domain$basepath"
  ok "3X-UI слушает только 127.0.0.1:$port."
  info "Новый WebBasePath сохранён в базе 3X-UI."
  info "Резервная копия базы: $PANEL_DB_BACKUP"
  info "Резервная копия Nginx: $backup_dir"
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
      2) header; domain_ssl_wizard; pause ;;
      3) backup_menu ;;
      4) header; warn "Модуль Telegram Web Proxy пока в разработке."; pause ;;
      5) header; warn "Модуль каскада пока в разработке."; pause ;;
      6) header; server_details; pause ;;
      7) header; proxy_panel_wizard; pause ;;
      0) info "Выход."; exit 0 ;;
      *) warn "Неверный пункт."; sleep 1 ;;
    esac
  done
}
main "$@"
