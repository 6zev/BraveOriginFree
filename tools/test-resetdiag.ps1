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
    # ---- 7. cookie-key vault (A -> B -> A) -------------------------------
    $root = New-Fixture -PreferencesJson '{"extensions":{"settings":{}}}'
    $rootData = Join-Path $root 'data'
    $localStatePath = Join-Path $rootData 'Local State'

    # A key DPAPI can really open on this machine, when DPAPI exists here.
    # (CI is Windows; the dev box is Linux, where the probe answers "skipped".)
    $realDpapiKey = $null
    try {
        $blob = [System.Security.Cryptography.ProtectedData]::Protect(
            [byte[]](1, 2, 3, 4), $null,
            [System.Security.Cryptography.DataProtectionScope]::CurrentUser)
        $realDpapiKey = [System.Convert]::ToBase64String(
            [byte[]](0x44, 0x50, 0x41, 0x50, 0x49) + $blob)
    } catch { $realDpapiKey = $null }

    $keyA = if ($realDpapiKey) { $realDpapiKey } else { 'RFBBUEkBAABLRVlfQQ==' }

    [System.IO.File]::WriteAllText($localStatePath, ('{"os_crypt":{"encrypted_key":"' + $keyA + '"}}'),
        (New-Object System.Text.UTF8Encoding($false)))

    $saved = Save-BofCryptKeyVault -RootDir $root
    Check ($null -ne $saved -and (Test-Path -LiteralPath $saved)) 'vault saved this machine''s key' 'no vault file'

    $again = Save-BofCryptKeyVault -RootDir $root
    Check ($again -eq $saved) 'first-seen key wins (no overwrite)' 'vault replaced'

    if ($realDpapiKey) {
        # On Windows a DPAPI blob that this account cannot open must never be
        # stored: it belongs to another PC.
        $foreign = [System.Convert]::ToBase64String(
            [byte[]](0x44, 0x50, 0x41, 0x50, 0x49, 0x01, 0x02, 0x03, 0x04, 0x05))
        $rootForeign = New-Fixture -PreferencesJson '{}'
        [System.IO.File]::WriteAllText((Join-Path (Join-Path $rootForeign 'data') 'Local State'),
            ('{"os_crypt":{"encrypted_key":"' + $foreign + '"}}'),
            (New-Object System.Text.UTF8Encoding($false)))
        Check ($null -eq (Save-BofCryptKeyVault -RootDir $rootForeign)) 'vault refuses a key it cannot decrypt' 'stored a foreign key'
    }

    # Another PC replaced the key with something unusable here.
    [System.IO.File]::WriteAllText($localStatePath, '{"os_crypt":{"encrypted_key":"bof-not-a-key"}}',
        (New-Object System.Text.UTF8Encoding($false)))
    $r2 = Restore-BofCryptKeyForMachine -RootDir $root -Force
    Check ($r2 -eq 'restored') 'forced restore put this machine''s key back' ('got ' + $r2 )
    $back = Read-BofJson -Path $localStatePath
    Check ((Get-BofJsonPath -InputObject $back -Path 'os_crypt.encrypted_key') -eq $keyA) 'Local State carries the machine key again' 'wrong key'
    Check (Test-Path -LiteralPath (Join-Path $rootData 'Local State.bof-crypt-backup')) 'restore kept a Local State backup' 'no backup'
    Check ((Restore-BofCryptKeyForMachine -RootDir $root -Force) -eq 'unchanged') 'second restore is a no-op' 'not idempotent'

    # No vault for this machine -> nothing to restore.
    $rootNoVault = New-Fixture -PreferencesJson '{}'
    Check ((Restore-BofCryptKeyForMachine -RootDir $rootNoVault -Force) -eq 'no-vault') 'no vault -> no-vault' 'acted without a vault'

    # ---- 7b. cookie DB snapshot (the file, not just the key) --------------
    $netDir = Join-Path (Join-Path $root 'data') 'Default\Network'
    New-Item -ItemType Directory -Path $netDir -Force | Out-Null
    $cookieDb = Join-Path $netDir 'Cookies'
    $ownDb = 'SQLite format 3' + ('A' * 5000)
    [System.IO.File]::WriteAllText($cookieDb, $ownDb, (New-Object System.Text.UTF8Encoding($false)))

    $dbSnap = Save-BofCookieDbSnapshot -RootDir $root
    Check ($null -ne $dbSnap -and (Test-Path -LiteralPath $dbSnap)) 'cookie DB snapshot saved' 'no snapshot'

    # another PC rewrites the DB with its own (smaller) cookies
    [System.IO.File]::WriteAllText($cookieDb, 'other-pc', (New-Object System.Text.UTF8Encoding($false)))
    Check ((Restore-BofCookieDbForMachine -RootDir $root -Force) -eq 'restored') 'foreign cookie DB replaced by ours' 'not restored'
    Check ((Get-Content -LiteralPath $cookieDb -Raw) -eq $ownDb) 'cookies are ours again' 'wrong content'
    Check (Test-Path -LiteralPath ($cookieDb + '.bof-backup')) 'foreign DB kept as .bof-backup' 'no backup'

    # a bigger live DB is never thrown away without -Force
    [System.IO.File]::WriteAllText($cookieDb, ('SQLite format 3' + ('B' * 9000)), (New-Object System.Text.UTF8Encoding($false)))
    Check ((Restore-BofCookieDbForMachine -RootDir $root) -eq 'keep-current') 'bigger live DB is kept' 'overwrote it'

    # ---- 7c. Chrome++ ini -------------------------------------------------
    $ini = New-BofChromePlusIni -RootDir $root
    Check (Test-Path -LiteralPath $ini) 'chrome++.ini written' 'missing'
    $iniText = Get-Content -LiteralPath $ini -Raw
    Check ($iniText -match 'data_dir=%app%\\\.\.\\data') 'ini points data_dir at ..\data' 'wrong data_dir'
    Check ($iniText -match 'ignore_policies=0') 'ini keeps policies enabled (our guard)' 'ignore_policies changed'

    $cp = Get-BofChromePlusState -RootDir $root
    Check (-not $cp.DllOk) 'Chrome++ reported missing when version.dll absent' 'reported present'
    [System.IO.File]::WriteAllText((Join-Path (Join-Path $root 'bin') 'version.dll'), 'x')
    $cp2 = Get-BofChromePlusState -RootDir $root
    Check ($cp2.Active) 'Chrome++ active once dll + ini exist' 'not active'

    # ---- 8. extension registry heal --------------------------------------
    $prof = Join-Path $rootData 'Default'
    $extRoot = Join-Path $prof 'Extensions'
    foreach ($id in @('aaa', 'bbb')) { New-Item -ItemType Directory -Path (Join-Path $extRoot $id) -Force | Out-Null }
    $withExt = '{"extensions":{"settings":{"aaa":{"state":1},"bbb":{"state":1}}}}'
    [System.IO.File]::WriteAllText((Join-Path $prof 'Preferences'), $withExt,
        (New-Object System.Text.UTF8Encoding($false)))

    $snap = Save-BofExtensionSnapshot -RootDir $root
    Check ($null -ne $snap -and (Test-Path -LiteralPath $snap)) 'extension snapshot saved' 'no snapshot'

    # A smaller live registry must never replace the bigger snapshot.
    [System.IO.File]::WriteAllText((Join-Path $prof 'Preferences'), '{"extensions":{"settings":{"aaa":{"state":1}}}}',
        (New-Object System.Text.UTF8Encoding($false)))
    $null = Save-BofExtensionSnapshot -RootDir $root
    $kept = Read-BofJson -Path $snap
    Check ([int](Get-BofProp -InputObject $kept -Name 'count') -eq 2) 'snapshot never shrinks' ('count = ' + (Get-BofProp -InputObject $kept -Name 'count'))

    # Brave drops the registry while the folders are still there
    [System.IO.File]::WriteAllText((Join-Path $prof 'Preferences'), '{"extensions":{"settings":{}}}',
        (New-Object System.Text.UTF8Encoding($false)))
    Check ((Repair-BofExtensionRegistry -RootDir $root) -eq 'healed') 'wiped registry healed from snapshot' 'not healed'
    $healed = Read-BofJson -Path (Join-Path $prof 'Preferences')
    $healedSettings = Get-BofJsonPath -InputObject $healed -Path 'extensions.settings'
    Check (@($healedSettings.PSObject.Properties).Count -eq 2) 'both extensions registered again' ('got ' + @($healedSettings.PSObject.Properties).Count)

    # folders deleted together with the entries: the vault has the files, so
    # they come back (that is the IDM case)
    Remove-Item -LiteralPath $extRoot -Recurse -Force
    [System.IO.File]::WriteAllText((Join-Path $prof 'Preferences'), '{"extensions":{"settings":{}}}',
        (New-Object System.Text.UTF8Encoding($false)))
    $r3 = Repair-BofExtensionRegistry -RootDir $root
    Check ($r3 -eq 'healed+files' -or $r3 -eq 'healed') 'deleted folders are restored from the vault' ('got ' + $r3)
    Check (Test-Path -LiteralPath (Join-Path $extRoot 'aaa')) 'extension folder is back on disk' 'still missing'

    # no vault files for this profile -> refuse to invent entries
    $emptyRoot = New-Fixture -PreferencesJson '{"extensions":{"settings":{}}}'
    Check ((Repair-BofExtensionRegistry -RootDir $emptyRoot) -eq 'no-snapshot') 'no snapshot -> no-snapshot' 'acted without a snapshot'

    # ---- 9. extension state reporting ------------------------------------
    New-Item -ItemType Directory -Path (Join-Path $extRoot 'ccc') -Force | Out-Null
    $state = Get-BofExtensionState -RootDir $root
    # aaa + bbb were healed above, ccc added by hand
    Check ($state.OnDiskCount -eq 3) 'extension state counts folders on disk' ('got ' + $state.OnDiskCount)
    Check ($state.RegisteredCount -eq 2) 'extension state counts registrations' ('got ' + $state.RegisteredCount)

    # ---- 10. Chrome++ owns the portable layer ---------------------------
    $rootFlags = New-Fixture -PreferencesJson '{}'
    $flagsBin = Join-Path $rootFlags 'bin'
    New-Item -ItemType Directory -Path $flagsBin -Force | Out-Null

    $fallback = Get-BofFlags -RootDir $rootFlags
    Check ($fallback -match '--user-data-dir') 'no loader -> --user-data-dir fallback' 'fallback missing'
    Check ($fallback -match '--disk-cache-dir') 'no loader -> cache flag present' 'cache flag missing'

    [System.IO.File]::WriteAllText((Join-Path $flagsBin 'version.dll'), 'x')
    $null = New-BofChromePlusIni -RootDir $rootFlags
    Check ((Test-BofPortableByLoader -RootDir $rootFlags)) 'portable-by-loader true once dll+ini exist' 'false'

    $owned = Get-BofFlags -RootDir $rootFlags
    Check (-not ($owned -match '--user-data-dir')) 'loader active -> data_dir comes from chrome++.ini' 'still passes --user-data-dir'
    Check (-not ($owned -match '--disk-cache-dir')) 'loader active -> cache_dir comes from chrome++.ini' 'still passes --disk-cache-dir'
    Check ($owned -match '--disable-machine-id') 'reset-guard switches survive the change' 'missing --disable-machine-id'
    Check ($owned -match 'ResetTamperedDefaultSearchEngine') 'DSE feature switch survives' 'missing feature'

    # diagnostics can force the fallback form
    Check ((Get-BofFlags -RootDir $rootFlags -NoLoader) -match '--user-data-dir') '-NoLoader forces the fallback flags' 'ignored'

    # ---- 11. the form that goes into chrome++.ini ------------------------
    $iniForm = Get-BofFlags -RootDir $rootFlags -ForLoader
    Check (-not ($iniForm -match '--user-data-dir')) 'ini form has no --user-data-dir' 'leaked portable flag'
    Check (-not ($iniForm -match '--disk-cache-dir')) 'ini form has no --disk-cache-dir' 'leaked cache flag'
    Check (-not ($iniForm -match '--crash-dumps-dir')) 'ini form has no absolute crash dir' 'leaked absolute path'
    Check ($iniForm -match '--disable-machine-id') 'ini form keeps the reset-guard switches' 'missing'
    Check ($iniForm -match 'ResetTamperedDefaultSearchEngine') 'ini form keeps the DSE feature' 'missing'
    Check ($iniForm -match '--no-first-run') 'ini form keeps --no-first-run' 'missing'

    $iniWithFlags = New-BofChromePlusIni -RootDir $rootFlags -CommandLine $iniForm
    $iniFlags = (Get-Content -LiteralPath $iniWithFlags -Raw) -match ('command_line=' + [regex]::Escape($iniForm))
    Check ($iniFlags) 'ini carries the whole switch set on command_line' 'command_line empty or truncated'

    # ---- 8b. files, not just the registry entry -------------------------
    # IDM-style external modules lose the folder too; restoring only the pref
    # leaves a dead entry Brave drops again.
    $idmId = 'idmmod'
    $idmDir = Join-Path $extRoot $idmId
    New-Item -ItemType Directory -Path $idmDir -Force | Out-Null
    [System.IO.File]::WriteAllText((Join-Path $idmDir 'manifest.json'), '{"name":"IDM Integration"}')
    $withIdm = '{"extensions":{"settings":{"idmmod":{"location":1,"state":1}}}}'
    [System.IO.File]::WriteAllText((Join-Path $prof 'Preferences'), $withIdm,
        (New-Object System.Text.UTF8Encoding($false)))
    $null = Save-BofExtensionSnapshot -RootDir $root
    Check (Test-Path -LiteralPath (Join-Path (Join-Path (Get-BofExtensionSnapshotDir -RootDir $root) 'files') $idmId)) 'extension files snapshotted' 'no files in vault'

    # Brave wipes folder + entry, like it does for an external module on a PC
    # where the installer never ran
    Remove-Item -LiteralPath $idmDir -Recurse -Force
    [System.IO.File]::WriteAllText((Join-Path $prof 'Preferences'), '{"extensions":{"settings":{}}}',
        (New-Object System.Text.UTF8Encoding($false)))
    $rIdm = Repair-BofExtensionRegistry -RootDir $root
    Check ($rIdm -eq 'healed+files' -or $rIdm -eq 'healed') 'repair reports the extension restored' ('got ' + $rIdm)
    Check (Test-Path -LiteralPath (Join-Path $idmDir 'manifest.json')) 'extension folder is back' 'folder missing'
    $restoredPrefs = Read-BofJson -Path (Join-Path $prof 'Preferences')
    Check ($null -ne (Get-BofProp -InputObject (Get-BofJsonPath -InputObject $restoredPrefs -Path 'extensions.settings') -Name $idmId)) 'extension entry is back' 'entry missing'

    # restored entries must stop looking externally installed (IDM loop)
    $normalized = Read-BofJson -Path (Join-Path $prof 'Preferences')
    $idmEntry = Get-BofProp -InputObject (Get-BofJsonPath -InputObject $normalized -Path 'extensions.settings') -Name $idmId
    Check ($null -ne $idmEntry) 'idm entry exists after repair' 'missing'
    Check ((Get-BofProp -InputObject $idmEntry -Name 'location') -eq 1) 'restored entry is location=1 (internal)' ('got ' + (Get-BofProp -InputObject $idmEntry -Name 'location'))
    # absent or false both mean "not from the webstore"
    Check ((Get-BofProp -InputObject $idmEntry -Name 'from_webstore') -ne $true) 'restored entry is not from_webstore' 'still external'

    # a LIVE external entry must be normalised even when nothing is missing:
    # that is the actual IDM loop (Brave removes it at the next start)
    $normRoot = New-Fixture -PreferencesJson '{"extensions":{"settings":{"idmx":{"location":10,"from_webstore":true},"unp":{"location":4}}}}'
    $normPrefs = Join-Path (Join-Path (Join-Path $normRoot 'data') 'Default') 'Preferences'
    Check ((Repair-BofExtensionRegistry -RootDir $normRoot) -eq 'normalized') 'live external entry -> normalized' 'wrong result'
    $normRead = Read-BofJson -Path $normPrefs
    $normEntry = Get-BofProp -InputObject (Get-BofJsonPath -InputObject $normRead -Path 'extensions.settings') -Name 'idmx'
    Check ((Get-BofProp -InputObject $normEntry -Name 'location') -eq 1) 'live entry location becomes 1' ('got ' + (Get-BofProp -InputObject $normEntry -Name 'location'))
    $unpEntry = Get-BofProp -InputObject (Get-BofJsonPath -InputObject $normRead -Path 'extensions.settings') -Name 'unp'
    Check ((Get-BofProp -InputObject $unpEntry -Name 'location') -eq 4) 'unpacked extension is left alone' ('got ' + (Get-BofProp -InputObject $unpEntry -Name 'location'))

    # watchdog: disabled by config -> no process, no pid file
    $wdRoot = New-Fixture -PreferencesJson '{"extensions":{"settings":{}}}'
    $wdCfgDir = Join-Path $wdRoot 'config'
    New-Item -ItemType Directory -Path $wdCfgDir -Force | Out-Null
    [System.IO.File]::WriteAllText((Join-Path $wdCfgDir 'defaults.json'),
        '{"KeepExtensionsAutoRepair": false}', (New-Object System.Text.UTF8Encoding($false)))
    Check ((Start-BofPostExitRepair -RootDir $wdRoot) -eq 'disabled') 'watchdog honours KeepExtensionsAutoRepair=false' 'started anyway'

    # too big -> never snapshotted
    $bigDir = Join-Path $extRoot 'bigext'
    New-Item -ItemType Directory -Path $bigDir -Force | Out-Null
    $bigFile = Join-Path $bigDir 'blob.bin'
    $fs = [System.IO.File]::Create($bigFile)
    try { $fs.SetLength(51MB) } finally { $fs.Dispose() }
    $copiedBig = Copy-BofExtensionFiles -RootDir $root -Ids @('bigext')
    Check ($copiedBig -eq 0) 'oversized extension is skipped' ('copied ' + $copiedBig)
    Remove-Item -LiteralPath $bigDir -Recurse -Force

    # --- portable Extensions\ folder (chrome-next-mini extensions_dir) -------
    # The loader auto-loads every extension folder under <root>\Extensions.
    # Discovery has to accept the flat layout and the versioned one, ignore
    # folders without a manifest, and survive a missing Extensions\ entirely.
    $pxRoot = Join-Path $tmpRoot ([guid]::NewGuid().ToString('n').Substring(0, 6))
    New-Item -ItemType Directory -Path $pxRoot -Force | Out-Null

    Check (@(Get-BofPortableExtension -RootDir $pxRoot).Count -eq 0) 'no Extensions dir -> nothing discovered' 'found something'
    Check ((Get-BofLoadExtensionFlag -RootDir $pxRoot) -eq '') 'no extensions -> empty load-extension flag' 'flag emitted anyway'

    $extDir = Join-Path $pxRoot 'Extensions'
    $flat = Join-Path $extDir 'IDM_Integration'
    New-Item -ItemType Directory -Path $flat -Force | Out-Null
    [System.IO.File]::WriteAllText((Join-Path $flat 'manifest.json'), '{"name":"IDM","manifest_version":3,"version":"6.42"}', (New-Object System.Text.UTF8Encoding($false)))

    $verBase = Join-Path $extDir 'Versioned_One'
    $verInner = Join-Path $verBase '1.2.3'
    New-Item -ItemType Directory -Path $verInner -Force | Out-Null
    [System.IO.File]::WriteAllText((Join-Path $verInner 'manifest.json'), '{"name":"V","manifest_version":3,"version":"1.2.3"}', (New-Object System.Text.UTF8Encoding($false)))

    $junk = Join-Path $extDir 'Not_An_Extension'
    New-Item -ItemType Directory -Path $junk -Force | Out-Null
    [System.IO.File]::WriteAllText((Join-Path $junk 'readme.txt'), 'no manifest here', (New-Object System.Text.UTF8Encoding($false)))

    $found = @(Get-BofPortableExtension -RootDir $pxRoot)
    Check ($found.Count -eq 2) 'flat + versioned extension discovered, junk ignored' ('count ' + $found.Count)
    Check ($found -contains $flat) 'flat extension resolved to its own folder' 'flat missing'
    Check ($found -contains $verInner) 'versioned extension resolved to the manifest folder' 'versioned missing'

    $flag = Get-BofLoadExtensionFlag -RootDir $pxRoot
    Check ($flag.StartsWith('--load-extension=')) 'load-extension flag has the switch prefix' ('got: ' + $flag)
    Check ($flag -match [regex]::Escape($flat)) 'flag carries the flat extension path' 'flat path absent'
    Check ($flag -notmatch 'Not_An_Extension') 'flag excludes the manifest-less folder' 'junk leaked in'

    # The flag must reach the live command line, and must NOT be baked into the
    # shipped ini (an absolute path there would pin the package to one machine).
    $live = Get-BofFlags -RootDir $pxRoot -NoLoader
    Check ($live -match '--load-extension=') 'live command line carries --load-extension' 'missing from live flags'
    $ship = Get-BofFlags -RootDir $pxRoot -ForLoader
    Check ($ship -notmatch '--load-extension') 'shipped ini form has no absolute --load-extension' 'absolute path baked into the package'
    Check ($ship -notmatch [regex]::Escape($pxRoot)) 'shipped ini form leaks no machine path' 'machine path in shipped flags'

    # The generated ini must carry extensions_dir and an EMPTY policy_key.
    $iniPath = New-BofChromePlusIni -RootDir $pxRoot -CommandLine '--no-first-run'
    $iniText = Get-Content -LiteralPath $iniPath -Raw
    Check ($iniText -match '(?m)^\s*extensions_dir=\S') 'generated ini sets extensions_dir' 'extensions_dir missing'
    Check ($iniText -match '(?m)^\s*policy_key=\s*$') 'generated ini leaves policy_key empty' 'policy_key would detach the policy layer'
    Check ($iniText -notmatch '(?m)^\s*(win32k|managed_updates|suppress_false_upgrade_notification)\s*=') 'generated ini has no upstream-only keys' 'upstream keys present'
    # Provenance in a comment is fine; what must not appear is an upstream-only
    # KEY, or a repo/URL pointing downloads at the old project.
    Check ($iniText -notmatch '(?m)^\s*\[tabs\]|^\s*\[keymapping\]') 'generated ini has no upstream-only sections' 'upstream section present'
    Check ($iniText -notmatch 'chrome_plus/releases') 'generated ini points at no upstream download URL' 'stale download URL'

    # --- extension watcher must not outlive its browser session ------------
    # Reported: "dù đã tắt brave vẫn còn 1 tiến trình powershell giữ folder
    # portable". The helper waited for "no brave process anywhere" under a
    # 12-hour deadline, so a stray child kept it alive and it held the folder.
    # It is handed the exact browser pid now, and a stale one is reaped.
    $wRoot = Join-Path $tmpRoot ([guid]::NewGuid().ToString('n').Substring(0, 6))
    New-Item -ItemType Directory -Path (Join-Path $wRoot 'data') -Force | Out-Null
    New-Item -ItemType Directory -Path (Join-Path $wRoot 'config') -Force | Out-Null
    [System.IO.File]::WriteAllText((Join-Path $wRoot 'config/defaults.json'), '{}', (New-Object System.Text.UTF8Encoding($false)))
    $wPidFile = Join-Path $wRoot 'data/.bof-watchdog.pid'

    Check ((Get-BofWatchdogPid -RootDir $wRoot) -eq 0) 'no pid file -> watcher pid 0' 'reported a pid'

    [System.IO.File]::WriteAllText($wPidFile, '999999', (New-Object System.Text.UTF8Encoding($false)))
    Check ((Get-BofWatchdogPid -RootDir $wRoot) -eq 0) 'dead pid in the file -> watcher pid 0' 'trusted a dead pid'

    $child = $null
    try { $child = Start-Process -FilePath 'sleep' -ArgumentList '300' -PassThru -ErrorAction Stop } catch { $child = $null }
    if ($child) {
        [System.IO.File]::WriteAllText($wPidFile, [string]$child.Id, (New-Object System.Text.UTF8Encoding($false)))
        Check ((Get-BofWatchdogPid -RootDir $wRoot) -eq $child.Id) 'live pid is reported' 'live pid not seen'
        Check ((Stop-BofWatchdog -RootDir $wRoot -Quiet) -eq $true) 'Stop-BofWatchdog reaps a live helper' 'did not reap'
        Start-Sleep -Milliseconds 400
        Check ($null -eq (Get-Process -Id $child.Id -ErrorAction SilentlyContinue)) 'reaped helper is really gone' 'still alive'
        Check (-not (Test-Path -LiteralPath $wPidFile)) 'reaping clears the pid file' 'pid file left behind'
    }

    # With a pid, the wait ends as soon as THAT process is gone, and a live one
    # hits a bounded timeout instead of the old 12-hour deadline.
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    Check ((Wait-BofBrowserGone -BrowserPid 999999 -TimeoutSec 30 -PollMs 200) -eq $true) 'gone pid -> wait returns true' 'did not return true'
    $sw.Stop()
    Check ($sw.ElapsedMilliseconds -lt 5000) 'gone pid -> wait returns promptly' ('took ' + $sw.ElapsedMilliseconds + 'ms')

    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    $timedOut = (Wait-BofBrowserGone -BrowserPid $PID -TimeoutSec 2 -PollMs 300)
    $sw.Stop()
    Check ($timedOut -eq $false) 'live pid -> wait times out instead of hanging' 'returned true'
    Check ($sw.ElapsedMilliseconds -lt 10000) 'live pid -> timeout is bounded' ('took ' + $sw.ElapsedMilliseconds + 'ms')

    # The default may not be measured in hours: a helper that outlives its
    # browser is exactly the reported bug.
    $src = Get-Content -LiteralPath (Join-Path $repoRoot 'src\common.ps1') -Raw
    $sig = [regex]::Match($src, '(?s)function Wait-BofBrowserGone.*?\$TimeoutSec = (\d+)')
    Check ($sig.Success -and [int]$sig.Groups[1].Value -le 3600) 'watcher default timeout is bounded (<= 1h)' ('got ' + $(if ($sig.Success) { $sig.Groups[1].Value } else { '?' }))

    # --- external-extension declarations ------------------------------------
    # Reported: <root>\Extensions survives a move, but modules that install
    # THEMSELVES (IDM / Avast / Yandex) do not. Restoring files+entry is not
    # enough: Chromium's ExternalProvider must still see a declaration, and the
    # vendor's does not travel with a portable folder. On Windows the folder
    # provider is compiled out, so the declaration has to go to the REGISTRY
    # (brave/brave-browser#37939: the key is still Google's). These checks pin
    # the key names and the platform gate, because getting either wrong makes
    # the whole feature silently do nothing - which is exactly what happened.
    $keyGoogle = Get-BofExternalExtensionRegistryKey
    $keyBrave  = Get-BofExternalExtensionRegistryKeyBrave
    Check ($keyGoogle -eq 'SOFTWARE\Google\Chrome\Extensions') 'declaration key is Google\Chrome\Extensions (what Brave reads today)' ('got ' + $keyGoogle)
    Check ($keyBrave -eq 'SOFTWARE\BraveSoftware\Brave\Extensions') 'the rebranded key is written too (#37939)' ('got ' + $keyBrave)

    # On this machine (Linux CI) the function must decline instead of writing a
    # file that Windows would never read.
    $dxRoot = Join-Path $tmpRoot ([guid]::NewGuid().ToString('n').Substring(0, 6))
    New-Item -ItemType Directory -Path (Join-Path $dxRoot 'config') -Force | Out-Null
    [System.IO.File]::WriteAllText((Join-Path $dxRoot 'config/defaults.json'), '{}', (New-Object System.Text.UTF8Encoding($false)))
    $dxVault = Get-BofVaultDir -RootDir $dxRoot
    New-Item -ItemType Directory -Path $dxVault -Force | Out-Null
    $dxVaultFile = Join-Path $dxVault 'extensions.json'
    $enc = New-Object System.Text.UTF8Encoding($false)
    $externalId = 'ngpampappnmepgilojfohadhhmbhlaek'
    $internalId = 'abcdefghijklmnopabcdefghijklmnop'

    $onWindows = if (Test-Path Variable:\IsWindows) { [bool]$IsWindows } else { $true }
    if (-not $onWindows) {
        Check ((Sync-BofExternalExtensionDeclarations -RootDir $dxRoot) -eq 'unsupported') 'non-Windows: declaration sync declines (no dead JSON folder)' 'wrote a file anyway'
    } else {
        # On Windows the entry must land in the registry, tagged as ours.
        [System.IO.File]::WriteAllText($dxVaultFile, ('{"settings":{"' + $externalId + '":{"location":3,"from_webstore":false,"update_url":"https://example.invalid/idm/crx"},"' + $internalId + '":{"location":1,"from_webstore":false}}}'), $enc)
        $r = Sync-BofExternalExtensionDeclarations -RootDir $dxRoot
        Check ($r -eq 'written' -or $r -eq 'ok') 'external entry -> declaration written' ('got ' + $r)
        $marker = 'HKCU:\{0}\{1}' -f $keyGoogle, $externalId
        if (Test-Path -LiteralPath $marker) {
            $props = Get-ItemProperty -LiteralPath $marker
            Check ($props.bof_declared -eq '1') 'declaration is tagged as ours' 'no ownership marker'
            Check ([string]$props.update_url -eq 'https://example.invalid/idm/crx') 'declaration reuses the entry update_url' 'update_url lost'
        }
        Check (-not (Test-Path -LiteralPath ('HKCU:\{0}\{1}' -f $keyGoogle, $internalId))) 'internal (location 1) extension is NOT declared' 'declared an internal one'
    }

    # --- 12. Secure Preferences + portable extension adoption --------------
    # Chromium keeps extensions.settings (ENFORCE_ON_LOAD) in Secure
    # Preferences; writing only Preferences is ignored once it exists, and
    # adding an entry without Chromium's HMAC makes PrefHashFilter delete it.
    $secRoot = Join-Path $tmpRoot ([guid]::NewGuid().ToString('n').Substring(0, 6))
    $secProf = Join-Path (Join-Path $secRoot 'data') 'Default'
    New-Item -ItemType Directory -Path $secProf -Force | Out-Null
    $idmExtId = 'ngpampappnmepgilojfohadhhmbhlaek'
    $keyB64 = 'MIIBIjANBgkqhkiG9w0BAQEFAAOCAQ8A'
    $secJson = '{"extensions":{"settings":{"' + $idmExtId + '":{"location":3,"from_webstore":false,"manifest":{"key":"' + $keyB64 + '"}},"abcdefghijklmnopabcdefghijklmnop":{"location":1,"state":1}}},"protection":{"macs":{}}}'
    [System.IO.File]::WriteAllText((Join-Path $secProf 'Secure Preferences'), $secJson, $enc)
    [System.IO.File]::WriteAllText((Join-Path $secProf 'Preferences'), '{"extensions":{"settings":{}}}', $enc)
    $idmVer = Join-Path (Join-Path (Join-Path $secProf 'Extensions') $idmExtId) '1.0'
    New-Item -ItemType Directory -Path $idmVer -Force | Out-Null
    [System.IO.File]::WriteAllText((Join-Path $idmVer 'manifest.json'), '{"name":"IDM Integration","version":"1.0"}', $enc)

    $merged = Get-BofProfileExtensionSettings -RootDir $secRoot
    Check ($null -ne (Get-BofProp -InputObject $merged -Name $idmExtId)) 'Secure Preferences extensions.settings is read' 'ignored Secure Preferences'
    $adoptedCount = Sync-BofPortableExtensionAdoption -RootDir $secRoot
    Check ($adoptedCount -eq 1) 'self-installing extension adopted into Extensions\' ('got ' + $adoptedCount)
    $portableManifest = Join-Path (Join-Path (Join-Path $secRoot 'Extensions') $idmExtId) 'manifest.json'
    Check (Test-Path -LiteralPath $portableManifest) 'adopted extension has flat manifest.json' 'no portable manifest'
    $adoptedManifest = Read-BofJson -Path $portableManifest
    Check ((Get-BofProp -InputObject $adoptedManifest -Name 'key') -eq $keyB64) 'manifest.key pinned for a stable ID across machines' 'key not injected'
    $secAfter = Read-BofJson -Path (Join-Path $secProf 'Secure Preferences')
    $secSettings = Get-BofJsonPath -InputObject $secAfter -Path 'extensions.settings'
    Check ($null -eq (Get-BofProp -InputObject $secSettings -Name $idmExtId)) 'stale profile entry removed (safe MAC removal)' 'entry still present'
    Check ($null -ne (Get-BofProp -InputObject $secSettings -Name 'abcdefghijklmnopabcdefghijklmnop')) 'internal extension left untouched' 'internal entry removed'
    Check (Test-Path -LiteralPath ((Join-Path $secProf 'Secure Preferences') + '.bof-adopt-backup')) 'adoption kept a backup' 'no backup'

    # Negative guard: turning the switch off must stop adoption.
    $offRoot = Join-Path $tmpRoot ([guid]::NewGuid().ToString('n').Substring(0, 6))
    $offProf = Join-Path (Join-Path $offRoot 'data') 'Default'
    $offCfg = Join-Path $offRoot 'config'
    New-Item -ItemType Directory -Path $offProf -Force | Out-Null
    New-Item -ItemType Directory -Path $offCfg -Force | Out-Null
    [System.IO.File]::WriteAllText((Join-Path $offCfg 'defaults.json'), '{"AdoptExternalExtensions": false}', $enc)
    [System.IO.File]::WriteAllText((Join-Path $offProf 'Secure Preferences'), ('{"extensions":{"settings":{"' + $idmExtId + '":{"location":3}}}}'), $enc)
    Check ((Sync-BofPortableExtensionAdoption -RootDir $offRoot) -eq 0) 'AdoptExternalExtensions=false disables adoption' 'ignored the switch'

    # Key rotation on another PC can wipe Secure Preferences and extensions
    # via kEncryptedPrefHashing (crbug.com/575543754).
    $flags = Get-BofFlags -RootDir $secRoot
    $iniFlags = Get-BofFlags -RootDir $secRoot -ForLoader
    Check ($flags -match '--disable-features=[^"]*EncryptedPrefHashing') 'launch flags disable EncryptedPrefHashing' 'flag missing'
    Check ($iniFlags -match '--disable-features=[^"]*EncryptedPrefHashing') 'ini flags disable EncryptedPrefHashing' 'flag missing'
    Check ((Get-BofExternalExtensionDeclaredCount -RootDir $secRoot) -ge 0) 'declared count returns cleanly' 'threw'

} finally {
    Remove-Item -LiteralPath $tmpRoot -Recurse -Force -ErrorAction SilentlyContinue
}

Write-Host ''
Write-Host ("Reset-diag fixtures: {0} passed, {1} failed." -f $pass, $fail) -ForegroundColor Cyan
exit $(if ($fail -gt 0) { 1 } else { 0 })
