# Joins this PC to the tailnet and lets the holder of $PubKey in over SSH for
# $Hours hours; then a scheduled task undoes it. Run in PowerShell as Administrator.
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

# 1. Tailscale
if (-not (Test-Path $ts)) {
  $arch = if ($env:PROCESSOR_ARCHITECTURE -eq 'ARM64') { 'arm64' } else { 'amd64' }
  $msi = "$env:TEMP\tailscale.msi"
  Invoke-WebRequest "https://pkgs.tailscale.com/stable/tailscale-setup-latest-$arch.msi" -OutFile $msi -UseBasicParsing
  Start-Process msiexec.exe -ArgumentList "/i `"$msi`" /quiet /norestart" -Wait
}
foreach ($i in 1..20) { & $ts up --authkey=$AuthKey --unattended; if ($LASTEXITCODE -eq 0) { break }; Start-Sleep 3 }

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

# 3. Key (admin accounts read this file, not ~\.ssh\authorized_keys); their SSH sessions run elevated
$keyFile = "$env:ProgramData\ssh\administrators_authorized_keys"
if (-not ((Test-Path $keyFile) -and (Select-String -Path $keyFile -SimpleMatch $PubKey -Quiet))) {
  Add-Content $keyFile $PubKey
}
icacls $keyFile /inheritance:r /grant '*S-1-5-32-544:F' /grant '*S-1-5-18:F' | Out-Null

# 4. Self-cleanup after $Hours, as SYSTEM. A rerun keeps the first expiry and first state.
# To trigger early: Start-ScheduledTask remote-ssh-cleanup
if (-not (Test-Path "$dir\cleanup.ps1")) {
  New-Item -ItemType Directory -Force $dir | Out-Null
  $state = "`$PubKey = '$PubKey'; `$SshWasInstalled = `$$sshWasInstalled; `$HadRule = `$$hadRule; `$HadShell = `$$hadShell; `$TsWasInstalled = `$$tsWasInstalled`n"
  $body = @'
Start-Transcript -Append "$env:ProgramData\remote-ssh-cleanup.log"
$keyFile = "$env:ProgramData\ssh\administrators_authorized_keys"
if (Test-Path $keyFile) {
  $rest = @(Get-Content $keyFile | Where-Object { $_ -ne $PubKey })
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
  $trigger = New-ScheduledTaskTrigger -Once -At (Get-Date).AddHours($Hours)
  $set     = New-ScheduledTaskSettingsSet -StartWhenAvailable -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries
  Register-ScheduledTask -TaskName 'remote-ssh-cleanup' -Action $action -Trigger $trigger -Settings $set `
    -User 'NT AUTHORITY\SYSTEM' -RunLevel Highest -Force | Out-Null
}

# 5. Clean up as soon as this script ends: Enter or closing the window.
# The watcher has its own hidden console, so closing this window does not kill it.
Start-Process powershell.exe -WindowStyle Hidden `
  -ArgumentList "-NoProfile -Command Wait-Process -Id $PID; Start-ScheduledTask remote-ssh-cleanup"

$end = (Get-ScheduledTask remote-ssh-cleanup | Select-Object -ExpandProperty Triggers).StartBoundary
Write-Host "Done. Send back: $env:USERNAME@$(& $ts ip -4)"
Write-Host "Keep this window open while troubleshooting. Press Enter or close it to end access."
Write-Host "(If it is never closed, access ends $end.)"
Read-Host | Out-Null
