# MaxsunLight core: device discovery, TCP protocol client, settings and boot task.

$script:ProductName   = 'MaxsunLight'
$script:DataDir       = Join-Path $env:ProgramData 'MaxsunLight'
$script:LegacyDir     = Join-Path $env:ProgramData 'MaxsunSync2Helper'
$script:MaxsunDataDir = Join-Path $env:ProgramData 'Maxsun\MaxsunSync2'
$script:SettingsPath  = Join-Path $script:DataDir 'settings.json'
$script:DevicesPath   = Join-Path $script:DataDir 'devices.json'
$script:LogPath       = Join-Path $script:DataDir 'log.txt'
$script:ServiceName   = 'MaxsunSyncService'
$script:ServicePort   = 5150
$script:TaskName      = 'MaxsunLight (Boot)'
$script:DefaultColor  = '164, 57, 245'
$script:DefaultBrightness = 100

function Write-MaxsunLog {
    param([string]$Message, [string]$Level = 'INFO')
    try {
        if (-not (Test-Path -LiteralPath $script:DataDir)) {
            New-Item -ItemType Directory -Path $script:DataDir -Force | Out-Null
        }
        $line = '[{0}] [{1}] {2}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $Level, $Message
        Add-Content -LiteralPath $script:LogPath -Value $line -Encoding UTF8
    }
    catch { }
}

function Test-IsAdmin {
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal($identity)
    return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Initialize-DataDir {
    if (-not (Test-Path -LiteralPath $script:DataDir)) {
        New-Item -ItemType Directory -Path $script:DataDir -Force | Out-Null
    }
    # One-time migration from the earlier PowerShell toolkit, if present.
    if (-not (Test-Path -LiteralPath $script:SettingsPath) -and (Test-Path -LiteralPath (Join-Path $script:LegacyDir 'settings.json'))) {
        Copy-Item -LiteralPath (Join-Path $script:LegacyDir 'settings.json') -Destination $script:SettingsPath -Force
    }
    if (-not (Test-Path -LiteralPath $script:DevicesPath) -and (Test-Path -LiteralPath (Join-Path $script:LegacyDir 'devices.json'))) {
        Copy-Item -LiteralPath (Join-Path $script:LegacyDir 'devices.json') -Destination $script:DevicesPath -Force
    }
}

function Read-JsonFile {
    param([string]$Path)
    if (-not (Test-Path -LiteralPath $Path)) { return $null }
    try {
        $raw = Get-Content -LiteralPath $Path -Raw -Encoding UTF8
        if ([string]::IsNullOrWhiteSpace($raw)) { return $null }
        return ($raw | ConvertFrom-Json)
    }
    catch { return $null }
}

function Write-JsonFile {
    param([string]$Path, $Object)
    $dir = Split-Path -Parent $Path
    if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    ($Object | ConvertTo-Json -Depth 8) | Set-Content -LiteralPath $Path -Encoding UTF8
}

# ------------------------------------------------------------------ config

function Read-MaxsunConfig {
    $cfg = Read-JsonFile -Path (Join-Path $script:MaxsunDataDir 'config.json')
    $effect = 'Static'
    $color = $script:DefaultColor
    $brightness = $script:DefaultBrightness
    if ($cfg -and $cfg.global) {
        if ($cfg.global.effect) { $effect = [string]$cfg.global.effect }
        if ($null -ne $cfg.global.brightness) { $brightness = [int]$cfg.global.brightness }
    }
    if ($cfg -and $cfg.effects -and $cfg.effects.Static) {
        if ($cfg.effects.Static.Foreground) { $color = [string]$cfg.effects.Static.Foreground }
        if ($null -ne $cfg.effects.Static.Brightness) { $brightness = [int]$cfg.effects.Static.Brightness }
    }
    return [pscustomobject]@{
        Effect     = $effect
        Color      = $color
        Brightness = $brightness
        IsStatic   = ($effect -eq 'Static')
    }
}

function Convert-RgbToToken {
    param([string]$Rgb)
    $parts = @($Rgb -split ',' | ForEach-Object { [int]$_.Trim() })
    if ($parts.Count -lt 3) { return 'FFFFFFFF' }
    $r = [Math]::Min(255, [Math]::Max(0, $parts[0]))
    $g = [Math]::Min(255, [Math]::Max(0, $parts[1]))
    $b = [Math]::Min(255, [Math]::Max(0, $parts[2]))
    return ('FF{0:X2}{1:X2}{2:X2}' -f $b, $g, $r)
}

function Test-RgbString {
    param([string]$Rgb)
    $parts = @($Rgb -split ',')
    if ($parts.Count -lt 3) { return $false }
    foreach ($part in $parts[0..2]) {
        $value = 0
        if (-not [int]::TryParse($part.Trim(), [ref]$value)) { return $false }
        if ($value -lt 0 -or $value -gt 255) { return $false }
    }
    return $true
}

function Normalize-RgbString {
    param([string]$Rgb)
    $parts = @($Rgb -split ',' | ForEach-Object { [int]$_.Trim() })
    return ('{0}, {1}, {2}' -f $parts[0], $parts[1], $parts[2])
}

# ------------------------------------------------------------------ service

function Get-ServiceState {
    $service = Get-Service -Name $script:ServiceName -ErrorAction SilentlyContinue
    $status = if ($service) { [string]$service.Status } else { 'NotFound' }
    $startType = if ($service) { [string]$service.StartType } else { '' }
    return [pscustomobject]@{
        Name      = $script:ServiceName
        Status    = $status
        StartType = $startType
        PortOpen  = (Test-MaxsunPort)
    }
}

function Test-MaxsunPort {
    param([int]$TimeoutMs = 500)
    $client = New-Object System.Net.Sockets.TcpClient
    try {
        $iar = $client.BeginConnect('127.0.0.1', $script:ServicePort, $null, $null)
        if (-not $iar.AsyncWaitHandle.WaitOne($TimeoutMs)) { return $false }
        $client.EndConnect($iar)
        return $true
    }
    catch { return $false }
    finally { $client.Close() }
}

function Send-ServiceCommand {
    param([string]$Command, [int]$TimeoutMs = 3000)
    $client = New-Object System.Net.Sockets.TcpClient
    try {
        $iar = $client.BeginConnect('127.0.0.1', $script:ServicePort, $null, $null)
        if (-not $iar.AsyncWaitHandle.WaitOne(2000)) { throw 'connect timeout' }
        $client.EndConnect($iar)
        $stream = $client.GetStream()
        $stream.ReadTimeout = $TimeoutMs
        $stream.WriteTimeout = $TimeoutMs
        $payload = [Text.Encoding]::UTF8.GetBytes($Command + "`n")
        $stream.Write($payload, 0, $payload.Length)
        $stream.Flush()

        $buffer = New-Object byte[] 8192
        $builder = New-Object Text.StringBuilder
        while ($true) {
            try { $read = $stream.Read($buffer, 0, $buffer.Length) }
            catch { break }
            if ($read -le 0) { break }
            [void]$builder.Append([Text.Encoding]::UTF8.GetString($buffer, 0, $read))
            if ($read -lt $buffer.Length) { break }
        }
        return $builder.ToString().Trim()
    }
    finally { $client.Close() }
}

function Wait-ServicePort {
    param([int]$WaitSeconds = 30)
    $deadline = (Get-Date).AddSeconds([Math]::Max(1, $WaitSeconds))
    while ((Get-Date) -lt $deadline) {
        if (Test-MaxsunPort -TimeoutMs 500) { return $true }
        Start-Sleep -Milliseconds 500
    }
    return $false
}

function Start-ServiceIfNeeded {
    param([int]$WaitSeconds = 30)
    $state = Get-ServiceState
    if ($state.Status -eq 'Running' -and $state.PortOpen) {
        return [pscustomobject]@{ Started = $false; Ok = $true; Message = '' }
    }
    if ($state.Status -eq 'Running') {
        if (Wait-ServicePort -WaitSeconds $WaitSeconds) {
            return [pscustomobject]@{ Started = $false; Ok = $true; Message = '' }
        }
        return [pscustomobject]@{ Started = $false; Ok = $false; Message = 'service is running but the control port did not open' }
    }
    try {
        Start-Service -Name $script:ServiceName -ErrorAction Stop
    }
    catch {
        return [pscustomobject]@{ Started = $false; Ok = $false; Message = ('cannot start service: ' + $_.Exception.Message) }
    }
    if (Wait-ServicePort -WaitSeconds $WaitSeconds) {
        return [pscustomobject]@{ Started = $true; Ok = $true; Message = '' }
    }
    return [pscustomobject]@{ Started = $true; Ok = $false; Message = 'service started but the control port did not open' }
}

function Stop-ServiceIfRunning {
    try {
        $service = Get-Service -Name $script:ServiceName -ErrorAction Stop
        if ($service.Status -ne 'Stopped') {
            Stop-Service -Name $script:ServiceName -Force -ErrorAction Stop
        }
        return [pscustomobject]@{ Ok = $true; Message = '' }
    }
    catch {
        return [pscustomobject]@{ Ok = $false; Message = $_.Exception.Message }
    }
}

# ------------------------------------------------------------------ devices

function Read-DevicesCache {
    $cache = Read-JsonFile -Path $script:DevicesPath
    if (-not $cache -or -not $cache.devices) { return @() }
    $items = @()
    foreach ($d in @($cache.devices)) {
        $items += [pscustomobject]@{
            Guid       = [string]$d.Guid
            Index      = [int]$d.Index
            Name       = [string]$d.Name
            LedCount   = [int]$d.LedCount
            DeviceType = [int]$d.DeviceType
        }
    }
    return $items
}

function Save-DevicesCache {
    param($Devices)
    $payload = [pscustomobject]@{
        saved   = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
        devices = @($Devices)
    }
    Write-JsonFile -Path $script:DevicesPath -Object $payload
}

function Get-HalInstancePaths {
    $base = 'CLSID\{E9BBD754-6CF4-492E-BA89-782177A2771B}\Instance'
    return @(
        ('CLSID\{109DC3E4-B9FF-4AF3-9008-AB13705D4E5F}\Instance\{E9BBD754-6CF4-492E-BA89-782177A2771B}\Instance'),
        ('CLSID\{9C9E903E-BBC7-4A0E-8326-ED6AC85B9FCC}\Instance\{E9BBD754-6CF4-492E-BA89-782177A2771B}\Instance'),
        ('WOW6432Node\CLSID\{109DC3E4-B9FF-4AF3-9008-AB13705D4E5F}\Instance\{E9BBD754-6CF4-492E-BA89-782177A2771B}\Instance'),
        ('WOW6432Node\CLSID\{9C9E903E-BBC7-4A0E-8326-ED6AC85B9FCC}\Instance\{E9BBD754-6CF4-492E-BA89-782177A2771B}\Instance')
    )
}

function Find-LedDevices {
    $guids = New-Object System.Collections.Generic.List[string]
    $seen = @{}
    foreach ($path in (Get-HalInstancePaths)) {
        $key = $null
        try { $key = [Microsoft.Win32.Registry]::ClassesRoot.OpenSubKey($path) } catch { $key = $null }
        if ($null -eq $key) { continue }
        try {
            foreach ($name in $key.GetSubKeyNames()) {
                $guid = $name.Trim('{', '}').ToUpperInvariant()
                if (-not $seen.ContainsKey($guid)) {
                    $seen[$guid] = $true
                    $guids.Add($guid)
                }
            }
        }
        finally { $key.Close() }
    }

    $devices = New-Object System.Collections.Generic.List[object]
    foreach ($guid in $guids) {
        for ($index = 0; $index -lt 16; $index++) {
            $response = ''
            try { $response = Send-ServiceCommand -Command ("capab /guids {0} /d {1}" -f $guid, $index) }
            catch { break }
            if ([string]::IsNullOrWhiteSpace($response)) { break }
            if ($response -match '^(?i)error') { break }
            try {
                $xml = [xml]$response
                $node = $xml.SelectSingleNode('//device')
                if ($null -eq $node) { break }
                $ledCount = 0
                $nameText = ''
                $typeText = ''
                $ledNode = $node.SelectSingleNode('layout/led_count')
                if ($ledNode) { $ledCount = [int]$ledNode.InnerText }
                $nameNode = $node.SelectSingleNode('name')
                if ($nameNode) { $nameText = [string]$nameNode.InnerText }
                $typeNode = $node.SelectSingleNode('type')
                if ($typeNode) { $typeText = $typeNode.InnerText }
                $devices.Add([pscustomobject]@{
                    Guid       = $guid
                    Index      = $index
                    Name       = $nameText
                    LedCount   = $ledCount
                    DeviceType = [int]$typeText
                })
            }
            catch { break }
        }
    }
    return @($devices)
}

function Invoke-ScanDevices {
    param([int]$WaitSeconds = 30, [switch]$StopAfter)
    $start = Start-ServiceIfNeeded -WaitSeconds $WaitSeconds
    if (-not $start.Ok) { throw $start.Message }
    try {
        $devices = Find-LedDevices
        if ($devices.Count -eq 0) { throw 'no compatible LED devices were found' }
        Save-DevicesCache -Devices $devices
        Write-MaxsunLog ("scan found {0} device(s)" -f $devices.Count) 'OK'
        return [pscustomobject]@{ Devices = $devices; StartedService = $start.Started }
    }
    finally {
        if ($StopAfter -and $start.Started) { [void](Stop-ServiceIfRunning) }
    }
}

function Read-Settings {
    $settings = Read-JsonFile -Path $script:SettingsPath
    if (-not $settings) {
        return [pscustomobject]@{
            version                = 1
            language               = 'auto'
            stopServiceAfterApply  = $true
            devices                = @()
        }
    }
    if (-not ($settings.PSObject.Properties.Name -contains 'version')) { $settings | Add-Member -NotePropertyName version -NotePropertyValue 1 }
    if (-not ($settings.PSObject.Properties.Name -contains 'stopServiceAfterApply')) { $settings | Add-Member -NotePropertyName stopServiceAfterApply -NotePropertyValue $true }
    if (-not ($settings.PSObject.Properties.Name -contains 'devices')) { $settings | Add-Member -NotePropertyName devices -NotePropertyValue @() }
    return $settings
}

function Save-Settings {
    param($Settings)
    $payload = [pscustomobject]@{
        version               = 1
        language              = [string]$Settings.language
        stopServiceAfterApply = [bool]$Settings.stopServiceAfterApply
        saved                 = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
        devices               = @($Settings.devices)
    }
    Write-JsonFile -Path $script:SettingsPath -Object $payload
    Write-MaxsunLog 'settings saved'
}

function Get-SettingsMap {
    param($Settings)
    $map = @{}
    foreach ($entry in @($Settings.devices)) {
        if ($null -eq $entry) { continue }
        $key = ('{0}/{1}' -f ([string]$entry.guid).ToUpperInvariant(), [int]$entry.index)
        $map[$key] = $entry
    }
    return $map
}

function Get-EffectiveDevices {
    param([switch]$AllowScan, [int]$WaitSeconds = 30)
    $cached = Read-DevicesCache
    if (($cached.Count -eq 0) -and $AllowScan) {
        $scan = Invoke-ScanDevices -WaitSeconds $WaitSeconds -StopAfter
        $cached = @($scan.Devices)
    }
    $settings = Read-Settings
    $map = Get-SettingsMap -Settings $settings
    $config = Read-MaxsunConfig
    $result = @()
    foreach ($d in $cached) {
        $key = ('{0}/{1}' -f ([string]$d.Guid).ToUpperInvariant(), [int]$d.Index)
        $entry = $map[$key]
        $enabled = $true
        $rgb = $config.Color
        $brightness = $config.Brightness
        if ($entry) {
            if ($null -ne $entry.enabled) { $enabled = [bool]$entry.enabled }
            if ($entry.rgb -and (Test-RgbString -Rgb ([string]$entry.rgb))) { $rgb = [string]$entry.rgb }
            if ($null -ne $entry.brightness) { $brightness = [int]$entry.brightness }
        }
        $result += [pscustomobject]@{
            Guid       = $d.Guid
            Index      = $d.Index
            Name       = $d.Name
            LedCount   = $d.LedCount
            DeviceType = $d.DeviceType
            Enabled    = $enabled
            Rgb        = (Normalize-RgbString -Rgb $rgb)
            Brightness = [Math]::Min(100, [Math]::Max(0, $brightness))
        }
    }
    return $result
}

# ------------------------------------------------------------------ apply

function New-LightCommand {
    param($Device)
    if (-not $Device.Enabled) {
        return ('light /guids {0} /d {1} /m LightOff' -f $Device.Guid, $Device.Index)
    }
    $token = Convert-RgbToToken -Rgb $Device.Rgb
    $count = [Math]::Max(1, [int]$Device.LedCount)
    $colors = (@($token) * $count) -join ','
    return ('light /guids {0} /d {1} /m Static /colors {2} /brightness {3}' -f $Device.Guid, $Device.Index, $colors, $Device.Brightness)
}

function Invoke-ApplyLighting {
    param([switch]$KeepService, [int]$WaitSeconds = 30)

    $devices = Get-EffectiveDevices -AllowScan -WaitSeconds $WaitSeconds
    if ($devices.Count -eq 0) { throw 'no devices available; run a scan first' }

    $start = Start-ServiceIfNeeded -WaitSeconds $WaitSeconds
    if (-not $start.Ok) {
        Write-MaxsunLog $start.Message 'ERROR'
        throw $start.Message
    }
    $config = Read-MaxsunConfig
    if (-not $config.IsStatic) {
        Write-MaxsunLog ("effect '{0}' is dynamic; applying a static approximation" -f $config.Effect) 'WARN'
    }

    $applied = 0
    $errors = @()
    foreach ($device in $devices) {
        $command = New-LightCommand -Device $device
        try {
            $response = Send-ServiceCommand -Command $command
            if ($response -match '^(?i)error') {
                $errors += ('{0}: {1}' -f $device.Name, $response)
                Write-MaxsunLog ("{0}: {1}" -f $device.Name, $response) 'WARN'
            }
            else {
                $applied++
                Write-MaxsunLog ("{0} ({1} LEDs): {2}" -f $device.Name, $device.LedCount, $response) 'OK'
            }
        }
        catch {
            $errors += ('{0}: {1}' -f $device.Name, $_.Exception.Message)
            Write-MaxsunLog ("{0}: {1}" -f $device.Name, $_.Exception.Message) 'ERROR'
        }
    }

    try {
        $resync = Send-ServiceCommand -Command 'resync'
        Write-MaxsunLog ('resync: ' + $resync) 'OK'
    }
    catch {
        Write-MaxsunLog ('resync failed: ' + $_.Exception.Message) 'WARN'
    }

    $stopped = $false
    if (-not $KeepService) {
        $stopResult = Stop-ServiceIfRunning
        if ($stopResult.Ok) { $stopped = $true; Write-MaxsunLog 'service stopped after apply' 'OK' }
        else { Write-MaxsunLog ('could not stop service: ' + $stopResult.Message) 'WARN' }
    }

    return [pscustomobject]@{
        Applied = $applied
        Errors  = $errors
        Stopped = $stopped
        Service = (Get-ServiceState)
    }
}

# ------------------------------------------------------------------ boot task

function New-BootTaskXml {
    param([string]$ScriptPath)
    $esc = [Security.SecurityElement]
    $user = 'S-1-5-18'
    $action = '<Command>{0}</Command><Arguments>{1}</Arguments>' -f `
        $esc::Escape((Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe')),
        $esc::Escape(('-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "{0}" -Mode Apply -Quiet' -f $ScriptPath))
    return @"
<?xml version="1.0" encoding="UTF-16"?>
<Task version="1.2" xmlns="http://schemas.microsoft.com/windows/2004/02/mit/task">
  <RegistrationInfo>
    <Description>MaxsunLight: apply the configured lighting at boot, before sign-in.</Description>
  </RegistrationInfo>
  <Triggers>
    <BootTrigger>
      <Enabled>true</Enabled>
      <Delay>PT10S</Delay>
    </BootTrigger>
  </Triggers>
  <Principals>
    <Principal id="Author">
      <UserId>$user</UserId>
      <RunLevel>HighestAvailable</RunLevel>
    </Principal>
  </Principals>
  <Settings>
    <MultipleInstancesPolicy>IgnoreNew</MultipleInstancesPolicy>
    <DisallowStartIfOnBatteries>false</DisallowStartIfOnBatteries>
    <StopIfGoingOnBatteries>false</StopIfGoingOnBatteries>
    <AllowHardTerminate>true</AllowHardTerminate>
    <StartWhenAvailable>true</StartWhenAvailable>
    <RunOnlyIfNetworkAvailable>false</RunOnlyIfNetworkAvailable>
    <IdleSettings>
      <StopOnIdleEnd>false</StopOnIdleEnd>
      <RestartOnIdle>false</RestartOnIdle>
    </IdleSettings>
    <AllowStartOnDemand>true</AllowStartOnDemand>
    <Enabled>true</Enabled>
    <Hidden>false</Hidden>
    <RunOnlyIfIdle>false</RunOnlyIfIdle>
    <WakeToRun>false</WakeToRun>
    <ExecutionTimeLimit>PT10M</ExecutionTimeLimit>
    <Priority>7</Priority>
  </Settings>
  <Actions Context="Author">
    <Exec>
      $action
    </Exec>
  </Actions>
</Task>
"@
}

function Invoke-Schtasks {
    param([string[]]$Arguments)
    $previous = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        $output = (& schtasks.exe @Arguments 2>&1 | Out-String)
        return [pscustomobject]@{ ExitCode = $LASTEXITCODE; Text = $output.Trim() }
    }
    finally { $ErrorActionPreference = $previous }
}

function Get-BootTaskState {
    $result = Invoke-Schtasks -Arguments @('/Query', '/TN', $script:TaskName)
    return [pscustomobject]@{
        Name       = $script:TaskName
        Registered = ($result.ExitCode -eq 0)
    }
}

function Register-BootTask {
    param([string]$ScriptPath)
    if (-not (Test-IsAdmin)) { throw 'administrator rights are required to register the boot task' }
    $xml = New-BootTaskXml -ScriptPath $ScriptPath
    $temp = Join-Path $env:TEMP ('MaxsunLight-Boot-{0}.xml' -f ([guid]::NewGuid().ToString('N')))
    $encoding = New-Object System.Text.UnicodeEncoding($false, $true)
    [IO.File]::WriteAllText($temp, $xml, $encoding)
    try {
        $result = Invoke-Schtasks -Arguments @('/Create', '/TN', $script:TaskName, '/XML', $temp, '/F')
        if ($result.ExitCode -ne 0) {
            throw ('could not register the boot task: ' + $result.Text)
        }
        Write-MaxsunLog ('boot task registered: ' + $script:TaskName) 'OK'
    }
    finally {
        Remove-Item -LiteralPath $temp -Force -ErrorAction SilentlyContinue
    }
    return (Get-BootTaskState)
}

function Remove-BootTask {
    $result = Invoke-Schtasks -Arguments @('/Delete', '/TN', $script:TaskName, '/F')
    if ($result.ExitCode -ne 0 -and $result.Text -notmatch 'cannot find|does not exist') {
        throw ('could not remove the boot task: ' + $result.Text)
    }
    Write-MaxsunLog ('boot task removed: ' + $script:TaskName) 'OK'
    return (Get-BootTaskState)
}

# ------------------------------------------------------------------ state

function Get-AppState {
    $settings = Read-Settings
    $devices = Get-EffectiveDevices
    $config = Read-MaxsunConfig
    $logLines = @()
    if (Test-Path -LiteralPath $script:LogPath) {
        # Get-Content decorates strings with provider note properties (PSPath, PSDrive...),
        # which turns ConvertTo-Json into a huge recursive dump. Keep plain strings only.
        $logLines = @(Get-Content -LiteralPath $script:LogPath -Tail 200 -Encoding UTF8 -ErrorAction SilentlyContinue |
            ForEach-Object { [string]$_.PSObject.BaseObject })
    }
    return [pscustomobject]@{
        version   = $script:Version
        elevated  = (Test-IsAdmin)
        service   = (Get-ServiceState)
        config    = $config
        devices   = $devices
        settings  = [pscustomobject]@{
            stopServiceAfterApply = [bool]$settings.stopServiceAfterApply
            language              = [string]$settings.language
        }
        autoStart = (Get-BootTaskState)
        paths     = [pscustomobject]@{
            settings = $script:SettingsPath
            devices  = $script:DevicesPath
            log      = $script:LogPath
            data     = $script:DataDir
        }
        log       = $logLines
    }
}
