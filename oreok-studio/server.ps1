# oreok Studio helper: serves the app on http://127.0.0.1:47821 and handles Google sign-in.
# Your key and sign-in are saved in %LOCALAPPDATA%\oreokStudio\config.json (this laptop only).
$ErrorActionPreference = 'Continue'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
$Port = 47821
$Dir = Split-Path -Parent $MyInvocation.MyCommand.Path
$DataDir = Join-Path $env:LOCALAPPDATA 'oreokStudio'
New-Item -ItemType Directory -Force -Path $DataDir | Out-Null
$CfgPath = Join-Path $DataDir 'config.json'
$LogPath = Join-Path $DataDir 'helper.log'
$DefaultCid = '626735278641-0445ep07402fmrhbet4pdvcojqqt4hls.apps.googleusercontent.com'
$Scopes = 'https://www.googleapis.com/auth/youtube.readonly https://www.googleapis.com/auth/yt-analytics.readonly'
$Redirect = "http://127.0.0.1:$Port/callback"
$UpdateBase = 'https://raw.githubusercontent.com/tkasafamily-spec/donutbox-clips/HEAD/oreok-studio/'
$ApiBase = 'https://api.github.com/repos/tkasafamily-spec/donutbox-clips/contents/oreok-studio/'
$script:LastUpd = [datetime]::MinValue
$UpdateFiles = @('index.html', 'server.ps1', 'oreok Studio.vbs', 'install.ps1', 'icon.ico')
function Get-Version { try { return [int](Get-Content (Join-Path $Dir 'version.txt') -Raw).Trim() } catch { return 0 } }
$script:Version = Get-Version
$script:UpdMsg = ''

function Log($m) {
  try {
    if ((Test-Path $LogPath) -and (Get-Item $LogPath).Length -gt 512KB) { $keep = Get-Content $LogPath -Tail 500; Set-Content -Path $LogPath -Value $keep -Encoding ASCII }   # keep the log small
    Add-Content -Path $LogPath -Value ((Get-Date).ToString('s') + ' ' + $m)
  } catch {}
}
function Load-Cfg {
  $c = @{ clientId = $DefaultCid; clientSecret = ''; refreshToken = '' }
  if (Test-Path $CfgPath) {
    try { $j = Get-Content $CfgPath -Raw | ConvertFrom-Json
      foreach ($k in @('clientId','clientSecret','refreshToken')) { if ($j.$k) { $c[$k] = [string]$j.$k } } } catch { Log "bad config: $_" }
  }
  if ($c.clientId -like '*0d7k47pnv4*' -and -not $c.refreshToken) { $c.clientId = $DefaultCid }   # old key -> new key
  return $c
}
function Save-Cfg { ($script:cfg | ConvertTo-Json) | Set-Content -Path $CfgPath -Encoding ASCII }
$script:cfg = Load-Cfg
$script:Access = ''; $script:Exp = [datetime]::MinValue
$script:State = ''; $script:Verifier = ''; $script:LastErr = ''

function B64U([byte[]]$b) { [Convert]::ToBase64String($b).TrimEnd('=').Replace('+','-').Replace('/','_') }
function RandStr($n) { $b = New-Object byte[] $n; [Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($b); B64U $b }
function Enc($s) { [Uri]::EscapeDataString([string]$s) }
function ErrText($e) { if ($e.ErrorDetails -and $e.ErrorDetails.Message) { try { $j = $e.ErrorDetails.Message | ConvertFrom-Json; if ($j.error_description) { return "$($j.error): $($j.error_description)" }; return [string]$j.error } catch { return $e.ErrorDetails.Message } }; return $e.Exception.Message }

function Get-Access {
  if ($script:Access -and (Get-Date) -lt $script:Exp.AddSeconds(-90)) { return $script:Access }
  $r = Invoke-RestMethod -UseBasicParsing -TimeoutSec 20 -Method Post -Uri 'https://oauth2.googleapis.com/token' -ContentType 'application/x-www-form-urlencoded' -Body @{
    client_id = $script:cfg.clientId; client_secret = $script:cfg.clientSecret; refresh_token = $script:cfg.refreshToken; grant_type = 'refresh_token' }
  $script:Access = $r.access_token; $script:Exp = (Get-Date).AddSeconds([int]$r.expires_in)
  return $script:Access
}

function Send($s, [int]$code, [string]$ctype, [byte[]]$body, [string]$extra = '') {
  $names = @{ 200 = 'OK'; 302 = 'Found'; 400 = 'Bad Request'; 401 = 'Unauthorized'; 403 = 'Forbidden'; 404 = 'Not Found'; 500 = 'Server Error'; 503 = 'Service Unavailable' }
  if (-not $body) { $body = [byte[]]@() }
  $h = "HTTP/1.1 $code $($names[$code])`r`nContent-Type: $ctype`r`nContent-Length: $($body.Length)`r`nCache-Control: no-store`r`nX-Content-Type-Options: nosniff`r`nConnection: close`r`n$extra`r`n"
  $hb = [Text.Encoding]::ASCII.GetBytes($h); $s.Write($hb, 0, $hb.Length)
  if ($body.Length) { $s.Write($body, 0, $body.Length) }
  $s.Flush()
}
function SendJson($s, $code, $obj) { Send $s $code 'application/json; charset=utf-8' ([Text.Encoding]::UTF8.GetBytes(($obj | ConvertTo-Json -Compress))) }
function SendHtml($s, $code, $html) { Send $s $code 'text/html; charset=utf-8' ([Text.Encoding]::UTF8.GetBytes($html)) }
function Page($title, $msg) { "<html><head><meta charset='utf-8'><meta http-equiv='refresh' content='2;url=/'></head><body style='font-family:Segoe UI,sans-serif;background:#0f0f12;color:#f1f1f4;text-align:center;padding-top:110px'><h1>$title</h1><p style='font-size:18px;color:#b3b3c2'>$msg</p></body></html>" }

# ---- auto-update: new versions are published to GitHub; the app swaps them in by itself ----
# Download one update file. GitHub's API is always fresh (raw.githubusercontent can be ~5 min stale), raw is the backup.
function Get-Remote($name, $out) {
  $enc = [Uri]::EscapeDataString($name)
  try { Invoke-WebRequest -UseBasicParsing -TimeoutSec 20 -UserAgent 'oreok-studio' -Headers @{ 'Accept' = 'application/vnd.github.raw' } -Uri ($ApiBase + $enc) -OutFile $out; return }
  catch { Log "api download failed ($name): $($_.Exception.Message)" }
  Invoke-WebRequest -UseBasicParsing -TimeoutSec 20 -Uri ($UpdateBase + $enc + '?t=' + [DateTime]::UtcNow.Ticks) -OutFile $out
}
function Check-Update {
  $script:LastUpd = Get-Date
  $tmp = Join-Path $DataDir 'update'; New-Item -ItemType Directory -Force -Path $tmp | Out-Null
  $mf = Join-Path $tmp 'manifest.json'
  try { Get-Remote 'manifest.json' $mf; $m = Get-Content $mf -Raw | ConvertFrom-Json }
  catch { $script:UpdMsg = 'Could not check for updates (no internet?)'; Log "update check failed: $($_.Exception.Message)"; return $false }
  $cur = Get-Version
  if (-not $m.version -or [int]$m.version -le $cur) { $script:UpdMsg = "Up to date (version $cur, checked $((Get-Date).ToString('h:mm tt')))"; return $false }
  $restart = $false; $changed = @()
  foreach ($f in $UpdateFiles) {
    $want = [string]$m.files.$f; if (-not $want) { continue }
    $dst = Join-Path $Dir $f
    if ((Test-Path $dst) -and ((Get-FileHash $dst -Algorithm SHA256).Hash -eq $want.ToUpper())) { continue }
    $out = Join-Path $tmp $f
    try { Get-Remote $f $out } catch { $script:UpdMsg = "Update download failed ($f)"; Log $script:UpdMsg; return $false }
    if ((Get-FileHash $out -Algorithm SHA256).Hash -ne $want.ToUpper()) { $script:UpdMsg = "Update check failed ($f), will try again"; Log $script:UpdMsg; return $false }
    $changed += $f
  }
  foreach ($f in $changed) { Copy-Item (Join-Path $tmp $f) (Join-Path $Dir $f) -Force; if ($f -ne 'index.html' -and $f -ne 'icon.ico') { $restart = $true } }
  Set-Content -Path (Join-Path $Dir 'version.txt') -Value ([string]$m.version) -Encoding ASCII
  $script:UpdMsg = "Updated to version $($m.version)"; Log $script:UpdMsg
  if ($restart) {
    # start the new helper a moment after this one exits
    $ps = Join-Path $Dir 'server.ps1'
    Start-Process -WindowStyle Hidden -FilePath 'powershell.exe' -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-WindowStyle', 'Hidden', '-Command', "Start-Sleep 2; & '$($ps.Replace("'", "''"))'")
    $script:Restart = $true
  }
  return $true
}
$script:Restart = $false

function Handle($client) {
  $client.ReceiveTimeout = 4000; $client.SendTimeout = 4000
  $s = $client.GetStream()
  $reader = New-Object IO.StreamReader($s, [Text.Encoding]::UTF8, $false, 8192, $true)
  $line = $reader.ReadLine(); if (-not $line) { return }
  $parts = $line.Split(' '); if ($parts.Length -lt 2) { return }
  $method = $parts[0]; $target = $parts[1]
  $hdr = @{}
  while ($true) { $l = $reader.ReadLine(); if ($l -eq $null -or $l -eq '') { break }; $i = $l.IndexOf(':'); if ($i -gt 0) { $hdr[$l.Substring(0, $i).Trim().ToLower()] = $l.Substring($i + 1).Trim() } }
  $body = ''
  if ($hdr['content-length']) { $n = [int]$hdr['content-length']; if ($n -gt 0 -and $n -lt 65536) { $buf = New-Object char[] $n; $got = 0; while ($got -lt $n) { $k = $reader.Read($buf, $got, $n - $got); if ($k -le 0) { break }; $got += $k }; $body = [string]::new($buf, 0, $got) } }

  # only answer this app (blocks other websites)
  $hostH = [string]$hdr['host']
  if ($hostH -ne "127.0.0.1:$Port" -and $hostH -ne "localhost:$Port") { SendJson $s 403 @{ error = 'forbidden' }; return }
  $path = $target; $query = ''
  $qi = $target.IndexOf('?'); if ($qi -ge 0) { $path = $target.Substring(0, $qi); $query = $target.Substring($qi + 1) }
  $qs = @{}; foreach ($kv in $query.Split('&')) { if ($kv) { $p = $kv.Split('=', 2); $qs[[Uri]::UnescapeDataString($p[0])] = if ($p.Length -gt 1) { [Uri]::UnescapeDataString($p[1].Replace('+', ' ')) } else { '' } } }
  $isApi = $path.StartsWith('/api/')
  if ($isApi -and $path -ne '/api/ping' -and $hdr['x-oreok'] -ne '1') { SendJson $s 403 @{ error = 'forbidden' }; return }

  switch ($path) {
    '/' { Send $s 200 'text/html; charset=utf-8' ([IO.File]::ReadAllBytes((Join-Path $Dir 'index.html'))); return }
    '/index.html' { Send $s 200 'text/html; charset=utf-8' ([IO.File]::ReadAllBytes((Join-Path $Dir 'index.html'))); return }
    '/favicon.ico' { Send $s 200 'image/x-icon' ([IO.File]::ReadAllBytes((Join-Path $Dir 'icon.ico'))); return }
    '/api/ping' { SendJson $s 200 @{ ok = $true }; return }
    '/api/status' { SendJson $s 200 @{ clientId = $script:cfg.clientId; configured = [bool]$script:cfg.clientSecret; signedIn = [bool]($script:cfg.clientSecret -and $script:cfg.refreshToken); lastError = $script:LastErr; version = (Get-Version); update = $script:UpdMsg }; return }
    '/api/setup' {
      if ($method -ne 'POST') { SendJson $s 400 @{ error = 'POST only' }; return }
      try { $j = $body | ConvertFrom-Json } catch { SendJson $s 400 @{ error = 'bad request' }; return }
      if ($j.clientId) { $script:cfg.clientId = ([string]$j.clientId).Trim() }
      if ($j -eq $null) { SendJson $s 400 @{ error = 'empty request' }; return }
      if ($j.clientSecret) { $script:cfg.clientSecret = ([string]$j.clientSecret).Trim(); $script:cfg.refreshToken = ''; $script:Access = '' }
      Save-Cfg; SendJson $s 200 @{ ok = $true }; return
    }
    '/api/quit' { SendJson $s 200 @{ ok = $true }; $script:Restart = $true; return }   # installer asks an old copy to stop
    '/api/update' {
      # the button forces a check; the app also asks when its window comes back into view (at most every 3 min)
      if ($qs['auto'] -eq '1' -and ((Get-Date) - $script:LastUpd).TotalMinutes -lt 3) { SendJson $s 200 @{ updated = $false; message = $script:UpdMsg; version = (Get-Version) }; return }
      $u = Check-Update; SendJson $s 200 @{ updated = $u; message = $script:UpdMsg; version = (Get-Version) }; return
    }
    '/api/signout' { $script:cfg.refreshToken = ''; $script:Access = ''; Save-Cfg; SendJson $s 200 @{ ok = $true }; return }
    '/api/token' {
      if (-not $script:cfg.refreshToken) { SendJson $s 401 @{ error = 'Not signed in yet' }; return }
      try { $t = Get-Access; $script:LastErr = ''; SendJson $s 200 @{ access_token = $t; expires_in = [int]($script:Exp - (Get-Date)).TotalSeconds } }
      catch {
        $m = ErrText $_; Log "refresh failed: $m"; $script:LastErr = $m
        if ($m -match 'invalid_grant|invalid_client|unauthorized_client') { if ($m -match 'invalid_grant') { $script:cfg.refreshToken = ''; Save-Cfg }; SendJson $s 401 @{ error = $m } }
        else { SendJson $s 503 @{ error = $m } }   # network hiccup: the app retries
      }
      return
    }
    '/auth/start' {
      if (-not $script:cfg.clientSecret) { Send $s 302 'text/plain' $null "Location: /?err=missing+client+secret`r`n"; return }
      $script:State = RandStr 16; $script:Verifier = RandStr 48
      $sha = [Security.Cryptography.SHA256]::Create(); $ch = B64U ($sha.ComputeHash([Text.Encoding]::ASCII.GetBytes($script:Verifier)))
      $u = 'https://accounts.google.com/o/oauth2/v2/auth?client_id=' + (Enc $script:cfg.clientId) + '&redirect_uri=' + (Enc $Redirect) + '&response_type=code&scope=' + (Enc $Scopes) + '&access_type=offline&prompt=consent&state=' + $script:State + '&code_challenge=' + $ch + '&code_challenge_method=S256'
      Send $s 302 'text/plain' $null "Location: $u`r`n"; return
    }
    '/callback' {
      if ($qs['error']) { $script:LastErr = $qs['error']; Log "google said: $($qs['error'])"; Send $s 302 'text/plain' $null ("Location: /?err=" + (Enc $qs['error']) + "`r`n"); return }
      if (-not $qs['code']) { Send $s 302 'text/plain' $null "Location: /?err=no+code+from+Google`r`n"; return }
      if (-not $script:State -or $qs['state'] -ne $script:State) { $script:LastErr = 'state mismatch (helper restarted during sign-in)'; Send $s 302 'text/plain' $null "Location: /?err=state+mismatch`r`n"; return }
      try {
        $r = Invoke-RestMethod -UseBasicParsing -TimeoutSec 20 -Method Post -Uri 'https://oauth2.googleapis.com/token' -ContentType 'application/x-www-form-urlencoded' -Body @{
          code = $qs['code']; client_id = $script:cfg.clientId; client_secret = $script:cfg.clientSecret; redirect_uri = $Redirect; grant_type = 'authorization_code'; code_verifier = $script:Verifier }
        if (-not $r.refresh_token) { throw 'Google did not send a refresh token' }
        $script:cfg.refreshToken = $r.refresh_token; $script:Access = $r.access_token; $script:Exp = (Get-Date).AddSeconds([int]$r.expires_in); $script:State = ''
        Save-Cfg; $script:LastErr = ''; Log 'signed in'
        SendHtml $s 200 (Page 'Connected to YouTube!' 'Loading your channel...')
      } catch { $m = ErrText $_; Log "code exchange failed: $m"; $script:LastErr = $m; Send $s 302 'text/plain' $null ("Location: /?err=" + (Enc $m) + "`r`n") }
      return
    }
    default { SendJson $s 404 @{ error = 'not found' }; return }
  }
}

$listener = [System.Net.Sockets.TcpListener]::new([System.Net.IPAddress]::Loopback, $Port)
try { $listener.Start() } catch { exit 0 }   # already running
Log 'helper started'
$last = Get-Date; $loopAt = Get-Date; $nextUpd = (Get-Date).AddSeconds(8)
$open = New-Object System.Collections.ArrayList
# Event loop: browsers keep spare connections open, so never block on one.
# Each connection is only read once its request has actually arrived.
while ($true) {
  $busy = $false
  while ($listener.Pending()) { [void]$open.Add(@{ c = $listener.AcceptTcpClient(); t = Get-Date }); $busy = $true }
  foreach ($x in @($open)) {
    $c = $x.c
    $ready = $false
    try { $ready = $c.Available -gt 0 } catch {}
    if ($ready) {
      $busy = $true; $last = Get-Date
      try { Handle $c } catch { Log "request error: $_" } finally { try { $c.Close() } catch {} }
      $open.Remove($x)
    } elseif (((Get-Date) - $x.t).TotalSeconds -gt 20 -or -not $c.Connected) {
      try { $c.Close() } catch {}; $open.Remove($x)
    }
  }
  if ($script:Restart) { break }
  $now = Get-Date
  if (-not $busy -and $now -gt $nextUpd) { $nextUpd = $now.AddMinutes(10); [void](Check-Update); $now = Get-Date }
  if (($now - $loopAt).TotalSeconds -gt 30) { $last = $now }   # laptop was asleep: don't count that as idle
  $loopAt = $now
  if (-not $busy) {
    if (($now - $last).TotalSeconds -lt 10) { Start-Sleep -Milliseconds 8 } else { Start-Sleep -Milliseconds 40 }   # light on CPU when idle
    if ($open.Count -eq 0 -and ($now - $last).TotalHours -gt 12) { break }   # app closed for 12 hours: stop
  }
}
$listener.Stop(); Log 'helper stopped'
