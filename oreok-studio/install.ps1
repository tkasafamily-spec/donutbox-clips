# Makes desktop + Start menu shortcuts for oreok Studio, then opens it.
$Dir = Split-Path -Parent $MyInvocation.MyCommand.Path
# stop an older copy of the helper so the new one starts
try { Invoke-RestMethod -UseBasicParsing -TimeoutSec 3 -Method Post -Uri 'http://127.0.0.1:47821/api/quit' -Headers @{ 'X-Oreok' = '1' } | Out-Null; Start-Sleep -Milliseconds 600 } catch {}
try { Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" | Where-Object { $_.CommandLine -like '*server.ps1*' -and $_.CommandLine -like '*oreok*' } | ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue } } catch {}
Start-Sleep -Milliseconds 400
$sh = New-Object -ComObject WScript.Shell
$targets = @([Environment]::GetFolderPath('Desktop'), [Environment]::GetFolderPath('Programs'))
foreach ($t in $targets) {
  if (-not $t) { continue }
  $l = $sh.CreateShortcut((Join-Path $t 'oreok Studio.lnk'))
  $l.TargetPath = Join-Path $env:WINDIR 'System32\wscript.exe'
  $l.Arguments = '"' + (Join-Path $Dir 'oreok Studio.vbs') + '"'
  $l.WorkingDirectory = $Dir
  $l.IconLocation = (Join-Path $Dir 'icon.ico') + ',0'
  $l.Description = 'oreok Studio - live YouTube stats'
  $l.Save()
}
Start-Process -FilePath (Join-Path $env:WINDIR 'System32\wscript.exe') -ArgumentList ('"' + (Join-Path $Dir 'oreok Studio.vbs') + '"')
