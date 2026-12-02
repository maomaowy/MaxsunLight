# MaxsunLight web UI server: a tiny loopback HTTP server (no admin URL-ACL needed).

$script:ServerStop = $false
$script:MimeTypes = @{
    '.html' = 'text/html; charset=utf-8'
    '.css'  = 'text/css; charset=utf-8'
    '.js'   = 'application/javascript; charset=utf-8'
    '.svg'  = 'image/svg+xml'
    '.png'  = 'image/png'
    '.ico'  = 'image/x-icon'
}

function New-AccessToken {
    $chars = '0123456789abcdef'
    $builder = New-Object Text.StringBuilder
    $rng = [Security.Cryptography.RandomNumberGenerator]::Create()
    $bytes = New-Object byte[] 24
    $rng.GetBytes($bytes)
    foreach ($b in $bytes) { [void]$builder.Append($chars[$b % 16]) }
    return $builder.ToString()
}

function Read-HttpHead {
    param($Stream)
    $bytes = New-Object System.Collections.Generic.List[byte]
    while ($true) {
        $value = $Stream.ReadByte()
        if ($value -lt 0) { break }
        $bytes.Add([byte]$value)
        $count = $bytes.Count
        if ($count -ge 4 -and
            $bytes[$count - 1] -eq 10 -and $bytes[$count - 2] -eq 13 -and
            $bytes[$count - 3] -eq 10 -and $bytes[$count - 4] -eq 13) { break }
        if ($count -gt 65536) { break }
    }
    return $bytes.ToArray()
}

function Read-ExactBytes {
    param($Stream, [int]$Length)
    $buffer = New-Object byte[] $Length
    $read = 0
    while ($read -lt $Length) {
        $count = $Stream.Read($buffer, $read, $Length - $read)
        if ($count -le 0) { break }
        $read += $count
    }
    if ($read -eq $Length) { return $buffer }
    $partial = New-Object byte[] $read
    [Array]::Copy($buffer, $partial, $read)
    return $partial
}

function Send-HttpResponse {
    param($Stream, [int]$StatusCode, [string]$ContentType, [byte[]]$Body)
    $reasons = @{ 200 = 'OK'; 400 = 'Bad Request'; 403 = 'Forbidden'; 404 = 'Not Found'; 405 = 'Method Not Allowed'; 500 = 'Internal Server Error' }
    $reason = $reasons[$StatusCode]
    if (-not $reason) { $reason = 'OK' }
    if ($null -eq $Body) { $Body = New-Object byte[] 0 }
    $head = "HTTP/1.1 $StatusCode $reason`r`n" +
            "Content-Type: $ContentType`r`n" +
            "Content-Length: $($Body.Length)`r`n" +
            "Cache-Control: no-store`r`n" +
            "X-Content-Type-Options: nosniff`r`n" +
            "Connection: close`r`n`r`n"
    $headBytes = [Text.Encoding]::ASCII.GetBytes($head)
    $Stream.Write($headBytes, 0, $headBytes.Length)
    if ($Body.Length -gt 0) { $Stream.Write($Body, 0, $Body.Length) }
    $Stream.Flush()
}

function Send-Json {
    param($Stream, $Object, [int]$StatusCode = 200)
    $json = $Object | ConvertTo-Json -Depth 12 -Compress
    $bytes = [Text.Encoding]::UTF8.GetBytes($json)
    Send-HttpResponse -Stream $Stream -StatusCode $StatusCode -ContentType 'application/json; charset=utf-8' -Body $bytes
}

function Send-ErrorJson {
    param($Stream, [int]$StatusCode, [string]$Message)
    Send-Json -Stream $Stream -Object ([pscustomobject]@{ ok = $false; error = $Message }) -StatusCode $StatusCode
}

function Send-StaticFile {
    param($Stream, [string]$Path, [string]$WebRoot)
    if (-not (Test-Path -LiteralPath $Path)) {
        Send-HttpResponse -Stream $Stream -StatusCode 404 -ContentType 'text/plain; charset=utf-8' -Body ([Text.Encoding]::UTF8.GetBytes('Not found'))
        return
    }
    $extension = [IO.Path]::GetExtension($Path).ToLowerInvariant()
    $type = $script:MimeTypes[$extension]
    if (-not $type) { $type = 'application/octet-stream' }
    $bytes = [IO.File]::ReadAllBytes($Path)
    Send-HttpResponse -Stream $Stream -StatusCode 200 -ContentType $type -Body $bytes
}

function Get-QueryValue {
    param([string]$Query, [string]$Name)
    if ([string]::IsNullOrEmpty($Query)) { return $null }
    foreach ($pair in $Query.Split('&')) {
        $index = $pair.IndexOf('=')
        if ($index -lt 0) { continue }
        $key = [Uri]::UnescapeDataString($pair.Substring(0, $index))
        if ($key -eq $Name) { return [Uri]::UnescapeDataString($pair.Substring($index + 1)) }
    }
    return $null
}

function Save-DevicesFromBody {
    param($Body)
    $settings = Read-Settings
    $effective = Get-EffectiveDevices
    $lookup = @{}
    foreach ($device in $effective) {
        $key = ('{0}/{1}' -f ([string]$device.Guid).ToUpperInvariant(), [int]$device.Index)
        $lookup[$key] = $device
    }
    $list = @()
    foreach ($item in @($Body.devices)) {
        if ($null -eq $item) { continue }
        $key = ('{0}/{1}' -f ([string]$item.guid).ToUpperInvariant(), [int]$item.index)
        $base = $lookup[$key]
        if ($null -eq $base) { continue }
        $rgb = $base.Rgb
        if ($item.rgb -and (Test-RgbString -Rgb ([string]$item.rgb))) { $rgb = Normalize-RgbString -Rgb ([string]$item.rgb) }
        $brightness = $base.Brightness
        if ($null -ne $item.brightness) { $brightness = [int]$item.brightness }
        $enabled = $true
        if ($null -ne $item.enabled) { $enabled = [bool]$item.enabled }
        $list += [pscustomobject]@{
            guid       = $base.Guid
            index      = $base.Index
            name       = $base.Name
            ledCount   = $base.LedCount
            enabled    = $enabled
            rgb        = $rgb
            brightness = [Math]::Min(100, [Math]::Max(0, $brightness))
        }
    }
    if ($list.Count -gt 0) { $settings.devices = $list }
    if ($null -ne $Body.stopServiceAfterApply) { $settings.stopServiceAfterApply = [bool]$Body.stopServiceAfterApply }
    if ($Body.language) { $settings.language = [string]$Body.language }
    Save-Settings -Settings $settings
    return $settings
}

function Invoke-ApiRoute {
    param($Stream, [string]$Method, [string]$Path, [string]$Query, $Body, [string]$Token)

    if ($Path -eq '/api/state') {
        Initialize-DataDir
        Send-Json -Stream $Stream -Object ([pscustomobject]@{ ok = $true; state = (Get-AppState) })
        return
    }
    if ($Path -eq '/api/log') {
        $tail = 200
        $tailText = Get-QueryValue -Query $Query -Name 'tail'
        if ($tailText) { $tail = [Math]::Min(2000, [Math]::Max(1, [int]$tailText)) }
        $lines = @()
        if (Test-Path -LiteralPath $script:LogPath) {
            # Unwrap provider-decorated strings first: ConvertTo-Json would otherwise
            # serialize PSPath/PSDrive metadata and explode into megabytes of JSON.
            $lines = @(Get-Content -LiteralPath $script:LogPath -Tail $tail -Encoding UTF8 -ErrorAction SilentlyContinue |
                ForEach-Object { [string]$_.PSObject.BaseObject })
        }
        Send-Json -Stream $Stream -Object ([pscustomobject]@{ ok = $true; lines = $lines })
        return
    }
    if ($Path -eq '/api/settings' -and $Method -eq 'POST') {
        $settings = Save-DevicesFromBody -Body $Body
        Send-Json -Stream $Stream -Object ([pscustomobject]@{ ok = $true; settings = $settings })
        return
    }
    if ($Path -eq '/api/apply' -and $Method -eq 'POST') {
        if ($Body.devices) { [void](Save-DevicesFromBody -Body $Body) }
        $keepService = $false
        if ($null -ne $Body.keepService) { $keepService = [bool]$Body.keepService }
        $result = Invoke-ApplyLighting -KeepService:$keepService
        Send-Json -Stream $Stream -Object ([pscustomobject]@{
            ok      = ($result.Errors.Count -eq 0)
            applied = $result.Applied
            errors  = @($result.Errors)
            stopped = $result.Stopped
            service = (Get-ServiceState)
        })
        return
    }
    if ($Path -eq '/api/scan' -and $Method -eq 'POST') {
        $stopAfter = $false
        if ($null -ne $Body.stopAfter) { $stopAfter = [bool]$Body.stopAfter }
        $scan = Invoke-ScanDevices -StopAfter:$stopAfter
        Send-Json -Stream $Stream -Object ([pscustomobject]@{
            ok      = $true
            devices = @($scan.Devices)
            service = (Get-ServiceState)
        })
        return
    }
    if ($Path -eq '/api/service' -and $Method -eq 'POST') {
        $action = [string]$Body.action
        if ($action -eq 'start') {
            $start = Start-ServiceIfNeeded
            if (-not $start.Ok) { Send-ErrorJson -Stream $Stream -StatusCode 500 -Message $start.Message; return }
        }
        elseif ($action -eq 'stop') {
            $stop = Stop-ServiceIfRunning
            if (-not $stop.Ok) { Send-ErrorJson -Stream $Stream -StatusCode 500 -Message $stop.Message; return }
        }
        else { Send-ErrorJson -Stream $Stream -StatusCode 400 -Message 'action must be start or stop'; return }
        Send-Json -Stream $Stream -Object ([pscustomobject]@{ ok = $true; service = (Get-ServiceState) })
        return
    }
    if ($Path -eq '/api/autostart' -and $Method -eq 'POST') {
        $enabled = [bool]$Body.enabled
        try {
            if ($enabled) {
                $state = Register-BootTask -ScriptPath (Join-Path $script:AppRoot 'MaxsunLight.ps1')
            }
            else {
                $state = Remove-BootTask
            }
        }
        catch {
            Send-ErrorJson -Stream $Stream -StatusCode 500 -Message $_.Exception.Message
            return
        }
        Send-Json -Stream $Stream -Object ([pscustomobject]@{ ok = $true; autoStart = $state })
        return
    }
    if ($Path -eq '/api/quit' -and $Method -eq 'POST') {
        Send-Json -Stream $Stream -Object ([pscustomobject]@{ ok = $true })
        $script:ServerStop = $true
        return
    }
    Send-ErrorJson -Stream $Stream -StatusCode 404 -Message 'unknown API route'
}

function Handle-HttpClient {
    param($Client, [string]$Token, [string]$WebRoot)

    $stream = $Client.GetStream()
    $stream.ReadTimeout = 3000
    $stream.WriteTimeout = 15000

    $headBytes = Read-HttpHead -Stream $stream
    if ($headBytes.Length -eq 0) { return }
    $headText = [Text.Encoding]::ASCII.GetString($headBytes)
    $lines = $headText -split "`r`n"
    if ($lines.Length -eq 0) { return }
    $parts = $lines[0] -split ' '
    if ($parts.Length -lt 2) { return }
    $method = $parts[0].ToUpperInvariant()
    $target = $parts[1]

    $headers = @{}
    for ($i = 1; $i -lt $lines.Length; $i++) {
        $line = $lines[$i]
        if ([string]::IsNullOrEmpty($line)) { continue }
        $index = $line.IndexOf(':')
        if ($index -lt 1) { continue }
        $name = $line.Substring(0, $index).Trim().ToLowerInvariant()
        $headers[$name] = $line.Substring($index + 1).Trim()
    }

    $bodyLength = 0
    if ($headers.ContainsKey('content-length')) { [int]::TryParse($headers['content-length'], [ref]$bodyLength) | Out-Null }
    $bodyBytes = $null
    if ($bodyLength -gt 0) { $bodyBytes = Read-ExactBytes -Stream $stream -Length $bodyLength }

    $questionMark = $target.IndexOf('?')
    $path = if ($questionMark -ge 0) { $target.Substring(0, $questionMark) } else { $target }
    $query = if ($questionMark -ge 0) { $target.Substring($questionMark + 1) } else { '' }

    $body = $null
    if ($bodyBytes -and $bodyBytes.Length -gt 0) {
        try { $body = [Text.Encoding]::UTF8.GetString($bodyBytes) | ConvertFrom-Json }
        catch { Send-ErrorJson -Stream $stream -StatusCode 400 -Message ('invalid JSON body: ' + $_.Exception.Message); return }
    }
    if ($null -eq $body) { $body = [pscustomobject]@{} }

    if ($path -eq '/' -or $path -eq '/index.html') {
        $provided = Get-QueryValue -Query $query -Name 't'
        if ($provided -ne $Token) {
            Send-HttpResponse -Stream $stream -StatusCode 403 -ContentType 'text/plain; charset=utf-8' -Body ([Text.Encoding]::UTF8.GetBytes('Forbidden. Open the URL printed in the console.'))
            return
        }
        Send-StaticFile -Stream $stream -Path (Join-Path $WebRoot 'index.html') -WebRoot $WebRoot
        return
    }
    if ($path -eq '/app.css' -or $path -eq '/app.js' -or $path -eq '/favicon.svg') {
        Send-StaticFile -Stream $stream -Path (Join-Path $WebRoot $path.TrimStart('/')) -WebRoot $WebRoot
        return
    }
    if ($path.StartsWith('/api/')) {
        $headerToken = $headers['x-maxsun-token']
        if (-not $headerToken) { $headerToken = Get-QueryValue -Query $query -Name 't' }
        if ($headerToken -ne $Token) {
            Send-ErrorJson -Stream $stream -StatusCode 403 -Message 'invalid token'
            return
        }
        if ($bodyBytes -and $bodyBytes.Length -gt 0 -and $null -eq $body) { $body = [pscustomobject]@{} }
        try {
            Invoke-ApiRoute -Stream $stream -Method $method -Path $path -Query $query -Body $body -Token $Token
        }
        catch {
            Write-MaxsunLog ('API error on {0}: {1}' -f $path, $_.Exception.Message) 'ERROR'
            try { Send-ErrorJson -Stream $stream -StatusCode 500 -Message $_.Exception.Message } catch { }
        }
        return
    }
    Send-HttpResponse -Stream $stream -StatusCode 404 -ContentType 'text/plain; charset=utf-8' -Body ([Text.Encoding]::UTF8.GetBytes('Not found'))
}

function Start-WebUi {
    param(
        [int]$Port = 8737,
        [string]$Token,
        [switch]$NoBrowser,
        [int]$IdleMinutes = 0
    )

    Initialize-DataDir
    if ([string]::IsNullOrWhiteSpace($Token)) { $Token = New-AccessToken }
    $webRoot = Join-Path $script:AppRoot 'web'
    if (-not (Test-Path -LiteralPath (Join-Path $webRoot 'index.html'))) {
        throw ('web assets not found: ' + $webRoot)
    }

    $listener = $null
    $chosenPort = $Port
    for ($attempt = 0; $attempt -lt 30; $attempt++) {
        try {
            $listener = New-Object System.Net.Sockets.TcpListener([System.Net.IPAddress]::Loopback, $chosenPort)
            $listener.Start()
            break
        }
        catch {
            $listener = $null
            $chosenPort++
        }
    }
    if ($null -eq $listener) { throw 'could not bind a local port' }

    $url = 'http://127.0.0.1:{0}/?t={1}' -f $chosenPort, $Token
    Write-Host ''
    Write-Host ('  Web UI:  {0}' -f $url) -ForegroundColor Green
    Write-Host '  Press Ctrl+C to stop.' -ForegroundColor DarkGray
    Write-Host ''

    if (-not $NoBrowser) {
        try { Start-Process $url | Out-Null } catch { }
    }

    $lastActivity = Get-Date
    while (-not $script:ServerStop) {
        try {
            if ($listener.Pending()) {
                $client = $listener.AcceptTcpClient()
                try { Handle-HttpClient -Client $client -Token $Token -WebRoot $webRoot }
                catch { }
                finally { $client.Close() }
                $lastActivity = Get-Date
                continue
            }
        }
        catch { break }
        Start-Sleep -Milliseconds 40
        if ($IdleMinutes -gt 0 -and ((Get-Date) - $lastActivity).TotalMinutes -ge $IdleMinutes) {
            Write-Host '  Idle timeout reached, shutting down.' -ForegroundColor DarkGray
            break
        }
    }

    try { $listener.Stop() } catch { }
    Write-Host '  Server stopped.' -ForegroundColor DarkGray
}
