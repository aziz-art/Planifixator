param([switch]$ShowWindow)

# Planifixator - configurable Windows 11 focus and movement-break timer.
# Built with Windows PowerShell 5.1 + Windows Forms; no third-party packages.
# Client Edition 1.3.1

$ErrorActionPreference = 'Stop'

# Single instance: a second launch asks the running copy to show its window, then exits.
$script:InstanceMutex = New-Object System.Threading.Mutex($false, 'Local\Planifixator.SingleInstance')
$script:ShowSignal = New-Object System.Threading.EventWaitHandle($false, [System.Threading.EventResetMode]::AutoReset, 'Local\Planifixator.ShowWindow')
$script:IsPrimary = $false
try { $script:IsPrimary = $script:InstanceMutex.WaitOne(0) }
catch [System.Threading.AbandonedMutexException] { $script:IsPrimary = $true }
if (!$script:IsPrimary) {
    if ($ShowWindow) { [void]$script:ShowSignal.Set() }
    exit 0
}

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
[System.Windows.Forms.Application]::EnableVisualStyles()

$script:AppDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$script:DataDir = Join-Path $env:APPDATA 'Planifixator'
$script:SettingsFile = Join-Path $script:DataDir 'settings.json'
$script:StatsFile = Join-Path $script:DataDir 'daily-stats.json'
$script:Settings = $null
$script:Profiles = @()
$script:Themes = @()
$script:Theme = $null
$script:Stats = $null
$script:Mode = 'FOCUS'
$script:Remaining = 50 * 60
$script:Paused = $false
$script:ShowAtStartup = $true
$script:Exiting = $false
$script:MainForm = $null
$script:ReminderForm = $null
$script:ReminderImage = $null
$script:MascotCache = $null
$script:AllowReminderClose = $false
$script:Tray = $null
$script:Icons = @{}
$script:Clock = $null
$script:ReminderLayout = 'Both'
$script:ReminderMessage = ''
$script:RemHover = $false
$script:RemPressed = $false
$script:Hover = ''
$script:Pressed = ''
$script:PaintErrorLogged = $false
$script:FontCache = @{}
$script:StringFormats = @{}
$script:MessageIndex = -1
$script:CurrentLongBreak = $false
$script:SettingsForm = $null
$script:SettingsUi = @{}
$script:PoseFrames = $null
$script:MeasureG = $null
$script:SetTab = 0
$script:SetValues = @{}
$script:SetHover = ''
$script:SetPressed = ''
$script:SetLayout = $null
$script:SetLayoutKey = ''
$script:SetOriginal = $null
$script:SetFont = $null
$script:SetFontPx = 0
$script:SettingsSaved = $false
$script:SetPaintErrorLogged = $false
$script:SecondsSinceSave = 0
$script:ErrorShown = $false

function Get-Color([string]$Hex) { return [System.Drawing.ColorTranslator]::FromHtml($Hex) }

function Get-DefaultSettings {
    return (Get-Content -LiteralPath (Join-Path $script:AppDir 'settings.default.json') -Raw -Encoding UTF8 | ConvertFrom-Json)
}

function Read-Json([string]$Path, $Fallback) {
    if (Test-Path -LiteralPath $Path) {
        try { return (Get-Content -LiteralPath $Path -Raw -Encoding UTF8 | ConvertFrom-Json) }
        catch {
            $backup = "$Path.invalid-$(Get-Date -Format yyyyMMdd-HHmmss)"
            Copy-Item -LiteralPath $Path -Destination $backup -ErrorAction SilentlyContinue
        }
    }
    return $Fallback
}

# Windows PowerShell 5.1 returns a JSON array as ONE object, so piping it finds a single "item" that is
# really the whole list. This flattens it into a normal list (also fine on newer PowerShell).
function Read-JsonList([string]$Path) {
    $parsed = Get-Content -LiteralPath $Path -Raw -Encoding UTF8 | ConvertFrom-Json
    $items = foreach ($entry in @($parsed)) { foreach ($inner in $entry) { $inner } }
    return @($items)
}

# Saves details of an error (with the script line) to %APPDATA%\Planifixator\error.log
function Write-ErrorLog([string]$Where, [string]$Message, [string]$Trace) {
    try {
        if (!(Test-Path $script:DataDir)) { New-Item -ItemType Directory -Path $script:DataDir -Force | Out-Null }
        $text = "{0}  [{1}]`r`n{2}`r`n{3}`r`n`r`n" -f (Get-Date -Format 's'), $Where, $Message, $Trace
        Add-Content -LiteralPath (Join-Path $script:DataDir 'error.log') -Value $text -Encoding UTF8
    } catch { }
}

function Save-Settings {
    if (!(Test-Path $script:DataDir)) { New-Item -ItemType Directory -Path $script:DataDir -Force | Out-Null }
    $script:Settings | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath $script:SettingsFile -Encoding UTF8
}

function Load-Stats {
    $today = (Get-Date).ToString('yyyy-MM-dd')
    $fallback = [pscustomobject]@{ Date = $today; FocusSeconds = 0; BreakSeconds = 0; CompletedSessions = 0 }
    $data = Read-Json $script:StatsFile $fallback
    if ($data.Date -ne $today) { return $fallback }
    return $data
}

function Save-Stats {
    if (!$script:Stats) { return }
    if (!(Test-Path $script:DataDir)) { New-Item -ItemType Directory -Path $script:DataDir -Force | Out-Null }
    $script:Stats | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $script:StatsFile -Encoding UTF8
}

function Select-Theme {
    $selected = @($script:Themes | Where-Object { $_.Name -eq $script:Settings.Theme }) | Select-Object -First 1
    if (!$selected) { $selected = @($script:Themes | Where-Object { $_.Name -eq 'Gym Red' }) | Select-Object -First 1 }
    return $selected
}

# Command used to start the app with Windows. conhost.exe --headless runs PowerShell with no console window
# at all. (Windows Terminal, the Windows 11 default, ignores -WindowStyle Hidden and would keep a terminal open.)
function Get-StartupCommand {
    $psExe = Join-Path $PSHOME 'powershell.exe'
    $path = Join-Path $script:AppDir 'Planifixator.ps1'
    $conhost = Join-Path $env:SystemRoot 'System32\conhost.exe'
    if (Test-Path -LiteralPath $conhost) {
        return ('"{0}" --headless "{1}" -NoProfile -ExecutionPolicy Bypass -STA -File "{2}"' -f $conhost, $psExe, $path)
    }
    return ('"{0}" -NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File "{1}"' -f $psExe, $path)
}

# The mascot icon at a given size, loaded once and reused by every window and the tray icon.
function Get-AppIcon([int]$Size = 48) {
    if (!$script:Icons.ContainsKey($Size)) {
        $script:Icons[$Size] = $null
        $iconPath = Join-Path $script:AppDir 'planifixator.ico'
        if (Test-Path -LiteralPath $iconPath) {
            try { $script:Icons[$Size] = New-Object System.Drawing.Icon($iconPath, $Size, $Size) } catch { }
        }
    }
    return $script:Icons[$Size]
}

function Set-Startup([bool]$Enabled) {
    $key = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'
    if (!(Test-Path $key)) { New-Item -Path $key -Force | Out-Null }
    if ($Enabled) {
        Set-ItemProperty -Path $key -Name 'Planifixator' -Value (Get-StartupCommand)
    } else {
        Remove-ItemProperty -Path $key -Name 'Planifixator' -ErrorAction SilentlyContinue
    }
}

function Format-Remaining([int]$Seconds) {
    if ($Seconds -lt 0) { $Seconds = 0 }
    $m = [math]::Floor($Seconds / 60)
    $s = $Seconds % 60
    if ($script:Settings.ShowSeconds) { return ('{0:00}:{1:00}' -f $m, $s) }
    return ('{0:00} min' -f $m)
}

# =====================================================================================
#  Modern UI toolkit. The dashboard and the break reminder are drawn with GDI+.
#  All sizes are pixels derived from the window size, so text and layout scale with the
#  screen. "Text size" in Settings multiplies the text on top of that.
# =====================================================================================

function Get-TextScale {
    $percent = 100
    try { $percent = [int]$script:Settings.TextScale } catch { }
    return [math]::Max(0.8, [math]::Min(1.6, $percent / 100.0))
}

# Stops flicker when a window is redrawn.
function Set-DoubleBuffered($Control) {
    try {
        $flags = [System.Reflection.BindingFlags]'Instance,NonPublic'
        [System.Windows.Forms.Control].GetProperty('DoubleBuffered', $flags).SetValue($Control, $true, $null)
    } catch { }
}

function Get-FontCached([string]$Family, [double]$Pixels, [bool]$Bold = $false) {
    $px = [math]::Max(8.0, [math]::Round($Pixels))
    $key = "$Family|$px|$Bold"
    if (!$script:FontCache.ContainsKey($key)) {
        $style = [System.Drawing.FontStyle]::Regular
        if ($Bold) { $style = [System.Drawing.FontStyle]::Bold }
        $script:FontCache[$key] = New-Object System.Drawing.Font($Family, [single]$px, $style, [System.Drawing.GraphicsUnit]::Pixel)
    }
    return $script:FontCache[$key]
}

function Clear-FontCache {
    foreach ($font in @($script:FontCache.Values)) { $font.Dispose() }
    $script:FontCache.Clear()
}

function Get-StringFormat([string]$Align = 'Center', [bool]$Wrap = $false) {
    $key = "$Align|$Wrap"
    if (!$script:StringFormats.ContainsKey($key)) {
        $sf = New-Object System.Drawing.StringFormat
        $sf.LineAlignment = [System.Drawing.StringAlignment]::Center
        if ($Align -eq 'Left') { $sf.Alignment = [System.Drawing.StringAlignment]::Near }
        elseif ($Align -eq 'Right') { $sf.Alignment = [System.Drawing.StringAlignment]::Far }
        else { $sf.Alignment = [System.Drawing.StringAlignment]::Center }
        $sf.Trimming = [System.Drawing.StringTrimming]::EllipsisCharacter
        if (!$Wrap) { $sf.FormatFlags = [System.Drawing.StringFormatFlags]::NoWrap }
        $script:StringFormats[$key] = $sf
    }
    return $script:StringFormats[$key]
}

function Get-Alpha($Color, [int]$Alpha) { return [System.Drawing.Color]::FromArgb($Alpha, $Color) }

function Blend-Color($From, $To, [double]$Amount) {
    $red = [int][math]::Round($From.R + ($To.R - $From.R) * $Amount)
    $green = [int][math]::Round($From.G + ($To.G - $From.G) * $Amount)
    $blue = [int][math]::Round($From.B + ($To.B - $From.B) * $Amount)
    return [System.Drawing.Color]::FromArgb($red, $green, $blue)
}

function Get-Luminance($Color) {
    $weights = @(0.2126, 0.7152, 0.0722)
    $channels = @([double]$Color.R, [double]$Color.G, [double]$Color.B)
    $total = 0.0
    for ($i = 0; $i -lt 3; $i++) {
        $v = $channels[$i] / 255.0
        if ($v -le 0.03928) { $v = $v / 12.92 } else { $v = [math]::Pow(($v + 0.055) / 1.055, 2.4) }
        $total += $weights[$i] * $v
    }
    return $total
}

# Picks whichever of two colors is easier to read on the given background.
function Get-ReadableOn($Background, $LightColor, $DarkColor) {
    $lb = Get-Luminance $Background
    $ll = Get-Luminance $LightColor
    $ld = Get-Luminance $DarkColor
    $contrastLight = ([math]::Max($lb, $ll) + 0.05) / ([math]::Min($lb, $ll) + 0.05)
    $contrastDark = ([math]::Max($lb, $ld) + 0.05) / ([math]::Min($lb, $ld) + 0.05)
    if ($contrastLight -ge $contrastDark) { return $LightColor }
    return $DarkColor
}

# All colors used by the drawing code, derived from the selected theme.
function Get-Palette {
    $t = $script:Theme
    $bg = Get-Color $t.Background
    $surface = Get-Color $t.Surface
    $accent = Get-Color $t.Accent
    $accent2 = Get-Color $t.Accent2
    $text = Get-Color $t.Text
    $muted = Get-Color $t.Muted
    return @{
        Bg = $bg; Surface = $surface; Accent = $accent; Accent2 = $accent2; Text = $text; Muted = $muted
        BgGlow = (Blend-Color $bg $accent 0.20)
        CardTop = (Blend-Color $surface $text 0.08)
        Border = (Get-Alpha $text 38)
        Track = (Blend-Color $surface $text 0.18)
        Button = (Blend-Color $surface $text 0.11)
        ButtonHover = (Blend-Color $surface $text 0.20)
        OnAccent = (Get-ReadableOn (Blend-Color $accent $accent2 0.5) $text $bg)
    }
}

function New-Box([double]$X, [double]$Y, [double]$W, [double]$H) {
    return [pscustomobject]@{ X = $X; Y = $Y; W = $W; H = $H }
}

function Test-InBox($Box, [double]$X, [double]$Y) {
    return ($X -ge $Box.X -and $X -le ($Box.X + $Box.W) -and $Y -ge $Box.Y -and $Y -le ($Box.Y + $Box.H))
}

function New-RoundedPath([double]$X, [double]$Y, [double]$W, [double]$H, [double]$Radius) {
    $path = New-Object System.Drawing.Drawing2D.GraphicsPath
    $d = [single][math]::Max(1.0, [math]::Min($Radius * 2.0, [math]::Min($W, $H)))
    $left = [single]$X
    $top = [single]$Y
    $right = [single]($X + $W - $d)
    $bottom = [single]($Y + $H - $d)
    $path.AddArc($left, $top, $d, $d, [single]180, [single]90)
    $path.AddArc($right, $top, $d, $d, [single]270, [single]90)
    $path.AddArc($right, $bottom, $d, $d, [single]0, [single]90)
    $path.AddArc($left, $bottom, $d, $d, [single]90, [single]90)
    $path.CloseFigure()
    return $path
}

function Fill-Rounded($g, $Color, [double]$X, [double]$Y, [double]$W, [double]$H, [double]$Radius) {
    $brush = New-Object System.Drawing.SolidBrush($Color)
    $path = New-RoundedPath $X $Y $W $H $Radius
    try { $g.FillPath($brush, $path) } finally { $path.Dispose(); $brush.Dispose() }
}

function Fill-RoundedGradient($g, $Color1, $Color2, [double]$Angle, [double]$X, [double]$Y, [double]$W, [double]$H, [double]$Radius) {
    $rect = New-Object System.Drawing.RectangleF([single]$X, [single]$Y, [single][math]::Max(1.0, $W), [single][math]::Max(1.0, $H))
    $brush = New-Object System.Drawing.Drawing2D.LinearGradientBrush($rect, $Color1, $Color2, [single]$Angle)
    $path = New-RoundedPath $X $Y $W $H $Radius
    try { $g.FillPath($brush, $path) } finally { $path.Dispose(); $brush.Dispose() }
}

function Stroke-Rounded($g, $Color, [double]$Width, [double]$X, [double]$Y, [double]$W, [double]$H, [double]$Radius) {
    $pen = New-Object System.Drawing.Pen($Color, [single]$Width)
    $path = New-RoundedPath $X $Y $W $H $Radius
    try { $g.DrawPath($pen, $path) } finally { $path.Dispose(); $pen.Dispose() }
}

function Draw-Text($g, [string]$Text, $Font, $Color, [double]$X, [double]$Y, [double]$W, [double]$H, [string]$Align = 'Center', [bool]$Wrap = $false) {
    $brush = New-Object System.Drawing.SolidBrush($Color)
    $rect = New-Object System.Drawing.RectangleF([single]$X, [single]$Y, [single][math]::Max(1.0, $W), [single][math]::Max(1.0, $H))
    try { $g.DrawString($Text, $Font, $brush, $rect, (Get-StringFormat $Align $Wrap)) } finally { $brush.Dispose() }
}

function Draw-Button($g, $Palette, [string]$Text, $Box, [bool]$Primary, [bool]$Hover, [bool]$Pressed, [double]$FontPx) {
    $x = [double]$Box.X
    $y = [double]$Box.Y
    $w = [double]$Box.W
    $h = [double]$Box.H
    if ($Pressed) { $y = $y + $h * 0.03 }
    $radius = $h / 2
    if ($Primary) {
        $c1 = $Palette.Accent
        $c2 = $Palette.Accent2
        if ($Hover) { $c1 = Blend-Color $c1 $Palette.Text 0.14; $c2 = Blend-Color $c2 $Palette.Text 0.14 }
        if ($Pressed) { $c1 = Blend-Color $c1 $Palette.Bg 0.18; $c2 = Blend-Color $c2 $Palette.Bg 0.18 }
        Fill-RoundedGradient $g $c1 $c2 0 $x $y $w $h $radius
        $textColor = $Palette.OnAccent
    } else {
        $fill = $Palette.Button
        if ($Hover) { $fill = $Palette.ButtonHover }
        if ($Pressed) { $fill = Blend-Color $fill $Palette.Bg 0.25 }
        Fill-Rounded $g $fill $x $y $w $h $radius
        Stroke-Rounded $g $Palette.Border 1 $x $y $w $h $radius
        $textColor = $Palette.Text
    }
    $font = Get-FontCached 'Segoe UI' $FontPx $true
    Draw-Text $g $Text $font $textColor $x $y $w $h 'Center'
}

# Coach, the muscle-man mascot. planifixator_poses.png is a strip of square pictures (one per pose); they are cut out
# once and reused. 0 = standing proud (default), 1 to 3 = flexing (three variants), 4 = paused (washed out, with Z's).
function Get-PoseBitmap([int]$Index) {
    if ($null -eq $script:PoseFrames) {
        $script:PoseFrames = @()
        $stripPath = Join-Path $script:AppDir 'planifixator_poses.png'
        if (Test-Path -LiteralPath $stripPath) {
            $stream = $null; $strip = $null
            try {
                $stream = [System.IO.File]::OpenRead($stripPath)
                $strip = [System.Drawing.Image]::FromStream($stream)
                $side = [int]$strip.Height
                $count = [int][math]::Floor($strip.Width / $side)
                $frames = @()
                for ($i = 0; $i -lt $count; $i++) {
                    $frame = New-Object System.Drawing.Bitmap($side, $side)
                    $fg = [System.Drawing.Graphics]::FromImage($frame)
                    try {
                        $fg.DrawImage($strip, (New-Object System.Drawing.Rectangle(0, 0, $side, $side)), (New-Object System.Drawing.Rectangle(($i * $side), 0, $side, $side)), [System.Drawing.GraphicsUnit]::Pixel)
                    } finally { $fg.Dispose() }
                    $frames += $frame
                }
                $script:PoseFrames = $frames
            } catch { $script:PoseFrames = @() }
            finally {
                if ($strip) { $strip.Dispose() }
                if ($stream) { $stream.Dispose() }
            }
        }
    }
    if ($script:PoseFrames.Count -eq 0) { return $null }
    return $script:PoseFrames[[math]::Max(0, $Index) % $script:PoseFrames.Count]
}

# Which picture of Coach to show: napping while paused, flexing and swaying during a break, standing proud otherwise.
function Get-MascotPose {
    if ($script:Paused) { return 4 }
    if ($script:Mode -eq 'BREAK') {
        $step = [int][math]::Floor([double]$script:Stats.BreakSeconds / 2)
        return (1 + ($step % 3))
    }
    return 0
}

# A little line of encouragement for the dashboard. It changes every five minutes, never every second.
$script:FocusLines = @(
    'Stay focused. Coach is guarding your time.',
    'Nice rhythm. Your next movement break is on its way.',
    'One thing at a time. You''ve got this.',
    'Shoulders down, jaw loose, eyes on the prize.',
    'Coach is cheering for you, very quietly.',
    'Deep work in progress. Do not disturb the wizard.')
$script:BreakLines = @(
    'Move a little, rest your eyes, and let your mind reset.',
    'Coach is flexing. Show me your best pose!',
    'Hydrate, wiggle, repeat.',
    'Your brain is rebooting. Please wait... and stretch.')
function Get-FunLine {
    if ($script:Paused) { return 'Shh... Coach is napping. Press Space to wake Coach up.' }
    $lines = $script:FocusLines
    if ($script:Mode -eq 'BREAK') { $lines = $script:BreakLines }
    $stage = [int][math]::Floor([double]$script:Remaining / 300)
    $index = ($stage + [int]$script:Stats.CompletedSessions) % $lines.Count
    return [string]$lines[$index]
}

# Draws Coach (or the single logo image, or a plain stopwatch if no picture file is found).
function Draw-Logo($g, [double]$X, [double]$Y, [double]$Size, $Palette, [int]$Pose = 0) {
    $image = Get-PoseBitmap $Pose
    if (!$image) { $image = Get-MascotBitmap }
    if ($image) {
        $ratio = [double]$image.Width / [double]$image.Height
        $w = $Size
        $h = $Size
        if ($ratio -gt 1) { $h = $Size / $ratio } else { $w = $Size * $ratio }
        $dest = New-Object System.Drawing.RectangleF([single]($X + ($Size - $w) / 2), [single]($Y + ($Size - $h) / 2), [single]$w, [single]$h)
        $g.DrawImage($image, $dest)
        return
    }
    $body = New-Object System.Drawing.SolidBrush($Palette.Accent)
    $face = New-Object System.Drawing.SolidBrush($Palette.Text)
    try {
        Fill-Rounded $g $Palette.Accent ($X + $Size * 0.41) ($Y + $Size * 0.04) ($Size * 0.18) ($Size * 0.12) ($Size * 0.04)
        $g.FillEllipse($body, [single]($X + $Size * 0.08), [single]($Y + $Size * 0.14), [single]($Size * 0.84), [single]($Size * 0.84))
        $g.FillEllipse($face, [single]($X + $Size * 0.18), [single]($Y + $Size * 0.24), [single]($Size * 0.64), [single]($Size * 0.64))
    } finally { $body.Dispose(); $face.Dispose() }
}

# Returns a copy of $Source that fits inside MaxWidth x MaxHeight (never enlarges it).
function Get-ScaledBitmap($Source, [int]$MaxWidth, [int]$MaxHeight) {
    $ratio = [math]::Min([double]$MaxWidth / $Source.Width, [double]$MaxHeight / $Source.Height)
    if ($ratio -gt 1) { $ratio = 1.0 }
    $w = [math]::Max(1, [int][math]::Round($Source.Width * $ratio))
    $h = [math]::Max(1, [int][math]::Round($Source.Height * $ratio))
    $bitmap = New-Object System.Drawing.Bitmap($w, $h)
    $g = [System.Drawing.Graphics]::FromImage($bitmap)
    try {
        $g.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
        $g.DrawImage($Source, 0, 0, $w, $h)
    } finally { $g.Dispose() }
    return $bitmap
}

# The single logo image (planifixator_mascot.png): used when there is no pose strip, e.g. if you replace it with your own logo.
function Get-MascotBitmap {
    if ($script:MascotCache) { return $script:MascotCache }
    $imagePath = Join-Path $script:AppDir 'planifixator_mascot.png'
    if (!(Test-Path -LiteralPath $imagePath)) { return $null }
    $stream = $null; $source = $null
    try {
        $stream = [System.IO.File]::OpenRead($imagePath)
        $source = [System.Drawing.Image]::FromStream($stream)
        $script:MascotCache = Get-ScaledBitmap $source 256 256
        return $script:MascotCache
    } catch { return $null } finally {
        if ($source) { $source.Dispose() }
        if ($stream) { $stream.Dispose() }
    }
}

function Set-MainColors {
    if (!$script:MainForm -or $script:MainForm.IsDisposed) { return }
    $script:MainForm.BackColor = Get-Color $script:Theme.Background
    $script:MainForm.Invalidate()
}

function Update-Display {
    # The dashboard and the reminder are drawn by us: just ask them to repaint, and only while they are visible.
    if ($script:MainForm -and !$script:MainForm.IsDisposed -and $script:MainForm.Visible) { $script:MainForm.Invalidate() }
    if ($script:Tray) {
        $stateText = if ($script:Paused) { 'Paused' } else { $script:Mode }
        $minutesLeft = [int][math]::Ceiling([double]$script:Remaining / 60)
        $script:Tray.Text = "Planifixator - $stateText - $minutesLeft min left"
    }
    if ($script:ReminderForm -and !$script:ReminderForm.IsDisposed -and $script:ReminderForm.Visible) {
        # Only the countdown area needs to be redrawn each second.
        $size = $script:ReminderForm.ClientSize
        $R = Get-ReminderLayout $size.Width $size.Height
        $t = $R.TimerBox
        $script:ReminderForm.Invalidate((New-Object System.Drawing.Rectangle([int]$t.X, [int]$t.Y, [int]($t.W + 2), [int]($t.H + 2))))
        $lg = $R.LogoBox
        $script:ReminderForm.Invalidate((New-Object System.Drawing.Rectangle([int]$lg.X, [int]$lg.Y, [int]($lg.W + 2), [int]($lg.H + 2))))
    }
}

function Hide-Reminder {
    if ($script:ReminderForm -and !$script:ReminderForm.IsDisposed) { $script:ReminderForm.Hide() }
}

# Really closes the reminder and frees its memory (Hide-Reminder only hides it).
function Close-Reminder {
    if ($script:ReminderForm -and !$script:ReminderForm.IsDisposed) {
        $script:AllowReminderClose = $true
        try { $script:ReminderForm.Close() } finally { $script:AllowReminderClose = $false }
        if (!$script:ReminderForm.IsDisposed) { $script:ReminderForm.Dispose() }
    }
    $script:ReminderForm = $null
    if ($script:ReminderImage) { $script:ReminderImage.Dispose(); $script:ReminderImage = $null }
}

# ------------------------------- Break reminder -------------------------------

# Rectangles and text sizes of the reminder for a window of W x H pixels (drawing, hit-testing and refresh).
function Get-ReminderLayout([double]$W, [double]$H) {
    $mode = [string]$script:ReminderLayout
    $ts = [math]::Min((Get-TextScale), 1.15)
    if ($mode -eq 'Both') {
        $boxH = $H * 0.82
        $boxW = [math]::Min($W * 0.94, $boxH * 1.28)
        $box = New-Box (($W - $boxW) / 2) (($H - $boxH) / 2) $boxW $boxH
    } else {
        $box = New-Box 0 0 $W $H
    }
    $v = $box.H / 100.0
    $contentW = [math]::Min($box.W * 0.92, $box.H * 1.55)
    $contentX = $box.X + ($box.W - $contentW) / 2

    $logo = 13.5 * $v
    $brandPx = 2.8 * $v * $ts
    $headPx = 6.4 * $v * $ts
    $subPx = 3.5 * $v * $ts
    $timerPx = 16.5 * $v
    $msgPx = 3.3 * $v * $ts
    $btnPx = 3.0 * $v * $ts
    $hintPx = 2.3 * $v * $ts
    $brandH = $brandPx * 1.36
    $headH = $headPx * 1.36
    $subH = $subPx * 1.36
    $timerH = $timerPx * 1.36
    $msgH = $msgPx * 1.36 * 2
    $btnH = 7.8 * $v * $ts
    $hintH = $hintPx * 1.36
    $btnW = [math]::Min($contentW * 0.9, $btnPx * 17)
    $gaps = @(1.4, 0.8, 0.4, 1.2, 0.8, 2.2, 1.4)

    $need = $logo + $brandH + $headH + $subH + $timerH + $msgH + $btnH + $hintH
    foreach ($gap in $gaps) { $need += $gap * $v }
    $y = $box.Y + ($box.H - $need) / 2 + 0.4 * $v

    $logoBox = New-Box ($box.X + ($box.W - $logo) / 2) $y $logo $logo
    $y = $y + $logo + $gaps[0] * $v
    $brandBox = New-Box $contentX $y $contentW $brandH
    $y = $y + $brandH + $gaps[1] * $v
    $headBox = New-Box $contentX $y $contentW $headH
    $y = $y + $headH + $gaps[2] * $v
    $subBox = New-Box $contentX $y $contentW $subH
    $y = $y + $subH + $gaps[3] * $v
    $timerBox = New-Box $contentX $y $contentW $timerH
    $y = $y + $timerH + $gaps[4] * $v
    $msgBox = New-Box $contentX $y $contentW $msgH
    $y = $y + $msgH + $gaps[5] * $v
    $btnBox = New-Box ($box.X + ($box.W - $btnW) / 2) $y $btnW $btnH
    $y = $y + $btnH + $gaps[6] * $v
    $hintBox = New-Box $contentX $y $contentW $hintH

    return [pscustomobject]@{
        Box = $box; V = $v; Radius = (3.2 * $v)
        LogoBox = $logoBox; BrandBox = $brandBox; HeadBox = $headBox; SubBox = $subBox
        TimerBox = $timerBox; MsgBox = $msgBox; BtnBox = $btnBox; HintBox = $hintBox
        BrandPx = $brandPx; HeadPx = $headPx; SubPx = $subPx; TimerPx = $timerPx; MsgPx = $msgPx; BtnPx = $btnPx; HintPx = $hintPx
    }
}

function Draw-Reminder($g, [double]$W, [double]$H) {
    if ($W -lt 50 -or $H -lt 50) { return }
    if ($script:FontCache.Count -gt 60) { Clear-FontCache }
    $p = Get-Palette
    $R = Get-ReminderLayout $W $H
    $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
    $g.TextRenderingHint = [System.Drawing.Text.TextRenderingHint]::AntiAliasGridFit
    $g.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic

    # Backdrop: accent glow gradient, or the user's own image with a dark scrim so the text stays readable.
    $bgRect = New-Object System.Drawing.RectangleF(0, 0, [single]$W, [single]$H)
    $bgBrush = New-Object System.Drawing.Drawing2D.LinearGradientBrush($bgRect, $p.BgGlow, $p.Bg, [single]65)
    try { $g.FillRectangle($bgBrush, $bgRect) } finally { $bgBrush.Dispose() }
    if ($script:ReminderImage) {
        $image = $script:ReminderImage
        $ratio = [math]::Min($W / $image.Width, $H / $image.Height)
        $iw = $image.Width * $ratio
        $ih = $image.Height * $ratio
        $dest = New-Object System.Drawing.RectangleF([single](($W - $iw) / 2), [single](($H - $ih) / 2), [single]$iw, [single]$ih)
        $g.DrawImage($image, $dest)
        $scrim = New-Object System.Drawing.SolidBrush((Get-Alpha $p.Bg 165))
        try { $g.FillRectangle($scrim, $bgRect) } finally { $scrim.Dispose() }
    }

    $box = $R.Box
    $v = $R.V
    $barH = [math]::Max(5.0, 0.9 * $v)
    if ([string]$script:ReminderLayout -eq 'Both') {
        Fill-RoundedGradient $g $p.CardTop $p.Surface 90 $box.X $box.Y $box.W $box.H $R.Radius
        Stroke-Rounded $g $p.Border 1 $box.X $box.Y $box.W $box.H $R.Radius
        Fill-RoundedGradient $g $p.Accent $p.Accent2 0 ($box.X + $R.Radius) $box.Y ($box.W - 2 * $R.Radius) $barH ($barH / 2)
    } else {
        Fill-RoundedGradient $g $p.Accent $p.Accent2 0 $box.X $box.Y $box.W $barH 0
    }

    Draw-Logo $g $R.LogoBox.X $R.LogoBox.Y $R.LogoBox.W $p (Get-MascotPose)
    $title = [string]$script:Settings.BreakTitle
    if ($script:CurrentLongBreak) { $title = 'LONG BREAK — RESET & RECHARGE' }
    $brandFont = Get-FontCached 'Segoe UI' $R.BrandPx $true
    $headFont = Get-FontCached 'Segoe UI' $R.HeadPx $true
    $subFont = Get-FontCached 'Segoe UI' $R.SubPx $false
    $timerFont = Get-FontCached 'Segoe UI' $R.TimerPx $true
    $msgFont = Get-FontCached 'Segoe UI' $R.MsgPx $false
    $hintFont = Get-FontCached 'Segoe UI' $R.HintPx $false
    $b = $R.BrandBox; $hd = $R.HeadBox; $sb = $R.SubBox; $tm = $R.TimerBox; $ms = $R.MsgBox; $hn = $R.HintBox
    Draw-Text $g ([string]$script:Settings.BrandName) $brandFont $p.Muted $b.X $b.Y $b.W $b.H 'Center'
    Draw-Text $g $title $headFont $p.Accent $hd.X $hd.Y $hd.W $hd.H 'Center'
    Draw-Text $g ([string]$script:Settings.BreakSubtitle) $subFont $p.Text $sb.X $sb.Y $sb.W $sb.H 'Center'
    Draw-Text $g (Format-Remaining $script:Remaining) $timerFont $p.Text $tm.X $tm.Y $tm.W $tm.H 'Center'
    Draw-Text $g ([string]$script:ReminderMessage) $msgFont $p.Muted $ms.X $ms.Y $ms.W $ms.H 'Center' $true
    Draw-Button $g $p 'End break and return to work' $R.BtnBox $true ([bool]$script:RemHover) ([bool]$script:RemPressed) $R.BtnPx
    Draw-Text $g 'Press Esc to hide this reminder. Your break timer keeps running.' $hintFont $p.Muted $hn.X $hn.Y $hn.W $hn.H 'Center'
}

function Show-Reminder {
    Close-Reminder
    $layout = [string]$script:Settings.ReminderMode
    if ($layout -ne 'Large popup' -and $layout -ne 'Full screen') { $layout = 'Both' }
    $script:ReminderLayout = $layout
    $script:RemHover = $false
    $script:RemPressed = $false
    $screen = [System.Windows.Forms.Screen]::PrimaryScreen

    $form = New-Object System.Windows.Forms.Form
    $form.Text = 'Planifixator - Movement break'
    $reminderIcon = Get-AppIcon
    if ($reminderIcon) { $form.Icon = $reminderIcon }
    $form.BackColor = Get-Color $script:Theme.Background
    $form.TopMost = $true
    $form.KeyPreview = $true
    $form.FormBorderStyle = [System.Windows.Forms.FormBorderStyle]::None
    $form.StartPosition = [System.Windows.Forms.FormStartPosition]::Manual
    Set-DoubleBuffered $form
    if ($layout -eq 'Large popup') {
        # A centered window sized for this screen.
        $area = $screen.WorkingArea
        $popupH = [int][math]::Min($area.Height * 0.78, 900)
        $popupW = [int][math]::Min($area.Width * 0.94, $popupH * 1.3)
        $form.Bounds = New-Object System.Drawing.Rectangle([int]($area.X + ($area.Width - $popupW) / 2), [int]($area.Y + ($area.Height - $popupH) / 2), $popupW, $popupH)
    } else {
        $form.Bounds = $screen.Bounds
    }

    $customImagePath = [string]$script:Settings.CustomBackgroundImage
    # Local files only (no network paths), capped at 25 MB, and scaled down to the window size.
    if (![string]::IsNullOrWhiteSpace($customImagePath) -and ($customImagePath -notmatch '^(\\\\|//)') -and (Test-Path -LiteralPath $customImagePath)) {
        $memory = $null; $sourceImage = $null
        try {
            if ((Get-Item -LiteralPath $customImagePath).Length -gt 25MB) { throw 'Background image is larger than 25 MB.' }
            $bytes = [System.IO.File]::ReadAllBytes($customImagePath)
            $memory = New-Object System.IO.MemoryStream(,$bytes)
            $sourceImage = [System.Drawing.Image]::FromStream($memory)
            $script:ReminderImage = Get-ScaledBitmap $sourceImage ([int]$form.ClientSize.Width) ([int]$form.ClientSize.Height)
        } catch { } finally {
            if ($sourceImage) { $sourceImage.Dispose() }
            if ($memory) { $memory.Dispose() }
        }
    }

    $messages = @($script:Settings.Messages)
    if ($messages.Count -lt 1) { $messages = @('Stand up, stretch and rest your eyes') }
    $script:MessageIndex = ($script:MessageIndex + 1) % $messages.Count
    $script:ReminderMessage = [string]$messages[$script:MessageIndex]

    $form.Add_Paint({
        try {
            $g = $_.Graphics
            $w = $script:ReminderForm.ClientSize.Width
            $h = $script:ReminderForm.ClientSize.Height
            Draw-Reminder $g $w $h
        } catch {
            if (!$script:PaintErrorLogged) {
                $script:PaintErrorLogged = $true
                Write-ErrorLog 'reminder paint' $_.Exception.Message ([string]$_.ScriptStackTrace)
            }
        }
    })
    $form.Add_MouseMove({
        $size = $script:ReminderForm.ClientSize
        $R = Get-ReminderLayout $size.Width $size.Height
        $over = Test-InBox $R.BtnBox $_.X $_.Y
        if ($over -ne $script:RemHover) {
            $script:RemHover = $over
            if ($over) { $script:ReminderForm.Cursor = [System.Windows.Forms.Cursors]::Hand }
            else { $script:ReminderForm.Cursor = [System.Windows.Forms.Cursors]::Default }
            $script:ReminderForm.Invalidate()
        }
    })
    $form.Add_MouseLeave({
        $script:RemHover = $false
        $script:RemPressed = $false
        $script:ReminderForm.Invalidate()
    })
    $form.Add_MouseDown({
        if ($_.Button -eq [System.Windows.Forms.MouseButtons]::Left -and $script:RemHover) {
            $script:RemPressed = $true
            $script:ReminderForm.Invalidate()
        }
    })
    $form.Add_MouseUp({
        $wasPressed = $script:RemPressed
        $script:RemPressed = $false
        if ($wasPressed -and $script:RemHover) {
            End-Break    # normally closes this window
            if ($script:ReminderForm -and !$script:ReminderForm.IsDisposed) { $script:ReminderForm.Invalidate() }
        } else {
            $script:ReminderForm.Invalidate()
        }
    })
    # Only Esc is handled here (never Space/Enter), so typing in another app cannot dismiss the break by accident.
    $form.Add_KeyDown({ if ($_.KeyCode -eq [System.Windows.Forms.Keys]::Escape) { Hide-Reminder } })
    # Only a user closing the window (X / Alt+F4) is turned into "hide"; Windows shutdown and our own Close() pass through.
    $form.Add_FormClosing({
        if (!$script:Exiting -and !$script:AllowReminderClose -and $_.CloseReason -eq [System.Windows.Forms.CloseReason]::UserClosing) {
            $_.Cancel = $true
            Hide-Reminder
        }
    })
    $script:ReminderForm = $form
    if ($script:Settings.SoundEnabled) { [System.Media.SystemSounds]::Asterisk.Play() }
    $form.Show()
    $form.Activate()
}

function Start-Break([bool]$Manual = $false) {
    if ($script:Mode -eq 'BREAK') { return }
    $script:CurrentLongBreak = $false
    $every = [int]$script:Settings.LongBreakEvery
    if (!$Manual -and $every -gt 0 -and $script:Stats.CompletedSessions -gt 0 -and ($script:Stats.CompletedSessions % $every -eq 0)) {
        $script:CurrentLongBreak = $true
    }
    $minutes = if ($script:CurrentLongBreak) { [int]$script:Settings.LongBreakMinutes } else { [int]$script:Settings.BreakMinutes }
    $script:Mode = 'BREAK'
    $script:Remaining = [math]::Max(1, $minutes) * 60
    Show-Reminder
    Update-Display
}

function End-Break {
    if ($script:Mode -ne 'BREAK') { return }
    Close-Reminder
    $script:Mode = 'FOCUS'
    $script:CurrentLongBreak = $false
    $script:Remaining = [math]::Max(1, [int]$script:Settings.FocusMinutes) * 60
    Update-Display
}

function Toggle-Pause {
    $script:Paused = !$script:Paused
    Update-Display
}

function Show-Main {
    if ($script:MainForm -and !$script:MainForm.IsDisposed) {
        $script:MainForm.ShowInTaskbar = $true
        $script:MainForm.Opacity = 1
        $script:MainForm.Show()
        Update-Display
        $script:MainForm.WindowState = [System.Windows.Forms.FormWindowState]::Normal
        $script:MainForm.Activate()
    }
}

function Hide-Main {
    if ($script:MainForm -and !$script:MainForm.IsDisposed) {
        $script:MainForm.Hide()
        $script:MainForm.ShowInTaskbar = $false
    }
}

function Build-Tray {
    $menu = New-Object System.Windows.Forms.ContextMenuStrip
    $open = $menu.Items.Add('Open Planifixator')
    $open.Add_Click({ Show-Main })
    $pause = $menu.Items.Add('Pause / Resume')
    $pause.Add_Click({ Toggle-Pause })
    $break = $menu.Items.Add('Take a break now')
    $break.Add_Click({ Start-Break $true })
    $settings = $menu.Items.Add('Settings')
    $settings.Add_Click({ Open-Settings })
    [void]$menu.Items.Add('-')
    $exit = $menu.Items.Add('Exit Planifixator')
    $exit.Add_Click({ Exit-App })

    $script:Tray = New-Object System.Windows.Forms.NotifyIcon
    $trayIcon = Get-AppIcon ([System.Windows.Forms.SystemInformation]::SmallIconSize.Width)
    if ($trayIcon) { $script:Tray.Icon = $trayIcon } else { $script:Tray.Icon = [System.Drawing.SystemIcons]::Information }
    $script:Tray.Text = 'Planifixator - focus timer'
    $script:Tray.ContextMenuStrip = $menu
    $script:Tray.Visible = $true
    $script:Tray.Add_DoubleClick({ Show-Main })
}

function Exit-App {
    $script:Exiting = $true
    if ($script:Clock) { $script:Clock.Stop() }
    Close-Reminder
    if ($script:Tray) { $script:Tray.Visible = $false; $script:Tray.Dispose(); $script:Tray = $null }
    if ($script:MainForm -and !$script:MainForm.IsDisposed) { $script:MainForm.Close() }
    [System.Windows.Forms.Application]::Exit()
}

# ------------------------------- Settings window -------------------------------
# Drawn with the same toolkit as the dashboard (rounded cards, pill buttons, themed colors), so both windows
# look alike and scale with the window. Real text boxes are used only where the user has to type text.
# Rules for this code: no closures (handlers read $script: state) and no local variable that differs from
# another only by letter case ($w and $W are the same variable in PowerShell).

$script:SetTabNames = @('Routine', 'Appearance', 'Messages', 'General')
$script:SetTabHints = @(
    'Pick a rhythm that suits your day.',
    'Colors, layout and text size. Changes preview instantly.',
    'Give your breaks a voice. Funny is allowed.',
    'Startup, sound and a few small things.')
$script:SetTabPoses = @(0, 3, 2, 1)
$script:SetLayoutHelp = @{
    'Both' = 'A full-screen backdrop with a centered card.'
    'Large popup' = 'One big centered window; your work stays visible around it.'
    'Full screen' = 'The whole screen turns into a movement break.'
}

function New-SetItem([string]$Kind, [string]$Id, $Box, [string]$Text = '', [bool]$Hit = $false, $Value = $null, $Data = $null) {
    return [pscustomobject]@{ Kind = $Kind; Id = $Id; Box = $Box; Text = $Text; Hit = $Hit; Value = $Value; Data = $Data }
}

function Measure-Text([string]$Text, $Font) {
    if (!$script:MeasureG) { $script:MeasureG = [System.Drawing.Graphics]::FromHwnd([IntPtr]::Zero) }
    return [double]$script:MeasureG.MeasureString($Text, $Font).Width
}

# The fill used inside input fields; the real text boxes use the same color so they blend in.
function Get-FieldBg($Palette) { return (Blend-Color $Palette.Surface $Palette.Bg 0.45) }

# ---- Layout: one function per tab. Each adds its items and returns how much height it needs. ----

function Add-RoutineTab($Items, [double]$ix, [double]$iy, [double]$iw, [double]$ih, [double]$u, [double]$k, $Fs) {
    $capH = $Fs.Cap * 1.36
    $y = $iy
    [void]$Items.Add((New-SetItem 'label' '' (New-Box $ix $y $iw $capH) 'ROUTINE PRESET'))
    $y = $y + $capH + 8 * $u

    $chipFont = Get-FontCached 'Segoe UI' $Fs.Chip $true
    $chipH = $Fs.Chip * 1.36 + 16 * $u
    $gap = 10 * $u
    $cx = $ix
    foreach ($profile in @($script:Profiles)) {
        $name = [string]$profile.Name
        $cw = (Measure-Text $name $chipFont) + 30 * $u
        if ($cx -gt $ix -and ($cx + $cw) -gt ($ix + $iw)) { $cx = $ix; $y = $y + $chipH + $gap }
        [void]$Items.Add((New-SetItem 'chip' ('preset:' + $name) (New-Box $cx $y $cw $chipH) $name $true))
        $cx = $cx + $cw + $gap
    }
    $y = $y + $chipH + 8 * $u
    $descH = $Fs.Desc * 1.36
    [void]$Items.Add((New-SetItem 'profileDesc' '' (New-Box $ix $y $iw $descH)))
    $y = $y + $descH + 20 * $u

    [void]$Items.Add((New-SetItem 'label' '' (New-Box $ix $y $iw $capH) 'TIMING'))
    $y = $y + $capH + 8 * $u
    $stepGap = 14 * $u
    $cardW = ($iw - $stepGap) / 2
    $cardH = ($Fs.Small + $Fs.Value) * 1.36 + 28 * $u
    $steps = @(
        @('FocusMinutes', 'Focus session', 'min'),
        @('BreakMinutes', 'Regular break', 'min'),
        @('LongBreakEvery', 'Long break after', 'sessions'),
        @('LongBreakMinutes', 'Long break length', 'min'))
    for ($i = 0; $i -lt 4; $i++) {
        $col = $i % 2
        $rowNo = [int][math]::Floor($i / 2)
        $bx = $ix + $col * ($cardW + $stepGap)
        $by = $y + $rowNo * ($cardH + $stepGap)
        $spec = $steps[$i]
        [void]$Items.Add((New-SetItem 'step' '' (New-Box $bx $by $cardW $cardH) $spec[1] $false $spec[0] $spec[2]))
        $btn = [math]::Min(44 * $k, $cardH - 24 * $u)
        $btnY = $by + ($cardH - $btn) / 2
        $incX = $bx + $cardW - 16 * $u - $btn
        $decX = $incX - 10 * $u - $btn
        [void]$Items.Add((New-SetItem 'round' ('dec:' + $spec[0]) (New-Box $decX $btnY $btn $btn) '-' $true))
        [void]$Items.Add((New-SetItem 'round' ('inc:' + $spec[0]) (New-Box $incX $btnY $btn $btn) '+' $true))
    }
    $y = $y + 2 * $cardH + $stepGap + 12 * $u
    [void]$Items.Add((New-SetItem 'hint' '' (New-Box $ix $y $iw $descH) 'Hold Shift to change a value by 5. New durations start with your next session.'))
    $y = $y + $descH
    return ($y - $iy)
}

function Add-AppearanceTab($Items, [double]$ix, [double]$iy, [double]$iw, [double]$ih, [double]$u, [double]$k, $Fs) {
    $capH = $Fs.Cap * 1.36
    $gap = 12 * $u
    $y = $iy
    [void]$Items.Add((New-SetItem 'label' '' (New-Box $ix $y $iw $capH) 'COLOR THEME'))
    $y = $y + $capH + 8 * $u
    $themes = @($script:Themes)
    $count = [math]::Max(1, $themes.Count)
    $cardW = ($iw - ($count - 1) * $gap) / $count
    $cardH = [math]::Min(118 * $k, [math]::Max(84 * $u, $cardW * 0.74))
    for ($i = 0; $i -lt $themes.Count; $i++) {
        $theme = $themes[$i]
        [void]$Items.Add((New-SetItem 'theme' ('theme:' + $theme.Name) (New-Box ($ix + $i * ($cardW + $gap)) $y $cardW $cardH) ([string]$theme.Name) $true $null $theme))
    }
    $y = $y + $cardH + 22 * $u

    $segH = $Fs.Chip * 1.36 + 16 * $u
    $descH = $Fs.Desc * 1.36
    [void]$Items.Add((New-SetItem 'label' '' (New-Box $ix $y $iw $capH) 'REMINDER LAYOUT'))
    $y = $y + $capH + 8 * $u
    $modes = @('Both', 'Large popup', 'Full screen')
    $modeW = [math]::Min(210 * $k, ($iw - 2 * $gap) / 3)
    for ($i = 0; $i -lt 3; $i++) {
        [void]$Items.Add((New-SetItem 'seg' ('mode:' + $modes[$i]) (New-Box ($ix + $i * ($modeW + $gap)) $y $modeW $segH) $modes[$i] $true $modes[$i] 'ReminderMode'))
    }
    $y = $y + $segH + 6 * $u
    [void]$Items.Add((New-SetItem 'layoutDesc' '' (New-Box $ix $y $iw $descH)))
    $y = $y + $descH + 18 * $u

    [void]$Items.Add((New-SetItem 'label' '' (New-Box $ix $y $iw $capH) 'TEXT SIZE'))
    $y = $y + $capH + 8 * $u
    $sizes = @(@('Small', 90), @('Normal', 100), @('Large', 115), @('Extra large', 130))
    $sizeW = [math]::Min(160 * $k, ($iw - 3 * $gap) / 4)
    for ($i = 0; $i -lt 4; $i++) {
        $spec = $sizes[$i]
        [void]$Items.Add((New-SetItem 'seg' ('size:' + $spec[1]) (New-Box ($ix + $i * ($sizeW + $gap)) $y $sizeW $segH) $spec[0] $true $spec[1] 'TextScale'))
    }
    $y = $y + $segH + 22 * $u

    [void]$Items.Add((New-SetItem 'label' '' (New-Box $ix $y $iw $capH) 'BACKGROUND IMAGE (OPTIONAL)'))
    $y = $y + $capH + 8 * $u
    $fieldH = $Fs.Field * 1.36 + 22 * $u
    $browseW = 112 * $k
    $clearW = 84 * $k
    $fieldW = $iw - $browseW - $clearW - 2 * $gap
    [void]$Items.Add((New-SetItem 'field' '' (New-Box $ix $y $fieldW $fieldH) '' $false 'Image'))
    [void]$Items.Add((New-SetItem 'button' 'browse' (New-Box ($ix + $fieldW + $gap) $y $browseW $fieldH) 'Browse...' $true $false))
    [void]$Items.Add((New-SetItem 'button' 'clear' (New-Box ($ix + $fieldW + $browseW + 2 * $gap) $y $clearW $fieldH) 'Clear' $true $false))
    $y = $y + $fieldH
    return ($y - $iy)
}

function Add-MessagesTab($Items, [double]$ix, [double]$iy, [double]$iw, [double]$ih, [double]$u, [double]$k, $Fs) {
    $capH = $Fs.Cap * 1.36
    $fieldH = $Fs.Field * 1.36 + 22 * $u
    $y = $iy
    $fields = @(
        @('APP HEADING', 'Brand'),
        @('BREAK HEADLINE', 'Title'),
        @('BREAK SUBTITLE', 'Subtitle'))
    foreach ($spec in $fields) {
        [void]$Items.Add((New-SetItem 'label' '' (New-Box $ix $y $iw $capH) $spec[0]))
        $y = $y + $capH + 6 * $u
        [void]$Items.Add((New-SetItem 'field' '' (New-Box $ix $y $iw $fieldH) '' $false $spec[1]))
        $y = $y + $fieldH + 16 * $u
    }
    [void]$Items.Add((New-SetItem 'label' '' (New-Box $ix $y $iw $capH) 'ROTATING MESSAGES (ONE PER LINE)'))
    $y = $y + $capH + 6 * $u
    $descH = $Fs.Desc * 1.36
    $minH = 90 * $u
    # The message box takes all the height that is left, but never less than $minH.
    $msgH = [math]::Max($minH, ($iy + $ih) - $y - 8 * $u - $descH)
    [void]$Items.Add((New-SetItem 'field' '' (New-Box $ix $y $iw $msgH) '' $false 'Messages'))
    $needBottom = $y + $minH + 8 * $u + $descH
    $y = $y + $msgH + 8 * $u
    [void]$Items.Add((New-SetItem 'hint' '' (New-Box $ix $y $iw $descH) 'Coach shows one message per break, in order. Short and playful works best.'))
    return ($needBottom - $iy)
}

function Add-GeneralTab($Items, [double]$ix, [double]$iy, [double]$iw, [double]$ih, [double]$u, [double]$k, $Fs) {
    $rows = @(
        @('StartAutomatically', 'Start the timer automatically', 'The countdown begins as soon as Planifixator opens.'),
        @('StartWithWindows', 'Start with Windows', 'Opens quietly in the tray each time you sign in.'),
        @('StartMinimized', 'Start quietly in the tray', 'Keeps the dashboard window closed at startup.'),
        @('SoundEnabled', 'Play a sound when a break starts', 'A short, friendly Windows chime.'),
        @('ShowSeconds', 'Show seconds in the countdown', 'Turn off for a calmer, minutes-only display.'))
    $rowH = ($Fs.Label + $Fs.Desc) * 1.36 + 26 * $u
    $y = $iy
    foreach ($entry in $rows) {
        [void]$Items.Add((New-SetItem 'switch' ('sw:' + $entry[0]) (New-Box $ix $y $iw $rowH) $entry[1] $true $entry[2] $entry[0]))
        $y = $y + $rowH + 4 * $u
    }
    $y = $y + 10 * $u
    $descH = $Fs.Desc * 1.36
    [void]$Items.Add((New-SetItem 'hint' '' (New-Box $ix $y $iw $descH) 'Planifixator 1.3.1  •  Stay strong. Take your breaks.'))
    $y = $y + $descH
    return ($y - $iy)
}

# Every box of the Settings window for a W x H client area and the active tab. Used for drawing AND hit-testing.
# $Fit (<= 1) shrinks everything when the tab does not fit, so nothing can ever overlap or run off the card.
function Build-SettingsLayout([double]$FormW, [double]$FormH, [int]$Tab, [double]$Fit) {
    $u = [math]::Max(0.5, [math]::Min($FormW / 900.0, $FormH / 760.0)) * $Fit
    $ts = Get-TextScale
    $k = $u * $ts
    $Fs = [pscustomobject]@{
        Title = 30 * $k; Sub = 14 * $k; Tab = 14.5 * $k; Cap = 12 * $k; Chip = 14 * $k; Label = 15 * $k
        Desc = 12.5 * $k; Small = 13 * $k; Value = 30 * $k; Field = 15 * $k; Btn = 15 * $k
    }
    $items = New-Object System.Collections.ArrayList
    $m = 26 * $u
    $gap = 10 * $u
    $logo = 64 * $u
    $headTextH = ($Fs.Title + $Fs.Sub) * 1.36
    $headH = [math]::Max($logo, $headTextH)
    $textX = $m + $logo + 16 * $u
    $tabY = $m + $headH + 12 * $u
    $tabH = $Fs.Tab * 1.36 + 18 * $u
    $footH = $Fs.Btn * 1.36 + 22 * $u
    $footY = $FormH - 22 * $u - $footH
    $cardY = $tabY + $tabH + 14 * $u
    $cardH = $footY - 14 * $u - $cardY
    $pad = 22 * $u
    $ix = $m + $pad
    $iy = $cardY + $pad
    $iw = $FormW - 2 * $m - 2 * $pad
    $ih = $cardH - 2 * $pad

    $tabW = [math]::Min(190 * $k, ($FormW - 2 * $m - 3 * $gap) / 4)
    for ($i = 0; $i -lt 4; $i++) {
        [void]$items.Add((New-SetItem 'tab' ('tab:' + $i) (New-Box ($m + $i * ($tabW + $gap)) $tabY $tabW $tabH) $script:SetTabNames[$i] $true $i))
    }

    $saveW = [math]::Min(190 * $k, ($FormW - 2 * $m) * 0.45)
    $cancelW = [math]::Min(130 * $k, ($FormW - 2 * $m) * 0.3)
    $saveX = $FormW - $m - $saveW
    $cancelX = $saveX - $gap - $cancelW
    [void]$items.Add((New-SetItem 'button' 'cancel' (New-Box $cancelX $footY $cancelW $footH) 'Cancel' $true $false))
    [void]$items.Add((New-SetItem 'button' 'save' (New-Box $saveX $footY $saveW $footH) 'Save settings' $true $true))
    [void]$items.Add((New-SetItem 'hint' '' (New-Box $m $footY ([math]::Max(10.0, $cancelX - $m - 2 * $gap)) $footH) 'Ctrl+S save   •   Esc cancel'))

    $need = 0.0
    if ($Tab -eq 0) { $need = Add-RoutineTab $items $ix $iy $iw $ih $u $k $Fs }
    elseif ($Tab -eq 1) { $need = Add-AppearanceTab $items $ix $iy $iw $ih $u $k $Fs }
    elseif ($Tab -eq 2) { $need = Add-MessagesTab $items $ix $iy $iw $ih $u $k $Fs }
    else { $need = Add-GeneralTab $items $ix $iy $iw $ih $u $k $Fs }

    $titleY = $m + ($headH - $headTextH) / 2
    return [pscustomobject]@{
        Items = $items; U = $u; K = $k; Fs = $Fs
        Logo = (New-Box $m $m $logo $logo)
        TitleBox = (New-Box $textX $titleY ($FormW - $textX - $m) ($Fs.Title * 1.36))
        SubBox = (New-Box $textX ($titleY + $Fs.Title * 1.36) ($FormW - $textX - $m) ($Fs.Sub * 1.36))
        Card = (New-Box $m $cardY ($FormW - 2 * $m) $cardH)
        NeedH = $need; AvailH = $ih
    }
}

# Cached per window size, tab and text size; shrinks the layout until the active tab fits.
function Get-SettingsLayout([double]$FormW, [double]$FormH) {
    $key = '{0}|{1}|{2}|{3}' -f [int]$FormW, [int]$FormH, $script:SetTab, (Get-TextScale)
    if ($script:SetLayout -and $script:SetLayoutKey -eq $key) { return $script:SetLayout }
    $fit = 1.0
    $layout = $null
    for ($attempt = 0; $attempt -lt 3; $attempt++) {
        $layout = Build-SettingsLayout $FormW $FormH $script:SetTab $fit
        if ($layout.NeedH -le $layout.AvailH + 1) { break }
        $fit = $fit * ($layout.AvailH / [math]::Max(1.0, $layout.NeedH)) * 0.98
    }
    $script:SetLayout = $layout
    $script:SetLayoutKey = $key
    return $layout
}

function Get-SettingsHit([double]$X, [double]$Y) {
    $size = $script:SettingsForm.ClientSize
    $layout = Get-SettingsLayout $size.Width $size.Height
    for ($i = $layout.Items.Count - 1; $i -ge 0; $i--) {
        $item = $layout.Items[$i]
        if ($item.Hit -and (Test-InBox $item.Box $X $Y)) { return [string]$item.Id }
    }
    return ''
}

# ---- Drawing ----

function Draw-Switch($g, $Palette, $Box, [bool]$On) {
    $r = [double]$Box.H / 2
    if ($On) { Fill-RoundedGradient $g $Palette.Accent $Palette.Accent2 0 $Box.X $Box.Y $Box.W $Box.H $r }
    else {
        Fill-Rounded $g $Palette.Track $Box.X $Box.Y $Box.W $Box.H $r
        Stroke-Rounded $g $Palette.Border 1 $Box.X $Box.Y $Box.W $Box.H $r
    }
    $d = [double]$Box.H * 0.72
    $inset = ([double]$Box.H - $d) / 2
    $knobX = $Box.X + $inset
    if ($On) { $knobX = $Box.X + $Box.W - $inset - $d }
    $brush = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::White)
    try { $g.FillEllipse($brush, [single]$knobX, [single]($Box.Y + $inset), [single]$d, [single]$d) } finally { $brush.Dispose() }
}

# A round +/- button (the symbol is drawn as lines, so it looks the same with any font).
function Draw-RoundButton($g, $Palette, $Box, [string]$Symbol, [bool]$Hover, [bool]$Pressed, [double]$Thick) {
    $fill = $Palette.Button
    if ($Hover) { $fill = $Palette.ButtonHover }
    if ($Pressed) { $fill = Blend-Color $fill $Palette.Bg 0.25 }
    Fill-Rounded $g $fill $Box.X $Box.Y $Box.W $Box.H ($Box.W / 2)
    Stroke-Rounded $g $Palette.Border 1 $Box.X $Box.Y $Box.W $Box.H ($Box.W / 2)
    $pen = New-Object System.Drawing.Pen($Palette.Text, [single]$Thick)
    $pen.StartCap = [System.Drawing.Drawing2D.LineCap]::Round
    $pen.EndCap = [System.Drawing.Drawing2D.LineCap]::Round
    $cx = $Box.X + $Box.W / 2
    $cy = $Box.Y + $Box.H / 2
    $half = $Box.W * 0.22
    try {
        $g.DrawLine($pen, [single]($cx - $half), [single]$cy, [single]($cx + $half), [single]$cy)
        if ($Symbol -eq '+') { $g.DrawLine($pen, [single]$cx, [single]($cy - $half), [single]$cx, [single]($cy + $half)) }
    } finally { $pen.Dispose() }
}

function Draw-SettingsItem($g, $p, $L, $item) {
    $u = $L.U
    $fs = $L.Fs
    $b = $item.Box
    $kind = $item.Kind
    $isHover = ($item.Id -ne '' -and [string]$script:SetHover -eq $item.Id)
    $isPressed = ($item.Id -ne '' -and [string]$script:SetPressed -eq $item.Id)
    $line = [math]::Max(1.0, $u)

    if ($kind -eq 'label') {
        Draw-Text $g $item.Text (Get-FontCached 'Segoe UI' $fs.Cap $true) $p.Muted $b.X $b.Y $b.W $b.H 'Left'
    }
    elseif ($kind -eq 'hint') {
        Draw-Text $g $item.Text (Get-FontCached 'Segoe UI' $fs.Desc $false) $p.Muted $b.X $b.Y $b.W $b.H 'Left'
    }
    elseif ($kind -eq 'profileDesc') {
        $chosen = @($script:Profiles | Where-Object { $_.Name -eq $script:SetValues.Profile }) | Select-Object -First 1
        $text = ''
        if ($chosen) { $text = [string]$chosen.Description }
        Draw-Text $g $text (Get-FontCached 'Segoe UI' $fs.Desc $false) $p.Muted $b.X $b.Y $b.W $b.H 'Left'
    }
    elseif ($kind -eq 'layoutDesc') {
        $text = [string]$script:SetLayoutHelp[[string]$script:SetValues.ReminderMode]
        Draw-Text $g $text (Get-FontCached 'Segoe UI' $fs.Desc $false) $p.Muted $b.X $b.Y $b.W $b.H 'Left'
    }
    elseif ($kind -eq 'tab') {
        Draw-Button $g $p $item.Text $b ([int]$script:SetTab -eq [int]$item.Value) $isHover $isPressed $fs.Tab
    }
    elseif ($kind -eq 'chip') {
        Draw-Button $g $p $item.Text $b ([string]$script:SetValues.Profile -eq $item.Text) $isHover $isPressed $fs.Chip
    }
    elseif ($kind -eq 'seg') {
        $current = $script:SetValues[[string]$item.Data]
        $selected = ([string]$current -eq [string]$item.Value)
        Draw-Button $g $p $item.Text $b $selected $isHover $isPressed $fs.Chip
    }
    elseif ($kind -eq 'button') {
        Draw-Button $g $p $item.Text $b ([bool]$item.Value) $isHover $isPressed $fs.Btn
    }
    elseif ($kind -eq 'round') {
        Draw-RoundButton $g $p $b $item.Text $isHover $isPressed ([math]::Max(2.0, 2.6 * $L.K))
    }
    elseif ($kind -eq 'step') {
        Fill-Rounded $g (Get-FieldBg $p) $b.X $b.Y $b.W $b.H (18 * $u)
        Stroke-Rounded $g $p.Border $line $b.X $b.Y $b.W $b.H (18 * $u)
        $smallH = $fs.Small * 1.36
        $valueH = $fs.Value * 1.36
        $top = $b.Y + ($b.H - $smallH - $valueH) / 2
        $textX = $b.X + 18 * $u
        $number = [int]$script:SetValues[[string]$item.Value]
        $valueText = [string]$number
        $unitText = [string]$item.Data
        if ([string]$item.Value -eq 'LongBreakEvery' -and $number -eq 0) { $valueText = 'Off'; $unitText = '' }
        $valueFont = Get-FontCached 'Segoe UI' $fs.Value $true
        Draw-Text $g $item.Text (Get-FontCached 'Segoe UI' $fs.Small $false) $p.Muted $textX $top ($b.W * 0.55) $smallH 'Left'
        Draw-Text $g $valueText $valueFont $p.Text $textX ($top + $smallH) ($b.W * 0.55) $valueH 'Left'
        if ($unitText -ne '') {
            $valueW = $g.MeasureString($valueText, $valueFont, 10000, [System.Drawing.StringFormat]::GenericTypographic).Width
            Draw-Text $g $unitText (Get-FontCached 'Segoe UI' $fs.Small $false) $p.Muted ($textX + $valueW + 8 * $u) ($top + $smallH + $valueH * 0.30) ($b.W * 0.4) $smallH 'Left'
        }
    }
    elseif ($kind -eq 'switch') {
        $on = [bool]$script:SetValues[[string]$item.Data]
        if ($isHover) { Fill-Rounded $g (Get-Alpha $p.Text 14) $b.X $b.Y $b.W $b.H (14 * $u) }
        $swH = 28 * $L.K
        $swW = 52 * $L.K
        $swX = $b.X + $b.W - $swW - 16 * $u
        Draw-Switch $g $p (New-Box $swX ($b.Y + ($b.H - $swH) / 2) $swW $swH) $on
        $titleH = $fs.Label * 1.36
        $descH = $fs.Desc * 1.36
        $ty = $b.Y + ($b.H - $titleH - $descH) / 2
        $tx = $b.X + 16 * $u
        $tw = $swX - $tx - 16 * $u
        Draw-Text $g $item.Text (Get-FontCached 'Segoe UI' $fs.Label $true) $p.Text $tx $ty $tw $titleH 'Left'
        Draw-Text $g ([string]$item.Value) (Get-FontCached 'Segoe UI' $fs.Desc $false) $p.Muted $tx ($ty + $titleH) $tw $descH 'Left'
    }
    elseif ($kind -eq 'theme') {
        $t = $item.Data
        $selected = ([string]$script:SetValues.Theme -eq [string]$t.Name)
        $tBg = Get-Color $t.Background
        $tSurface = Get-Color $t.Surface
        $tAccent = Get-Color $t.Accent
        $tAccent2 = Get-Color $t.Accent2
        $tText = Get-Color $t.Text
        $radius = 14 * $u
        Fill-RoundedGradient $g (Blend-Color $tBg $tAccent 0.22) $tBg 65 $b.X $b.Y $b.W $b.H $radius
        # a tiny preview of the dashboard card in this theme
        $mx = $b.X + 10 * $u
        $my = $b.Y + 10 * $u
        $mw = $b.W - 20 * $u
        $mh = $b.H * 0.46
        Fill-Rounded $g $tSurface $mx $my $mw $mh (9 * $u)
        $barH = [math]::Max(5.0, 7 * $u)
        $barX = $mx + $mw * 0.14
        $barW = $mw * 0.72
        Fill-Rounded $g $tAccent $barX ($my + $mh * 0.22) ($mw * 0.22) $barH ($barH / 2)
        Fill-Rounded $g (Blend-Color $tSurface $tText 0.18) $barX ($my + $mh * 0.62) $barW $barH ($barH / 2)
        Fill-RoundedGradient $g $tAccent $tAccent2 0 $barX ($my + $mh * 0.62) ($barW * 0.62) $barH ($barH / 2)
        Draw-Text $g $item.Text (Get-FontCached 'Segoe UI' $fs.Small $true) $tText $b.X ($b.Y + $b.H * 0.60) $b.W ($b.H * 0.36) 'Center'
        if ($selected) {
            Stroke-Rounded $g $p.Accent (3 * $u) $b.X $b.Y $b.W $b.H $radius
            $badge = 20 * $u
            $bx = $b.X + $b.W - $badge - 7 * $u
            $by = $b.Y + 7 * $u
            Fill-Rounded $g $p.Accent $bx $by $badge $badge ($badge / 2)
            $pen = New-Object System.Drawing.Pen($p.OnAccent, [single][math]::Max(1.5, 2.2 * $u))
            $pen.StartCap = [System.Drawing.Drawing2D.LineCap]::Round
            $pen.EndCap = [System.Drawing.Drawing2D.LineCap]::Round
            try {
                $g.DrawLine($pen, [single]($bx + $badge * 0.26), [single]($by + $badge * 0.53), [single]($bx + $badge * 0.44), [single]($by + $badge * 0.70))
                $g.DrawLine($pen, [single]($bx + $badge * 0.44), [single]($by + $badge * 0.70), [single]($bx + $badge * 0.76), [single]($by + $badge * 0.32))
            } finally { $pen.Dispose() }
        } else {
            Stroke-Rounded $g $p.Border $line $b.X $b.Y $b.W $b.H $radius
        }
        if ($isHover -and !$selected) { Stroke-Rounded $g (Get-Alpha $p.Accent 150) (2 * $u) $b.X $b.Y $b.W $b.H $radius }
    }
    elseif ($kind -eq 'field') {
        $control = $script:SettingsUi[[string]$item.Value]
        $focused = ($control -and $control.Focused)
        Fill-Rounded $g (Get-FieldBg $p) $b.X $b.Y $b.W $b.H (12 * $u)
        if ($focused) { Stroke-Rounded $g $p.Accent (2 * $u) $b.X $b.Y $b.W $b.H (12 * $u) }
        else { Stroke-Rounded $g $p.Border $line $b.X $b.Y $b.W $b.H (12 * $u) }
    }
}

function Draw-Settings($g, [double]$FormW, [double]$FormH) {
    if ($FormW -lt 200 -or $FormH -lt 200) { return }
    $p = Get-Palette
    $L = Get-SettingsLayout $FormW $FormH
    $u = $L.U
    $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
    $g.TextRenderingHint = [System.Drawing.Text.TextRenderingHint]::AntiAliasGridFit
    $g.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic

    $bgRect = New-Object System.Drawing.RectangleF(0, 0, [single]$FormW, [single]$FormH)
    $bgBrush = New-Object System.Drawing.Drawing2D.LinearGradientBrush($bgRect, $p.BgGlow, $p.Bg, [single]65)
    try { $g.FillRectangle($bgBrush, $bgRect) } finally { $bgBrush.Dispose() }

    # header: Coach (a different pose on every tab), title and a one-line hint
    Draw-Logo $g $L.Logo.X $L.Logo.Y $L.Logo.W $p ([int]$script:SetTabPoses[$script:SetTab])
    $t = $L.TitleBox
    $s = $L.SubBox
    Draw-Text $g 'Settings' (Get-FontCached 'Segoe UI' $L.Fs.Title $true) $p.Text $t.X $t.Y $t.W $t.H 'Left'
    Draw-Text $g ([string]$script:SetTabHints[$script:SetTab]) (Get-FontCached 'Segoe UI' $L.Fs.Sub $false) $p.Muted $s.X $s.Y $s.W $s.H 'Left'

    $c = $L.Card
    Fill-RoundedGradient $g $p.CardTop $p.Surface 90 $c.X $c.Y $c.W $c.H (26 * $u)
    Stroke-Rounded $g $p.Border ([math]::Max(1.0, $u)) $c.X $c.Y $c.W $c.H (26 * $u)

    foreach ($item in $L.Items) { Draw-SettingsItem $g $p $L $item }
}

# ---- Text boxes: the only real controls; they are positioned from the same layout ----

function New-SettingsTextBox([string]$Text, [bool]$Multiline) {
    $box = New-Object System.Windows.Forms.TextBox
    $box.BorderStyle = [System.Windows.Forms.BorderStyle]::None
    $box.Text = $Text
    $box.Visible = $false
    if ($Multiline) {
        $box.Multiline = $true
        $box.ScrollBars = [System.Windows.Forms.ScrollBars]::Vertical
        $box.AcceptsReturn = $true
        $box.WordWrap = $true
    }
    $box.Add_GotFocus({ if ($script:SettingsForm) { $script:SettingsForm.Invalidate() } })
    $box.Add_LostFocus({ if ($script:SettingsForm) { $script:SettingsForm.Invalidate() } })
    return $box
}

function Update-SettingsFields {
    if (!$script:SettingsForm -or $script:SettingsForm.IsDisposed -or $script:SettingsUi.Count -eq 0) { return }
    $size = $script:SettingsForm.ClientSize
    if ($size.Width -lt 200 -or $size.Height -lt 200) { return }
    $L = Get-SettingsLayout $size.Width $size.Height
    $p = Get-Palette
    $fieldBg = Get-FieldBg $p
    $wantPx = [int][math]::Round($L.Fs.Field)
    if ($wantPx -ne $script:SetFontPx) {
        $newFont = New-Object System.Drawing.Font('Segoe UI', [single]$wantPx, [System.Drawing.FontStyle]::Regular, [System.Drawing.GraphicsUnit]::Pixel)
        foreach ($name in @($script:SettingsUi.Keys)) { $script:SettingsUi[$name].Font = $newFont }
        if ($script:SetFont) { $script:SetFont.Dispose() }
        $script:SetFont = $newFont
        $script:SetFontPx = $wantPx
    }
    foreach ($control in @($script:SettingsUi.Values)) { $control.Visible = $false }
    foreach ($item in $L.Items) {
        if ($item.Kind -ne 'field') { continue }
        $control = $script:SettingsUi[[string]$item.Value]
        $b = $item.Box
        $padX = 14 * $L.U
        $control.BackColor = $fieldBg
        $control.ForeColor = $p.Text
        if ($control.Multiline) {
            $control.SetBounds([int]($b.X + $padX), [int]($b.Y + 10 * $L.U), [int][math]::Max(20, $b.W - 2 * $padX), [int][math]::Max(20, $b.H - 20 * $L.U))
        } else {
            $control.Width = [int][math]::Max(20, $b.W - 2 * $padX)
            $control.Left = [int]($b.X + $padX)
            $control.Top = [int]($b.Y + ($b.H - $control.Height) / 2)
        }
        $control.Visible = $true
    }
}

# ---- Actions ----

# Colors and text size are previewed live; Cancel puts the saved ones back.
function Apply-SettingsPreview {
    $found = @($script:Themes | Where-Object { $_.Name -eq [string]$script:SetValues.Theme }) | Select-Object -First 1
    if ($found) { $script:Theme = $found }
    $script:Settings.TextScale = [int]$script:SetValues.TextScale
    Set-MainColors
    if ($script:SettingsForm -and !$script:SettingsForm.IsDisposed) {
        $script:SettingsForm.BackColor = Get-Color $script:Theme.Background
        Update-SettingsFields
        $script:SettingsForm.Invalidate()
    }
}

function Restore-SettingsPreview {
    if ($script:SetOriginal) {
        $script:Theme = $script:SetOriginal.Theme
        $script:Settings.TextScale = $script:SetOriginal.TextScale
        Set-MainColors
        Update-Display
    }
}

function Step-SettingValue([string]$Key, [int]$Direction, [bool]$Big) {
    $limits = @{ FocusMinutes = @(1, 360); BreakMinutes = @(1, 120); LongBreakEvery = @(0, 20); LongBreakMinutes = @(1, 180) }
    $amount = 1
    if ($Big) { $amount = 5 }
    $value = [int]$script:SetValues[$Key] + $Direction * $amount
    $value = [math]::Max([int]$limits[$Key][0], [math]::Min([int]$limits[$Key][1], $value))
    $script:SetValues[$Key] = [int]$value
    # Changing a number by hand makes it your own routine.
    $script:SetValues['Profile'] = 'Custom'
}

function Save-SettingsForm {
    $v = $script:SetValues
    $ui = $script:SettingsUi
    $s = $script:Settings
    $s.Profile = [string]$v.Profile
    $s.FocusMinutes = [int]$v.FocusMinutes
    $s.BreakMinutes = [int]$v.BreakMinutes
    $s.LongBreakEvery = [int]$v.LongBreakEvery
    $s.LongBreakMinutes = [int]$v.LongBreakMinutes
    $s.StartAutomatically = [bool]$v.StartAutomatically
    $s.StartWithWindows = [bool]$v.StartWithWindows
    $s.StartMinimized = [bool]$v.StartMinimized
    $s.SoundEnabled = [bool]$v.SoundEnabled
    $s.ShowSeconds = [bool]$v.ShowSeconds
    $s.Theme = [string]$v.Theme
    $s.ReminderMode = [string]$v.ReminderMode
    $s.TextScale = [int]$v.TextScale
    $brand = $ui['Brand'].Text.Trim()
    if ([string]::IsNullOrWhiteSpace($brand)) { $brand = 'PLANIFIXATOR' }
    $s.BrandName = $brand
    $s.CustomBackgroundImage = $ui['Image'].Text.Trim()
    $s.BreakTitle = $ui['Title'].Text.Trim()
    $s.BreakSubtitle = $ui['Subtitle'].Text.Trim()
    $newMessages = @($ui['Messages'].Text -split "`r?`n" | ForEach-Object { $_.Trim() } | Where-Object { $_ })
    if ($newMessages.Count -eq 0) { $newMessages = @('Stand up, stretch and rest your eyes') }
    $s.Messages = $newMessages
    $script:SettingsSaved = $true
    Save-Settings
    Set-Startup ([bool]$s.StartWithWindows)
    $script:Theme = Select-Theme
    Set-MainColors
    Update-Display
    if ($script:Tray) {
        $cheer = @('Saved! Coach flexes approvingly.', 'All set. Coach approves!', 'Saved. Looking strong!', 'Done! Now go be wonderful.') | Get-Random
        try { $script:Tray.ShowBalloonTip(2500, 'Planifixator', [string]$cheer, [System.Windows.Forms.ToolTipIcon]::None) } catch { }
    }
    $script:SettingsForm.Close()
}

function Invoke-SettingsAction([string]$Id) {
    $colon = $Id.IndexOf(':')
    $verb = $Id
    $arg = ''
    if ($colon -ge 0) { $verb = $Id.Substring(0, $colon); $arg = $Id.Substring($colon + 1) }
    $big = (([System.Windows.Forms.Control]::ModifierKeys -band [System.Windows.Forms.Keys]::Shift) -ne 0)
    if ($verb -eq 'tab') {
        $script:SetTab = [int]$arg
        Update-SettingsFields
    }
    elseif ($verb -eq 'preset') {
        $script:SetValues['Profile'] = $arg
        if ($arg -ne 'Custom') {
            $preset = @($script:Profiles | Where-Object { $_.Name -eq $arg }) | Select-Object -First 1
            if ($preset) {
                $script:SetValues['FocusMinutes'] = [int]$preset.FocusMinutes
                $script:SetValues['BreakMinutes'] = [int]$preset.BreakMinutes
                $script:SetValues['LongBreakEvery'] = [int]$preset.LongBreakEvery
                $script:SetValues['LongBreakMinutes'] = [int]$preset.LongBreakMinutes
            }
        }
    }
    elseif ($verb -eq 'dec') { Step-SettingValue $arg (-1) $big }
    elseif ($verb -eq 'inc') { Step-SettingValue $arg 1 $big }
    elseif ($verb -eq 'sw') { $script:SetValues[$arg] = -not [bool]$script:SetValues[$arg] }
    elseif ($verb -eq 'theme') { $script:SetValues['Theme'] = $arg; Apply-SettingsPreview }
    elseif ($verb -eq 'mode') { $script:SetValues['ReminderMode'] = $arg }
    elseif ($verb -eq 'size') { $script:SetValues['TextScale'] = [int]$arg; Apply-SettingsPreview }
    elseif ($verb -eq 'browse') {
        $picker = New-Object System.Windows.Forms.OpenFileDialog
        $picker.Filter = 'Image files|*.png;*.jpg;*.jpeg;*.bmp'
        if ($picker.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) { $script:SettingsUi['Image'].Text = $picker.FileName }
        $picker.Dispose()
    }
    elseif ($verb -eq 'clear') { $script:SettingsUi['Image'].Text = '' }
    elseif ($verb -eq 'cancel') { $script:SettingsForm.Close(); return }
    elseif ($verb -eq 'save') { Save-SettingsForm; return }
    $script:SettingsForm.Invalidate()
}

function Open-Settings {
    if ($script:SettingsForm -and !$script:SettingsForm.IsDisposed) {
        $script:SettingsForm.Activate(); return
    }
    $s = $script:Settings
    $script:SetTab = 0
    $script:SetHover = ''
    $script:SetPressed = ''
    $script:SetLayout = $null
    $script:SetLayoutKey = ''
    $script:SettingsSaved = $false
    $script:SetOriginal = @{ Theme = $script:Theme; TextScale = [int]$s.TextScale }
    $mode = [string]$s.ReminderMode
    if (@('Both', 'Large popup', 'Full screen') -notcontains $mode) { $mode = 'Both' }
    $script:SetValues = @{
        Profile = [string]$s.Profile
        FocusMinutes = [int]$s.FocusMinutes
        BreakMinutes = [int]$s.BreakMinutes
        LongBreakEvery = [int]$s.LongBreakEvery
        LongBreakMinutes = [int]$s.LongBreakMinutes
        StartAutomatically = [bool]$s.StartAutomatically
        StartWithWindows = [bool]$s.StartWithWindows
        StartMinimized = [bool]$s.StartMinimized
        SoundEnabled = [bool]$s.SoundEnabled
        ShowSeconds = [bool]$s.ShowSeconds
        Theme = [string]$s.Theme
        ReminderMode = $mode
        TextScale = [int]$s.TextScale
    }
    $script:SettingsUi = @{
        Brand = (New-SettingsTextBox ([string]$s.BrandName) $false)
        Title = (New-SettingsTextBox ([string]$s.BreakTitle) $false)
        Subtitle = (New-SettingsTextBox ([string]$s.BreakSubtitle) $false)
        Image = (New-SettingsTextBox ([string]$s.CustomBackgroundImage) $false)
        Messages = (New-SettingsTextBox ((@($s.Messages) -join "`r`n")) $true)
    }

    $form = New-Object System.Windows.Forms.Form
    $script:SettingsForm = $form
    $form.Text = 'Planifixator Settings'
    $settingsIcon = Get-AppIcon
    if ($settingsIcon) { $form.Icon = $settingsIcon }
    $area = [System.Windows.Forms.Screen]::PrimaryScreen.WorkingArea
    $wanted = 780 * [math]::Max(1.0, [math]::Min(1.3, (Get-TextScale)))
    $height = [int][math]::Max(560, [math]::Min($area.Height * 0.92, $wanted))
    $width = [int][math]::Min($area.Width * 0.94, $height * 1.2)
    $form.StartPosition = [System.Windows.Forms.FormStartPosition]::CenterScreen
    $form.ClientSize = New-Object System.Drawing.Size($width, $height)
    $form.MinimumSize = New-Object System.Drawing.Size(700, 560)
    $form.FormBorderStyle = [System.Windows.Forms.FormBorderStyle]::Sizable
    $form.MaximizeBox = $true
    $form.MinimizeBox = $false
    $form.KeyPreview = $true
    $form.BackColor = Get-Color $script:Theme.Background
    Set-DoubleBuffered $form
    foreach ($control in @($script:SettingsUi.Values)) { $form.Controls.Add($control) }

    $form.Add_Paint({
        try {
            Draw-Settings $_.Graphics $script:SettingsForm.ClientSize.Width $script:SettingsForm.ClientSize.Height
        } catch {
            if (!$script:SetPaintErrorLogged) {
                $script:SetPaintErrorLogged = $true
                Write-ErrorLog 'settings paint' $_.Exception.Message ([string]$_.ScriptStackTrace)
            }
        }
    })
    $form.Add_Resize({ Update-SettingsFields; $script:SettingsForm.Invalidate() })
    $form.Add_Shown({ Update-SettingsFields; $script:SettingsForm.Invalidate() })
    $form.Add_MouseMove({
        $hit = Get-SettingsHit $_.X $_.Y
        if ($hit -ne $script:SetHover) {
            $script:SetHover = $hit
            if ($hit) { $script:SettingsForm.Cursor = [System.Windows.Forms.Cursors]::Hand }
            else { $script:SettingsForm.Cursor = [System.Windows.Forms.Cursors]::Default }
            $script:SettingsForm.Invalidate()
        }
    })
    $form.Add_MouseLeave({
        if ($script:SetHover -ne '' -or $script:SetPressed -ne '') {
            $script:SetHover = ''
            $script:SetPressed = ''
            $script:SettingsForm.Cursor = [System.Windows.Forms.Cursors]::Default
            $script:SettingsForm.Invalidate()
        }
    })
    $form.Add_MouseDown({
        if ($_.Button -eq [System.Windows.Forms.MouseButtons]::Left) {
            $script:SetPressed = Get-SettingsHit $_.X $_.Y
            $script:SettingsForm.Invalidate()
        }
    })
    $form.Add_MouseUp({
        $name = $script:SetPressed
        $script:SetPressed = ''
        $script:SettingsForm.Invalidate()
        if ($name -ne '' -and $name -eq (Get-SettingsHit $_.X $_.Y)) { Invoke-SettingsAction $name }
    })
    $form.Add_KeyDown({
        $typing = ($script:SettingsForm.ActiveControl -is [System.Windows.Forms.TextBoxBase])
        if ($_.Control -and $_.KeyCode -eq [System.Windows.Forms.Keys]::S) {
            $_.Handled = $true
            $_.SuppressKeyPress = $true
            Save-SettingsForm
        }
        elseif ($_.KeyCode -eq [System.Windows.Forms.Keys]::Escape -and !$typing) {
            $_.Handled = $true
            $script:SettingsForm.Close()
        }
    })
    $form.Add_FormClosing({ if (!$script:SettingsSaved) { Restore-SettingsPreview } })

    $form.ShowDialog() | Out-Null
    $form.Dispose()
    $script:SettingsForm = $null
    $script:SettingsUi = @{}
    if ($script:SetFont) { $script:SetFont.Dispose(); $script:SetFont = $null }
    $script:SetFontPx = 0
    $script:SetLayout = $null
}

# ------------------------------- Dashboard (main window) -------------------------------

# Every rectangle of the dashboard for a window of W x H pixels. Used for drawing AND for mouse hit-testing.
function Get-MainLayout([double]$W, [double]$H) {
    $u = [math]::Max(0.6, [math]::Min($W / 900.0, $H / 650.0))
    $ts = Get-TextScale
    $s = $u * [math]::Max(1.0, $ts)
    $m = 28 * $u
    $gap = 16 * $u
    $logo = 76 * $u
    $cardTop = $m + $logo + 18 * $u
    $footerH = 26 * $s
    $footerY = $H - 18 * $u - $footerH
    $chipsH = 76 * $s
    $chipsY = $footerY - 12 * $u - $chipsH
    $btnH = 60 * $s
    $btnY = $chipsY - 16 * $u - $btnH
    $cardH = [math]::Max(180 * $u, $btnY - 18 * $u - $cardTop)
    $contentW = $W - 2 * $m
    $colW = ($contentW - 2 * $gap) / 3
    return [pscustomobject]@{
        U = $u; K = ($u * $ts); M = $m; Gap = $gap; Logo = $logo
        Card = (New-Box $m $cardTop $contentW $cardH)
        BtnPause = (New-Box $m $btnY $colW $btnH)
        BtnBreak = (New-Box ($m + $colW + $gap) $btnY $colW $btnH)
        BtnSettings = (New-Box ($m + 2 * ($colW + $gap)) $btnY $colW $btnH)
        ChipsY = $chipsY; ChipsH = $chipsH; ColW = $colW; FooterY = $footerY; FooterH = $footerH
    }
}

function Draw-Main($g, [double]$W, [double]$H) {
    if ($W -lt 50 -or $H -lt 50) { return }
    if ($script:FontCache.Count -gt 60) { Clear-FontCache }
    $p = Get-Palette
    $L = Get-MainLayout $W $H
    $u = $L.U
    $k = $L.K
    $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
    $g.TextRenderingHint = [System.Drawing.Text.TextRenderingHint]::AntiAliasGridFit
    $g.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic

    # Page background: a soft diagonal glow of the accent color fading into the base color.
    $bgRect = New-Object System.Drawing.RectangleF(0, 0, [single]$W, [single]$H)
    $bgBrush = New-Object System.Drawing.Drawing2D.LinearGradientBrush($bgRect, $p.BgGlow, $p.Bg, [single]65)
    try { $g.FillRectangle($bgBrush, $bgRect) } finally { $bgBrush.Dispose() }

    $paused = [bool]$script:Paused
    $isBreak = ($script:Mode -eq 'BREAK')
    $stateText = 'FOCUS SESSION'
    $stateColor = $p.Accent
    if ($paused) { $stateText = 'PAUSED'; $stateColor = $p.Muted }
    elseif ($isBreak) { $stateText = 'BREAK TIME'; $stateColor = $p.Accent2 }

    # ---- Header: logo, brand, tagline and status pill (positions measured, so nothing overlaps) ----
    Draw-Logo $g $L.M $L.M $L.Logo $p (Get-MascotPose)
    $brandFont = Get-FontCached 'Segoe UI' (34 * $k) $true
    $tagFont = Get-FontCached 'Segoe UI' (13.5 * $k) $false
    $pillFont = Get-FontCached 'Segoe UI' (14 * $k) $true
    $brandH = $brandFont.GetHeight($g)
    $tagH = $tagFont.GetHeight($g)
    $pillW = $g.MeasureString($stateText, $pillFont).Width + 54 * $u
    $pillH = $pillFont.GetHeight($g) + 16 * $u
    $pillX = $W - $L.M - $pillW
    $pillY = $L.M + ($L.Logo - $pillH) / 2
    $textX = $L.M + $L.Logo + 18 * $u
    $textW = [math]::Max(50, $pillX - $textX - 14 * $u)
    $blockY = $L.M + ($L.Logo - $brandH - $tagH) / 2
    Draw-Text $g ([string]$script:Settings.BrandName) $brandFont $p.Text $textX $blockY $textW $brandH 'Left'
    Draw-Text $g 'FOCUS WELL  •  TAKE REGULAR BREAKS  •  FEEL BETTER' $tagFont $p.Muted $textX ($blockY + $brandH) $textW $tagH 'Left'
    Fill-Rounded $g (Get-Alpha $stateColor 40) $pillX $pillY $pillW $pillH ($pillH / 2)
    Stroke-Rounded $g (Get-Alpha $stateColor 150) ([math]::Max(1.0, $u)) $pillX $pillY $pillW $pillH ($pillH / 2)
    $dot = $pillH * 0.30
    $dotBrush = New-Object System.Drawing.SolidBrush($stateColor)
    try { $g.FillEllipse($dotBrush, [single]($pillX + 16 * $u), [single]($pillY + ($pillH - $dot) / 2), [single]$dot, [single]$dot) } finally { $dotBrush.Dispose() }
    Draw-Text $g $stateText $pillFont $stateColor ($pillX + 32 * $u) $pillY ($pillW - 38 * $u) $pillH 'Left'

    # ---- Card: state, big countdown, progress and hint ----
    $c = $L.Card
    Fill-RoundedGradient $g $p.CardTop $p.Surface 90 $c.X $c.Y $c.W $c.H (28 * $u)
    Stroke-Rounded $g $p.Border ([math]::Max(1.0, $u)) $c.X $c.Y $c.W $c.H (28 * $u)
    $stateFont = Get-FontCached 'Segoe UI' (16 * $k) $true
    $hintFont = Get-FontCached 'Segoe UI' (18 * $k) $false
    $stateH = $stateFont.GetHeight($g)
    $hintH = $hintFont.GetHeight($g)
    $pad = 22 * $u
    $progH = [math]::Max(8.0, 12 * $u)
    $g1 = 2 * $u
    $g2 = 8 * $u
    $g3 = 16 * $u
    # The countdown takes whatever vertical room is left, limited by the card width.
    $timerLine = [math]::Max(60 * $u, $c.H - 2 * $pad - $stateH - $hintH - $progH - $g1 - $g2 - $g3)
    $timerPx = [math]::Min($timerLine / 1.36, $c.W * 0.24)
    $timerFont = Get-FontCached 'Segoe UI' $timerPx $true
    $timerColor = $p.Text
    if ($paused) { $timerColor = $p.Muted }

    $y = $c.Y + $pad
    Draw-Text $g $stateText $stateFont $stateColor $c.X $y $c.W $stateH 'Center'
    $y = $y + $stateH + $g1
    Draw-Text $g (Format-Remaining $script:Remaining) $timerFont $timerColor $c.X $y $c.W $timerLine 'Center'
    $y = $y + $timerLine + $g2

    $duration = [int]$script:Settings.FocusMinutes
    if ($isBreak) {
        if ($script:CurrentLongBreak) { $duration = [int]$script:Settings.LongBreakMinutes } else { $duration = [int]$script:Settings.BreakMinutes }
    }
    if ($duration -lt 1) { $duration = 1 }
    $fraction = [math]::Max(0.0, [math]::Min(1.0, 1.0 - ([double]$script:Remaining / ($duration * 60.0))))
    $trackW = [math]::Min($c.W * 0.64, 640 * $u)
    $trackX = $c.X + ($c.W - $trackW) / 2
    Fill-Rounded $g $p.Track $trackX $y $trackW $progH ($progH / 2)
    $fillW = $trackW * $fraction
    if ($fillW -ge $progH) {
        if ($paused) { Fill-Rounded $g $p.Muted $trackX $y $fillW $progH ($progH / 2) }
        else { Fill-RoundedGradient $g $p.Accent $p.Accent2 0 $trackX $y $fillW $progH ($progH / 2) }
    }
    $y = $y + $progH + $g3
    $hintText = Get-FunLine
    Draw-Text $g $hintText $hintFont $p.Muted ($c.X + $pad) $y ($c.W - 2 * $pad) $hintH 'Center'

    # ---- Buttons ----
    $btnPx = 18 * $k
    $pauseText = 'Pause'
    if ($paused) { $pauseText = 'Resume' }
    $breakText = 'Take a break now'
    if ($isBreak) { $breakText = 'End break' }
    Draw-Button $g $p $pauseText $L.BtnPause $false ([string]$script:Hover -eq 'pause') ([string]$script:Pressed -eq 'pause') $btnPx
    Draw-Button $g $p $breakText $L.BtnBreak $true ([string]$script:Hover -eq 'break') ([string]$script:Pressed -eq 'break') $btnPx
    Draw-Button $g $p 'Settings' $L.BtnSettings $false ([string]$script:Hover -eq 'settings') ([string]$script:Pressed -eq 'settings') $btnPx

    # ---- Today's statistics ----
    $capFont = Get-FontCached 'Segoe UI' (12 * $k) $true
    $valFont = Get-FontCached 'Segoe UI' (26 * $k) $true
    $capH = $capFont.GetHeight($g)
    $valH = $valFont.GetHeight($g)
    $focusMins = [int][math]::Floor([double]$script:Stats.FocusSeconds / 60)
    $breakMins = [int][math]::Floor([double]$script:Stats.BreakSeconds / 60)
    $sessions = [int]$script:Stats.CompletedSessions
    $captions = @('FOCUSED TODAY', 'BREAK TIME', 'SESSIONS DONE')
    $values = @("$focusMins min", "$breakMins min", "$sessions")
    for ($i = 0; $i -lt 3; $i++) {
        $chipX = $L.M + $i * ($L.ColW + $L.Gap)
        Fill-Rounded $g $p.Surface $chipX $L.ChipsY $L.ColW $L.ChipsH (20 * $u)
        Stroke-Rounded $g $p.Border ([math]::Max(1.0, $u)) $chipX $L.ChipsY $L.ColW $L.ChipsH (20 * $u)
        $top = $L.ChipsY + ($L.ChipsH - $capH - $valH) / 2
        Draw-Text $g $captions[$i] $capFont $p.Muted $chipX $top $L.ColW $capH 'Center'
        Draw-Text $g $values[$i] $valFont $p.Text $chipX ($top + $capH) $L.ColW $valH 'Center'
    }

    $footFont = Get-FontCached 'Segoe UI' (13 * $k) $false
    Draw-Text $g 'Space: pause   •   B: break   •   S: settings   •   Esc: hide to tray' $footFont $p.Muted $L.M $L.FooterY ($W - 2 * $L.M) $L.FooterH 'Center'
}

function Get-MainHit([double]$X, [double]$Y) {
    $size = $script:MainForm.ClientSize
    $L = Get-MainLayout $size.Width $size.Height
    if (Test-InBox $L.BtnPause $X $Y) { return 'pause' }
    if (Test-InBox $L.BtnBreak $X $Y) { return 'break' }
    if (Test-InBox $L.BtnSettings $X $Y) { return 'settings' }
    return ''
}

function Invoke-MainAction([string]$Name) {
    if ($Name -eq 'pause') { Toggle-Pause }
    elseif ($Name -eq 'break') { if ($script:Mode -eq 'BREAK') { End-Break } else { Start-Break $true } }
    elseif ($Name -eq 'settings') { Open-Settings }
}

function Create-MainWindow {
    $form = New-Object System.Windows.Forms.Form
    $script:MainForm = $form
    $form.Text = 'Planifixator'
    $windowIcon = Get-AppIcon
    if ($windowIcon) { $form.Icon = $windowIcon }
    # Open at a size that suits this screen; the window can be resized and everything scales with it.
    $area = [System.Windows.Forms.Screen]::PrimaryScreen.WorkingArea
    $height = [int][math]::Max(600, [math]::Min($area.Height * 0.80, 940))
    $width = [int][math]::Min($area.Width * 0.92, $height * 1.42)
    $form.StartPosition = [System.Windows.Forms.FormStartPosition]::CenterScreen
    $form.ClientSize = New-Object System.Drawing.Size($width, $height)
    $form.MinimumSize = New-Object System.Drawing.Size(720, 560)
    $form.FormBorderStyle = [System.Windows.Forms.FormBorderStyle]::Sizable
    $form.MaximizeBox = $true
    $form.KeyPreview = $true
    $form.BackColor = Get-Color $script:Theme.Background
    $form.Opacity = 0
    Set-DoubleBuffered $form

    $form.Add_Paint({
        try {
            $g = $_.Graphics
            $w = $script:MainForm.ClientSize.Width
            $h = $script:MainForm.ClientSize.Height
            Draw-Main $g $w $h
        } catch {
            if (!$script:PaintErrorLogged) {
                $script:PaintErrorLogged = $true
                Write-ErrorLog 'paint' $_.Exception.Message ([string]$_.ScriptStackTrace)
            }
        }
    })
    $form.Add_Resize({ $script:MainForm.Invalidate() })
    $form.Add_MouseMove({
        $hit = Get-MainHit $_.X $_.Y
        if ($hit -ne $script:Hover) {
            $script:Hover = $hit
            if ($hit) { $script:MainForm.Cursor = [System.Windows.Forms.Cursors]::Hand }
            else { $script:MainForm.Cursor = [System.Windows.Forms.Cursors]::Default }
            $script:MainForm.Invalidate()
        }
    })
    $form.Add_MouseLeave({
        if ($script:Hover -ne '' -or $script:Pressed -ne '') {
            $script:Hover = ''
            $script:Pressed = ''
            $script:MainForm.Cursor = [System.Windows.Forms.Cursors]::Default
            $script:MainForm.Invalidate()
        }
    })
    $form.Add_MouseDown({
        if ($_.Button -eq [System.Windows.Forms.MouseButtons]::Left) {
            $script:Pressed = Get-MainHit $_.X $_.Y
            $script:MainForm.Invalidate()
        }
    })
    $form.Add_MouseUp({
        $name = $script:Pressed
        $script:Pressed = ''
        $script:MainForm.Invalidate()
        if ($name -ne '' -and $name -eq (Get-MainHit $_.X $_.Y)) { Invoke-MainAction $name }
    })
    $form.Add_KeyDown({
        $key = $_.KeyCode
        if ($key -eq [System.Windows.Forms.Keys]::Space) { $_.Handled = $true; Toggle-Pause }
        elseif ($key -eq [System.Windows.Forms.Keys]::B) { $_.Handled = $true; Invoke-MainAction 'break' }
        elseif ($key -eq [System.Windows.Forms.Keys]::S) { $_.Handled = $true; Invoke-MainAction 'settings' }
        elseif ($key -eq [System.Windows.Forms.Keys]::Escape) { $_.Handled = $true; Hide-Main }
    })
    $form.Add_Shown({
        if ($script:ShowAtStartup) {
            $script:MainForm.Opacity = 1
            $script:MainForm.ShowInTaskbar = $true
            Update-Display
        } else {
            Hide-Main
        }
    })
    # X hides the window to the tray, but never blocks Exit or a Windows sign-out/shutdown.
    $form.Add_FormClosing({
        if (!$script:Exiting -and $_.CloseReason -eq [System.Windows.Forms.CloseReason]::UserClosing) {
            $_.Cancel = $true
            Hide-Main
        }
    })
}

function Initialize-App {
    if (!(Test-Path $script:DataDir)) { New-Item -ItemType Directory -Path $script:DataDir -Force | Out-Null }
    $defaults = Get-DefaultSettings
    $script:Settings = Read-Json $script:SettingsFile $defaults
    $script:Profiles = @(Read-JsonList (Join-Path $script:AppDir 'profiles.json'))
    $script:Themes = @(Read-JsonList (Join-Path $script:AppDir 'templates.json'))
    $hadDefaultsVersion = ($null -ne $script:Settings.PSObject.Properties['DefaultsVersion'])
    foreach ($property in $defaults.PSObject.Properties) {
        if ($null -eq $script:Settings.PSObject.Properties[$property.Name]) {
            $script:Settings | Add-Member -NotePropertyName $property.Name -NotePropertyValue $property.Value
        }
    }
    if (!$script:Settings.Messages -or $script:Settings.Messages.Count -eq 0) { $script:Settings.Messages = @('Stand up, stretch and rest your eyes') }
    if (!$hadDefaultsVersion) {
        # Version 1.3.0 brought playful default texts. Swap the old defaults for them, but never texts the user edited.
        $oldMessages = @('Rest your eyes: look into the distance', 'Stand up and stretch your shoulders', 'Walk for a few minutes and hydrate', 'Relax your hands and wrists', 'Take a few slow breaths before returning')
        if ((@($script:Settings.Messages) -join '|') -eq ($oldMessages -join '|')) { $script:Settings.Messages = @($defaults.Messages) }
        if ([string]$script:Settings.BreakSubtitle -eq 'Stand up • Stretch • Move • Hydrate') { $script:Settings.BreakSubtitle = [string]$defaults.BreakSubtitle }
    }
    Save-Settings
    $script:Theme = Select-Theme
    $script:Stats = Load-Stats
    $script:Remaining = [math]::Max(1, [int]$script:Settings.FocusMinutes) * 60
    $script:Paused = -not [bool]$script:Settings.StartAutomatically
    Set-Startup ([bool]$script:Settings.StartWithWindows)

    Create-MainWindow
    Build-Tray

    $script:Clock = New-Object System.Windows.Forms.Timer
    $script:Clock.Interval = 1000
    $script:Clock.Add_Tick({
        if ($script:ShowSignal.WaitOne(0)) { Show-Main }
        if (!$script:Paused) {
            $currentDay = (Get-Date).ToString('yyyy-MM-dd')
            if ($script:Stats.Date -ne $currentDay) {
                $script:Stats = [pscustomobject]@{ Date = $currentDay; FocusSeconds = 0; BreakSeconds = 0; CompletedSessions = 0 }
                Save-Stats
            }
            $script:Remaining--
            if ($script:Mode -eq 'FOCUS') { $script:Stats.FocusSeconds++ } else { $script:Stats.BreakSeconds++ }
            $script:SecondsSinceSave++
            if ($script:SecondsSinceSave -ge 120) { Save-Stats; $script:SecondsSinceSave = 0 }

            if ($script:Remaining -le 0) {
                if ($script:Mode -eq 'FOCUS') {
                    $script:Stats.CompletedSessions++
                    Save-Stats
                    Start-Break $false
                    if ($script:Tray) {
                        $script:Tray.BalloonTipTitle = 'Movement break time'
                        $script:Tray.BalloonTipText = 'Your focus session is complete. Stand up, move and rest your eyes.'
                        $script:Tray.ShowBalloonTip(5000)
                    }
                } else {
                    End-Break
                    if ($script:Tray) {
                        $script:Tray.BalloonTipTitle = 'Break complete'
                        $script:Tray.BalloonTipText = 'Your next focus session has started.'
                        $script:Tray.ShowBalloonTip(4000)
                    }
                }
            }
        }
        Update-Display
    })
    $script:Clock.Start()
    Update-Display
    $script:ShowAtStartup = [bool]($ShowWindow -or !$script:Settings.StartMinimized)
}

try {
    [System.Windows.Forms.Application]::SetUnhandledExceptionMode([System.Windows.Forms.UnhandledExceptionMode]::CatchException)
    [System.Windows.Forms.Application]::add_ThreadException({
        param($sender, $e)
        $trace = if ($e.Exception.ErrorRecord) { [string]$e.Exception.ErrorRecord.ScriptStackTrace } else { [string]$e.Exception.StackTrace }
        Write-ErrorLog 'event handler' $e.Exception.Message $trace
        if (!$script:ErrorShown) {
            $script:ErrorShown = $true
            [System.Windows.Forms.MessageBox]::Show("Planifixator hit a problem but keeps running:`r`n$($e.Exception.Message)`r`n`r`nDetails: $script:DataDir\error.log", 'Planifixator', [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Warning) | Out-Null
        }
    })
} catch { }

try {
    Initialize-App
    [void][System.Windows.Forms.Application]::Run($script:MainForm)
} catch {
    Write-ErrorLog 'startup' $_.Exception.Message ([string]$_.ScriptStackTrace)
    [System.Windows.Forms.MessageBox]::Show("Planifixator could not start:`r`n$($_.Exception.Message)`r`n`r`nDetails: $script:DataDir\error.log", 'Planifixator error', [System.Windows.Forms.MessageBoxButtons]::OK, [System.Windows.Forms.MessageBoxIcon]::Error) | Out-Null
} finally {
    Save-Stats
    if ($script:Tray) { $script:Tray.Visible = $false; $script:Tray.Dispose() }
    Close-Reminder
    if ($script:MascotCache) { $script:MascotCache.Dispose() }
    foreach ($frame in @($script:PoseFrames)) { if ($frame) { $frame.Dispose() } }
    if ($script:MeasureG) { $script:MeasureG.Dispose() }
    Clear-FontCache
    foreach ($format in @($script:StringFormats.Values)) { $format.Dispose() }
    foreach ($icon in @($script:Icons.Values)) { if ($icon) { $icon.Dispose() } }
    if ($script:IsPrimary) { try { $script:InstanceMutex.ReleaseMutex() } catch { } }
}
