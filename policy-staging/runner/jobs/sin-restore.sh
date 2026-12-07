#!/usr/bin/env bash
# sin-restore (Eddie's go, Dec 6): restore SIN + the Shuffleboard Ratings API on Eddie's Oracle Always Free VM.
# One step per run, from Skadoodle/.runner/sin-request.txt (consumed):
#   line 1: step        importkey | check | setup | upload | deploy | test
#   line 2: VM IPv4     (not needed for importkey)
#   line 3: NEW_DOMAIN  (optional, deploy only; defaults to the IP)
# Paths it touches (nothing else):
#   moves   newest ~/Downloads/ssh-key-*.key -> ~/.ssh/sin_oracle (importkey only, chmod 600)
#   uses    ~/.ssh/sin_oracle and ~/.ssh/known_hosts
#   reads   ~/Development/Archive/SIN-restore/{server-setup.sh,deploy.sh,domain.sh,api/*}
#   reads   ~/Development/Archive/SIN-code-and-db/shuffleboard-information-network/{SIN/,sin.sql}
#   reads   ~/Development/Archive/WebHostingHub BACKUP/SIN Folders/sin_data.zip
#   writes  ~/Development/Archive/SIN-restore/build/ and logs/
#   remote  ubuntu@IP:~/sin-restore/ (scripts run there with sudo)
# Prints no secrets: importkey shows only the key's fingerprint. Script text by archive-0f, reviewed by the Manager.
set -euo pipefail

ROOT="$HOME/Development/Archive/SIN-restore"
SRC_DIR="$HOME/Development/Archive/SIN-code-and-db/shuffleboard-information-network"
SRC_ZIP="$HOME/Development/Archive/WebHostingHub BACKUP/SIN Folders/sin_data.zip"
BUILD="$ROOT/build"
KEY="$HOME/.ssh/sin_oracle"
RDIR="sin-restore"
REQ="$HOME/Development/Active/Skadoodle/.runner/sin-request.txt"

[ -f "$REQ" ] || { echo "no $REQ"; exit 1; }
STEP="$(sed -n '1p' "$REQ" | tr -d '[:space:]')"
IP="$(sed -n '2p' "$REQ" | tr -d '[:space:]')"
DOMAIN="$(sed -n '3p' "$REQ" | tr -d '[:space:]')"
mv "$REQ" "$REQ.done-$(date +%Y%m%d-%H%M%S)"

mkdir -p "$ROOT/logs"
exec > >(tee "$ROOT/logs/$(date +%Y%m%d-%H%M%S)-${STEP:-none}.log") 2>&1
echo "== sin-restore: step=$STEP ip=${IP:-none} $(date)"

SSH_OPTS=(-i "$KEY" -o IdentitiesOnly=yes -o BatchMode=yes -o ConnectTimeout=20
          -o StrictHostKeyChecking=accept-new -o ServerAliveInterval=30)
rssh() { ssh "${SSH_OPTS[@]}" "ubuntu@$IP" "$@"; }
need_ip() {
  [[ "$IP" =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}$ ]] || { echo "line 2 must be the VM's IPv4 address"; exit 1; }
  [[ -f "$KEY" ]] || { echo "No $KEY: run importkey first"; exit 1; }
}

case "$STEP" in
  importkey)
    if [[ -f "$KEY" ]]; then
      echo "$KEY already exists; not touching ~/Downloads"
    else
      NEWEST="$(ls -t "$HOME"/Downloads/ssh-key-*.key 2>/dev/null | head -1 || true)"
      [[ -n "$NEWEST" ]] || { echo "No ~/Downloads/ssh-key-*.key found"; exit 1; }
      grep -q "PRIVATE KEY" "$NEWEST" || { echo "$(basename "$NEWEST") is not a private key"; exit 1; }
      mkdir -p "$HOME/.ssh"; chmod 700 "$HOME/.ssh"
      mv "$NEWEST" "$KEY"
      chmod 600 "$KEY"
      echo "moved $(basename "$NEWEST") to $KEY"
    fi
    ssh-keygen -l -f "$KEY"
    ;;
  check)
    need_ip
    rssh 'echo "connected as $(whoami) to $(hostname)"; . /etc/os-release; echo "os: $PRETTY_NAME $(uname -m)";
          df -h / | tail -1; free -m | grep Mem:; sudo -n true && echo "sudo: ok"'
    ;;
  setup)
    need_ip
    rssh "mkdir -p $RDIR"
    scp -q "${SSH_OPTS[@]}" "$ROOT/server-setup.sh" "ubuntu@$IP:$RDIR/"
    rssh "sudo bash $RDIR/server-setup.sh"
    ;;
  upload)
    need_ip
    mkdir -p "$BUILD"
    echo "== packing site code and database"
    COPYFILE_DISABLE=1 tar -czf "$BUILD/SIN.tar.gz" --exclude .DS_Store --exclude .git -C "$SRC_DIR" SIN
    [[ "$BUILD/sin.sql.gz" -nt "$SRC_DIR/sin.sql" ]] || gzip -c "$SRC_DIR/sin.sql" > "$BUILD/sin.sql.gz"
    echo "== checksums"
    ( cd "$BUILD" && shasum -a 256 SIN.tar.gz sin.sql.gz ) > "$BUILD/SHA256SUMS"
    ( cd "$(dirname "$SRC_ZIP")" && shasum -a 256 sin_data.zip ) >> "$BUILD/SHA256SUMS"
    rssh "mkdir -p $RDIR/api"
    RS=(rsync -t -e "ssh ${SSH_OPTS[*]}")
    "${RS[@]}" "$ROOT/server-setup.sh" "$ROOT/deploy.sh" "$ROOT/domain.sh" \
      "$BUILD/SIN.tar.gz" "$BUILD/sin.sql.gz" "$BUILD/SHA256SUMS" "ubuntu@$IP:$RDIR/"
    "${RS[@]}" "$ROOT/api/players.php" "$ROOT/api/.htaccess" "$ROOT/api/test_api.sh" \
      "$ROOT/api/test_shapes.php" "ubuntu@$IP:$RDIR/api/"
    echo "== sending photos (4.3 GB; if cut off, run upload again)"
    "${RS[@]}" "$SRC_ZIP" "ubuntu@$IP:$RDIR/"
    rssh "cd $RDIR && sha256sum --quiet -c SHA256SUMS && echo 'checksums OK on the VM'"
    ;;
  deploy)
    need_ip
    [[ -z "$DOMAIN" || "$DOMAIN" =~ ^[A-Za-z0-9]([A-Za-z0-9.-]*[A-Za-z0-9])?(:[0-9]{1,5})?$ ]] \
      || { echo "line 3 is not a valid domain"; exit 1; }
    rssh "sudo bash $RDIR/deploy.sh ${DOMAIN:-$IP}"
    ;;
  test)
    need_ip
    echo "== on the VM"
    rssh "bash $RDIR/api/test_api.sh http://localhost" || true
    echo "== from this Mac"
    code="$(curl -s -o /dev/null -w '%{http_code}' --max-time 20 "http://$IP/sin/api/players" || true)"
    if [[ "$code" == "200" ]]; then echo "OK external: HTTP 200"; else echo "FAIL external: HTTP ${code:-none}"; fi
    ;;
  *) echo "Unknown step '$STEP'. Use: importkey | check | setup | upload | deploy | test"; exit 1 ;;
esac
echo "== sin-restore: $STEP finished"
