#!/bin/bash
set -uo pipefail

# ---------- настройки ----------
FILENAMEPART="minecraft_atm10"
DOCKER_PATH="/var/server/games/minecraft/atm10"
BACKUPING_PATH="/var/server/games/minecraft/atm10/data"
BACKUP_PATH="/var/backups/minecraft_atm10"
DAILY_RETENTION_DAYS=7
MONTHLY_RETENTION_DAYS=95

log() { echo "==================================="; echo "$*"; }

# защита от параллельного запуска 
exec 9>/var/lock/${FILENAMEPART}_backup.lock
flock -n 9 || { echo "Backup already running, exiting"; exit 1; }

log "minecraft atm10 backup; user: $(id -un)"

mkdir -p "${BACKUP_PATH}/daily" "${BACKUP_PATH}/monthly"

today=$(date '+%Y_%m_%d-%H-%M-%S')
day=$(date +%d)
filename="4fun4_${FILENAMEPART}_${today}.tar.gz"
tmpfile="${BACKUP_PATH}/daily/${filename}"

# проверка места (нужно хотя бы ~1.5x от размера data)
need=$(( $(du -sb "$BACKUPING_PATH" | cut -f1) * 15 / 10 ))
avail=$(df -B1 --output=avail "$BACKUP_PATH" | tail -1)
if (( avail < need )); then
    log "NOT ENOUGH SPACE: need ${need}B, avail ${avail}B"
    exit 1
fi

# гарантированный запуск сервера в случае ошибки скрипта
restart_needed=0
cleanup() {
    if (( restart_needed )); then
        log "restarting server (trap)..."
        /usr/bin/docker compose -f "${DOCKER_PATH}/compose.yaml" up -d || true
    fi
}
trap cleanup EXIT

log "stopping server..."
cd "$DOCKER_PATH" || { log "cd failed"; exit 1; }
restart_needed=1
/usr/bin/docker compose down || { log "docker down failed"; exit 1; }
sleep 10

log "creating backup -> ${tmpfile}"
if ! tar -zcf "$tmpfile" -C "$(dirname "$BACKUPING_PATH")" "$(basename "$BACKUPING_PATH")"; then
    log "tar FAILED"; exit 1
fi
if ! tar -tzf "$tmpfile" >/dev/null 2>&1; then
    log "archive integrity check FAILED"; rm -f "$tmpfile"; exit 1
fi

log "starting server..."
/usr/bin/docker compose up -d || log "WARNING: docker up failed!"
restart_needed=0
trap - EXIT

log "rotating daily..."
find "${BACKUP_PATH}/daily" -type f -name "*.tar.gz" -mtime +${DAILY_RETENTION_DAYS} -delete

if [ "$day" = "01" ]; then
    log "creating monthly backup..."
    cp -p "$tmpfile" "${BACKUP_PATH}/monthly/${filename}" \
        && find "${BACKUP_PATH}/monthly" -type f -name "*.tar.gz" -mtime +${MONTHLY_RETENTION_DAYS} -delete
fi

log "done: $(du -h "$tmpfile" | cut -f1)"