<#
.SYNOPSIS
  BraveOriginFree - settings policies (fixes "Brave reset these settings").

.DESCRIPTION
  Brave shows

      Brave reset these settings
      These settings were changed from outside of Brave. To protect you, Brave
      reset them.  Default Search Engine (DSE) / Extension(s) / Pinned tabs /
      Show home button

  because its settings-provenance check compares the stored values with what
  it last recorded for the profile. A portable profile that lives on a USB
  stick, gets copied to another PC or simply moves to another drive letter
  fails that comparison every single time -- so the classic "Show home button"
  and "pinned tabs" get wiped as soon as the folder moves, and a stale search
  provider comes back.

  Registry policy beats the provenance check: a value that comes from policy is
  authoritative, is never "reset", and does not need a working connection to
  Brave's sync backend to stay put. This script writes/removes that policy.

  Machine policy (needs admin, recommended - survives a wiped profile too):
      HKLM\SOFTWARE\Policies\BraveSoftware\Brave
  User policy (no admin, works for the portable copy on any account):
      HKCU\SOFTWARE\Policies\BraveSoftware\Brave
  Enterprise-policy source file (for managed fleets, no admin needed to write
  it but Brave only reads it when the machine has no registry policy):
      %ProgramFiles%\BraveSoftware\Brave-Browser\Application\... -> not used

.PARAMETER Mode
  on      write everything the policy allows from config\defaults.json
  off     delete the values this script owns (other policy untouched)
  status  read-only report

.PARAMETER Scope
  auto (default): HKLM when elevated, HKCU otherwise
  machine / user: force one

.EXAMPLE
  powershell -ExecutionPolicy Bypass -File src\policies.ps1 -Mode on
  powershell -ExecutionPolicy Bypass -File src\policies.ps1 -Mode status
#>

[CmdletBinding()]
param(
    [ValidateSet('on','off','status')]
    [string]$Mode = 'status',

    [ValidateSet('auto','machine','user')]
    [string]$Scope = 'auto',

    [switch]$Force,
    [switch]$DotOnly   # dot-sourced by bof.ps1: define functions, run nothing
)

$ErrorActionPreference = 'Stop'
$here = $PSScriptRoot
. (Join-Path $here 'common.ps1')

$POLICY_KEY = 'SOFTWARE\Policies\BraveSoftware\Brave'

# True on Windows (Windows PowerShell has no $IsWindows).
$script:BofOnWindows = if (Test-Path Variable:\IsWindows) { [bool]$IsWindows } else { $true }

# Every value this script may own. Removal is restricted to this list so an
# admin-set policy on the same machine is never damaged.
$OWNED_VALUES = @(
    'DefaultSearchProviderEnabled'
    'DefaultSearchProviderName'
    'DefaultSearchProviderKeyword'
    'DefaultSearchProviderSearchURL'
    'HomepageLocation'
    'HomepageIsNewTabPage'
    'ShowHomeButton'
    'BookmarkBarEnabled'
    'RestoreOnStartup'
    'RestoreOnStartupURLs'
    'ExtensionInstallForcelist'
    'ExtensionSettings'
    'BlockExternalExtensions'
    # Turns App-Bound cookie encryption OFF. Shipped because this is a portable
    # profile: see Invoke-BofPolicyApply step 6.
    'ApplicationBoundEncryptionEnabled'
)

# DSE presets. Brave's own provider must be addressed by its local id; other
# engines go through a URL template (that is the only portable way).
$DSE_PRESETS = @{
    'brave'   = @{ Name = 'Brave';  Keyword = 'brave' }
    'google'  = @{ Name = 'Google'; Keyword = 'google';  Url = 'https://www.google.com/search?q={searchTerms}' }
    'bing'    = @{ Name = 'Bing';   Keyword = 'bing';    Url = 'https://www.bing.com/search?q={searchTerms}' }
    'duckduckgo' = @{ Name = 'DuckDuckGo'; Keyword = 'duckduckgo'; Url = 'https://duckduckgo.com/?q={searchTerms}' }
    'startpage'  = @{ Name = 'Startpage';  Keyword = 'startpage';  Url = 'https://www.startpage.com/sp/search?query={searchTerms}' }
    'ecosia'     = @{ Name = 'Ecosia';     Keyword = 'ecosia';     Url = 'https://www.ecosia.org/search?q={searchTerms}' }
    'qwant'      = @{ Name = 'Qwant';      Keyword = 'qwant';      Url = 'https://www.qwant.com/?q={searchTerms}' }
}

function Test-BofElevated {
    try {
        $id = [Security.Principal.WindowsIdentity]::GetCurrent()
        $pr = New-Object Security.Principal.WindowsPrincipal($id)
        return $pr.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    } catch { return $false }
}

function Resolve-BofPolicyScope {
    param([string]$Requested)
    switch ($Requested) {
        'machine' { return 'machine' }
        'user'    { return 'user' }
        default   { if (Test-BofElevated) { return 'machine' } else { return 'user' } }
    }
}

function Get-BofPolicyHive {
    param([string]$PolicyScope)
    if ($PolicyScope -eq 'machine') { return 'HKLM' }
    return 'HKCU'
}

function Get-BofPolicyDse {
    param([string]$RootDir)
    $d = Get-BofDefaults -RootDir $RootDir
    $id = [string]$d.DefaultSearchEngine
    if ([string]::IsNullOrWhiteSpace($id)) { return $null }

    $preset = $null
    if ($DSE_PRESETS.ContainsKey($id.ToLowerInvariant())) { $preset = $DSE_PRESETS[$id.ToLowerInvariant()] }

    # Hashtable key access on a missing key throws under StrictMode 2.0;
    # 'brave' intentionally has no Url because it is the built-in provider.
    $url = if ($preset -and $preset.ContainsKey('Url')) { $preset['Url'] } else { $d.DefaultSearchEngineSearchUrl }
    $name = if ($preset) { $preset.Name } else { $id }
    $kw   = if ($preset) { $preset.Keyword } else { $id }

    return [pscustomobject]@{
        Id    = $id
        Name  = $name
        Keyword = $kw
        Url   = $url
    }
}

function Get-BofPolicyState {
    <#
      Read-only: what policy is actually in effect for Brave on this machine.
    #>
    param([string]$RootDir)

    $p = if ($RootDir) { Get-BofPath -RootDir $RootDir } else { Get-BofPathHere }

    function Read-Policy($hive) {
        if ($script:BofOnWindows -eq $false) { return $null }
        $path = "{0}:\{1}" -f $hive, $POLICY_KEY
        if (-not (Test-Path -LiteralPath $path)) { return $null }
        return (Get-ItemProperty -LiteralPath $path -ErrorAction SilentlyContinue)
    }

    $m = Read-Policy 'HKLM'
    $u = Read-Policy 'HKCU'
    $eff = if ($m) { $m } elseif ($u) { $u } else { $null }   # HKLM wins on Windows
    $source = if ($m) { 'machine (HKLM)' } elseif ($u) { 'user (HKCU)' } else { 'none' }

    $dse = if ($eff -and $eff.PSObject.Properties['DefaultSearchProviderName']) { [string]$eff.DefaultSearchProviderName } else { '(Brave default)' }
    # NOT $home: $HOME is a read-only automatic variable in PowerShell and
    # assigning to it throws "Cannot overwrite variable HOME".
    $homeLoc = if ($eff -and $eff.PSObject.Properties['HomepageLocation']) { [string]$eff.HomepageLocation } else { '(unset)' }
    $showHome = if ($eff -and $eff.PSObject.Properties['ShowHomeButton']) { [string]$eff.ShowHomeButton } else { '(unset)' }
    $ext = '(none)'
    if ($eff -and $eff.PSObject.Properties['ExtensionInstallForcelist']) {
        $ext = '{0} forced' -f @($eff.ExtensionInstallForcelist).Count
    }
    $pinned = '(none)'
    if ($eff -and $eff.PSObject.Properties['RestoreOnStartupURLs']) {
        $pinned = '{0} startup URL(s)' -f @($eff.RestoreOnStartupURLs).Count
    }

    return [pscustomobject]@{
        Machine             = $(if ($m) { 'present' } else { 'absent' })
        User                = $(if ($u) { 'present' } else { 'absent' })
        Source              = $source
        DefaultSearchEngine = $dse
        Homepage            = $homeLoc
        HomepageLocation    = $showHome
        Extensions          = $ext
        PinnedTabs          = $pinned
    }
}

function Set-BofPolicyRegistryString {
    param($Key, [string]$Name, [string]$Value)
    $existing = $Key.GetValue($Name, $null, 'DoNotExpandEnvironmentNames')
    if ($existing -ne $Value) { $Key.SetValue($Name, $Value, 'String') }
}

function Set-BofPolicyRegistryMulti {
    param($Key, [string]$Name, [string[]]$Values)
    $Key.DeleteValue($Name, $false)
    $Key.SetValue($Name, [string[]]@($Values), 'MultiString')
}

function Invoke-BofPolicyApply {
    <#
      Writes the policy set. Runs silently; returns the registry path used.
    #>
    param(
        [string]$RootDir,
        [ValidateSet('machine','user')]
        [string]$PolicyScope = 'user'
    )

    $p = if ($RootDir) { Get-BofPath -RootDir $RootDir } else { Get-BofPathHere }
    $d = Get-BofDefaults -RootDir $p.RootDir
    $hive = Get-BofPolicyHive $PolicyScope

    # Registry provider only exists on Windows. Check BEFORE touching the
    # provider: Test-Path 'HKCU:\...' on Linux throws 'Cannot find drive',
    # which used to surface as a confusing 'Count'/'drive' error.
    if ($script:BofOnWindows -eq $false) {
        throw 'Registry policies can only be written on Windows.'
    }

    $base = "{0}:\{1}" -f $hive, $POLICY_KEY

    $sub = if ($PolicyScope -eq 'machine') { [Microsoft.Win32.Registry]::LocalMachine } else { [Microsoft.Win32.Registry]::CurrentUser }
    $rk  = $sub.CreateSubKey($POLICY_KEY, [Microsoft.Win32.RegistryKeyPermissionCheck]::ReadWriteSubTree)

    try {
        # --- 1. Default Search Engine --------------------------------------
        $dse = Get-BofPolicyDse -RootDir $p.RootDir
        if ($dse) {
            if ($dse.Url) {
                Set-BofPolicyRegistryString $rk 'DefaultSearchProviderName'    $dse.Name
                Set-BofPolicyRegistryString $rk 'DefaultSearchProviderKeyword' $dse.Keyword
                Set-BofPolicyRegistryString $rk 'DefaultSearchProviderSearchURL' $dse.Url
            } else {
                # Brave's built-in provider: leave the URL unset and keep the
                # policy enabled so a synced foreign provider cannot win.
                foreach ($n in @('DefaultSearchProviderName','DefaultSearchProviderKeyword','DefaultSearchProviderSearchURL')) {
                    $rk.DeleteValue($n, $false)
                }
            }
            $rk.SetValue('DefaultSearchProviderEnabled', 1, 'DWord')
        }

        # --- 2. Home button + homepage -------------------------------------
        if ($d.HomepageIsNewTabPage) {
            $rk.SetValue('HomepageIsNewTabPage', 1, 'DWord')
            $rk.DeleteValue('HomepageLocation', $false)
        } elseif ($d.Homepage) {
            Set-BofPolicyRegistryString $rk 'HomepageLocation' ([string]$d.Homepage)
            $rk.SetValue('HomepageIsNewTabPage', 0, 'DWord')
        }
        $rk.SetValue('ShowHomeButton', $(if ($d.ShowHomeButton) { 1 } else { 0 }), 'DWord')
        $rk.SetValue('BookmarkBarEnabled', $(if ($d.BookmarkBarShown) { 1 } else { 0 }), 'DWord')

        # --- 3. Pinned / startup tabs --------------------------------------
        if (@($d.PinnedTabs).Count -gt 0 -or @($d.RestoreOnStartupUrls).Count -gt 0) {
            $urls = @($d.PinnedTabs) + @($d.RestoreOnStartupUrls | Where-Object { $_ })
            Set-BofPolicyRegistryMulti $rk 'RestoreOnStartupURLs' ([string[]]$urls)
            $rk.SetValue('RestoreOnStartup', 4, 'DWord')
        } else {
            $rk.DeleteValue('RestoreOnStartupURLs', $false)
            if ($d.RestoreOnStartup -ne 5) { $rk.DeleteValue('RestoreOnStartup', $false) }
        }

        # --- 4. Extensions --------------------------------------------------
        $force = @()
        foreach ($e in @($d.Extensions)) {
            if ([string]::IsNullOrWhiteSpace($e)) { continue }
            $parts = ([string]$e -split ';')
            $id = $parts[0].Trim()
            if (-not $id) { continue }
            $update = if (@($parts).Count -gt 1 -and $parts[1].Trim()) { $parts[1].Trim() } else { "https://clients2.google.com/service/update2/crx" }
            $force += ('{0};{1}' -f $id, $update)
        }
        if (@($force).Count -gt 0) {
            Set-BofPolicyRegistryMulti $rk 'ExtensionInstallForcelist' ([string[]]$force)
            $settings = '{"*":{"installation_mode":"allowed"}}'
            Set-BofPolicyRegistryString $rk 'ExtensionSettings' $settings
        } else {
            $rk.DeleteValue('ExtensionInstallForcelist', $false)
            $rk.DeleteValue('ExtensionSettings', $false)
        }
        $rk.SetValue('BlockExternalExtensions', $(if ($d.BlockThirdPartyExtensions) { 1 } else { 0 }), 'DWord')

        # --- 5. Stop anything else claiming the profile ------------------
        # Keeps Brave from treating a foreign profile as its own.
        $rk.SetValue('MetricsReportingEnabled', 0, 'DWord')
        $rk.SetValue('BackgroundModeEnabled', 0, 'DWord')

        # --- 6. App-Bound cookie encryption off (the "randomly logged out" fix)
        #
        # Since Chrome 127 / Chromium's App-Bound Encryption, cookies can be
        # sealed with a SECOND key (os_crypt.app_bound_encrypted_key, the "v20"
        # prefix) whose wrapping is bound to the installed, system-level browser
        # and validated against the running executable. Chromium only enables it
        # when GetAppBoundEncryptionSupportLevel() says kSupported, which
        # requires a SYSTEM install AND the DEFAULT user data directory
        # (chrome/browser/os_crypt/app_bound_encryption_win.cc). A portable
        # browser fails both.
        #
        # The damage is not "it stays off". When the stored app-bound key fails
        # its header/length check, AppBoundEncryptionProviderWin does
        #     local_state_->ClearPref(kAppBoundEncryptedKeyPrefName)
        # and mints a fresh key. Every cookie previously sealed with the old one
        # becomes undecryptable, Chromium drops them, and every session dies at
        # once - which is why it looks like "Google logs me out at random" and
        # why allowing third-party cookies changes nothing (nothing is being
        # blocked; the cookie is undecryptable).
        #
        # kDisabledByPolicy is the first thing that function checks, so this
        # policy keeps the profile on ONE key generation (v10 DPAPI), which is
        # the generation the per-machine vault can actually save and restore.
        # 0 = disabled. Existing v20 data is still decryptable, so nothing is
        # thrown away by turning it off now.
        if ($d.DisableAppBoundEncryption) {
            $rk.SetValue('ApplicationBoundEncryptionEnabled', 0, 'DWord')
        } else {
            $rk.DeleteValue('ApplicationBoundEncryptionEnabled', $false)
        }
    } finally {
        $rk.Close()
    }

    return $base
}

function Invoke-BofPolicyRemove {
    param([ValidateSet('machine','user')][string]$PolicyScope = 'user')

    # No registry provider off Windows: nothing to remove, and touching it
    # throws 'null-valued expression' on OpenSubKey.
    if ($script:BofOnWindows -eq $false) { return $false }

    $sub = if ($PolicyScope -eq 'machine') { [Microsoft.Win32.Registry]::LocalMachine } else { [Microsoft.Win32.Registry]::CurrentUser }
    $path = $POLICY_KEY
    $k = $sub.OpenSubKey($path, $true)
    if (-not $k) { return $false }
    try {
        foreach ($v in $OWNED_VALUES) { $k.DeleteValue($v, $false) }
        $left = @($k.GetValueNames() | Where-Object { $OWNED_VALUES -notcontains $_ })
        if (@($left).Count -eq 0 -and @($k.GetSubKeyNames()).Count -eq 0) {
            $k.Close()
            $sub.DeleteSubKeyTree($path, $false)
        }
    } finally {
        try { $k.Close() } catch {}
    }
    return $true
}

if ($DotOnly) { return }

# ---------------------------------------------------------------------------
# CLI
# ---------------------------------------------------------------------------

$P = Get-BofPathHere
$sc = Resolve-BofPolicyScope $Scope

switch ($Mode) {
    'status' {
        $st = Get-BofPolicyState -RootDir $P.RootDir
        Write-Host ''
        Write-Host ' Settings policies for Brave' -ForegroundColor Cyan
        Write-Host ("   HKLM {0} / HKCU {1}" -f $st.Machine, $st.User) -ForegroundColor Gray
        Write-Host ("   source      {0}" -f $st.Source) -ForegroundColor Gray
        Write-Host ("   DSE         {0}" -f $st.DefaultSearchEngine) -ForegroundColor Gray
        Write-Host ("   homepage    {0}" -f $st.Homepage) -ForegroundColor Gray
        Write-Host ("   home button {0}" -f $st.HomepageLocation) -ForegroundColor Gray
        Write-Host ("   extensions  {0}" -f $st.Extensions) -ForegroundColor Gray
        Write-Host ("   tabs        {0}" -f $st.PinnedTabs) -ForegroundColor Gray
        Write-Host ''
    }

    'on' {
        Write-Host ("[~] Registering policies in {0}..." -f (Get-BofPolicyHive $sc)) -ForegroundColor Yellow
        if (-not $Force -and (Test-BofRunning)) { Stop-BofBrowser | Out-Null }
        $path = Invoke-BofPolicyApply -RootDir $P.RootDir -PolicyScope $sc

        # Mirror the applied set into config\policies.json. Registry wins when
        # both exist, so this file is documentation + a template for fleets
        # that deploy policies through GPO / Intune instead.
        $d = Get-BofDefaults -RootDir $P.RootDir
        $dse = Get-BofPolicyDse -RootDir $P.RootDir
        $brave = [ordered]@{
            DefaultSearchProviderEnabled = $true
            HomepageIsNewTabPage          = [bool]$d.HomepageIsNewTabPage
            HomepageLocation              = [string]$d.Homepage
            ShowHomeButton                = [bool]$d.ShowHomeButton
            BookmarkBarEnabled            = [bool]$d.BookmarkBarShown
            RestoreOnStartup              = [int]$d.RestoreOnStartup
            RestoreOnStartupURLs          = @($d.PinnedTabs) + @($d.RestoreOnStartupUrls | Where-Object { $_ })
            ExtensionInstallForcelist     = @($d.Extensions | Where-Object { $_ })
            BlockExternalExtensions       = [bool]$d.BlockThirdPartyExtensions
            ApplicationBoundEncryptionEnabled = 0
            MetricsReportingEnabled       = $false
            BackgroundModeEnabled         = $false
        }
        if ($dse -and $dse.Url) {
            $brave['DefaultSearchProviderName']      = $dse.Name
            $brave['DefaultSearchProviderKeyword']   = $dse.Keyword
            $brave['DefaultSearchProviderSearchURL'] = $dse.Url
        }
        Write-BofJsonFile -Path (Join-Path $P.ConfigDir 'policies.json') -Data @{ BraveSoftware = @{ Brave = $brave } } -Depth 10

        Write-Host ("[O] Policies written: {0}" -f $path) -ForegroundColor Green
        Write-Host '    Restart Brave. brave://policy should list them without an error.' -ForegroundColor Gray
        Write-Host '    Install on a second account? run again with -Scope user.' -ForegroundColor Gray
        Write-Host ''
    }

    'off' {
        foreach ($s in @('machine','user')) {
            if (Invoke-BofPolicyRemove -PolicyScope $s) { Write-Host ("[O] Removed policy values from {0}" -f (Get-BofPolicyHive $s)) -ForegroundColor Green }
            else { Write-Host ("[~] No policy at {0}" -f (Get-BofPolicyHive $s)) -ForegroundColor Gray }
        }
    }
}

exit 0
