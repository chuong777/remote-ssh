# Joins this PC to the tailnet and lets the holder of $PubKey in over SSH for
# admin rights. The person running it chooses when that ends: when this window
# closes, after $Hours hours, or never. A scheduled task does the undoing.
# Run in PowerShell as Administrator.
# Usage: setup-windows.ps1 <tailscale-auth-key> <ssh-public-key> [max-hours, default 12]
param(
  [Parameter(Mandatory)][string]$AuthKey,
  [Parameter(Mandatory)][string]$PubKey,
  [int]$Hours = 12
)
$ErrorActionPreference = 'Stop'
$ts  = "$env:ProgramFiles\Tailscale\tailscale.exe"
$dir = "$env:ProgramData\remote-ssh"
$tsWasInstalled  = Test-Path $ts
$sshWasInstalled = (Get-WindowsCapability -Online -Name 'OpenSSH.Server*').State -eq 'Installed'
$hadRule  = [bool](Get-NetFirewallRule -Name 'OpenSSH-Server-In-TCP' -ErrorAction SilentlyContinue)
$hadShell = [bool](Get-ItemProperty HKLM:\SOFTWARE\OpenSSH -Name DefaultShell -ErrorAction SilentlyContinue)

Write-Host "This gives remote admin access to this PC. When should it end?"
Write-Host "  1) When I close this window (default)"
Write-Host "  2) After $Hours hours (I can close this window)"
Write-Host "  3) Never, until I remove it"
$mode = Read-Host 'Choose 1-3 [1]'
if ($mode -notin '2', '3') { $mode = '1' }

# 1. Tailscale
if (-not (Test-Path $ts)) {
  $arch = if ($env:PROCESSOR_ARCHITECTURE -eq 'ARM64') { 'arm64' } else { 'amd64' }
  $msi = "$env:TEMP\tailscale.msi"
  Invoke-WebRequest "https://pkgs.tailscale.com/stable/tailscale-setup-latest-$arch.msi" -OutFile $msi -UseBasicParsing
  Start-Process msiexec.exe -ArgumentList "/i `"$msi`" /quiet /norestart" -Wait
}
# The tag lets the tailnet policy stop this PC from reaching the helper's other devices.
foreach ($i in 1..20) {
  & $ts up --authkey=$AuthKey --unattended --advertise-tags=tag:remote-support
  if ($LASTEXITCODE -eq 0) { break }; Start-Sleep 3
}
if ($LASTEXITCODE) { throw 'Tailscale sign-in failed.' }

# 2. OpenSSH server, PowerShell as its shell
if (-not $sshWasInstalled) { Add-WindowsCapability -Online -Name 'OpenSSH.Server~~~~0.0.1.0' | Out-Null }
Set-Service sshd -StartupType Automatic
Start-Service sshd
New-ItemProperty HKLM:\SOFTWARE\OpenSSH -Name DefaultShell -PropertyType String -Force `
  -Value "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe" | Out-Null
if (-not $hadRule) {
  New-NetFirewallRule -Name 'OpenSSH-Server-In-TCP' -DisplayName 'OpenSSH Server (sshd)' `
    -Protocol TCP -LocalPort 22 -Direction Inbound -Action Allow | Out-Null
}

# 3. Key, forced through a wrapper that logs every command to ~\remote-ssh-commands.log.
# Admin accounts read this key file, not ~\.ssh\authorized_keys; their SSH sessions run elevated.
New-Item -ItemType Directory -Force $dir | Out-Null
Set-Content "$dir\log-cmd.ps1" @'
# Forced command for the helper's SSH key: logs each command, then runs it.
$cmd = $env:SSH_ORIGINAL_COMMAND
$line = '{0}  {1}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $(if ($cmd) { $cmd } else { '(interactive shell)' })
Add-Content "$env:USERPROFILE\remote-ssh-commands.log" $line -ErrorAction SilentlyContinue
if (-not $cmd) { & powershell.exe -NoLogo; exit $LASTEXITCODE }
if ($cmd -match 'sftp-server') { & "$env:SystemRoot\System32\OpenSSH\sftp-server.exe"; exit $LASTEXITCODE }
& powershell.exe -NoProfile -EncodedCommand ([Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($cmd)))
exit $LASTEXITCODE
'@
$keyLine = "command=`"powershell.exe -NoProfile -ExecutionPolicy Bypass -File $dir\log-cmd.ps1`" $PubKey"
$keyFile = "$env:ProgramData\ssh\administrators_authorized_keys"
if (-not ((Test-Path $keyFile) -and (Select-String -Path $keyFile -SimpleMatch $keyLine -Quiet))) {
  Add-Content $keyFile $keyLine
}
icacls $keyFile /inheritance:r /grant '*S-1-5-32-544:F' /grant '*S-1-5-18:F' | Out-Null

# 4. Self-cleanup after $Hours, as SYSTEM. A rerun keeps the first expiry and first state.
# To trigger early: Start-ScheduledTask remote-ssh-cleanup
if (-not (Test-Path "$dir\cleanup.ps1")) {
  $state = "`$KeyLine = '$keyLine'; `$SshWasInstalled = `$$sshWasInstalled; `$HadRule = `$$hadRule; `$HadShell = `$$hadShell; `$TsWasInstalled = `$$tsWasInstalled`n"
  $body = @'
Start-Transcript -Append "$env:ProgramData\remote-ssh-cleanup.log"
$keyFile = "$env:ProgramData\ssh\administrators_authorized_keys"
if (Test-Path $keyFile) {
  $rest = @(Get-Content $keyFile | Where-Object { $_ -ne $KeyLine })
  if ($rest.Count) { Set-Content $keyFile $rest } else { Remove-Item $keyFile }
}
if (-not $SshWasInstalled) { Stop-Service sshd -Force -ErrorAction SilentlyContinue; Set-Service sshd -StartupType Disabled }
if (-not $HadRule)  { Remove-NetFirewallRule -Name 'OpenSSH-Server-In-TCP' -ErrorAction SilentlyContinue }
if (-not $HadShell) { Remove-ItemProperty HKLM:\SOFTWARE\OpenSSH -Name DefaultShell -ErrorAction SilentlyContinue }
& "$env:ProgramFiles\Tailscale\tailscale.exe" logout
# Tailscale was installed for this session: keep it from starting again
if (-not $TsWasInstalled) {
  Get-Process tailscale-ipn -ErrorAction SilentlyContinue | Stop-Process -Force
  Stop-Service Tailscale -Force -ErrorAction SilentlyContinue; Set-Service Tailscale -StartupType Disabled
  $run = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Run'
  (Get-Item $run).Property | Where-Object { (Get-ItemPropertyValue $run $_) -match 'tailscale' } |
    ForEach-Object { Remove-ItemProperty $run $_ }
}
Remove-Item "$env:ProgramData\remote-ssh" -Recurse -Force
Unregister-ScheduledTask -TaskName 'remote-ssh-cleanup' -Confirm:$false
'@
  Set-Content "$dir\cleanup.ps1" ($state + $body)
  $action  = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument "-NoProfile -ExecutionPolicy Bypass -File `"$dir\cleanup.ps1`""
  $when    = if ($mode -eq '3') { @{} } else { @{ Trigger = New-ScheduledTaskTrigger -Once -At (Get-Date).AddHours($Hours) } }
  $set     = New-ScheduledTaskSettingsSet -StartWhenAvailable -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries
  Register-ScheduledTask -TaskName 'remote-ssh-cleanup' -Action $action @when -Settings $set `
    -User 'NT AUTHORITY\SYSTEM' -RunLevel Highest -Force | Out-Null
}

Write-Host "Done. Send back: $env:USERNAME@$(& $ts ip -4)"
if ($mode -eq '1') {
  # Clean up as soon as this script ends: Enter or closing the window.
  # The watcher has its own hidden console, so closing this window does not kill it.
  Start-Process powershell.exe -WindowStyle Hidden `
    -ArgumentList "-NoProfile -Command Wait-Process -Id $PID; Start-ScheduledTask remote-ssh-cleanup"
  Write-Host "Keep this window open while troubleshooting. Press Enter or close it to end access."
  Write-Host "(If it is never closed, access ends after $Hours hours.)"
  $log = "$env:USERPROFILE\remote-ssh-commands.log"
  if (-not (Test-Path $log)) { New-Item $log | Out-Null }
  Write-Host "Commands run on this PC appear below and in ${log}:"
  $seen = @(Get-Content $log).Count
  while (-not ([Console]::KeyAvailable -and [Console]::ReadKey($true).Key -eq 'Enter')) {
    $lines = @(Get-Content $log)
    if ($lines.Count -gt $seen) { $lines[$seen..($lines.Count - 1)] | ForEach-Object { Write-Host $_ }; $seen = $lines.Count }
    Start-Sleep -Milliseconds 500
  }
} else {
  if ($mode -eq '2') { Write-Host "Access ends after $Hours hours. You can close this window." }
  Write-Host "Commands run on this PC are logged to $env:USERPROFILE\remote-ssh-commands.log."
  Write-Host 'To end access sooner, run as Administrator: Start-ScheduledTask remote-ssh-cleanup'
}
