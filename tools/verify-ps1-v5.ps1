<#
  Dev check - parse every .ps1 in the repo with WINDOWS POWERSHELL 5.1, the
  engine Brave.bat actually invokes ("powershell", not "pwsh").

  Why this exists: tools\verify-ps1.ps1 runs under whatever host launched it,
  and CI runs it under pwsh (PS7). PS7 accepts syntax that PS 5.1 cannot even
  PARSE - the ?? / ?. operators, ternary ?: - so a script can be green in CI
  and still kill every user whose launcher resolves to powershell.exe. That is
  exactly how common.ps1 line 2236 shipped a hard parse error:

      Unexpected token '??' in expression or statement.

  A PS 5.1 parse failure in common.ps1 is fatal at dot-source time, so bof.ps1
  never runs: no browser, no diagnostics, nothing.

  This gate must be launched from Windows PowerShell 5.1. From pwsh it cannot
  see the 5.1 grammar, so it re-launches itself under powershell.exe. If 5.1 is
  genuinely unavailable (non-Windows dev box, PS7-only CI) it reports SKIPPED
  and exits 0 - it never pretends to have checked.

      powershell -NoProfile -File tools\verify-ps1-v5.ps1     (PS 5.1, real check)
      pwsh        -NoProfile -File tools\verify-ps1-v5.ps1    (delegates to 5.1)
#>
param([switch]$Quiet)

$ErrorActionPreference = 'Stop'

# --- ensure we are running on 5.1, otherwise hand off to powershell.exe -------
$edition = $PSVersionTable.PSEdition
$isV5 = ($edition -eq 'Desktop') -or ($PSVersionTable.PSVersion.Major -le 5)

if (-not $isV5) {
    $ps51 = Get-Command powershell.exe -ErrorAction SilentlyContinue
    if (-not $ps51) {
        Write-Host '[!] Windows PowerShell 5.1 not found - SKIPPED (nothing verified).' -ForegroundColor Yellow
        Write-Host '    Run this gate on Windows (or via the windows-latest CI job).' -ForegroundColor Yellow
        exit 0
    }
    Write-Host ("Running under PowerShell {0} ({1}); re-launching under 5.1..." -f $PSVersionTable.PSVersion, $edition) -ForegroundColor DarkGray
    # No embedded quotes: & with an argument array passes each element verbatim,
    # and quoting here made 5.1 see a literal '"' in the path and fail with
    # "Illegal characters in path" - a silent pass, which is the exact trap this
    # gate exists to prevent. Fail loudly if the child cannot be started.
    $argv = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $PSCommandPath)
    if ($Quiet) { $argv += '-Quiet' }
    & $ps51.Source @argv
    $rc = $LASTEXITCODE
    if ($null -eq $rc) {
        throw 'Failed to re-launch under Windows PowerShell 5.1 - nothing was verified.'
    }
    exit $rc
}

# --- we are on 5.1: this is the real check ------------------------------------
$root = Split-Path -Parent $PSScriptRoot
$failed = 0
$checked = 0

# PS7-only syntax that 5.1's tokenizer chokes on. The parser below is the real
# gate; these give a clearer message than "Unexpected token".
$ps7Patterns = @(
    @{ Name = 'null-coalescing assignment  ??='; Rx = '\?\?=' }
    @{ Name = 'null-coalescing operator       ??'; Rx = '\?\?' }
    @{ Name = 'null-conditional access        ?.'; Rx = '\?\.[A-Za-z_(\[]' }
    @{ Name = 'ternary conditional            ? :'; Rx = '[^?]\?[^?.:]*[^?:]\s:\s' }
)

foreach ($f in @(Get-ChildItem -LiteralPath $root -Recurse -Filter *.ps1 -File)) {
    $checked++

    # 1) real 5.1 parse - the authoritative result
    $tokens = $null; $errors = $null
    [System.Management.Automation.Language.Parser]::ParseFile($f.FullName, [ref]$tokens, [ref]$errors) | Out-Null

    if ($errors -and $errors.Count -gt 0) {
        $failed++
        Write-Host ("[x] {0}" -f $f.FullName.Replace($root, '.')) -ForegroundColor Red
        foreach ($e in $errors) {
            Write-Host ("      {0}:{1}  {2}" -f $e.Extent.StartLineNumber, $e.Extent.StartColumnNumber, $e.Message) -ForegroundColor Red
        }
        Write-Host '      ^ this script cannot run on Windows PowerShell 5.1' -ForegroundColor DarkRed
        continue
    }

    # 2) extra hint for known PS7-only operators, in case the parser recovered.
    # Strip comments and single/double-quoted strings first, or the operator
    # names in explanatory comments (e.g. "has no ?? operator") trip the gate.
    $line = 0
    foreach ($raw in @(Get-Content -LiteralPath $f.FullName)) {
        $line++
        $code = $raw -replace '<#.*?#>', ' ' -replace '#.*$', ''
        $code = $code -replace "'[^']*'", "''" -replace '"[^"]*"', '""'
        foreach ($p in $ps7Patterns) {
            if ($code -match $p.Rx) {
                $failed++
                Write-Host ("[x] {0}:{1}  {2} - not available in PowerShell 5.1" -f `
                    $f.FullName.Replace($root, '.'), $line, $p.Name) -ForegroundColor Red
                Write-Host ("      {0}" -f $code.Trim()) -ForegroundColor DarkRed
                break
            }
        }
    }
    if (-not $Quiet) {
        Write-Host ("[O] {0}" -f $f.FullName.Replace($root, '.')) -ForegroundColor Green
    }
}

Write-Host ''
Write-Host ("PS 5.1 parse: {0} file(s), {1} with errors." -f $checked, $failed) -ForegroundColor Cyan
exit $(if ($failed -gt 0) { 1 } else { 0 })
