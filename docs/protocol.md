# Protocol notes

These notes document the local protocol used by **MAXSUN Sync 2** (service
`MaxsunSyncService`, tested with version 2.0.13.17). They were produced by
decompiling the vendor's own `MaxsunSync2.exe` and observing traffic on a live
installation. No vendor binaries or source code are redistributed here.

The protocol is undocumented and may change in any vendor release. Everything
below is what MaxsunLight implements; treat it as best-effort.

## Transport

- TCP, `127.0.0.1:5150` (loopback only).
- One connection per command; the client connects, writes, reads, disconnects.
- Commands are UTF-8 text terminated by a single `\n`.
- Responses are read until a short read or a timeout. The vendor GUI uses a
  1024-byte buffer with a 3 s read timeout; MaxsunLight uses an 8192-byte
  buffer and a 3 s timeout.
- Every response is plain text (some are XML). Errors start with `Error`.

## Commands

| Command | Purpose |
| ------- | ------- |
| `status` | Health check. Returns `ready`. |
| `capab /guids <GUID> /d <index>` | Capability XML for device `index` of an instance GUID. |
| `light /guids <GUID> /d <index> /m <mode> /colors <list> /brightness <0-100>` | Apply an effect to one device. |
| `light /guids <GUID> /d <index> /m LightOff` | Turn one device off. |
| `update ...` | Change parameters of an effect that is already running. |
| `resync` | Re-synchronize all devices. Returns `Resynced`. |
| `get /monitoring` | Sensor/monitoring data used by the GUI's dashboard. |
| `ResumeDelay <ms>` | Delay applied after resume from sleep (GUI sends 15000). |

### `status`

```text
status
ready
```

### `capab`

```text
capab /guids 9D590787-6015-445D-9076-30B360CDF24B /d 0
```

The reply is XML. The fields MaxsunLight uses:

```xml
<device>
  <name>MAXSUN MOTHERBOARD LED ENE</name>
  <type>65545</type>
  <layout>
    <led_count>264</led_count>
  </layout>
  <supported_effect name="MX MB LED EXTERNAL CONTROL MODE" synchronizable="1" customized_color="1" />
</device>
```

Real replies contain more fields and may nest `supported_effect` entries; the
tool only reads `//device/name`, `//device/layout/led_count` and `//device/type`.

### `light`

```text
light /guids 9D590787-6015-445D-9076-30B360CDF24B /d 0 /m Static /colors FFF539A4,FFF539A4,... /brightness 100
Set effect to device[0] with GUID: {9D590787-6015-445D-9076-30B360CDF24B}
```

- `/m` is the effect mode. MaxsunLight only sends `Static` and `LightOff`.
  Other modes seen in the vendor config: `Breath`, `ColorCycle`, `StarrySky`,
  `Wave`, `Rainbow`, `Audio`, `Comet`, `InputReactive`, `Smart`.
- `/colors` is a comma-separated list, **one entry per LED**, in `AABBGGRR`
  order (alpha, blue, green, red). A color of RGB(164, 57, 245) becomes
  `FFF539A4`.
- `/brightness` is 0–100. `LightOff` takes no color or brightness argument.

### `resync`

```text
resync
Resynced
```

Used after pushing frames to all devices so the service re-aligns its workers.

## Device discovery

The vendor HAL registers COM instances under the registry:

```text
HKCR\CLSID\{109DC3E4-B9FF-4AF3-9008-AB13705D4E5F}\Instance\{E9BBD754-6CF4-492E-BA89-782177A2771B}\Instance
HKCR\CLSID\{9C9E903E-BBC7-4A0E-8326-ED6AC85B9FCC}\Instance\{E9BBD754-6CF4-492E-BA89-782177A2771B}\Instance
HKLM\SOFTWARE\WOW6432Node\CLSID\{109DC3E4-...}\Instance\{E9BBD754-...}\Instance
HKLM\SOFTWARE\WOW6432Node\CLSID\{9C9E903E-...}\Instance\{E9BBD754-...}\Instance
```

Each subkey name is an instance/device-group GUID. For every GUID the vendor
loops `capab /guids <GUID> /d 0`, `/d 1`, … until the reply is empty or starts
with `Error`; each successful reply becomes one device.

Notes:

- The `HKCR:` PowerShell drive is not always available in constrained sessions.
  MaxsunLight uses `[Microsoft.Win32.Registry]::ClassesRoot` directly.
- On one test machine the `{109DC3E4-...}` key exposed 15 HAL GUIDs and the
  `{9C9E903E-...}` key 5 more (ASUS Aura compatibility HALs). Only four of them
  answered `capab`: the motherboard strip and three 8-LED DRAM entries.
- The same GUID may expose multiple devices (`/d 0`, `/d 1`), which is why the
  cache key is `guid/index`.

## Boot task

MaxsunLight registers a Task Scheduler task named `MaxsunLight (Boot)`:

- Trigger: `BootTrigger`, delay `PT10S`, so the HAL instances are ready.
- Principal: `S-1-5-18` (SYSTEM). **Do not** emit
  `<LogonType>ServiceAccount</LogonType>` — the Task Scheduler XML parser
  rejects it for this principal (`LogonType:ServiceAccount`); omitting it makes
  the scheduler infer a service account (`LogonType=5`).
- Settings: `MultipleInstancesPolicy=IgnoreNew`,
  `ExecutionTimeLimit=PT10M`, `StartWhenAvailable=true`.
- Action: `powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File <path>\MaxsunLight.ps1 -Mode Apply -Quiet`.

The action runs synchronously and the service is stopped again at the end, so
the task finishes in a few seconds.

## Version compatibility

- **2.x** (`MaxsunSyncService`, TCP 5150): supported by this project.
- **1.x** (`CppWindowsService`, named pipes `ScanDevice` / `ApplyEffect` /
  `SyncStatus`): a different generation. Projects such as
  `LeSnow-Ye/MaxsunSyncApi` wrap that interface; MaxsunLight does not.

## Legal / ethical note

This is interoperability information gathered for personal use on hardware the
author owns. It is not affiliated with or endorsed by MAXSUN. Reverse
engineering may be restricted by local law or the vendor's EULA; evaluate that
before using or redistributing these notes.
