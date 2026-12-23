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

# ---- 7. config sanity ---------------------------------------------------
$defaults = Get-Content -Raw -LiteralPath (Join-Path (Join-Path $root 'config') 'defaults.json') |
            ConvertFrom-Json
Check ($null -ne $defaults) 'config\defaults.json parses' 'invalid JSON'

# ---- 8. no stale entry-point name --------------------------------------
# The launcher was renamed Launcher.bat -> Brave.bat. The rename landed in the
# code long before it landed in every document around it, so the files a user
# actually reads carry a guard: nothing may tell anyone to run `Launcher.bat`
# / `run.bat` / `Launch.bat`, and the docs may not claim those shims exist.
# CHANGELOG.md is excluded on purpose - its Changed / Fixed (previous) history
# is *about* the rename and has to be allowed to name the old files.
# What must not survive: `Launcher.bat` presented as the thing to run or click.
# The rename itself is history and has to stay sayable ("the old Launcher.bat
# renamed"), so a bare mention is fine - a command, a switch or a "use X" is
# not. Each pattern below is a real shape that was shipped.
$stalePatterns = @(
    @{ Rx = '`\s*Launcher\.bat\s+--';                  What = 'offers Launcher.bat <switch>' }
    @{ Rx = '(?i)\buse\s+`?Launcher\.bat';             What = 'tells the user to use Launcher.bat' }
    @{ Rx = '(?i)\brun\s+`?Launcher\.bat';             What = 'tells the user to run Launcher.bat' }
    @{ Rx = '(?i)double-click\s+`?Launcher\.bat';      What = 'tells the user to double-click Launcher.bat' }
)
$staleDocFiles = @('README.md', 'index.html', 'config\defaults.json', 'config\policies.json')
foreach ($rel in $staleDocFiles) {
    $path = Join-Path $root $rel
    if (-not (Test-Path -LiteralPath $path)) { continue }
    $text = Get-RawText $path
    foreach ($pat in $stalePatterns) {
        Check (-not ($text -match $pat.Rx)) ("{0} does not {1}" -f $rel, $pat.What) 'stale entry-point name'
    }
}

# The docs may not claim the removed compatibility shims still exist: the
# root must stay one launcher, and test-layout above asserts they are gone.
$readme = Get-RawText (Join-Path $root 'README.md')
Check (-not ($readme -match '(?i)shims?\s+that\s+forward')) 'README does not claim run.bat/Launch.bat shims exist' 'stale shim claim'

# ---- 9. repo identity lives in exactly one place ------------------------
# src\common.ps1 declares the owner and Get-BofRepoInfo hands it out; scripts
# must ask it instead of spelling the owner out. This is the check that was
# missing when update.ps1, release.yml and the promo text each carried their
# own copy and drifted.
$repoOwner = '6zev'
$identityChecks = @('src\update.ps1', 'src\promo.ps1', 'src\bof.ps1', 'src\install.ps1')
foreach ($rel in $identityChecks) {
    $path = Join-Path $root $rel
    if (-not (Test-Path -LiteralPath $path)) { continue }
    $text = Get-RawText $path
    Check (-not ($text -match [regex]::Escape($repoOwner))) ("{0} does not hard-code the repo owner" -f $rel) 'hard-coded owner'
}
$commonText = Get-RawText (Join-Path $root 'src\common.ps1')
Check ($commonText -match 'BofRepoOwner') 'src\common.ps1 declares the repo owner' 'no BofRepoOwner constant'
Check ($commonText -match 'function Get-BofRepoInfo') 'src\common.ps1 exposes Get-BofRepoInfo' 'resolver missing'

# ---- 10. loader identity ------------------------------------------------
# The loader moved from Bush2021/chrome_plus to bibicadotnet/chrome-next-mini
# for extensions_dir. Code must default to the fork; upstream may only be
# named as documentation/provenance, never as the configured default.
$defaultsText = Get-RawText (Join-Path $root 'config\defaults.json')
Check ($defaultsText -match 'chrome-next-mini') 'config\defaults.json defaults to chrome-next-mini' 'fork not selected'
Check ($commonText -match "ChromePlusRepo\s*=\s*'bibicadotnet/chrome-next-mini'") 'src\common.ps1 defaults ChromePlusRepo to the fork' 'wrong default repo'
# A hard-coded "Portable" policy_key would detach the reset guard's policy
# layer; only an empty value may be written into the generated ini.
Check ($commonText -match "'policy_key='") 'generated ini writes an empty policy_key' 'policy_key not forced empty'
Check (-not ($commonText -match "'policy_key=Portable'")) 'generated ini never writes policy_key=Portable' 'policy_key=Portable would break the guard'

# ---- 11. the package must never ship a seeded profile -------------------
# Regression: the ZIP shipped data\Local State (the activation seed), so
# extracting a newer build over an existing install overwrote the live
# Local State - which holds os_crypt.encrypted_key, the DPAPI key behind every
# cookie and saved login. Result on a real machine: "I replaced the old copy
# and lost all my data". Nothing profile-shaped may be IN the archive.
$wfPath = Join-Path $root '.github\workflows\release.yml'
if (Test-Path -LiteralPath $wfPath) {
    $wf = Get-RawText $wfPath
    # Must not copy the seed Local State into the package any more.
    Check (-not ($wf -match 'Copy-Item\s+''profile\\Local State''\s+-Destination\s+"\$relDir\\data')) 'CI does not copy the seed Local State into data\' 'seeded data\Local State is back'
    # Must actively assert data\ is empty apart from README.txt.
    Check ($wf -match 'must ship empty') 'CI asserts data\ ships empty' 'no empty-data assertion'
    # Must refuse to package anything that would land on a live profile.
    Check ($wf -match 'would overwrite user data on extract') 'CI refuses profile files in the package' 'no overwrite guard'
    Check ($wf -match 'data\\README\.txt' -or $wf -match 'data/README\.txt') 'CI expects data\README.txt placeholder' 'no data placeholder'
    # The activation seed must still exist in the repo, or first run stops activating.
    Check (Test-Path -LiteralPath (Join-Path (Join-Path $root 'profile') 'Local State')) 'profile\Local State seed still exists in the repo' 'seed removed'
    # The launcher must still write activation itself, since the ZIP no longer carries it.
    Check ($commonText -match 'BofActivationJson') 'launcher writes activation itself (not only from the ZIP)' 'activation only came from the package'
}

# ---- 12. app-bound cookie encryption must be turned off ------------------
# A portable profile fails GetAppBoundEncryptionSupportLevel() (needs a system
# install AND the default user-data dir, checked before the policy). The
# danger is not "it stays off": when the stored app-bound key fails validation
# Chromium calls ClearPref(kAppBoundEncryptedKeyPrefName) and re-mints, which
# invalidates every cookie sealed with the old key -> all sessions drop at once
# ("Google keeps logging me out"). ApplicationBoundEncryptionEnabled=0 also
# forces GetAppBoundEncryptionSupportLevel() to return kDisabledByPolicy.
$polText = Get-RawText (Join-Path $root 'src\policies.ps1')
Check ($polText -match 'ApplicationBoundEncryptionEnabled') 'policies.ps1 writes ApplicationBoundEncryptionEnabled' 'app-bound policy missing'
Check ($polText -match "'ApplicationBoundEncryptionEnabled'") 'the policy is in OWNED_VALUES (so -Mode off removes it)' 'not owned'
Check ($commonText -match 'DisableAppBoundEncryption') 'src\common.ps1 exposes the switch' 'switch missing'
Check ($defaultsText -match 'DisableAppBoundEncryption') 'config\defaults.json exposes the switch' 'not in config'
Check ($polText -match "SetValue\('ApplicationBoundEncryptionEnabled', 0, 'DWord'\)") 'the policy is written as DWord 0 (disabled)' 'wrong value type'
Check ($commonText -match 'Invoke-BofAppBoundPolicy') 'launch applies the app-bound policy automatically, not only via Policies.bat' 'policy not applied at launch'
# M146+ EncryptedPrefHashing signs tracked prefs with os_crypt; key rotation on
# another PC can wipe Secure Preferences and extensions (crbug.com/575543754).
Check ($commonText -match "'EncryptedPrefHashing'") 'EncryptedPrefHashing disabled in the flag set' 'key-rotation pref wipe unguarded'
# extensions.settings is a tracked pref in Secure Preferences on Windows.
Check ($commonText -match 'function Get-BofProfileExtensionSettings') 'extension settings read from Secure Preferences too' 'still only reads Preferences'
Check ($commonText -match 'Sync-BofPortableExtensionAdoption') 'self-installing extensions adopted into Extensions\' 'no adoption path'
Check ($commonText -match 'RegistryView\]::Registry32') 'HKLM external-extension declarations use the 32-bit view' 'wrong HKLM registry view'

# ---- 13. external-extension declarations go to the REGISTRY --------------
# On Windows the folder provider is compiled out
# (external_provider_impl.cc: #if BUILDFLAG(IS_WIN) -> ExternalRegistryLoader),
# so a .json drop folder is never read there. An earlier version wrote one and
# the feature silently did nothing. Pin the key and forbid the dead folder.
$commonText2 = Get-RawText (Join-Path $root 'src\common.ps1')
# Plain substring tests: escaping backslashes through both PowerShell -match
# and the .ps1 source is how the first version of this check silently passed
# on a wrong key.
Check ($commonText2.Contains("SOFTWARE" + [char]92 + "Google" + [char]92 + "Chrome" + [char]92 + "Extensions")) 'declaration key is Google\Chrome\Extensions' 'wrong registry key'
Check ($commonText2.Contains("SOFTWARE" + [char]92 + "BraveSoftware" + [char]92 + "Brave" + [char]92 + "Extensions")) 'the rebranded key is written too' 'missing brave key'
Check (-not $commonText2.Contains("'External Extensions'")) 'no dead "External Extensions" drop folder' 'dead macOS-only folder is back'

Write-Host ''
Write-Host ("Layout checks: {0} passed, {1} failed." -f $pass, $fail) -ForegroundColor Cyan
exit $(if ($fail -gt 0) { 1 } else { 0 })
