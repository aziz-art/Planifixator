# Planifixator installer for the current Windows account (no administrator rights).
# Started by Install_Planifixator.bat. It asks two yes/no questions in dialog boxes, unless the answers are given:
#   powershell -ExecutionPolicy Bypass -File Install_Planifixator.ps1 -AutoStart 1 -DesktopIcon 1
param([int]$AutoStart = -1, [int]$DesktopIcon = -1)
$ErrorActionPreference = 'Stop'
$version = '1.3.1'
$source = Split-Path -Parent $MyInvocation.MyCommand.Path
$installDir = Join-Path $env:LOCALAPPDATA 'Planifixator\App'
$startMenu = Join-Path $env:APPDATA 'Microsoft\Windows\Start Menu\Programs'
$desktop = [Environment]::GetFolderPath('Desktop')
$dataDir = Join-Path $env:APPDATA 'Planifixator'
$powerShell = Join-Path $PSHOME 'powershell.exe'
$conhost = Join-Path $env:SystemRoot 'System32\conhost.exe'
$appScript = Join-Path $installDir 'Planifixator.ps1'
$uninstallScript = Join-Path $installDir 'Uninstall_Planifixator.ps1'
$logPath = Join-Path $dataDir 'install.log'

# Dialogs use WScript.Shell Popup with the always-on-top flag, so they never hide behind another window.
$french = ((Get-UICulture).TwoLetterISOLanguageName -eq 'fr')
$wsh = New-Object -ComObject WScript.Shell
function Ask-YesNo([string]$en, [string]$fr) {
    $text = $en
    if ($french) { $text = $fr }
    return ($wsh.Popup($text, 0, 'Planifixator', 4 + 32 + 4096) -ne 7)       # 7 = "No"; anything else counts as yes
}

try {
    if ($AutoStart -lt 0) { $AutoStart = [int](Ask-YesNo 'Start Planifixator automatically when you sign in to Windows?' 'Lancer Planifixator automatiquement à l''ouverture de session Windows ?') }
    if ($DesktopIcon -lt 0) { $DesktopIcon = [int](Ask-YesNo 'Put a Planifixator icon on the desktop?' 'Placer une icône Planifixator sur le Bureau ?') }

    # conhost.exe --headless runs PowerShell with no console window at all (Windows Terminal ignores -WindowStyle Hidden).
    # The app writes this same command itself (Get-StartupCommand in Planifixator.ps1).
    $psArgs = '-NoProfile -ExecutionPolicy Bypass -STA -File "{0}"' -f $appScript
    if (Test-Path -LiteralPath $conhost) {
        $hostExe = $conhost
        $hostArgs = '--headless "{0}" {1}' -f $powerShell, $psArgs
    } else {
        $hostExe = $powerShell
        $hostArgs = '-WindowStyle Hidden ' + $psArgs
    }

    # Upgrade: stop a running copy first so the new files are the ones that run (exact script path only).
    Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" -ErrorAction SilentlyContinue |
        Where-Object { $_.CommandLine -and $_.ProcessId -ne $PID -and $_.CommandLine.IndexOf($appScript, [StringComparison]::OrdinalIgnoreCase) -ge 0 } |
        ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }

    New-Item -ItemType Directory -Path $installDir -Force | Out-Null
    New-Item -ItemType Directory -Path $dataDir -Force | Out-Null
    $files = @('Planifixator.ps1', 'settings.default.json', 'profiles.json', 'templates.json', 'planifixator_poses.png', 'planifixator.ico', 'Uninstall_Planifixator.ps1')
    foreach ($name in $files) {
        $src = Join-Path $source $name
        if (!(Test-Path -LiteralPath $src)) { throw "Missing setup file: $name" }
        Copy-Item -LiteralPath $src -Destination (Join-Path $installDir $name) -Force
    }
    # Files that older versions installed and that are not needed any more.
    foreach ($old in @('README.md', 'WEBSITE_COPY_EN_FR.md', 'planifixator_mascot.png')) {
        Remove-Item -LiteralPath (Join-Path $installDir $old) -Force -ErrorAction SilentlyContinue
    }

    # Start with Windows (only if the user said yes).
    $runKey = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'
    if (!(Test-Path $runKey)) { New-Item -Path $runKey -Force | Out-Null }
    if ($AutoStart -ne 0) {
        New-ItemProperty -Path $runKey -Name 'Planifixator' -Value ('"{0}" {1}' -f $hostExe, $hostArgs) -PropertyType String -Force | Out-Null
    } else {
        Remove-ItemProperty -Path $runKey -Name 'Planifixator' -ErrorAction SilentlyContinue
    }

    # Remember the choice so the app does not switch startup back on by itself.
    $settingsPath = Join-Path $dataDir 'settings.json'
    $settings = $null
    if (Test-Path -LiteralPath $settingsPath) {
        try { $settings = Get-Content -LiteralPath $settingsPath -Raw -Encoding UTF8 | ConvertFrom-Json } catch { }
    }
    if (!$settings) { $settings = [pscustomobject]@{} }
    $startFlag = ($AutoStart -ne 0)
    if ($null -eq $settings.PSObject.Properties['StartWithWindows']) {
        $settings | Add-Member -NotePropertyName 'StartWithWindows' -NotePropertyValue $startFlag
    } else {
        $settings.StartWithWindows = $startFlag
    }
    $settings | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath $settingsPath -Encoding UTF8

    # Shortcuts start the app through the same hidden launcher and show the Planifixator icon.
    function New-AppShortcut([string]$Path) {
        $shell = New-Object -ComObject WScript.Shell
        $link = $shell.CreateShortcut($Path)
        $link.TargetPath = $hostExe
        $link.Arguments = $hostArgs + ' -ShowWindow'
        $link.WorkingDirectory = $installDir
        $link.WindowStyle = 7
        $link.Description = 'Planifixator focus and movement-break timer'
        $link.IconLocation = (Join-Path $installDir 'planifixator.ico') + ',0'
        $link.Save()
    }
    New-Item -ItemType Directory -Path $startMenu -Force | Out-Null
    $shortcutPath = Join-Path $startMenu 'Planifixator.lnk'
    New-AppShortcut $shortcutPath
    $desktopShortcut = Join-Path $desktop 'Planifixator.lnk'
    if ($DesktopIcon -ne 0) { New-AppShortcut $desktopShortcut }
    else { Remove-Item -LiteralPath $desktopShortcut -Force -ErrorAction SilentlyContinue }

    # Windows Settings > Apps > Installed apps: lets the user uninstall Planifixator from there.
    $uninstallKey = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\Planifixator'
    New-Item -Path $uninstallKey -Force | Out-Null
    $uninstallCommand = '"{0}" {1}' -f $hostExe, $hostArgs.Replace($appScript, $uninstallScript)
    Set-ItemProperty -Path $uninstallKey -Name 'DisplayName' -Value 'Planifixator'
    Set-ItemProperty -Path $uninstallKey -Name 'DisplayVersion' -Value $version
    Set-ItemProperty -Path $uninstallKey -Name 'Publisher' -Value 'Planifixator'
    Set-ItemProperty -Path $uninstallKey -Name 'DisplayIcon' -Value (Join-Path $installDir 'planifixator.ico')
    Set-ItemProperty -Path $uninstallKey -Name 'InstallLocation' -Value $installDir
    Set-ItemProperty -Path $uninstallKey -Name 'InstallDate' -Value (Get-Date -Format 'yyyyMMdd')
    Set-ItemProperty -Path $uninstallKey -Name 'UninstallString' -Value $uninstallCommand
    New-ItemProperty -Path $uninstallKey -Name 'NoModify' -Value 1 -PropertyType DWord -Force | Out-Null
    New-ItemProperty -Path $uninstallKey -Name 'NoRepair' -Value 1 -PropertyType DWord -Force | Out-Null

    # Open the Start menu shortcut through Explorer, exactly like a double-click. The app is then fully independent of this script.
    try { Start-Process -FilePath 'explorer.exe' -ArgumentList ('"{0}"' -f $shortcutPath) } catch { }

    # Wait up to 12 seconds for the app to come up (it holds a named mutex while running).
    $started = $false
    for ($i = 0; $i -lt 24 -and !$started; $i++) {
        Start-Sleep -Milliseconds 500
        $existing = $null
        if ([System.Threading.Mutex]::TryOpenExisting('Local\Planifixator.SingleInstance', [ref]$existing)) { $existing.Dispose(); $started = $true }
    }
    if (!$started) {
        # The hidden launcher did not start it: fall back to a plain PowerShell launch so the app still opens.
        try { Start-Process -FilePath $powerShell -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-STA', '-WindowStyle', 'Hidden', '-File', "`"$appScript`"", '-ShowWindow') } catch { }
    }
    exit 0
} catch {
    try {
        New-Item -ItemType Directory -Path $dataDir -Force | Out-Null
        ('{0:s}  {1}{2}{3}' -f (Get-Date), $_.Exception.Message, [Environment]::NewLine, $_.ScriptStackTrace) | Set-Content -LiteralPath $logPath -Encoding UTF8
    } catch { }
    $failure = "Planifixator could not be installed.`n`nDetails: $logPath"
    if ($french) { $failure = "Planifixator n'a pas pu être installé.`n`nDétails : $logPath" }
    try { [void]$wsh.Popup($failure, 0, 'Planifixator', 16 + 4096) } catch { }
    exit 1
}
