# MaxsunLight entry point.
#   -Mode Web     start the local web UI (default)
#   -Mode Apply   apply the configured lighting once (used by the boot task)
#   -Mode Scan    probe the HAL devices and refresh devices.json
#   -Mode Status  print the current state as JSON

[CmdletBinding()]
param(
    [ValidateSet('Web', 'Apply', 'Scan', 'Status')]
    [string]$Mode = 'Web',
    [int]$Port = 8737,
    [string]$Token = '',
    [int]$IdleMinutes = 0,
    [switch]$KeepService,
    [switch]$NoBrowser,
    [switch]$Quiet
)

$ErrorActionPreference = 'Stop'
$script:Version = '1.0.0'
$script:AppRoot = $PSScriptRoot
$script:ProductName = 'MaxsunLight'

. (Join-Path $PSScriptRoot 'src\Core.ps1')

function Write-Banner {
    if ($Quiet) { return }
    Write-Host ''
    Write-Host ('  {0} v{1}' -f $script:ProductName, $script:Version) -ForegroundColor Cyan
    Write-Host ('  data: {0}' -f $script:DataDir) -ForegroundColor DarkGray
    Write-Host ''
}

try {
    Initialize-DataDir

    switch ($Mode) {
        'Web' {
            if (-not (Test-IsAdmin) -and -not $Quiet) {
                Write-Host '  Note: not elevated. Browsing and lighting work while MaxsunSyncService' -ForegroundColor Yellow
                Write-Host '  is running; starting the service, the boot task and stopping the' -ForegroundColor Yellow
                Write-Host '  service need administrator rights. Use MaxsunLight.cmd to elevate.' -ForegroundColor Yellow
                Write-Host ''
            }
            . (Join-Path $PSScriptRoot 'src\Server.ps1')
            Write-Banner
            Start-WebUi -Port $Port -Token $Token -NoBrowser:$NoBrowser -IdleMinutes $IdleMinutes
        }
        'Apply' {
            Write-Banner
            $result = Invoke-ApplyLighting -KeepService:$KeepService
            if (-not $Quiet) {
                Write-Host ('  applied {0} device(s); stopped service: {1}' -f $result.Applied, $result.Stopped) -ForegroundColor Green
                foreach ($line in @($result.Errors)) { Write-Host ('  ! ' + $line) -ForegroundColor Yellow }
            }
            if ($result.Errors.Count -gt 0) { exit 1 }
            exit 0
        }
        'Scan' {
            Write-Banner
            $scan = Invoke-ScanDevices -StopAfter
            if (-not $Quiet) {
                foreach ($device in $scan.Devices) {
                    Write-Host ('  {0}  index={1}  leds={2}' -f $device.Name, $device.Index, $device.LedCount) -ForegroundColor Green
                }
                Write-Host ('  {0} device(s) saved to {1}' -f $scan.Devices.Count, $script:DevicesPath) -ForegroundColor DarkGray
            }
            exit 0
        }
        'Status' {
            $state = Get-AppState
            $json = $state | ConvertTo-Json -Depth 8
            if ($Quiet) {
                Write-Output $json
            }
            else {
                Write-Banner
                Write-Host ('  service : {0} ({1}), port {2}' -f $state.service.Status, $state.service.StartType, $(if ($state.service.PortOpen) { 'open' } else { 'closed' })) -ForegroundColor Green
                Write-Host ('  devices : {0}' -f @($state.devices).Count) -ForegroundColor Green
                foreach ($device in @($state.devices)) {
                    Write-Host ('    - {0}  index={1}  leds={2}  enabled={3}  rgb={4}  brightness={5}' -f $device.Name, $device.Index, $device.LedCount, $device.Enabled, $device.Rgb, $device.Brightness)
                }
                Write-Host ('  boot task: {0}' -f $(if ($state.autoStart.Registered) { 'registered' } else { 'not registered' })) -ForegroundColor Green
                Write-Host ('  elevated : {0}' -f $state.elevated) -ForegroundColor Green
            }
            exit 0
        }
    }
}
catch {
    $message = $_.Exception.Message
    try { Write-MaxsunLog ('fatal: ' + $message) 'ERROR' } catch { }
    if (-not $Quiet) {
        Write-Host ('  error: ' + $message) -ForegroundColor Red
    }
    else {
        Write-Error -Message $message -ErrorAction Continue
    }
    exit 1
}
