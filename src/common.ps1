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

# ---------------------------------------------------------------------------
# Repository identity - the ONE place the owner/repo is written down
# ---------------------------------------------------------------------------
# Everything that links to, queries or advertises this project's own repo reads
# it from here (Add-BofRepoInfo below). It used to be copy-pasted into
# update.ps1, release.yml, promo.ps1, README.md and index.html, which is how
# the fork ended up advertising the upstream owner in its own download links:
# the project is published from 6zev/BraveOriginFree (the git remote, and the
# account the release workflow authenticates as), while 'thesajidalam' is the
# upstream this repo was forked from.
$script:BofRepoOwner     = '6zev'
$script:BofRepoName      = 'BraveOriginFree'
$script:BofRepoSlug      = "$($script:BofRepoOwner)/$($script:BofRepoName)"
$script:BofRepoUrl       = "https://github.com/$($script:BofRepoSlug)"
# Where the Pages site lives. Kept next to the repo fields because it is the
# same identity, but it is a build-time constant: the published copy is fixed
# the moment the site is generated.
$script:BofPagesUrl      = "https://$($script:BofRepoOwner.ToLowerInvariant()).github.io/$($script:BofRepoName)"
# Upstream project this one was forked from. NOT the owner of our releases.
$script:BofUpstreamSlug  = 'thesajidalam/BraveOriginFree'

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

      RootDir    repo / package root (contains Brave.bat, bin, data)
      SrcDir     <root>\src
      BinDir     <root>\bin                (brave.exe lives here)
      DataDir    <root>\data               (the --user-data-dir: Local State, Default\)
      ProfileDir <root>\data\Default       (the real profile: Preferences, Secure Preferences)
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
    # --user-data-dir is <root>\data, so Chromium keeps the profile IN
    # <root>\data\Default. The old 'User Data' guess never existed on disk,
    # which made the reset guard re-seed on every single launch.
    $profileD  = Join-Path $data 'Default'
    $local     = Join-Path $data 'Local State'

    return [pscustomobject]@{
        RootDir    = $root
        SrcDir     = (Join-Path $root 'src')
        ConfigDir  = (Join-Path $root 'config')
        BinDir     = $bin
        DataDir    = $data
        # Portable extensions: <root>\Extensions (sibling of bin\ and data\).
        # chrome-next-mini's `extensions_dir` points here, so an unpacked
        # extension dropped in travels with the folder.
        ExtDir     = (Join-Path $root 'Extensions')
        ProfileDir = $profileD
        Preferences = (Join-Path $profileD 'Preferences')
        NetworkDir = (Join-Path $profileD 'Network')
        CookieDb = (Join-Path (Join-Path $profileD 'Network') 'Cookies')
        SecurePreferences = (Join-Path $profileD 'Secure Preferences')
        MachineRecord = (Join-Path $data '.bof-machine')
        LocalState = $local
        OriginExe  = (Join-Path $bin 'brave.exe')
        Launcher   = (Join-Path $root 'Brave.bat')
        ToolsDir   = (Join-Path $root 'tools')
        VersionFile= (Join-Path $root 'version.txt')
    }
}

# Convenience: the paths for "this" script, whatever its depth below root.
function Get-BofPathHere { Get-BofPath -RootDir (Split-Path -Parent $PSScriptRoot) }

function Get-BofRepoInfo {
    <#
      The single answer to "which repo is this?", so no script has to spell the
      owner out. Prefers the real git remote (a clone/fork then follows its own
      origin, which is what you want for a fork or a mirror), and falls back to
      the constants at the top of this file when there is no checkout to ask
      (a released ZIP has no .git).

      Returns [pscustomobject] with Slug / Url / ApiReleases / PagesUrl.
    #>
    param([string]$RootDir)

    $p = if ($RootDir) { Get-BofPath -RootDir $RootDir } else { Get-BofPathHere }
    $slug = $script:BofRepoSlug

    try {
        $gitDir = Join-Path $p.RootDir '.git'
        if ((Test-Path -LiteralPath $gitDir) -and (Get-Command git -ErrorAction SilentlyContinue)) {
            $url = & git -C $p.RootDir config --get remote.origin.url 2>$null
            if ($LASTEXITCODE -eq 0 -and -not [string]::IsNullOrWhiteSpace($url)) {
                # git@github.com:owner/repo.git  |  https://github.com/owner/repo(.git)
                $m = [regex]::Match($url.Trim(), '(?i)github\.com[:/](?<slug>[^/\s]+/[^/\s]+?)(?:\.git)?$')
                if ($m.Success) { $slug = $m.Groups['slug'].Value }
            }
        }
    } catch { }

    return [pscustomobject]@{
        Slug     = $slug
        Url      = "https://github.com/$slug"
        # Base API URL, without a trailing /releases: callers append the
        # endpoint they need ("/releases?per_page=N").
        ApiBase  = "https://api.github.com/repos/$slug"
        PagesUrl = $script:BofPagesUrl
    }
}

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
#   Brave.bat ->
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
        if (-not $InputObject.Contains($Name)) { return $Default }
        $dictValue = $InputObject[$Name]
        if ($dictValue -is [System.Array]) { return ,$dictValue }
        return $dictValue
    }

    $prop = $InputObject.PSObject.Properties[$Name]
    if ($null -eq $prop) { return $Default }
    # Return the array itself, not its elements: a one-element JSON array would
    # otherwise be unrolled by the pipeline into a plain string.
    if ($prop.Value -is [System.Array]) { return ,$prop.Value }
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

        # Reset guard + the "Brave reset these settings" popup.
        ResetGuard                    = $true
        # Brave switch: stop deriving the pref-hash key from the machine id, so
        # a portable profile that moves to another PC is not treated as
        # tampered. See brave_switches.h kDisableMachineId.
        DisableMachineId              = $true
        # Brave switch kDisableEncryptionWin. NOTE (verified 2026-12 against
        # brave-core master): the switch is still declared in brave_switches.h
        # but NO code consumes it any more, so it is a no-op on 1.102.x. Left
        # as an opt-in for builds that still honour it.
        DisableEncryptionWin          = $false
        # Chromium feature ResetTamperedDefaultSearchEngine: the DSE bubble.
        DisableTamperedDseReset       = $true
        # Opt-in: when the folder is opened on another machine, drop the MAC
        # baseline (secure preferences) so nothing looks tampered. Off by
        # default: it also drops the anti-hijack baseline.
        RebaselineOnMachineChange     = $false
        # Keep the cookie key of EVERY machine this folder has visited. Brave
        # replaces os_crypt.encrypted_key as soon as it starts on a machine
        # that cannot decrypt it, and the old key is then gone forever - that
        # is why cookies / logins die when you come back to the first PC.
        # With this on, the key of the current machine is restored before
        # Brave starts, so the cookies encrypted on this PC decrypt again.
        KeepCookieKeyPerMachine       = $true
        # Snapshot the extension registry per machine and re-register entries
        # whose Extensions\<id> directory still exists when Brave wipes them.
        KeepExtensionBackup           = $true
        # Also copy the extension FILES per machine. Registry-only healing is
        # useless for externally-installed modules (IDM integration and friends)
        # because Brave deletes the folder as well as the pref entry.
        KeepExtensionFiles            = $true
        MaxExtensionMb                = 50
        # A restored entry must stop looking like an "externally installed"
        # extension: those are removed at startup when the installing program is
        # not on this PC, which is exactly the IDM loop.
        NormalizeRestoredExtensions   = $true
        # Write our OWN external-extension declaration next to brave.exe
        # (a registry entry, on Windows), so an extension that installs itself
        # (IDM / Avast / Yandex) has a re-install source that travels with the
        # folder. Without it, Brave finds no declaration on the other PC and
        # uninstalls the extension even when its files were restored.
        ExternalExtensionDeclarations = $true
        # Write the ApplicationBoundEncryptionEnabled=0 policy. App-Bound
        # cookie encryption needs a system install AND the default user-data
        # dir, neither of which a portable profile has; when its key fails
        # validation Chromium clears it and re-mints, which invalidates every
        # cookie sealed with the old one and logs the user out everywhere. See
        # src\policies.ps1 step 6 for the source references.
        DisableAppBoundEncryption     = $true
        # Repair + snapshot again after Brave exits, so the next start already
        # has the extensions back without the user running anything.
        KeepExtensionsAutoRepair      = $true
        # Snapshot Network\Cookies per machine too. Restoring the key alone
        # cannot bring sessions back because Brave rewrites the DB on the other
        # PC (with its own key); the file itself has to come back.
        KeepCookieDbPerMachine        = $true
        MaxCookieDbMb                 = 200
        # Chrome++ loader (version.dll next to brave.exe): kills the launcher
        # console, owns data_dir/cache_dir and appends switches from a DLL
        # instead of a .bat. Loader only - it does not touch cookies, os_crypt
        # or the tracked-pref MACs. Brave.bat --chromeplus installs it.
        #
        # Repo is chrome-next-mini (bibicadotnet's minimal fork), NOT upstream
        # Bush2021/chrome_plus: the fork is the one that adds `extensions_dir`,
        # i.e. it auto-loads unpacked extensions from a folder next to data\
        # and keeps their ID stable across machines. Upstream has no such key.
        UseChromePlus                 = $true
        ChromePlusRepo                = 'bibicadotnet/chrome-next-mini'
        # Auto-load every extension folder found under <root>\Extensions
        # (via the loader's extensions_dir) and keep the folder in the package.
        # This is what makes an externally-installed extension (IDM and
        # friends) follow the portable folder to another PC instead of merely
        # surviving on the one where it was installed.
        PortableExtensions            = $true
        # Adopt self-installing extensions (IDM / Avast / Yandex) into
        # <root>\Extensions with a stable key in manifest.json, and drop their
        # MAC-protected profile entry, so chrome-next-mini loads them on any PC
        # even when the vendor installer is absent. Removing a tracked-pref
        # subkey is safe (Chromium resets it to absent); adding one without its
        # MAC is not (ENFORCE_ON_LOAD deletes it on start).
        AdoptExternalExtensions        = $true
        # Belt-and-braces for extensions the loader cannot adopt: anything the
        # user lists in config\defaults.json -> ExtraLoadExtensions is passed
        # to Chromium as --load-extension as well.
        LoadSelectedExtensions        = $true
        ExtraLoadExtensions           = @()
    }

    # Merge only what config\defaults.json actually overrides.
    #
    # Careful with StrictMode 2.0: an EMPTY json object ({}) parses to a
    # PSCustomObject that exposes no properties at all, and reading
    # $d.PSObject.Properties.Name then throws
    #   "The property 'Name' cannot be found on this object."
    # which kills the launcher before the browser starts - for a config file
    # that is merely empty, not wrong. Go through the safe helpers instead.
    if (Test-BofObject $d) {
        foreach ($prop in @($d.PSObject.Properties)) {
            $k = [string]$prop.Name
            if ($result.Contains($k)) { $result[$k] = $prop.Value }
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
        [switch]$AsRegistration,  # %1 placeholder form for registry commands
        [switch]$NoLoader,        # pretend Chrome++ is missing (diagnostics/tests)
        [switch]$ForLoader        # form handed to chrome++.ini command_line
    )

    $p = if ($RootDir) { Get-BofPath -RootDir $RootDir } else { Get-BofPathHere }
    $d = Get-BofDefaults -RootDir $p.RootDir

    # One --disable-features line. ResetTamperedDefaultSearchEngine is the
    # Chromium feature behind the "Your search engine was changed from outside
    # of Brave" bubble (search_engines_switches.cc, enabled by default).
    $featureOff = @(
        'BraveRewards', 'BraveWallet', 'BraveLeoAI', 'BraveNews', 'BraveTalk',
        'BraveVPN', 'BraveTor', 'BraveP3A', 'BraveAds', 'Playlist',
        'CryptoWallets', 'NativeBraveWallet', 'BraveNTPBrandedWallpaper',
        'BraveTogether', 'BraveSpeedreader',
        # M146+ kEncryptedPrefHashing signs tracked prefs (extensions.settings,
        # pinned_tabs, ...) with an os_crypt-derived hash. When the DPAPI key
        # rotates on another machine, undecryptable hashes can wipe Secure
        # Preferences and every extension (crbug.com/575543754). Legacy MAC
        # validation is enough for a portable profile.
        'EncryptedPrefHashing'
    )
    if ($d.DisableTamperedDseReset) { $featureOff += 'ResetTamperedDefaultSearchEngine' }

    # Portable profile ownership. With Chrome++ installed, chrome++.ini owns
    # data_dir and cache_dir (that is the whole point of the loader, and how
    # helium_browser_portable does it). The flags are only emitted as a
    # fallback so a failed Chrome++ download can never leave the browser
    # pointing at the system profile.
    $loader = Get-BofChromePlusState -RootDir $p.RootDir
    # -ForLoader: the string that goes into chrome++.ini -> command_line, i.e.
    # what a BARE brave.exe (double-click, no launcher) must receive. The ini
    # owns data_dir/cache_dir, and absolute paths must not leak into a package
    # that is meant to be copied, so the portable flags are dropped.
    if ($ForLoader) {
        $flags = @()
        $flags += @('--no-first-run', '--no-default-browser-check', '--no-protocol-handler-intent')
        $featureOff = @(
            'BraveRewards', 'BraveWallet', 'BraveLeoAI', 'BraveNews', 'BraveTalk',
            'BraveVPN', 'BraveTor', 'BraveP3A', 'BraveAds', 'Playlist',
            'CryptoWallets', 'NativeBraveWallet', 'BraveNTPBrandedWallpaper',
            'BraveTogether', 'BraveSpeedreader',
            # M146+ kEncryptedPrefHashing (crbug.com/575543754): key rotation
            # on another machine can wipe Secure Preferences and extensions.
            'EncryptedPrefHashing'
        )
        if ($d.DisableTamperedDseReset) { $featureOff += 'ResetTamperedDefaultSearchEngine' }
        $flags += ('--disable-features={0}' -f ($featureOff -join ','))
        $flags += @(
            '--disable-brave-rewards', '--disable-brave-wallet', '--disable-brave-leo-ai',
            '--disable-brave-news', '--disable-brave-talk', '--disable-brave-vpn',
            '--disable-brave-tor', '--disable-sync', '--disable-background-mode'
        )
        if ($d.DisableMachineId)     { $flags += '--disable-machine-id' }
        if ($d.DisableEncryptionWin) { $flags += '--disable-encryption-win' }
        # NO --load-extension here: this string is baked into the shipped
        # chrome++.ini, and an absolute path would pin the package to the
        # machine that generated it. The loader's own `extensions_dir` already
        # auto-loads <root>\Extensions relative to brave.exe - that is what the
        # ini is for. Absolute paths are only added on the live command line
        # below, where the launcher knows the current location.
        foreach ($extra in @($d.ExtraFlags)) {
            if (-not [string]::IsNullOrWhiteSpace($extra)) { $flags += $extra.Trim() }
        }
        if ($AsRegistration) { $flags += '"%1"' }
        return ($flags -join ' ')
    }

    $portableByLoader = ($d.UseChromePlus -and $loader.Active -and -not $NoLoader)

    $flags = @()
    if (-not $portableByLoader) { $flags += ('--user-data-dir="{0}"' -f $p.DataDir) }
    $flags += @(
        '--no-first-run'
        '--no-default-browser-check'
        # Skip the OS "make Brave default?" bubble every launch; the portable
        # folder must never fight the installed browsers for the association,
        # which is one of the things Brave treats as "changed from outside".
        '--no-protocol-handler-intent'
        # Suppress the in-product variant of the same prompt.
        ('--disable-features={0}' -f ($featureOff -join ','))
        '--disable-brave-rewards'
        '--disable-brave-wallet'
        '--disable-brave-leo-ai'
        '--disable-brave-news'
        '--disable-brave-talk'
        '--disable-brave-vpn'
        '--disable-brave-tor'
        '--disable-sync'
        '--disable-background-mode'
        ('--crash-dumps-dir="{0}"' -f (Join-Path $p.DataDir 'crash'))
    )
    if (-not $portableByLoader) { $flags += ('--disk-cache-dir="{0}"' -f (Join-Path $p.DataDir 'cache')) }

    # Machine-independent pref hashing + no DPAPI binding: this is what keeps
    # a USB-stick profile from being "reset because it changed outside Brave"
    # after it moves to another PC.
    if ($d.DisableMachineId)     { $flags += '--disable-machine-id' }
    if ($d.DisableEncryptionWin) { $flags += '--disable-encryption-win' }

    # Portable extensions. When the loader is installed its `extensions_dir`
    # already covers <root>\Extensions, so this is the belt to that braces -
    # it also covers the fallback path (no loader), and it is the only way
    # config\defaults.json -> ExtraLoadExtensions can point at a folder
    # outside Extensions\.
    if ($d.PortableExtensions -and $d.LoadSelectedExtensions) {
        $loadExt = Get-BofLoadExtensionFlag -RootDir $p.RootDir
        if ($loadExt) { $flags += ('"{0}"' -f $loadExt) }
    }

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
        PathChanged    = $false
        MachineChanged = $false
        Rebaselined    = $false
        CookieKey      = ''
        CookieDb       = ''
        Extensions     = ''
        ExternalDeclarations = ''
        AppBoundPolicy = ''
        AdoptedExtensions = 0
        Seeded         = $false
        ActivationOk   = $false
        MasterPrefs    = $null
        Report         = ''
    }

    if (-not $d.ResetGuard) { return [pscustomobject]$report }

    # Only data\ itself. Creating the profile directory here would make a
    # brand-new profile look "existing" on the next launch and hide a move.
    if (-not (Test-Path -LiteralPath $p.DataDir)) {
        New-Item -ItemType Directory -Path $p.DataDir -Force | Out-Null
    }

    $changed = Test-BofPathChanged -RootDir $p.RootDir
    $report.PathChanged = ($changed -eq $true)

    # Different PC or Windows account: the tracked-pref MAC key is derived from
    # the machine id, so this is the case Brave reads as "changed from outside"
    # (and, for cookies, the case where the DPAPI key no longer decrypts).
    $machineChanged = Test-BofMachineChanged -RootDir $p.RootDir
    $report.MachineChanged = ($machineChanged -eq $true)

    # Decide BEFORE writing anything: Set-BofActivation / New-BofMasterPreferences
    # create data\ and the profile directory as a side effect, so testing the
    # profile afterwards always reports "new" and re-seeds on every launch.
    $firstRun  = Join-Path $p.DataDir 'First Run'
    $needsSeed = ($changed -eq $true) -or
                 (-not (Test-Path -LiteralPath $p.ProfileDir)) -or
                 (-not (Test-Path -LiteralPath $p.Preferences))

    # Opt-in (config: RebaselineOnMachineChange): drop the stale MAC baseline
    # instead of letting Chromium reset DSE / homepage / pinned tabs /
    # extensions on the first start on the new machine.
    if ($machineChanged -eq $true -and $d.RebaselineOnMachineChange) {
        $report.Rebaselined = [bool](Remove-BofSecurePreferences -RootDir $p.RootDir)
        $needsSeed = $true
        if (-not $Quiet) {
            Write-Host ('[~] Opened on another machine - dropped the stale settings baseline{0}.' -f
                $(if ($report.Rebaselined) { ' (Secure Preferences rebuilt by Brave)' } else { '' })) -ForegroundColor Yellow
        }
    }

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
    Set-BofMachineRecord -RootDir $p.RootDir


    # Per-machine cookie key: restore before Brave starts, remember first-seen
    # key after. Without this a round trip A -> B -> A comes back with B's key
    # in Local State and every cookie encrypted on A is unreadable.
    if ($d.KeepCookieKeyPerMachine) {
        $report.CookieKey = Restore-BofCryptKeyForMachine -RootDir $p.RootDir -Quiet:$Quiet
        # Key restored means the DB on disk was written by the other PC: bring
        # this machine's own cookie database back as well.
        if ($report.CookieKey -eq 'restored' -and $d.KeepCookieDbPerMachine) {
            $report.CookieDb = Restore-BofCookieDbForMachine -RootDir $p.RootDir
            if ($report.CookieDb -eq 'restored' -and -not $Quiet) {
                Write-Host '[O] Restored this machine''s cookie database (sessions come back).' -ForegroundColor Green
            }
        }
        $null = Save-BofCryptKeyVault -RootDir $p.RootDir
        if ($d.KeepCookieDbPerMachine) { $null = Save-BofCookieDbSnapshot -RootDir $p.RootDir }
    }

    # Extension registry: heal before Brave uninstalls what it cannot match.
    if ($d.KeepExtensionBackup) {
        $report.Extensions = Repair-BofExtensionRegistry -RootDir $p.RootDir
        if ($report.Extensions -eq 'healed' -and -not $Quiet) {
            Write-Host '[O] Re-registered extensions that were dropped from the profile.' -ForegroundColor Green
        }
        # Snapshot first, so the declarations below see what this machine has.
        $null = Save-BofExtensionSnapshot -RootDir $p.RootDir
        # Then declare the self-installing ones next to brave.exe. Restoring
        # files+entry is not enough for IDM/Avast/Yandex: Chromium drops any
        # non-webstore extension whose ExternalProvider finds no declaration,
        # and the vendor's declaration does not travel with a portable folder.
        $report.ExternalDeclarations = Sync-BofExternalExtensionDeclarations -RootDir $p.RootDir
        if ($report.ExternalDeclarations -eq 'written' -and -not $Quiet) {
            Write-Host '[O] Re-declared externally installed extensions (they would be uninstalled otherwise).' -ForegroundColor Green
        }
    }

    # Apply ApplicationBoundEncryptionEnabled=0 at launch, not only when the
    # user remembers to run Policies.bat, so a portable profile cannot mint a
    # v20 app-bound key bound to a system install.
    $report.AppBoundPolicy = Invoke-BofAppBoundPolicy -RootDir $p.RootDir
    if ($d.PortableExtensions -and $d.AdoptExternalExtensions) {
        $report.AdoptedExtensions = Sync-BofPortableExtensionAdoption -RootDir $p.RootDir
    }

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
# "Brave reset these settings" - state, forced repro, cookie-key health
# ---------------------------------------------------------------------------
# Chromium tracks a handful of hijack-sensitive prefs with a MAC stored in
# <profile>\Secure Preferences (services/preferences/tracked/pref_hash_filter.cc
# -> EnforceAndReport). A mismatch resets the pref and records its path in
# prefs.tracked_preferences_reset; the settings page turns that list into the
#
#   These settings were changed from outside of Brave. To protect you, Brave
#   reset them.   [Default Search Engine (DSE) / Extension(s) / Pinned tabs /
#                 Show home button]
#
# dialog (chrome/browser/ui/webui/settings/reset_settings_handler.cc:220-245).
# The five tracked paths and the label each one produces:
$script:BofTrackedPrefs = [ordered]@{
    'default_search_provider_data' = 'Default Search Engine (DSE)'
    'browser.show_home_button'     = 'Show home button'
    'homepage'                     = 'homepage'
    'pinned_tabs'                  = 'Pinned tabs'
    'extensions.settings'          = 'Extension(s)'
}

function Get-BofJsonPath {
    <#
      Dotted-path read on a JSON object, StrictMode-safe through Get-BofProp.
      Get-BofJsonPath $prefs 'browser.show_home_button'
    #>
    param(
        $InputObject,
        [Parameter(Mandatory)][string]$Path,
        $Default = $null
    )

    $node = $InputObject
    foreach ($part in $Path.Split('.')) {
        if ($null -eq $node) { return $Default }
        $node = Get-BofProp -InputObject $node -Name $part
        if ($null -eq $node) { return $Default }
    }
    # A one-element JSON array would otherwise be unrolled to its element by
    # the pipeline, and callers would see a string instead of a list.
    if ($node -is [System.Array]) { return ,$node }
    return $node
}

function Set-BofJsonPath {
    <#
      Dotted-path write, creating every missing level as a JSON object.
    #>
    param(
        $InputObject,
        [Parameter(Mandatory)][string]$Path,
        $Value
    )

    $parts = @($Path.Split('.'))
    $node = $InputObject
    for ($i = 0; $i -lt ($parts.Count - 1); $i++) {
        $child = Get-BofProp -InputObject $node -Name $parts[$i]
        if (-not (Test-BofObject $child)) {
            $child = [pscustomobject]@{}
            $null = Set-BofProp -InputObject $node -Name $parts[$i] -Value $child
        }
        $node = $child
    }
    $null = Set-BofProp -InputObject $node -Name $parts[$parts.Count - 1] -Value $Value
    return $InputObject
}

function Get-BofMachineFingerprint {
    <#
      Identity of "the PC + Windows account this profile is being opened on".
      The tracked-pref MAC key is derived from the machine id on Windows
      (services/preferences/tracked/device_id_win.cc), so a different PC or a
      different Windows user is exactly the case that makes Brave think the
      whole profile was edited by a stranger.
    #>
    param([string]$RootDir)

    $p = if ($RootDir) { Get-BofPath -RootDir $RootDir } else { Get-BofPathHere }
    $parts = @(
        [System.Environment]::MachineName,
        [string]$env:USERDOMAIN,
        [string]$env:USERNAME
    )
    $stamp = ($parts -join '|').ToLowerInvariant()

    $sha = [System.Security.Cryptography.SHA256]::Create()
    $hash = ($sha.ComputeHash([System.Text.Encoding]::UTF8.GetBytes($stamp)) |
             ForEach-Object { $_.ToString('x2') }) -join ''

    return [pscustomobject]@{
        Stamp  = $stamp
        Hash   = $hash.Substring(0, 16)
        Record = $p.MachineRecord
    }
}

function Test-BofMachineChanged {
    <#
      $true  -> this profile is being opened on another PC / Windows account
      $false -> same PC + account as the last launch
      $null  -> never recorded here (first run in this folder)
    #>
    param([string]$RootDir)

    $fp = Get-BofMachineFingerprint -RootDir $RootDir
    if (-not (Test-Path -LiteralPath $fp.Record)) { return $null }
    $old = Get-Content -LiteralPath $fp.Record -Raw -ErrorAction SilentlyContinue
    if ($null -eq $old) { return $null }
    return ($old.Trim() -ne $fp.Hash)
}

function Set-BofMachineRecord {
    param([string]$RootDir)
    $fp = Get-BofMachineFingerprint -RootDir $RootDir
    $dir = Split-Path -Parent $fp.Record
    if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    $utf8 = New-Object System.Text.UTF8Encoding($false)
    [System.IO.File]::WriteAllText($fp.Record, $fp.Hash, $utf8)
}

function Remove-BofSecurePreferences {
    <#
      Drops the tracked-pref MAC baseline. Chromium then treats the profile as
      "first run": it stamps fresh MACs from the values it finds instead of
      resetting them, so nothing is reported as changed from outside.
      A backup is kept next to the file. Browser must be closed.
    #>
    param([string]$RootDir)

    $p = if ($RootDir) { Get-BofPath -RootDir $RootDir } else { Get-BofPathHere }
    if (-not (Test-Path -LiteralPath $p.SecurePreferences)) { return $false }

    $backup = "$($p.SecurePreferences).bof-backup"
    Copy-Item -LiteralPath $p.SecurePreferences -Destination $backup -Force
    Remove-Item -LiteralPath $p.SecurePreferences -Force
    return $true
}

function Get-BofTrackedPrefState {
    <#
      Everything the diagnostics action needs: does the profile exist, what did
      Chromium record as reset, and what do the five tracked prefs hold now.
    #>
    param([string]$RootDir)

    $p = if ($RootDir) { Get-BofPath -RootDir $RootDir } else { Get-BofPathHere }
    $prefs = Read-BofJson -Path $p.Preferences

    $resetList = @()
    $resetTime = $null
    $resetTimeUtc = $null

    if (Test-BofObject $prefs) {
        $raw = Get-BofJsonPath -InputObject $prefs -Path 'prefs.tracked_preferences_reset' -Default @()
        foreach ($item in @($raw)) { if ($null -ne $item) { $resetList += [string]$item } }

        $rawTime = Get-BofJsonPath -InputObject $prefs -Path 'prefs.preference_reset_time' -Default $null
        if ($rawTime) {
            $resetTime = [string]$rawTime
            try {
                # base::Time::ToInternalValue -> microseconds since 1601-01-01
                $resetTimeUtc = [System.DateTime]::FromFileTimeUtc([int64]([double]$rawTime * 10))
            } catch { $resetTimeUtc = $null }
        }
    }

    $values = [ordered]@{}
    foreach ($path in @($script:BofTrackedPrefs.Keys)) {
        $values[$path] = Get-BofJsonPath -InputObject $prefs -Path $path -Default '<absent>'
    }

    return [pscustomobject]@{
        Preferences            = $p.Preferences
        PreferencesExists      = (Test-Path -LiteralPath $p.Preferences)
        SecurePreferences      = $p.SecurePreferences
        SecurePreferencesExists= (Test-Path -LiteralPath $p.SecurePreferences)
        ResetList              = $resetList
        ResetTime              = $resetTime
        ResetTimeUtc           = $resetTimeUtc
        Values                 = $values
    }
}

function Test-BofDpapiBlob {
    <#
      Can THIS Windows account on THIS machine still decrypt the blob? That is
      the whole question behind "cookie/session loss after moving the folder":
      Local State stores os_crypt.encrypted_key as "DPAPI" + ProtectedData blob
      tied to the current user + machine. Undecryptable == every cookie is
      dropped by Chromium on the next start and every session is logged out.
    #>
    param([byte[]]$Blob)

    # DPAPI only exists on Windows. Saying "NOT decryptable" on Linux/macOS
    # would be a lie that looks like a real finding, so say what it is.
    $onWindows = $true
    if (Test-Path Variable:\IsWindows) { $onWindows = [bool]$IsWindows }
    if (-not $onWindows) { return 'skipped (not Windows)' }

    # The type lives in System.Security on Windows PowerShell 5.1 and in
    # System.Security.Cryptography.ProtectedData on PowerShell 7 - load
    # whichever exists instead of guessing one assembly name.
    $typeName = 'System.Security.Cryptography.ProtectedData'
    if ($null -eq ([System.Management.Automation.PSTypeName]$typeName).Type) {
        foreach ($assembly in @('System.Security', 'System.Security.Cryptography.ProtectedData')) {
            try { Add-Type -AssemblyName $assembly -ErrorAction Stop } catch { }
            if ($null -ne ([System.Management.Automation.PSTypeName]$typeName).Type) { break }
        }
    }
    if ($null -eq ([System.Management.Automation.PSTypeName]$typeName).Type) {
        return 'skipped (no DPAPI assembly)'
    }
    if ($null -eq $Blob -or $Blob.Length -eq 0) { return 'empty' }
    try {
        $null = [System.Security.Cryptography.ProtectedData]::Unprotect(
            $Blob, $null, [System.Security.Cryptography.DataProtectionScope]::CurrentUser)
        return 'decryptable'
    } catch {
        return 'NOT decryptable'
    }
}

function Get-BofCookieCryptoState {
    <#
      Reads Local State -> os_crypt.{encrypted_key,app_bound_encrypted_key} and
      probes the cookie DB. Used by -Action resetdiag.
    #>
    param([string]$RootDir)

    $p = if ($RootDir) { Get-BofPath -RootDir $RootDir } else { Get-BofPathHere }
    $state = Read-BofJson -Path $p.LocalState
    $osCrypt = Get-BofJsonPath -InputObject $state -Path 'os_crypt' -Default $null

    $encKey = Get-BofProp -InputObject $osCrypt -Name 'encrypted_key'
    $appKey = Get-BofProp -InputObject $osCrypt -Name 'app_bound_encrypted_key'

    $cookieDb = Join-Path (Join-Path $p.ProfileDir 'Network') 'Cookies'

    $keyState = 'none'
    if ($encKey) {
        try {
            $bytes = [System.Convert]::FromBase64String([string]$encKey)
            if ($bytes.Length -gt 5 -and
                [System.Text.Encoding]::ASCII.GetString($bytes, 0, 5) -eq 'DPAPI') {
                $payload = New-Object byte[] ($bytes.Length - 5)
                [System.Array]::Copy($bytes, 5, $payload, 0, $payload.Length)
                $keyState = Test-BofDpapiBlob -Blob $payload
            } else {
                $keyState = 'unrecognised format'
            }
        } catch {
            $keyState = 'invalid base64'
        }
    }

    $bytesOnDisk = 0
    $lastWrite = $null
    if (Test-Path -LiteralPath $cookieDb) {
        $fi = Get-Item -LiteralPath $cookieDb
        $bytesOnDisk = $fi.Length
        $lastWrite = $fi.LastWriteTime
    }

    return [pscustomobject]@{
        LocalState     = $p.LocalState
        HasOsCrypt     = (Test-BofObject $osCrypt)
        EncryptedKey   = [bool]$encKey
        AppBoundKey    = [bool]$appKey
        KeyState       = $keyState
        CookieDb       = $cookieDb
        CookieDbExists = (Test-Path -LiteralPath $cookieDb)
        CookieDbBytes  = $bytesOnDisk
        CookieDbTime   = $lastWrite
    }
}

function Get-BofStringHash {
    param([string]$Text)
    if ([string]::IsNullOrEmpty($Text)) { return '' }
    $sha = [System.Security.Cryptography.SHA256]::Create()
    $hash = ($sha.ComputeHash([System.Text.Encoding]::UTF8.GetBytes($Text)) |
             ForEach-Object { $_.ToString('x2') }) -join ''
    return $hash.Substring(0, 16)
}

function Test-BofCryptKeyDecryptable {
    <#
      'decryptable' / 'NOT decryptable' / 'unrecognised' / 'empty' / 'skipped'
      for a base64 value straight out of Local State -> os_crypt.encrypted_key
      ("DPAPI" prefix + ProtectedData blob).
    #>
    param([string]$Base64)

    if ([string]::IsNullOrEmpty($Base64)) { return 'empty' }
    try {
        $bytes = [System.Convert]::FromBase64String($Base64)
    } catch {
        return 'invalid base64'
    }
    if ($bytes.Length -le 5 -or
        [System.Text.Encoding]::ASCII.GetString($bytes, 0, 5) -ne 'DPAPI') {
        return 'unrecognised'
    }
    $payload = New-Object byte[] ($bytes.Length - 5)
    [System.Array]::Copy($bytes, 5, $payload, 0, $payload.Length)
    return (Test-BofDpapiBlob -Blob $payload)
}

function Get-BofVaultDir {
    <#
      data\.bof-vault\<machine-hash>\ - per-machine state that must never be
      overwritten by another PC.
    #>
    param([string]$RootDir)

    $p = if ($RootDir) { Get-BofPath -RootDir $RootDir } else { Get-BofPathHere }
    $fp = Get-BofMachineFingerprint -RootDir $p.RootDir
    return (Join-Path (Join-Path $p.DataDir '.bof-vault') $fp.Hash)
}

function Save-BofCryptKeyVault {
    <#
      First-seen wins: the key a machine had the FIRST time this folder was
      opened there is the one its cookies were encrypted with. Never replace an
      existing entry with whatever Brave wrote later (that is the ratchet that
      destroys the cookies of the other machine).
    #>
    param([string]$RootDir, [switch]$Force)

    $p = if ($RootDir) { Get-BofPath -RootDir $RootDir } else { Get-BofPathHere }
    $state = Read-BofJson -Path $p.LocalState
    $osCrypt = Get-BofJsonPath -InputObject $state -Path 'os_crypt' -Default $null
    $encKey = Get-BofProp -InputObject $osCrypt -Name 'encrypted_key'
    if (-not $encKey) { return $null }

    # A key written by another PC is not this machine's key: storing it would
    # make the vault useless for the machine that owns the cookies.
    if ((Test-BofCryptKeyDecryptable -Base64 ([string]$encKey)) -eq 'NOT decryptable') { return $null }

    $dir = Get-BofVaultDir -RootDir $p.RootDir
    if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    $file = Join-Path $dir 'os_crypt.json'
    if ((Test-Path -LiteralPath $file) -and -not $Force) { return $file }

    $data = [pscustomobject]@{
        encrypted_key         = [string]$encKey
        app_bound_encrypted_key = [string](Get-BofProp -InputObject $osCrypt -Name 'app_bound_encrypted_key')
        machine               = (Get-BofMachineFingerprint -RootDir $p.RootDir).Stamp
        saved_at              = (Get-Date).ToString('o')
    }
    Write-BofJsonFile -Path $file -Data $data -Depth 5
    return $file
}

function Restore-BofCryptKeyForMachine {
    <#
      Called before Brave starts. If the key now in Local State cannot be
      decrypted on THIS machine (it was written by another PC) and this machine
      has a saved key, put the saved key back. Cookies encrypted on this PC
      become readable again; cookies written on the other PC stay lost (their
      key is not ours), which is unavoidable.
    #>
    param([string]$RootDir, [switch]$Quiet, [switch]$Force)

    $p = if ($RootDir) { Get-BofPath -RootDir $RootDir } else { Get-BofPathHere }
    $file = Join-Path (Get-BofVaultDir -RootDir $p.RootDir) 'os_crypt.json'
    if (-not (Test-Path -LiteralPath $file)) { return 'no-vault' }

    $vault = Read-BofJson -Path $file
    $savedKey = Get-BofProp -InputObject $vault -Name 'encrypted_key'
    if (-not $savedKey) { return 'no-vault' }

    $state = Read-BofJson -Path $p.LocalState
    if (-not (Test-BofObject $state)) { return 'no-local-state' }

    $osCrypt = Get-BofJsonPath -InputObject $state -Path 'os_crypt' -Default $null
    if (-not (Test-BofObject $osCrypt)) {
        $osCrypt = [pscustomobject]@{}
        $null = Set-BofJsonPath -InputObject $state -Path 'os_crypt' -Value $osCrypt
    }

    $currentKey = Get-BofProp -InputObject $osCrypt -Name 'encrypted_key'
    if ($currentKey -eq $savedKey) { return 'unchanged' }

    $currentState = Test-BofCryptKeyDecryptable -Base64 ([string]$currentKey)
    if ($currentState -eq 'decryptable') { return 'current-ok' }
    # Off Windows the probe cannot answer; --resetdiag and -Force are the only
    # ways to act there (tests use -Force).
    if ($currentState -eq 'skipped (not Windows)' -and -not $Force) { return 'unknown-platform' }

    $backup = Join-Path $p.DataDir 'Local State.bof-crypt-backup'
    if (-not (Test-Path -LiteralPath $backup)) {
        Copy-Item -LiteralPath $p.LocalState -Destination $backup -Force
    }

    $null = Set-BofProp -InputObject $osCrypt -Name 'encrypted_key' -Value ([string]$savedKey)
    $savedApp = Get-BofProp -InputObject $vault -Name 'app_bound_encrypted_key'
    if ($savedApp) {
        $null = Set-BofProp -InputObject $osCrypt -Name 'app_bound_encrypted_key' -Value ([string]$savedApp)
    }
    Write-BofJsonFile -Path $p.LocalState -Data $state -Depth 40

    if (-not $Quiet) {
        Write-Host '[~] Restored this machine''s cookie key (the profile carried another PC''s key).' -ForegroundColor Yellow
    }
    return 'restored'
}

function Test-BofPortableByLoader {
    <#
      $true when Chrome++ is installed and configured, i.e. when chrome++.ini
      (not the command line) owns data_dir / cache_dir.
    #>
    param([string]$RootDir)

    $p = if ($RootDir) { Get-BofPath -RootDir $RootDir } else { Get-BofPathHere }
    $d = Get-BofDefaults -RootDir $p.RootDir
    $state = Get-BofChromePlusState -RootDir $p.RootDir
    return ($d.UseChromePlus -and $state.Active)
}

function Get-BofChromePlusState {
    <#
      Chrome++ is a version.dll that must sit next to brave.exe and read its
      settings from chrome++.ini in the same directory.
    #>
    param([string]$RootDir)

    $p = if ($RootDir) { Get-BofPath -RootDir $RootDir } else { Get-BofPathHere }
    $dll = Join-Path $p.BinDir 'version.dll'
    $ini = Join-Path $p.BinDir 'chrome++.ini'
    return [pscustomobject]@{
        Dll      = $dll
        Ini      = $ini
        DllOk    = (Test-Path -LiteralPath $dll)
        IniOk    = (Test-Path -LiteralPath $ini)
        Active   = ((Test-Path -LiteralPath $dll) -and (Test-Path -LiteralPath $ini))
    }
}

function New-BofChromePlusIni {
    <#
      Writes bin\chrome++.ini for chrome-next-mini (bibicadotnet/chrome-next-mini).

      That loader understands exactly six [general] keys - data_dir, cache_dir,
      extensions_dir, command_line, ignore_policies, policy_key - and nothing
      else, so this file deliberately contains only those. Keys from the
      upstream Bush2021/chrome_plus ini (win32k, managed_updates,
      suppress_false_upgrade_notification, [tabs], [keymapping]) are NOT
      written: the fork ignores them silently, and keeping them around would
      suggest they still do something.

      Paths are relative to %app% (the folder brave.exe lives in) so the
      package stays portable; -ForLoader's flags are what a BARE brave.exe gets.

      policy_key is written EMPTY on purpose, and that is load-bearing: the
      fork defaults it to "Portable", which makes it redirect every policy read
      from Policies\BraveSoftware\Brave to Policies\BraveSoftware\Brave_Portable
      (RegOpenKeyExW hook, RedirectPolicySubKey). Our reset guard writes the
      *unsuffixed* key, so a non-empty policy_key would silently disconnect the
      policy layer from the browser. Empty suffix = no redirection.
    #>
    param(
        [string]$RootDir,
        [string]$CommandLine = ''
    )

    $p = if ($RootDir) { Get-BofPath -RootDir $RootDir } else { Get-BofPathHere }
    $d = Get-BofDefaults -RootDir $p.RootDir
    if (-not (Test-Path -LiteralPath $p.BinDir)) {
        New-Item -ItemType Directory -Path $p.BinDir -Force | Out-Null
    }

    # data_dir/cache_dir point at this package's data\ (NOT the fork's default
    # Data\Cache names), because the launcher, the vault and every diagnostic
    # already treat <root>\data as the profile.
    $extensionsDir = if ($d.PortableExtensions) { '%app%\..\Extensions' } else { 'none' }

    $lines = @(
        '; Generated by BraveOriginFree - see src\common.ps1 (New-BofChromePlusIni)'
        '; Loader: chrome-next-mini, GPL-3.0 - https://github.com/bibicadotnet/chrome-next-mini'
        '; (minimal fork of Chrome++ Next by Bush2021; adds extensions_dir)'
        '[general]'
        'data_dir=%app%\..\data'
        'cache_dir=%app%\..\data\cache'
        ('extensions_dir=' + $extensionsDir)
        ('command_line=' + $CommandLine)
        '; 0 = keep honouring the registry policy layer our reset guard writes'
        'ignore_policies=0'
        '; MUST stay empty: a non-empty value redirects policy reads to'
        '; Policies\BraveSoftware\Brave_<value> and disconnects the reset guard.'
        'policy_key='
    )
    $ini = Join-Path $p.BinDir 'chrome++.ini'
    $utf8 = New-Object System.Text.UTF8Encoding($false)
    [System.IO.File]::WriteAllText($ini, (($lines -join "`r`n") + "`r`n"), $utf8)

    # extensions_dir must exist or the loader has nothing to scan. Best effort:
    # a read-only location must not stop the browser from starting.
    if ($d.PortableExtensions) {
        try {
            if (-not (Test-Path -LiteralPath $p.ExtDir)) {
                New-Item -ItemType Directory -Path $p.ExtDir -Force | Out-Null
            }
        } catch { }
    }
    return $ini
}

function Expand-BofArchive {
    <#
      Unpacks a .7z/.zip without adding a dependency: Windows 10+ ships
      bsdtar (tar.exe) which reads 7z, GitHub's Windows images also ship 7z,
      and a Linux dev box has p7zip. Returns the tool that worked, or $null.
    #>
    param(
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)][string]$Destination
    )

    $attempts = @(
        @{ Exe = 'tar.exe'; Arg = @('-xf', $Path, '-C', $Destination) }
        @{ Exe = '7z.exe';  Arg = @('x', $Path, ('-o' + $Destination), '-y') }
        @{ Exe = '7z';      Arg = @('x', $Path, ('-o' + $Destination), '-y') }
        @{ Exe = 'bsdtar';  Arg = @('-xf', $Path, '-C', $Destination) }
    )

    foreach ($attempt in $attempts) {
        $exe = Get-Command $attempt.Exe -ErrorAction SilentlyContinue
        if (-not $exe) { continue }
        try {
            & $exe.Source @($attempt.Arg) 2>&1 | Out-Null
            if ($LASTEXITCODE -eq 0 -and @(Get-ChildItem -LiteralPath $Destination -Recurse -File -ErrorAction SilentlyContinue).Count -gt 0) {
                return $attempt.Exe
            }
        } catch { }
    }
    return $null
}

function Install-BofChromePlus {
    <#
      Downloads the newest chrome-next-mini release and stages it next to
      brave.exe, then writes chrome++.ini.

      Difference from upstream chrome_plus, and the reason this function takes
      a -Repo: this fork ships ONE zip per release (edge_portable-v<ver>.zip)
      holding a single version.dll, not the upstream .7z layout with
      x86/x64/arm64 subfolders. The zip is preferred (Expand-Archive needs no
      external tool); a .7z from the upstream project still unpacks through
      Expand-BofArchive, so pointing ChromePlusRepo back at Bush2021/chrome_plus
      keeps working.
    #>
    param([string]$RootDir, [string]$Repo)

    $p = if ($RootDir) { Get-BofPath -RootDir $RootDir } else { Get-BofPathHere }
    $d = Get-BofDefaults -RootDir $p.RootDir
    $slug = if ($Repo) { $Repo } else { $d.ChromePlusRepo }

    Write-Host ("[~] Fetching the portable loader from {0}..." -f $slug) -ForegroundColor Yellow
    $headers = @{ 'User-Agent' = 'BraveOriginFree'; 'Accept' = 'application/vnd.github+json' }
    $rel = (Invoke-WebRequest -Uri ("https://api.github.com/repos/{0}/releases/latest" -f $slug) `
            -UseBasicParsing -Headers $headers -TimeoutSec 30).Content | ConvertFrom-Json

    # Prefer a plain .zip (any arch subfolder layout is handled below), fall
    # back to the upstream .7z naming.
    $asset = @($rel.assets) | Where-Object { $_.name -match '\.zip$' } | Select-Object -First 1
    if (-not $asset) {
        $asset = @($rel.assets) | Where-Object { $_.name -match '\.7z$' -and $_.name -match 'x86_x64|x64|arm64' } |
                 Select-Object -First 1
    }
    if (-not $asset) { throw ('No loader archive found in the latest release of {0}.' -f $slug) }

    $tmp = Join-Path ([System.IO.Path]::GetTempPath()) $asset.name
    $stage = Join-Path $p.RootDir '_chromeplus.tmp'
    if (Test-Path -LiteralPath $stage) { Remove-Item -LiteralPath $stage -Recurse -Force }
    New-Item -ItemType Directory -Path $stage -Force | Out-Null
    try {
        Invoke-WebRequest -Uri $asset.browser_download_url -OutFile $tmp -UseBasicParsing -TimeoutSec 300

        $unpacked = $false
        if ($asset.name -match '\.zip$') {
            try {
                Expand-Archive -LiteralPath $tmp -DestinationPath $stage -Force -ErrorAction Stop
                $unpacked = $true
            } catch { $unpacked = $false }
        }
        if (-not $unpacked) {
            $tool = Expand-BofArchive -Path $tmp -Destination $stage
            if (-not $tool) {
                throw ('Could not unpack {0}. Install 7-Zip, or copy version.dll manually into {1}.' -f $asset.name, $p.BinDir)
            }
            Write-Verbose ("[bof] unpacked with {0}" -f $tool)
        }

        $dlls = @(Get-ChildItem -LiteralPath $stage -Recurse -Filter 'version.dll' -File -ErrorAction SilentlyContinue)
        if (@($dlls).Count -eq 0) { throw 'The archive does not contain version.dll.' }
        # Prefer an x64 build when the archive carries several; the fork ships
        # one DLL at the root, so the first entry is correct there.
        $pick = @($dlls | Where-Object { $_.FullName -match 'x64' }) | Select-Object -First 1
        if (-not $pick) { $pick = $dlls[0] }

        if (-not (Test-Path -LiteralPath $p.BinDir)) { New-Item -ItemType Directory -Path $p.BinDir -Force | Out-Null }
        Copy-Item -LiteralPath $pick.FullName -Destination (Join-Path $p.BinDir 'version.dll') -Force
        # command_line carries what a BARE brave.exe needs, so double-clicking
        # the exe behaves like Brave.bat instead of opening an unconfigured
        # browser with the system profile.
        $loaderFlags = Get-BofFlags -RootDir $p.RootDir -ForLoader
        $null = New-BofChromePlusIni -RootDir $p.RootDir -CommandLine $loaderFlags
        return $rel.tag_name
    } finally {
        Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue
        Remove-Item -LiteralPath $stage -Recurse -Force -ErrorAction SilentlyContinue
    }
}

function Get-BofCookieDbVaultPath {
    param([string]$RootDir)
    return (Join-Path (Get-BofVaultDir -RootDir $RootDir) 'cookies')
}

function Save-BofCookieDbSnapshot {
    <#
      Per-machine copy of Network\Cookies. Only written when this machine's own
      key is the one in Local State - a DB that Brave encrypted on another PC
      must never become this machine's snapshot.
    #>
    param([string]$RootDir)

    $p = if ($RootDir) { Get-BofPath -RootDir $RootDir } else { Get-BofPathHere }
    if (-not (Test-Path -LiteralPath $p.CookieDb)) { return $null }

    $state = Read-BofJson -Path $p.LocalState
    $key = Get-BofProp -InputObject (Get-BofJsonPath -InputObject $state -Path 'os_crypt' -Default $null) -Name 'encrypted_key'
    if (-not $key) { return $null }
    $keyState = Test-BofCryptKeyDecryptable -Base64 ([string]$key)
    if ($keyState -eq 'NOT decryptable') { return $null }

    $info = Get-Item -LiteralPath $p.CookieDb
    $dir = Get-BofCookieDbVaultPath -RootDir $p.RootDir
    $file = Join-Path $dir 'Cookies'
    $meta = Join-Path $dir 'cookies.json'

    if (Test-Path -LiteralPath $file) {
        $old = Read-BofJson -Path $meta
        $oldBytes = 0
        if (Test-BofObject $old) { $oldBytes = [long](Get-BofProp -InputObject $old -Name 'bytes' -Default 0) }
        # keep the bigger/newer copy: never let a wiped DB replace the good one
        if ($oldBytes -ge $info.Length) { return $file }
    }

    if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    Copy-Item -LiteralPath $p.CookieDb -Destination $file -Force
    Write-BofJsonFile -Path $meta -Data ([pscustomobject]@{
        bytes    = $info.Length
        mtime    = $info.LastWriteTimeUtc.ToString('o')
        key_hash = (Get-BofStringHash ([string]$key))
        saved_at = (Get-Date).ToString('o')
    }) -Depth 5
    return $file
}

function Restore-BofCookieDbForMachine {
    <#
      'restored' / 'no-vault' / 'keep-current' / 'too-big'

      Restoring the key is not enough: Brave overwrites Network\Cookies on the
      other PC, so when we come back the DB holds that PC's cookies. If the key
      was foreign (i.e. we just restored ours) the file is foreign too, so put
      this machine's own DB back.
    #>
    param([string]$RootDir, [switch]$Force)

    $p = if ($RootDir) { Get-BofPath -RootDir $RootDir } else { Get-BofPathHere }
    $dir = Get-BofCookieDbVaultPath -RootDir $p.RootDir
    $file = Join-Path $dir 'Cookies'
    if (-not (Test-Path -LiteralPath $file)) { return 'no-vault' }

    $meta = Read-BofJson -Path (Join-Path $dir 'cookies.json')
    $maxMb = 200
    $savedBytes = (Get-Item -LiteralPath $file).Length
    if ($savedBytes -gt ($maxMb * 1MB)) { return 'too-big' }

    $currentBytes = 0
    if (Test-Path -LiteralPath $p.CookieDb) { $currentBytes = (Get-Item -LiteralPath $p.CookieDb).Length }

    if (-not $Force -and $currentBytes -ge $savedBytes -and $currentBytes -gt 0) {
        # The DB here is at least as complete as the snapshot: nothing to undo.
        return 'keep-current'
    }

    if ($currentBytes -gt 0) {
        $backup = "$($p.CookieDb).bof-backup"
        if (-not (Test-Path -LiteralPath $backup)) {
            Copy-Item -LiteralPath $p.CookieDb -Destination $backup -Force
        }
    }
    $netDir = Split-Path -Parent $p.CookieDb
    if (-not (Test-Path -LiteralPath $netDir)) { New-Item -ItemType Directory -Path $netDir -Force | Out-Null }
    Copy-Item -LiteralPath $file -Destination $p.CookieDb -Force
    return 'restored'
}

function Start-BofPostExitRepair {
    <#
      Spawns a hidden helper that waits for the browser session to end, then
      repairs and re-snapshots the extensions. This is what makes the extension
      vault automatic: whatever Brave drops during a session is back before the
      next start, and anything installed in that session is captured.

      -BrowserPid is the brave.exe the launcher just started. The helper watches
      THAT pid, so it ends when the user's browser ends - not when some
      unrelated brave_proxy happens to disappear, and not after a 12-hour
      deadline. Without it the helper could outlive its session and sit there
      holding the portable folder, which is exactly the reported symptom.

      One helper at a time: a stale one (crashed, or left over from a session
      that was force-killed) is reaped first, so they can never pile up.
    #>
    param([string]$RootDir, [int]$BrowserPid = 0)

    $p = if ($RootDir) { Get-BofPath -RootDir $RootDir } else { Get-BofPathHere }
    $d = Get-BofDefaults -RootDir $p.RootDir
    if (-not $d.KeepExtensionsAutoRepair) { return 'disabled' }

    # Never leave two helpers alive: they would both rewrite Preferences and
    # the vault at exit.
    if ((Get-BofWatchdogPid -RootDir $p.RootDir) -gt 0) {
        $null = Stop-BofWatchdog -RootDir $p.RootDir -Quiet
    }

    $bof = Join-Path $p.SrcDir 'bof.ps1'
    if (-not (Test-Path -LiteralPath $bof)) { return 'no-script' }

    $args = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-WindowStyle', 'Hidden',
              '-File', ('"{0}"' -f $bof), '-Action', 'postexit')
    if ($BrowserPid -gt 0) { $args += @('-BrowserPid', [string]$BrowserPid) }

    try {
        $proc = Start-Process -FilePath 'powershell.exe' -ArgumentList $args `
            -WindowStyle Hidden -PassThru -WorkingDirectory $p.RootDir
        if ($proc) {
            $utf8 = New-Object System.Text.UTF8Encoding($false)
            [System.IO.File]::WriteAllText((Join-Path $p.DataDir '.bof-watchdog.pid'), [string]$proc.Id, $utf8)
            return 'started'
        }
    } catch { }
    return 'failed'
}

function Wait-BofBrowserGone {
    <#
      Blocks until the browser session we started is gone.

      -BrowserPid, when given, is the brave.exe the launcher spawned: the wait
      then ends exactly when THAT process exits. Without it we fall back to
      "no process named brave/brave_proxy/chrome_proxy anywhere", which is the
      old behaviour and is why the helper could outlive its session:

        * a stray brave_proxy / crashpad handler still listed kept the loop
          alive, and
        * closing and reopening the browser meant "running" was true forever,

      either way leaving a hidden powershell.exe holding the folder. The
      timeout used to be 12 hours (43200s), so "forever" was literal. It is
      now bounded and, with a pid, normally ends within a second or two.

      Returns $true when the browser is gone, $false on timeout.
    #>
    param(
        [int]$TimeoutSec = 1800,
        [int]$PollMs = 1000,
        [int]$BrowserPid = 0
    )

    $deadline = (Get-Date).AddSeconds($TimeoutSec)
    while ((Get-Date) -lt $deadline) {
        if ($BrowserPid -gt 0) {
            $proc = Get-Process -Id $BrowserPid -ErrorAction SilentlyContinue
            if (-not $proc) { return $true }
        } elseif (-not (Test-BofRunning)) {
            return $true
        }
        Start-Sleep -Milliseconds $PollMs
    }
    return $false
}

function Get-BofWatchdogPid {
    <#
      The pid recorded in data\.bof-watchdog.pid, or 0. A pid file whose
      process is gone reads as 0, so a crashed helper never blocks the next one.
    #>
    param([string]$RootDir)

    $p = if ($RootDir) { Get-BofPath -RootDir $RootDir } else { Get-BofPathHere }
    $pidFile = Join-Path $p.DataDir '.bof-watchdog.pid'
    if (-not (Test-Path -LiteralPath $pidFile)) { return 0 }
    $value = 0
    try { $value = [int]((Get-Content -LiteralPath $pidFile -Raw).Trim()) } catch { $value = 0 }
    if ($value -le 0) { return 0 }
    if (-not (Get-Process -Id $value -ErrorAction SilentlyContinue)) { return 0 }
    return $value
}

function Stop-BofWatchdog {
    <#
      Ends a running helper early. Called before starting a new one (so two
      helpers can never fight over the vault) and at the end of a session, so
      the folder is released the moment the browser is gone instead of when a
      timeout expires.
    #>
    param([string]$RootDir, [switch]$Quiet)

    $p = if ($RootDir) { Get-BofPath -RootDir $RootDir } else { Get-BofPathHere }
    $existing = Get-BofWatchdogPid -RootDir $p.RootDir
    if ($existing -le 0) { return $false }

    try {
        Stop-Process -Id $existing -Force -ErrorAction Stop
        if (-not $Quiet) {
            Write-Host ('[~] Stopped the previous extension watcher (pid {0}).' -f $existing) -ForegroundColor DarkGray
        }
    } catch { }
    Remove-Item -LiteralPath (Join-Path $p.DataDir '.bof-watchdog.pid') -Force -ErrorAction SilentlyContinue
    return $true
}

function Get-BofExtensionState {
    param([string]$RootDir)

    $p = if ($RootDir) { Get-BofPath -RootDir $RootDir } else { Get-BofPathHere }
    $settings = Get-BofProfileExtensionSettings -RootDir $p.RootDir

    $registered = @()
    if (Test-BofObject $settings) {
        foreach ($prop in @($settings.PSObject.Properties)) { $registered += [string]$prop.Name }
    }

    $extRoot = Join-Path $p.ProfileDir 'Extensions'
    $onDisk = @()
    if (Test-Path -LiteralPath $extRoot) {
        foreach ($dir in @(Get-ChildItem -LiteralPath $extRoot -Directory -ErrorAction SilentlyContinue)) {
            $onDisk += $dir.Name
        }
    }

    $missingOnDisk = @($registered | Where-Object { $onDisk -notcontains $_ })

    return [pscustomobject]@{
        ExtensionsDir      = $extRoot
        OnDisk             = $onDisk
        OnDiskCount        = @($onDisk).Count
        RegisteredCount    = @($registered).Count
        RegisteredMissing  = $missingOnDisk
    }
}

function Get-BofExtensionSnapshotDir {
    param([string]$RootDir)
    return (Join-Path (Get-BofVaultDir -RootDir $RootDir) 'extensions')
}

function Get-BofPortableExtension {
    <#
      Every unpacked extension folder inside <root>\Extensions - i.e. the ones
      chrome-next-mini auto-loads through `extensions_dir`.

      A folder counts when it (or a direct child) holds a manifest.json: that
      tolerates both a flat layout
          Extensions\<name>\manifest.json
      and a versioned one
          Extensions\<name>\1.2.3\manifest.json
      which is how some hand-unpacked archives arrive.

      Returns the manifest-holding directory for each extension, the shape
      --load-extension wants. Empty array when the folder does not exist.
    #>
    param([string]$RootDir)

    $p = if ($RootDir) { Get-BofPath -RootDir $RootDir } else { Get-BofPathHere }
    $found = [System.Collections.Generic.List[string]]::new()
    if (Test-Path -LiteralPath $p.ExtDir) {
        foreach ($dir in @(Get-ChildItem -LiteralPath $p.ExtDir -Directory -ErrorAction SilentlyContinue)) {
            if (Test-Path -LiteralPath (Join-Path $dir.FullName 'manifest.json')) {
                $found.Add($dir.FullName)
                continue
            }
            $inner = @(Get-ChildItem -LiteralPath $dir.FullName -Directory -ErrorAction SilentlyContinue |
                       Where-Object { Test-Path -LiteralPath (Join-Path $_.FullName 'manifest.json') })
            if ($inner.Count -eq 1) { $found.Add($inner[0].FullName) }
        }
    }
    # Typed [object[]]: a genuine array, so an EMPTY result stays empty and a
    # one-element result is not unwrapped to a bare string. No unary comma here
    # - wrapping the array again would make @(...) at the call site see one
    # element (the array itself), i.e. "one extension found" when there is none.
    return [object[]]$found.ToArray()
}

function Get-BofLoadExtensionFlag {
    <#
      The --load-extension switch value: the portable Extensions\ folders plus
      anything the user listed in config\defaults.json -> ExtraLoadExtensions.

      Absolute paths on purpose. The loader resolves `extensions_dir` itself,
      but this fallback is also handed to a bare brave.exe through
      chrome++.ini -> command_line, where a relative path would be resolved
      against an unknown working directory.

      Returns '' when there is nothing to add.
    #>
    param([string]$RootDir)

    $p = if ($RootDir) { Get-BofPath -RootDir $RootDir } else { Get-BofPathHere }
    $d = Get-BofDefaults -RootDir $p.RootDir

    $paths = [System.Collections.Generic.List[string]]::new()
    if ($d.PortableExtensions -and $d.LoadSelectedExtensions) {
        foreach ($dir in @(Get-BofPortableExtension -RootDir $p.RootDir)) { $paths.Add($dir) }
    }
    foreach ($extra in @($d.ExtraLoadExtensions)) {
        if ([string]::IsNullOrWhiteSpace($extra)) { continue }
        $value = ([string]$extra).Trim().Trim('"')
        if (-not [System.IO.Path]::IsPathRooted($value)) {
            $value = Join-Path $p.RootDir $value
        }
        if (Test-Path -LiteralPath $value) { $paths.Add($value) }
    }

    if ($paths.Count -eq 0) { return '' }
    return ('--load-extension={0}' -f ($paths.ToArray() -join ','))
}

function Copy-BofExtensionFiles {
    <#
      Copies Extensions\<id> into the vault (never overwrites an existing copy,
      never copies an extension bigger than MaxExtensionMb). Returns how many
      directories were stored.
    #>
    param(
        [string]$RootDir,
        [string[]]$Ids
    )

    $p = if ($RootDir) { Get-BofPath -RootDir $RootDir } else { Get-BofPathHere }
    $d = Get-BofDefaults -RootDir $p.RootDir
    if (-not $d.KeepExtensionFiles) { return 0 }

    $srcRoot = Join-Path $p.ProfileDir 'Extensions'
    $dstRoot = Join-Path (Get-BofExtensionSnapshotDir -RootDir $p.RootDir) 'files'
    $copied = 0

    foreach ($id in @($Ids)) {
        if ([string]::IsNullOrWhiteSpace($id)) { continue }
        $src = Join-Path $srcRoot $id
        if (-not (Test-Path -LiteralPath $src)) { continue }
        $dst = Join-Path $dstRoot $id
        if (Test-Path -LiteralPath $dst) { continue }

        $bytes = 0
        $files = @(Get-ChildItem -LiteralPath $src -Recurse -File -ErrorAction SilentlyContinue)
        foreach ($f in $files) { $bytes += $f.Length }
        if ([int]$d.MaxExtensionMb -gt 0 -and $bytes -gt ([int]$d.MaxExtensionMb * 1MB)) { continue }

        $parent = Split-Path -Parent $dst
        if (-not (Test-Path -LiteralPath $parent)) { New-Item -ItemType Directory -Path $parent -Force | Out-Null }
        try {
            Copy-Item -LiteralPath $src -Destination $dst -Recurse -Force -ErrorAction Stop
            $copied++
        } catch { }
    }
    return $copied
}

function Restore-BofExtensionFiles {
    <#
      Puts Extensions\<id> back from the vault when Brave deleted it. Returns
      the ids that had to be restored.
    #>
    param(
        [string]$RootDir,
        [string[]]$Ids
    )

    $p = if ($RootDir) { Get-BofPath -RootDir $RootDir } else { Get-BofPathHere }
    $srcRoot = Join-Path (Get-BofExtensionSnapshotDir -RootDir $p.RootDir) 'files'
    $dstRoot = Join-Path $p.ProfileDir 'Extensions'
    $restored = @()

    foreach ($id in @($Ids)) {
        $src = Join-Path $srcRoot $id
        if (-not (Test-Path -LiteralPath $src)) { continue }
        $dst = Join-Path $dstRoot $id
        if (Test-Path -LiteralPath $dst) { continue }
        if (-not (Test-Path -LiteralPath $dstRoot)) { New-Item -ItemType Directory -Path $dstRoot -Force | Out-Null }
        try {
            Copy-Item -LiteralPath $src -Destination $dst -Recurse -Force -ErrorAction Stop
            $restored += $id
        } catch { }
    }
    return ,$restored
}

function Save-BofExtensionSnapshot {
    <#
      Per-machine copy of Preferences -> extensions.settings. Nothing is
      restored from it unless Brave wipes the registry while the extension
      directories are still on disk.
    #>
    param([string]$RootDir)

    $p = if ($RootDir) { Get-BofPath -RootDir $RootDir } else { Get-BofPathHere }
    $settings = Get-BofProfileExtensionSettings -RootDir $p.RootDir
    if (-not (Test-BofObject $settings)) { return $null }
    $count = @($settings.PSObject.Properties).Count
    if ($count -eq 0) { return $null }

    $dir = Get-BofVaultDir -RootDir $p.RootDir
    if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    $file = Join-Path $dir 'extensions.json'

    # Files first and unconditionally: Copy-BofExtensionFiles is add-only (it
    # skips what is already stored), so an unchanged pref count must not stop
    # them. IDM-style external modules lose the folder as well as the entry.
    $null = Copy-BofExtensionFiles -RootDir $p.RootDir -Ids @($settings.PSObject.Properties.Name)

    # Merge, never shrink: once Brave dropped half the registry, the snapshot on
    # that machine is the only way back - but a newly installed extension (IDM
    # module, ...) must still be added on top of what is already stored.
    $merged = [pscustomobject]@{}
    $storedCount = 0
    if (Test-Path -LiteralPath $file) {
        $old = Read-BofJson -Path $file
        $oldSettings = Get-BofProp -InputObject $old -Name 'settings'
        if (Test-BofObject $oldSettings) {
            foreach ($prop in @($oldSettings.PSObject.Properties)) {
                $null = Set-BofProp -InputObject $merged -Name $prop.Name -Value $prop.Value
            }
            $storedCount = @($oldSettings.PSObject.Properties).Count
        }
    }
    $added = 0
    foreach ($prop in @($settings.PSObject.Properties)) {
        if (Test-BofObject (Get-BofProp -InputObject $merged -Name $prop.Name)) { continue }
        $null = Set-BofProp -InputObject $merged -Name $prop.Name -Value $prop.Value
        $added++
    }

    if (-not (Test-Path -LiteralPath $file) -or $added -gt 0) {
        Write-BofJsonFile -Path $file -Data ([pscustomobject]@{
            count    = ($storedCount + $added)
            settings = $merged
            saved_at = (Get-Date).ToString('o')
        }) -Depth 60
    }
    return $file
}

function Update-BofExtensionLocations {
    <#
      Rewrites "externally installed" entries to INTERNAL (1) so Brave stops
      treating them as things an installer must keep declaring - that is what
      makes it delete the IDM module on a PC without IDM.

      Only the external flavours are touched: 2 = EXTERNAL_PREF, 3 =
      EXTERNAL_REGISTRY, 10 = EXTERNAL_COMPONENT, plus anything flagged
      from_webstore. UNPACKED (4), COMPONENT (5), COMMAND_LINE (8) and the two
      policy locations are left exactly as they are.
    #>
    param(
        [string]$RootDir,
        $Settings
    )

    $p = if ($RootDir) { Get-BofPath -RootDir $RootDir } else { Get-BofPathHere }
    $d = Get-BofDefaults -RootDir $p.RootDir
    if (-not $d.NormalizeRestoredExtensions) { return 0 }
    if (-not (Test-BofObject $Settings)) { return 0 }

    $changed = 0
    foreach ($prop in @($Settings.PSObject.Properties)) {
        $entry = $prop.Value
        if (-not (Test-BofObject $entry)) { continue }
        $location = Get-BofProp -InputObject $entry -Name 'location'
        $fromStore = Get-BofProp -InputObject $entry -Name 'from_webstore'
        $isExternal = ($null -ne $location -and @(2, 3, 10) -contains [int]$location) -or ($fromStore -eq $true)
        if (-not $isExternal) { continue }
        $null = Set-BofProp -InputObject $entry -Name 'location' -Value 1
        $null = Set-BofProp -InputObject $entry -Name 'from_webstore' -Value $false
        $changed++
    }
    return $changed
}

function Repair-BofExtensionRegistry {
    <#
      'no-snapshot' / 'no-profile' / 'ok' / 'normalized' / 'nothing-on-disk' /
      'healed' / 'healed+files'

      Two jobs, both needed to stop an externally installed module (IDM
      integration, ...) from vanishing:

      1. **normalise** live entries that still look externally installed
         (location 2/3/10 or from_webstore) to INTERNAL - otherwise Brave
         removes them at the next start even though nothing is missing yet;
      2. **restore** what is already gone: the folder from the vault first, then
         the registry entry (an entry without files is a dead entry Brave drops
         again).

      Runs from the launcher before every start, from the hidden post-exit
      helper, and on demand via `Brave.bat --fixext`.
    #>
    param([string]$RootDir)

    $p = if ($RootDir) { Get-BofPath -RootDir $RootDir } else { Get-BofPathHere }

    $prefs = Read-BofJson -Path $p.Preferences
    if (-not (Test-BofObject $prefs)) { return 'no-profile' }

    $extRoot = Join-Path $p.ProfileDir 'Extensions'
    $current = Get-BofJsonPath -InputObject $prefs -Path 'extensions.settings' -Default $null
    if (-not (Test-BofObject $current)) {
        $current = [pscustomobject]@{}
        $null = Set-BofJsonPath -InputObject $prefs -Path 'extensions.settings' -Value $current
    }

    # ---- 1. normalise what is there right now ----------------------------
    $normalizedCount = Update-BofExtensionLocations -RootDir $p.RootDir -Settings $current
    $wrote = $false
    if ($normalizedCount -gt 0) {
        $backup = "$($p.Preferences).bof-ext-backup"
        if (-not (Test-Path -LiteralPath $backup)) {
            Copy-Item -LiteralPath $p.Preferences -Destination $backup -Force
        }
        Write-BofJsonFile -Path $p.Preferences -Data $prefs -Depth 60
        $wrote = $true
    }

    # ---- 2. restore what Brave already dropped ---------------------------
    $file = Join-Path (Get-BofVaultDir -RootDir $p.RootDir) 'extensions.json'
    if (-not (Test-Path -LiteralPath $file)) {
        if ($normalizedCount -gt 0) { return 'normalized' }
        return 'no-snapshot'
    }

    $snap = Read-BofJson -Path $file
    $snapSettings = Get-BofProp -InputObject $snap -Name 'settings'
    if (-not (Test-BofObject $snapSettings)) {
        if ($normalizedCount -gt 0) { return 'normalized' }
        return 'no-snapshot'
    }

    $missingIds = @()
    foreach ($prop in @($snapSettings.PSObject.Properties)) {
        $id = [string]$prop.Name
        if (Test-BofObject (Get-BofProp -InputObject $current -Name $id)) { continue }
        $missingIds += $id
    }
    if (@($missingIds).Count -eq 0) {
        if ($normalizedCount -gt 0) { return 'normalized' }
        return 'ok'
    }

    $filesRestored = Restore-BofExtensionFiles -RootDir $p.RootDir -Ids $missingIds

    $restored = 0
    foreach ($id in $missingIds) {
        if (-not (Test-Path -LiteralPath (Join-Path $extRoot $id))) { continue }
        $entry = Get-BofProp -InputObject $snapSettings -Name $id
        if (Test-BofObject $entry) {
            $copy = [pscustomobject]@{}
            foreach ($prop in @($entry.PSObject.Properties)) {
                $null = Set-BofProp -InputObject $copy -Name $prop.Name -Value $prop.Value
            }
            $entry = $copy
        }
        $null = Set-BofProp -InputObject $current -Name $id -Value $entry
        $restored++
    }

    # A freshly added entry can itself be an external one: normalise again.
    $null = Update-BofExtensionLocations -RootDir $p.RootDir -Settings $current

    if ($restored -eq 0) {
        if (@($filesRestored).Count -gt 0) {
            Write-BofJsonFile -Path $p.Preferences -Data $prefs -Depth 60
            return 'nothing-on-disk'
        }
        if ($normalizedCount -gt 0 -and -not $wrote) {
            Write-BofJsonFile -Path $p.Preferences -Data $prefs -Depth 60
            return 'normalized'
        }
        if ($normalizedCount -gt 0) { return 'normalized' }
        return 'ok'
    }

    Write-BofJsonFile -Path $p.Preferences -Data $prefs -Depth 60
    if (@($filesRestored).Count -gt 0) { return 'healed+files' }
    return 'healed'
}

function Get-BofProfileExtensionSettings {
    <#
      Chromium keeps `extensions.settings` in SECURE PREFERENCES on Windows
      (chrome/browser/prefs/chrome_pref_service_factory.cc: kTrackedPrefs #5,
      ENFORCE_ON_LOAD in SegregatedPrefStore). Reading only `Preferences`, as
      earlier versions did, sees an empty registry on a real profile and lets
      Chromium delete protected pref values found in `Preferences` outside
      first run. Merge both files; Secure Preferences wins.
    #>
    param([string]$RootDir)

    $p = if ($RootDir) { Get-BofPath -RootDir $RootDir } else { Get-BofPathHere }
    $merged = [pscustomobject]@{}
    foreach ($file in @($p.Preferences, $p.SecurePreferences)) {
        if (-not (Test-Path -LiteralPath $file)) { continue }
        $doc = Read-BofJson -Path $file
        $settings = Get-BofJsonPath -InputObject $doc -Path 'extensions.settings' -Default $null
        if (-not (Test-BofObject $settings)) { continue }
        foreach ($prop in @($settings.PSObject.Properties)) {
            $null = Set-BofProp -InputObject $merged -Name $prop.Name -Value $prop.Value
        }
    }
    return $merged
}

function Invoke-BofAppBoundPolicy {
    <#
      'on' / 'disabled' / 'unsupported' / 'failed'

      Writes ApplicationBoundEncryptionEnabled=0 into the Brave policy key at
      launch (HKCU, plus HKLM when writable). Policies.bat does the same, but a
      user who only enables "allow all cookies" never ran it, so the guard was
      inert. This is best effort and never blocks the browser start.
    #>
    param([string]$RootDir)

    $p = if ($RootDir) { Get-BofPath -RootDir $RootDir } else { Get-BofPathHere }
    $d = Get-BofDefaults -RootDir $p.RootDir
    if (-not $d.DisableAppBoundEncryption) { return 'disabled' }
    $onWindows = if (Test-Path Variable:\IsWindows) { [bool]$IsWindows } else { $true }
    if (-not $onWindows) { return 'unsupported' }

    $policyPath = 'SOFTWARE' + [char]92 + 'Policies' + [char]92 + 'BraveSoftware' + [char]92 + 'Brave'
    $ok = $false
    foreach ($hive in @([Microsoft.Win32.RegistryHive]::CurrentUser, [Microsoft.Win32.RegistryHive]::LocalMachine)) {
        try {
            $base = [Microsoft.Win32.RegistryKey]::OpenBaseKey($hive, [Microsoft.Win32.RegistryView]::Default)
            try {
                $rk = $base.OpenSubKey($policyPath, $true)
                if ($null -eq $rk) { $rk = $base.CreateSubKey($policyPath, $true) }
                if ($null -eq $rk) { continue }
                try {
                    $rk.SetValue('ApplicationBoundEncryptionEnabled', 0, [Microsoft.Win32.RegistryValueKind]::DWord)
                    $ok = $true
                } finally { $rk.Close() }
            } finally { $base.Close() }
        } catch { }
    }
    return $(if ($ok) { 'on' } else { 'failed' })
}

function Copy-BofExtensionToPortableDir {
    <#
      Copies an installed extension's files flat into <root>\Extensions\<id>
      (manifest.json at the folder root, the shape extensions_dir expects).
      Reads both the versioned profile folder and the per-machine vault.
      Returns $true when a manifest.json now exists at the destination.
    #>
    param([string]$RootDir, [string]$Id)

    $p = if ($RootDir) { Get-BofPath -RootDir $RootDir } else { Get-BofPathHere }
    $dest = Join-Path $p.ExtDir $Id
    if (Test-Path -LiteralPath (Join-Path $dest 'manifest.json')) { return $true }

    $roots = @(
        (Join-Path (Join-Path $p.ProfileDir 'Extensions') $Id)
        (Join-Path (Join-Path (Get-BofExtensionSnapshotDir -RootDir $p.RootDir) 'files') $Id)
    )
    $src = $null
    foreach ($dir in $roots) {
        if (-not (Test-Path -LiteralPath $dir)) { continue }
        $versioned = @(Get-ChildItem -LiteralPath $dir -Directory -ErrorAction SilentlyContinue |
                       Where-Object { Test-Path -LiteralPath (Join-Path $_.FullName 'manifest.json') } |
                       Sort-Object Name -Descending | Select-Object -First 1)
        if ($versioned.Count -gt 0) { $src = $versioned[0].FullName; break }
        if (Test-Path -LiteralPath (Join-Path $dir 'manifest.json')) { $src = $dir; break }
    }
    if ($null -eq $src) { return $false }
    if (-not (Test-Path -LiteralPath $p.ExtDir)) { New-Item -ItemType Directory -Path $p.ExtDir -Force | Out-Null }
    try {
        Copy-Item -LiteralPath $src -Destination $dest -Recurse -Force -ErrorAction Stop
    } catch { return $false }
    return (Test-Path -LiteralPath (Join-Path $dest 'manifest.json'))
}

function Remove-BofExtensionPrefEntry {
    param($Settings, [string]$Id)

    if ($null -eq $Settings) { return $false }
    $prop = $Settings.PSObject.Properties[$Id]
    if ($null -eq $prop) { return $false }
    if ($Settings -is [System.Collections.IDictionary]) {
        return [bool]$Settings.Remove($Id)
    }
    $null = $Settings.PSObject.Properties.Remove($Id)
    return ($null -eq $Settings.PSObject.Properties[$Id])
}

function Sync-BofPortableExtensionAdoption {
    <#
      Returns the number of extensions adopted into <root>\Extensions.

      A self-installing module (IDM / Avast / Yandex) needs its files, a
      profile entry, and an external declaration on every PC. Healing the
      tracked `extensions.settings` entry does not work: it is ENFORCE_ON_LOAD
      in Secure Preferences, and adding/editing it without Chromium's HMAC
      (seed embedded in brave.exe) makes PrefHashFilter delete it on start.

      Adopting into <root>\Extensions instead is stable: chrome-next-mini's
      extensions_dir (or --load-extension) loads the folder with location
      COMMAND_LINE (8), which ExternalProviderImpl never uninstalls, and it
      travels with the portable folder to a PC without IDM.

      Removing the stale profile subkey is safe: a missing MAC for an absent
      value resets it to absent and leaves the other MACs intact. Pinning
      manifest.key keeps the extension ID identical after a folder move.
    #>
    param([string]$RootDir)

    $p = if ($RootDir) { Get-BofPath -RootDir $RootDir } else { Get-BofPathHere }
    $d = Get-BofDefaults -RootDir $p.RootDir
    if (-not $d.PortableExtensions) { return 0 }

    $live = Get-BofProfileExtensionSettings -RootDir $p.RootDir
    $vaultFile = Join-Path (Get-BofVaultDir -RootDir $p.RootDir) 'extensions.json'
    $snap = if (Test-Path -LiteralPath $vaultFile) { Read-BofJson -Path $vaultFile } else { $null }
    $snapSettings = Get-BofProp -InputObject $snap -Name 'settings'

    $candidates = [ordered]@{}
    foreach ($source in @($live, $snapSettings)) {
        if (-not (Test-BofObject $source)) { continue }
        foreach ($prop in @($source.PSObject.Properties)) {
            $id = [string]$prop.Name
            if ($id -notmatch '^[a-p]{32}$') { continue }
            $entry = $prop.Value
            if (-not (Test-BofObject $entry)) { continue }
            $location = Get-BofProp -InputObject $entry -Name 'location'
            $fromStore = Get-BofProp -InputObject $entry -Name 'from_webstore'
            $isExternal = ($null -ne $location -and @(2, 3, 10) -contains [int]$location) -or ($fromStore -eq $true)
            $inVault = Test-BofObject (Get-BofProp -InputObject $snapSettings -Name $id)
            $droppedFromProfile = $inVault -and -not (Test-BofObject (Get-BofProp -InputObject $live -Name $id))
            if (-not $isExternal -and -not $droppedFromProfile) { continue }
            if (-not $candidates.Contains($id)) { $candidates[$id] = $entry }
        }
    }
    if ($candidates.Count -eq 0) { return 0 }

    $adoptedIds = [System.Collections.Generic.List[string]]::new()
    foreach ($id in $candidates.Keys) {
        if (-not (Copy-BofExtensionToPortableDir -RootDir $p.RootDir -Id $id)) { continue }
        $entry = $candidates[$id]
        $manifestPath = Join-Path (Join-Path $p.ExtDir $id) 'manifest.json'
        $manifest = Read-BofJson -Path $manifestPath
        if (-not (Test-BofObject $manifest)) { continue }
        if (-not (Get-BofProp -InputObject $manifest -Name 'key')) {
            $key = Get-BofProp -InputObject (Get-BofProp -InputObject $entry -Name 'manifest') -Name 'key'
            if (-not $key) {
                foreach ($rootDir in @((Join-Path (Join-Path $p.ProfileDir 'Extensions') $id),
                                       (Join-Path (Join-Path (Get-BofExtensionSnapshotDir -RootDir $p.RootDir) 'files') $id))) {
                    if (-not (Test-Path -LiteralPath $rootDir)) { continue }
                    $origFile = @(Get-ChildItem -LiteralPath $rootDir -Filter 'manifest.json' -Recurse -File -ErrorAction SilentlyContinue | Select-Object -First 1)
                    if ($origFile.Count -eq 0) { continue }
                    $orig = Read-BofJson -Path $origFile[0].FullName
                    $key = Get-BofProp -InputObject $orig -Name 'key'
                    if ($key) { break }
                }
            }
            if ($key) {
                $null = Set-BofProp -InputObject $manifest -Name 'key' -Value ([string]$key)
                Write-BofJsonFile -Path $manifestPath -Data $manifest -Depth 30
            }
        }
        $adoptedIds.Add($id)
    }

    foreach ($file in @($p.SecurePreferences, $p.Preferences)) {
        if (-not (Test-Path -LiteralPath $file)) { continue }
        $doc = Read-BofJson -Path $file
        $settings = Get-BofJsonPath -InputObject $doc -Path 'extensions.settings' -Default $null
        if (-not (Test-BofObject $settings)) { continue }
        $changed = $false
        foreach ($id in $adoptedIds) {
            if (Remove-BofExtensionPrefEntry -Settings $settings -Id $id) { $changed = $true }
        }
        if ($changed) {
            $backup = "$file.bof-adopt-backup"
            if (-not (Test-Path -LiteralPath $backup)) { Copy-Item -LiteralPath $file -Destination $backup -Force }
            Write-BofJsonFile -Path $file -Data $doc -Depth 60
        }
    }
    return $adoptedIds.Count
}

function Get-BofExternalExtensionDeclaredCount {
    param([string]$RootDir)

    $p = if ($RootDir) { Get-BofPath -RootDir $RootDir } else { Get-BofPathHere }
    $onWindows = if (Test-Path Variable:\IsWindows) { [bool]$IsWindows } else { $true }
    if (-not $onWindows) { return 0 }
    $count = 0
    foreach ($keyPath in @((Get-BofExternalExtensionRegistryKey), (Get-BofExternalExtensionRegistryKeyBrave))) {
        foreach ($item in @(
            [pscustomobject]@{ Hive = [Microsoft.Win32.RegistryHive]::CurrentUser; View = [Microsoft.Win32.RegistryView]::Default },
            [pscustomobject]@{ Hive = [Microsoft.Win32.RegistryHive]::LocalMachine; View = [Microsoft.Win32.RegistryView]::Registry32 }
        )) {
            try {
                $base = [Microsoft.Win32.RegistryKey]::OpenBaseKey($item.Hive, $item.View)
                try {
                    $parent = $base.OpenSubKey($keyPath, $false)
                    if ($null -eq $parent) { continue }
                    try {
                        foreach ($name in @($parent.GetSubKeyNames())) {
                            $marker = $parent.OpenSubKey($name, $false)
                            if ($null -eq $marker) { continue }
                            try { if ($null -ne $marker.GetValue('bof_declared')) { $count++ } } finally { $marker.Close() }
                        }
                    } finally { $parent.Close() }
                } finally { $base.Close() }
            } catch { }
        }
    }
    return $count
}

function Get-BofExternalExtensionRegistryKey {
    <#
      The ONLY place a .json drop folder does not work: on Windows the folder
      loader is compiled out.

        chrome/browser/extensions/external_provider_impl.cc:
          #if BUILDFLAG(IS_WIN)
            ... new ExternalRegistryLoader ...            <- registry only
          #else
            ... ExternalPrefLoader(DIR_EXTERNAL_EXTENSIONS, ...)
          #endif

      So a file under bin\extensions (what DIR_EXTERNAL_EXTENSIONS resolves to
      on Windows) is never read - the registry is. The value name is the
      extension id and the data is the update URL:

        <hive>\<key>\<id>  =  https://clients2.google.com/service/update2/crx

      And the key is still GOOGLE's, not Brave's: external_registry_loader_win.cc
      hard-codes `Software\Google\Chrome\Extensions`, and rebranding it to
      `Software\BraveSoftware\Brave\Extensions` is still an open Brave issue
      (brave/brave-browser#37939, "On Deck", no PR). Both spellings are written
      so it keeps working whichever way that lands - and so does a real IDM /
      Avast install, which writes the same key.

      Note WOW6432Node: Brave's update channel reads the 32-bit view
      (KEY_WOW64_32KEY in the loader, which the issue's repro confirms), so a
      64-bit process must write it explicitly.
    #>
    param()
    return 'SOFTWARE\Google\Chrome\Extensions'
}

function Get-BofExternalExtensionRegistryKeyBrave {
    <#
      The rebranded key from brave/brave-browser#37939. Written as well as the
      Google one so the declaration survives either behaviour.
    #>
    param()
    return 'SOFTWARE\BraveSoftware\Brave\Extensions'
}

function Sync-BofExternalExtensionDeclarations {
    <#
      'disabled' / 'ok' / 'written' / 'cleaned' / 'unsupported'

      An extension that installs ITSELF (IDM integration, Avast, Yandex) is not
      just a folder and a pref entry. On every start Chromium asks an
      ExternalProvider whether each non-webstore extension is still declared by
      something outside the profile, and uninstalls it (folder AND entry, no
      reset popup) when nothing does. The vendor's declaration cannot travel
      with a portable folder, so we write one.

      On Windows that has to be the REGISTRY, not a file: the folder provider is
      compiled out under BUILDFLAG(IS_WIN) - see
      Get-BofExternalExtensionRegistryKey for the source reference and why the
      key is Google's. An earlier version of this function wrote
      <root>\External Extensions\<id>.json, which is the macOS spelling and is
      never read on Windows: the declarations existed and did nothing.

      Only ids this launcher wrote are ever removed, so a real vendor install
      (which writes the same key) is left alone.
    #>
    param([string]$RootDir, [switch]$WhatIf)

    $p = if ($RootDir) { Get-BofPath -RootDir $RootDir } else { Get-BofPathHere }
    $d = Get-BofDefaults -RootDir $p.RootDir
    if (-not $d.ExternalExtensionDeclarations) { return 'disabled' }
    # Windows PowerShell 5.1 has no $IsWindows and no ?? operator: test for the
    # variable and treat "absent" as Windows, exactly like $script:BofOnWindows.
    $onWindows = if (Test-Path Variable:\IsWindows) { [bool]$IsWindows } else { $true }
    if (-not $onWindows) {
        # Linux/macOS use the JSON folders instead; nothing to do here.
        return 'unsupported'
    }
    if (-not (Get-Command New-Item -ErrorAction SilentlyContinue)) { return 'unsupported' }
    if (-not (Test-Path -LiteralPath 'HKLM:\')) { return 'unsupported' }

    # Which ids should be declared? The vault is the source of truth: it holds
    # the extensions this machine has actually seen, including the ones Brave
    # dropped during a session.
    $vaultFile = Join-Path (Get-BofVaultDir -RootDir $p.RootDir) 'extensions.json'
    $wanted = [ordered]@{}
    if (Test-Path -LiteralPath $vaultFile) {
        $snap = Read-BofJson -Path $vaultFile
        $settings = Get-BofProp -InputObject $snap -Name 'settings'
        if (Test-BofObject $settings) {
            foreach ($prop in @($settings.PSObject.Properties)) {
                $id = [string]$prop.Name
                if ([string]::IsNullOrWhiteSpace($id)) { continue }
                $entry = $prop.Value
                $location = Get-BofProp -InputObject $entry -Name 'location'
                # Only the self-installing flavours need a declaration: an
                # internal (location 1) entry already survives on its own.
                if ($null -eq $location -or [int]$location -eq 1) { continue }
                $url = [string](Get-BofProp -InputObject $entry -Name 'update_url')
                if ([string]::IsNullOrWhiteSpace($url)) {
                    $url = 'https://clients2.google.com/service/update2/crx'
                }
                $wanted[$id] = $url
            }
        }
    }

    # external_registry_loader_win.cc opens HKLM with KEY_WOW64_32KEY (the
    # WOW6432Node view on 64-bit Windows) and HKCU with the native view.
    # Writing HKLM through the plain 64-bit PowerShell provider put our
    # declaration where Chromium never reads it.
    $targets = [System.Collections.Generic.List[object]]::new()
    foreach ($keyPath in @((Get-BofExternalExtensionRegistryKey), (Get-BofExternalExtensionRegistryKeyBrave))) {
        $targets.Add([pscustomobject]@{
            Hive = [Microsoft.Win32.RegistryHive]::CurrentUser
            View = [Microsoft.Win32.RegistryView]::Default
            Path = $keyPath
        })
        $targets.Add([pscustomobject]@{
            Hive = [Microsoft.Win32.RegistryHive]::LocalMachine
            View = [Microsoft.Win32.RegistryView]::Registry32
            Path = $keyPath
        })
    }
    if ($WhatIf) { return 'ok' }
    $changed = 0

    foreach ($t in $targets) {
        try { $base = [Microsoft.Win32.RegistryKey]::OpenBaseKey($t.Hive, $t.View) } catch { continue }
        if ($null -eq $base) { continue }
        try {
            $parent = $base.OpenSubKey($t.Path, $true)
            if ($null -eq $parent) { $parent = $base.CreateSubKey($t.Path, $true) }
            if ($null -eq $parent) { continue }
            try {
                foreach ($name in @($parent.GetSubKeyNames())) {
                    if ($wanted.Contains($name)) { continue }
                    $marker = $parent.OpenSubKey($name, $true)
                    if ($null -eq $marker) { continue }
                    try {
                        if ($null -ne $marker.GetValue('bof_declared')) {
                            $parent.DeleteSubKeyTree($name, $false)
                            $changed++
                        }
                    } catch { } finally { $marker.Close() }
                }
                foreach ($id in $wanted.Keys) {
                    $marker = $parent.OpenSubKey($id, $true)
                    if ($null -ne $marker -and $null -ne $marker.GetValue('update_url')) {
                        # A real vendor install already declared it - do not touch.
                        $marker.Close()
                        continue
                    }
                    if ($null -eq $marker) { $marker = $parent.CreateSubKey($id, $true) }
                    if ($null -eq $marker) { continue }
                    try {
                        $marker.SetValue('update_url', [string]$wanted[$id], [Microsoft.Win32.RegistryValueKind]::String)
                        $marker.SetValue('bof_declared', '1', [Microsoft.Win32.RegistryValueKind]::String)
                        $changed++
                    } catch { } finally { $marker.Close() }
                }
            } finally { $parent.Close() }
        } catch { } finally { $base.Close() }
    }

    if ($changed -eq 0) { return 'ok' }
    return 'written'
}


function Invoke-BofTamperTrackedPrefs {
    <#
      Lab action: reproduce the "Brave reset these settings" popup on demand.

      It edits the tracked prefs of a closed profile exactly the way a foreign
      program would, so Chromium's MAC check fails on the next start, resets
      them and lists them in the dialog. Original Preferences is kept as
      Preferences.bof-tamper-backup; -Restore puts it back.
    #>
    param(
        [string]$RootDir,
        [switch]$Restore
    )

    $p = if ($RootDir) { Get-BofPath -RootDir $RootDir } else { Get-BofPathHere }
    $backup = "$($p.Preferences).bof-tamper-backup"

    if ($Restore) {
        if (-not (Test-Path -LiteralPath $backup)) {
            throw ('Nothing to restore: {0} does not exist.' -f $backup)
        }
        if (Test-BofRunning) { Stop-BofBrowser | Out-Null }
        Copy-Item -LiteralPath $backup -Destination $p.Preferences -Force
        return 'restored'
    }

    if (-not (Test-Path -LiteralPath $p.Preferences)) {
        throw ('No profile yet: {0} is missing. Run Brave.bat once first.' -f $p.Preferences)
    }
    if (Test-BofRunning) { Stop-BofBrowser | Out-Null }

    Copy-Item -LiteralPath $p.Preferences -Destination $backup -Force

    $prefs = Read-BofJson -Path $p.Preferences
    if (-not (Test-BofObject $prefs)) { throw 'Preferences is not a JSON object.' }

    $touched = @()

    # 1) home button: flip it
    $current = Get-BofJsonPath -InputObject $prefs -Path 'browser.show_home_button' -Default $false
    $null = Set-BofJsonPath -InputObject $prefs -Path 'browser.show_home_button' -Value (-not [bool]$current)
    $touched += 'browser.show_home_button'

    # 2) homepage: point it somewhere else
    $null = Set-BofJsonPath -InputObject $prefs -Path 'homepage' -Value 'https://bof-tamper.invalid/'
    $touched += 'homepage'

    # 3) pinned tabs: append one entry when the key really is a list
    $pinned = Get-BofJsonPath -InputObject $prefs -Path 'pinned_tabs' -Default $null
    if ($pinned -is [System.Array]) {
        $list = @($pinned) + @('https://bof-tamper.invalid/pinned')
        $null = Set-BofJsonPath -InputObject $prefs -Path 'pinned_tabs' -Value ([object[]]$list)
        $touched += 'pinned_tabs'
    }

    Write-BofJsonFile -Path $p.Preferences -Data $prefs -Depth 60
    return ($touched -join ', ')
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
    # Root launcher plus the maintenance .bat files (tools\). Scanning
    # common.ps1 itself would match the flag inside its own comment.
    $targets = @(Join-Path $p.RootDir 'Brave.bat')
    foreach ($n in @('install.bat', 'CheckUpdate.bat', 'FixShields.bat', 'Policies.bat', 'MakeDefault.bat')) {
        $targets += (Join-Path (Join-Path $p.RootDir 'tools') $n)
    }
    $hits = @()
    foreach ($f in $targets) {
        if (Test-Path -LiteralPath $f) {
            if ((Get-Content -LiteralPath $f -Raw) -match '--disable-component-update') { $hits += (Split-Path $f -Leaf) }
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
      Brave.bat print a red error and return 1 *after* the browser had
      already started. Ask through here instead of using $LASTEXITCODE raw.
    #>
    param([int]$Default = 0)

    $value = Get-Variable -Name LASTEXITCODE -ValueOnly -ErrorAction SilentlyContinue
    if ($null -eq $value) { return $Default }
    return [int]$value
}

Write-Verbose ("[bof] common loaded from {0}" -f $PSCommandPath)
