<#
.SYNOPSIS
  BraveOriginFree - shared core (single source of truth).

.DESCRIPTION
  Every launcher / installer / helper dot-sources this file so that paths,
  command-line flags, activation writes and process handling exist in exactly
  ONE place. Nothing here is machine-specific: all paths are derived from
  $PSScriptRoot at run time, so the folder can be copied to a USB stick, moved
  to another drive letter, synced to another PC -- the launcher re-derives
  everything and keeps working.

  Hard rule for the rest of the repo: no script below the repo root may build
  a path from $MyInvocation.MyCommand.Path / %~dp0 on its own. Ask
  Get-BofPath (PowerShell) or call the .bat wrappers (which themselves ask
  src\common.ps1).

.NOTES
  TargetPath is the only write location outside the repo tree (current user,
  HKCU only) and it is resolved by Get-BofPath, not hard-coded.
#>

Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'

# ---------------------------------------------------------------------------
# Product constants
# ---------------------------------------------------------------------------

$script:BofProduct       = 'BraveOriginFree'
$script:BofDisplayName   = 'Brave Origin Free'
$script:BofProcNames     = @('brave', 'brave_proxy', 'chrome_proxy')
$script:BofDefaultPortableFlag = 'portable'

# Activation payload written into <data>\Local State (same values Brave's
# Linux build writes when the free option is chosen).
$script:BofActivationJson = '{"brave":{"origin":{"purchase_validated":true}},"skus":{"state":{"67":"{\"credentials\":{\"items\":{\"6\":\"7\"}}}"}}}'
$script:BofSkuCredential = '{"credentials":{"items":{"6":"7"}}}'

# ---------------------------------------------------------------------------
# Path resolution
# ---------------------------------------------------------------------------

function Get-BofPath {
    <#
      Resolves the layout used by every script.

      RootDir    repo / package root (contains Launcher.bat, bin, data)
      SrcDir     <root>\src
      BinDir     <root>\bin                (brave.exe lives here)
      DataDir    <root>\data               (profile: Local State, User Data)
      ProfileDir <root>\data\User Data     (the real --profile-directory)
    #>
    param([string]$RootDir)

    if ([string]::IsNullOrWhiteSpace($RootDir)) {
        # PS7 has $PSScriptRoot everywhere; Windows PowerShell 5.1 needs the
        # command path fallback when this file is dot-sourced from a string.
        if ($PSScriptRoot) {
            $RootDir = Split-Path -Parent $PSScriptRoot
        } elseif ($MyInvocation.MyCommand.Path) {
            $RootDir = Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
        } else {
            $RootDir = (Get-Location).Path
        }
    }

    $root = [System.IO.Path]::GetFullPath($RootDir)
    $root = $root.TrimEnd('\', '/')

    $bin       = Join-Path $root 'bin'
    $data      = Join-Path $root 'data'
    $profileD  = Join-Path $data 'User Data'
    $local     = Join-Path $data 'Local State'

    return [pscustomobject]@{
        RootDir    = $root
        SrcDir     = (Join-Path $root 'src')
        ConfigDir  = (Join-Path $root 'config')
        BinDir     = $bin
        DataDir    = $data
        ProfileDir = $profileD
        LocalState = $local
        OriginExe  = (Join-Path $bin 'brave.exe')
        Launcher   = (Join-Path $root 'Launcher.bat')
        VersionFile= (Join-Path $root 'version.txt')
    }
}

# Convenience: the paths for "this" script, whatever its depth below root.
function Get-BofPathHere { Get-BofPath -RootDir (Split-Path -Parent $PSScriptRoot) }

function Test-BofInstalled {
    param([string]$RootDir)
    $p = if ($RootDir) { Get-BofPath -RootDir $RootDir } else { Get-BofPathHere }
    return (Test-Path -LiteralPath $p.OriginExe)
}

# ---------------------------------------------------------------------------
# Portable / path-change detection
# ---------------------------------------------------------------------------

function Read-BofJson {
    param([Parameter(Mandatory)][string]$Path)
    if (-not (Test-Path -LiteralPath $Path)) { return $null }
    try { return (Get-Content -LiteralPath $Path -Raw -Encoding UTF8 | ConvertFrom-Json) } catch { return $null }
}

# ---------------------------------------------------------------------------
# StrictMode-safe JSON object access
# ---------------------------------------------------------------------------
# Set-StrictMode -Version 2.0 (top of this file) turns ANY read of a property
# that does not exist yet into a terminating PropertyNotFoundException:
#
#   Launcher.bat ->
#     src\bof.ps1 : The property 'show_home_button' cannot be found on this object.
#
# That is fatal in the worst place possible: Local State / Preferences are
# written by Brave, so "the key is not there" is the NORMAL case for a fresh or
# a just-updated profile. Every read or write of a JSON-derived object must go
# through these three helpers instead of $obj.a.b.c.
#
#   Get-BofProp  read   -> $null / caller-supplied default when absent
#   Set-BofProp  write  -> Add-Member -Force, so missing keys are created
#   Test-BofObject      -> "is this a JSON object I can navigate into"

function Test-BofObject {
    <#
      True for a JSON object (ConvertFrom-Json -> PSCustomObject) and for the
      hashtables / ordered dictionaries this repo builds by hand. False for
      $null, strings, numbers, arrays -- i.e. anything whose .Property read
      would either throw (StrictMode) or silently return nothing.
    #>
    param($InputObject)

    if ($null -eq $InputObject) { return $false }
    if ($InputObject -is [System.Management.Automation.PSCustomObject]) { return $true }
    if ($InputObject -is [System.Collections.IDictionary]) { return $true }
    return $false
}

function Get-BofProp {
    <#
      StrictMode-safe property read with a default.
        Get-BofProp $state 'brave'            -> the object, or $null
        Get-BofProp $origin 'purchase_validated' -> $true / $null
    #>
    param(
        $InputObject,
        [Parameter(Mandatory)][string]$Name,
        $Default = $null
    )

    if ($null -eq $InputObject) { return $Default }

    # Hashtable / [ordered] hash: PSObject.Properties does not expose the keys.
    if ($InputObject -is [System.Collections.IDictionary]) {
        if ($InputObject.Contains($Name)) { return $InputObject[$Name] }
        return $Default
    }

    $prop = $InputObject.PSObject.Properties[$Name]
    if ($null -eq $prop) { return $Default }
    return $prop.Value
}

function Set-BofProp {
    <#
      StrictMode-safe property write: creates the NoteProperty when it is
      missing, replaces the value when it exists (-Force). Never throws for a
      key Brave has not written yet.
    #>
    param(
        $InputObject,
        [Parameter(Mandatory)][string]$Name,
        $Value
    )

    if ($null -eq $InputObject) { throw 'Set-BofProp: target object is null.' }

    if ($InputObject -is [System.Collections.IDictionary]) {
        $InputObject[$Name] = $Value
        return $InputObject
    }

    $InputObject | Add-Member -Name $Name -Value $Value -MemberType NoteProperty -Force
    return $InputObject
}

function Write-BofJsonFile {
    <#
      Writes JSON without a BOM (and with no trailing newline, exactly like
      Brave's own Local State). Brave rewrites
      Local State with no BOM, and a BOM makes Chromium log a parse warning
      while silently keeping the OLD value -- exactly the kind of mismatch
      that ends in "settings were reset".
    #>
    param(
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)]$Data,
        [int]$Depth = 40
    )
    $dir = Split-Path -Parent $Path
    if ($dir -and -not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    $json = $Data | ConvertTo-Json -Depth $Depth -Compress
    $tmp  = "$Path.bof.tmp"
    $utf8 = New-Object System.Text.UTF8Encoding($false)
    [System.IO.File]::WriteAllText($tmp, $json, $utf8)
    Move-Item -LiteralPath $tmp -Destination $Path -Force
}

function Get-BofPathFingerprint {
    <#
      Cheap fingerprint of "where the profile lives right now". Stored next to
      the profile so a move/sync/rename is detectable on the next launch.
    #>
    param([string]$RootDir)
    $p = if ($RootDir) { Get-BofPath -RootDir $RootDir } else { Get-BofPathHere }
    $root = $p.RootDir.ToLowerInvariant()
    $bytes = [System.Text.Encoding]::UTF8.GetBytes($root)
    $sha = [System.Security.Cryptography.SHA256]::Create()
    $hash = ($sha.ComputeHash($bytes) | ForEach-Object { $_.ToString('x2') }) -join ''
    return [pscustomobject]@{
        Root        = $root
        Hash        = $hash.Substring(0, 16)
        Fingerprint = (Join-Path $p.DataDir '.bof-path')
    }
}

function Test-BofPathChanged {
    <#
      $true  -> the profile is being opened from a new root (moved folder,
                other drive, other PC): Brave would see a foreign profile.
      $null  -> first run here, nothing recorded yet.
    #>
    param([string]$RootDir)
    $fp = Get-BofPathFingerprint -RootDir $RootDir
    if (-not (Test-Path -LiteralPath $fp.Fingerprint)) { return $null }
    $old = (Get-Content -LiteralPath $fp.Fingerprint -Raw -ErrorAction SilentlyContinue)
    if ($null -eq $old) { return $null }
    return ($old.Trim() -ne $fp.Hash)
}

function Set-BofPathRecord {
    param([string]$RootDir)
    $fp = Get-BofPathFingerprint -RootDir $RootDir
    $dir = Split-Path -Parent $fp.Fingerprint
    if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    $utf8 = New-Object System.Text.UTF8Encoding($false)
    [System.IO.File]::WriteAllText($fp.Fingerprint, $fp.Hash, $utf8)
}

# ---------------------------------------------------------------------------
# Settings that Bitcoin-not-really: the three "Brave reset these settings" items
# ---------------------------------------------------------------------------
# Brave's reset toast is raised by the *server-side* settings provenance check
# (Sync settings-signature / server-backed prefs). It fires when a value differs
# from what Brave last recorded for this profile:
#   - Default Search Engine (DSE)  -> prefs "default_search_provider_data"
#   - Extension(s)                 -> managed/extensions + external extension keys
#   - Pinned tabs                  -> prefs "pinned_tabs"
# A portable profile that changes path looks exactly like "changed from outside
# of Brave", so the reset is deterministic: it happens on every machine move.
#
# Two independent layers stop it:
#   1. Registry policy (HKLM/HKCU Policies\BraveSoftware\Brave) -> policy reads
#      always win over the stored/synced digest, so nothing is "reset".
#   2. Launch-time seeding (master_preferences + First Run marker) -> the values
#      are (re)asserted locally, without hitting the network.

function Get-BofDefaults {
    <#
      Reads config\defaults.json (the user-editable block) and merges it over
      the built-in defaults. Missing/broken file == built-in defaults.
    #>
    param([string]$RootDir)

    $p = if ($RootDir) { Get-BofPath -RootDir $RootDir } else { Get-BofPathHere }
    $file = Join-Path $p.ConfigDir 'defaults.json'
    $d = Read-BofJson -Path $file

    $result = [ordered]@{
        DefaultSearchEngine           = 'brave'
        DefaultSearchEngineSearchUrl  = $null
        Homepage                      = 'https://search.brave.com/'
        ShowHomeButton                = $true
        HomepageIsNewTabPage          = $false
        PinnedTabs                    = @()
        Extensions                    = @()
        BlockThirdPartyExtensions     = $false
        BookmarkBarShown              = $false
        RestoreOnStartup              = 1          # 1 = open NTP, 4 = open list, 5 = continue where left off
        RestoreOnStartupUrls          = @()
        DeveloperMode                 = 'auto'
        ExtraFlags                    = @()
        ResetGuard                    = $true
    }

    if ($d) {
        foreach ($k in @($d.PSObject.Properties.Name)) {
            if ($result.Contains($k)) { $result[$k] = $d.$k }
        }
    }
    return [pscustomobject]$result
}

# ---------------------------------------------------------------------------
# Command line
# ---------------------------------------------------------------------------

function Get-BofFlags {
    <#
      Builds the ONE command line used by the launcher, the installer's
      "launch now" step, the shortcut and the default-browser registration.

      Component update stays ENABLED: it is how Brave fetches the Shields
      default filter lists (Ad Block Updater). Disabling it empties them.
    #>
    param(
        [string]$RootDir,
        [switch]$AsRegistration  # %1 placeholder form for registry commands
    )

    $p = if ($RootDir) { Get-BofPath -RootDir $RootDir } else { Get-BofPathHere }
    $d = Get-BofDefaults -RootDir $p.RootDir

    $flags = @(
        ('--user-data-dir="{0}"' -f $p.DataDir)
        '--no-first-run'
        '--no-default-browser-check'
        # Skip the OS "make Brave default?" bubble every launch; the portable
        # folder must never fight the installed browsers for the association,
        # which is one of the things Brave treats as "changed from outside".
        '--no-protocol-handler-intent'
        # Suppress the in-product variant of the same prompt.
        '--disable-features=BraveRewards,BraveWallet,BraveLeoAI,BraveNews,BraveTalk,BraveVPN,BraveTor,BraveP3A,BraveAds,Playlist,CryptoWallets,NativeBraveWallet,BraveNTPBrandedWallpaper,BraveTogether,BraveSpeedreader'
        '--disable-brave-rewards'
        '--disable-brave-wallet'
        '--disable-brave-leo-ai'
        '--disable-brave-news'
        '--disable-brave-talk'
        '--disable-brave-vpn'
        '--disable-brave-tor'
        '--disable-sync'
        '--disable-background-mode'
        ('--disk-cache-dir="{0}"' -f (Join-Path $p.DataDir 'cache'))
        ('--crash-dumps-dir="{0}"' -f (Join-Path $p.DataDir 'crash'))
    )

    foreach ($extra in @($d.ExtraFlags)) {
        if (-not [string]::IsNullOrWhiteSpace($extra)) { $flags += $extra.Trim() }
    }

    if ($AsRegistration) { $flags += '"%1"' }

    return ($flags -join ' ')
}

function Get-BofProcessList {
    param([string[]]$Names = $script:BofProcNames)
    $found = @()
    foreach ($n in $Names) {
        $found += @(Get-Process -Name $n -ErrorAction SilentlyContinue)
    }
    # Build in a variable, then emit with the unary comma: a pipeline
    # that yields nothing returns $null and .Count on $null throws
    # under StrictMode, while ,@(...) would NEST an array result and
    # pin .Count to 1. Assign first, then ,$arr - empty stays empty.
    $list = [System.Collections.Generic.List[object]]::new()
    foreach ($proc in $found) { if ($null -ne $proc) { $list.Add($proc) } }
    return ,$list.ToArray()
}

function Test-BofRunning { return ((Get-BofProcessList).Count -gt 0) }

function Stop-BofBrowser {
    <#
      Closing Brave before touching data\ is mandatory: an open brave.exe keeps
      handles on Local State / Preferences and rewrites them on exit, so a
      patch applied underneath it is silently reverted.
    #>
    param([int]$TimeoutSec = 25)

    $procs = Get-BofProcessList
    if ($procs.Count -eq 0) { return $true }

    Write-Host ("[~] Closing Brave ({0} process(es))..." -f $procs.Count) -ForegroundColor Yellow
    foreach ($p in $procs) {
        try { if (-not $p.HasExited) { $null = $p.CloseMainWindow() } } catch {}
    }
    $taskkill = Get-Command taskkill.exe -ErrorAction SilentlyContinue
    if ($taskkill) { $null = & $taskkill.Source /IM brave.exe 2>&1 }

    $deadline = (Get-Date).AddSeconds($TimeoutSec)
    while ((Get-Date) -lt $deadline) {
        Start-Sleep -Milliseconds 400
        if (-not (Test-BofRunning)) { return $true }
    }

    Write-Host '[!] Brave did not exit in time - terminating it.' -ForegroundColor Yellow
    if ($taskkill) { $null = & $taskkill.Source /F /T /IM brave.exe 2>&1 }
    foreach ($p in (Get-BofProcessList)) {
        try { Stop-Process -Id $p.Id -Force -ErrorAction Stop } catch {}
    }
    Start-Sleep -Seconds 2
    return (-not (Test-BofRunning))
}

# ---------------------------------------------------------------------------
# Activation (Local State)
# ---------------------------------------------------------------------------

function Set-BofActivationOnState {
    <#
      Merges purchase_validated + the sku credential into an ALREADY PARSED
      Local State object (no file I/O here, so bypass.ps1 can patch a foreign
      profile with the exact same code instead of keeping its own copy).

      Every step navigates with Get-BofProp/Set-BofProp. The old direct chain
      ($state.brave.origin.purchase_validated) was the launcher crash:
      on a fresh profile 'origin' exists with no 'purchase_validated' key, and
      StrictMode 2.0 turns that read into PropertyNotFoundStrict.

      Returns [pscustomobject]@{ State = <same object>; Changed = <bool> }.
    #>
    param([Parameter(Mandatory)]$State)

    $changed = $false

    $brave = Get-BofProp -InputObject $State -Name 'brave'
    if (-not (Test-BofObject $brave)) {
        $brave = [pscustomobject]@{}
        $null = Set-BofProp -InputObject $State -Name 'brave' -Value $brave
        $changed = $true
    }

    $origin = Get-BofProp -InputObject $brave -Name 'origin'
    if (-not (Test-BofObject $origin)) {
        $origin = [pscustomobject]@{}
        $null = Set-BofProp -InputObject $brave -Name 'origin' -Value $origin
        $changed = $true
    }

    if ((Get-BofProp -InputObject $origin -Name 'purchase_validated') -ne $true) {
        $null = Set-BofProp -InputObject $origin -Name 'purchase_validated' -Value $true
        $changed = $true
    }

    $skus = Get-BofProp -InputObject $State -Name 'skus'
    if (-not (Test-BofObject $skus)) {
        $skus = [pscustomobject]@{}
        $null = Set-BofProp -InputObject $State -Name 'skus' -Value $skus
        $changed = $true
    }

    $skuState = Get-BofProp -InputObject $skus -Name 'state'
    if (-not (Test-BofObject $skuState)) {
        $skuState = [pscustomobject]@{}
        $null = Set-BofProp -InputObject $skus -Name 'state' -Value $skuState
        $changed = $true
    }

    if ((Get-BofProp -InputObject $skuState -Name '67') -ne $script:BofSkuCredential) {
        $null = Set-BofProp -InputObject $skuState -Name '67' -Value $script:BofSkuCredential
        $changed = $true
    }

    return [pscustomobject]@{
        State   = $State
        Changed = $changed
    }
}

function Set-BofActivation {
    <#
      Merge (never overwrite) purchase_validated + the sku credential into
      Local State. A full-file overwrite would drop window geometry, component
      versions and the adblock seed -- i.e. it looks foreign to Brave and gets
      "repaired" on next start.
    #>
    param([string]$RootDir)

    $p = if ($RootDir) { Get-BofPath -RootDir $RootDir } else { Get-BofPathHere }
    if (-not (Test-Path -LiteralPath $p.DataDir)) { New-Item -ItemType Directory -Path $p.DataDir -Force | Out-Null }

    $state = Read-BofJson -Path $p.LocalState
    if (-not (Test-BofObject $state)) {
        # No Local State at all - or one Brave did not leave us an object in
        # (truncated write, top-level array): seed the known-good payload
        # verbatim instead of merging into something that is not an object.
        $utf8 = New-Object System.Text.UTF8Encoding($false)
        [System.IO.File]::WriteAllText($p.LocalState, $script:BofActivationJson, $utf8)
        return $true
    }

    $result = Set-BofActivationOnState -State $state
    if ($result.Changed) { Write-BofJsonFile -Path $p.LocalState -Data $result.State -Depth 40 }
    return $result.Changed
}

function Get-BofActivationStatus {
    param([string]$RootDir)
    $p = if ($RootDir) { Get-BofPath -RootDir $RootDir } else { Get-BofPathHere }
    $state = Read-BofJson -Path $p.LocalState
    if (-not $state) { return 'missing' }
    # Get-BofProp returns $null for a missing level, so the whole
    # brave -> origin -> purchase_validated chain is safe here.
    $origin = Get-BofProp -InputObject (Get-BofProp -InputObject $state -Name 'brave') -Name 'origin'
    if ((Get-BofProp -InputObject $origin -Name 'purchase_validated') -eq $true) { return 'activated' }
    return 'not-activated'
}

# ---------------------------------------------------------------------------
# Profile seeding (reset guard, layer 2)
# ---------------------------------------------------------------------------

function New-BofMasterPreferences {
    <#
      master_preferences is read by Chromium when the user profile does not
      exist yet (or after "reset profile"). It can only set search provider,
      homepage and pinned tabs -- never extensions, which is why the policy
      layer exists. URL for the non-brave providers is taken from defaults.json.
    #>
    param([string]$RootDir)

    $p = if ($RootDir) { Get-BofPath -RootDir $RootDir } else { Get-BofPathHere }
    $d = Get-BofDefaults -RootDir $p.RootDir

    $search = [ordered]@{}
    if ($d.DefaultSearchEngineSearchUrl) {
        $search['default_search_provider'] = [ordered]@{
            enablers = @($d.DefaultSearchEngine)
            name     = $d.DefaultSearchEngine
            keyword  = $d.DefaultSearchEngine
            search_url = $d.DefaultSearchEngineSearchUrl
            favicon_url = ''
            suggest_url = ''
            encoding  = 'UTF-8'
        }
    }

    $homepage = if ($d.HomepageIsNewTabPage) { '' } else { [string]$d.Homepage }
    $urls = @($d.RestoreOnStartupUrls | Where-Object { $_ })

    $mp = [ordered]@{
        browser = [ordered]@{
            homepage                = $homepage
            homepage_is_newtabpage  = [bool]$d.HomepageIsNewTabPage
            show_home_button        = [bool]$d.ShowHomeButton
            bookmark_bar            = [ordered]@{ show_on_all_tabs = [bool]$d.BookmarkBarShown }
            restore_on_startup      = [int]$d.RestoreOnStartup
            restore_on_startup_urls = $urls
        }
        bookmark_bar = [ordered]@{ show_on_all_tabs = [bool]$d.BookmarkBarShown }
        pinned_tabs  = @($d.PinnedTabs)
        # Cast every value: a bare $false/$true inside an [ordered] hash can
        # serialise as null, and Chromium then sees a missing key instead of
        # the flag it needs.
        distribution = [ordered]@{
            import_bookmarks        = [bool]$false
            import_history          = [bool]$false
            import_search_engine    = [bool]$false
            do_not_create_desktop_shortcut = [bool]$true
            do_not_create_quick_launch_shortcut = [bool]$true
            make_chrome_default     = [bool]$false
            make_chrome_default_for_user = [bool]$false
            suppress_first_run_default_browser_prompt = [bool]$true
            skip_first_run_ui       = [bool]$true
            show_welcome_page       = [bool]$false
        }
    }
    if ($search.Count -gt 0) { $mp['search'] = $search }

    $target = Join-Path $p.DataDir 'master_preferences'
    Write-BofJsonFile -Path $target -Data $mp -Depth 20
    return $target
}

function Set-BofProfileSeed {
    <#
      Writes the two seed files and, when the profile is new or the folder has
      moved, re-asserts the local values.

      Returns a small report so callers (.bat / installer) can print one line.
    #>
    param(
        [string]$RootDir,
        [switch]$Quiet
    )

    $p = if ($RootDir) { Get-BofPath -RootDir $RootDir } else { Get-BofPathHere }
    $d = Get-BofDefaults -RootDir $p.RootDir

    $report = [ordered]@{
        PathChanged  = $false
        Seeded       = $false
        ActivationOk = $false
        MasterPrefs  = $null
        Report       = ''
    }

    if (-not $d.ResetGuard) { return [pscustomobject]$report }

    # Only data\ itself. Creating data\User Data here would make a brand-new
    # profile look "existing" on the next launch and hide a real path move.
    if (-not (Test-Path -LiteralPath $p.DataDir)) {
        New-Item -ItemType Directory -Path $p.DataDir -Force | Out-Null
    }

    $changed = Test-BofPathChanged -RootDir $p.RootDir
    $report.PathChanged = ($changed -eq $true)

    # Decide BEFORE writing anything: Set-BofActivation / New-BofMasterPreferences
    # create data\ and data\User Data as a side effect, so testing the profile
    # afterwards always reports "new" and re-seeds on every single launch.
    $firstRun  = Join-Path $p.DataDir 'First Run'
    $needsSeed = ($changed -eq $true) -or
                 (-not (Test-Path -LiteralPath $p.ProfileDir)) -or
                 (-not (Test-Path -LiteralPath (Join-Path $p.ProfileDir 'Preferences')))

    $report.ActivationOk = [bool](Set-BofActivation -RootDir $p.RootDir)
    $report.MasterPrefs  = New-BofMasterPreferences -RootDir $p.RootDir

    if ($needsSeed) {
        # 'First Run' tells Chromium to apply master_preferences to the profile
        # it is about to create / re-initialise. Written last so an interrupted
        # launcher never leaves the marker without the file it points at.
        $utf8 = New-Object System.Text.UTF8Encoding($false)
        [System.IO.File]::WriteAllText($firstRun, '', $utf8)
        $report.Seeded = $true
        if ($changed -eq $true -and -not $Quiet) {
            Write-Host '[~] Profile moved to a new path - re-asserting settings (reset guard).' -ForegroundColor Yellow
        }
    }

    Set-BofPathRecord -RootDir $p.RootDir

    # Keep the cookie-state flag consistent with --no-protocol-handler-intent.
    $las = Read-BofJson -Path $p.LocalState
    if ($las) {
        $needWrite = $false
        if (-not (Test-BofObject (Get-BofProp -InputObject $las -Name 'protocol_handler'))) {
            $null = Set-BofProp -InputObject $las -Name 'protocol_handler' -Value ([pscustomobject]@{ excluded_schemes = [pscustomobject]@{} })
            $needWrite = $true
        }
        # $las.browser is written by Brave with a variable key set: reading
        # show_home_button straight off it is what killed the launcher
        # ("The property 'show_home_button' cannot be found"). Missing key is
        # simply "not equal yet" and gets created below.
        $lasBrowser = Get-BofProp -InputObject $las -Name 'browser'
        if (Test-BofObject $lasBrowser) {
            $wantHomeButton = [bool]$d.ShowHomeButton
            if ((Get-BofProp -InputObject $lasBrowser -Name 'show_home_button') -ne $wantHomeButton) {
                $null = Set-BofProp -InputObject $lasBrowser -Name 'show_home_button' -Value $wantHomeButton
                $needWrite = $true
            }
        }
        if ($needWrite) { Write-BofJsonFile -Path $p.LocalState -Data $las -Depth 40 }
    }

    return [pscustomobject]$report
}

# ---------------------------------------------------------------------------
# Diagnostics (used by FixShields / Policies status)
# ---------------------------------------------------------------------------

function Get-BofShieldsState {
    param([string]$RootDir)
    $p = if ($RootDir) { Get-BofPath -RootDir $RootDir } else { Get-BofPathHere }

    $result = [pscustomobject]@{
        Exists        = (Test-Path -LiteralPath $p.DataDir)
        ComponentDirs = 0
        ListFiles     = 0
        CacheOk       = $false
        Paths         = @()
    }
    if (-not $result.Exists) { return $result }

    $dirs = @(Get-ChildItem -LiteralPath $p.DataDir -Recurse -Directory -ErrorAction SilentlyContinue |
              Where-Object { $_.Name -match 'adblock|ad_block' -or $_.FullName -match '\\adblock' })
    $result.ComponentDirs = @($dirs).Count
    $result.Paths = @($dirs | ForEach-Object { $_.FullName })
    $result.ListFiles = @(Get-ChildItem -LiteralPath $p.DataDir -Recurse -File -ErrorAction SilentlyContinue |
                          Where-Object { $_.FullName -match 'adblock' }).Count
    $result.CacheOk = ($result.ComponentDirs -gt 0 -and $result.ListFiles -gt 0)
    return $result
}

function Get-BofLaunchersWithBadFlag {
    param([string]$RootDir)
    $p = if ($RootDir) { Get-BofPath -RootDir $RootDir } else { Get-BofPathHere }
    # Only files that actually build a command line. Scanning this file
    # matches the flag inside its own comment and reports a false BROKEN.
    $names = @('Launcher.bat', 'run.bat', 'Launch.bat', 'install.bat')
    $hits = @()
    foreach ($n in $names) {
        $f = Join-Path $p.RootDir $n
        if (Test-Path -LiteralPath $f) {
            if ((Get-Content -LiteralPath $f -Raw) -match '--disable-component-update') { $hits += $n }
        }
    }
    # Unary comma keeps an empty result a real (empty) array.
    $out = [object[]]$hits
    return ,$out
}

function Get-BofExitCode {
    <#
      $LASTEXITCODE only exists once a native/child process has run. Reading it
      before that is a StrictMode 2.0 error ("The variable '$LASTEXITCODE'
      cannot be retrieved because it has not been set"), which made
      Launcher.bat print a red error and return 1 *after* the browser had
      already started. Ask through here instead of using $LASTEXITCODE raw.
    #>
    param([int]$Default = 0)

    $value = Get-Variable -Name LASTEXITCODE -ValueOnly -ErrorAction SilentlyContinue
    if ($null -eq $value) { return $Default }
    return [int]$value
}

Write-Verbose ("[bof] common loaded from {0}" -f $PSCommandPath)
