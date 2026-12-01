#!/bin/sh
# Backup, restore and reset for the local Forgejo forge.
#
#   scripts/forge.sh backup             take a backup, then keep only the newest $KEEP
#   scripts/forge.sh restore <backup>   replace ALL forge data with <backup> (name or path)
#   scripts/forge.sh reset              back up, then delete ALL forge data
#
# Environment:
#   BACKUP_DIR  where backups live (default: ./backups). Point it at an external
#               drive or a synced folder for an off-machine copy.
#   KEEP        backups kept after `backup` prunes (default: 3). Safety backups
#               taken by restore/reset never prune.
#   CONFIRM     set to the action name (restore|reset) to skip the typed prompt.
#
# A backup is a directory forge-<UTC timestamp>/ holding:
#   db.dump              pg_dump custom format (restores into newer Postgres too)
#   forgejo-data.tar.gz  the whole Forgejo data volume: repos, app.ini (holds
#                        the secrets that decrypt parts of the DB), SSH host keys
#   dotenv               copy of .env (the admin password in the DB is the one
#                        that was set when the user was created)
#   MANIFEST             date, images, sha256 of each file
# Forgejo and the runner are stopped while the backup is taken, so the database
# and the repositories are from the same moment.

set -eu

ROOT=$(cd "$(dirname "$0")/.." && pwd)
cd "$ROOT"
C="docker compose"
BACKUP_DIR=${BACKUP_DIR:-backups}
KEEP=${KEEP:-3}

log() { printf '==> %s\n' "$*" >&2; }
die() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }

[ -f .env ] || die ".env not found (run: make .env)"
case $KEEP in '' | *[!0-9]* | 0) die "KEEP must be a whole number >= 1 (got '$KEEP')" ;; esac

project() { $C config 2>/dev/null | sed -n 's/^name: //p'; }
has_volumes() { [ -n "$(docker volume ls -q --filter "label=com.docker.compose.project=$(project)")" ]; }
forge_running() { [ -n "$($C ps -q --status running forgejo)" ]; }

confirm() { # $1 = word to type, $2 = warning
  [ "${CONFIRM:-}" = "$1" ] && return 0
  [ -t 0 ] || die "refusing to $1 without a prompt; re-run with CONFIRM=$1"
  printf '%s\nType "%s" to continue: ' "$2" "$1" >&2
  read -r answer
  [ "$answer" = "$1" ] || die "aborted"
}

# Archive or extract the Forgejo data volume, as root (SSH host keys are root-only),
# using the setup service's image and its /data mount.
volume_tar() { $C run --rm --no-deps -T --user 0 --entrypoint tar setup "$@"; }

backup() { # $1 = 1 to prune afterwards, 0 not to
  prune=$1
  umask 077
  mkdir -p "$BACKUP_DIR"
  name="forge-$(date -u +%Y%m%dT%H%M%SZ)"
  tmp="$BACKUP_DIR/.$name.partial"
  dest="$BACKUP_DIR/$name"
  [ -e "$dest" ] && die "$dest already exists"
  mkdir "$tmp"

  if forge_running; then was_up=1; else was_up=0; fi
  # Whatever happens, put the stack back the way it was and drop partial output.
  trap 'rc=$?; rm -rf "$tmp"; if [ $was_up = 1 ]; then $C up -d --wait >/dev/null 2>&1 || log "WARNING: could not restart the forge; run: make up"; else $C stop db >/dev/null 2>&1; fi; exit $rc' EXIT INT TERM

  if [ $was_up = 1 ]; then
    log "stopping forgejo and runner"
    $C stop runner forgejo >/dev/null 2>&1
  fi
  $C up -d --wait db >/dev/null 2>&1

  log "dumping database"
  $C exec -T db pg_dump -U forgejo -d forgejo -Fc >"$tmp/db.dump"
  $C exec -T db pg_restore -l <"$tmp/db.dump" >/dev/null || die "database dump failed verification"

  log "archiving forgejo data volume"
  volume_tar czf - -C /data . >"$tmp/forgejo-data.tar.gz"
  tar tzf "$tmp/forgejo-data.tar.gz" >/dev/null || die "volume archive failed verification"

  cp .env "$tmp/dotenv"
  {
    echo "created: $(date -u +%Y-%m-%dT%H:%M:%SZ)"
    echo "images:"
    $C config --images | sed 's/^/  /'
    echo "sha256:"
    (cd "$tmp" && shasum -a 256 db.dump forgejo-data.tar.gz dotenv | sed 's/^/  /')
  } >"$tmp/MANIFEST"

  mv "$tmp" "$dest"
  if [ $was_up = 1 ]; then
    log "starting forge"
    $C up -d --wait >/dev/null 2>&1
  else
    $C stop db >/dev/null 2>&1
  fi
  trap - EXIT INT TERM
  log "backup written: $dest ($(du -sh "$dest" | cut -f1))"

  if [ "$prune" = 1 ]; then
    ls -1d "$BACKUP_DIR"/forge-*/ 2>/dev/null | sed 's:/$::' | sort -r | tail -n +"$((KEEP + 1))" |
      while IFS= read -r old; do
        log "pruning old backup: $old"
        rm -rf "$old"
      done
  fi
  BACKUP_PATH=$dest
}

restore() { # $1 = backup name or path
  [ -n "${1:-}" ] || die "usage: restore <backup name or path>  (see: ls $BACKUP_DIR)"
  if [ -d "$1" ]; then src=$1; else src="$BACKUP_DIR/$1"; fi
  [ -d "$src" ] || die "backup not found: $1"
  for f in db.dump forgejo-data.tar.gz MANIFEST; do [ -f "$src/$f" ] || die "$src is missing $f"; done
  log "verifying checksums in $src"
  (cd "$src" && sed -n 's/^  \([0-9a-f]\{64\}  \)/\1/p' MANIFEST | shasum -a 256 -c --quiet -) ||
    die "checksum mismatch in $src; not restoring"

  confirm restore "This REPLACES all current forge data with $src."
  if has_volumes; then
    log "taking a safety backup of the current state first"
    backup 0
  fi

  trap 'rc=$?; [ $rc = 0 ] || log "restore FAILED part-way. The forge is in an unknown state. Retry the restore, or restore the safety backup listed above."; exit $rc' EXIT INT TERM
  log "deleting current forge data"
  $C down -v >/dev/null 2>&1
  $C up -d --wait db >/dev/null 2>&1
  log "restoring database"
  $C exec -T db pg_restore -U forgejo -d forgejo --no-owner --exit-on-error <"$src/db.dump"
  log "restoring forgejo data volume"
  volume_tar xzf - -C /data <"$src/forgejo-data.tar.gz"
  log "starting forge"
  $C up -d --wait >/dev/null 2>&1
  trap - EXIT INT TERM
  log "restored from $src"
  if [ -f "$src/dotenv" ] && ! cmp -s "$src/dotenv" .env; then
    log "NOTE: .env differs from the backup's copy. The admin password is the one in $src/dotenv."
  fi
}

reset() {
  confirm reset "This DELETES all forge data: users, repos, keys, issues, CI history."
  if has_volumes; then
    log "taking a backup first"
    backup 0
  fi
  $C down -v
  log "forge reset; a backup of the old state is at ${BACKUP_PATH:-<none: there was no data>}"
}

case ${1:-} in
  backup) backup 1 ;;
  restore) restore "${2:-}" ;;
  reset) reset ;;
  *) die "usage: $0 backup | restore <backup> | reset" ;;
esac
