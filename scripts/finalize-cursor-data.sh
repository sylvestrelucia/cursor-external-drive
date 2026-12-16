#!/usr/bin/env bash
# Phase 2: final sync + symlink swap (Cursor and the agent host must be quit).
# User and ~/.cursor still use rsync --delete so the external copy matches.
# ~/.grok and AgentStores must not use --delete: idle children may already
# live only on the external drive, referenced by symlinks.

set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib.sh
source "${SCRIPT_DIR}/lib.sh"

require_volume

if cursor_or_agent_running; then
  die "Quit Cursor completely and wait for the agent host to exit, then run this script again."
fi

mkdir -p "${CURSOR_EXTERNAL_BASE}/User" "${CURSOR_HOME_EXTERNAL}" "${CURSOR_GROK_EXTERNAL}"

if [[ -d "${CURSOR_SUPPORT}/User" && ! -L "${CURSOR_SUPPORT}/User" ]]; then
  log "Final sync User -> external..."
  rsync_copy -a --delete "${CURSOR_SUPPORT}/User/" "${CURSOR_EXTERNAL_BASE}/User/"
fi

if [[ -d "${CURSOR_HOME}" && ! -L "${CURSOR_HOME}" ]]; then
  log "Final sync ~/.cursor -> external..."
  rsync_copy -a --delete "${CURSOR_HOME}/" "${CURSOR_HOME_EXTERNAL}/"
fi

finalize() {
  local src="$1"
  local dest="$2"

  if [[ -L "${src}" ]] && [[ "$(readlink "${src}")" == "${dest}" ]]; then
    log "OK  ${src} already linked"
    return 0
  fi

  if [[ -e "${src}" && ! -L "${src}" ]]; then
    log "REMOVE ${src}"
    rm -rf "${src}"
  elif [[ -L "${src}" ]]; then
    rm "${src}"
  fi

  ln -s "${dest}" "${src}"
  log "LINK ${src} -> ${dest}"
}

finalize "${CURSOR_SUPPORT}/User" "${CURSOR_EXTERNAL_BASE}/User"
finalize "${CURSOR_HOME}" "${CURSOR_HOME_EXTERNAL}"

absorb_and_link "${CURSOR_GROK_HOME}" "${CURSOR_GROK_EXTERNAL}"
absorb_and_link "${CURSOR_SUPPORT}/AgentStores" "${CURSOR_EXTERNAL_BASE}/AgentStores"

for name in "${SUPPORT_BULK_DIRS[@]}"; do
  absorb_and_link "${CURSOR_SUPPORT}/${name}" "${CURSOR_EXTERNAL_BASE}/${name}"
done

log "Done."
du -sh \
  "${CURSOR_EXTERNAL_BASE}/User" \
  "${CURSOR_HOME_EXTERNAL}" \
  "${CURSOR_GROK_EXTERNAL}" \
  "${CURSOR_EXTERNAL_BASE}/AgentStores" \
  2>/dev/null || true
ls -ld \
  "${CURSOR_SUPPORT}/User" \
  "${CURSOR_HOME}" \
  "${CURSOR_GROK_HOME}" \
  "${CURSOR_SUPPORT}/AgentStores"
