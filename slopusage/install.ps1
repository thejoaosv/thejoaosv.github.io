# Installs the SlopUsage tool on Windows and starts it, so this PC's stats show on the user's Mac:
#   irm https://thejoaosv.github.io/slopusage/install.ps1 | iex
# It updates itself. To remove it:
#   & ([scriptblock]::Create((irm https://thejoaosv.github.io/slopusage/install.ps1))) -Uninstall
# Plain ASCII, because Windows PowerShell 5 misreads anything else from the web.
param([switch]$Uninstall, [string]$Allow = "")

$ErrorActionPreference = "Stop"
$ProgressPreference = "SilentlyContinue" # Windows PowerShell 5 downloads many times slower with its progress bar.
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12

$folder = Join-Path $env:LOCALAPPDATA "Programs\SlopUsage"
$tool = Join-Path $folder "slopusage.exe"
$runKey = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Run"

function Stop-Tool {
    Get-Process slopusage -ErrorAction SilentlyContinue | Where-Object { $_.Path -eq $tool } | Stop-Process -Force
    Start-Sleep -Milliseconds 500
}

if ($Uninstall) {
    Stop-Tool
    Remove-ItemProperty $runKey -Name SlopUsage -ErrorAction SilentlyContinue
    Remove-Item $folder, "$env:LOCALAPPDATA\SlopUsage" -Recurse -Force -ErrorAction SilentlyContinue
    Write-Host "SlopUsage is removed from this PC."
    return
}

if ($Allow -notmatch '^[A-Za-z0-9@._+-]*$') { throw "'$Allow' isn't a Tailscale login." }
if (-not [Environment]::Is64BitOperatingSystem) { throw "SlopUsage needs 64-bit Windows." }
if (-not (Test-Path "$env:ProgramFiles\Tailscale\tailscale.exe")) {
    throw "This PC needs Tailscale. Install it from https://tailscale.com/download, sign in, and try again."
}

# SLOPUSAGE_DOWNLOAD_URL tries a build that isn't released. Windows on ARM runs this version too.
$from = if ($env:SLOPUSAGE_DOWNLOAD_URL) { $env:SLOPUSAGE_DOWNLOAD_URL } else { "https://github.com/thejoaosv/slopusage/releases/latest/download" }
$file = "slopusage-windows-x86_64.zip"
$temp = Join-Path ([IO.Path]::GetTempPath()) ("slopusage-" + [Guid]::NewGuid())
New-Item -ItemType Directory $temp | Out-Null
try {
    Write-Host "Downloading SlopUsage..."
    Invoke-WebRequest "$from/$file" -OutFile "$temp\$file" -UseBasicParsing
    Invoke-WebRequest "$from/$file.sha256" -OutFile "$temp\$file.sha256" -UseBasicParsing
    $expected = ((Get-Content "$temp\$file.sha256" -Raw).Trim() -split '\s+')[0]
    if ((Get-FileHash "$temp\$file" -Algorithm SHA256).Hash -ne $expected) { throw "The download is damaged. Try again." }
    Expand-Archive "$temp\$file" -DestinationPath "$temp\new"
    Stop-Tool
    Remove-Item $folder -Recurse -Force -ErrorAction SilentlyContinue
    New-Item -ItemType Directory (Split-Path $folder) -Force | Out-Null
    Move-Item "$temp\new" $folder
} finally {
    Remove-Item $temp -Recurse -Force -ErrorAction SilentlyContinue
}

# conhost runs it without a window. It needs no firewall rule: Tailscale's own lets in what reaches its address.
$arguments = "--headless `"$tool`" serve" + $(if ($Allow) { " --allow $Allow" })
if (-not (Test-Path $runKey)) { New-Item $runKey | Out-Null }
Set-ItemProperty $runKey -Name SlopUsage -Value "conhost.exe $arguments"
Start-Process conhost.exe -ArgumentList $arguments -WindowStyle Hidden

# It answers within a few seconds of starting. Windows PowerShell 5 would turn its error output into an exception.
$ErrorActionPreference = "Continue"
foreach ($try in 1..10) {
    Start-Sleep -Seconds 1
    $answer = & $tool status 2>$null
    if ($LASTEXITCODE -eq 0) { Write-Host $answer; return }
}
& $tool status
