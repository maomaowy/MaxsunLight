# MaxsunLight

![CI](https://github.com/maomaowy/MaxsunLight/actions/workflows/ci.yml/badge.svg)

[English](README.md) · [简体中文](README.zh-CN.md)

**A local web UI for MAXSUN motherboard and RAM lighting — without the vendor app's CPU overhead.**

MaxsunLight talks directly to the local MAXSUN Sync 2 service, pushes a static
frame to every LED device, and then stops the service. The lights come up at
boot (before sign-in), no window ever appears, and the service drops to **0% CPU**
instead of the usual 2–4%.

![MaxsunLight web UI](docs/screenshot.png)

> Unofficial community project. Not affiliated with MAXSUN. Use at your own risk.

## 中文简介

MaxsunLight 用浏览器界面取代铭瑄官方灯控 `MaxsunSync2`：直接向本机的
`MaxsunSyncService`（TCP 5150）下发一帧静态灯效，然后停掉服务。

- **开机自启**：注册 `MaxsunLight (Boot)` 计划任务，以 SYSTEM 身份在登录前运行，
  不再受主程序 `requireAdministrator` 清单和 UAC 限制。
- **0% CPU**：灯效下发后服务停止（官方 GUI 常驻时约占 2–4% CPU）。
- **逐设备控制**：主板灯带和每条内存都可以单独开关、改颜色、调亮度。
- **零依赖**：只用 Windows 自带的 PowerShell 5.1，不需要 Node.js 或编译。

快速开始：双击 `MaxsunLight.cmd` → 扫描设备 → 选颜色 → 应用并保存。
完整中文说明见 [README.zh-CN.md](README.zh-CN.md)。

## Why this exists

MAXSUN Sync 2 (`C:\Program Files (x86)\Maxsun\MaxsunSync2`) has two annoyances:

1. **It does not auto-start.** The executable requires administrator rights
   (`requestedExecutionLevel level="requireAdministrator"`), and the vendor's
   Task Scheduler definition (`MaxsunSyncTask.xml`) is shipped but never
   registered. A Run key or Startup shortcut would fail silently because UAC
   cannot be answered at logon.
2. **It costs 2–4% CPU while idle.** After the GUI closes, `MaxsunSyncService`
   keeps worker threads streaming frames to every device in lockstep — even for
   a static color.

MaxsunLight replaces the GUI with a small loopback web server. The heavy part
is done by the vendor service, which is only asked to display one static frame
and is then shut down.

## Features

- **Browser UI** at `http://127.0.0.1:8737` — served only on loopback, protected
  by a random per-launch token.
- **Per-device control**: on/off, color picker + RGB text, brightness.
  Unchecking a device sends `LightOff`.
- **One-click scan** that enumerates the MAXSUN HAL devices and caches their
  GUIDs, LED counts and names.
- **Apply & save**: writes `settings.json`, pushes the frame, optionally stops
  the service (0% CPU).
- **Boot task** `MaxsunLight (Boot)`: runs as `SYSTEM` at startup, hidden, and
  applies the lighting before the user signs in.
- **No dependencies**: Windows PowerShell 5.1, no modules, no Node, no .NET
  build step.
- **Bilingual UI** (简体中文 / English), MIT licensed.

## Requirements

- Windows 10 or 11 (x64).
- MAXSUN Sync 2 installed, with the `MaxsunSyncService` service present.
  Tested with **2.0.13.17**. The older 1.x line uses `CppWindowsService` and
  named pipes — a different protocol, **not supported**.
- A MAXSUN motherboard whose LEDs enumerate through the ENE HAL (most boards
  supported by MaxsunSync). Tested on one board with a 264-LED motherboard
  device plus two 8-LED DRAM devices.
- Administrator rights for service control and the boot task. Browsing and
  applying light while the service is already running works without elevation.

## Quick start

1. Download or clone this repository to a permanent folder (the boot task keeps
   the absolute path, so do not run it from a temp directory).
2. Double-click **`MaxsunLight.cmd`**. It self-elevates with UAC and starts the
   web server, then opens your default browser at a URL like
   `http://127.0.0.1:8737/?t=<token>`.
3. Click **Scan devices** once. Four devices usually show up: the motherboard
   strip and each DRAM module.
4. Toggle devices, pick colors and brightness. Keep
   **“Stop service after apply (CPU 0%)”** checked.
5. Click **Apply & save** — the lights change immediately and the service stops.
6. Optional: flip **Start at boot** in the status bar. This registers the
   `MaxsunLight (Boot)` task so lighting is applied during the next boot,
   before the desktop appears.

To stop the server, click **Quit** in the UI or close the console window.

## Command line

```text
MaxsunLight.ps1 [-Mode Web|Apply|Scan|Status] [-Port 8737] [-Token <token>]
                [-IdleMinutes 0] [-KeepService] [-NoBrowser] [-Quiet]
```

| Mode     | What it does                                                        |
| -------- | ------------------------------------------------------------------- |
| `Web`    | Start the local web UI (default).                                   |
| `Apply`  | Apply the configured lighting once, then exit (used by the boot task). |
| `Scan`   | Probe devices and refresh `devices.json`.                           |
| `Status` | Print the full state as JSON.                                       |

| Flag           | Meaning                                                        |
| -------------- | -------------------------------------------------------------- |
| `-Port`        | First port to try; the next free port is used automatically.   |
| `-Token`       | Fixed token (default: random per launch).                      |
| `-IdleMinutes` | Shut the server down after N idle minutes (0 = disabled).      |
| `-KeepService` | Do not stop `MaxsunSyncService` after applying.                |
| `-NoBrowser`   | Do not open a browser window.                                  |
| `-Quiet`       | Suppress console output (used by the boot task).               |

Examples:

```powershell
# normal use
.\MaxsunLight.cmd

# re-apply lighting from a script, keep the service running
powershell -NoProfile -ExecutionPolicy Bypass -File .\MaxsunLight.ps1 -Mode Apply -KeepService

# inspect without changing anything
powershell -NoProfile -ExecutionPolicy Bypass -File .\MaxsunLight.ps1 -Mode Status
```

## How it works

1. **Discovery.** MAXSUN's HAL registers COM instances under
   `HKCR\CLSID\{109DC3E4-B9FF-4AF3-9008-AB13705D4E5F}\Instance\{E9BBD754-...}\Instance`
   (and the `{9C9E903E-...}` / `WOW6432Node` variants). MaxsunLight enumerates
   each instance GUID and asks the service `capab /guids <guid> /d <n>` for
   device 0, 1, 2… until the reply is empty or an error. The reply XML provides
   the device name, `led_count` and type.
2. **Protocol.** The service listens on `127.0.0.1:5150`. Commands are UTF-8,
   newline-terminated, and answers are read until a short read:
   `status`, `capab`, `light`, `resync`. Colors are `AABBGGRR` and repeated once
   per LED. See [docs/protocol.md](docs/protocol.md).
3. **Apply.** If needed the service is started and the port is awaited; a
   `light` command is sent for every cached device, then `resync`, then the
   service is stopped (unless `-KeepService`).
4. **Boot.** The `MaxsunLight (Boot)` task runs
   `powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File <path>\MaxsunLight.ps1 -Mode Apply -Quiet`
   as `SYSTEM` at startup, with a short delay so the HAL instances are ready.

## Configuration and data

Everything lives in `C:\ProgramData\MaxsunLight`:

| File            | Purpose                                                        |
| --------------- | -------------------------------------------------------------- |
| `settings.json` | Per-device `enabled`, `rgb`, `brightness`, plus UI preferences. |
| `devices.json`  | Cached device list (`guid`, `index`, `name`, `ledCount`).      |
| `log.txt`       | Human-readable log, also shown under “运行日志” in the UI.     |

`settings.json` example:

```json
{
  "version": 1,
  "stopServiceAfterApply": true,
  "devices": [
    { "guid": "9D590787-6015-445D-9076-30B360CDF24B", "index": 0,
      "name": "MAXSUN MOTHERBOARD LED ENE", "ledCount": 264,
      "enabled": true, "rgb": "164, 57, 245", "brightness": 100 }
  ]
}
```

If no setting exists for a device, the color and brightness are taken from
MAXSUN's own `config.json` (`Static` foreground), falling back to purple.

## HTTP API

The UI uses the same API, so it can be scripted. Every request needs the token
either as `?t=<token>` or in the `X-Maxsun-Token` header.

| Method | Path             | Body / query                                  |
| ------ | ---------------- | --------------------------------------------- |
| GET    | `/api/state`     | —                                             |
| GET    | `/api/log`       | `?tail=200`                                   |
| POST   | `/api/settings`  | `{ "devices": [...], "stopServiceAfterApply": true }` |
| POST   | `/api/apply`     | `{ "devices": [...], "keepService": false }`  |
| POST   | `/api/scan`      | —                                             |
| POST   | `/api/service`   | `{ "action": "start" \| "stop" }`             |
| POST   | `/api/autostart` | `{ "enabled": true \| false }`                |
| POST   | `/api/quit`      | —                                             |

## Security

- The server binds **127.0.0.1 only** and never makes outbound connections.
- A 128-bit random token is generated per launch and required for every API
  call; the token is only printed locally and embedded in the opened URL.
- Static files are served from a whitelist (`index.html`, `app.css`, `app.js`,
  `favicon.svg`); there is no path traversal.
- UAC elevation is requested only because Windows requires it to start/stop
  services and register a SYSTEM task.

## Limitations

- Static lighting only. Dynamic effects are approximated with a static frame
  built from their base color (a warning is logged).
- When the service is stopped, sleep/wake does not restore lighting. Re-apply
  from the UI (or keep the service running with `-KeepService`).
- If you later launch MAXSUN Sync 2 itself, it may take over the lighting; the
  next boot task run will apply MaxsunLight's settings again.
- Device enumeration depends on the vendor HAL registry layout and was only
  tested with Sync 2.0.13.17.
- The boot task stores the absolute path of `MaxsunLight.ps1`; moving the folder
  requires re-registering the task (toggle “Start at boot” off/on).

## Uninstall

1. Turn off **Start at boot** in the UI (removes `MaxsunLight (Boot)`).
2. Delete `C:\ProgramData\MaxsunLight`.
3. Delete the MaxsunLight folder.
4. Optional: set `MaxsunSyncService` back to Automatic in `services.msc` if you
   want the vendor app to behave as before.

## Repository layout

```text
MaxsunLight.cmd        UAC launcher
MaxsunLight.ps1        entry point (Web / Apply / Scan / Status)
src/Core.ps1           discovery, TCP client, settings, boot task
src/Server.ps1         loopback HTTP server and JSON API
web/                   static UI (HTML/CSS/JS, bilingual)
docs/protocol.md       reverse-engineered protocol notes
docs/screenshot.png    UI screenshot used by this README
tools/Test-Parse.ps1   syntax check used by CI
build.ps1              builds dist/MaxsunLight-<version>.zip
.github/workflows/     CI (parse check on windows-latest)
```

## Build

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\build.ps1 -Version 1.0.0
```

The zip is written to `dist\MaxsunLight-1.0.0.zip` and contains everything
needed to run on a clean machine.

## Contributing

Issues and pull requests are welcome. Please keep the project dependency-free
(PowerShell 5.1 + static files) and run `tools\Test-Parse.ps1` before opening a
PR. If your board enumerates differently, attach the output of
`MaxsunLight.ps1 -Mode Scan` and the relevant `capab` XML.

## Mirrors

- GitHub (primary): <https://github.com/maomaowy/MaxsunLight>
- Gitee (mirror for mainland China): <https://gitee.com/banjiu-wuyi/MaxsunLight>

## License

[MIT](LICENSE)
