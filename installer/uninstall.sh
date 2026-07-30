#!/usr/bin/env bash
# Remove LiteLayer from this machine.
#
# Reverses installer/install.sh: stops and deletes the services it created, the
# program units it generated, its code and its configuration.
#
# It does NOT touch the contents of your drives. The only thing it does to a
# drive is unmount it. If a drive cannot be unmounted the script stops rather
# than deleting a directory that still has a filesystem on it — deleting a live
# mountpoint would delete the user's actual files, which is the one mistake this
# script must never make.
#
# System packages (caddy, python, avahi, any VPN) are left installed: this box
# may well be using them for something else, and removing them is not ours to
# decide. `--purge-caddy` opts into removing the Caddy config we overwrote.
set -uo pipefail

INSTALL_DIR="/opt/litelayer"
CONFIG_DIR="/etc/litelayer"
LOG_DIR="/var/log/litelayer"
MOUNT_ROOT="/srv/litelayer/mounts"
UNIT_DIR="/etc/systemd/system"

PURGE_CADDY=0
KEEP_CONFIG=0
for arg in "$@"; do
  case "$arg" in
    --purge-caddy) PURGE_CADDY=1 ;;
    --keep-config) KEEP_CONFIG=1 ;;
    *) echo "Unknown option: $arg" >&2; exit 2 ;;
  esac
done

R='\033[0;31m'; G='\033[0;32m'; Y='\033[1;33m'; B='\033[0;34m'; C='\033[0;36m'; NC='\033[0m'
info() { echo -e "${G}[✓]${NC} $*"; }
step() { echo -e "${B}[→]${NC} $*"; }
warn() { echo -e "${Y}[!]${NC} $*"; }
die()  { echo -e "${R}[✗]${NC} $*" >&2; exit 1; }
header() { echo -e "\n${C}── $* ──${NC}"; }

[[ $EUID -eq 0 ]] || die "Run as root: sudo bash $0"

header "Removing LiteLayer"

# ── Services ─────────────────────────────────────────────────────────────────
# Program units are generated per imported program, so they're discovered rather
# than listed. The kiosk and the update timer come from the installer.
step "Stopping services…"
UNITS=(litelayer.service litelayer-update.timer litelayer-update.service
       litelayer-cloudflare.service litelayer-kiosk.service)
while IFS= read -r unit; do
  [[ -n "$unit" ]] && UNITS+=("$unit")
done < <(systemctl list-unit-files --no-legend --no-pager 'litelayer-prog-*.service' 2>/dev/null | awk '{print $1}')

for unit in "${UNITS[@]}"; do
  systemctl disable --now "$unit" >/dev/null 2>&1 || true
done
info "Services stopped (${#UNITS[@]} units)"

step "Removing unit files…"
for unit in "${UNITS[@]}"; do
  rm -f "$UNIT_DIR/$unit"
done
systemctl daemon-reload 2>/dev/null || true
systemctl reset-failed 2>/dev/null || true
info "Unit files removed"

# ── Drives ───────────────────────────────────────────────────────────────────
# This is the dangerous part, so it is the careful part.
header "Drives"
if [[ -d "$MOUNT_ROOT" ]]; then
  step "Unmounting drives under $MOUNT_ROOT…"
  # Deepest paths first, so nested mounts come apart in the right order.
  while IFS= read -r mp; do
    [[ -z "$mp" ]] && continue
    umount "$mp" 2>/dev/null || umount -l "$mp" 2>/dev/null || true
  done < <(findmnt -rno TARGET --submounts "$MOUNT_ROOT" 2>/dev/null | sort -r)

  # Anything still mounted after that is a hard stop. Removing the directory
  # now would delete the files on the drive itself.
  STILL=$(findmnt -rno TARGET --submounts "$MOUNT_ROOT" 2>/dev/null | wc -l)
  if [[ "$STILL" -gt 0 ]]; then
    warn "Still mounted:"
    findmnt -rno TARGET --submounts "$MOUNT_ROOT" 2>/dev/null | sed 's/^/    /'
    die "Could not unmount every drive. Nothing under $MOUNT_ROOT was deleted.
    Close anything using those drives (or unplug them) and run this again.
    Your files are untouched."
  fi
  info "All drives unmounted"

  # Only ever remove empty mountpoint directories. rmdir refuses to delete a
  # non-empty one, which is exactly the safety property wanted here: if
  # something unexpected is on disk at that path, it survives.
  find "$MOUNT_ROOT" -mindepth 1 -depth -type d -exec rmdir {} + 2>/dev/null || true
  rmdir "$MOUNT_ROOT" 2>/dev/null || warn "$MOUNT_ROOT is not empty — left in place"
  rmdir /srv/litelayer 2>/dev/null || true
  info "Mountpoints cleared"
else
  info "No mount root to clean up"
fi

# ── Files ────────────────────────────────────────────────────────────────────
header "Files"
step "Removing $INSTALL_DIR…"
rm -rf "$INSTALL_DIR"
info "Code removed"

if [[ "$KEEP_CONFIG" -eq 1 ]]; then
  info "Kept $CONFIG_DIR (--keep-config)"
else
  step "Removing $CONFIG_DIR…"
  rm -rf "$CONFIG_DIR"
  info "Configuration and credentials removed"
fi

rm -rf "$LOG_DIR"
info "Logs removed"

# ── Caddy ────────────────────────────────────────────────────────────────────
# The installer overwrote /etc/caddy/Caddyfile. Caddy itself is left alone
# unless asked: it is a general-purpose web server and may be serving something
# that has nothing to do with LiteLayer.
header "Caddy"
if [[ "$PURGE_CADDY" -eq 1 ]]; then
  systemctl disable --now caddy >/dev/null 2>&1 || true
  rm -f /etc/caddy/Caddyfile
  info "Caddy stopped and its config removed"
else
  if [[ -f /etc/caddy/Caddyfile ]] && grep -qi "litelayer" /etc/caddy/Caddyfile 2>/dev/null; then
    warn "/etc/caddy/Caddyfile still contains LiteLayer's config."
    warn "Caddy was left running. Remove it with: sudo bash $0 --purge-caddy"
  else
    info "Nothing to do"
  fi
fi

header "Done"
echo "LiteLayer has been removed from this machine."
echo
echo "Left alone on purpose:"
echo "  • Everything on your drives. Only the mountpoints were removed."
echo "  • System packages: caddy, python3, avahi, and any VPN you installed."
[[ "$KEEP_CONFIG" -eq 1 ]] && echo "  • $CONFIG_DIR, including your credentials."
echo
echo "To reinstall:"
echo "  bash <(curl -fsSL https://raw.githubusercontent.com/MeridianAlgo/LiteLayer/main/installer/install.sh)"
