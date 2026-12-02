# Local web UI for yt-dlp. Listens on localhost only.
$ErrorActionPreference = 'Stop'

$webDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$root   = Split-Path -Parent $webDir
$ytdlp  = Join-Path $root 'yt-dlp.exe'
$port   = if ($env:YT_WEB_PORT) { [int]$env:YT_WEB_PORT } else { 8765 }
$logOut = Join-Path $env:TEMP 'yt-web-out.log'
$logErr = Join-Path $env:TEMP 'yt-web-err.log'

# yt-dlp scans every PATH folder for a JS runtime and crashes on an unreachable
# network path (e.g. a stale \\wsl.localhost\... entry -> WinError 1326).
# Drop UNC entries for this process; yt-dlp inherits the cleaned PATH.
$env:Path = (($env:Path -split ';') | Where-Object { $_ -and $_ -notlike '\\*' }) -join ';'

$modes = @{
    'mp4' = '-vU -f bestvideo+bestaudio --merge-output-format mp4'
    'mp3' = '-vU -x --audio-format mp3'
}

$script:proc = $null
$script:job  = $null

# Each open page holds a long-lived /events connection. The server writes a
# small keep-alive to each one every second; a failed write means the page was
# closed. Once no page is open and no download is running, the server exits.
$streams = New-Object System.Collections.ArrayList
$script:everConnected = $false
$script:emptySince = $null
$script:lastBeat = Get-Date
$graceSeconds = 3    # lets a page reload reconnect before we exit
$beatBytes = [Text.Encoding]::UTF8.GetBytes(": ping`n`n")

function Add-Stream($ctx) {
    $r = $ctx.Response
    $r.ContentType = 'text/event-stream'
    $r.Headers.Add('Cache-Control', 'no-store')
    $r.SendChunked = $true
    $hello = [Text.Encoding]::UTF8.GetBytes("retry: 1000`n`n")
    $r.OutputStream.Write($hello, 0, $hello.Length)
    $r.OutputStream.Flush()
    [void]$streams.Add($r)
    $script:everConnected = $true
}

function Test-Streams {
    foreach ($r in @($streams)) {
        try {
            $r.OutputStream.Write($beatBytes, 0, $beatBytes.Length)
            $r.OutputStream.Flush()
        } catch {
            $streams.Remove($r)
            try { $r.Abort() } catch { }
        }
    }
}

function Test-ShouldExit {
    $now = Get-Date
    if (($now - $script:lastBeat).TotalSeconds -ge 1) {
        $script:lastBeat = $now
        Test-Streams
    }
    $downloading = $script:proc -and -not $script:proc.HasExited
    if (-not $script:everConnected -or $streams.Count -gt 0 -or $downloading) {
        $script:emptySince = $null
        return $false
    }
    if (-not $script:emptySince) { $script:emptySince = $now }
    return (($now - $script:emptySince).TotalSeconds -ge $graceSeconds)
}

function Send-Response($ctx, [int]$code, [string]$type, [string]$text) {
    $bytes = [Text.Encoding]::UTF8.GetBytes($text)
    $ctx.Response.StatusCode = $code
    $ctx.Response.ContentType = $type
    $ctx.Response.Headers.Add('Cache-Control', 'no-store')
    $ctx.Response.ContentLength64 = $bytes.Length
    $ctx.Response.OutputStream.Write($bytes, 0, $bytes.Length)
    $ctx.Response.Close()
}

function Send-Json($ctx, [int]$code, $obj) {
    Send-Response $ctx $code 'application/json; charset=utf-8' ($obj | ConvertTo-Json -Compress)
}

function Read-Shared([string]$path) {
    if (-not (Test-Path $path)) { return '' }
    $fs = [IO.File]::Open($path, 'Open', 'Read', 'ReadWrite')
    try {
        $sr = New-Object IO.StreamReader($fs, [Text.Encoding]::UTF8)
        return $sr.ReadToEnd()
    } finally { $fs.Close() }
}

function Get-Status {
    $running = $false
    $exitCode = $null
    if ($script:proc) {
        $running = -not $script:proc.HasExited
        if (-not $running) { $exitCode = $script:proc.ExitCode }
    }
    $errText = Read-Shared $logErr
    $outText = Read-Shared $logOut
    $text = $errText + "`n" + $outText
    $lines = $text -split "\r\n|\r|\n" | Where-Object { $_.Trim() -ne '' }
    if ($lines.Count -gt 200) { $lines = $lines[-200..-1] }

    # Playlist progress, parsed from yt-dlp's own messages:
    #   [download] Downloading playlist: <title>
    #   [download] Downloading item 3 of 47
    $playlist = $null
    $m = [regex]::Matches($outText, 'Downloading item (\d+) of (\d+)')
    if ($m.Count -gt 0) {
        $last = $m[$m.Count - 1]
        $t = [regex]::Match($outText, 'Downloading playlist: ([^\r\n]+)')
        $playlist = @{
            title    = if ($t.Success) { $t.Groups[1].Value.Trim() } else { '' }
            index    = [int]$last.Groups[1].Value
            total    = [int]$last.Groups[2].Value
            errors   = [regex]::Matches($errText, '(?m)^ERROR:').Count
            finished = $outText -match 'Finished downloading playlist'
        }
    }
    return @{
        running  = $running
        exitCode = $exitCode
        job      = $script:job
        playlist = $playlist
        log      = ($lines -join "`n")
    }
}

function Start-Download($ctx) {
    # Requiring a JSON body forces a CORS preflight, so other websites cannot trigger this.
    if ($ctx.Request.ContentType -notlike 'application/json*') {
        Send-Json $ctx 415 @{ error = 'JSON body required' }; return
    }
    if ($script:proc -and -not $script:proc.HasExited) {
        Send-Json $ctx 409 @{ error = 'busy' }; return
    }
    $reader = New-Object IO.StreamReader($ctx.Request.InputStream, [Text.Encoding]::UTF8)
    $body = $reader.ReadToEnd() | ConvertFrom-Json
    $url  = [string]$body.url
    $mode = [string]$body.mode
    if (-not $modes.ContainsKey($mode)) { $mode = 'mp4' }
    $url = $url.Trim()
    if ($url -notmatch '^https?://[^\s"]+$') {
        Send-Json $ctx 400 @{ error = 'invalid url' }; return
    }

    Remove-Item $logOut, $logErr -ErrorAction SilentlyContinue
    # A playlist page (/playlist?list=...) downloads every item in order.
    # --no-playlist only matters for watch?v=...&list=... links: those fetch the one video.
    $argLine = "$($modes[$mode]) --no-playlist --encoding utf-8 `"$url`""
    Write-Host "[$(Get-Date -Format HH:mm:ss)] $mode  $url"
    $script:proc = Start-Process -FilePath $ytdlp -ArgumentList $argLine -WorkingDirectory $root `
        -RedirectStandardOutput $logOut -RedirectStandardError $logErr -NoNewWindow -PassThru
    $null = $script:proc.Handle   # keeps ExitCode readable after exit
    $script:job = @{ url = $url; mode = $mode }
    Send-Json $ctx 200 @{ ok = $true }
}

function Stop-Download($ctx) {
    if ($ctx.Request.ContentType -notlike 'application/json*') {
        Send-Json $ctx 415 @{ error = 'JSON body required' }; return
    }
    if ($script:proc -and -not $script:proc.HasExited) {
        & taskkill.exe /T /F /PID $script:proc.Id | Out-Null
    }
    Send-Json $ctx 200 @{ ok = $true }
}

if (-not (Test-Path $ytdlp)) { throw "yt-dlp.exe not found: $ytdlp" }

$listener = New-Object System.Net.HttpListener
$listener.Prefixes.Add("http://localhost:$port/")
$listener.Start()
Write-Host "YT downloader: http://localhost:$port/"
Write-Host "Closing the web page stops the server and this window."
Write-Host "(If a download is running, it finishes first.)"
if ($env:YT_WEB_NO_BROWSER -ne '1') { Start-Process "http://localhost:$port/" }

$exitNow = $false
try {
    while (-not $exitNow) {
        $task = $listener.GetContextAsync()
        while (-not $task.Wait(500)) {
            if (Test-ShouldExit) { $exitNow = $true; break }
        }
        if ($exitNow) { break }
        $ctx = $task.Result
        try {
            $path = $ctx.Request.Url.AbsolutePath
            $method = $ctx.Request.HttpMethod
            if ($method -eq 'GET' -and ($path -eq '/' -or $path -eq '/index.html')) {
                $html = [IO.File]::ReadAllText((Join-Path $webDir 'index.html'), [Text.Encoding]::UTF8)
                # Show the real save folder (the program folder, where yt-dlp runs).
                $html = $html.Replace('{{ROOT}}', [Net.WebUtility]::HtmlEncode($root))
                Send-Response $ctx 200 'text/html; charset=utf-8' $html
            } elseif ($method -eq 'GET' -and $path -eq '/status') {
                Send-Json $ctx 200 (Get-Status)
            } elseif ($method -eq 'POST' -and $path -eq '/run') {
                Start-Download $ctx
            } elseif ($method -eq 'POST' -and $path -eq '/stop') {
                Stop-Download $ctx
            } elseif ($method -eq 'GET' -and $path -eq '/events') {
                Add-Stream $ctx
            } else {
                Send-Response $ctx 404 'text/plain' 'Not found'
            }
        } catch {
            Write-Host "Error: $_"
            try { Send-Json $ctx 500 @{ error = "$_" } } catch { }
        }
    }
} finally {
    $listener.Close()
}
Write-Host "Page closed. Server stopped."
exit 0
