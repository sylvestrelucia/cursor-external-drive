# Changelog

All notable changes to this project are documented here.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).

## [1.1.0] - 2026-12-16

### Added

- Move `~/.grok` (agent-host sessions) to `CursorCache/dot-grok`
- Move `AgentStores`, `snapshots`, `molten`, and `agent-harness` — directories Cursor added after the original cache list
- Phase 1 now symlinks idle session and AgentStore folders while Cursor stays open, and leaves databases that are still open on the internal disk until finalize

### Changed

- `rsync` treats exit 23/24 as non-fatal (sockets and files that vanish mid-copy)
- Finalize does not use `--delete` for `~/.grok` or `AgentStores`, so already-moved children are not wiped

## [1.0.0] - 2026-06-11

### Added

- Initial release: symlink-based Cursor cache and user data migration for macOS
- Scripts: `setup-cursor-cache`, `sync-cursor-data`, `finalize-cursor-data`, `verify`, `mount-external-volume`, `watch-and-finalize`
- `install.sh` / `uninstall.sh` with LaunchAgent for hourly symlink maintenance
- Auto-detection of Cursor app cache folder via `CFBundleIdentifier`
- Documentation: architecture, troubleshooting, contributing guides
- Config via `~/.config/cursor-external-drive/config.env`

[1.1.0]: https://github.com/sylvestrelucia/cursor-external-drive/compare/v1.0.0...HEAD
[1.0.0]: https://github.com/sylvestrelucia/cursor-external-drive/releases/tag/v1.0.0
