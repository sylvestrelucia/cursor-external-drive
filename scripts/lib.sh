#!/usr/bin/env bash
# Shared config and helpers for cursor-external-drive scripts.

set -euo pipefail

CONFIG_FILE="${CURSOR_EXTERNAL_CONFIG:-${HOME}/.config/cursor-external-drive/config.env}"

if [[ -f "${CONFIG_FILE}" ]]; then
  # shellcheck source=/dev/null
  source "${CONFIG_FILE}"
fi

: "${CURSOR_EXTERNAL_VOLUME:?Set CURSOR_EXTERNAL_VOLUME in ${CONFIG_FILE} or the environment}"
: "${CURSOR_EXTERNAL_BASE:=${CURSOR_EXTERNAL_VOLUME}/CursorCache}"
: "${CURSOR_DOT_CURSOR_DIR:=dot-cursor}"

CURSOR_SUPPORT="${HOME}/Library/Application Support/Cursor"
CURSOR_HOME="${HOME}/.cursor"
CURSOR_HOME_EXTERNAL="${CURSOR_EXTERNAL_BASE}/${CURSOR_DOT_CURSOR_DIR}"

# ~/.grok holds agent-host session databases. Idle sessions can move while
# Cursor is open; the directory itself is swapped only after quit.
: "${CURSOR_GROK_DIR:=dot-grok}"
CURSOR_GROK_HOME="${HOME}/.grok"
CURSOR_GROK_EXTERNAL="${CURSOR_EXTERNAL_BASE}/${CURSOR_GROK_DIR}"

log() { printf '[cursor-external-drive] %s\n' "$*"; }
die() { printf '[cursor-external-drive] ERROR: %s\n' "$*" >&2; exit 1; }

resolve_cursor_app_cache_name() {
  if [[ -n "${CURSOR_APP_CACHE_NAME:-}" ]]; then
    printf '%s' "${CURSOR_APP_CACHE_NAME}"
    return 0
  fi

  local cursor_info="/Applications/Cursor.app/Contents/Info"
  if [[ -f "${cursor_info}" ]]; then
    local bundle_id
    bundle_id="$(defaults read "${cursor_info}" CFBundleIdentifier 2>/dev/null || true)"
    if [[ -n "${bundle_id}" ]]; then
      printf '%s' "${bundle_id}"
      return 0
    fi
  fi

  local dir name
  for dir in "${HOME}/Library/Caches"/com.todesktop.*; do
    [[ -d "${dir}" ]] || continue
    name="$(basename "${dir}")"
    [[ "${name}" == *.ShipIt ]] && continue
    printf '%s' "${name}"
    return 0
  done

  return 1
}

if ! CURSOR_APP_CACHE_NAME="$(resolve_cursor_app_cache_name)"; then
  die "Could not detect Cursor app cache folder. Install Cursor or set CURSOR_APP_CACHE_NAME in ${CONFIG_FILE}"
fi

CURSOR_APP_CACHE="${HOME}/Library/Caches/${CURSOR_APP_CACHE_NAME}"
CURSOR_APP_CACHE_EXTERNAL="${CURSOR_EXTERNAL_BASE}/${CURSOR_APP_CACHE_NAME}"

require_volume() {
  if [[ ! -d "${CURSOR_EXTERNAL_VOLUME}" ]]; then
    die "External volume not mounted: ${CURSOR_EXTERNAL_VOLUME}"
  fi
  mkdir -p "${CURSOR_EXTERNAL_BASE}"
}

cursor_running() {
  pgrep -f "Cursor.app" >/dev/null 2>&1
}

link_path() {
  local src="$1"
  local dest="$2"

  if [[ -L "${src}" ]]; then
    local target
    target="$(readlink "${src}")"
    if [[ "${target}" == "${dest}" ]]; then
      log "OK  ${src} -> ${dest}"
      return 0
    fi
    log "FIX ${src} (was -> ${target})"
    rm "${src}"
  elif [[ -d "${src}" ]]; then
    log "MOVE ${src} -> ${dest}"
    mkdir -p "${dest}"
    if command -v rsync >/dev/null 2>&1; then
      rsync_copy -a "${src}/" "${dest}/"
    else
      ditto "${src}" "${dest}"
    fi
    rm -rf "${src}"
  elif [[ -e "${src}" ]]; then
    die "Unexpected file at ${src}; remove manually and re-run."
  else
    log "NEW ${dest}"
    mkdir -p "${dest}"
  fi

  ln -s "${dest}" "${src}"
  log "LINK ${src} -> ${dest}"
}

link_dir() {
  local parent="$1"
  local name="$2"
  link_path "${parent}/${name}" "${CURSOR_EXTERNAL_BASE}/${name}"
}

needs_user_data_migration() {
  [[ -d "${CURSOR_SUPPORT}/User" && ! -L "${CURSOR_SUPPORT}/User" ]] \
    || [[ -d "${CURSOR_HOME}" && ! -L "${CURSOR_HOME}" ]]
}

# rsync exits 23 when it skips sockets and 24 when a file vanishes mid-copy.
# Both are normal for a live Cursor data directory.
rsync_copy() {
  local rsync_status=0
  rsync "$@" || rsync_status=$?
  if [[ "${rsync_status}" -eq 0 ]]; then
    return 0
  fi
  if [[ "${rsync_status}" -eq 23 || "${rsync_status}" -eq 24 ]]; then
    log "rsync status ${rsync_status} (skipped sockets or files that disappeared)"
    return 0
  fi
  die "rsync failed with status ${rsync_status}"
}

# True when a process has a file open under root. lsof on macOS exits 1
# even when it prints matches, so this checks the output, not the status.
# A single process snapshot — it does not walk symlink targets.
tree_in_use() {
  local root="$1"
  local hits=""
  [[ -d "${root}" && ! -L "${root}" ]] || return 1
  root="$(physical_dir "${root}")"
  hits="$(lsof -n -F n 2>/dev/null | sed -n 's/^n//p' | grep -F -- "${root}/" || true)"
  [[ -n "${hits}" ]]
}

agent_host_running() {
  # Brackets keep pgrep from matching its own command line.
  pgrep -f "[a]gent-host-daemon" >/dev/null 2>&1
}

cursor_or_agent_running() {
  cursor_running || agent_host_running
}

# Copy a directory, then replace children nobody has open with symlinks.
# Live databases stay on the internal disk until finalize. Re-runs skip
# children that already point at dest. --safe-links avoids replacing the
# external copy with a symlink to itself.
# lsof prints physical paths. /var is a symlink to /private/var on macOS,
# so the prefix has to be pwd -P or open files are missed.
physical_dir() {
  (cd "$1" && pwd -P)
}

# Names of the top-level children under root that a process currently has open.
snapshot_busy_children() {
  local root="$1"
  local out="$2"
  root="$(physical_dir "${root}")"
  : >"${out}"
  lsof -n -F n 2>/dev/null | sed -n 's/^n//p' | awk -v p="${root}/" 'index($0, p)==1 { rest=substr($0, length(p)+1); split(rest, a, "/"); print a[1] }' | sort -u >"${out}" || true
}

relocate_unlocked_children() {
  local src_parent="$1"
  local dest_parent="$2"
  local busy_file rollback_file list_file child name dest base moved busy real_left rsync_args

  [[ -d "${src_parent}" && ! -L "${src_parent}" ]] || return 0
  src_parent="$(physical_dir "${src_parent}")"

  real_left="$(find "${src_parent}" -mindepth 1 -maxdepth 1 ! -type l ! -name '*.migrating' 2>/dev/null | wc -l | tr -d ' ')"
  if [[ "${real_left}" -eq 0 ]]; then
    log "OK  ${src_parent} (idle children already linked)"
    return 0
  fi

  mkdir -p "${dest_parent}"
  log "COPY ${src_parent} -> ${dest_parent}"
  rsync_args=(-a --safe-links --exclude '*.migrating')
  if [[ -t 1 ]]; then
    rsync_args+=(--progress)
  fi
  rsync_copy "${rsync_args[@]}" "${src_parent}/" "${dest_parent}/"

  busy_file="$(mktemp)"
  rollback_file="$(mktemp)"
  list_file="$(mktemp)"
  snapshot_busy_children "${src_parent}" "${busy_file}"

  # Finish a previous run that died between rename and delete.
  find "${src_parent}" -mindepth 1 -maxdepth 1 -name '*.migrating' -print0 >"${list_file}"
  while IFS= read -r -d '' child; do
    name="$(basename "${child}")"
    base="${name%.migrating}"
    if [[ -L "${src_parent}/${base}" ]]; then
      rm -rf "${child}"
    elif [[ ! -e "${src_parent}/${base}" ]]; then
      mv "${child}" "${src_parent}/${base}"
    fi
  done <"${list_file}"

  # Rename first and delete later. A session opened during the copy stays
  # local; if one is opened during the rename, the rollback below restores it
  # before the internal copy is removed.
  moved=0
  busy=0
  find "${src_parent}" -mindepth 1 -maxdepth 1 -print0 >"${list_file}"
  while IFS= read -r -d '' child; do
    name="$(basename "${child}")"
    [[ "${name}" == *.migrating ]] && continue
    dest="${dest_parent}/${name}"
    if [[ -L "${child}" && "$(readlink "${child}")" == "${dest}" ]]; then
      continue
    fi
    if [[ -L "${child}" ]]; then
      log "SKIP unexpected symlink ${child}"
      continue
    fi
    if grep -F -x -q -- "${name}" "${busy_file}"; then
      busy=$((busy + 1))
      continue
    fi
    if [[ ! -e "${dest}" && ! -L "${dest}" ]]; then
      log "SKIP ${child} (missing on external volume)"
      continue
    fi
    mv "${child}" "${child}.migrating"
    if ! ln -s "${dest}" "${child}"; then
      mv "${child}.migrating" "${child}"
      log "FAIL could not link ${child}"
      continue
    fi
    moved=$((moved + 1))
  done <"${list_file}"

  snapshot_busy_children "${src_parent}" "${rollback_file}"
  find "${src_parent}" -mindepth 1 -maxdepth 1 -name '*.migrating' -print0 >"${list_file}"
  while IFS= read -r -d '' child; do
    name="$(basename "${child}")"
    base="${name%.migrating}"
    if grep -F -x -q -- "${name}" "${rollback_file}"; then
      rm -f "${src_parent}/${base}"
      mv "${child}" "${src_parent}/${base}"
      moved=$((moved - 1))
      busy=$((busy + 1))
      log "BUSY restored ${base}"
    else
      rm -rf "${child}"
    fi
  done <"${list_file}"

  rm -f "${busy_file}" "${rollback_file}" "${list_file}"
  log "LINKED ${moved} from ${src_parent} (${busy} left local, in use)"
}

# Swap a whole directory for a symlink. Call only when Cursor and the
# agent host are quit. --safe-links keeps already-moved children intact
# (they are absolute symlinks into dest). Do not pass --delete: those
# children are no longer real directories in src.
absorb_and_link() {
  local src="$1"
  local dest="$2"

  if [[ -L "${src}" && "$(readlink "${src}")" == "${dest}" ]]; then
    log "OK  ${src} -> ${dest}"
    return 0
  fi

  mkdir -p "${dest}"

  if [[ -d "${src}" && ! -L "${src}" ]]; then
    log "FINAL ${src} -> ${dest}"
    rsync_copy -a --safe-links --exclude '*.migrating' "${src}/" "${dest}/"
    rm -rf "${src}"
  elif [[ -L "${src}" ]]; then
    rm "${src}"
  elif [[ -e "${src}" ]]; then
    die "Unexpected file at ${src}; remove manually and re-run."
  else
    log "NEW ${dest}"
  fi

  ln -s "${dest}" "${src}"
  log "LINK ${src} -> ${dest}"
}

migrate_bulk_dir() {
  local name="$1"
  local src="${CURSOR_SUPPORT}/${name}"
  local dest="${CURSOR_EXTERNAL_BASE}/${name}"

  if tree_in_use "${src}"; then
    log "BUSY ${src} — copied; symlink waits until Cursor quits"
    mkdir -p "${dest}"
    rsync_copy -a --safe-links "${src}/" "${dest}/"
    return 0
  fi
  link_path "${src}" "${dest}"
}

SUPPORT_CACHE_DIRS=(
  "Cache"
  "CachedData"
  "GPUCache"
  "Code Cache"
  "CachedExtensionVSIXs"
  "CachedProfilesData"
  "CachedConfigurations"
  "DawnGraphiteCache"
  "DawnWebGPUCache"
  "logs"
  "Partitions"
  "WebStorage"
  "VideoDecodeStats"
)

# Large directories Cursor added after the original cache list.
# Linked immediately when nothing has them open.
SUPPORT_BULK_DIRS=(
  "snapshots"
  "molten"
  "agent-harness"
)
