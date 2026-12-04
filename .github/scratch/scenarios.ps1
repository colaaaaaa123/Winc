$ErrorActionPreference = 'Stop'
$root = (Resolve-Path "$PSScriptRoot/../..").Path
$version = (& node "$root/release/common/version.mjs").Trim()
$release = "$root/target/$env:TARGET/release"
$after = (Resolve-Path "$release/bundle/nsis/Winc-$version-windows-x64-setup.exe").Path
$before = "$env:RUNNER_TEMP\before-setup.exe"
$out = Join-Path $env:RUNNER_TEMP 'scratch'
New-Item -ItemType Directory -Force $out | Out-Null
$dir = Join-Path $env:RUNNER_TEMP 'scratch install'
$registered = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\winc'
$failures = 0
function Note([string]$text) { Write-Host $text; Add-Content "$out/results.txt" $text }
function Expect([bool]$ok, [string]$text) {
    if ($ok) { Note "PASS $text" } else { Note "FAIL $text"; $script:failures++ }
}
function Run([string]$file, [string]$arguments) {
    $watch = [Diagnostics.Stopwatch]::StartNew()
    $p = Start-Process -FilePath $file -ArgumentList $arguments -Wait -PassThru
    @{ Code = $p.ExitCode; Seconds = [math]::Round($watch.Elapsed.TotalSeconds, 1) }
}
function Same([string]$file) { (Get-FileHash "$dir/$file").Hash -eq (Get-FileHash "$release/$file").Hash }
Add-Type -AssemblyName System.Drawing, System.Windows.Forms
$shell = New-Object -ComObject WScript.Shell
function Save-Screen([string]$name) {
    $bounds = [Windows.Forms.Screen]::PrimaryScreen.Bounds
    $bitmap = New-Object Drawing.Bitmap $bounds.Width, $bounds.Height
    $graphics = [Drawing.Graphics]::FromImage($bitmap)
    $graphics.CopyFromScreen($bounds.Location, [Drawing.Point]::Empty, $bounds.Size)
    $bitmap.Save("$out/$name.png")
    $graphics.Dispose(); $bitmap.Dispose()
}
function Send([Diagnostics.Process]$p, [string]$keys) {
    $null = $shell.AppActivate($p.Id)
    Start-Sleep -Milliseconds 500
    [Windows.Forms.SendKeys]::SendWait($keys)
    Start-Sleep -Milliseconds 1500
}
# Starts an interactive installation and clicks through to the installation page.
function Start-Interactive([string]$setup) {
    $p = Start-Process -FilePath $setup -ArgumentList "/D=$dir" -PassThru
    $null = $p.Handle
    Start-Sleep -Seconds 4
    foreach ($page in 1..4) { Send $p '{ENTER}' }
    Start-Sleep -Seconds 2
    $p
}

$r = Run $after "/S /D=$dir"
Expect ($r.Code -eq 0) "fresh silent installation: exit $($r.Code)"

# Winc running from the installation; its executable is marked so that a replacement shows.
[IO.File]::AppendAllText("$dir/winc.exe", "`0")
$winc = Start-Process -FilePath "$dir\winc.exe" -PassThru
Start-Sleep -Seconds 10
$real = -not $winc.HasExited
Note "real winc.exe still running after 10 s: $real"
$hold = $null
if (-not $real) {
    $hold = [IO.File]::Open("$dir\winc.exe", 'Open', 'Read', 'Read')
    Note 'holding winc.exe open for reading instead'
}
Save-Screen '0-winc-running'

$r = Run "$dir\uninstall.exe" '/S'
Start-Sleep -Seconds 7
Expect ((Test-Path "$dir/winc-pty.exe") -and (Test-Path "$dir/uninstall.exe") -and (Test-Path $registered)) "after: silent uninstallation of a running Winc removes nothing (exit $($r.Code), $($r.Seconds) s)"

Remove-Item -LiteralPath "$dir/NOTICE"
$r = Run $before "/S /D=$dir"
Expect ($r.Code -eq 0 -and (Test-Path "$dir/NOTICE") -and -not (Same 'winc.exe')) "before: silent installation over a running Winc exits $($r.Code), writes the other files and skips winc.exe"

Remove-Item -LiteralPath "$dir/NOTICE"
$r = Run $after "/S /D=$dir"
Expect ($r.Code -ne 0 -and -not (Test-Path "$dir/NOTICE") -and $r.Seconds -ge 4.5) "after: silent installation over a running Winc exits $($r.Code) after $($r.Seconds) s and writes nothing"

$p = Start-Interactive $before
Save-Screen '1-before-interactive'
Stop-Process -Id $p.Id -Force
Start-Sleep -Seconds 1

$p = Start-Interactive $after
Save-Screen '2-after-interactive'
# Closing Winc and choosing Retry finishes the installation.
if ($real) { Stop-Process -Id $winc.Id -Force; $winc.WaitForExit() } else { $hold.Dispose() }
Start-Sleep -Seconds 1
Send $p 'r'
Start-Sleep -Seconds 8
Save-Screen '3-after-retry'
Send $p '{ENTER}'
$null = $p.WaitForExit(30000)
Expect ($p.HasExited -and $p.ExitCode -eq 0 -and (Same 'winc.exe') -and (Test-Path "$dir/NOTICE")) "after: interactive installation finishes after Winc closes and Retry (exit $($p.ExitCode))"

# The terminal helper of a Winc that has just quit: it runs until its input closes.
$start = New-Object Diagnostics.ProcessStartInfo "$dir\winc-pty.exe"
$start.UseShellExecute = $false
$start.RedirectStandardInput = $true
$start.RedirectStandardOutput = $true
$helper = [Diagnostics.Process]::Start($start)
$watch = [Diagnostics.Stopwatch]::StartNew()
$p = [Diagnostics.Process]::Start($after, "/S /D=$dir")
Start-Sleep -Seconds 2
$helper.StandardInput.Close()
$p.WaitForExit()
Expect ($p.ExitCode -eq 0) "after: silent installation waits for a closing terminal helper (exit $($p.ExitCode), $([math]::Round($watch.Elapsed.TotalSeconds, 1)) s)"

$r = Run "$dir\uninstall.exe" '/S'
Start-Sleep -Seconds 3
Expect (-not (Test-Path "$dir/winc.exe") -and -not (Test-Path $registered)) "after: silent uninstallation with Winc closed removes it (exit $($r.Code))"

if ($failures) { throw "$failures scenario(s) failed" }
