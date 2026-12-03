# 🎮 SCAS — Steam Curation And Styling

> A lightweight PowerShell tool to style and curate your Steam library: switch custom artwork profiles, and hide / unhide games and whole collections — all with one Steam restart.

SCAS makes it easy to save, switch, hide, backup, and manage your Steam custom grid artwork without manually copying folders.

---

## ✨ Features

* 🔍 Auto-detect Steam installation path
* 👤 Auto-detect active Steam user
* 💾 Save current grid as a named profile
* 🔄 Instantly switch between artwork profiles
* 👁 Hide / unhide profiles
* 🕹 Hide / unhide Steam games, including non-Steam shortcuts, one by one or a whole collection at once
* 📦 Auto-backup before deleting current grid
* 🧹 Automatically clears Steam library cache
* ⚡ No dependencies — pure PowerShell

---

## 📸 What It Manages

Steam stores custom artwork in:

```
Steam\userdata\<AccountID>\config\grid
```

SCAS stores your profiles in:

```
Steam\userdata\SCAS_grid
```

Hidden profiles:

```
Steam\userdata\SCAS_grid\.hidden
```

---

## 🧰 Requirements

* Windows
* PowerShell 5.1+ or PowerShell 7+
* Steam installed

If execution is blocked:

```powershell
Set-ExecutionPolicy -Scope CurrentUser RemoteSigned
```

---

## 🚀 Usage

```powershell
./SCAS.ps1 [command] [options]
```

---

## 📋 Commands

### 🔹 Help

```powershell
./SCAS.ps1 -h
```

---

### 🔹 Save Current Grid

```powershell
./SCAS.ps1 -s <name>
```

Example:

```powershell
./SCAS.ps1 -s clean_layout
```

---

### 🔹 List Profiles

List visible profiles:

```powershell
./SCAS.ps1 -l
```

Include hidden profiles:

```powershell
./SCAS.ps1 -l -a
```

---

### 🔹 Switch Profile

```powershell
./SCAS.ps1 -c <name>
```

Example:

```powershell
./SCAS.ps1 -c clean_layout
```

The current grid is first saved as `backup_YYYYMMDD_HHMMSS`, so unsaved artwork is never lost.
Steam will automatically restart.

---

### 🔹 Delete

#### Backup & Delete Current Grid

```powershell
./SCAS.ps1 -d
```

Creates automatic backup:

```
backup_YYYYMMDD_HHMMSS
```

Then clears current grid.

---

#### Delete Specific Profile

```powershell
./SCAS.ps1 -d <name>
```

Works for both visible and hidden profiles.

---

### 🔹 Hide Profile

```powershell
./SCAS.ps1 -hide <name>
```

---

### 🔹 Unhide Profile

```powershell
./SCAS.ps1 -unhide <name>
```

---

## 🕹 Hide / Unhide Steam Games

The same as right-click > Manage > Hide this game, but for many games at once.
Only the games you list are changed; every other hidden game stays as it is.

### 🔹 Dump All Games

```powershell
./SCAS.ps1 -dg              # writes Steam\userdata\SCAS_games.json
./SCAS.ps1 -dg -path games.json
```

Each entry has `AppId`, `Name`, `Type`, `Installed` and `Hidden`. Read-only, Steam keeps running.

### 🔹 Hide / Unhide Games

```powershell
./SCAS.ps1 -hg 730,570
./SCAS.ps1 -ug "Counter-Strike 2"
```

Accepts app ids or names. A name that matches several games is refused; use the app id instead.

Non-Steam games (shortcuts) work too. Their names are read from `Steam\userdata\<AccountID>\config\shortcuts.vdf`, so `-hg "My Emulator"` works. Shortcuts that were removed from the library but are still in a collection are shown as `(non-Steam shortcut, not in library)`.

Steam stores shortcuts apart from Steam games. Their hidden state and collection membership are kept per machine in `Steam\userdata\<AccountID>\config\localconfig.vdf` (`WebStorage` > `user-collections`), not in the cloud file. SCAS reads and writes both places, so hiding a non-Steam game affects only this PC.

### 🔹 List Hidden Games / Picker

```powershell
./SCAS.ps1 -lg    # list hidden games
./SCAS.ps1 -g     # pick games to hide/unhide in a grid window
```

### 🔹 Hide / Unhide a Whole Collection

```powershell
./SCAS.ps1 -lc               # list collections: games, hidden, non-Steam count
./SCAS.ps1 -hc retro         # hide every game in the collection "retro"
./SCAS.ps1 -uc retro         # show them again
./SCAS.ps1 -hc uc-SeWVm6M9S+F+   # the collection Id from -lc also works
```

* Only **regular** collections are supported. Dynamic (filter-based) collections are refused, because Steam does not store their member list.
* The name must match **exactly, case-sensitive** (`Favorites` and `Favorites.` are different collections). On a near miss SCAS suggests the right name instead of guessing.
* SCAS asks `[y/N]` before changing anything; any answer other than `y`/`yes` cancels.
* Games of the collection that are already hidden (or already visible) are skipped.

Safety:

* Steam is closed while the hidden list is edited and restarted afterwards if it was open.
* The cloud-storage files and `localconfig.vdf` are backed up to `Steam\userdata\SCAS_backup` first (newest 10 kept).
* After writing, the result is checked: if anything other than the requested games changed, the backup is restored.

### 🔹 Combine Changes (one Steam restart)

`-c`, `-hg`, `-ug`, `-hc` and `-uc` can be used in one command. SCAS resolves every name and asks every `[y/N]` first, then closes Steam once, applies everything and starts Steam once:

```powershell
./SCAS.ps1 -c clean_grid -uc retro -hc work
```

If a game would be both hidden and unhidden (for example it is in both collections), nothing is changed.

---

## 🧪 Example Workflow

```powershell
# Save default grid
./SCAS.ps1 -s default

# Customize Steam artwork manually

# Save new layout
./SCAS.ps1 -s anime_theme

# Switch between them
./SCAS.ps1 -c default
./SCAS.ps1 -c anime_theme

# Hide profile
./SCAS.ps1 -hide anime_theme

# Show all profiles
./SCAS.ps1 -l -a
```

---

## 📁 Example Folder Structure

```
Steam
└── userdata
    ├── 123456789
    │   └── config
    │       └── grid
    └── SCAS_grid
        ├── default
        ├── anime_theme
        └── .hidden
```

---

## ⚠ Notes

* Steam will be stopped automatically when switching profiles.
* Library cache is cleared to force artwork refresh.
* Avoid running during downloads or updates.
* Profiles are stored inside your Steam directory.
* Profile names must be a plain folder name: `.`, `..`, `.hidden` and `\ / : * ? " < > |` are rejected.
* Old `backup_*` profiles are kept until you delete them with `./SCAS.ps1 -d <name>`.

---

## ♻️ Restore / Uninstall

* To get artwork back, switch to one of the profiles or backups: `./SCAS.ps1 -l -a`, then `./SCAS.ps1 -c <name>`.
* To uninstall, delete `SCAS.ps1` and, once you no longer need the saved profiles and backups,
  the `Steam\userdata\SCAS_grid` folder (`./SCAS.ps1 -sl` copies its path).

---

## 📄 License

MIT License.
