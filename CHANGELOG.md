# Changelog

All notable changes to this project will be documented here.

## [Unreleased]

### Added
- **The release package is activated out of the box - bare `bin\brave.exe` works.** CI now runs the launcher's own seed inside the staged folder (so `data\master_preferences` ships pre-generated, with the runner fingerprints removed) and stages Chrome++ with `chrome++.ini`'s `command_line` filled from the new `Get-BofFlags -ForLoader` form. Double-clicking the exe therefore opens an activated Brave Origin on the packaged `data\` profile with the same switches as `Launcher.bat`; `install.bat` is only needed for the shortcut. The package sanity check now also requires `bin\version.dll`, `bin\chrome++.ini` and `data\master_preferences`, and the Chrome++ licence is shipped next to the DLL.
- **Per-machine cookie *database* snapshot.** Restoring only `os_crypt.encrypted_key` cannot bring sessions back: the other PC rewrites `data\Default\Network\Cookies` with its own key, so the file itself must come back. The vault now stores `cookies\Cookies` per machine and puts it back when the key in `Local State` was foreign (`Cookies.bof-backup` keeps the rejected DB; a bigger live DB is never discarded). Config: `KeepCookieDbPerMachine`.
- **Optional Chrome++ loader** (`Launcher.bat --chromeplus`): downloads the newest `version.dll` from Bush2021/chrome_plus, writes a conservative `bin\chrome++.ini` (same `data_dir` as the launcher, `ignore_policies=0` so the policy half of the guard keeps working) and reinstalls it after `CheckUpdate.bat` replaces `bin\` (`UseChromePlus`). Documented as a loader only - it does not touch `os_crypt`, the tracked-pref MACs or the extension registry.
- **Per-machine cookie-key vault: A -> B -> A keeps the cookies of A.** `Local State` -> `os_crypt.encrypted_key` is DPAPI-sealed for one Windows user + machine; Brave replaces it on the second PC and the original is gone, so coming back to the first PC logged every account out again. `data\.bof-vault\<machine>\os_crypt.json` now keeps the first key seen on each machine, and the launcher restores it **before** Brave starts when the key in `Local State` cannot be decrypted here (`Local State.bof-crypt-backup` is kept). Config: `KeepCookieKeyPerMachine` (default true).
- **Per-machine extension registry snapshot.** Brave unloads extensions whose `Preferences` -> `extensions.settings` entry disappeared even when `Extensions\<id>` is still on disk, with no reset popup involved. The registry is snapshotted per machine and missing entries are merged back only for ids whose folder exists (`Preferences.bof-ext-backup`). Config: `KeepExtensionBackup` (default true).
- `--resetdiag` now reports the vault (saved vs current cookie-key hash, whether this PC can use it, extension snapshot) and compares extensions on disk vs registered.
- **`Launcher.bat --resetdiag` / `--tamper` / `--untamper` / `--rebaseline`** — the "Brave reset these settings" popup is now inspectable and reproducible.
  - `--resetdiag` prints the profile paths, `prefs.tracked_preferences_reset` + `prefs.preference_reset_time` (with the friendly name of every reset pref), the current value of the five tracked prefs, which switches the next launch will use, and whether the cookie key in `Local State` still decrypts **on this machine**.
  - `--tamper` edits `browser.show_home_button`, `homepage` and `pinned_tabs` the way a foreign program would (backup: `Preferences.bof-tamper-backup`), so the dialog appears on the next launch — that is the regression test for the guard itself. `--untamper` restores it byte for byte.
  - `--rebaseline` deletes `Secure Preferences` so Chromium re-stamps the pref MACs from the current values instead of resetting them (backup kept).
- `--disable-machine-id` is now part of the standard flag set, and `ResetTamperedDefaultSearchEngine` is appended to the single `--disable-features=` line.
- `data\.bof-machine` records the PC + Windows account; `config\defaults.json` gained `DisableMachineId`, `DisableTamperedDseReset`, `RebaselineOnMachineChange` and `DisableEncryptionWin`.
- `tools/test-resetdiag.ps1`: 68 fixtures over the new code (missing/empty/realistic `Preferences`, array-preserving reads, tamper→restore byte equality, re-baseline, machine fingerprint, cookie-key probe). CI runs it before packaging.

### Fixed
- `ProfileDir` pointed at `data\User Data`, but `--user-data-dir` is `data\` so Chromium keeps the profile in `data\Default`. The reset guard therefore believed the profile was new on every launch and re-seeded `master_preferences` / `First Run` each time.
- `Get-BofProp` / `Get-BofJsonPath` unrolled one-element JSON arrays into a plain string; a profile with a single pinned tab was read as text.
- `--disable-encryption-win` was documented as the fix for cookies; verified against brave-core master that the switch is still declared but no code consumes it, so it is now off by default and documented as a no-op on 1.102.x.

### Fixed (previous)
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
- **Extension restore is automatic now, and it actually survives Brave's next start.** Reported: self-installed modules (IDM) still vanished even after `--fixext`. Two reasons, both fixed:
  - entries that still look *externally installed* (`location` 2/3/10 or `from_webstore`) are removed by Brave at the next start even when nothing is missing yet. Every such entry - live or restored - is now normalised to `location: 1` / `from_webstore: false` (`NormalizeRestoredExtensions`); `UNPACKED` (4), `COMPONENT` (5), `COMMAND_LINE` (8) and the policy locations are left untouched, and a `.bof-ext-backup` copy is written before the first rewrite;
  - the repair only ran before the browser started. The launcher now also spawns a hidden helper (`-Action postexit`, one per session, pid in `data\.bof-watchdog.pid`) that waits for Brave to exit, repairs again and re-snapshots - so a session's damage is undone before the next launch and newly installed extensions are captured (`KeepExtensionsAutoRepair`).
- **No shortcut file any more.** `New-BofShortcut`, `Brave Origin Free.lnk` and the desktop `.lnk` are gone: `Brave.bat` *is* the shortcut (double-click it, pin it, or point a file association at it). Nothing is created next to it, so a moved folder cannot leave a shortcut pointing at the old path.
- **The extension vault now stores the files, not only the registry entry.** Self-installing modules (IDM integration is the reported one) lose `data\Default\Extensions\<id>` *and* the `extensions.settings` entry when the profile shows up on a PC without their installer, with no reset popup involved. `Save-BofExtensionSnapshot` copies the folders (skipping anything larger than `MaxExtensionMb`, default 50) and merges registry entries instead of replacing them; `Repair-BofExtensionRegistry` restores folders first, then entries; the new `Brave.bat --fixext` does it on demand and closes Brave first, because extension files are locked while it runs. `--resetdiag` lists what is in the vault but missing on disk.
- **`Launcher.bat` renamed to `Brave.bat`** - the root entry point now reads like the browser it starts (helium-portable's `Helium Browser.bat`). Nothing else changes: it is the same wrapper around `src\bof.ps1`, the shortcut/registry entries point at it, and a `Launcher.bat` left behind by an older install keeps working because it only forwards to `src\bof.ps1`.
- **Tidier package root.** `Launcher.bat` is the only `.bat` at the root; `install.bat`, `CheckUpdate.bat`, `FixShields.bat`, `Policies.bat` and `MakeDefault.bat` moved to `tools\`, and `make-default.ps1` moved to `src\`. `run.bat` / `Launch.bat` (compatibility shims for shortcuts made before the launcher merge) are gone.
- **Shortcut, so nobody has to open `bin\`.** `New-BofShortcut` creates `Brave Origin Free.lnk` next to `Launcher.bat` on the first start (and on the desktop from `tools\install.bat`); the target is `Launcher.bat` with a minimised window, so the reset guard still runs without a console flash.
- `tools\test-layout.ps1` (new, also run by CI before packaging): fails the build if a stray `.bat`/`.ps1` appears at the root, if a `tools\` script stops resolving `src\` relatively, if a `.bat` is not CRLF/BOM-free, or if any `.ps1` is not CRLF.
- **The portable layer moved into Chrome++ (`bin\chrome++.ini`), helium-portable style.** `data_dir` / `cache_dir` are no longer passed on the command line when the loader is installed; `Get-BofFlags` now emits `--user-data-dir` / `--disk-cache-dir` only as a fallback, so a missing/failed loader can never leave the browser on the system profile. `install.bat` installs the loader during a normal install, `--status` prints which layer owns the profile, and `Get-BofFlags -NoLoader` reproduces the fallback form for diagnostics.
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
