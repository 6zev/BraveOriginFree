<#
  Layout guard - the package root must stay readable.

  Root = one launcher + docs + folders. Every maintenance entry point lives in
  tools\. A stray .bat at the root is how the "which one do I double-click?"
  problem came back last time, so this is checked before every release.

  Also checks the boring-but-fatal bits: .bat must be CRLF without a BOM,
  .ps1 must be CRLF (BOM allowed), and the .bat files must resolve src\ through
  a relative path instead of a hard-coded one.

  Windows PowerShell 5.1 or PowerShell 7, Windows or Linux:

      powershell -NoProfile -File tools\test-layout.ps1
#>

param([switch]$Verbose2)

$ErrorActionPreference = 'Stop'

$root = Split-Path -Parent $PSScriptRoot
$fail = 0
$pass = 0

function Check($condition, $name, $detail) {
    if ($condition) {
        $script:pass++
        if ($Verbose2) { Write-Host ("[O] {0}" -f $name) -ForegroundColor Green }
    } else {
        $script:fail++
        Write-Host ("[x] {0} -> {1}" -f $name, $detail) -ForegroundColor Red
    }
}

function Get-RawText($path) {
    return [System.IO.File]::ReadAllText($path, [System.Text.Encoding]::UTF8)
}

# ---- 1. one launcher at the root ------------------------------------------
$rootBats = @(Get-ChildItem -LiteralPath $root -Filter *.bat -File | Sort-Object Name)
$rootNames = @($rootBats | ForEach-Object { $_.Name })
Check ($rootNames -contains 'Brave.bat') 'Brave.bat exists at the root' ('found: ' + ($rootNames -join ', '))
Check (@($rootNames).Count -eq 1) 'no other .bat at the root' ('found: ' + ($rootNames -join ', '))

# ---- 2. maintenance entry points live in tools\ ----------------------------
$expectedTools = @('install.bat', 'CheckUpdate.bat', 'FixShields.bat', 'Policies.bat', 'MakeDefault.bat')
foreach ($name in $expectedTools) {
    $path = Join-Path (Join-Path $root 'tools') $name
    Check (Test-Path -LiteralPath $path) ("tools\{0} exists" -f $name) 'missing'
}

# ---- 3. nothing that belongs to src\ is pretending to be root-level --------
foreach ($stray in @('run.bat', 'Launch.bat', 'make-default.ps1')) {
    Check (-not (Test-Path -LiteralPath (Join-Path $root $stray))) ("{0} is not at the root" -f $stray) 'still there'
}
Check (Test-Path -LiteralPath (Join-Path (Join-Path $root 'src') 'make-default.ps1')) 'src\make-default.ps1 exists' 'missing'

# ---- 4. relative path resolution, no hard-coded roots ----------------------
$launcher = Get-RawText (Join-Path $root 'Brave.bat')
# Either inline (%~dp0src\bof.ps1) or via a variable (APP_DIR=%~dp0 + %APP_DIR%src\...)
Check ($launcher -match '%~dp0') 'Brave.bat derives its path from %~dp0' 'no %~dp0'
Check ($launcher -match 'src\\bof\.ps1') 'Brave.bat calls src\bof.ps1' 'no bof.ps1 call'

foreach ($name in $expectedTools) {
    $text = Get-RawText (Join-Path (Join-Path $root 'tools') $name)
    # tools\ is one level down, so %~dp0.. must appear (inline or via APP_DIR)
    Check ($text -match '%~dp0\.\.') ("tools\{0} goes up one level (%~dp0..)" -f $name) 'wrong relative path'
    Check ($text -match 'src\\') ("tools\{0} calls into src\" -f $name) 'no src\ reference'
    Check (-not ($text -match '[A-Za-z]:\\')) ("tools\{0} has no absolute path" -f $name) 'absolute path found'
}

# ---- 5. line endings / BOM -------------------------------------------------
foreach ($bat in @(Get-ChildItem -LiteralPath $root -Filter *.bat -File) +
                  @(Get-ChildItem -LiteralPath (Join-Path $root 'tools') -Filter *.bat -File)) {
    $bytes = [System.IO.File]::ReadAllBytes($bat.FullName)
    $hasBom = ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF)
    $text = [System.Text.Encoding]::ASCII.GetString($bytes)
    $crlfOnly = ($text -replace "`r`n", '') -notmatch "`n"
    Check (-not $hasBom) ("{0} has no BOM" -f $bat.Name) 'BOM present'
    Check ($crlfOnly) ("{0} is CRLF" -f $bat.Name) 'bare LF found'
}

foreach ($ps1 in @(Get-ChildItem -LiteralPath $root -Recurse -Filter *.ps1 -File)) {
    $bytes = [System.IO.File]::ReadAllBytes($ps1.FullName)
    $text = [System.Text.Encoding]::UTF8.GetString($bytes)
    $crlfOnly = ($text -replace "`r`n", '') -notmatch "`n"
    Check ($crlfOnly) ("{0} is CRLF" -f $ps1.Name) 'bare LF found'
}

# ---- 6. cmd control flow ---------------------------------------------------
# A `goto :label` without a matching label, or a mangled dispatch block, is
# exactly how "double-click Brave.bat" ended up running --chromeplus and
# pausing instead of opening the browser. Both are checked here.
$allBats = @(Get-ChildItem -LiteralPath $root -Filter *.bat -File) +
           @(Get-ChildItem -LiteralPath (Join-Path $root 'tools') -Filter *.bat -File)

foreach ($bat in $allBats) {
    $lines = @([System.IO.File]::ReadAllLines($bat.FullName))
    $labels = @()
    $gotos = @()
    foreach ($line in $lines) {
        if ($line -match '^\s*:([A-Za-z0-9_\-]+)') { $labels += $Matches[1].ToLowerInvariant() }
        foreach ($m in [regex]::Matches($line, 'goto\s+:([A-Za-z0-9_\-]+)')) {
            $gotos += $m.Groups[1].Value.ToLowerInvariant()
        }
    }
    $dangling = @($gotos | Where-Object { $labels -notcontains $_ } | Select-Object -Unique)
    Check (@($dangling).Count -eq 0) ("{0} has no dangling goto" -f $bat.Name) ('missing: ' + ($dangling -join ', '))
}

# The root launcher must launch by default: the block before the first label
# may not run any other action.
$brave = @([System.IO.File]::ReadAllLines((Join-Path $root 'Brave.bat')))
$firstLabel = -1
for ($i = 0; $i -lt $brave.Count; $i++) { if ($brave[$i] -match '^\s*:[A-Za-z0-9_\-]+') { $firstLabel = $i; break } }
Check ($firstLabel -gt 0) 'Brave.bat defines labels after the dispatch block' 'no labels found'
$defaultBlock = if ($firstLabel -gt 0) { ($brave[0..($firstLabel - 1)] -join "`n") } else { '' }
Check ($defaultBlock -match '-Action launch') 'Brave.bat launches when called without a switch' 'default path does not launch'
$defaultActions = @([regex]::Matches($defaultBlock, '-Action (\w+)') | ForEach-Object { $_.Groups[1].Value } | Select-Object -Unique)
Check (@($defaultActions).Count -eq 1 -and $defaultActions[0] -eq 'launch') 'no other action runs on the default path' ('found: ' + ($defaultActions -join ', '))
Check ($defaultBlock -match '--help"\s+goto :help') 'dispatch keeps --help -> :help' 'help dispatch mangled'

# ---- 7. the shortcut name the seed/install step creates --------------------
$defaults = Get-Content -Raw -LiteralPath (Join-Path (Join-Path $root 'config') 'defaults.json') |
            ConvertFrom-Json
Check ($null -ne $defaults) 'config\defaults.json parses' 'invalid JSON'

Write-Host ''
Write-Host ("Layout checks: {0} passed, {1} failed." -f $pass, $fail) -ForegroundColor Cyan
exit $(if ($fail -gt 0) { 1 } else { 0 })
