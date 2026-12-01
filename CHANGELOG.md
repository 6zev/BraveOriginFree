# Changelog

All notable changes to this project will be documented here.

## [Unreleased]

### Fixed
- **Launcher crash: `The property 'show_home_button' cannot be found on this object.`** (seen on v1.102.49)
  `src\common.ps1` runs under `Set-StrictMode -Version 2.0`, which turns every read of a property that does not exist yet into a terminating error — and `data\Local State` only gains `browser\show_home_button` once the browser has run. So the *second* launch through `Launcher.bat` / `Launch.bat` died inside `Set-BofProfileSeed` **before `brave.exe` started**, and in `-Quiet` mode it looked like "the launcher does nothing".
  - New `Get-BofProp` / `Set-BofProp` / `Test-BofObject` helpers in `src\common.ps1`; every Local State read (`brave.origin.purchase_validated`, `browser.show_home_button`, `skus.state.67`, `protocol_handler`) goes through them. Missing key = "not set yet", never an exception.
  - Same class fixed in `src\bypass.ps1`: `-Status` no longer walks `$state.brave.origin.purchase_validated` directly, and its foreign-profile merge now calls the shared `Set-BofActivationOnState` instead of keeping a second copy of the activation logic.
  - `$LASTEXITCODE` is now read through `Get-BofExitCode`: the variable is only set after a native command, so `Launcher.bat` ended with `The variable '$LASTEXITCODE' cannot be retrieved…` and exit code 1 *after* the browser had already started.
  - Launch is fail-soft: a seeding error prints a warning (or stays silent in `-Quiet`) and the browser still starts.
  - A `data\Local State` that is not a JSON object (truncated write, top-level array) is re-seeded with the known-good payload instead of being merged into.
- **"Brave reset these settings" (DSE / Extension(s) / Pinned tabs / Show home button)** on portable installs that moved to another drive, USB stick or PC.
  - `src/common.ps1` records a fingerprint of the folder path in `data\.bof-path`; a changed path re-seeds `data\master_preferences` and drops the `First Run` marker before the browser starts.
  - New `Policies.bat` / `src/policies.ps1` writes registry policy (`HKLM` or `HKCU`, `...\Policies\BraveSoftware\Brave`) for `DefaultSearchProvider*`, `HomepageLocation`, `HomepageIsNewTabPage`, `ShowHomeButton`, `RestoreOnStartupURLs`, `ExtensionInstallForcelist`. Policy values are authoritative, so Brave cannot "reset" them.
  - Launcher no longer fights the OS over the default browser (`--no-protocol-handler-intent`, `make_chrome_default = false` in `master_preferences`), which Brave also treated as an outside change.
- `_config.yml` had a broken `description` line (`Windows ??? Free`).

### Changed
- **Merged `run.bat` + `Launch.bat` into `Launcher.bat`.** Both old files are now 3-line forwarding shims (existing desktop shortcuts keep working). The two launchers had drifted: `Launch.bat` passed a different `--disable-features` list than `run.bat`, which alone could make the profile look "changed from outside".
- **All paths are relative.** No script builds a path by hand any more: `src/common.ps1` resolves `RootDir / BinDir / DataDir / ProfileDir / LocalState` and everything else dot-sources it. `install.ps1` is new and replaces the 150-line `install.bat`; `update.ps1`, `fix-shields.ps1`, `make-default.ps1` and `bypass.ps1` were reworked the same way.
- Update no longer writes refreshed files by guessing names: `src/update.ps1` owns one `$PACKAGE_FILES` / `$PACKAGE_DIRS` list and verifies the package contains `Launcher.bat`, `src\common.ps1`, `src\bof.ps1` and `config\defaults.json`.
- `make-default.ps1` registers `Launcher.bat` as the open command instead of `brave.exe --user-data-dir=...`, so every launch goes through the single flag set.
- Configuration moved to `config/defaults.json` (search engine, homepage, home button, pinned tabs, forced extensions, extra flags); `config/policies.json` is now a generated reference copy of the applied policy.
- Writes to `Local State` / `master_preferences` are BOM-free and atomic (temp file + move) instead of `Out-File` with a BOM.

### Added
- `Launcher.bat --status`: one screen with paths, version, activation, reset-guard path state, Shields cache, active policies.
- `tools/verify-ps1.ps1`: parse-checks every `.ps1` in the repo without executing it.
- `tools/test-strictmode.ps1`: runs `Set-BofProfileSeed` against 11 real Local State shapes (missing key, empty object, `brave` without `origin`, `origin` without `purchase_validated`, `skus` without `state`, corrupted sku credential, non-object `browser`, truncated JSON, top-level array, no file at all) and fails if any of them throws or ends up not activated. The release workflow runs it before packaging.
- `install.ps1 -Repair` to re-apply activation + guard on an existing install.

## [1.0.0] - 2024
### Added
- Initial release
- Auto-install script
- Bypass mechanism
- Update checker
