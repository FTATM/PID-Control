param(
    [string]$Version = "",
    [switch]$Build,
    [switch]$Down,
    [switch]$RefreshEnv,
    [switch]$Help
)

$ErrorActionPreference = "Stop"
if ($PSScriptRoot) { Set-Location -LiteralPath $PSScriptRoot }

# ============================================================================
# PID one-command deploy & upgrade (Windows PowerShell 5.1 or newer)
# Needs only: docker-compose.prod.yml, .env.example and deploy.ps1 in one folder
# Same steps as deploy.sh: change both files together.
# Keep this file ASCII only: Windows PowerShell 5.1 misreads other characters.
# ============================================================================
$usage = @'
Usage:
  .\deploy.ps1                     # install, or upgrade to the newest image of APP_VERSION in .env
  .\deploy.ps1 -Version 1.1.0      # pin a release (git tag v1.1.0 = image 1.1.0)
  .\deploy.ps1 -Version latest     # follow master again
  .\deploy.ps1 -Build              # build from source with docker-compose.yml (needs a git checkout)
  .\deploy.ps1 -Down               # prepare everything, then stop the containers
  .\deploy.ps1 -RefreshEnv         # rewrite .env in the layout of .env.example; all values are kept, the old file is backed up
If Windows blocks the script:
  powershell -ExecutionPolicy Bypass -File .\deploy.ps1
'@

# ----------------------------------------------------------------------------
# 1. SETTINGS ($true / $false)
# ----------------------------------------------------------------------------
$DEPLOY_APP_VERSION    = ""      # "" = keep APP_VERSION of .env; set it to write that version on every run (same as -Version)
$AUTO_UP_AFTER_DEPLOY  = $true   # $false (-Down) = docker compose down when the deploy is finished
$AUTO_GENERATE_SECRETS = $true   # Fill an empty DB_PASS with a random value, on a first install only
$SYNC_MISSING_ENV_KEYS = $true   # Add keys that are new in .env.example to an existing .env (values are never changed)
$BUILD_LOCALLY         = $false  # $true (-Build) = build the images here instead of pulling them
$PRUNE_OLD_IMAGES      = $true   # Remove replaced (untagged) PID images; images of other projects are left alone
$READY_TIMEOUT         = 180     # Seconds to wait until the website answers

if ($Help)  { Write-Host $usage; exit 0 }
if ($Build) { $BUILD_LOCALLY = $true }
if ($Down)  { $AUTO_UP_AFTER_DEPLOY = $false }
if ($Version.Trim()) { $DEPLOY_APP_VERSION = $Version.Trim() }

# Pulled images: docker-compose.prod.yml / built from source: docker-compose.yml
$composeFile = if ($BUILD_LOCALLY) { "docker-compose.yml" } else { "docker-compose.prod.yml" }

# ----------------------------------------------------------------------------
# Helpers
# ----------------------------------------------------------------------------
function Write-Info([string]$Text) { Write-Host "==> $Text" -ForegroundColor Cyan }
function Write-Warn([string]$Text) { Write-Host "WARNING: $Text" -ForegroundColor Yellow }
function Stop-Deploy([string]$Text) { Write-Host "ERROR: $Text" -ForegroundColor Red; exit 1 }

$utf8 = New-Object System.Text.UTF8Encoding($false)
$envPath = Join-Path (Get-Location).ProviderPath ".env"
$examplePath = Join-Path (Get-Location).ProviderPath ".env.example"

function New-Secret {
    $bytes = New-Object byte[] 24
    $rng = [System.Security.Cryptography.RandomNumberGenerator]::Create()
    $rng.GetBytes($bytes)
    $rng.Dispose()
    return (($bytes | ForEach-Object { $_.ToString("x2") }) -join "")
}

function Read-EnvLines([string]$Path) { return @([System.IO.File]::ReadAllLines($Path, $utf8)) }

# LF and no BOM, so the same file also works on Linux
function Save-EnvLines([string[]]$Lines) { [System.IO.File]::WriteAllText($envPath, (($Lines -join "`n") + "`n"), $utf8) }

# Removes quotes, or a comment after the value (KEY=value   # note) as docker compose does
function Get-CleanValue([string]$Raw) {
    $value = $Raw.TrimEnd("`r")
    if ($value -match '^"(.*)"$' -or $value -match "^'(.*)'$") { return $Matches[1] }
    return ($value -replace '\s+#.*$', '').TrimEnd()
}

# Value of the last active KEY= line
function Get-EnvValue([string]$Key, [string]$Path = $envPath) {
    $line = Read-EnvLines $Path | Where-Object { $_.StartsWith("$Key=", [System.StringComparison]::Ordinal) } | Select-Object -Last 1
    if (-not $line) { return "" }
    return (Get-CleanValue $line.Substring($Key.Length + 1))
}

# Replaces the active line in place, else the commented one (#KEY=), else appends it
function Set-EnvValue([string]$Key, [string]$Value) {
    $lines = Read-EnvLines $envPath
    $find = ""
    foreach ($candidate in "$Key=", "#$Key=") {
        if (-not $find -and ($lines | Where-Object { $_.StartsWith($candidate, [System.StringComparison]::Ordinal) })) { $find = $candidate }
    }
    if ($find) {
        $lines = @($lines | ForEach-Object { if ($_.StartsWith($find, [System.StringComparison]::Ordinal)) { "$Key=$Value" } else { $_ } })
    } else {
        $lines += "$Key=$Value"
    }
    Save-EnvLines $lines
}

# Keys that got a new name (OLD:NEW); without this an old .env would fall back to the default version
function Rename-OldKeys {
    foreach ($pair in @("IMAGE_TAG:APP_VERSION")) {
        $old, $new = $pair -split ":"
        $lines = Read-EnvLines $envPath
        if (($lines -cmatch "^$old=") -and -not ($lines -cmatch "^$new=")) {
            Write-Info "Renaming $old to $new in .env"
            Save-EnvLines @($lines -creplace "^$old=", "$new=")
        }
    }
}

# Windows PowerShell 5.1 turns stderr of a program into an exception while ErrorActionPreference is Stop
function Invoke-Docker([string[]]$DockerArgs) {
    $previous = $ErrorActionPreference
    $ErrorActionPreference = "Continue"
    try { & docker @DockerArgs | Out-Host } finally { $ErrorActionPreference = $previous }
    return ($LASTEXITCODE -eq 0)
}

function Test-Docker([string[]]$DockerArgs) {
    $previous = $ErrorActionPreference
    $ErrorActionPreference = "Continue"
    try { & docker @DockerArgs 2>$null | Out-Null } finally { $ErrorActionPreference = $previous }
    return ($LASTEXITCODE -eq 0)
}

function Invoke-Compose([string[]]$ComposeArgs) { return (Invoke-Docker (@("compose", "-f", $composeFile) + $ComposeArgs)) }
function Test-Compose([string[]]$ComposeArgs) { return (Test-Docker (@("compose", "-f", $composeFile) + $ComposeArgs)) }

# Images are tagged without the v of the git tag (v1.1.0 -> 1.1.0)
if ($DEPLOY_APP_VERSION -match '^v[0-9]') { $DEPLOY_APP_VERSION = $DEPLOY_APP_VERSION.Substring(1) }
if ($DEPLOY_APP_VERSION -and $DEPLOY_APP_VERSION -notmatch '^[A-Za-z0-9_][A-Za-z0-9_.-]*$') { Stop-Deploy "invalid tag: $DEPLOY_APP_VERSION" }

# ----------------------------------------------------------------------------
# 2. Checks
# ----------------------------------------------------------------------------
if (-not (Get-Command docker -ErrorAction SilentlyContinue)) { Stop-Deploy "Docker is not installed." }
if (-not (Test-Docker @("compose", "version"))) { Stop-Deploy "Docker Compose v2 is not installed (docker compose version)." }
if (-not (Test-Docker @("info"))) { Stop-Deploy "Docker is not running. Start Docker Desktop first." }
if (-not (Test-Path -LiteralPath $composeFile)) { Stop-Deploy "$composeFile not found in $(Get-Location)." }
if ($BUILD_LOCALLY -and -not (Test-Path -LiteralPath "Dockerfile")) {
    Stop-Deploy "-Build needs the source code: git clone https://github.com/FTATM/PID-Control.git first."
}

# ----------------------------------------------------------------------------
# 3. .env (existing values are never overwritten)
# ----------------------------------------------------------------------------
if ($RefreshEnv -and (Test-Path -LiteralPath $envPath)) {
    if (-not (Test-Path -LiteralPath $examplePath)) { Stop-Deploy ".env.example not found in $(Get-Location)." }
    $backupPath = "$envPath.bak-$(Get-Date -Format 'yyyyMMdd-HHmmss')"
    Copy-Item -LiteralPath $envPath -Destination $backupPath
    Rename-OldKeys
    $oldLines = Read-EnvLines $envPath
    Save-EnvLines (Read-EnvLines $examplePath)
    foreach ($line in $oldLines) {
        if ($line -match '^([A-Za-z_][A-Za-z0-9_]*)=(.*)$') { Set-EnvValue $Matches[1] (Get-CleanValue $Matches[2]) }
    }
    Write-Info "Rewrote .env in the layout of .env.example. The old file is $(Split-Path $backupPath -Leaf)"
}

if (-not (Test-Path -LiteralPath $envPath)) {
    if (-not (Test-Path -LiteralPath $examplePath)) { Stop-Deploy "Neither .env nor .env.example found in $(Get-Location)." }
    Write-Info "Creating .env from .env.example"
    Save-EnvLines (Read-EnvLines $examplePath)
} else {
    Write-Info "Using the existing .env"
    Rename-OldKeys
    if ($SYNC_MISSING_ENV_KEYS -and (Test-Path -LiteralPath $examplePath)) {
        $lines = Read-EnvLines $envPath
        $added = @()
        foreach ($line in (Read-EnvLines $examplePath)) {
            if ($line -cnotmatch '^([A-Z_][A-Z0-9_]*)=') { continue }
            $key = $Matches[1]
            if (-not ($lines | Where-Object { $_.StartsWith("$key=", [System.StringComparison]::Ordinal) })) {
                Write-Info "Adding new key to .env: $key"
                $added += $line
            }
        }
        if ($added.Count) { Save-EnvLines ($lines + $added) }
    }
}

if ($DEPLOY_APP_VERSION) {
    Write-Info "Setting APP_VERSION=$DEPLOY_APP_VERSION in .env"
    Set-EnvValue "APP_VERSION" $DEPLOY_APP_VERSION
}

# The password lives inside the database volume, so it must not change once it exists.
# The volume is <project>_pgdata; the project name is the folder name unless COMPOSE_PROJECT_NAME is set.
$ErrorActionPreference = "Continue"
$project = (& docker compose -f $composeFile config 2>$null | Where-Object { "$_".StartsWith("name: ") } | Select-Object -First 1)
$ErrorActionPreference = "Stop"
if ($project) { $project = "$project".Substring(6).Trim() }
elseif ($env:COMPOSE_PROJECT_NAME) { $project = $env:COMPOSE_PROJECT_NAME }
else { $project = (Split-Path (Get-Location).ProviderPath -Leaf).ToLowerInvariant() }
$dbVolume = "${project}_pgdata"
$dbExists = Test-Docker @("volume", "inspect", $dbVolume)

if (-not (Get-EnvValue "DB_PASS")) {
    if ($dbExists) {
        Write-Warn "DB_PASS is empty in .env, so Docker uses the default password postgres. If the database ($dbVolume) was created with another password, put it back in .env and run this again."
    } elseif ($AUTO_GENERATE_SECRETS) {
        Write-Info "Generating a random DB_PASS"
        Set-EnvValue "DB_PASS" (New-Secret)
    } else {
        Stop-Deploy "Set DB_PASS in .env first."
    }
}

$tag = Get-EnvValue "APP_VERSION"; if (-not $tag) { $tag = "latest" }
$port = Get-EnvValue "WEB_PORT"; if (-not $port) { $port = "8080" }

# ----------------------------------------------------------------------------
# 4. Get the images and start
# ----------------------------------------------------------------------------
if ($BUILD_LOCALLY) {
    Write-Info "Building the images from source ($composeFile)"
    if (-not (Invoke-Compose @("build"))) { Stop-Deploy "The build failed. See the messages above." }
} else {
    Write-Info "Pulling the images (APP_VERSION=$tag)"
    if (-not (Invoke-Compose @("pull"))) {
        Stop-Deploy "Could not pull the images. Check that APP_VERSION=$tag exists and, for a private package, that you are logged in: docker login ghcr.io"
    }
}

Write-Info "Starting the containers"
if (-not (Invoke-Compose @("up", "-d", "--no-build", "--remove-orphans"))) {
    Stop-Deploy "Could not start. If a port is already in use, change WEB_PORT, DB_EXPOSE_PORT, MQTT_PORT or MQTT_WS_PORT in .env and run this again."
}

# ----------------------------------------------------------------------------
# 5. Wait for the website (the web container migrates the database before it answers)
# ----------------------------------------------------------------------------
Write-Info "Waiting for the website"
$probe = "exit(@file_get_contents('http://localhost/PID/pages/home.php')===false?1:0);"
$waited = 0
while (-not (Test-Compose @("exec", "-T", "web", "php", "-r", $probe))) {
    $waited += 2
    if ($waited -ge $READY_TIMEOUT) {
        Invoke-Compose @("ps") | Out-Null
        Invoke-Compose @("logs", "--tail", "30", "web") | Out-Null
        Stop-Deploy "The website did not answer within ${READY_TIMEOUT}s. See the log above."
    }
    Start-Sleep -Seconds 2
}

$ErrorActionPreference = "Continue"
$migrateLog = @(& docker compose -f $composeFile logs --no-log-prefix web 2>$null | Where-Object { "$_" -match '^(Running|Done): |^All migrations complete' } | Select-Object -Last 5)
$ErrorActionPreference = "Stop"
$migrateLog | ForEach-Object { Write-Host $_ }

# ----------------------------------------------------------------------------
# 6. Clean up and finish
# ----------------------------------------------------------------------------
if ($PRUNE_OLD_IMAGES) {
    Test-Docker @("image", "prune", "-f", "--filter", "label=org.opencontainers.image.title=PID-Control") | Out-Null
}

if (-not $AUTO_UP_AFTER_DEPLOY) {
    Write-Info "Stopping the containers (-Down). The data is kept."
    if (-not (Invoke-Compose @("down"))) { Stop-Deploy "docker compose down failed." }
    Write-Info "Ready. Start it with: docker compose -f $composeFile up -d --no-build"
    exit 0
}

Invoke-Compose @("ps") | Out-Null
if ($BUILD_LOCALLY) {
    Write-Info "Done: http://localhost:$port/PID/  (built from source)"
} else {
    Write-Info "Done: http://localhost:$port/PID/  (APP_VERSION=$tag)"
}
if (-not (Get-EnvValue "DEVICES_PASSWORD")) {
    Write-Warn "DEVICES_PASSWORD is empty in .env, so the Devices page is read-only. Set it, then run this again."
}
if (-not (Get-EnvValue "MQTT_USER")) {
    Write-Warn "MQTT accepts connections without a password. Set MQTT_USER / MQTT_PASS in .env (and in the ESP32 firmware), then run this again."
}
