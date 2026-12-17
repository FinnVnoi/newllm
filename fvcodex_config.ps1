[CmdletBinding()]
param(
    [string]$BaseUrl = '',
    [string]$ApiKey = '',
    [string]$Model = '',
    [string]$Effort = '',
    [switch]$FetchModels,
    [string]$ContextWindow = ''
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $MyInvocation.MyCommand.Path
if (-not (Get-Command node -ErrorAction SilentlyContinue)) { throw 'Node.js is required. Install Node.js first.' }

function Read-Default([string]$Label, [string]$Default) {
    $v = Read-Host "$Label [$Default]"
    if ([string]::IsNullOrWhiteSpace($v)) { return $Default }
    return $v.Trim()
}

$existingConfig = Join-Path $env:APPDATA 'oaic-usage\config.json'
$existingBase = 'https://codex.finnvnoi.top'
$existingKey = [Environment]::GetEnvironmentVariable('CODEX_API_KEY', 'User')
try {
    $c = Get-Content -LiteralPath $existingConfig -Raw | ConvertFrom-Json
    if ($c.baseUrl) { $existingBase = [string]$c.baseUrl }
    if (-not $existingKey -and $c.apiKey) { $existingKey = [string]$c.apiKey }
} catch { }

if (-not $BaseUrl) { $BaseUrl = Read-Default 'Base URL' $existingBase }
if (-not $Model) { $Model = Read-Default 'Model' 'gpt-5.6-sol' }
if (-not $Effort) { $Effort = Read-Default 'Reasoning effort' 'xhigh' }
if (-not $FetchModels) {
    $a = Read-Host 'Fetch the model list from the API? [y/N]'
    $FetchModels = [switch]($a -match '^(y|yes|1)$')
}
if ($FetchModels -and -not $ContextWindow) {
    $ContextWindow = (Read-Host 'Context window override [Enter = use the value the endpoint reports, e.g. 128000]').Trim()
}
if ($ContextWindow -and $ContextWindow -notmatch '^[1-9][0-9]*$') { throw 'Context window must be a positive integer.' }
if (-not $ApiKey) {
    $masked = if ($existingKey) { 'existing key' } else { 'empty' }
    $ApiKey = Read-Host "API key [$masked] (Enter keeps existing key)"
    if ([string]::IsNullOrWhiteSpace($ApiKey)) { $ApiKey = [string]$existingKey }
}

# Pass values through the child process environment rather than command-line arguments.
# This command configures the account/native-catalog flow. It does not create or
# modify the custom-endpoint model catalog.
$env:CODEX_BASE_URL = $BaseUrl
$env:OAIC_USAGE_BASE_URL = $BaseUrl
$env:CODEX_API_KEY = $ApiKey
$env:CODEX_MODEL = $Model
$env:CODEX_REASONING_EFFORT = $Effort
$env:CODEX_FETCH_MODELS = if ($FetchModels) { '1' } else { '0' }
$env:CODEX_CONTEXT_WINDOW = if ($FetchModels) { $ContextWindow } else { '' }
Write-Host 'Applying account/native-catalog configuration (not custom-endpoint)...' -ForegroundColor Cyan
& node (Join-Path $root 'fvcodex-patch.js') "--root=$root" '--config' '--account'
exit $LASTEXITCODE
