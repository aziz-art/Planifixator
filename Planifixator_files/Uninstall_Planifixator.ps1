# Removes Planifixator for the current Windows account. Windows runs it from Settings > Apps > Installed apps.
$ErrorActionPreference = 'SilentlyContinue'
# Dialogs use WScript.Shell Popup with the always-on-top flag, so they never hide behind another window.
$wsh = New-Object -ComObject WScript.Shell
$french = ((Get-UICulture).TwoLetterISOLanguageName -eq 'fr')
function Pick([string]$en, [string]$fr) { if ($french) { return $fr } else { return $en } }
$installRoot = Join-Path $env:LOCALAPPDATA 'Planifixator'
$appDir = Join-Path $installRoot 'App'
$appScript = Join-Path $appDir 'Planifixator.ps1'
$dataDir = Join-Path $env:APPDATA 'Planifixator'

# Stop only the installed Planifixator (exact script path), never other PowerShell windows or this uninstaller.
Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" -ErrorAction SilentlyContinue |
    Where-Object { $_.CommandLine -and $_.ProcessId -ne $PID -and $_.CommandLine.IndexOf($appScript, [StringComparison]::OrdinalIgnoreCase) -ge 0 } |
    ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
Start-Sleep -Milliseconds 600

Remove-ItemProperty -Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run' -Name 'Planifixator' -ErrorAction SilentlyContinue
Remove-Item -LiteralPath (Join-Path $env:APPDATA 'Microsoft\Windows\Start Menu\Programs\Planifixator.lnk') -Force -ErrorAction SilentlyContinue
Remove-Item -LiteralPath (Join-Path ([Environment]::GetFolderPath('Desktop')) 'Planifixator.lnk') -Force -ErrorAction SilentlyContinue
Remove-Item -Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\Planifixator' -Recurse -Force -ErrorAction SilentlyContinue

# Settings and daily statistics are the user's: ask before deleting them.
$deleteData = $false
if (Test-Path -LiteralPath $dataDir) {
    $question = Pick 'Also delete your Planifixator settings and daily statistics?' 'Supprimer aussi vos réglages et statistiques Planifixator ?'
    if ($wsh.Popup($question, 0, 'Planifixator', 4 + 32 + 4096) -eq 6) { $deleteData = $true }
}
Remove-Item -LiteralPath $appDir -Recurse -Force -ErrorAction SilentlyContinue
if ($deleteData) { Remove-Item -LiteralPath $dataDir -Recurse -Force -ErrorAction SilentlyContinue }
if (Test-Path -LiteralPath $installRoot) {
    if (!(Get-ChildItem -LiteralPath $installRoot -Force)) { Remove-Item -LiteralPath $installRoot -Force }
}
[void]$wsh.Popup((Pick 'Planifixator has been removed.' 'Planifixator a été désinstallé.'), 0, 'Planifixator', 0 + 64 + 4096)
