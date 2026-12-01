<#
  Regression test for the reset-diagnostic / tamper / rebaseline code.

  Covers what -Action resetdiag, --tamper, --untamper and --rebaseline depend on:

    * Get-BofTrackedPrefState reads a real-looking Preferences file (missing
      file, empty file, reset list present) without throwing under StrictMode.
    * A one-element JSON array (pinned_tabs) survives the round trip as an
      array -- PowerShell unrolls it to a string otherwise, and the diag then
      prints a URL where a list belongs.
    * Invoke-BofTamperTrackedPrefs changes exactly the tracked prefs, keeps a
      backup, and -Restore puts the file back byte for byte.
    * Remove-BofSecurePreferences drops the MAC baseline and keeps a backup.
    * Machine fingerprint: unknown -> unchanged -> changed.

  Windows PowerShell 5.1 or PowerShell 7, Windows or Linux:

      powershell -NoProfile -File tools\test-resetdiag.ps1
#>

param([switch]$Verbose2)

$ErrorActionPreference = 'Stop'

$repoRoot = Split-Path -Parent $PSScriptRoot
. (Join-Path $repoRoot 'src\common.ps1')

$fail = 0
$pass = 0
$tmpRoot = Join-Path ([System.IO.Path]::GetTempPath()) ('bof-reset-' + [guid]::NewGuid().ToString('n').Substring(0, 8))

function Check($condition, $name, $detail) {
    if ($condition) {
        $script:pass++
        if ($Verbose2) { Write-Host ("[O] {0}" -f $name) -ForegroundColor Green }
    } else {
        $script:fail++
        Write-Host ("[x] {0} -> {1}" -f $name, $detail) -ForegroundColor Red
    }
}

function New-Fixture {
    param([string]$PreferencesJson, [switch]$WithSecure)

    $root = Join-Path $tmpRoot ([guid]::NewGuid().ToString('n').Substring(0, 6))
    $profile = Join-Path (Join-Path $root 'data') 'Default'
    New-Item -ItemType Directory -Path $profile -Force | Out-Null

    if (-not [string]::IsNullOrEmpty($PreferencesJson)) {
        [System.IO.File]::WriteAllText(
            (Join-Path $profile 'Preferences'),
            $PreferencesJson,
            (New-Object System.Text.UTF8Encoding($false)))
    }
    if ($WithSecure) {
        [System.IO.File]::WriteAllText(
            (Join-Path $profile 'Secure Preferences'), '{}',
            (New-Object System.Text.UTF8Encoding($false)))
    }
    return $root
}

$realistic = '{"homepage":"https://search.brave.com/","browser":{"show_home_button":true},' +
             '"pinned_tabs":["https://a.example/"],"extensions":{"settings":{}},' +
             '"default_search_provider_data":{"template_url_data":{"short_name":"Brave"}},' +
             '"prefs":{"tracked_preferences_reset":["pinned_tabs","browser.show_home_button"],' +
             '"preference_reset_time":"13370000000000000"}}'

try {
    # ---- 1. no Preferences at all -----------------------------------------
    $root = New-Fixture -PreferencesJson $null
    $st = Get-BofTrackedPrefState -RootDir $root
    Check (-not $st.PreferencesExists) 'missing Preferences -> PreferencesExists=false' 'reported existing'
    Check (@($st.ResetList).Count -eq 0) 'missing Preferences -> empty reset list' ('got ' + @($st.ResetList).Count)
    Check ($st.ResetTimeUtc -eq $null) 'missing Preferences -> no reset time' 'reset time set'

    # ---- 2. realistic Preferences -----------------------------------------
    $root = New-Fixture -PreferencesJson $realistic -WithSecure
    $st = Get-BofTrackedPrefState -RootDir $root
    Check ($st.PreferencesExists) 'realistic Preferences -> exists' 'not found'
    Check ($st.SecurePreferencesExists) 'realistic Preferences -> MAC baseline present' 'not found'
    Check (@($st.ResetList).Count -eq 2) 'reset list parsed (2 entries)' ('got ' + @($st.ResetList).Count)
    Check ($st.ResetTimeUtc -ne $null) 'reset time decoded from base::Time' 'not decoded'

    $pinned = $st.Values['pinned_tabs']
    Check ($pinned -is [System.Array]) 'pinned_tabs stays an array (no unrolling)' ('got ' + $pinned.GetType().Name)
    Check (@($pinned).Count -eq 1) 'pinned_tabs keeps its single element' ('got ' + @($pinned).Count)
    Check ($st.Values['browser.show_home_button'] -eq $true) 'show_home_button read as bool' 'wrong value'
    Check ($st.Values['extensions.settings'] -is [System.Management.Automation.PSCustomObject]) 'extensions.settings read as object' 'wrong type'

    # ---- 3. tamper / restore round trip -----------------------------------
    $prefsPath = Join-Path (Join-Path (Join-Path $root 'data') 'Default') 'Preferences'
    $original = Get-Content -LiteralPath $prefsPath -Raw

    $touched = Invoke-BofTamperTrackedPrefs -RootDir $root
    Check ($touched -match 'browser.show_home_button') 'tamper touched show_home_button' $touched
    Check ($touched -match 'pinned_tabs') 'tamper appended a pinned tab' $touched
    Check (Test-Path -LiteralPath ($prefsPath + '.bof-tamper-backup')) 'tamper kept a backup' 'no backup'

    $afterTamper = Read-BofJson -Path $prefsPath
    $flipped = Get-BofJsonPath -InputObject $afterTamper -Path 'browser.show_home_button'
    Check ($flipped -eq $false) 'tamper flipped the home button' ('got ' + $flipped)
    Check ((Get-BofJsonPath -InputObject $afterTamper -Path 'homepage') -eq 'https://bof-tamper.invalid/') 'tamper changed the homepage' 'unchanged'
    $pinnedAfter = Get-BofJsonPath -InputObject $afterTamper -Path 'pinned_tabs'
    Check (@($pinnedAfter).Count -eq 2) 'tamper added a second pinned tab' ('got ' + @($pinnedAfter).Count)

    $null = Invoke-BofTamperTrackedPrefs -RootDir $root -Restore
    Check ((Get-Content -LiteralPath $prefsPath -Raw) -eq $original) 'restore is byte-identical' 'file differs'

    # ---- 4. rebaseline ----------------------------------------------------
    Check (Remove-BofSecurePreferences -RootDir $root) 'rebaseline removed Secure Preferences' 'returned false'
    Check (-not (Test-Path -LiteralPath ($st.SecurePreferences))) 'Secure Preferences really gone' 'still present'
    Check (Test-Path -LiteralPath ($st.SecurePreferences + '.bof-backup')) 'rebaseline kept a backup' 'no backup'
    Check (-not (Remove-BofSecurePreferences -RootDir $root)) 'rebaseline on missing file returns false' 'returned true'

    # ---- 5. machine fingerprint ------------------------------------------
    Check ((Test-BofMachineChanged -RootDir $root) -eq $null) 'machine not recorded yet -> $null' 'not null'
    Set-BofMachineRecord -RootDir $root
    Check ((Test-BofMachineChanged -RootDir $root) -eq $false) 'same machine -> $false' 'reported changed'
    $fp = Get-BofMachineFingerprint -RootDir $root
    [System.IO.File]::WriteAllText($fp.Record, 'deadbeefdeadbeef', (New-Object System.Text.UTF8Encoding($false)))
    Check ((Test-BofMachineChanged -RootDir $root) -eq $true) 'other machine -> $true' 'reported unchanged'

    # ---- 6. cookie key probe ---------------------------------------------
    $localState = '{"os_crypt":{"encrypted_key":"RFBBUEkBAABub3RhcmVhbGtleQ==","app_bound_encrypted_key":"RFBBUEkBAAAA"}}'
    [System.IO.File]::WriteAllText(
        (Join-Path (Join-Path $root 'data') 'Local State'), $localState,
        (New-Object System.Text.UTF8Encoding($false)))
    $ck = Get-BofCookieCryptoState -RootDir $root
    Check ($ck.HasOsCrypt) 'os_crypt block detected' 'not detected'
    Check ($ck.EncryptedKey) 'encrypted_key detected' 'not detected'
    Check ($ck.AppBoundKey) 'app_bound key detected' 'not detected'
    Check ($ck.KeyState -ne 'none') 'key state probed (not "none")' ('got ' + $ck.KeyState)
} finally {
    Remove-Item -LiteralPath $tmpRoot -Recurse -Force -ErrorAction SilentlyContinue
}

Write-Host ''
Write-Host ("Reset-diag fixtures: {0} passed, {1} failed." -f $pass, $fail) -ForegroundColor Cyan
exit $(if ($fail -gt 0) { 1 } else { 0 })
