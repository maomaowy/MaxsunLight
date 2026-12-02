# Changelog

All notable changes to this project are documented here.
The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/).

## [1.0.0] - 2026-12-02

### Added

- Local web UI (`http://127.0.0.1:8737`) served by a dependency-free
  PowerShell TCP listener, protected by a per-launch random token.
- Device discovery by enumerating MAXSUN HAL COM instances in the registry
  (`capab` query per device index) with a cached `devices.json`.
- Direct TCP client for the MAXSUN Sync 2 service (`127.0.0.1:5150`):
  `status`, `capab`, `light`, `resync`.
- Per-device on/off, RGB color and brightness settings, persisted to
  `C:\ProgramData\MaxsunLight\settings.json`.
- One-shot apply mode that starts the service if needed, pushes a static
  frame to every device, and optionally stops the service again (~0% CPU).
- Boot task `MaxsunLight (Boot)` (Task Scheduler, SYSTEM, hidden) that
  re-applies lighting at startup before the user logs in.
- CLI modes `Web`, `Apply`, `Scan`, `Status`, plus `MaxsunLight.cmd` launcher
  with UAC self-elevation.
- Bilingual (Simplified Chinese / English) UI.
- MIT license, protocol documentation, build script and CI parse check.

### Notes

- Targets MAXSUN Sync 2 (service `MaxsunSyncService`, tested with 2.0.13.17).
  The older 1.x line (`CppWindowsService`, named pipes) is not supported.
- Dynamic effects are approximated with a static frame built from the
  configured color; sleep/wake does not restore lighting while the service
  is stopped.
