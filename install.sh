#!/usr/bin/env bash
# ══════════════════════════════════════════════════════════════════════════════
#  LUPUS Alert Server – One-Line Installer
#  Aufruf (auf dem Proxmox-Host als root):
#
#  bash <(curl -fsSL https://raw.githubusercontent.com/yodaeichen/lupus-alert/main/install.sh)
#
# ══════════════════════════════════════════════════════════════════════════════

set -euo pipefail

# ── Repo-Konfiguration ────────────────────────────────────────────────────────
GITHUB_USER="${GITHUB_USER:-yodaeichen}"
GITHUB_REPO="${GITHUB_REPO:-lupus-alert}"
GITHUB_BRANCH="${GITHUB_BRANCH:-main}"
REPO_URL="https://github.com/${GITHUB_USER}/${GITHUB_REPO}"

# ── Farben ────────────────────────────────────────────────────────────────────
RED='\033[0;31m'; ORANGE='\033[0;33m'; GREEN='\033[0;32m'
CYAN='\033[0;36m'; BOLD='\033[1m'; NC='\033[0m'

msg()  { echo -e "${CYAN}${BOLD}[INFO]${NC} $*"; }
ok()   { echo -e "${GREEN}${BOLD}[ OK ]${NC} $*"; }
warn() { echo -e "${ORANGE}${BOLD}[WARN]${NC} $*"; }
err()  { echo -e "${RED}${BOLD}[ERR ]${NC} $*"; exit 1; }
ask()  { echo -en "${ORANGE}${BOLD} ❯  ${NC}$* "; }
step() { echo -e "\n${BOLD}━━━ $* $(printf '━%.0s' {1..40})${NC}\n"; }

# ── Banner ────────────────────────────────────────────────────────────────────
clear 2>/dev/null || true
echo -e "${RED}${BOLD}"
cat <<'BANNER'
  ██╗     ██╗   ██╗██████╗ ██╗   ██╗███████╗
  ██║     ██║   ██║██╔══██╗██║   ██║██╔════╝
  ██║     ██║   ██║██████╔╝██║   ██║███████╗
  ██║     ██║   ██║██╔═══╝ ██║   ██║╚════██║
  ███████╗╚██████╔╝██║     ╚██████╔╝███████║
  ╚══════╝ ╚═════╝ ╚═╝      ╚═════╝ ╚══════╝
BANNER
echo -e "${NC}"
echo -e "  ${BOLD}LUPUS Alert Server${NC} – Proxmox LXC Installer"
echo -e "  Webhook → Telegram · ntfy · E-Mail · SMS"
echo -e "  ${CYAN}${REPO_URL}${NC}"
echo ""

# ── Voraussetzungen ───────────────────────────────────────────────────────────
step "Voraussetzungen prüfen"
[[ "$(id -u)" -eq 0 ]]          || err "Bitte als root ausführen!"
command -v pct    &>/dev/null    || err "pct nicht gefunden – bitte auf Proxmox-Host ausführen!"
command -v pvesh  &>/dev/null    || err "pvesh nicht gefunden!"
command -v curl   &>/dev/null    || err "curl nicht gefunden!"
ok "Proxmox-Host erkannt ($(pveversion | head -1))"

# ── LXC Konfiguration ─────────────────────────────────────────────────────────
step "Container Konfiguration"

NEXT_ID=$(pvesh get /cluster/nextid 2>/dev/null || echo "200")
ask "Container-ID [$NEXT_ID]:"; read -r v; CT_ID="${v:-$NEXT_ID}"

ask "Hostname [lupus-alert]:"; read -r v; CT_HOSTNAME="${v:-lupus-alert}"

ask "RAM in MB [512]:"; read -r v; CT_RAM="${v:-512}"

ask "Disk in GB [4]:"; read -r v; CT_DISK="${v:-4}"

ask "CPU-Kerne [1]:"; read -r v; CT_CORES="${v:-1}"

# Storage
STORAGES=$(pvesh get /nodes/"$(hostname)"/storage --output-format json 2>/dev/null \
  | python3 -c "import sys,json; [print(s['storage']) for s in json.load(sys.stdin)]" 2>/dev/null \
  || echo "local-lvm local")
ask "Storage (verfügbar: $STORAGES) [local-lvm]:"; read -r v; CT_STORAGE="${v:-local-lvm}"

ask "Netzwerk-Bridge [vmbr0]:"; read -r v; CT_BRIDGE="${v:-vmbr0}"

ask "IP/CIDR oder 'dhcp' [dhcp]:"; read -r v; CT_IP="${v:-dhcp}"
CT_GW=""
if [[ "$CT_IP" != "dhcp" ]]; then
  ask "Gateway:"; read -r CT_GW
fi

ask "Root-Passwort für den Container:"; read -rs CT_PASS; echo ""
[[ ${#CT_PASS} -ge 5 ]] || err "Das Passwort braucht mindestens 5 Zeichen (Vorgabe von Proxmox)."

# ── Alert-Konfiguration ───────────────────────────────────────────────────────
step "Alert-Kanäle konfigurieren"

# Webhook Token
ask "Webhook-Token (leer = auto-generieren):"; read -r v
if [[ -z "$v" ]]; then
  WEBHOOK_TOKEN=$(openssl rand -hex 32 2>/dev/null || tr -d '-' < /proc/sys/kernel/random/uuid)
  echo -e "  ${GREEN}Generiert:${NC} $WEBHOOK_TOKEN"
else
  WEBHOOK_TOKEN="$v"
fi

# Telegram
echo ""
ask "Telegram aktivieren? [J/n]:"; read -r v
if [[ "${v,,}" != "n" ]]; then
  TELEGRAM_ENABLED=true
  ask "Bot-Token (von @BotFather):"; read -r TELEGRAM_BOT_TOKEN
  ask "Chat-ID(s) kommagetrennt:";   read -r TELEGRAM_CHAT_IDS
else
  TELEGRAM_ENABLED=false; TELEGRAM_BOT_TOKEN=""; TELEGRAM_CHAT_IDS=""
fi

# ntfy
echo ""
ask "ntfy Push aktivieren? [J/n]:"; read -r v
if [[ "${v,,}" != "n" ]]; then
  NTFY_ENABLED=true
  ask "ntfy URL [https://ntfy.sh]:"; read -r v; NTFY_URL="${v:-https://ntfy.sh}"
  ask "Topic [lupus-alarm]:";        read -r v; NTFY_TOPIC="${v:-lupus-alarm}"
  ask "ntfy Token (leer = kein Auth):"; read -r NTFY_TOKEN
else
  NTFY_ENABLED=false; NTFY_URL="https://ntfy.sh"; NTFY_TOPIC="lupus-alarm"; NTFY_TOKEN=""
fi

# E-Mail
echo ""
ask "E-Mail aktivieren? [J/n]:"; read -r v
if [[ "${v,,}" != "n" ]]; then
  EMAIL_ENABLED=true
  ask "SMTP-Host [smtp.gmail.com]:"; read -r v; SMTP_HOST="${v:-smtp.gmail.com}"
  ask "SMTP-Port [587]:";            read -r v; SMTP_PORT="${v:-587}"
  ask "SMTP-User:";                  read -r SMTP_USER
  ask "SMTP-Passwort:";              read -rs SMTP_PASS; echo ""
  ask "Absender [$SMTP_USER]:";      read -r v; SMTP_FROM="${v:-$SMTP_USER}"
  ask "Empfänger kommagetrennt:";    read -r EMAIL_TO
else
  EMAIL_ENABLED=false; SMTP_HOST=""; SMTP_PORT=587
  SMTP_USER=""; SMTP_PASS=""; SMTP_FROM=""; EMAIL_TO=""
fi

# SMS
echo ""
ask "SMS aktivieren? [J/n]:"; read -r v
if [[ "${v,,}" != "n" ]]; then
  SMS_ENABLED=true
  ask "Anbieter – sipgate oder twilio [sipgate]:"; read -r v; SMS_PROVIDER="${v:-sipgate}"
  ask "Empfänger (+49...) kommagetrennt:";         read -r SMS_TO
  if [[ "$SMS_PROVIDER" == "twilio" ]]; then
    ask "Twilio Account SID:";  read -r TWILIO_ACCOUNT_SID
    ask "Twilio Auth Token:";   read -rs TWILIO_AUTH_TOKEN; echo ""
    ask "Twilio Absender-Nr.:"; read -r TWILIO_FROM
    SIPGATE_TOKEN_ID=""; SIPGATE_TOKEN=""; SIPGATE_SMS_ID="s0"
  else
    ask "sipgate Token-ID:";    read -r SIPGATE_TOKEN_ID
    ask "sipgate Token:";       read -rs SIPGATE_TOKEN; echo ""
    ask "sipgate SMS-ID [s0]:"; read -r v; SIPGATE_SMS_ID="${v:-s0}"
    TWILIO_ACCOUNT_SID=""; TWILIO_AUTH_TOKEN=""; TWILIO_FROM=""
  fi
else
  SMS_ENABLED=false; SMS_PROVIDER="sipgate"; SMS_TO=""
  SIPGATE_TOKEN_ID=""; SIPGATE_TOKEN=""; SIPGATE_SMS_ID="s0"
  TWILIO_ACCOUNT_SID=""; TWILIO_AUTH_TOKEN=""; TWILIO_FROM=""
fi

# ── Zusammenfassung & Bestätigung ─────────────────────────────────────────────
step "Zusammenfassung"
echo -e "  CT-ID / Hostname : ${BOLD}${CT_ID} / ${CT_HOSTNAME}${NC}"
echo -e "  IP               : ${BOLD}${CT_IP}${NC}"
echo -e "  Storage / RAM    : ${BOLD}${CT_STORAGE} / ${CT_RAM} MB${NC}"
echo -e "  Telegram         : ${BOLD}${TELEGRAM_ENABLED}${NC}"
echo -e "  ntfy             : ${BOLD}${NTFY_ENABLED}${BOLD} (${NTFY_URL}/${NTFY_TOPIC})${NC}"
echo -e "  E-Mail           : ${BOLD}${EMAIL_ENABLED}${NC}"
echo -e "  SMS              : ${BOLD}${SMS_ENABLED} (${SMS_PROVIDER})${NC}"
echo ""
ask "Jetzt installieren? [J/n]:"; read -r v
[[ "${v,,}" == "n" ]] && { echo "Abgebrochen."; exit 0; }

# ── Debian 12 Template ────────────────────────────────────────────────────────
step "Debian 12 LXC-Template"
TEMPLATE_STORE="local"
# Die Versionsnummer im Namen ändert sich laufend, deshalb die aktuelle aus dem Katalog nehmen
pveam update &>/dev/null || warn "Template-Katalog nicht aktualisiert – nutze den vorhandenen Stand"
TEMPLATE=$(pveam available --section system 2>/dev/null | awk '$2 ~ /^debian-12-standard_.*amd64/ {print $2}' | sort -V | tail -n 1)
VORHANDEN=$(pveam list "$TEMPLATE_STORE" 2>/dev/null | awk '$1 ~ /debian-12-standard_.*amd64/ {sub(/.*\//, "", $1); print $1}' | sort -V | tail -n 1)
[[ -n "$TEMPLATE" ]] || TEMPLATE="$VORHANDEN"
[[ -n "$TEMPLATE" ]] || err "Kein Debian-12-Template gefunden (pveam available --section system)."
if [[ "$TEMPLATE" != "$VORHANDEN" ]]; then
  msg "Lade Template herunter..."
  pveam download "$TEMPLATE_STORE" "$TEMPLATE"
fi
ok "Template: $TEMPLATE"

# ── Container erstellen & starten ─────────────────────────────────────────────
step "Erstelle LXC CT${CT_ID}"
NET="name=eth0,bridge=${CT_BRIDGE}"
if [[ "$CT_IP" == "dhcp" ]]; then NET+=",ip=dhcp"
else NET+=",ip=${CT_IP}"; [[ -n "$CT_GW" ]] && NET+=",gw=${CT_GW}"; fi

pct create "$CT_ID" "${TEMPLATE_STORE}:vztmpl/${TEMPLATE}" \
  --hostname  "$CT_HOSTNAME" \
  --password  "$CT_PASS" \
  --storage   "$CT_STORAGE" \
  --rootfs    "${CT_STORAGE}:${CT_DISK}" \
  --memory    "$CT_RAM" \
  --cores     "$CT_CORES" \
  --net0      "$NET" \
  --unprivileged 1 \
  --features  nesting=1 \
  --onboot    1 \
  --start     1

ok "Container CT${CT_ID} gestartet"
msg "Warte auf das Netzwerk im Container..."
NETZ=""
for _ in {1..30}; do
  if pct exec "$CT_ID" -- getent hosts github.com </dev/null &>/dev/null; then NETZ=1; break; fi
  sleep 2
done
[[ -n "$NETZ" ]] || err "Der Container erreicht github.com nicht. Bitte IP, Gateway und DNS prüfen. CT${CT_ID} bleibt zur Prüfung stehen."

# ── .env schreiben ────────────────────────────────────────────────────────────
ENVTMP=$(mktemp)
cat > "$ENVTMP" <<ENVEOF
PORT=3000
WEBHOOK_TOKEN=${WEBHOOK_TOKEN}

TELEGRAM_ENABLED=${TELEGRAM_ENABLED}
TELEGRAM_BOT_TOKEN=${TELEGRAM_BOT_TOKEN}
TELEGRAM_CHAT_IDS=${TELEGRAM_CHAT_IDS}

NTFY_ENABLED=${NTFY_ENABLED}
NTFY_URL=${NTFY_URL}
NTFY_TOPIC=${NTFY_TOPIC}
NTFY_TOKEN=${NTFY_TOKEN}

EMAIL_ENABLED=${EMAIL_ENABLED}
SMTP_HOST=${SMTP_HOST}
SMTP_PORT=${SMTP_PORT}
SMTP_USER=${SMTP_USER}
SMTP_PASS=${SMTP_PASS}
SMTP_FROM=${SMTP_FROM}
EMAIL_TO=${EMAIL_TO}

SMS_ENABLED=${SMS_ENABLED}
SMS_PROVIDER=${SMS_PROVIDER}
SMS_TO=${SMS_TO}
SIPGATE_TOKEN_ID=${SIPGATE_TOKEN_ID}
SIPGATE_TOKEN=${SIPGATE_TOKEN}
SIPGATE_SMS_ID=${SIPGATE_SMS_ID}
TWILIO_ACCOUNT_SID=${TWILIO_ACCOUNT_SID}
TWILIO_AUTH_TOKEN=${TWILIO_AUTH_TOKEN}
TWILIO_FROM=${TWILIO_FROM}
ENVEOF

pct push "$CT_ID" "$ENVTMP" /root/.lupus-env --perms 600
rm -f "$ENVTMP"

# ── App im Container installieren ─────────────────────────────────────────────
step "Installiere LUPUS Alert Server im Container"

# Als Datei übergeben: Über die Standardeingabe könnte apt Teile des Skripts verschlucken
INNERTMP=$(mktemp)
cat > "$INNERTMP" <<INNERSCRIPT
#!/usr/bin/env bash
set -euo pipefail
export LANG=C.UTF-8 LC_ALL=C.UTF-8
export DEBIAN_FRONTEND=noninteractive
echo "--- Pakete ---"
apt-get update -q
apt-get install -y -q curl ca-certificates git

echo "--- Node.js 24 ---"
curl -fsSL https://deb.nodesource.com/setup_24.x -o /tmp/nodesource.sh
bash /tmp/nodesource.sh >/dev/null
rm -f /tmp/nodesource.sh
apt-get install -y -q nodejs

echo "--- Repo clonen ---"
git clone --depth 1 --branch ${GITHUB_BRANCH} https://github.com/${GITHUB_USER}/${GITHUB_REPO}.git /opt/lupus-alert

echo "--- .env einrichten ---"
cp /root/.lupus-env /opt/lupus-alert/.env
chmod 600 /opt/lupus-alert/.env
rm /root/.lupus-env

echo "--- Dependencies & Build ---"
cd /opt/lupus-alert
npm ci --no-audit --no-fund
npm run build
npm prune --omit=dev --no-audit --no-fund

echo "--- Benutzer anlegen ---"
useradd -r -s /bin/false -d /opt/lupus-alert lupus 2>/dev/null || true
chown -R lupus:lupus /opt/lupus-alert
chmod 600 /opt/lupus-alert/.env

echo "--- systemd Service ---"
cp /opt/lupus-alert/lupus-alert.service /etc/systemd/system/
systemctl daemon-reload
systemctl enable lupus-alert
systemctl restart lupus-alert
for _ in 1 2 3 4 5 6 7 8 9 10; do
  if curl -fsS http://127.0.0.1:3000/health >/dev/null 2>&1; then echo "Service läuft!"; exit 0; fi
  sleep 1
done
echo "FEHLER: Der Service antwortet nicht."
journalctl -u lupus-alert -n 30 --no-pager
exit 1
INNERSCRIPT
pct push "$CT_ID" "$INNERTMP" /root/lupus-setup.sh --perms 700
rm -f "$INNERTMP"
pct exec "$CT_ID" -- bash /root/lupus-setup.sh </dev/null || err "Installation im Container fehlgeschlagen, siehe Meldungen oben."
pct exec "$CT_ID" -- rm -f /root/lupus-setup.sh </dev/null || true

# ── Abschluss ─────────────────────────────────────────────────────────────────
step "Installation abgeschlossen"

CT_FINAL_IP=$(pct exec "$CT_ID" -- bash -c "hostname -I 2>/dev/null | awk '{print \$1}'" 2>/dev/null || echo "?")

echo ""
echo -e "  ${GREEN}${BOLD}╔═══════════════════════════════════════════════╗${NC}"
echo -e "  ${GREEN}${BOLD}║   ✅  LUPUS Alert Server ist bereit!          ║${NC}"
echo -e "  ${GREEN}${BOLD}╚═══════════════════════════════════════════════╝${NC}"
echo ""
echo -e "  ${BOLD}Container:${NC}     CT${CT_ID} · ${CT_HOSTNAME}"
echo -e "  ${BOLD}IP-Adresse:${NC}    ${CT_FINAL_IP}"
echo -e "  ${BOLD}Dashboard:${NC}     ${CYAN}http://${CT_FINAL_IP}:3000/${NC}"
echo ""
echo -e "  ${BOLD}━━━ LUPUS Gerät konfigurieren ━━━━━━━━━━━━━━━━━${NC}"
echo -e "  URL:    http://${CT_FINAL_IP}:3000/webhook/alarm"
echo -e "  Param:  ?device=SD-GSM&event=FIRE&location=Keller"
echo -e "  Header: Authorization: Bearer ${WEBHOOK_TOKEN}"
echo ""
echo -e "  ${BOLD}━━━ Soforttest ━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${NC}"
echo -e "  ${CYAN}curl -X POST http://${CT_FINAL_IP}:3000/api/test \\${NC}"
echo -e "  ${CYAN}  -H 'Authorization: Bearer ${WEBHOOK_TOKEN}' \\${NC}"
echo -e "  ${CYAN}  -H 'Content-Type: application/json' \\${NC}"
echo -e "  ${CYAN}  -d '{\"channel\":\"all\"}'${NC}"
echo ""
echo -e "  ${BOLD}━━━ Logs & Verwaltung ━━━━━━━━━━━━━━━━━━━━━━━━━${NC}"
echo -e "  Logs:      pct exec ${CT_ID} -- journalctl -u lupus-alert -f"
echo -e "  Neustart:  pct exec ${CT_ID} -- systemctl restart lupus-alert"
echo -e "  Config:    pct exec ${CT_ID} -- nano /opt/lupus-alert/.env"
echo ""
