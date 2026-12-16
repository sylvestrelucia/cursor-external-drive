#!/usr/bin/env bash
# Move Cursor cache and user data to an external drive via symlinks.
# Safe to re-run: skips paths already linked correctly.
#
# Cache and bulk dirs are symlinked immediately when nothing has them open.
# Idle ~/.grok sessions and AgentStores are symlinked even while Cursor is
# open. Live SQLite roots are swapped by finalize-cursor-data.sh after quit.

set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib.sh
source "${SCRIPT_DIR}/lib.sh"

require_volume

for name in "${SUPPORT_CACHE_DIRS[@]}"; do
  link_dir "${CURSOR_SUPPORT}" "${name}" || log "SKIP ${CURSOR_SUPPORT}/${name}"
done

for name in "${SUPPORT_BULK_DIRS[@]}"; do
  migrate_bulk_dir "${name}" || log "SKIP ${CURSOR_SUPPORT}/${name}"
done

sync_if_real() {
  local src="$1"
  local dest="$2"
  if [[ -d "${src}" && ! -L "${src}" ]]; then
    log "SYNC ${src} -> ${dest}"
    mkdir -p "${dest}"
    rsync_copy -a --safe-links "${src}/" "${dest}/"
  fi
}

if cursor_or_agent_running; then
  log "Cursor or the agent host is running. Moving idle data; live databases stay put."
  relocate_unlocked_children \
    "${CURSOR_GROK_HOME}/agent-host-daemon/sessions" \
    "${CURSOR_GROK_EXTERNAL}/agent-host-daemon/sessions"
  relocate_unlocked_children \
    "${CURSOR_SUPPORT}/AgentStores/cursor_agent_stores" \
    "${CURSOR_EXTERNAL_BASE}/AgentStores/cursor_agent_stores"
  sync_if_real "${CURSOR_SUPPORT}/User" "${CURSOR_EXTERNAL_BASE}/User"
  sync_if_real "${CURSOR_HOME}" "${CURSOR_HOME_EXTERNAL}"
  sync_if_real "${CURSOR_GROK_HOME}" "${CURSOR_GROK_EXTERNAL}"
  sync_if_real "${CURSOR_SUPPORT}/AgentStores" "${CURSOR_EXTERNAL_BASE}/AgentStores"
  log "Quit Cursor, then run finalize-cursor-data.sh to swap the remaining roots."
else
  log "Cursor is quit. Swapping data directories for symlinks."
  absorb_and_link "${CURSOR_SUPPORT}/User" "${CURSOR_EXTERNAL_BASE}/User"
  absorb_and_link "${CURSOR_HOME}" "${CURSOR_HOME_EXTERNAL}"
  absorb_and_link "${CURSOR_GROK_HOME}" "${CURSOR_GROK_EXTERNAL}"
  absorb_and_link "${CURSOR_SUPPORT}/AgentStores" "${CURSOR_EXTERNAL_BASE}/AgentStores"
  for name in "${SUPPORT_BULK_DIRS[@]}"; do
    absorb_and_link "${CURSOR_SUPPORT}/${name}" "${CURSOR_EXTERNAL_BASE}/${name}"
  done
fi

if [[ -d "${CURSOR_APP_CACHE}" || -L "${CURSOR_APP_CACHE}" ]]; then
  link_path "${CURSOR_APP_CACHE}" "${CURSOR_APP_CACHE_EXTERNAL}" || true
else
  mkdir -p "${CURSOR_APP_CACHE_EXTERNAL}"
  ln -s "${CURSOR_APP_CACHE_EXTERNAL}" "${CURSOR_APP_CACHE}"
  log "LINK ${CURSOR_APP_CACHE} -> ${CURSOR_APP_CACHE_EXTERNAL}"
fi

log "Done. External root: ${CURSOR_EXTERNAL_BASE}"
du -sh "${CURSOR_EXTERNAL_BASE}"/* 2>/dev/null | sort -hr || true
