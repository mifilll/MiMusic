$ErrorActionPreference = "Stop"
Set-Location $PSScriptRoot

Write-Host "MiMusic Telegram Bot - local setup" -ForegroundColor Cyan
Write-Host "The token stays in this process memory and is not written to a file."

$secureToken = Read-Host "Enter BOT_TOKEN from @BotFather" -AsSecureString
$tokenPointer = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secureToken)
try {
    $env:BOT_TOKEN = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($tokenPointer)
}
finally {
    [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($tokenPointer)
}

$telegramIds = Read-Host "Enter Telegram user ID (digits only; separate multiple IDs with commas)"
if ($telegramIds -notmatch '^[0-9]+(,[0-9]+)*$') {
    throw "Invalid Telegram ID format. Use digits only; separate multiple IDs with commas."
}
$env:ALLOWED_TELEGRAM_USER_IDS = $telegramIds
$env:DATA_DIR = Join-Path $PSScriptRoot "data"

$python = Join-Path $PSScriptRoot ".venv\Scripts\python.exe"
if (-not (Test-Path $python)) {
    Write-Host "Creating Python virtual environment..."
    if (Get-Command pymanager -ErrorAction SilentlyContinue) {
        pymanager exec -V:3.12 -m venv (Join-Path $PSScriptRoot ".venv")
    }
    else {
        py -3.12 -m venv (Join-Path $PSScriptRoot ".venv")
    }
    if ($LASTEXITCODE -ne 0) { throw "Could not create the environment. Install Python 3.12 first." }
}

Write-Host "Installing dependencies..."
& $python -m pip install -r (Join-Path $PSScriptRoot "requirements.txt")
if ($LASTEXITCODE -ne 0) { throw "Dependency installation failed." }

Write-Host "Starting the bot. Press Ctrl+C to stop." -ForegroundColor Green
& $python (Join-Path $PSScriptRoot "bot.py")
