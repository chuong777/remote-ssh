# Joins this PC to the helper's tailnet and installs RustDesk, pointed at the
# helper's RustDesk server (reachable only over Tailscale).
# Run in PowerShell as Administrator.
# Usage: rustdesk-windows.ps1 <tailscale-auth-key> <rustdesk-server> <rustdesk-key>
param(
  [Parameter(Mandatory)][string]$AuthKey,
  [Parameter(Mandatory)][string]$Server,
  [Parameter(Mandatory)][string]$Key
)
$ErrorActionPreference = 'Stop'
$ts = "$env:ProgramFiles\Tailscale\tailscale.exe"
$rd = "$env:ProgramFiles\RustDesk\rustdesk.exe"
$arch = $env:PROCESSOR_ARCHITECTURE

# 1. Tailscale. The tag lets this PC reach the RustDesk server and nothing else.
if (-not (Test-Path $ts)) {
  $a = if ($arch -eq 'ARM64') { 'arm64' } else { 'amd64' }
  $msi = "$env:TEMP\tailscale.msi"
  Invoke-WebRequest "https://pkgs.tailscale.com/stable/tailscale-setup-latest-$a.msi" -OutFile $msi -UseBasicParsing
  Start-Process msiexec.exe -ArgumentList "/i `"$msi`" /quiet /norestart" -Wait
}
foreach ($i in 1..20) {
  & $ts up --authkey=$AuthKey --unattended --advertise-tags=tag:remote-support
  if ($LASTEXITCODE -eq 0) { break }; Start-Sleep 3
}
if ($LASTEXITCODE) { throw 'Tailscale sign-in failed.' }

# 2. RustDesk, from its official GitHub release, installed with its service
if (-not (Test-Path $rd)) {
  $a = if ($arch -eq 'ARM64') { 'aarch64' } else { 'x86_64' }
  $rel = Invoke-RestMethod https://api.github.com/repos/rustdesk/rustdesk/releases/latest
  $url = ($rel.assets | Where-Object name -match "-$a\.exe$" | Select-Object -First 1).browser_download_url
  $exe = "$env:TEMP\rustdesk-setup.exe"
  Invoke-WebRequest $url -OutFile $exe -UseBasicParsing
  Start-Process $exe -ArgumentList '--silent-install' -Wait
  foreach ($i in 1..30) { if (Test-Path $rd) { break }; Start-Sleep 2 }
  Start-Sleep 5  # let the service start
}

# 3. Point it at the server. Piping to Out-Null makes PowerShell wait for each call.
& $rd --option custom-rendezvous-server $Server | Out-Null
& $rd --option relay-server $Server | Out-Null
& $rd --option key $Key | Out-Null

$id = (& $rd --get-id | Out-String).Trim()
Write-Host ''
Write-Host "Done. Send your helper this RustDesk ID: $(if ($id) { $id } else { '(shown in the RustDesk window)' })"
Write-Host 'When they connect, click Accept, or read them the one-time password RustDesk shows.'
