[CmdletBinding(DefaultParameterSetName="Help")]
param(
    # LIST
    [Parameter(Mandatory=$true, ParameterSetName="List")]
    [Alias("l")]
    [switch]$list,

    [Parameter(ParameterSetName="List")]
    [Alias("a")]
    [switch]$all,

    # SAVE
    [Parameter(Mandatory=$true, ParameterSetName="Save")]
    [Alias("s")]
    [switch]$save,

    # OVERRIDE (force save even if name exists)
    [Parameter(ParameterSetName="Save")]
    [Alias("o")]
    [switch]$override,

    # HIDE
    [Parameter(Mandatory=$true, ParameterSetName="Hide")]
    # Names are folder names under SCAS_grid; block paths like '..' that would delete outside it
    [ValidatePattern('^(?!\.{1,2}$|\.hidden$)[^\\/:*?"<>|]+$')]
    [string]$hide,

    # UN-HIDE
    [Parameter(Mandatory=$true, ParameterSetName="Unhide")]
    [ValidatePattern('^(?!\.{1,2}$|\.hidden$)[^\\/:*?"<>|]+$')]
    [string]$unhide,

    # CHANGE
    [Parameter(ParameterSetName="Apply")]
    [Alias("c")]
    [ValidatePattern('^(?!\.{1,2}$|\.hidden$)[^\\/:*?"<>|]+$')]
    [string]$change,

    # DELETE
    [Parameter(ParameterSetName="Delete")]
    [AllowNull()]
    [AllowEmptyString()]
    [Alias("d")]
    [switch]$delete,

    # NAME (used by Save and Delete)
    [Parameter(Mandatory=$true, ParameterSetName="Save", Position=0)]
    [Parameter(ParameterSetName="Delete", Position=0)]
    [ValidatePattern('^(?!\.{1,2}$|\.hidden$)[^\\/:*?"<>|]+$')]
    [string]$name,

    # HIDE GAMES (Steam library)
    [Parameter(ParameterSetName="Apply")]
    [Alias("hg")]
    [string[]]$hidegame,

    # UN-HIDE GAMES (Steam library)
    [Parameter(ParameterSetName="Apply")]
    [Alias("ug")]
    [string[]]$unhidegame,

    # LIST HIDDEN GAMES
    [Parameter(Mandatory=$true, ParameterSetName="ListGames")]
    [Alias("lg")]
    [switch]$listgames,

    # HIDE ALL GAMES OF A COLLECTION
    [Parameter(ParameterSetName="Apply")]
    [Alias("hc")]
    [string]$hidecollection,

    # UN-HIDE ALL GAMES OF A COLLECTION
    [Parameter(ParameterSetName="Apply")]
    [Alias("uc")]
    [string]$unhidecollection,

    # LIST COLLECTIONS
    [Parameter(Mandatory=$true, ParameterSetName="ListCollections")]
    [Alias("lc")]
    [switch]$listcollections,

    # PICK GAMES TO HIDE/UNHIDE (GUI)
    [Parameter(Mandatory=$true, ParameterSetName="PickGames")]
    [Alias("g")]
    [switch]$games,

    # DUMP ALL LIBRARY GAMES + IDS TO JSON
    [Parameter(Mandatory=$true, ParameterSetName="DumpGames")]
    [Alias("dg")]
    [switch]$dumpgames,

    [Parameter(ParameterSetName="DumpGames")]
    [string]$path,

    # Storage Location
    [Parameter(ParameterSetName="StorageLocation")]
    [Alias("sl")]
    [switch]$sloc,

    # HELP
    [Parameter(ParameterSetName="Help")]
    [Alias("h")]
    [switch]$help
)

# -----------------------------
# Detect Steam Path
# -----------------------------
function Get-SteamPath {
    # Try registry
    try {
        $path = (Get-ItemProperty "HKCU:\Software\Valve\Steam").SteamPath
        if (Test-Path "$path\steam.exe") { return $path }
    } catch {}

    # Try running process
    $process = Get-Process steam -ErrorAction SilentlyContinue
    if ($process) { return Split-Path $process.Path }

    # Check common paths
    $commonPaths = @(
        "C:\Program Files (x86)\Steam",
        "C:\Program Files\Steam",
        "D:\Steam"
    )

    foreach ($p in $commonPaths) {
        if (Test-Path "$p\steam.exe") { return $p }
    }

    return $null
}

$steamPath = Get-SteamPath

if ($steamPath) {
    Write-Host "Steam detected at: $steamPath"
} else {
    Write-Host "Steam installation not found."
    exit
}

# -----------------------------
# Detect Active User
# -----------------------------
$loginFile = "$steamPath\config\loginusers.vdf"

$content = Get-Content $loginFile -Raw

# Find current active user
if ($content -match '"(\d+)"\s*{[^}]*"AutoLogin"\s*"1"') {
    $userBlock = $matches[0]
    $steamId64 = [int64]$matches[1]
    $accountId = $steamId64 - 76561197960265728

    # PersonaName
    if ($userBlock -match '"PersonaName"\s*"([^"]+)"') {
        $personaName = $matches[1]
    }

    Write-Host "SteamID64: $steamId64"
    Write-Host "AccountID: $accountId"
    Write-Host "PersonalName: $personaName"
} else {
    Write-Host "No active Steam user found."
    exit 1
}

Write-Host ""

# -----------------------------
# PATH CONFIGURATION
# -----------------------------

# User-specific paths
$configPath = "$steamPath\userdata\$accountId\config"
$gridPath = "$configPath\grid"

# Default SCAS storage paths
$gridSCASPath = "$steamPath\userdata\SCAS_grid"
$hiddenPath = "$gridSCASPath\.hidden"

# Ensure storage directories exist
New-Item -ItemType Directory -Force -Path $gridSCASPath | Out-Null
New-Item -ItemType Directory -Force -Path $hiddenPath | Out-Null

# Steam library "Hidden" collection (cloud storage)
$cloudPath      = "$configPath\cloudstorage"
$nsFile         = "$cloudPath\cloud-storage-namespace-1.json"
$nsModFile      = "$cloudPath\cloud-storage-namespace-1.modified.json"
$hiddenKey      = "user-collections.hidden"
$gameBackupPath = "$steamPath\userdata\SCAS_backup"
# Non-Steam shortcuts are kept per machine, not in the cloud file:
# localconfig.vdf > WebStorage > "user-collections" (also for "hidden" and "favorite")
$localConfigFile = "$configPath\localconfig.vdf"

# -----------------------------
# FUNCTIONS
# -----------------------------
function Save-Grid($Name) {

    if (!(Test-Path $gridPath)) {
        Write-Host "Grid folder not found." -ForegroundColor Red
        exit 1
    }

    $visibleDest = Join-Path $gridSCASPath $Name
    $hiddenDest  = Join-Path $hiddenPath $Name

    $existingPath = $null

    if (Test-Path $visibleDest) { $existingPath = $visibleDest }
    elseif (Test-Path $hiddenDest) { $existingPath = $hiddenDest }

    # Handle existing grid
    if ($existingPath) {

        if (-not $override) {
            Write-Host "Grid '$Name' already exists. Use -o to override." -ForegroundColor Red
            exit 1
        }

        Write-Host "Overriding existing grid '$Name'..." -ForegroundColor Yellow
        Remove-Item $existingPath -Recurse -Force
        $dest = $existingPath
    }
    else {
        $dest = $visibleDest
    }

    Copy-Item $gridPath $dest -Recurse -ErrorAction Stop

    Write-Host "Grid '$Name' saved successfully." -ForegroundColor Green
}

function List-Grids($IncludeHidden) {

    Write-Host "Grids:"

    Get-ChildItem $gridSCASPath -Directory |
        Where-Object { $_.Name -ne ".hidden" } |
        ForEach-Object { Write-Host "  $($_.Name)" }

    if ($IncludeHidden) {
        Get-ChildItem $hiddenPath -Directory |
            ForEach-Object { Write-Host "  [HIDDEN] $($_.Name)" }
    }
}

function Hide-Grid($Name) {

    $src  = "$gridSCASPath\$Name"
    $dest = "$hiddenPath\$Name"

    if (!(Test-Path $src)) {
        Write-Host "Grid not found." -ForegroundColor Red
        exit 1
    }

    Move-Item $src $dest
    Write-Host "Grid '$Name' hidden." -ForegroundColor Yellow
}

function Unhide-Grid($Name) {

    $src  = "$hiddenPath\$Name"
    $dest = "$gridSCASPath\$Name"

    if (!(Test-Path $src)) {
        Write-Host "Hidden grid not found." -ForegroundColor Red
        exit 1
    }

    Move-Item $src $dest
    Write-Host "Grid '$Name' unhidden." -ForegroundColor Yellow
}

function Backup-CurrentGrid {
    $backupName = "backup_$(Get-Date -Format 'yyyyMMdd_HHmmss')"
    Write-Host "Creating backup: $backupName" -ForegroundColor Yellow
    Copy-Item $gridPath "$gridSCASPath\$backupName" -Recurse -ErrorAction Stop
}

function Resolve-GridPath($Name) {
    foreach ($p in @("$gridSCASPath\$Name", "$hiddenPath\$Name")) {
        if (Test-Path $p) { return $p }
    }
    throw "Grid '$Name' not found."
}

function Change-Grid($Name, $NewGridPath) {
    # Keep the current artwork in case it was never saved
    if (Test-Path $gridPath) { Backup-CurrentGrid }

    Enter-SteamEdit

    # Replace grid
    Remove-Item $gridPath -Recurse -Force -ErrorAction SilentlyContinue
    Copy-Item $NewGridPath $gridPath -Recurse -ErrorAction Stop

    # Clear cache
    Remove-Item "$steamPath\appcache\librarycache" -Recurse -Force -ErrorAction SilentlyContinue

    # switching artwork always (re)starts Steam, as before
    $script:steamStartAfter = $true
    Write-Host "Switched to grid '$Name'." -ForegroundColor Green
}

function Delete-Grid($Name) {

    # -----------------------------
    # CASE 1: ./SCAS.ps1 -delete
    # Backup current grid then delete it
    # -----------------------------
    if (-not $Name) {

        if (!(Test-Path $gridPath)) {
            Write-Host "Grid folder not found." -ForegroundColor Red
            exit 1
        }

        Backup-CurrentGrid

        Enter-SteamEdit
        Remove-Item $gridPath -Recurse -Force
        Remove-Item "$steamPath\appcache\librarycache" -Recurse -Force -ErrorAction SilentlyContinue
        $script:steamStartAfter = $true
        Exit-SteamEdit

        Write-Host "Current grid deleted." -ForegroundColor Green
        return
    }

    # -----------------------------
    # CASE 2: ./SCAS.ps1 -delete gridName
    # -----------------------------
    $gridStoragePath = "$gridSCASPath\$Name"
    $hiddenGridStoragePath = "$hiddenPath\$Name"

    if (Test-Path $gridStoragePath) {
        Remove-Item $gridStoragePath -Recurse -Force
        Write-Host "Grid '$Name' deleted." -ForegroundColor Green
        return
    }

    if (Test-Path $hiddenGridStoragePath) {
        Remove-Item $hiddenGridStoragePath -Recurse -Force
        Write-Host "Hidden grid '$Name' deleted." -ForegroundColor Green
        return
    }

    Write-Host "Grid '$Name' not found." -ForegroundColor Red
    exit 1
}

function Get-GridsSaveLocation {
    $normalizedPath = $gridSCASPath -replace '\\','/'
    $normalizedPath | Set-Clipboard
    Write-Host "Grids location copied to clipboard:" -ForegroundColor Green
    Write-Host "  $normalizedPath" -ForegroundColor Cyan
}

# ==================== STEAM GAMES: HIDE / UNHIDE ====================
# Steam keeps the "Hidden" collection in
#   userdata\<id>\config\cloudstorage\cloud-storage-namespace-1.json
# as the entry "user-collections.hidden" whose value is a JSON string
#   {"id":"hidden","name":"Hidden","added":[appids],"removed":[appids]}
# Every write below only touches the ids it was given and is verified
# afterwards; on any mismatch the backup is restored.

function Initialize-ScasHelper {
    if ("ScasAppInfo" -as [type]) { return }
    Add-Type -TypeDefinition @"
using System;
using System.Collections.Generic;
using System.IO;
using System.Text;

public static class ScasAppInfo {
    // appid -> { name, type }
    public static Dictionary<uint, string[]> Read(string path) {
        byte[] d = File.ReadAllBytes(path);
        Dictionary<uint, string[]> result = new Dictionary<uint, string[]>();
        uint magic = BitConverter.ToUInt32(d, 0);
        List<string> table = null;
        int pos;
        if (magic == 0x07564429) {
            int tp = (int)BitConverter.ToInt64(d, 8);
            uint count = BitConverter.ToUInt32(d, tp); tp += 4;
            table = new List<string>((int)count);
            for (uint i = 0; i < count; i++) table.Add(ReadCString(d, ref tp));
            pos = 16;
        } else if (magic == 0x07564428) {
            pos = 8;
        } else {
            throw new Exception("Unsupported appinfo.vdf version: 0x" + magic.ToString("X8"));
        }
        while (pos + 8 <= d.Length) {
            uint appid = BitConverter.ToUInt32(d, pos);
            if (appid == 0) break;
            uint size = BitConverter.ToUInt32(d, pos + 4);
            int start = pos + 8;
            int end = start + (int)size;
            string name = null, type = null;
            try { Parse(d, start + 60, end, table, ref name, ref type); } catch { }
            result[appid] = new string[] { name ?? "", type ?? "" };
            pos = end;
        }
        return result;
    }

    static void Parse(byte[] d, int p, int end, List<string> table, ref string name, ref string type) {
        List<string> stack = new List<string>();
        while (p < end) {
            byte t = d[p++];
            if (t == 0x08 || t == 0x0B) {
                if (stack.Count == 0) return;
                stack.RemoveAt(stack.Count - 1);
                continue;
            }
            string key = ReadKey(d, ref p, table);
            bool inCommon = stack.Count == 2
                && string.Equals(stack[0], "appinfo", StringComparison.OrdinalIgnoreCase)
                && string.Equals(stack[1], "common", StringComparison.OrdinalIgnoreCase);
            switch (t) {
                case 0x00: stack.Add(key); break;
                case 0x01: {
                    string v = ReadCString(d, ref p);
                    if (inCommon) {
                        if (string.Equals(key, "name", StringComparison.OrdinalIgnoreCase)) name = v;
                        else if (string.Equals(key, "type", StringComparison.OrdinalIgnoreCase)) type = v;
                    }
                    break;
                }
                case 0x02: case 0x03: case 0x04: case 0x06: p += 4; break;
                case 0x05: ReadWString(d, ref p); break;
                case 0x07: case 0x0A: p += 8; break;
                default: return;
            }
            if (name != null && type != null) return;
        }
    }

    static string ReadKey(byte[] d, ref int p, List<string> table) {
        if (table == null) return ReadCString(d, ref p);
        int idx = BitConverter.ToInt32(d, p); p += 4;
        return (idx >= 0 && idx < table.Count) ? table[idx] : "";
    }

    static string ReadCString(byte[] d, ref int p) {
        int s = p;
        while (p < d.Length && d[p] != 0) p++;
        string v = Encoding.UTF8.GetString(d, s, p - s);
        p++;
        return v;
    }

    static string ReadWString(byte[] d, ref int p) {
        int s = p;
        while (p + 1 < d.Length && (d[p] != 0 || d[p + 1] != 0)) p += 2;
        string v = Encoding.Unicode.GetString(d, s, p - s);
        p += 2;
        return v;
    }

    // index just past the JSON object/array that starts at 'start'
    public static int FindJsonEnd(string s, int start) {
        int depth = 0;
        bool inStr = false;
        for (int i = start; i < s.Length; i++) {
            char c = s[i];
            if (inStr) {
                if (c == '\\') i++;
                else if (c == '"') inStr = false;
                continue;
            }
            if (c == '"') inStr = true;
            else if (c == '{' || c == '[') depth++;
            else if (c == '}' || c == ']') { depth--; if (depth == 0) return i + 1; }
        }
        throw new Exception("Unterminated JSON at offset " + start);
    }
}
"@
}

function Initialize-ScasShortcuts {
    if ("ScasShortcuts" -as [type]) { return }
    Add-Type -TypeDefinition @"
using System;
using System.Collections.Generic;
using System.IO;
using System.Text;

public static class ScasShortcuts {
    // shortcut appid (unsigned, as used in collections) -> AppName
    public static Dictionary<uint, string> Read(string path) {
        byte[] d = File.ReadAllBytes(path);
        Dictionary<uint, string> result = new Dictionary<uint, string>();
        List<string> stack = new List<string>();
        int p = 0;
        uint appid = 0; bool hasId = false; string name = null, exe = null;
        while (p < d.Length) {
            byte t = d[p++];
            if (t == 0x08) {
                if (stack.Count == 0) break;
                if (stack.Count == 2) {
                    if (!hasId && exe != null && name != null)
                        appid = Crc32(Encoding.UTF8.GetBytes(exe + name)) | 0x80000000;
                    if (appid != 0) result[appid] = name ?? "";
                }
                stack.RemoveAt(stack.Count - 1);
                continue;
            }
            string key = ReadCString(d, ref p);
            bool inEntry = stack.Count == 2;
            switch (t) {
                case 0x00:
                    stack.Add(key);
                    if (stack.Count == 2) { appid = 0; hasId = false; name = null; exe = null; }
                    break;
                case 0x01: {
                    string v = ReadCString(d, ref p);
                    if (inEntry) {
                        if (string.Equals(key, "appname", StringComparison.OrdinalIgnoreCase)) name = v;
                        else if (string.Equals(key, "exe", StringComparison.OrdinalIgnoreCase)) exe = v;
                    }
                    break;
                }
                case 0x02: {
                    int iv = BitConverter.ToInt32(d, p); p += 4;
                    if (inEntry && string.Equals(key, "appid", StringComparison.OrdinalIgnoreCase)) {
                        appid = unchecked((uint)iv); hasId = true;
                    }
                    break;
                }
                case 0x03: case 0x04: case 0x06: p += 4; break;
                case 0x07: case 0x0A: p += 8; break;
                default: return result;
            }
        }
        return result;
    }

    static string ReadCString(byte[] d, ref int p) {
        int s = p;
        while (p < d.Length && d[p] != 0) p++;
        string v = Encoding.UTF8.GetString(d, s, p - s);
        p++;
        return v;
    }

    static uint Crc32(byte[] data) {
        uint crc = 0xFFFFFFFF;
        foreach (byte b in data) {
            crc ^= b;
            for (int k = 0; k < 8; k++) crc = (crc & 1) != 0 ? (crc >> 1) ^ 0xEDB88320 : crc >> 1;
        }
        return ~crc;
    }
}
"@
}

function New-IdSet($Items) {
    $set = New-Object 'System.Collections.Generic.HashSet[long]'
    foreach ($x in @($Items)) { if ($null -ne $x) { [void]$set.Add([long]$x) } }
    return ,$set
}

function Read-HiddenCollection {
    param([switch]$Optional)
    Initialize-ScasHelper
    if (-not (Test-Path $nsFile)) {
        if ($Optional) { return $null }
        throw "Steam cloud storage file not found: $nsFile"
    }
    $text = [System.IO.File]::ReadAllText($nsFile, (New-Object System.Text.UTF8Encoding $false))
    $marker = '["' + $hiddenKey + '",'
    $i = $text.IndexOf($marker)
    if ($i -lt 0) {
        if ($Optional) { return $null }
        throw "Hidden collection not found. Hide any one game in Steam once (right-click > Manage > Hide this game), then try again."
    }
    $objStart = $text.IndexOf('{', $i + $marker.Length)
    $objEnd   = [ScasAppInfo]::FindJsonEnd($text, $objStart)
    $entryText = $text.Substring($objStart, $objEnd - $objStart)
    $entry = $entryText | ConvertFrom-Json
    $inner = $entry.value | ConvertFrom-Json
    $added   = New-Object 'System.Collections.Generic.List[long]'
    $removed = New-Object 'System.Collections.Generic.List[long]'
    foreach ($x in @($inner.added))   { if ($null -ne $x) { $added.Add([long]$x) } }
    foreach ($x in @($inner.removed)) { if ($null -ne $x) { $removed.Add([long]$x) } }
    return [pscustomobject]@{
        Text = $text; Start = $objStart; End = $objEnd; EntryText = $entryText
        Entry = $entry; Inner = $inner; Added = $added; Removed = $removed
    }
}

function Write-HiddenCollection($Col) {
    # rebuild the inner JSON keeping the original property order
    $parts = @()
    foreach ($p in $Col.Inner.PSObject.Properties) {
        $k = ConvertTo-Json -InputObject $p.Name -Compress
        if ($p.Name -eq "added")       { $v = "[" + ($Col.Added -join ",") + "]" }
        elseif ($p.Name -eq "removed") { $v = "[" + ($Col.Removed -join ",") + "]" }
        else                           { $v = ConvertTo-Json -InputObject $p.Value -Compress -Depth 10 }
        $parts += "$k`:$v"
    }
    $innerJson = "{" + ($parts -join ",") + "}"
    $valueJson = ConvertTo-Json -InputObject $innerJson -Compress
    $ts = [string][long]([DateTimeOffset]::UtcNow.ToUnixTimeSeconds())

    $entry = $Col.EntryText
    $entry = ([regex]'"timestamp":\d+').Replace($entry, { param($m) '"timestamp":' + $ts }, 1)
    $entry = ([regex]'"value":"(?:[^"\\]|\\.)*"').Replace($entry, { param($m) '"value":' + $valueJson }, 1)

    $newText = $Col.Text.Substring(0, $Col.Start) + $entry + $Col.Text.Substring($Col.End)
    [System.IO.File]::WriteAllText($nsFile, $newText, (New-Object System.Text.UTF8Encoding $false))
}

function Set-CloudModified {
    $keys = @()
    if (Test-Path $nsModFile) {
        $raw = [System.IO.File]::ReadAllText($nsModFile).Trim()
        if ($raw) { $keys = @(ConvertFrom-Json $raw | ForEach-Object { $_ } | Where-Object { $_ -is [string] -and $_ }) }
    }
    if ($keys -notcontains $hiddenKey) { $keys += $hiddenKey }
    $json = "[" + (($keys | ForEach-Object { ConvertTo-Json -InputObject ([string]$_) -Compress }) -join ",") + "]"
    [System.IO.File]::WriteAllText($nsModFile, $json, (New-Object System.Text.UTF8Encoding $false))
}

# ---------- local collections (non-Steam shortcuts) ----------
# Steam splits every collection: Steam games go to the cloud file, shortcuts
# go to localconfig.vdf as escaped JSON {"<collectionId>":{"id","added","removed"}}.
# On load Steam uses cloud.added + local.added.

function Read-LocalCollections {
    $map = [ordered]@{}
    $res = [pscustomobject]@{ Text = $null; Start = -1; End = -1; Map = $map }
    if (-not (Test-Path $localConfigFile)) { return $res }
    $text = [System.IO.File]::ReadAllText($localConfigFile, (New-Object System.Text.UTF8Encoding $false))
    $res.Text = $text
    $ms = [regex]::Matches($text, '(?m)^[ \t]*"user-collections"[ \t]+"')
    if ($ms.Count -eq 0) { return $res }
    if ($ms.Count -gt 1) { throw "localconfig.vdf has $($ms.Count) 'user-collections' keys; not touching it." }
    $s = $ms[0].Index + $ms[0].Length
    $e = $s
    while ($e -lt $text.Length -and $text[$e] -ne '"') { if ($text[$e] -eq '\') { $e++ }; $e++ }
    if ($e -ge $text.Length) { throw "localconfig.vdf: unterminated 'user-collections' value." }
    $res.Start = $s; $res.End = $e
    $json = ([regex]'\\(.)').Replace($text.Substring($s, $e - $s), '$1')   # VDF unescape, one pass
    if ($json.Trim()) {
        $obj = ConvertFrom-Json $json
        foreach ($p in $obj.PSObject.Properties) {
            $added   = New-Object 'System.Collections.Generic.List[long]'
            $removed = New-Object 'System.Collections.Generic.List[long]'
            foreach ($x in @($p.Value.added))   { if ($null -ne $x) { $added.Add([long]$x) } }
            foreach ($x in @($p.Value.removed)) { if ($null -ne $x) { $removed.Add([long]$x) } }
            $map[$p.Name] = [pscustomobject]@{ Raw = $p.Value; Added = $added; Removed = $removed }
        }
    }
    return $res
}

function Get-LocalCollection($Lc, [string]$Id) {
    if (-not $Lc.Map.Contains($Id)) {
        $Lc.Map[$Id] = [pscustomobject]@{
            Raw = [pscustomobject]@{ id = $Id; added = @(); removed = @() }
            Added = (New-Object 'System.Collections.Generic.List[long]')
            Removed = (New-Object 'System.Collections.Generic.List[long]')
        }
    }
    return $Lc.Map[$Id]
}

function ConvertTo-LocalCollectionsValue($Lc) {
    $entries = @()
    foreach ($id in $Lc.Map.Keys) {
        $c = $Lc.Map[$id]
        # Steam drops entries without shortcuts
        if ($c.Added.Count + $c.Removed.Count -eq 0) { continue }
        $parts = @()
        foreach ($p in $c.Raw.PSObject.Properties) {
            $k = ConvertTo-Json -InputObject $p.Name -Compress
            if ($p.Name -eq "added")       { $v = "[" + ($c.Added -join ",") + "]" }
            elseif ($p.Name -eq "removed") { $v = "[" + ($c.Removed -join ",") + "]" }
            else                           { $v = ConvertTo-Json -InputObject $p.Value -Compress -Depth 10 }
            $parts += "$k`:$v"
        }
        $entries += (ConvertTo-Json -InputObject ([string]$id) -Compress) + ":{" + ($parts -join ",") + "}"
    }
    $json = "{" + ($entries -join ",") + "}"
    return $json.Replace('\', '\\').Replace('"', '\"')
}

function Write-LocalCollections($Lc) {
    if ($null -eq $Lc.Text) { throw "localconfig.vdf not found: $localConfigFile" }
    $value = ConvertTo-LocalCollectionsValue $Lc
    if ($Lc.Start -ge 0) {
        $newText = $Lc.Text.Substring(0, $Lc.Start) + $value + $Lc.Text.Substring($Lc.End)
    } else {
        # no key yet: add it as the first line of the WebStorage section
        $m = [regex]::Match($Lc.Text, '(?m)^([ \t]*)"WebStorage"[ \t]*\r?\n[ \t]*\{[ \t]*\r?\n')
        if (-not $m.Success) { throw "localconfig.vdf has no WebStorage section; open Steam once and try again." }
        $nl = if ($m.Value.Contains("`r`n")) { "`r`n" } else { "`n" }
        $line = $m.Groups[1].Value + "`t`"user-collections`"`t`t`"" + $value + "`"" + $nl
        $at = $m.Index + $m.Length
        $newText = $Lc.Text.Substring(0, $at) + $line + $Lc.Text.Substring($at)
    }
    [System.IO.File]::WriteAllText($localConfigFile, $newText, (New-Object System.Text.UTF8Encoding $false))
}

# Hidden = cloud hidden.added + local hidden.added (same as Steam)
function Get-HiddenIdSet {
    $set = New-IdSet @()
    $col = Read-HiddenCollection -Optional
    if ($col) { foreach ($x in $col.Added) { [void]$set.Add($x) } }
    $lc = Read-LocalCollections
    if ($lc.Map.Contains("hidden")) { foreach ($x in $lc.Map["hidden"].Added) { [void]$set.Add($x) } }
    return ,$set
}

function Backup-CloudStorage {
    $dir = Join-Path $gameBackupPath (Get-Date -Format "yyyyMMdd_HHmmss_fff")
    New-Item -ItemType Directory -Path $dir -Force | Out-Null
    Copy-Item $nsFile $dir -Force
    if (Test-Path $nsModFile) { Copy-Item $nsModFile $dir -Force }
    if (Test-Path $localConfigFile) { Copy-Item $localConfigFile $dir -Force }
    Get-ChildItem $gameBackupPath -Directory | Sort-Object Name -Descending |
        Select-Object -Skip 10 | Remove-Item -Recurse -Force
    return $dir
}

function Restore-CloudStorage($Dir) {
    Copy-Item (Join-Path $Dir (Split-Path $nsFile -Leaf)) $nsFile -Force
    $mod = Join-Path $Dir (Split-Path $nsModFile -Leaf)
    if (Test-Path $mod) { Copy-Item $mod $nsModFile -Force }
    elseif (Test-Path $nsModFile) { Remove-Item $nsModFile -Force }
    $lcf = Join-Path $Dir (Split-Path $localConfigFile -Leaf)
    if (Test-Path $lcf) { Copy-Item $lcf $localConfigFile -Force }
}

# One stop/start of Steam per run, however many changes are combined.
$script:steamStopped    = $false
$script:steamStartAfter = $false
function Enter-SteamEdit {
    if ($script:steamStopped) { return }
    if (Stop-SteamForEdit) { $script:steamStartAfter = $true }
    $script:steamStopped = $true
}
function Exit-SteamEdit {
    if ($script:steamStartAfter) {
        Write-Host "Starting Steam..." -ForegroundColor Yellow
        Start-Process "$steamPath\steam.exe"
        $script:steamStartAfter = $false
    }
}

function Stop-SteamForEdit {
    if (-not (Get-Process steam -ErrorAction SilentlyContinue)) { return $false }
    Write-Host "Closing Steam..." -ForegroundColor Yellow
    Start-Process "$steamPath\steam.exe" -ArgumentList "-shutdown"
    $sw = [Diagnostics.Stopwatch]::StartNew()
    while ((Get-Process steam -ErrorAction SilentlyContinue) -and $sw.Elapsed.TotalSeconds -lt 30) {
        Start-Sleep -Milliseconds 500
    }
    if (Get-Process steam -ErrorAction SilentlyContinue) {
        Get-Process steam -ErrorAction SilentlyContinue | Stop-Process -Force
    }
    Start-Sleep -Seconds 1
    return $true
}

function Update-HiddenGames([long[]]$ToHide, [long[]]$ToUnhide) {
    $ToHide   = @($ToHide   | Where-Object { $_ -gt 0 } | Sort-Object -Unique)
    $ToUnhide = @($ToUnhide | Where-Object { $_ -gt 0 } | Sort-Object -Unique)
    if ($ToHide.Count -eq 0 -and $ToUnhide.Count -eq 0) {
        Write-Host "No games given. Nothing changed." -ForegroundColor Yellow
        return
    }
    $both = @($ToHide | Where-Object { $ToUnhide -contains $_ })
    if ($both.Count -gt 0) { throw "Ids both hidden and unhidden in one call: $($both -join ', ')" }

    # dry check while Steam may still be running
    Read-HiddenCollection | Out-Null   # fails early if the cloud hidden entry is missing
    $set = Get-HiddenIdSet
    $hideNow   = @($ToHide   | Where-Object { -not $set.Contains($_) })
    $unhideNow = @($ToUnhide | Where-Object { $set.Contains($_) })
    foreach ($id in @($ToHide   | Where-Object { $hideNow   -notcontains $_ })) { Write-Host "Already hidden:  $id $(Get-GameName $id)" -ForegroundColor DarkGray }
    foreach ($id in @($ToUnhide | Where-Object { $unhideNow -notcontains $_ })) { Write-Host "Already visible: $id $(Get-GameName $id)" -ForegroundColor DarkGray }
    if ($hideNow.Count -eq 0 -and $unhideNow.Count -eq 0) {
        Write-Host "Nothing to change." -ForegroundColor Green
        return
    }

    Enter-SteamEdit
    $backup = $null
    try {
        # re-read: Steam may have flushed the files while closing
        $col = Read-HiddenCollection
        $lc  = Read-LocalCollections
        $lh  = if ($lc.Map.Contains("hidden")) { $lc.Map["hidden"] } else { $null }
        $before = New-IdSet $col.Added
        if ($lh) { foreach ($x in $lh.Added) { [void]$before.Add($x) } }
        $beforeCount = $before.Count

        $expected = New-IdSet $before
        foreach ($id in $ToHide)   { [void]$expected.Add($id) }
        foreach ($id in $ToUnhide) { [void]$expected.Remove($id) }

        $backup = Backup-CloudStorage

        # Steam games -> cloud hidden entry, non-Steam shortcuts -> localconfig.vdf
        $cloudChanged = $false; $localChanged = $false
        foreach ($id in $ToHide) {
            if ($before.Contains($id)) { continue }
            if (Test-ShortcutId $id) {
                $lh = Get-LocalCollection $lc "hidden"
                $lh.Added.Add($id)
                [void]$lh.Removed.RemoveAll([Predicate[long]]{ param($x) $x -eq $id })
                $localChanged = $true
            } else {
                $col.Added.Add($id)
                [void]$col.Removed.RemoveAll([Predicate[long]]{ param($x) $x -eq $id })
                $cloudChanged = $true
            }
        }
        foreach ($id in $ToUnhide) {
            # remove from both places: older Steam versions kept shortcuts in the cloud entry too
            if ($col.Added.Contains($id)) {
                [void]$col.Added.RemoveAll([Predicate[long]]{ param($x) $x -eq $id })
                if (-not $col.Removed.Contains($id)) { $col.Removed.Add($id) }
                $cloudChanged = $true
            }
            if ($lh -and $lh.Added.Contains($id)) {
                [void]$lh.Added.RemoveAll([Predicate[long]]{ param($x) $x -eq $id })
                $localChanged = $true
            }
        }

        if ($cloudChanged) { Write-HiddenCollection $col; Set-CloudModified }
        if ($localChanged) { Write-LocalCollections $lc }

        # ---- verify: only the requested ids changed, nothing else ----
        $check = Read-HiddenCollection
        $lc2   = Read-LocalCollections
        $after = New-IdSet $check.Added
        if ($lc2.Map.Contains("hidden")) { foreach ($x in $lc2.Map["hidden"].Added) { [void]$after.Add($x) } }
        $problems = @()
        if (-not $cloudChanged -and $check.Text -ne $col.Text) { $problems += "cloud file changed unexpectedly" }
        if (-not $localChanged -and $lc2.Text -ne $lc.Text) { $problems += "localconfig.vdf changed unexpectedly" }
        if ($localChanged) {
            if ($lc.Start -ge 0) {
                if ($lc2.Text.Substring(0, $lc2.Start) -ne $lc.Text.Substring(0, $lc.Start) -or
                    $lc2.Text.Substring($lc2.End) -ne $lc.Text.Substring($lc.End)) { $problems += "localconfig.vdf changed outside 'user-collections'" }
            } else {
                $stripped = ([regex]'(?m)^[ \t]*"user-collections"[ \t]+"[^\r\n]*\r?\n').Replace($lc2.Text, "", 1)
                if ($stripped -ne $lc.Text) { $problems += "localconfig.vdf changed outside the new 'user-collections' line" }
            }
            foreach ($k in $lc.Map.Keys) {
                if ($k -eq "hidden") { continue }
                $a = New-IdSet $lc.Map[$k].Added
                $b = if ($lc2.Map.Contains($k)) { New-IdSet $lc2.Map[$k].Added } else { New-IdSet @() }
                if (-not $a.SetEquals($b)) { $problems += "local collection '$k' changed" }
            }
        }
        if (-not $after.SetEquals($expected)) { $problems += "hidden set differs from expected" }
        $changed = @($after | Where-Object { -not $before.Contains($_) }) + @($before | Where-Object { -not $after.Contains($_) })
        $allowed = New-IdSet (@($ToHide) + @($ToUnhide))
        $extra = @($changed | Where-Object { -not $allowed.Contains($_) })
        if ($extra.Count -gt 0) { $problems += "unexpected ids changed: $($extra -join ', ')" }
        if ([math]::Abs($after.Count - $beforeCount) -gt $allowed.Count) { $problems += "hidden count jumped from $beforeCount to $($after.Count)" }
        if ($check.Text.Substring(0, $check.Start) -ne $col.Text.Substring(0, $col.Start) -or
            $check.Text.Substring($check.End) -ne $col.Text.Substring($col.End)) { $problems += "data outside the hidden entry changed" }

        if ($problems.Count -gt 0) {
            Restore-CloudStorage $backup
            throw "Safety check failed, original file restored: $($problems -join '; ')"
        }

        foreach ($id in $hideNow)   { Write-Host "Hidden:   $id $(Get-GameName $id)" -ForegroundColor Green }
        foreach ($id in $unhideNow) { Write-Host "Unhidden: $id $(Get-GameName $id)" -ForegroundColor Green }
        Write-Host "Hidden games: $beforeCount -> $($after.Count). Backup: $backup" -ForegroundColor DarkGray
    }
    finally {
        # starting Steam again is left to Exit-SteamEdit, so combined changes restart it once
    }
}

# ---------- library ----------

function Get-SteamLibraryFolders {
    $folders = @($steamPath)
    $vdf = "$steamPath\steamapps\libraryfolders.vdf"
    if (Test-Path $vdf) {
        foreach ($m in [regex]::Matches((Get-Content $vdf -Raw), '"path"\s+"([^"]+)"')) {
            $folders += $m.Groups[1].Value -replace '\\\\', '\'
        }
    }
    return @($folders | Select-Object -Unique)
}

function Get-InstalledGames {
    $map = @{}
    foreach ($lib in Get-SteamLibraryFolders) {
        $apps = Join-Path $lib "steamapps"
        if (-not (Test-Path $apps)) { continue }
        foreach ($f in Get-ChildItem $apps -Filter "appmanifest_*.acf" -ErrorAction SilentlyContinue) {
            $t = Get-Content $f.FullName -Raw
            $id = [regex]::Match($t, '"appid"\s+"(\d+)"').Groups[1].Value
            $nm = [regex]::Match($t, '"name"\s+"([^"]*)"').Groups[1].Value
            if ($id) { $map[[long]$id] = $nm }
        }
    }
    return $map
}

$script:appInfoCache = $null
function Get-AppInfoData {
    if ($null -eq $script:appInfoCache) {
        Initialize-ScasHelper
        $file = "$steamPath\appcache\appinfo.vdf"
        $script:appInfoCache = New-Object 'System.Collections.Generic.Dictionary[uint32,string[]]'
        if (Test-Path $file) {
            try { $script:appInfoCache = [ScasAppInfo]::Read($file) }
            catch { Write-Host "Could not read appinfo.vdf: $($_.Exception.Message)" -ForegroundColor Yellow }
        }
    }
    return $script:appInfoCache
}

$script:shortcutCache = $null
function Get-ShortcutNames {
    # non-Steam games: userdata\<id>\config\shortcuts.vdf
    if ($null -eq $script:shortcutCache) {
        Initialize-ScasShortcuts
        $file = "$configPath\shortcuts.vdf"
        $script:shortcutCache = New-Object 'System.Collections.Generic.Dictionary[uint32,string]'
        if (Test-Path $file) {
            try { $script:shortcutCache = [ScasShortcuts]::Read($file) }
            catch { Write-Host "Could not read shortcuts.vdf: $($_.Exception.Message)" -ForegroundColor Yellow }
        }
    }
    return $script:shortcutCache
}

function Test-ShortcutId([long]$Id) { return $Id -gt [int32]::MaxValue -and $Id -le [uint32]::MaxValue }

function Get-GameName([long]$Id) {
    $info = Get-AppInfoData
    if ($Id -le [uint32]::MaxValue -and $info.ContainsKey([uint32]$Id)) { return $info[[uint32]$Id][0] }
    if (Test-ShortcutId $Id) {
        $sc = Get-ShortcutNames
        if ($sc.ContainsKey([uint32]$Id)) { return "$($sc[[uint32]$Id]) [non-Steam]" }
        return "(non-Steam shortcut, not in library)"
    }
    return ""
}

function Get-LibraryGames {
    $info      = Get-AppInfoData
    $shortcuts = Get-ShortcutNames
    $installed = Get-InstalledGames
    $hidden    = Get-HiddenIdSet

    $ids = New-IdSet @()
    $cache = "$steamPath\appcache\librarycache"
    if (Test-Path $cache) {
        foreach ($d in Get-ChildItem $cache -ErrorAction SilentlyContinue) {
            $n = [regex]::Match($d.Name, '^\d+').Value
            if ($n) { [void]$ids.Add([long]$n) }
        }
    }
    foreach ($k in $installed.Keys) { [void]$ids.Add([long]$k) }
    foreach ($k in $hidden)         { [void]$ids.Add($k) }
    foreach ($k in $shortcuts.Keys) { [void]$ids.Add([long]$k) }

    $keepTypes = @("game", "application", "demo", "mod", "tool", "shortcut", "")
    $list = foreach ($id in $ids) {
        $name = ""; $type = ""
        if ($id -le [uint32]::MaxValue -and $info.ContainsKey([uint32]$id)) {
            $name = $info[[uint32]$id][0]; $type = $info[[uint32]$id][1].ToLower()
        }
        if (-not $name -and $installed.ContainsKey($id)) { $name = $installed[$id] }
        if (-not $name -and (Test-ShortcutId $id)) {
            $type = "shortcut"
            $name = if ($shortcuts.ContainsKey([uint32]$id)) { $shortcuts[[uint32]$id] } else { "(non-Steam shortcut, not in library)" }
        }
        $isHidden = $hidden.Contains($id)
        if (-not $isHidden -and $keepTypes -notcontains $type) { continue }
        if (-not $isHidden -and -not $name) { continue }
        [pscustomobject]@{
            AppId     = $id
            Name      = $name
            Type      = $type
            Installed = $installed.ContainsKey($id)
            Hidden    = $isHidden
        }
    }
    return @($list | Sort-Object Name, AppId)
}

function Resolve-GameIds([string[]]$Tokens) {
    $tokens = @($Tokens | ForEach-Object { $_ -split ',' } | ForEach-Object { $_.Trim() } | Where-Object { $_ })
    $ids = @()
    $library = $null
    foreach ($t in $tokens) {
        if ($t -match '^\d+$') { $ids += [long]$t; continue }
        if ($null -eq $library) { $library = Get-LibraryGames }
        $exact = @($library | Where-Object { $_.Name -ieq $t })
        $match = @(if ($exact.Count -gt 0) { $exact } else { $library | Where-Object { $_.Name -like "*$t*" } })
        if ($match.Count -eq 1) { $ids += [long]$match[0].AppId; continue }
        if ($match.Count -eq 0) { throw "No game matches '$t'." }
        Write-Host "'$t' matches $($match.Count) games, use the appid instead:" -ForegroundColor Yellow
        $match | Select-Object -First 20 | Format-Table AppId, Name, Hidden -AutoSize | Out-Host
        throw "Ambiguous name '$t'."
    }
    return $ids
}

function List-HiddenGames {
    Read-HiddenCollection | Out-Null   # clear error if the cloud hidden entry is missing
    $hidden = Get-HiddenIdSet
    $rows = foreach ($id in $hidden) { [pscustomobject]@{ AppId = $id; Name = (Get-GameName $id) } }
    Write-Host "Hidden games: $($hidden.Count)" -ForegroundColor Cyan
    $rows | Sort-Object Name | Format-Table -AutoSize | Out-Host
}

# ---------- user collections ----------
# Every collection is an entry "user-collections.<id>" in the same file:
#   {"id":"uc-...","name":"...","added":[appids],"removed":[appids]}
# Dynamic collections also carry "filterSpec"; their members are computed
# by Steam from the filter, so SCAS does not support them.

function Get-UserCollections {
    if (-not (Test-Path $nsFile)) { throw "Steam cloud storage file not found: $nsFile" }
    $text = [System.IO.File]::ReadAllText($nsFile, (New-Object System.Text.UTF8Encoding $false))
    $entries = ConvertFrom-Json $text   # assign first: PS 5.1 emits the array as one object
    $local = (Read-LocalCollections).Map   # non-Steam members are stored per machine
    $list = foreach ($e in $entries) {
        $key = [string]$e[0]
        if (-not $key.StartsWith("user-collections.") -or $key -eq $hiddenKey) { continue }
        $meta = $e[1]
        if ($meta.is_deleted -or -not $meta.value) { continue }
        try { $v = $meta.value | ConvertFrom-Json } catch { continue }
        $added = New-IdSet @($v.added)
        if ($v.id -and $local.Contains([string]$v.id)) { foreach ($x in $local[[string]$v.id].Added) { [void]$added.Add($x) } }
        [pscustomobject]@{
            Name    = [string]$v.name
            Id      = [string]$v.id
            Dynamic = [bool]$v.filterSpec
            Added   = @($added)
        }
    }
    return @($list | Sort-Object Name)
}

function Resolve-Collection([string]$Name) {
    $all = Get-UserCollections
    # exact, case-sensitive only: this drives bulk changes, never guess
    $match = @($all | Where-Object { $_.Name -ceq $Name -or $_.Id -ceq $Name })
    if ($match.Count -ne 1) {
        $why = if ($match.Count -eq 0) { "No collection named exactly '$Name'." } else { "'$Name' matches $($match.Count) collections, use the Id instead." }
        Write-Host $why -ForegroundColor Yellow
        $near = @($all | Where-Object { $_.Name -ieq $Name })
        if ($match.Count -eq 0 -and $near.Count -gt 0) { Write-Host "Did you mean: $(($near | ForEach-Object { "'$($_.Name)'" }) -join ', ')? (names are case-sensitive)" -ForegroundColor Yellow }
        Write-Host "Collections:" -ForegroundColor Cyan
        $all | Format-Table Name, Id, @{ n = "Games"; e = { $_.Added.Count } }, Dynamic -AutoSize | Out-Host
        throw "Collection not resolved: '$Name'."
    }
    $c = $match[0]
    if ($c.Dynamic) { throw "'$($c.Name)' is a dynamic collection (filter based). Only regular collections are supported." }
    return $c
}

# Resolves a collection and asks y/N. Returns its ids, or $null when cancelled.
function Get-ConfirmedCollectionIds([string]$Name, [bool]$Hide) {
    $c = Resolve-Collection $Name
    $ids = @($c.Added | Sort-Object -Unique)
    if ($ids.Count -eq 0) { Write-Host "Collection '$($c.Name)' is empty." -ForegroundColor Yellow; return ,@() }
    $verb = if ($Hide) { "Hide" } else { "Unhide" }
    $answer = Read-Host "$verb $($ids.Count) games of collection '$($c.Name)' ($($c.Id))? Steam restarts if open. [y/N]"
    # positive check on a string: Read-Host returns $null without input, and $null -notmatch is not $true
    if (-not ("$answer".Trim() -match '^(y|yes)$')) { return $null }
    return ,$ids
}

# -c / -hg / -ug / -hc / -uc in any combination: everything is resolved and
# confirmed first, then Steam is stopped once, all changes applied, started once.
function Invoke-Apply {
    if (-not ($change -or $hidegame -or $unhidegame -or $hidecollection -or $unhidecollection)) { Show-Help; return }

    $newGridPath = if ($change) { Resolve-GridPath $change } else { $null }
    $toHide   = @(if ($hidegame)   { Resolve-GameIds $hidegame })
    $toUnhide = @(if ($unhidegame) { Resolve-GameIds $unhidegame })
    if ($hidecollection) {
        $ids = Get-ConfirmedCollectionIds $hidecollection $true
        if ($null -eq $ids) { Write-Host "Cancelled. Nothing changed." -ForegroundColor Yellow; return }
        $toHide += $ids
    }
    if ($unhidecollection) {
        $ids = Get-ConfirmedCollectionIds $unhidecollection $false
        if ($null -eq $ids) { Write-Host "Cancelled. Nothing changed." -ForegroundColor Yellow; return }
        $toUnhide += $ids
    }

    try {
        if ($toHide.Count + $toUnhide.Count -gt 0) { Update-HiddenGames $toHide $toUnhide }
        if ($newGridPath) { Change-Grid $change $newGridPath }
    }
    finally { Exit-SteamEdit }
}

function List-Collections {
    $hidden = Get-HiddenIdSet
    $rows = foreach ($c in Get-UserCollections) {
        [pscustomobject]@{
            Name     = $c.Name
            Id       = $c.Id
            Type     = if ($c.Dynamic) { "dynamic" } else { "regular" }
            Games    = $c.Added.Count
            Hidden   = @($c.Added | Where-Object { $hidden.Contains($_) }).Count
            NonSteam = @($c.Added | Where-Object { Test-ShortcutId $_ }).Count
        }
    }
    Write-Host "Collections: $(@($rows).Count)  (only 'regular' ones can be used with -hc / -uc)" -ForegroundColor Cyan
    $rows | Format-Table -AutoSize | Out-Host
}

function Show-GamePicker {
    $picked = @(Get-LibraryGames | Out-GridView -Title "SCAS - select games to TOGGLE hidden (Ctrl/Shift for multiple)" -PassThru)
    if ($picked.Count -eq 0) { Write-Host "Nothing selected." -ForegroundColor Yellow; return }
    $hide   = @($picked | Where-Object { -not $_.Hidden } | ForEach-Object { [long]$_.AppId })
    $unhide = @($picked | Where-Object { $_.Hidden }      | ForEach-Object { [long]$_.AppId })
    try { Update-HiddenGames $hide $unhide } finally { Exit-SteamEdit }
}

function Export-GameList([string]$OutFile) {
    if (-not $OutFile) { $OutFile = "$steamPath\userdata\SCAS_games.json" }
    $games = Get-LibraryGames
    $json = ConvertTo-Json -InputObject @($games) -Depth 3
    [System.IO.File]::WriteAllText($OutFile, $json, (New-Object System.Text.UTF8Encoding $false))
    $h = @($games | Where-Object { $_.Hidden }).Count
    Write-Host "Exported $($games.Count) games ($h hidden) to:" -ForegroundColor Green
    Write-Host "  $OutFile"
    Write-Host "Read-only: nothing in Steam was changed." -ForegroundColor DarkGray
}

function Show-Help {
    Write-Host ""
    Write-Host "SCAS - Steam Curation And Styling"
    Write-Host ""
    Write-Host "USAGE:"
    Write-Host "  SCAS.ps1 [command] [options]"
    Write-Host ""
    Write-Host "COMMANDS:"
    Write-Host "  -help,   -h                 Show this help"
    Write-Host ""
    Write-Host "  -save,   -s   <name>        Save current grid"
    Write-Host "           -o                 Override if name exists (use with -save)"
    Write-Host ""
    Write-Host "  -list,   -l                 List visible grids"
    Write-Host "           -a                 Include hidden grids (use with -list)"
    Write-Host ""
    Write-Host "  -change, -c   <name>        Switch to a grid"
    Write-Host ""
    Write-Host "  -delete, -d                 Backup and delete current grid"
    Write-Host "  -delete, -d   <name>        Delete a specific grid"
    Write-Host ""
    Write-Host "  -hide         <name>        Hide a grid"
    Write-Host "  -unhide       <name>        Unhide a grid"
    Write-Host ""
    Write-Host "  -sloc,   -sl                Show grids save location"
    Write-Host ""
    Write-Host "STEAM GAMES (only the listed games are changed; Steam restarts if open):"
    Write-Host "  -dumpgames,  -dg [-path <file>]  Export all games + ids to JSON (read-only)"
    Write-Host "  -hidegame,   -hg <ids|names>     Hide games (comma separated)"
    Write-Host "  -unhidegame, -ug <ids|names>     Unhide games (comma separated)"
    Write-Host "  -listgames,  -lg                 List hidden games"
    Write-Host "  -games,      -g                  Pick games to toggle in a grid view"
    Write-Host "  (non-Steam shortcuts work too, by appid or by name; their hidden state"
    Write-Host "   is stored per PC in config\localconfig.vdf, which is backed up too)"
    Write-Host ""
    Write-Host "COLLECTIONS (regular collections only, not dynamic):"
    Write-Host "  -listcollections,  -lc           List collections (games / hidden / non-Steam)"
    Write-Host "  -hidecollection,   -hc <name>    Hide every game in a collection"
    Write-Host "  -unhidecollection, -uc <name>    Unhide every game in a collection"
    Write-Host "  (name must match exactly, case-sensitive; the collection Id also works; asks y/N first)"
    Write-Host ""
    Write-Host "COMBINING: -c, -hg, -ug, -hc and -uc can be used together; Steam restarts only once."
    Write-Host ""
    Write-Host "EXAMPLES:"
    Write-Host "  ./SCAS.ps1 -s clean_grid"
    Write-Host "  ./SCAS.ps1 -l"
    Write-Host "  ./SCAS.ps1 -l -a"
    Write-Host "  ./SCAS.ps1 -c clean_grid"
    Write-Host "  ./SCAS.ps1 -d"
    Write-Host "  ./SCAS.ps1 -d clean_grid"
    Write-Host "  ./SCAS.ps1 -dg"
    Write-Host "  ./SCAS.ps1 -hg 730,570"
    Write-Host "  ./SCAS.ps1 -ug `"Counter-Strike 2`""
    Write-Host "  ./SCAS.ps1 -lc"
    Write-Host "  ./SCAS.ps1 -hc retro"
    Write-Host "  ./SCAS.ps1 -uc `"retro`""
    Write-Host "  ./SCAS.ps1 -c clean_grid -uc retro -hc work"
    Write-Host ""
}

# -----------------------------
# PARAMETER ROUTING
# -----------------------------
switch ($PSCmdlet.ParameterSetName) {
    "List"            { List-Grids $all }
    "Save"            { Save-Grid $name }
    "Hide"            { Hide-Grid $hide }
    "Unhide"          { Unhide-Grid $unhide }
    "Apply"           { Invoke-Apply }
    "Delete"          { Delete-Grid $name }
    "StorageLocation" { Get-GridsSaveLocation }
    "DumpGames"       { Export-GameList $path }
    "ListGames"       { List-HiddenGames }
    "ListCollections" { List-Collections }
    "PickGames"       { Show-GamePicker }
    "Help"            { Show-Help }
    default           { Show-Help }
}
