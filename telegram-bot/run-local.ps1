$ErrorActionPreference = "Stop"
Set-Location $PSScriptRoot

Write-Host "MiMusic Telegram Bot — локальный запуск" -ForegroundColor Cyan
Write-Host "Токен будет храниться только в памяти текущего процесса и не записывается в файл."

$secureToken = Read-Host "Вставь BOT_TOKEN от @BotFather" -AsSecureString
$tokenPointer = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secureToken)
try {
    $env:BOT_TOKEN = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($tokenPointer)
}
finally {
    [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($tokenPointer)
}

$telegramIds = Read-Host "Твой Telegram user ID (только цифры; несколько ID через запятую)"
if ($telegramIds -notmatch '^\d+(,\d+)*$') {
    throw "Неверный формат Telegram ID. Используй только цифры, несколько ID разделяй запятыми."
}
$env:ALLOWED_TELEGRAM_USER_IDS = $telegramIds
$env:DATA_DIR = Join-Path $PSScriptRoot "data"

$python = Join-Path $PSScriptRoot ".venv\Scripts\python.exe"
if (-not (Test-Path $python)) {
    Write-Host "Создаю виртуальное окружение..."
    py -3.12 -m venv (Join-Path $PSScriptRoot ".venv")
    if ($LASTEXITCODE -ne 0) { throw "Не удалось создать окружение. Установи Python 3.12." }
}

Write-Host "Проверяю и устанавливаю зависимости..."
& $python -m pip install -r (Join-Path $PSScriptRoot "requirements.txt")
if ($LASTEXITCODE -ne 0) { throw "Не удалось установить зависимости." }

Write-Host "Запускаю бота. Для остановки нажми Ctrl+C." -ForegroundColor Green
& $python (Join-Path $PSScriptRoot "bot.py")
