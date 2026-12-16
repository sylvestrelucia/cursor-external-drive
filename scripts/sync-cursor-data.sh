#!/usr/bin/env bash
# Phase 1: copy data that is still a real directory (safe while Cursor is running).
# Does not delete local files and does not follow symlinks that point at the
# external copy.

set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib.sh
source "${SCRIPT_DIR}/lib.sh"

require_volume

sync_to() {
  local src="$1"
  local dest="$2"
  if [[ ! -d "${src}" || -L "${src}" ]]; then
    log "SKIP ${src}"
    return 0
  fi
  log "SYNC ${src} -> ${dest}"
  mkdir -p "${dest}"
  rsync_copy -a --safe-links --progress "${src}/" "${dest}/"
  log "DONE ${dest}"
}

sync_to "${CURSOR_SUPPORT}/User" "${CURSOR_EXTERNAL_BASE}/User"
sync_to "${CURSOR_HOME}" "${CURSOR_HOME_EXTERNAL}"
sync_to "${CURSOR_GROK_HOME}" "${CURSOR_GROK_EXTERNAL}"
sync_to "${CURSOR_SUPPORT}/AgentStores" "${CURSOR_EXTERNAL_BASE}/AgentStores"

for name in "${SUPPORT_BULK_DIRS[@]}"; do
  sync_to "${CURSOR_SUPPORT}/${name}" "${CURSOR_EXTERNAL_BASE}/${name}"
done

log "Sync complete. Quit Cursor, then run finalize-cursor-data.sh"
