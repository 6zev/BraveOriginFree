<#
  Regression test for the StrictMode 2.0 crash class.

  What it protects against (real report, v1.102.49):

      E:\Portable\BraveOriginFree-v1.102.49_2> Launch.bat
      E:\...\src\bof.ps1 : The property 'show_home_button' cannot be found on
      this object.

  src\common.ps1 runs under Set-StrictMode -Version 2.0, which turns ANY read
  of a property that does not exist yet into a terminating error. Local State
  and Preferences are written by Brave with a variable key set, so "the key is
  missing" is the normal case - and a direct $obj.a.b.c read therefore kills
  the launcher silently (Brave.bat runs bof.ps1 with -Quiet, so the browser
  simply never starts).

  Every fixture below is a Local State shape Brave can actually leave behind.
  Each one must survive Set-BofProfileSeed -RootDir <temp> with no error and
  end up activated.

  Windows PowerShell 5.1 or PowerShell 7, Windows or Linux:

      powershell -NoProfile -File tools\test-strictmode.ps1
#>

param([switch]$Verbose2)

$ErrorActionPreference = 'Stop'

$repoRoot = Split-Path -Parent $PSScriptRoot
. (Join-Path $repoRoot 'src\common.ps1')

# --- fixtures ---------------------------------------------------------------
$fixtures = @(
    @{ Name = 'browser without show_home_button (the reported crash)'
       State = '{"browser":{"homepage":"https://search.brave.com/"},"profile":{"exit_type":"Normal"}}'
       Keeps = @('browser','profile'); BrowserHomeButton = $true }

    @{ Name = 'no Local State at all';       State = $null }
    @{ Name = 'empty object';                State = '{}' }
    @{ Name = 'brave without origin';        State = '{"brave":{"other":1},"browser":{}}'; Keeps = @('brave','browser'); BrowserHomeButton = $true }
    @{ Name = 'origin without purchase';     State = '{"brave":{"origin":{}}}' }
    @{ Name = 'skus without state';          State = '{"skus":{}}' }
    @{ Name = 'sku credential corrupted';    State = '{"skus":{"state":{"67":"garbage"}}}' }
    @{ Name = 'browser is not an object';    State = '{"browser":"oops"}' }
    @{ Name = 'Local State is truncated';    State = '{"brave":{"ori' }
    @{ Name = 'top-level array';             State = '[]' }
    @{ Name = 'show_home_button already set'; State = '{"browser":{"show_home_button":true}}'; BrowserHomeButton = $true }
)

# config\defaults.json shapes that must not kill the launcher. An EMPTY json
# object parses to a PSCustomObject with no properties, and reading
# $d.PSObject.Properties.Name then throws
#   "The property 'Name' cannot be found on this object."
# which is the same StrictMode 2.0 class as the Local State crash this file
# exists for - only it is triggered by a config file being empty, not wrong.
$configFixtures = @('{}', '{"ResetGuard":true}', '{"WholeConfigIsIgnored":1}', 'null', '[]', '{"ResetGuard":false}')

$fail = 0
$pass = 0
$tmpRoot = Join-Path ([System.IO.Path]::GetTempPath()) ('bof-strict-' + [guid]::NewGuid().ToString('n').Substring(0, 8))

function Write-Result($ok, $message) {
    if ($ok) {
        Write-Host ("[O] {0}" -f $message) -ForegroundColor Green
    } else {
        Write-Host ("[x] {0}" -f $message) -ForegroundColor Red
    }
}

try {
    foreach ($fx in $fixtures) {
        $root = Join-Path $tmpRoot ([guid]::NewGuid().ToString('n').Substring(0, 6))
        $data = Join-Path $root 'data'
        New-Item -ItemType Directory -Path $data -Force | Out-Null
        $localState = Join-Path $data 'Local State'
        if ($null -ne $fx.State) {
            [System.IO.File]::WriteAllText($localState, $fx.State, (New-Object System.Text.UTF8Encoding($false)))
        }

        $ok = $true
        $detail = ''

        try {
            $null = Set-BofProfileSeed -RootDir $root -Quiet
        } catch {
            $ok = $false
            $detail = $_.Exception.Message
        }

        if ($ok) {
            $state = Read-BofJson -Path $localState
            if (-not (Test-BofObject $state)) {
                $ok = $false; $detail = 'Local State was not rewritten to a JSON object'
            } else {
                $origin = Get-BofProp -InputObject (Get-BofProp -InputObject $state -Name 'brave') -Name 'origin'
                if ((Get-BofProp -InputObject $origin -Name 'purchase_validated') -ne $true) {
                    $ok = $false; $detail = 'purchase_validated is not true'
                }
                $skuState = Get-BofProp -InputObject (Get-BofProp -InputObject $state -Name 'skus') -Name 'state'
                if ($ok -and (Get-BofProp -InputObject $skuState -Name '67') -ne $script:BofSkuCredential) {
                    $ok = $false; $detail = 'sku credential 67 was not written'
                }

                # Pre-existing keys must survive the merge.
                # ($fx['Keeps'], not $fx.Keeps: StrictMode 2.0 throws for a
                #  missing *hashtable key* too - the very bug under test.)
                if ($ok -and $fx.ContainsKey('Keeps')) {
                    foreach ($keep in @($fx['Keeps'])) {
                        if ($ok -and $null -eq $keep) { continue }
                        if ($ok -and -not (Test-BofObject (Get-BofProp -InputObject $state -Name $keep))) {
                            $ok = $false; $detail = ("key '{0}' was dropped" -f $keep)
                        }
                    }
                }

                # show_home_button must be created when browser{} is there.
                if ($ok -and $fx.ContainsKey('BrowserHomeButton')) {
                    $browser = Get-BofProp -InputObject $state -Name 'browser'
                    if (-not (Test-BofObject $browser)) {
                        $ok = $false; $detail = 'browser object disappeared'
                    } elseif ((Get-BofProp -InputObject $browser -Name 'show_home_button') -ne $fx.BrowserHomeButton) {
                        $ok = $false; $detail = 'show_home_button was not created/normalised'
                    }
                }
            }
        }

        # Activation must also READ back correctly (that is the status path).
        if ($ok) {
            if ((Get-BofActivationStatus -RootDir $root) -ne 'activated') {
                $ok = $false; $detail = 'Get-BofActivationStatus did not report activated'
            }
        }

        if ($ok) {
            $pass++
        } else {
            $fail++
            Write-Result $false ("{0} -> {1}" -f $fx.Name, $detail)
        }
        if ($Verbose2 -and $ok) { Write-Result $true $fx.Name }
    }

    # --- config\defaults.json shapes --------------------------------------
    foreach ($cfgText in $configFixtures) {
        $root = Join-Path $tmpRoot ([guid]::NewGuid().ToString('n').Substring(0, 6))
        $cfgDir = Join-Path $root 'config'
        New-Item -ItemType Directory -Path $cfgDir -Force | Out-Null
        [System.IO.File]::WriteAllText((Join-Path $cfgDir 'defaults.json'), $cfgText,
            (New-Object System.Text.UTF8Encoding($false)))

        $ok = $true
        $detail = ''
        try {
            $d = Get-BofDefaults -RootDir $root
            # The built-in defaults must survive an empty/partial file.
            if ($d.PortableExtensions -ne $true -or [string]::IsNullOrEmpty($d.ChromePlusRepo)) {
                $ok = $false; $detail = 'built-in defaults were lost'
            }
        } catch {
            $ok = $false; $detail = $_.Exception.Message
        }

        if ($ok) { $pass++ } else {
            $fail++
            Write-Result $false ("config '{0}' -> {1}" -f $cfgText, $detail)
        }
    }
} finally {
    Remove-Item -LiteralPath $tmpRoot -Recurse -Force -ErrorAction SilentlyContinue
}

Write-Host ''
Write-Host ("StrictMode fixtures: {0} passed, {1} failed." -f $pass, $fail) -ForegroundColor Cyan
exit $(if ($fail -gt 0) { 1 } else { 0 })
