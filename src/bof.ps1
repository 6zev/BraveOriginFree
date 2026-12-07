<#
.SYNOPSIS
  BraveOriginFree - single PowerShell entry point used by every .bat.

.DESCRIPTION
  Brave.bat, install.bat, Policies.bat, FixShields.bat and CheckUpdate.bat
  are thin wrappers: they download nothing, decide nothing and hold no path.
  They all call `powershell -File src\bof.ps1 -Action <name>` and this file
  asks src\common.ps1 for the layout.

.PARAMETER Action
  launch      seed + activation + reset guard, then start Brave
  status      one-screen diagnostics (paths, activation, guard, policies)
  seed        seed only (no browser start)
  install     download official Brave Origin build into bin\
  policies    (un)register the settings policies            -> handled by src\policies.ps1
  fix-shields (re)seed Shields filter lists                 -> handled by src\fix-shields.ps1
              -Diagnose maps to its -Status switch
  update      update check / install                        -> handled by src\update.ps1
  default     register as default browser surface           -> handled by make-default.ps1
  resetdiag   why "Brave reset these settings" appears, what got reset, and
              whether cookies can still be decrypted on this machine
  tamper      reproduce that dialog on purpose (edits the tracked prefs of a
              closed profile, backup kept next to Preferences)
  untamper    put the original Preferences back
  rebaseline  drop Secure Preferences so Chromium re-stamps the pref MACs
              instead of resetting DSE / homepage / pinned tabs / extensions
  chromeplus  report / install the portable loader (chrome-next-mini:
              bin\version.dll + bin\chrome++.ini). Loader only: it does not
              change cookies or the pref MACs - but its extensions_dir is what
              makes <root>\Extensions follow the folder across machines.
  fixext      put back extensions Brave dropped (files + registry entry) from
              this machine's vault - for externally installed modules such as
              the IDM integration, which lose their folder as well as the pref
  packageloader
              build-time: install the loader and write chrome++.ini carrying
              the full switch set, so a BARE bin\brave.exe starts activated
              with the same flags as the launcher (used by CI packaging).
#>

[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [ValidateSet('launch','status','seed','install','policies','fix-shields','update','default',
                 'resetdiag','tamper','untamper','rebaseline','chromeplus','packageloader',
                 'fixext','postexit','stopwatch','help')]
    [string]$Action,

    [switch]$CheckOnly,
    [ValidateSet('on','off','status')]
    [string]$Policies,
    [switch]$Force,
    [switch]$FixFlags,
    [Parameter(DontShow)]
    [switch]$Diagnose,
    # postexit: the brave.exe this helper should watch. Set by the launcher;
    # 0 means "fall back to 'any brave process anywhere'".
    [int]$BrowserPid = 0,
    [switch]$NoPause,
    [switch]$Quiet
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'common.ps1')

$P = Get-BofPathHere

function Show-BofBanner {
    param([string]$Text)
    Write-Host ''
    Write-Host ' ============================================' -ForegroundColor Cyan
    Write-Host ("   {0}" -f $Text) -ForegroundColor Cyan
    Write-Host ' ============================================' -ForegroundColor Cyan
    Write-Host ''
}

function Show-BofHelp {
    Show-BofBanner 'Brave Origin Free'
    Write-Host '  Brave.bat            start the browser (the only entry point)'
    Write-Host '  Brave.bat --status   diagnostics: paths, activation, guard, policies'
    Write-Host ''
    Write-Host ' Maintenance (tools\)' -ForegroundColor DarkGray
    Write-Host '  tools\install.bat       first-time install (downloads official build)'
    Write-Host '  tools\CheckUpdate.bat   update to the newest Brave Origin build'
    Write-Host '  tools\FixShields.bat    repair Shields filter lists'
    Write-Host '  tools\Policies.bat      settings policies (DSE / extensions / tabs)'
    Write-Host '  tools\MakeDefault.bat   register as default browser'
    Write-Host ''
    Write-Host '  Brave.bat --resetdiag    why "Brave reset these settings" happens'
    Write-Host '  Brave.bat --tamper       force that dialog (test the guard)'
    Write-Host '  Brave.bat --untamper     restore Preferences after --tamper'
    Write-Host '  Brave.bat --chromeplus   install the portable loader (no console flash)'
    Write-Host '  Brave.bat --fixext       reinstall dropped extensions from the vault'
    Write-Host '  Brave.bat --stopwatch    end the background extension watcher'
    Write-Host '  Brave.bat --rebaseline   drop the pref-MAC baseline'
    Write-Host ''
}

function Invoke-BofLaunch {
    if (-not (Test-Path -LiteralPath $P.OriginExe)) {
        Write-Host '[!] Brave Origin not found.' -ForegroundColor Yellow
        Write-Host '[~] Starting installer...' -ForegroundColor Yellow
        Start-Sleep -Seconds 2
        & (Join-Path $P.ToolsDir 'install.bat')
        return
    }

    # The reset guard is best effort: if seeding fails (locked/mangled
    # Local State, odd JSON) the browser must still start. A crash here is
    # invisible in -Quiet mode and looks like "Brave.bat does nothing".
    try {
        if (-not $Quiet) {
            $report = Set-BofProfileSeed
            if ($report.Seeded) {
                $why = if ($report.PathChanged) { 'folder moved - settings re-asserted' } else { 'first run in this profile' }
                Write-Host ("[O] Reset guard active ({0})" -f $why) -ForegroundColor Green
            }
        } else {
            Set-BofProfileSeed -Quiet | Out-Null
        }
    } catch {
        if (-not $Quiet) {
            Write-Host ("[!] Reset guard skipped: {0}" -f $_.Exception.Message) -ForegroundColor Yellow
        }
    }

    $flags = Get-BofFlags
    $browser = Start-Process -FilePath $P.OriginExe -ArgumentList $flags -WorkingDirectory $P.BinDir -PassThru

    # Automatic extension vault: a hidden helper waits for the browser to exit,
    # then repairs what Brave dropped during the session and snapshots what was
    # installed during it. No user command involved. It is handed the exact pid
    # it should watch - otherwise it waits for "any brave process anywhere",
    # which is how it ended up living on (and holding the folder) after the
    # browser was closed.
    $browserPid = 0
    if ($browser) { $browserPid = $browser.Id }
    $watch = Start-BofPostExitRepair -RootDir $P.RootDir -BrowserPid $browserPid
    if (-not $Quiet -and $watch -eq 'failed') {
        Write-Host '[!] Extension watcher could not start (Brave.bat --fixext still works).' -ForegroundColor Yellow
    }
    return
}

function Show-BofStatus {
    Show-BofBanner 'Brave Origin Free - Status'

    $state = if (Test-Path -LiteralPath $P.OriginExe) { (Get-Item $P.OriginExe).VersionInfo.FileVersion } else { 'not installed' }
    $act   = Get-BofActivationStatus
    $sh    = Get-BofShieldsState
    $moved = Test-BofPathChanged
    $bad   = Get-BofLaunchersWithBadFlag
    $pol   = $null
    $polFile = Join-Path $P.SrcDir 'policies.ps1'
    if (Test-Path -LiteralPath $polFile) {
        # policies.ps1 defines Get-BofPolicyState; -DotOnly stops it before its
        # own CLI switch runs.
        . $polFile -DotOnly
        if (Get-Command Get-BofPolicyState -ErrorAction SilentlyContinue) {
            $pol = Get-BofPolicyState -RootDir $P.RootDir
        }
    }

    Write-Host ' Paths' -ForegroundColor Cyan
    Write-Host ("   root       {0}" -f $P.RootDir)            -ForegroundColor Gray
    Write-Host ("   bin        {0}" -f $P.BinDir)             -ForegroundColor Gray
    Write-Host ("   profile    {0}" -f $P.DataDir)            -ForegroundColor Gray
    Write-Host ("   version    {0}" -f $state)                -ForegroundColor Gray
    Write-Host ''
    Write-Host ' Reset guard' -ForegroundColor Cyan
    Write-Host ("   activation {0}" -f $act) -ForegroundColor Gray
    Write-Host ("   path       {0}" -f $(if ($moved -eq $true) { 'CHANGED since last launch (guard will re-seed)' } elseif ($moved -eq $false) { 'unchanged' } else { 'not recorded yet' })) -ForegroundColor Gray
    Write-Host ("   master_preferences {0}" -f $(if (Test-Path (Join-Path $P.DataDir 'master_preferences')) { 'present' } else { 'missing' })) -ForegroundColor Gray
    Write-Host ''
    Write-Host ' Shields' -ForegroundColor Cyan
    Write-Host ("   adblock cache {0} ({1} files)" -f $(if ($sh.CacheOk) { 'present' } else { 'empty' }), $sh.ListFiles) -ForegroundColor Gray
    if (@($bad).Count -gt 0) { Write-Host ("   [!] --disable-component-update in: {0}" -f ($bad -join ', ')) -ForegroundColor Yellow }
    Write-Host ''
    Write-Host ' Loader' -ForegroundColor Cyan
    $cpState = Get-BofChromePlusState -RootDir $P.RootDir
    $byLoader = Test-BofPortableByLoader
    Write-Host ("   loader         {0}" -f $(if ($cpState.Active) { 'active (version.dll + chrome++.ini)' } elseif ($cpState.DllOk) { 'dll present, ini missing -> run --chromeplus' } else { 'not installed (Brave.bat --chromeplus)' })) -ForegroundColor Gray
    Write-Host ("   profile owner  {0}" -f $(if ($byLoader) { 'chrome++.ini (data_dir/cache_dir)' } else { 'command line (--user-data-dir fallback)' })) -ForegroundColor Gray
    # policy_key is load-bearing: a non-empty value makes the loader redirect
    # policy reads to ...\Brave_<value>, which would silently detach the
    # registry half of the reset guard.
    if ($cpState.Active) {
        $iniText = Get-Content -LiteralPath $cpState.Ini -Raw -ErrorAction SilentlyContinue
        $pk = [regex]::Match([string]$iniText, '(?im)^\s*policy_key\s*=\s*(?<v>.*)$')
        $pkValue = if ($pk.Success) { $pk.Groups['v'].Value.Trim() } else { '<absent>' }
        if ($pkValue) {
            Write-Host ("   [!] policy_key = {0} - policy reads are redirected to Brave_{0}, so the reset guard's policies are ignored. Set it empty." -f $pkValue) -ForegroundColor Yellow
        } else {
            Write-Host '   policy_key     empty (policy layer intact)' -ForegroundColor Gray
        }
    }
    Write-Host ''
    Write-Host ' Extensions' -ForegroundColor Cyan
    $portableExt = @(Get-BofPortableExtension -RootDir $P.RootDir)
    $exState = Get-BofExtensionState -RootDir $P.RootDir
    Write-Host ("   Extensions\    {0}" -f $(if (Test-Path -LiteralPath $P.ExtDir) { ('{0} folder(s) auto-loaded by the loader' -f @($portableExt).Count) } else { 'absent (created on the first --chromeplus seed)' })) -ForegroundColor Gray
    if (@($portableExt).Count -gt 0) {
        foreach ($dir in @($portableExt)) {
            Write-Host ("                  {0}" -f (Split-Path -Parent $dir | Split-Path -Leaf)) -ForegroundColor DarkGray
        }
    }
    Write-Host ("   on disk        {0}  registered {1}" -f $exState.OnDiskCount, $exState.RegisteredCount) -ForegroundColor Gray
    # Registry declarations: on Windows the folder loader is compiled out, so
    # this is the only thing that keeps a self-installing module alive.
    $declCount = 0
    foreach ($keyPath in @((Get-BofExternalExtensionRegistryKey), (Get-BofExternalExtensionRegistryKeyBrave))) {
        foreach ($hive in @('HKCU', 'HKLM')) {
            $base = '{0}:\{1}' -f $hive, $keyPath
            if (-not (Test-Path -LiteralPath $base)) { continue }
            foreach ($child in @(Get-ChildItem -LiteralPath $base -ErrorAction SilentlyContinue)) {
                $owner = Get-ItemProperty -LiteralPath $child.PSPath -Name 'bof_declared' -ErrorAction SilentlyContinue
                if ($null -ne $owner) { $declCount++ }
            }
        }
    }
    Write-Host ("   declared       {0}  (registry, for self-installing modules)" -f $declCount) -ForegroundColor Gray
    # The watcher is a background powershell.exe that outlives the launcher, so
    # "why is something still holding this folder?" has to be answerable here.
    $watchPid = Get-BofWatchdogPid -RootDir $P.RootDir
    $watchState = if ($watchPid -gt 0) { "running (pid $watchPid) - exits with the browser session" }
                  else { 'not running' }
    Write-Host ("   watcher        {0}" -f $watchState) -ForegroundColor Gray
    Write-Host ''
    Write-Host ' Reset guard baseline' -ForegroundColor Cyan
    $tp = Get-BofTrackedPrefState -RootDir $P.RootDir
    $mc = Test-BofMachineChanged -RootDir $P.RootDir
    Write-Host ("   MAC baseline   {0}" -f $(if ($tp.SecurePreferencesExists) { 'Secure Preferences present' } else { 'absent (Chromium re-baselines)' })) -ForegroundColor Gray
    Write-Host ("   machine        {0}" -f $(if ($mc -eq $true) { 'CHANGED since last launch' } elseif ($mc -eq $false) { 'same PC / account' } else { 'not recorded yet' })) -ForegroundColor Gray
    Write-Host ("   last reset     {0}" -f $(if (@($tp.ResetList).Count -gt 0) { (@($tp.ResetList) -join ', ') } else { 'none recorded' })) -ForegroundColor Gray
    Write-Host ''
    Write-Host ' Settings policies' -ForegroundColor Cyan
    if ($pol) {
        Write-Host ("   HKLM        {0}" -f $pol.Machine) -ForegroundColor Gray
        Write-Host ("   HKCU        {0}" -f $pol.User)    -ForegroundColor Gray
        Write-Host ("   source      {0}" -f $pol.Source)  -ForegroundColor Gray
        Write-Host ("   DSE         {0}" -f $pol.DefaultSearchEngine) -ForegroundColor Gray
        Write-Host ("   home        {0} (show button: {1})" -f $pol.Homepage, $pol.HomepageLocation) -ForegroundColor Gray
        Write-Host ("   extensions  {0}" -f $pol.Extensions) -ForegroundColor Gray
        Write-Host ("   pinned      {0}" -f $pol.PinnedTabs) -ForegroundColor Gray
    } else {
        Write-Host '   (policies.ps1 not found)' -ForegroundColor Yellow
    }
    Write-Host ''
}

function Show-BofResetDiag {
    Show-BofBanner 'Diagnostics - "Brave reset these settings"'

    $d  = Get-BofDefaults
    $st = Get-BofTrackedPrefState -RootDir $P.RootDir
    $ck = Get-BofCookieCryptoState -RootDir $P.RootDir
    $mc = Test-BofMachineChanged -RootDir $P.RootDir

    Write-Host ' Profile' -ForegroundColor Cyan
    Write-Host ("   Preferences        {0}" -f $(if ($st.PreferencesExists) { $st.Preferences } else { 'missing - start Brave once' })) -ForegroundColor Gray
    Write-Host ("   MAC baseline       {0}" -f $(if ($st.SecurePreferencesExists) { 'Secure Preferences present' } else { 'absent - Chromium re-baselines on next start' })) -ForegroundColor Gray
    Write-Host ("   machine record     {0}" -f $(if ($mc -eq $true) { 'CHANGED PC / Windows account since last launch' } elseif ($mc -eq $false) { 'same PC / account as last launch' } else { 'not recorded yet (first launch here)' })) -ForegroundColor Gray

    Write-Host ''
    Write-Host ' What Chromium last reset (this is what builds the dialog)' -ForegroundColor Cyan
    if (@($st.ResetList).Count -eq 0) {
        Write-Host '   nothing recorded (prefs.tracked_preferences_reset is empty)' -ForegroundColor Gray
    } else {
        if ($st.ResetTimeUtc) {
            Write-Host ("   at {0:yyyy-MM-dd HH:mm} UTC" -f [datetime]$st.ResetTimeUtc) -ForegroundColor Gray
        }
        foreach ($path in @($st.ResetList)) {
            $label = Get-BofProp -InputObject $script:BofTrackedPrefs -Name $path
            if (-not $label) { $label = 'other tracked pref' }
            Write-Host ("   - {0}   ({1})" -f $path, $label) -ForegroundColor Gray
        }
    }

    Write-Host ''
    Write-Host ' Tracked values right now' -ForegroundColor Cyan
    foreach ($path in @($st.Values.Keys)) {
        $value = $st.Values[$path]
        if ($null -eq $value) { $value = '<null>' }
        if ($value -is [System.Array]) {
            $text = ('[{0} item(s)] {1}' -f @($value).Count, (@($value) -join ', '))
        } elseif (Test-BofObject $value) {
            $text = ('<object: {0} key(s)>' -f @($value.PSObject.Properties).Count)
        } else {
            $text = [string]$value
        }
        if ($text.Length -gt 70) { $text = $text.Substring(0, 67) + '...' }
        Write-Host ("   {0,-30} {1}" -f $path, $text) -ForegroundColor Gray
    }

    Write-Host ''
    Write-Host ' Switches used by the next launch' -ForegroundColor Cyan
    Write-Host ("   --disable-machine-id                {0}" -f $(if ($d.DisableMachineId) { 'ON  (pref MAC not machine-bound)' } else { 'off' })) -ForegroundColor Gray
    Write-Host ("   --disable-features=...DseReset      {0}" -f $(if ($d.DisableTamperedDseReset) { 'ON  (DSE bubble suppressed)' } else { 'off' })) -ForegroundColor Gray
    Write-Host ("   --disable-encryption-win            {0}" -f $(if ($d.DisableEncryptionWin) { 'ON' } else { 'off (no-op on 1.102.x anyway)' })) -ForegroundColor Gray
    Write-Host ("   rebaseline on machine change        {0}" -f $(if ($d.RebaselineOnMachineChange) { 'ON' } else { 'off' })) -ForegroundColor Gray

    Write-Host ''
    Write-Host ' Cookies / sessions (the "all my accounts got logged out" part)' -ForegroundColor Cyan
    Write-Host ("   Local State os_crypt   {0}" -f $(if ($ck.HasOsCrypt) { $(if ($ck.EncryptedKey) { 'encrypted_key present' } else { 'no encrypted_key' }) } else { 'no os_crypt block' })) -ForegroundColor Gray
    Write-Host ("   DPAPI key on this PC   {0}" -f $ck.KeyState) -ForegroundColor $(if ($ck.KeyState -eq 'NOT decryptable') { 'Yellow' } else { 'Gray' })
    Write-Host ("   app-bound key          {0}" -f $(if ($ck.AppBoundKey) { 'present (v20, bound to this Windows user + app path)' } else { 'absent' })) -ForegroundColor Gray
    Write-Host ("   cookie DB              {0}" -f $(if ($ck.CookieDbExists) { ('{0:N0} bytes, {1:yyyy-MM-dd HH:mm}' -f $ck.CookieDbBytes, $ck.CookieDbTime) } else { 'missing' })) -ForegroundColor Gray

    Write-Host ''
    Write-Host ' Per-machine vault (data\.bof-vault\<machine>\)' -ForegroundColor Cyan
    $vaultDir = Get-BofVaultDir -RootDir $P.RootDir
    $vaultKeyFile = Join-Path $vaultDir 'os_crypt.json'
    $vaultExtFile = Join-Path $vaultDir 'extensions.json'
    $savedKeyHash = ''
    if (Test-Path -LiteralPath $vaultKeyFile) {
        $savedKeyHash = Get-BofStringHash ([string](Get-BofProp -InputObject (Read-BofJson -Path $vaultKeyFile) -Name 'encrypted_key'))
    }
    $currentKeyHash = Get-BofStringHash ([string](Get-BofProp -InputObject (Get-BofJsonPath -InputObject (Read-BofJson -Path $ck.LocalState) -Path 'os_crypt' -Default $null) -Name 'encrypted_key'))
    Write-Host ("   cookie key saved   {0}" -f $(if ($savedKeyHash) { $savedKeyHash } else { 'not saved yet for this PC' })) -ForegroundColor Gray
    Write-Host ("   cookie key now     {0}" -f $(if ($currentKeyHash) { $currentKeyHash } else { 'none in Local State' })) -ForegroundColor Gray
    Write-Host ("   this PC can use it {0}" -f $ck.KeyState) -ForegroundColor Gray
    Write-Host ("   extension snapshot {0}" -f $(if (Test-Path -LiteralPath $vaultExtFile) { 'present' } else { 'not saved yet' })) -ForegroundColor Gray

    $snapExt = Join-Path (Get-BofExtensionSnapshotDir -RootDir $P.RootDir) 'files'
    $snapIds = @()
    if (Test-Path -LiteralPath $snapExt) {
        foreach ($dir in @(Get-ChildItem -LiteralPath $snapExt -Directory -ErrorAction SilentlyContinue)) {
            $snapIds += $dir.Name
        }
    }
    Write-Host ("   extension files    {0} folder(s) in the vault" -f @($snapIds).Count) -ForegroundColor Gray

    $ex = Get-BofExtensionState -RootDir $P.RootDir
    Write-Host ("   extensions on disk {0}  registered {1}" -f $ex.OnDiskCount, $ex.RegisteredCount) -ForegroundColor $(if ($ex.OnDiskCount -gt $ex.RegisteredCount) { 'Yellow' } else { 'Gray' })
    if (@($ex.RegisteredMissing).Count -gt 0) {
        Write-Host ("   registered but missing on disk: {0}" -f (@($ex.RegisteredMissing) -join ', ')) -ForegroundColor Yellow
    }

    # After "I extracted a new build over the old one and lost everything" the
    # only question that matters is which copies are still around. Show every
    # candidate in one place instead of making the user guess.
    Write-Host ''
    Write-Host ' Recovery - every copy of the profile that still exists' -ForegroundColor Cyan
    $recovery = @(
        @{ Name = 'live Local State';      Path = $P.LocalState }
        @{ Name = 'live Preferences';      Path = $P.Preferences }
        @{ Name = 'live cookie DB';        Path = $P.CookieDb }
        @{ Name = 'Local State backup';    Path = (Join-Path $P.DataDir 'Local State.bof-crypt-backup') }
        @{ Name = 'Preferences backup';    Path = (Join-Path $P.DataDir 'Local State.bof-ext-backup') }
        @{ Name = 'cookie DB backup';      Path = "$($P.CookieDb).bof-backup" }
        @{ Name = 'tamper backup';         Path = "$($P.Preferences).bof-tamper-backup" }
    )
    foreach ($item in $recovery) {
        if (Test-Path -LiteralPath $item.Path) {
            $fi = Get-Item -LiteralPath $item.Path -ErrorAction SilentlyContinue
            $when = if ($fi) { $fi.LastWriteTime.ToString('yyyy-MM-dd HH:mm') } else { '?' }
            $size = if ($fi) { $fi.Length } else { 0 }
            Write-Host ("   {0,-20} {1,12:N0} B  {2}" -f $item.Name, $size, $when) -ForegroundColor Gray
        }
    }
    if (Test-Path -LiteralPath $vaultDir) {
        foreach ($machine in @(Get-ChildItem -LiteralPath $vaultDir -Directory -ErrorAction SilentlyContinue)) {
            $vk = Join-Path $machine.FullName 'os_crypt.json'
            $vc = Join-Path (Join-Path $machine.FullName 'cookies') 'Cookies'
            if (Test-Path -LiteralPath $vk) { Write-Host ("   vault key          {0}" -f $machine.Name) -ForegroundColor Green }
            if (Test-Path -LiteralPath $vc) {
                $fi = Get-Item -LiteralPath $vc -ErrorAction SilentlyContinue
                Write-Host ("   vault cookie DB    {0}  ({1:N0} B)" -f $machine.Name, $(if ($fi) { $fi.Length } else { 0 })) -ForegroundColor Green
            }
        }
    }

    Write-Host ''
    Write-Host ' What to do' -ForegroundColor Cyan
    if ($ck.KeyState -eq 'NOT decryptable') {
        Write-Host '   The cookie key in Local State was sealed by another Windows account or PC.' -ForegroundColor Yellow
        Write-Host '   Brave cannot read it, so it drops every cookie on the next start: that is' -ForegroundColor Yellow
        Write-Host '   exactly why all accounts are logged out. Nothing can decrypt it here -' -ForegroundColor Yellow
        Write-Host '   log in once on this machine and keep this folder on this machine from then on.' -ForegroundColor Yellow
    }
    if ($ck.KeyState -eq 'decryptable' -and $savedKeyHash -and $currentKeyHash -ne $savedKeyHash) {
        Write-Host '   Another PC wrote its cookie key into Local State. The vault kept yours,' -ForegroundColor Yellow
        Write-Host '   so the next launch restores it and this PC''s cookies decrypt again.' -ForegroundColor Yellow
    }
    if ($ex.OnDiskCount -gt $ex.RegisteredCount) {
        Write-Host ('   {0} extension folder(s) on disk are not registered - Brave will drop them.' -f ($ex.OnDiskCount - $ex.RegisteredCount)) -ForegroundColor Yellow
        Write-Host '   The next launch re-registers them from this PC''s snapshot (KeepExtensionBackup).' -ForegroundColor Yellow
    }
    $recoverable = @($snapIds | Where-Object { $ex.OnDisk -notcontains $_ })
    if (@($recoverable).Count -gt 0) {
        Write-Host ('   in the vault but not on disk: {0}' -f (@($recoverable) -join ', ')) -ForegroundColor Yellow
        Write-Host '   Brave.bat --fixext brings them back (files + registry entry).' -ForegroundColor Yellow
    }
    if (@($st.ResetList).Count -gt 0) {
        Write-Host '   A dialog will show until the recorded reset is 5 days old or one of the' -ForegroundColor Gray
        Write-Host '   tracked values matches again; --rebaseline stops the next one.' -ForegroundColor Gray
    }
    if (-not $d.DisableMachineId) {
        Write-Host '   DisableMachineId is off: any folder move to another PC will reset the 5 tracked prefs.' -ForegroundColor Yellow
    }
    # Lost everything after extracting a newer build over this folder?
    # data\Local State holding no os_crypt while a vault key exists is the
    # signature of a seed file overwriting the live profile.
    $liveHasKey = $ck.HasOsCrypt -and $ck.EncryptedKey
    if (-not $liveHasKey -and $savedKeyHash) {
        Write-Host '   Local State has no cookie key, but this PC''s vault has one. If a newer' -ForegroundColor Yellow
        Write-Host '   build was extracted over this folder, the seed Local State overwrote the' -ForegroundColor Yellow
        Write-Host '   live one. The vault key is what your cookies were encrypted with - keep the' -ForegroundColor Yellow
        Write-Host '   folder, and restore Local State from a backup below before starting Brave.' -ForegroundColor Yellow
    }
    Write-Host '   Reproduce on demand: Brave.bat --tamper   (undo: --untamper)' -ForegroundColor Gray
    Write-Host ''
}

function Invoke-BofTamper {
    param([switch]$Restore)

    Show-BofBanner $(if ($Restore) { 'Restoring Preferences (undo --tamper)' } else { 'Forcing "Brave reset these settings"' })
    try {
        $result = Invoke-BofTamperTrackedPrefs -RootDir $P.RootDir -Restore:$Restore
    } catch {
        Write-Host ("[x] {0}" -f $_.Exception.Message) -ForegroundColor Red
        return 1
    }

    if ($Restore) {
        Write-Host '[O] Preferences restored from Preferences.bof-tamper-backup.' -ForegroundColor Green
        Write-Host '    Start Brave.bat: no reset should be reported.' -ForegroundColor Gray
    } else {
        Write-Host ("[O] Tampered: {0}" -f $result) -ForegroundColor Green
        Write-Host '    Backup: Preferences.bof-tamper-backup' -ForegroundColor Gray
        Write-Host ''
        Write-Host '    Now start Brave.bat. Chromium sees the MACs no longer match, resets' -ForegroundColor Gray
        Write-Host '    those settings and Brave shows the dialog. Check with --resetdiag.' -ForegroundColor Gray
        Write-Host '    Undo: Brave.bat --untamper' -ForegroundColor Gray
    }
    Write-Host ''
    return 0
}

function Invoke-BofChromePlus {
    param([switch]$CheckOnly)

    Show-BofBanner 'Portable loader (chrome-next-mini)'
    $state = Get-BofChromePlusState -RootDir $P.RootDir
    Write-Host ("   version.dll    {0}" -f $(if ($state.DllOk) { 'present' } else { 'missing' })) -ForegroundColor Gray
    Write-Host ("   chrome++.ini   {0}" -f $(if ($state.IniOk) { 'present' } else { 'missing' })) -ForegroundColor Gray
    Write-Host ''
    if ($CheckOnly) { return 0 }

    try {
        $tag = Install-BofChromePlus -RootDir $P.RootDir
        Write-Host ("[O] Portable loader {0} installed next to brave.exe." -f $tag) -ForegroundColor Green
        Write-Host '    chrome++.ini: data_dir=..\data, cache_dir=..\data\cache, extensions_dir=..\Extensions' -ForegroundColor Gray
        Write-Host '                  ignore_policies=0 (keep the policy layer), policy_key empty (keep the guard)' -ForegroundColor Gray
        Write-Host '    Re-run this after a Brave update (bin\ is replaced).' -ForegroundColor Gray
    } catch {
        Write-Host ("[x] {0}" -f $_.Exception.Message) -ForegroundColor Red
        Write-Host '    Manual: newest release from https://github.com/bibicadotnet/chrome-next-mini/releases' -ForegroundColor Gray
        Write-Host ('    -> copy version.dll into {0}, then run this again for the ini.' -f $P.BinDir) -ForegroundColor Gray
        return 1
    }
    Write-Host ''
    return 0
}

function Invoke-BofPackageLoader {
    <#
      Used by the release workflow. Writes the loader + an ini whose
      command_line is the loader form of Get-BofFlags, so double-clicking
      bin\brave.exe (no .bat at all) starts the browser with the same switches
      as Brave.bat and reads the profile shipped in data\.
    #>
    param([switch]$SkipDownload)

    $flags = Get-BofFlags -RootDir $P.RootDir -ForLoader
    if (-not $SkipDownload) {
        $tag = Install-BofChromePlus -RootDir $P.RootDir
        Write-Host ("[O] Portable loader {0} staged in bin\." -f $tag) -ForegroundColor Green
    }
    $ini = New-BofChromePlusIni -RootDir $P.RootDir -CommandLine $flags
    Write-Host ("[O] {0}" -f $ini) -ForegroundColor Green
    Write-Host ("    command_line = {0}" -f $flags) -ForegroundColor Gray
    return 0
}

function Invoke-BofPostExitRepair {
    <#
      Hidden helper (started by the launcher, -Action postexit): wait for the
      browser session to end, repair, snapshot, clear the pid file.

      -BrowserPid is the brave.exe to watch. It is optional so the action can
      still be driven by hand for diagnosis; without it the wait falls back to
      "no brave process anywhere", which is only safe because the timeout is
      now bounded (see Wait-BofBrowserGone).
    #>
    param([int]$BrowserPid = 0)

    $pidFile = Join-Path $P.DataDir '.bof-watchdog.pid'
    try {
        $null = Wait-BofBrowserGone -BrowserPid $BrowserPid
        $null = Repair-BofExtensionRegistry -RootDir $P.RootDir
        $null = Save-BofExtensionSnapshot -RootDir $P.RootDir
        $null = Sync-BofExternalExtensionDeclarations -RootDir $P.RootDir
        $null = Save-BofCryptKeyVault -RootDir $P.RootDir
        $null = Save-BofCookieDbSnapshot -RootDir $P.RootDir
    } catch {
        # A hidden helper must never pop a window or leave a lock behind.
    } finally {
        Remove-Item -LiteralPath $pidFile -Force -ErrorAction SilentlyContinue
    }
    return 0
}

function Invoke-BofFixExtensions {
    Show-BofBanner 'Extensions - restore from the vault'
    if (Test-BofRunning) {
        Write-Host '[~] Closing Brave first (extension files are locked while it runs)...' -ForegroundColor Yellow
        if (-not (Stop-BofBrowser)) {
            Write-Host '[x] Brave is still running - close it and retry.' -ForegroundColor Red
            return 1
        }
    }

    $before = Get-BofExtensionState -RootDir $P.RootDir
    $result = Repair-BofExtensionRegistry -RootDir $P.RootDir
    $null = Save-BofExtensionSnapshot -RootDir $P.RootDir
    $decl = Sync-BofExternalExtensionDeclarations -RootDir $P.RootDir
    $after = Get-BofExtensionState -RootDir $P.RootDir

    Write-Host ("   on disk  {0} -> {1}" -f $before.OnDiskCount, $after.OnDiskCount) -ForegroundColor Gray
    Write-Host ("   registry {0} -> {1}" -f $before.RegisteredCount, $after.RegisteredCount) -ForegroundColor Gray
    Write-Host ("   declared {0}" -f $(switch ($decl) {
        'written'  { 'yes (registry - they survive the next start)' }
        'cleaned'  { 'withdrawn (no self-installed extension left to declare)' }
        'disabled' { 'off (ExternalExtensionDeclarations = false)' }
        default    { 'nothing to declare' }
    })) -ForegroundColor Gray
    switch ($result) {
        'healed+files'     { Write-Host '[O] Restored the extension folders and their registry entries.' -ForegroundColor Green }
        'healed'           { Write-Host '[O] Restored the registry entries (folders were still on disk).' -ForegroundColor Green }
        'nothing-on-disk'  { Write-Host '[!] The vault has entries but no files for them - reinstall that extension once.' -ForegroundColor Yellow }
        'no-snapshot'      { Write-Host '[~] Nothing snapshotted yet for this PC. Start Brave once so the vault fills.' -ForegroundColor Yellow }
        default            { Write-Host '[~] Nothing to repair - disk and registry agree.' -ForegroundColor Gray }
    }
    Write-Host ''
    Write-Host '    A module that installs itself (IDM integration, Avast, Yandex) needs' -ForegroundColor Gray
    Write-Host '    three things, and it is removed again if any is missing: the files,' -ForegroundColor Gray
    Write-Host '    its Preferences entry, and a declaration next to brave.exe' -ForegroundColor Gray
    Write-Host '    (registry entry under Google\\Chrome\\Extensions). All three are handled now.' -ForegroundColor Gray
    Write-Host '    A module that was never snapshotted on this PC still has to be' -ForegroundColor Gray
    Write-Host '    installed once by its own installer; the vault keeps it from then on.' -ForegroundColor Gray
    Write-Host ''
    return 0
}

function Invoke-BofRebaseline {
    Show-BofBanner 'Dropping the pref-MAC baseline'
    if (Test-BofRunning) {
        Write-Host '[~] Closing Brave first...' -ForegroundColor Yellow
        if (-not (Stop-BofBrowser)) {
            Write-Host '[x] Brave is still running - close it and retry.' -ForegroundColor Red
            return 1
        }
    }
    if (Remove-BofSecurePreferences -RootDir $P.RootDir) {
        Write-Host '[O] Secure Preferences removed (backup: Secure Preferences.bof-backup).' -ForegroundColor Green
        Write-Host '    Brave re-stamps the MACs from the current values on the next start,' -ForegroundColor Gray
        Write-Host '    so nothing is reported as changed from outside.' -ForegroundColor Gray
    } else {
        Write-Host '[~] No Secure Preferences yet - nothing to drop.' -ForegroundColor Gray
    }
    Write-Host ''
    return 0
}

function Invoke-BofStopWatchdog {
    <#
      Ends the background watcher by hand. This is the escape hatch for a helper
      left over from a session that was force-killed (or from a build older than
      the BrowserPid fix), which would otherwise sit there holding the portable
      folder until its timeout expired.
    #>
    Show-BofBanner 'Extension watcher'
    $watchPid = Get-BofWatchdogPid -RootDir $P.RootDir
    if ($watchPid -le 0) {
        Write-Host '[~] No watcher is running for this folder.' -ForegroundColor Gray
        Write-Host ''
        return 0
    }
    if (Stop-BofWatchdog -RootDir $P.RootDir) {
        Write-Host ('[O] Stopped the watcher (pid {0}); the folder is released.' -f $watchPid) -ForegroundColor Green
        Write-Host '    The next Brave.bat start launches a fresh one.' -ForegroundColor Gray
    } else {
        Write-Host ('[x] Could not stop pid {0} - close it from Task Manager.' -f $watchPid) -ForegroundColor Red
        Write-Host ''
        return 1
    }
    Write-Host ''
    return 0
}

switch ($Action) {
    'help'      { Show-BofHelp; exit 0 }
    'resetdiag' { Show-BofResetDiag; exit 0 }
    'stopwatch' { exit (Invoke-BofStopWatchdog) }
    'tamper'    { exit (Invoke-BofTamper) }
    'untamper'  { exit (Invoke-BofTamper -Restore) }
    'rebaseline'{ exit (Invoke-BofRebaseline) }
    'chromeplus'{ exit (Invoke-BofChromePlus -CheckOnly:$CheckOnly) }
    'packageloader'{ exit (Invoke-BofPackageLoader -SkipDownload:$CheckOnly) }
    'fixext'    { exit (Invoke-BofFixExtensions) }
    'postexit'  { exit (Invoke-BofPostExitRepair -BrowserPid $BrowserPid) }
    'launch'  { Invoke-BofLaunch; exit (Get-BofExitCode) }
    'seed'    { Set-BofProfileSeed | Out-Null; exit 0 }
    'status'  { Show-BofStatus; exit 0 }
    'install' {
        if (-not (Test-Path -LiteralPath $P.OriginExe)) {
            Write-Host '[!] bin\brave.exe missing.' -ForegroundColor Yellow
            Write-Host ('[~] Run: powershell -File "{0}" -Action update' -f $PSCommandPath) -ForegroundColor Gray
            exit 1
        }
        Write-Host ('[O] Already installed: {0}' -f (Get-Item $P.OriginExe).VersionInfo.FileVersion) -ForegroundColor Green
        Set-BofProfileSeed | Out-Null
        exit 0
    }
    'policies' {
        $f = Join-Path $P.SrcDir 'policies.ps1'
        & $f -Mode $Policies -Force:$Force
        exit (Get-BofExitCode)
    }
    'fix-shields' {
        # -Status cannot be declared here: a script without [CmdletBinding()]
        # still reserves the common -Status meaning when called from a
        # pipeline, and a same-named switch breaks -?  Use -Diagnose.
        $f = Join-Path $P.SrcDir 'fix-shields.ps1'
        $a = @{ }
        if ($Diagnose.IsPresent) { $a['Status'] = $true }
        if ($FixFlags.IsPresent) { $a['FixFlags'] = $true }
        if ($Force.IsPresent)    { $a['Force'] = $true }
        & $f @a
        exit 0
    }
    'update' {
        $f = Join-Path $P.SrcDir 'update.ps1'
        & $f -CheckOnly:$CheckOnly
        exit (Get-BofExitCode)
    }
    'default' {
        $f = Join-Path $P.SrcDir 'make-default.ps1'
        & $f -NoPause:$NoPause
        exit 0
    }
}
