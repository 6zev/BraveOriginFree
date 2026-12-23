<div align="center">

# Brave Origin Free for Windows

[![License](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)
[![Platform](https://img.shields.io/badge/Windows-10%20%7C%2011-0078D6.svg)]()
[![Brave Origin](https://img.shields.io/badge/Brave%20Origin-Latest-FB542B.svg)](https://github.com/brave/brave-browser/releases)
[![GitHub stars](https://img.shields.io/github/stars/6zev/BraveOriginFree?style=social)](https://github.com/6zev/BraveOriginFree/stargazers)
[![GitHub release](https://img.shields.io/github/v/release/6zev/BraveOriginFree)](https://github.com/6zev/BraveOriginFree/releases)

**Brave Origin costs $60 on Windows. On Linux it's free. This fixes that.**

[Download Latest](https://github.com/6zev/BraveOriginFree/releases/latest) • [Live Demo](https://braveorigin.vercel.app) • [Report Bug](https://github.com/6zev/BraveOriginFree/issues/new?template=bug_report.yml) • [Request Feature](https://github.com/6zev/BraveOriginFree/issues/new?template=feature_request.yml)

</div>

---

## ✨ What's New in Latest Version

- 🧩 **One launcher, one flag set** - `run.bat` / `Launch.bat` / `Launcher.bat` were the same job
  with three names (and, historically, two different flag lists). They are now a single
  `Brave.bat`, which also *is* the shortcut (no `.lnk` is generated, so a moved folder cannot
  leave one pointing at the old path).
- 🧲 **Portable extensions** - the loader is now [`chrome-next-mini`](https://github.com/bibicadotnet/chrome-next-mini), whose `extensions_dir` auto-loads every unpacked extension in `<root>\Extensions`. An extension that installs itself (IDM's integration module, say) now follows the folder to another PC instead of needing a reinstall there. See [Portable extensions](#portable-extensions-rootextensions).
- 📁 **No hard-coded paths** - every script asks `src\common.ps1` for the layout (`bin\`, `data\`, `config\`). Copy the folder to another drive, USB stick or PC and nothing breaks.
- 🚫 **"Brave reset these settings" fixed** - new reset guard + `Policies.bat`: Default Search Engine, extensions, pinned tabs and *Show home button* survive a machine/folder change instead of being wiped as "changed from outside of Brave".
- 🛡️ **Shields filter lists fixed** - Removed `--disable-component-update`, the flag that stopped Brave from downloading the default Shields lists. New `FixShields.bat` to diagnose and repair.
- 🔄 **One-click updater** - `CheckUpdate.bat` downloads the newest BraveOriginFree package from this repo's releases (falling back to the raw Brave Origin build if none exists yet) and installs it in place, with rollback.
- 🌐 **Set as Default Browser** - New `MakeDefault.bat` + `make-default.ps1` to register Brave Origin as your default browser (works without admin)
- 📦 **Auto-Install Flow** - Smarter installer that launches automatically if not installed
- 📝 **Better Documentation** - Added Contributing, Code of Conduct, and Changelog

---

## 📖 About

Brave Origin is a stripped-down version of Brave — same privacy, same Shields, same speed — but without Rewards, Wallet, Leo AI, News, VPN, Tor, or telemetry. It's the browser you want when you want Brave's core without the extras.

On Linux, it's free. On Windows, Brave charges $60. This project removes that paywall by applying the same local activation configuration used by the Linux version. **No cracks. No modified binaries. Just configuration.**

---

## 🚀 Quick Start

### Installation (First Time)
1. [Download the latest release](https://github.com/6zev/BraveOriginFree/releases/latest) or clone this repo
2. Extract the folder to any location (Works on USB drives too!)
3. Double-click `Brave.bat` - done, no installer and no desktop shortcut is created

### Nothing to set up: the package activates itself

The release ZIP ships an **empty `data\`** (so extracting it over an existing install can never
overwrite your profile), the portable loader (`bin\version.dll` + `bin\chrome++.ini` whose
`command_line` carries the full switch set), and the activation seed in `profile\Local State`.
`Brave.bat` writes `data\Local State` (`purchase_validated`) on first start, so **double-clicking
`bin\brave.exe` directly also opens an activated Brave Origin on `data\`** after that first
launch. `Brave.bat` remains the recommended path because it adds the reset guard, the per-machine
vault, automatic policy/adoption and diagnostics.

### Launching

**`Brave.bat` is the shortcut** - double-click it and Brave opens (silently, no console flash, no
`.lnk` anywhere). Nothing is created next to it: a shortcut file would carry an absolute path, so
it would break the moment the folder is moved, which is the whole point of this package. Pin
`Brave.bat` to the taskbar or the Start menu if you want it one click away.

`Brave.bat` is the only `.bat` at the root. It is the old `Launcher.bat` renamed so the root reads
like helium-portable's `Helium Browser.bat`; a `Launcher.bat` left behind by an older install keeps
working, because all it does is forward to `src\bof.ps1`. Maintenance entry points are tucked into
`tools\`:

```
tools\install.bat        first-time install / repair
tools\CheckUpdate.bat    update to the newest Brave Origin build
tools\FixShields.bat     repair Shields filter lists
tools\Policies.bat       registry settings policies
tools\MakeDefault.bat    register as the default browser
```

### Entry points and older names
- **Launcher:** double-click `Brave.bat` (the only launcher; one code path, one flag set)
- **Diagnostics:** `Brave.bat --status` -> paths, activation, reset guard, active policies
- **Desktop Shortcut:** none is created - `Brave.bat` *is* the shortcut (pin it to the taskbar or Start)
- `run.bat` / `Launch.bat` are **gone**, not shims: `tools\test-layout.ps1` now asserts they do not exist at the root, and the release ZIP never shipped them. A shortcut that still points at one of those names has to be re-pointed at `Brave.bat`.

### Settings keep resetting? (portable, moved to another PC)
Run `Policies.bat` -> **2**. See [Why does Brave say "these settings were changed from outside of Brave"?](#why-does-brave-say-these-settings-were-changed-from-outside-of-brave)

### Make it Default Browser
1. Run `MakeDefault.bat`
2. Follow the prompts
3. Also set via `Windows Settings → Apps → Default apps → Brave Origin Free` if needed

### Updating

- **Preferred:** run `CheckUpdate.bat`. It closes a running Brave (so the profile is not corrupted
  mid-update), replaces `bin\` and the scripts, and re-applies the seed — your `data\` is never
  touched. Start the browser again when it finishes.
- Check without installing: `src\update.ps1 -CheckOnly` from PowerShell.
- **Manual installs:** extracting the ZIP over an existing folder is safe again — the package ships
  `data\` **empty** on purpose, so nothing in it can land on your profile. Just never copy a
  `data\` folder *out of* somebody else's install over your own; that folder is the profile
  (`Local State` holds the DPAPI key behind your cookies and logins).

> If you did an upgrade and every account is logged out, run `Brave.bat --resetdiag` and read the
> **Recovery** section: it lists every surviving copy (`.bof-*backup`, the per-machine vault) with
> sizes and dates. Stop using the folder before restoring — each start rewrites files the backups
> are meant to save you from.

---

## 🔧 Features

| Feature | Status |
| --- | --- |
| Brave Shields | ✅ Enabled |
| Bookmarks & History | ✅ Enabled |
| Privacy Protection | ✅ Enabled |
| Rewards, Wallet, Leo AI | ❌ Disabled |
| Brave News, Talk, VPN, Tor | ❌ Disabled |
| P3A, Ads Telemetry | ❌ Disabled |
| Portable (No Installation) | ✅ Yes |
| Relative paths (moves between drives/PCs) | ✅ Yes |
| Survives "Brave reset these settings" | ✅ Yes (`Policies.bat`) |
| No Admin Rights Required | ✅ Yes |
| Auto-Updates Support | ✅ Yes |
| Works from USB Drive | ✅ Yes |

---

## 🛠️ How It Works

Brave Origin reads activation from `Local State`. This project writes the same values used on Linux:
```json
{"brave":{"origin":{"purchase_validated":true}},"skus":{"state":{"67":"{\"credentials\":{\"items\":{\"6\":\"7\"}}}"}}}
```
The check is entirely local — no Brave servers contacted for validation.

### How the release is put together

`release.yml` does the patching at build time, not on your machine:

1. download the official `brave-origin-v<v>-win32-x64.zip`,
2. copy the launchers, `src\`, `config\` next to it,
3. run `src\bof.ps1 -Action seed` inside the staged folder → `data\master_preferences` is
   generated (and the runner-specific `.bof-path` / `.bof-machine` / `.bof-vault` are removed again),
4. `src\bof.ps1 -Action packageloader` → downloads the loader into `bin\` and writes
   `chrome++.ini` with `data_dir=..\data`, `cache_dir=..\data\cache`,
   `extensions_dir=..\Extensions` and `command_line=<Get-BofFlags -ForLoader>`,
5. sanity-check that `bin\brave.exe`, `bin\version.dll`, `bin\chrome++.ini`,
   `data\Local State` and `data\master_preferences` all exist, then zip.

That is why a fresh ZIP needs no install step for the browser itself: the activation and the flag
set are already inside the package. `install.bat` is only needed to (re)create the desktop
shortcut / refresh the loader after an update.

### Why does Brave say "these settings were changed from outside of Brave"?

Brave compares the settings stored in the profile with what it last recorded for it, and wipes anything that looks foreign:

```
Brave reset these settings
These settings were changed from outside of Brave. To protect you, Brave reset them.
  Default Search Engine (DSE)
  Extension(s)
  Pinned tabs
  Show home button
```

That dialog is not Brave's opinion - it is Chromium's **tracked-preference** protection. A
handful of prefs carry a MAC in `<profile>\Secure Preferences`; on load a mismatch resets the
pref and its path is added to `prefs.tracked_preferences_reset`, which is what the settings page
turns into the list above (`chrome/browser/ui/webui/settings/reset_settings_handler.cc`). Exactly
five paths are tracked:

| pref path | shows up as |
|---|---|
| `default_search_provider_data` | Default Search Engine (DSE) |
| `browser.show_home_button` | Show home button |
| `homepage` | homepage |
| `pinned_tabs` | Pinned tabs |
| `extensions.settings` | Extension(s) |

On Windows the MAC key is derived from the **machine id** (computer name + machine SID,
`services/preferences/tracked/device_id_win.cc`), so opening the same `data\` folder on another
PC, or under another Windows account, invalidates every MAC at once: Brave calls that "changed
from outside" and resets the lot.

Four things in this repo handle it:

1. **One flag set, and the profile is owned by the loader.** `bin\chrome++.ini` sets
   `data_dir` / `cache_dir` / `extensions_dir` (installed by `install.bat` / `Brave.bat --chromeplus`),
   and `src\common.ps1` -> `Get-BofFlags` keeps only the behaviour switches:
   `--disable-machine-id` (stops Brave deriving the pref-hash key from the machine) and
   `ResetTamperedDefaultSearchEngine` appended to `--disable-features` (the DSE bubble).
   If the loader is missing, the launcher falls back to `--user-data-dir` / `--disk-cache-dir`
   so a failed download can never point the browser at the system profile.
2. **Registry policy** (`Policies.bat`). Policy values are authoritative: they win over the
   profile, survive a reset and need no network. Writes `DefaultSearchProvider*`,
   `HomepageLocation` / `HomepageIsNewTabPage` / `ShowHomeButton`, `RestoreOnStartupURLs` and
   `ExtensionInstallForcelist` under `HKLM\SOFTWARE\Policies\BraveSoftware\Brave`
   (or `HKCU\...` when not elevated). Check with `Policies.bat` -> 1, then `brave://policy`.
3. **Launch-time seed** (`src\common.ps1`). Writes `data\master_preferences` (search provider,
   homepage, home button, bookmark bar, pinned tabs), records the folder path in `data\.bof-path`
   and the PC+account in `data\.bof-machine`, and re-seeds `First Run` when either changed. No
   admin, works offline.
4. **Optional re-baseline.** With `"RebaselineOnMachineChange": true` the launcher deletes
   `Secure Preferences` when it notices a new PC/account, so Brave re-stamps fresh MACs from the
   current values instead of resetting anything. Off by default (it also drops the anti-hijack
   baseline). Same thing by hand: `Brave.bat --rebaseline`.

Everything the guard uses is configurable in **`config\defaults.json`**:

```json
{
  "DefaultSearchEngine": "brave",
  "Homepage": "https://search.brave.com/",
  "ShowHomeButton": true,
  "PinnedTabs": [],
  "Extensions": ["<extension-id>;<update-url>"],
  "ResetGuard": true,
  "DisableMachineId": true,
  "DisableTamperedDseReset": true,
  "RebaselineOnMachineChange": false,
  "DisableEncryptionWin": false,
  "UseChromePlus": true,
  "ChromePlusRepo": "bibicadotnet/chrome-next-mini",
  "PortableExtensions": true,
  "LoadSelectedExtensions": true,
  "ExtraLoadExtensions": []
}
```

> Pinned tabs: Brave has no policy that pins tabs to the tab strip, so they are kept through
> `master_preferences` + the seed above. The policy values still stop the *reset*; the popup is
> stopped by `--disable-machine-id` / the re-baseline above.

### Force the popup back (so you can verify the fix)

```
Brave.bat --resetdiag     # what got reset, when, and whether cookies still decrypt here
Brave.bat --tamper       # edits the 5 tracked prefs like a foreign program would
                            # -> start Brave.bat: the dialog must appear
Brave.bat --untamper     # restore Preferences from Preferences.bof-tamper-backup
Brave.bat --rebaseline   # drop Secure Preferences so Brave re-stamps the MACs
```

`--tamper` touches `browser.show_home_button`, `homepage` and `pinned_tabs`, which is enough for
Chromium to list them in the dialog. Because `--disable-machine-id` keeps the *plain* MAC check
alive, a real external edit is still detected - which is exactly why the tamper action is a
reliable test of the guard instead of a way around it.

### My accounts are logged out too / cookies are gone

Same root cause, different symptom: cookies live in `data\Default\Network\Cookies`, encrypted with
a key from `Local State` -> `os_crypt.encrypted_key` (DPAPI, bound to the Windows user + machine).
App-Bound encryption (`app_bound_encrypted_key`) needs a system install and the default user-data
dir, so a portable profile does not enable it; `ApplicationBoundEncryptionEnabled=0` is applied at
launch as a guard. Move
the folder to another PC or another Windows account and the key cannot be decrypted, so Chromium
discards every cookie it cannot read: all sessions are gone, not because Brave reset them.

`Brave.bat --resetdiag` reports this directly (`DPAPI key on this PC: decryptable /
NOT decryptable`). There is no runtime switch that turns the *legacy* encryption off in current
Brave: `--disable-encryption-win` is still declared in `brave_switches.h` but no code consumes it
any more (verified against brave-core master), so the flag exists in `config\defaults.json` for
builds that honour it and is off by default. Practical options: keep the folder on one machine, or
re-login once on the machine you use and carry on from there (`Brave Sync` / exported passwords
cover the rest).

### Signed out at random, even with third-party cookies allowed

If accounts - Google's especially - drop on their own *without* you moving the folder, that is
**App-Bound encryption**, not blocking. Since Chrome 127 a cookie can be sealed with a second key,
`Local State` -> `os_crypt.app_bound_encrypted_key` (the `v20` prefix), whose wrapping is bound to
the **installed, system-level** browser and checked against the running executable. Chromium turns
it on only when `GetAppBoundEncryptionSupportLevel()` says `kSupported`, which needs a **system
install** *and* the **default user-data dir** - a portable browser is neither.

The damage is not that it stays off. When the stored app-bound key fails its header/length check,
`AppBoundEncryptionProviderWin` calls `local_state_->ClearPref(kAppBoundEncryptedKeyPrefName)` and
mints a new key; every cookie sealed with the old one becomes unreadable, so Chromium drops them
**all at once**. That is why it reads as "random" and why *allow third-party cookies* does nothing:
nothing is blocked, the cookie simply cannot be decrypted.

The launcher applies `ApplicationBoundEncryptionEnabled = 0` automatically at every start
(`DisableAppBoundEncryption`, default true; `Policies.bat` writes the full policy set, including
this one, for fleet deployment). The policy makes `GetAppBoundEncryptionSupportLevel()` return
`kDisabledByPolicy`, so the profile stays on one key generation (`v10` DPAPI) - the one the
per-machine vault can save and restore.
Turning it off does **not** invalidate existing `v20` data, so nothing is lost by doing it now.

### A -> B is fine, but B -> A loses extensions and cookies (no popup)

That asymmetry is a one-way ratchet inside Chromium, not a bug in the guard:

1. `Local State` -> `os_crypt.encrypted_key` is sealed with DPAPI for **one**
   Windows user + machine. On the second PC Brave cannot open it, so it
   **replaces** the key with one for that PC. The original key is gone, and when
   you come back to the first PC none of your cookies decrypt any more - all
   accounts are logged out again. That is why A -> B looks fine (B still had a
   usable key) and B -> A does not.
2. Extensions live in `data\Default\Extensions\<id>` **and** in the tracked
   `Secure Preferences` -> `extensions.settings`. When the registry part is dropped,
   Brave unloads the extension even though its files are still on disk, and no
   reset popup is involved because nothing was "reset from outside".

Both are now handled per machine:

```
data\.bof-vault\<pc+account hash>\os_crypt.json     # that PC's cookie key
data\.bof-vault\<pc+account hash>\extensions.json   # that PC's extension registry
```

* Before Brave starts, the launcher checks the key in `Local State`. If it
  cannot be decrypted here (another PC wrote it) and this PC has a saved key,
  the saved key is put back - the cookies encrypted here decrypt again. Cookies
  written on the *other* PC stay lost: their key is not ours, nothing can
  change that. The first key seen per machine is never overwritten, and a
  `Local State.bof-crypt-backup` copy is kept.
* The extension registry (`Secure Preferences` + `Preferences`) is snapshotted per machine; if
  Brave drops entries while `Extensions\<id>` still exists, they are merged back on the next launch
  (`Preferences.bof-ext-backup` keeps the pre-heal file). Self-installing modules are additionally
  adopted into `<root>\Extensions` so they load without any profile entry - see below.
* `data\.bof-vault\<machine>\cookies\Cookies` is a copy of
  `data\Default\Network\Cookies`. Restoring the key alone is not enough: the
  other PC rewrites the database with its own cookies, so when the key is
  foreign the database is put back as well (`Cookies.bof-backup` keeps the
  rejected one). A live database that is bigger than the snapshot is never
  overwritten without `-Force`.

Both are on by default (`KeepCookieKeyPerMachine`, `KeepExtensionBackup`) and
both are reported by `Brave.bat --resetdiag`:

```
 Per-machine vault (data\.bof-vault\<machine>\)
   cookie key saved   acccd3729a324130
   cookie key now     9911c0a1...        <- differs = another PC wrote it
   this PC can use it decryptable
   extension snapshot present
   extensions on disk 3  registered 2
```

> The snapshot starts the first time a machine launches this folder. An
> extension that was already dropped before that cannot be re-registered from a
> snapshot - install it once more, and it will survive the next round trip.

### Portable loader: chrome-next-mini (optional, `Brave.bat --chromeplus`)

The loader is [`chrome-next-mini`](https://github.com/bibicadotnet/chrome-next-mini) - a minimal
fork of [Chrome++ Next](https://github.com/Bush2021/chrome_plus). It is a `version.dll` loaded next
to `brave.exe` that owns the portable layout from inside the process, so the launcher no longer has
to flash a console window and shortcuts/file associations work without a `.bat` wrapper:

```
Brave.bat --chromeplus      # downloads the newest chrome-next-mini release, drops version.dll
                               # in bin\ and writes bin\chrome++.ini
```

**Why the fork and not upstream** - one key, and it is the whole point: the fork adds
`extensions_dir`, so every unpacked extension in `<root>\Extensions` is auto-loaded and travels
with the folder. Upstream `Bush2021/chrome_plus` has no such key. Point `ChromePlusRepo` back at
`Bush2021/chrome_plus` in `config\defaults.json` if you prefer vanilla Chrome++ - the installer
handles both asset layouts (the fork ships one `.zip`, upstream ships a multi-arch `.7z`) - and you
simply lose the portable-extensions feature.

The generated `bin\chrome++.ini` carries only the six keys this loader understands:

```ini
data_dir=%app%\..\data          ; same profile the launcher uses
cache_dir=%app%\..\data\cache
extensions_dir=%app%\..\Extensions   ; the fork's feature: auto-load unpacked extensions
command_line=                   ; the bare-exe switch set (Get-BofFlags -ForLoader)
ignore_policies=0               ; 1 would silently disable the policy half of the reset guard
policy_key=                     ; MUST stay empty - see below
```

> **`policy_key` must stay empty.** The fork defaults it to `Portable`, which makes it redirect
> every policy read from `Policies\BraveSoftware\Brave` to
> `Policies\BraveSoftware\Brave_Portable`. The reset guard writes the unsuffixed key, so a
> non-empty value silently disconnects the registry half of the guard. `Brave.bat --status` prints
> a warning if it is ever set, and the release workflow refuses to package such an ini.

`CheckUpdate.bat` reinstalls it after replacing `bin\` when `UseChromePlus` is true.

What it does **not** do: the loader has no effect on `os_crypt` (the DPAPI-bound cookie key), on
the tracked-preference MACs behind "Brave reset these settings", or on the extension **registry** -
those are the problems solved by `--disable-machine-id`, the policy layer and the per-machine vault
above. Think of it as a nicer way to start the same browser, if the profile must move between PCs.

> The DLL is GPL-3.0 and is downloaded at install time, never bundled in this MIT-licensed repo.
> It targets Chromium browsers generally; it currently works with the Brave Origin build shipped
> here, but if a start fails, delete `bin\version.dll` and the launcher is back to the plain path.

### Portable extensions (`<root>\Extensions`)

This is the answer to *"a hand-installed extension does not follow me to the other PC"*, and it is
a different mechanism from the vault above:

| | what it fixes | how |
|---|---|---|
| per-machine vault | the extension Brave **deleted** on this PC | restores files + pref entry from `data\.bof-vault\` |
| `Extensions\` (this section) | an extension that was **never installed** on the other PC | the loader auto-loads the folder, so nothing has to be installed |

How to use it:

1. close the browser;
2. copy the unpacked extension folder (the one with `manifest.json`) into `<root>\Extensions\`;
3. start `Brave.bat` - it is loaded, no `chrome://extensions` step.

`Brave.bat --status` lists what it found. Two limits worth knowing:

* an extension loaded this way and **without** a `"key"` in its `manifest.json` gets an ID derived
  from its absolute path, so a moved folder can lose its ID and stored data. Add a `key` (the
  `--pack-extension` route, or the `.mini-key` mechanism the fork implements) if that matters;
* the fork's own source marks that manifest-key injection as *not verified on a real
  Windows/Edge build*. Treat the ID-stability half as unproven until you have moved a folder
  yourself and confirmed the ID held.

Switches (both default `true`): `PortableExtensions` turns the folder on, `LoadSelectedExtensions`
also passes it as `--load-extension` on the live command line (which is what covers the
no-loader fallback and anything outside `Extensions\`, e.g. `ExtraLoadExtensions`).

### An extension keeps disappearing (IDM integration and friends)

Extensions that install **themselves** - IDM's integration module is the usual suspect - are dropped
in a way that has nothing to do with settings: Brave stores them as
`data\Default\Extensions\<id>` **and** as an entry in the tracked `Secure Preferences` ->
`extensions.settings`, and checks a declaration **outside** the profile on every start. On a PC where
that installer never ran, Brave removes the folder and the entry together. There is no reset popup,
because nothing was "changed from outside".

On Windows, `external_provider_impl.cc` instantiates only `ExternalRegistryLoader` under
`#if BUILDFLAG(IS_WIN)` - the JSON drop folder is compiled out. The loader reads
`SOFTWARE\Google\Chrome\Extensions` (HKLM in the **32-bit/WOW6432Node** view, HKCU in the native
view); rebranding it to `SOFTWARE\BraveSoftware\Brave\Extensions` is still an open Brave issue
(#37939), so both spellings are handled. `ExternalExtensionDeclarations` (default true) writes our
own `update_url` declarations there, tagged `bof_declared=1` so vendor entries are never touched.

There is one more trap: `extensions.settings` is a MAC-protected `ENFORCE_ON_LOAD` tracked pref in
`Secure Preferences`. Adding or editing an entry without recomputing Chromium's HMAC (its seed is
inside brave.exe) makes `PrefHashFilter` delete it on the next start - which is why healing only
`Preferences` never worked. Removing a subkey is safe (a missing MAC for an absent value resets it
to absent and leaves the other MACs intact). So `AdoptExternalExtensions` (default true) **adopts**
self-installing extensions into `<root>\Extensions\<id>\`:

1. copy the extension files flat from `data\Default\Extensions\<id>\<version>\` or the vault;
2. pin `manifest.key` (from the profile entry / original manifest) so the extension ID stays the
   same after the folder moves to another PC;
3. remove the stale `Secure Preferences` / `Preferences` subkey (backup: `*.bof-adopt-backup`).

`chrome-next-mini`'s `extensions_dir` (or `--load-extension`) then loads the folder with
`ManifestLocation::kCommandLine`, which `ExternalProviderImpl` never uninstalls, on any PC even when
IDM is not installed. The per-machine vault still keeps the files and the registry snapshot:

```
data\.bof-vault\<machine>\extensions\files\<id>\...   # the extension itself
data\.bof-vault\<machine>\extensions.json               # the registry entry
```

Automatic lifecycle - nothing to click:

1. **before Brave starts**, the launcher repairs the vault, re-writes declarations, applies the
   app-bound policy and adopts self-installing extensions;
2. **after Brave exits**, a hidden helper (`-Action postexit`, one per session, pid in
   `data\.bof-watchdog.pid`) repairs, adopts and re-snapshots again, so whatever Brave dropped
   during the session is back before the next start and anything installed during it is captured.

`Brave.bat --status` shows the counts (`on disk`, `registered`, `adopted`, `declared`), and
`Brave.bat --fixext` reports the repair and adoption on demand (it closes Brave first, because
extension files are locked while it runs).

The helper is handed the **exact pid** of the browser the launcher started, and it ends when that
process ends. It has to be, because the obvious implementation is wrong: waiting for "no process
named `brave` anywhere" outlives the session the moment a `brave_proxy` or crashpad child is still
listed, and never returns at all if you close and reopen the browser. Either way a hidden
`powershell.exe` survived and kept the portable folder open - `--status` now reports it
(`watcher running (pid N)` / `not running`) and `Brave.bat --stopwatch` ends a stuck one, which also
releases the folder so the drive can be ejected or moved. A stale helper is reaped automatically on
the next launch.

Nothing to click, and nothing stays in a broken state between two launches. `Brave.bat --fixext`
remains as the on-demand button (it closes Brave first, because extension files are locked while it
runs):

```
   on disk  0 -> 1
   registry 0 -> 1
[O] Restored the extension folders and their registry entries.
```

`--resetdiag` reports it as well (`extension files N folder(s) in the vault` plus
`in the vault but not on disk: <ids>`). Switches: `KeepExtensionFiles` (store the folders),
`KeepExtensionsAutoRepair` (the post-exit helper), `NormalizeRestoredExtensions` (the
location fix), `MaxExtensionMb` (50). Limits: files bigger than `MaxExtensionMb` are not stored,
and an extension that was never snapshotted on this PC has to be installed once more.

### Why were the Shields filter lists disappearing?

The default Shields lists (EasyList, Brave Default Adblock Filters, …) are **not shipped inside** the portable zip. Brave downloads them through its component updater ("Ad Block Updater", served from `adblock-data.s3.brave.com`) and caches them in the profile.

The old launchers passed `--disable-component-update` and pointed at a fresh `--user-data-dir`, so the updater never ran and the profile had no lists — Shields looked empty. The launchers no longer pass that flag, and `FixShields.bat` can detect and repair a profile that already lost its lists:

1. Close Brave completely
2. Run `FixShields.bat`, pick **3** (full repair) — it closes a running Brave itself before clearing the cache
3. Launch the browser online once, then open `brave://components` and confirm **Ad Block Updater** has a version

---

## 🧱 Portable layer: the loader owns the profile

Layout, deliberately close to
[helium_browser_portable](https://github.com/hoangxg4/helium_browser_portable):

```
BraveOriginFree/
├── Brave.bat            start (thin: resolves %~dp0, calls src\bof.ps1)
├── bin/                    the browser folder (Helium\ in helium portable)
│   ├── brave.exe
│   ├── version.dll         portable loader (chrome-next-mini)
│   └── chrome++.ini        data_dir / cache_dir / extensions_dir / command_line
├── Extensions/             unpacked extensions, auto-loaded and carried along
├── data/                   profile (Data\ in helium portable)
│   ├── Local State, Default\ ...
│   └── cache/              cache (Cache\ in helium portable)
├── config/                 defaults.json (the only file a user edits)
└── src/                    common.ps1 + one entry point per .bat
```

Why the profile is configured from `bin\chrome++.ini` instead of patching the command line:

* the `.bat` no longer has to carry paths, so a shortcut, a file association or a
  "open with" all behave the same as a double-click;
* the loader applies `data_dir` **inside** the browser process, before the profile is opened, so
  there is no window where Brave could fall back to `%LOCALAPPDATA%`;
* one ini is also the place to turn on tab/hotkey niceties without touching the launcher.

`src\common.ps1` still validates the result: `--status` prints `profile owner`, and
`Get-BofFlags -NoLoader` reproduces the fallback command line for diagnostics.

> The loader is not the reset guard, and it is not the activation. Those stay in
> `src\common.ps1` (Local State merge, policy, seeding, per-machine vault). The loader only
> decides *where the profile lives* and *how the browser is started*.

## 📂 Project Structure

```
BraveOriginFree/
├── Brave.bat           # the ONLY entry point at the root (status / seed / help)
├── bin\                # browser folder: brave.exe + version.dll + chrome++.ini
├── data\               # profile (Local State, Default\, cache\) - created on first run
├── config/
│   ├── defaults.json   # the ONLY config a user edits
│   └── policies.json   # reference copy of the applied policy
├── tools\              # maintenance only - nothing to double-click daily
│   ├── install.bat     # first-time installer  -> src\install.ps1
│   ├── CheckUpdate.bat # update                 -> src\update.ps1
│   ├── FixShields.bat  # Shields repair         -> src\fix-shields.ps1
│   ├── Policies.bat    # settings policies      -> src\policies.ps1
│   └── MakeDefault.bat # default browser        -> src\make-default.ps1
├── src/
│   ├── common.ps1      # single source of truth: paths, flags, activation, guard
│   ├── bof.ps1         # entry point every .bat calls
│   ├── install.ps1     # download / extract / shortcut
│   ├── update.ps1      # update + rollback
│   ├── fix-shields.ps1 # filter-list diagnostics / repair
│   ├── policies.ps1    # registry policies (reset guard, layer 1)
│   ├── bypass.ps1      # standalone activation patcher for existing profiles
│   └── promo.ps1       # release blurb generator
│   ├── verify-ps1.ps1       # parse-check every script (dev)
│   ├── test-layout.ps1      # root stays tidy / CRLF / relative paths (dev/CI)
│   ├── test-strictmode.ps1  # Local State fixtures (dev/CI)
│   └── test-resetdiag.ps1   # reset guard / vault / loader fixtures (dev/CI)
├── profile/            # seed Local State shipped in releases
└── README.md
```

Every `.bat` is a 10-line wrapper. They hold no paths, no flags, no JSON: they call `src\*.ps1`, and those ask `src\common.ps1`.

---

## 🤝 Contributing

We welcome contributions! See [CONTRIBUTING.md](CONTRIBUTING.md) for guidelines.

- [Report a Bug](https://github.com/6zev/BraveOriginFree/issues/new?template=bug_report.yml)
- [Request a Feature](https://github.com/6zev/BraveOriginFree/issues/new?template=feature_request.yml)
- [Submit a Pull Request](https://github.com/6zev/BraveOriginFree/pulls)

---

## 📜 License

This project is licensed under the MIT License - see [LICENSE](LICENSE) file for details.

**Disclaimer:** This project is for educational purposes. Brave Origin is a product of [Brave Software](https://brave.com). We use only official signed builds from Brave's GitHub releases.
