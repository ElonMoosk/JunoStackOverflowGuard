#requires -Version 5.1
<#
Juno StackOverflowGuard 1.0
---------------------------
Watches the Juno: New Origins (SimpleRockets 2) Player.log / Player-prev.log for a
stack-overflow crash ("StackOverflowException" / "The requested operation caused a
stack overflow").  When such a crash is detected AND the game process is not running,
the designer's editor craft (UserData/CraftDesigns/<editorCraftId>.xml) is backed up
and atomically replaced with the bundled stock "Wasp 3.1" craft, so the next launch
opens the designer normally instead of crashing again.

Design notes:
- Only acts when the game is NOT running; never touches a running game.
- Never touches other craft files, ISD live craft, GameState.xml or Settings.xml.
- Backs up the current editor craft first; aborts if the backup cannot be verified.
- Content-hash keyed state so the same crash log is handled only once.
- Read-only status mode:  StackOverflowGuard.ps1 -Status
- One-shot check (tests / manual):  StackOverflowGuard.ps1 -Once -NoMutex
#>
[CmdletBinding()]
param(
    [string]$ConfigPath,
    [switch]$Once,
    [switch]$Status,
    [switch]$NoMutex,
    [int]$MaxLoops = 0
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version 2.0

$script:GuardVersion = '1.0'
$script:ScriptDir = $PSScriptRoot
$script:LogConsole = $false
$script:Utf8NoBom = New-Object System.Text.UTF8Encoding($false)
$script:LoggedOnce = @{}
$script:Cfg = $null
# NOTE: do not reset $script:ConfigPath here - it is the bound script parameter

$script:ConfigDir = $null
$script:UserDataRoot = $null
$script:LogFile = $null
$script:LogRotateBytes = 1048576
$script:StateFile = $null
$script:BackupsDir = $null
$script:PayloadPath = $null
$script:CraftDesignsDir = $null
$script:SettingsPath = $null
$script:GameStatesDir = $null
$script:State = $null
$script:Mutex = $null
$script:MutexHeld = $false

# ---------------------------------------------------------------- basic helpers

function Get-JsonProp {
    param($Obj, [string]$Name)
    if ($null -eq $Obj) { return $null }
    if ($Obj -is [System.Collections.IDictionary]) {
        if ($Obj.Contains($Name)) { return $Obj[$Name] }
        return $null
    }
    $p = $Obj.PSObject.Properties[$Name]
    if ($null -eq $p) { return $null }
    return $p.Value
}

function Get-Cfg {
    param([string]$Name, $Default)
    $v = Get-JsonProp $script:Cfg $Name
    if ($null -eq $v) { return $Default }
    return $v
}

function Resolve-FullPath {
    param([string]$Base, [string]$Path)
    if ([System.IO.Path]::IsPathRooted($Path)) { return [System.IO.Path]::GetFullPath($Path) }
    return [System.IO.Path]::GetFullPath((Join-Path $Base $Path))
}

function Write-Log {
    param([string]$Level, [string]$Message)
    $ts = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss')
    $line = '[' + $ts + '] [' + $Level + '] ' + $Message
    if ($script:LogConsole) { Write-Output $line }
    if ($null -eq $script:LogFile) { return }
    try {
        $fi = New-Object System.IO.FileInfo($script:LogFile)
        if ($fi.Exists -and $fi.Length -ge $script:LogRotateBytes) {
            $old = $script:LogFile + '.1'
            if (Test-Path -LiteralPath $old) { Remove-Item -LiteralPath $old -Force -ErrorAction SilentlyContinue }
            Move-Item -LiteralPath $script:LogFile -Destination $old -Force -ErrorAction SilentlyContinue
        }
        [System.IO.File]::AppendAllText($script:LogFile, $line + [Environment]::NewLine, $script:Utf8NoBom)
    } catch { }
}

function Write-LogOnce {
    param([string]$Key, [string]$Level, [string]$Message)
    if ($script:LoggedOnce.ContainsKey($Key)) { return }
    $script:LoggedOnce[$Key] = $true
    Write-Log $Level $Message
}

function Read-TextShared {
    param([string]$Path)
    $fs = [System.IO.File]::Open($Path, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
    try {
        $sr = New-Object System.IO.StreamReader($fs, [System.Text.Encoding]::UTF8, $true)
        try { return $sr.ReadToEnd() } finally { $sr.Dispose() }
    } finally { $fs.Dispose() }
}

function Get-Sha256 {
    param([string]$Path)
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try {
        $fs = [System.IO.File]::Open($Path, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
        try { $hash = $sha.ComputeHash($fs) } finally { $fs.Dispose() }
        return ([System.BitConverter]::ToString($hash) -replace '-', '').ToLowerInvariant()
    } finally { $sha.Dispose() }
}

# ---------------------------------------------------------------- config & state

function Initialize-Guard {
    if ([string]::IsNullOrWhiteSpace($ConfigPath)) {
        $ConfigPath = Join-Path $script:ScriptDir 'StackOverflowGuard.config.json'
    }
    $script:ConfigPath = [System.IO.Path]::GetFullPath($ConfigPath)
    $script:ConfigDir = Split-Path -Parent $script:ConfigPath
    if (-not (Test-Path -LiteralPath $script:ConfigPath)) { throw ('config file not found: ' + $script:ConfigPath) }
    $script:Cfg = ([System.IO.File]::ReadAllText($script:ConfigPath, [System.Text.Encoding]::UTF8) | ConvertFrom-Json)
    $script:UserDataRoot = Resolve-FullPath $script:ConfigDir ([string](Get-Cfg 'userDataRoot' '..'))
    $script:LogFile = Resolve-FullPath $script:ConfigDir ([string](Get-Cfg 'logFile' 'guard.log'))
    $script:LogRotateBytes = [int](Get-Cfg 'logRotateBytes' 1048576)
    $script:StateFile = Resolve-FullPath $script:ConfigDir ([string](Get-Cfg 'stateFile' 'state.json'))
    $script:BackupsDir = Resolve-FullPath $script:ConfigDir ([string](Get-Cfg 'backupsDir' 'backups'))
    $script:PayloadPath = Resolve-FullPath $script:ConfigDir ([string](Get-Cfg 'payloadFile' 'Wasp 3.1.xml'))
    $script:CraftDesignsDir = Resolve-FullPath $script:UserDataRoot ([string](Get-Cfg 'craftDesignsSubdir' 'UserData/CraftDesigns'))
    $script:SettingsPath = Resolve-FullPath $script:UserDataRoot ([string](Get-Cfg 'settingsFile' 'Settings.xml'))
    $script:GameStatesDir = Resolve-FullPath $script:UserDataRoot ([string](Get-Cfg 'gameStatesSubdir' 'UserData/GameStates'))
}

function Load-State {
    $handled = @()
    $s = $null
    try {
        if (Test-Path -LiteralPath $script:StateFile) {
            $s = ([System.IO.File]::ReadAllText($script:StateFile, [System.Text.Encoding]::UTF8) | ConvertFrom-Json)
        }
    } catch { $s = $null }
    $raw = Get-JsonProp $s 'handled'
    if ($null -ne $raw) {
        foreach ($h in @($raw)) {
            $sha = [string](Get-JsonProp $h 'sha256')
            if ([string]::IsNullOrWhiteSpace($sha)) { continue }
            $handled += [pscustomobject]@{
                sha256 = $sha
                at     = [string](Get-JsonProp $h 'at')
                file   = [string](Get-JsonProp $h 'file')
                action = [string](Get-JsonProp $h 'action')
            }
        }
    }
    $script:State = [pscustomobject]@{ version = 1; handled = @($handled) }
}

function Save-State {
    try {
        $obj = [pscustomobject]@{
            version   = 1
            updatedAt = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss')
            handled   = @($script:State.handled)
        }
        $json = $obj | ConvertTo-Json -Depth 6
        $tmp = $script:StateFile + '.tmp'
        $lastErr = $null
        for ($attempt = 1; $attempt -le 5; $attempt++) {
            try {
                [System.IO.File]::WriteAllText($tmp, $json, $script:Utf8NoBom)
                if (Test-Path -LiteralPath $script:StateFile) { [System.IO.File]::Replace($tmp, $script:StateFile, [System.Management.Automation.Language.NullString]::Value, $true) }
                else { [System.IO.File]::Move($tmp, $script:StateFile) }
                $lastErr = $null
                break
            } catch {
                $lastErr = $_
                Start-Sleep -Milliseconds (120 * $attempt)
            }
        }
        if ($null -ne $lastErr) {
            # Last resort: the state file is only a small dedupe index; if an atomic replace is
            # refused (e.g. a transient scanner lock), fall back to a direct write so the crash
            # signature is not re-processed forever.
            try {
                [System.IO.File]::WriteAllText($script:StateFile, $json, $script:Utf8NoBom)
                try { if (Test-Path -LiteralPath $tmp) { Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue } } catch { }
            } catch {
                Write-Log 'ERROR' ('failed to save state: ' + $_.Exception.Message)
                return
            }
        }
    } catch { Write-Log 'ERROR' ('failed to save state: ' + $_.Exception.Message) }
}

function Test-Handled {
    param([string]$Sha)
    foreach ($h in @($script:State.handled)) {
        if ([string](Get-JsonProp $h 'sha256') -eq $Sha) { return $true }
    }
    return $false
}

function Add-Handled {
    param([string]$Sha, [string]$File, [string]$Action)
    $keep = @()
    foreach ($h in @($script:State.handled)) {
        if ([string](Get-JsonProp $h 'sha256') -ne $Sha) { $keep += $h }
    }
    $new = [pscustomobject]@{
        sha256 = $Sha
        at     = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss')
        file   = $File
        action = $Action
    }
    $list = @($new) + @($keep)
    $max = [int](Get-Cfg 'maxHandledSignatures' 40)
    if ($max -gt 0 -and $list.Count -gt $max) { $list = @($list | Select-Object -First $max) }
    $script:State.handled = @($list)
}

function Add-HandledTriggers {
    param($Triggers, [string]$Action)
    foreach ($t in @($Triggers)) { Add-Handled -Sha $t.Sha -File $t.Name -Action $Action }
    Save-State
}

# ---------------------------------------------------------------- game / logs

function Get-GameProcessList {
    $names = @(Get-Cfg 'processNames' @('SimpleRockets2'))
    $found = @()
    foreach ($n in $names) {
        $name = [string]$n
        if ([string]::IsNullOrWhiteSpace($name)) { continue }
        try {
            $procs = @(Get-Process -Name $name -ErrorAction SilentlyContinue)
            foreach ($p in $procs) { $found += $p }
        } catch { }
    }
    return $found
}

function Get-LogCandidates {
    $names = @(Get-Cfg 'gameLogs' @('Player.log', 'Player-prev.log'))
    $out = @()
    foreach ($n in $names) {
        $p = Resolve-FullPath $script:UserDataRoot ([string]$n)
        if (Test-Path -LiteralPath $p -PathType Leaf) {
            $out += [pscustomobject]@{ Name = [string]$n; Path = $p }
        }
    }
    return $out
}

# ---------------------------------------------------------------- editor craft resolution

function Resolve-EditorCraft {
    $result = [pscustomobject]@{ Ok = $false; Path = $null; Reason = ''; Source = ''; EditorCraftId = $null; StateId = $null }
    $craftDir = $script:CraftDesignsDir
    if (-not (Test-Path -LiteralPath $craftDir -PathType Container)) { $result.Reason = ('craft designs dir not found: ' + $craftDir); return $result }
    $stateId = $null
    if (Test-Path -LiteralPath $script:SettingsPath -PathType Leaf) {
        try {
            $doc = New-Object System.Xml.XmlDocument
            $doc.Load($script:SettingsPath)
            if ($null -ne $doc.DocumentElement) {
                $v = $doc.DocumentElement.GetAttribute('gameStateId')
                if (-not [string]::IsNullOrWhiteSpace($v)) { $stateId = $v.Trim() }
            }
        } catch { $result.Reason = ('cannot parse Settings.xml: ' + $_.Exception.Message); return $result }
    }
    $result.StateId = $stateId
    if (-not [string]::IsNullOrWhiteSpace($stateId)) {
        if ($stateId -notmatch '^[A-Za-z0-9_-]+$') { $result.Reason = ('unsafe gameStateId in Settings.xml: ' + $stateId); return $result }
        $gsPath = Join-Path $script:GameStatesDir ($stateId + '/Active/GameState.xml')
        if (-not (Test-Path -LiteralPath $gsPath -PathType Leaf)) { $result.Reason = ('GameState.xml not found for active gameStateId ' + $stateId + ' (refusing to guess another state): ' + $gsPath); return $result }
        $editorCraftId = $null
        try {
            $doc = New-Object System.Xml.XmlDocument
            $doc.Load($gsPath)
            if ($null -ne $doc.DocumentElement) {
                $v = $doc.DocumentElement.GetAttribute('editorCraftId')
                if (-not [string]::IsNullOrWhiteSpace($v)) { $editorCraftId = $v.Trim() }
            }
        } catch { $result.Reason = ('cannot parse GameState.xml: ' + $_.Exception.Message); return $result }
        $result.Source = 'Settings.xml -> GameState.xml editorCraftId'
        if ([string]::IsNullOrWhiteSpace($editorCraftId)) {
            $guess = '__editor_' + $stateId + '__'
            if (Test-Path -LiteralPath (Join-Path $craftDir ($guess + '.xml')) -PathType Leaf) {
                $editorCraftId = $guess
                $result.Source = 'Settings.xml -> GameState.xml (no editorCraftId attr) -> convention __editor_<stateId>__.xml'
            }
        }
        if ([string]::IsNullOrWhiteSpace($editorCraftId)) { $result.Reason = 'GameState.xml has no editorCraftId and the convention file does not exist'; return $result }
        if ($editorCraftId -notmatch '^[A-Za-z0-9_-]+$') { $result.Reason = ('unsafe editorCraftId in GameState.xml: ' + $editorCraftId); return $result }
        if ($editorCraftId -notmatch '^__editor') { $result.Reason = ('editorCraftId "' + $editorCraftId + '" in GameState.xml does not start with __editor; refusing to touch a craft that is not the designer editor craft'); return $result }
        $candidate = [System.IO.Path]::GetFullPath((Join-Path $craftDir ($editorCraftId + '.xml')))
        $craftDirFull = [System.IO.Path]::GetFullPath($craftDir).TrimEnd([System.IO.Path]::DirectorySeparatorChar) + [System.IO.Path]::DirectorySeparatorChar
        if (-not $candidate.StartsWith($craftDirFull, [System.StringComparison]::OrdinalIgnoreCase)) { $result.Reason = 'resolved editor craft path escapes the craft designs dir'; return $result }
        $result.EditorCraftId = $editorCraftId
        $result.Path = $candidate
        $result.Ok = $true
        return $result
    }
    # Settings.xml missing or has no gameStateId: only an unambiguous single candidate is accepted
    $files = @(Get-ChildItem -LiteralPath $craftDir -Filter '__editor_*.xml' -File -ErrorAction SilentlyContinue)
    if ($files.Count -eq 1) {
        $result.Ok = $true
        $result.Path = $files[0].FullName
        $result.EditorCraftId = $files[0].BaseName
        $result.Source = 'fallback: single __editor_*.xml (Settings.xml missing or no gameStateId)'
        return $result
    }
    $result.Reason = ('Settings.xml missing or no gameStateId, and ' + $files.Count + ' __editor_*.xml candidates exist; refusing to guess')
    return $result
}

# ---------------------------------------------------------------- payload / craft info / backup

function Get-PayloadInfo {
    $info = [pscustomobject]@{ Ok = $false; Exists = $false; Sha256 = $null; Reason = ''; Name = $null; SizeBytes = [long]0 }
    if (-not (Test-Path -LiteralPath $script:PayloadPath -PathType Leaf)) { $info.Reason = ('recovery craft file not found: ' + $script:PayloadPath); return $info }
    $info.Exists = $true
    $fi = Get-Item -LiteralPath $script:PayloadPath
    $info.SizeBytes = [long]$fi.Length
    $info.Sha256 = Get-Sha256 $script:PayloadPath
    $expected = [string](Get-Cfg 'recoveryCraftSha256' '')
    if (-not [string]::IsNullOrWhiteSpace($expected)) {
        if ($info.Sha256 -ne $expected.ToLowerInvariant()) {
            $info.Reason = ('recovery craft sha256 mismatch: expected ' + $expected + ' got ' + $info.Sha256)
            return $info
        }
    }
    try {
        $doc = New-Object System.Xml.XmlDocument
        $doc.Load($script:PayloadPath)
        if ($null -eq $doc.DocumentElement -or $doc.DocumentElement.LocalName -ne 'Craft') { $info.Reason = 'recovery craft root element is not Craft'; return $info }
        $info.Name = $doc.DocumentElement.GetAttribute('name')
    } catch { $info.Reason = ('recovery craft is not valid XML: ' + $_.Exception.Message); return $info }
    $info.Ok = $true
    return $info
}

function Get-CraftHeadInfo {
    param([string]$Path)
    $info = [pscustomobject]@{ Name = $null; SizeBytes = [long]0 }
    try {
        $fi = Get-Item -LiteralPath $Path
        $info.SizeBytes = [long]$fi.Length
        $fs = [System.IO.File]::Open($Path, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
        try {
            $buf = New-Object byte[] 4096
            $n = $fs.Read($buf, 0, $buf.Length)
            $text = [System.Text.Encoding]::UTF8.GetString($buf, 0, $n)
            $m = [regex]::Match($text, '<Craft[^>]*name="([^"]*)"')
            if ($m.Success) { $info.Name = $m.Groups[1].Value }
        } finally { $fs.Dispose() }
    } catch { }
    return $info
}

function Get-NameOrUnknown {
    param([string]$Name)
    if ([string]::IsNullOrEmpty($Name)) { return '?' }
    return $Name
}

function Backup-EditorCraft {
    param([string]$EditorPath, [string]$EditorSha, [string]$EditorName, [long]$EditorSize, [string]$TriggerDesc)
    $sha8 = $EditorSha.Substring(0, 8)
    if (Test-Path -LiteralPath $script:BackupsDir -PathType Leaf) { throw ('backups path is a file, not a directory: ' + $script:BackupsDir) }
    if (-not (Test-Path -LiteralPath $script:BackupsDir -PathType Container)) { New-Item -ItemType Directory -Path $script:BackupsDir -Force | Out-Null }
    # Dedupe: only reuse an existing backup whose bytes actually hash to the current editor craft.
    # A candidate with the right name but different content (interrupted copy, tampering) is NOT
    # trusted; it is left in place and a fresh, verified backup is written instead.
    $existing = @(Get-ChildItem -LiteralPath $script:BackupsDir -Filter ('editor-crashed-*-' + $sha8 + '.xml') -File -ErrorAction SilentlyContinue)
    foreach ($cand in @($existing | Sort-Object LastWriteTime -Descending)) {
        $candSha = $null
        try { $candSha = Get-Sha256 $cand.FullName } catch { $candSha = $null }
        if ($candSha -eq $EditorSha) {
            return [pscustomobject]@{ Path = $cand.FullName; Deduped = $true; Sha256 = $EditorSha }
        }
        $null = Write-Log 'WARN' ('ignoring backup candidate whose sha256 does not match the editor craft (not reused): ' + $cand.FullName + ' sha=' + [string]$candSha)
    }
    $ts = (Get-Date).ToString('yyyyMMdd-HHmmss')
    $dest = Join-Path $script:BackupsDir ('editor-crashed-' + $ts + '-' + $sha8 + '.xml')
    $n = 1
    while (Test-Path -LiteralPath $dest) { $n++; $dest = Join-Path $script:BackupsDir ('editor-crashed-' + $ts + '-' + $sha8 + '-' + $n + '.xml') }
    [System.IO.File]::Copy($EditorPath, $dest, $true)
    $copiedSha = Get-Sha256 $dest
    if ($copiedSha -ne $EditorSha) {
        Remove-Item -LiteralPath $dest -Force -ErrorAction SilentlyContinue
        throw ('backup verification failed: copied sha ' + $copiedSha + ' != original ' + $EditorSha)
    }
    $meta = [pscustomobject]@{
        backupFile   = [System.IO.Path]::GetFileName($dest)
        originalPath = $EditorPath
        sizeBytes    = $EditorSize
        sha256       = $EditorSha
        craftName    = $EditorName
        backedUpAt   = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss')
        reason       = ('stack overflow crash detected in ' + $TriggerDesc)
        guardVersion = $script:GuardVersion
    }
    $metaPath = [System.IO.Path]::ChangeExtension($dest, '.json')
    [System.IO.File]::WriteAllText($metaPath, ($meta | ConvertTo-Json -Depth 5), $script:Utf8NoBom)
    return [pscustomobject]@{ Path = $dest; Deduped = $false; Sha256 = $EditorSha }
}

function Remove-OldBackups {
    param([string]$ProtectPath)
    $max = [int](Get-Cfg 'maxBackups' 10)
    if ($max -lt 1) { return }
    $files = @(Get-ChildItem -LiteralPath $script:BackupsDir -Filter 'editor-crashed-*.xml' -File -ErrorAction SilentlyContinue | Sort-Object @{Expression = 'LastWriteTime'; Descending = $true}, @{Expression = 'Name'; Descending = $true})
    if ($files.Count -le $max) { return }
    $keep = @()
    foreach ($f in @($files | Select-Object -First $max)) { $keep += $f.FullName }
    $protected = $null
    if (-not [string]::IsNullOrWhiteSpace($ProtectPath)) { $protected = [System.IO.Path]::GetFullPath($ProtectPath) }
    foreach ($f in $files) {
        if ($keep -contains $f.FullName) { continue }
        if ($null -ne $protected -and $f.FullName -ieq $protected) { continue }
        Remove-Item -LiteralPath $f.FullName -Force -ErrorAction SilentlyContinue
        $m = [System.IO.Path]::ChangeExtension($f.FullName, '.json')
        if (Test-Path -LiteralPath $m) { Remove-Item -LiteralPath $m -Force -ErrorAction SilentlyContinue }
    }
}

function Remove-StaleSwapTemps {
    try {
        if (-not (Test-Path -LiteralPath $script:CraftDesignsDir -PathType Container)) { return }
        $cutoff = (Get-Date).AddHours(-1)
        $stale = @(Get-ChildItem -LiteralPath $script:CraftDesignsDir -Filter '.guard-swap-*.tmp' -File -ErrorAction SilentlyContinue | Where-Object { $_.LastWriteTime -lt $cutoff })
        foreach ($f in $stale) {
            Remove-Item -LiteralPath $f.FullName -Force -ErrorAction SilentlyContinue
            Write-Log 'INFO' ('removed stale swap temp file: ' + $f.Name)
        }
    } catch { }
}

# ---------------------------------------------------------------- crash recovery

function Get-CrashLogState {
    # The game logs "Loaded Game State: <gameStateId>  (Active)" when a save is loaded. Use the
    # LAST such line of the newest triggering log (Player.log first, then Player-prev.log) to tell
    # which save the crash actually happened in. Returns $null when that log has no such line:
    # a crash before any save was loaded says nothing about the crash's save, and falling back to
    # an older log's state would compare the current save against a previous session's save.
    param($Triggers)
    foreach ($t in @($Triggers)) {
        try { $text = Read-TextShared ([string]$t.Path) } catch { continue }
        $m = [regex]::Matches($text, 'Loaded Game State:\s*([A-Za-z0-9_-]+)')
        if ($m.Count -gt 0) { return $m[$m.Count - 1].Groups[1].Value }
        return $null
    }
    return $null
}

function Invoke-CrashRecovery {
    param($Triggers)
    $trigSig = (@($Triggers | ForEach-Object { $_.Name + '|' + $_.Sha } | Sort-Object) -join ',')
    $trigDesc = (@($Triggers | ForEach-Object { $_.Name + ' [' + $_.Sha.Substring(0, 12) + ']' } | Sort-Object) -join ',')
    $errKey = 'recovery|' + $trigSig

    $ed = Resolve-EditorCraft
    if (-not $ed.Ok) {
        Write-LogOnce $errKey 'ERROR' ('cannot resolve editor craft: ' + $ed.Reason + '; editor craft NOT touched (will retry while this crash log is unhandled)')
        return
    }

    # Stale-crash guard: if the crash log says the crash happened while another save was loaded,
    # do NOT touch the currently active save's editor craft (the log may just be an old crash
    # rotated into Player-prev.log after the user switched saves). The trigger is left unhandled,
    # so if the user switches back to the crashed save the guard re-evaluates and can recover it.
    $logState = Get-CrashLogState $Triggers
    $expectedState = $null
    if (-not [string]::IsNullOrWhiteSpace([string]$ed.StateId)) { $expectedState = [string]$ed.StateId }
    elseif ([string]$ed.EditorCraftId -match '^__editor_([0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12})__$') { $expectedState = $Matches[1] }
    if ($null -ne $logState -and $null -ne $expectedState -and ($logState -ine $expectedState)) {
        Write-LogOnce ('stale|' + $trigSig + '|' + $logState + '|' + $expectedState) 'WARN' ('STALE-STATE: stack overflow log belongs to game state ' + $logState + ' but the current gameStateId is ' + $expectedState + '; crash belongs to another save, editor craft [' + $ed.Path + '] NOT touched (will re-evaluate if the active save changes)')
        return
    }

    $payload = Get-PayloadInfo
    if (-not $payload.Ok) {
        Write-LogOnce $errKey 'ERROR' ('recovery payload invalid: ' + $payload.Reason + '; editor craft NOT touched (will retry while this crash log is unhandled)')
        return
    }
    $edExists = Test-Path -LiteralPath $ed.Path -PathType Leaf
    $edSha = $null
    $edHead = $null
    if ($edExists) {
        $edSha = Get-Sha256 $ed.Path
        $edHead = Get-CraftHeadInfo $ed.Path
        $edLabel = 'name=[' + (Get-NameOrUnknown ([string]$edHead.Name)) + '] size=' + $edHead.SizeBytes + ' sha=' + $edSha.Substring(0, 12)
    } else {
        $edLabel = 'MISSING'
    }
    Write-Log 'INFO' ('CRASH-DETECTED: stack overflow in ' + $trigDesc + '; game not running; editor craft: ' + $edLabel + ' (' + $ed.Source + ')')

    if ($edExists -and $edSha -eq $payload.Sha256) {
        Write-Log 'INFO' ('ALREADY-WASP: editor craft already equals the recovery payload (Wasp 3.1, sha ' + $payload.Sha256.Substring(0, 12) + '); nothing to replace; marked handled')
        Add-HandledTriggers $Triggers 'already-wasp'
        return
    }

    $backupPath = $null
    if ($edExists) {
        try {
            $bk = Backup-EditorCraft -EditorPath $ed.Path -EditorSha $edSha -EditorName ([string](Get-NameOrUnknown ([string]$edHead.Name))) -EditorSize ([long]$edHead.SizeBytes) -TriggerDesc $trigDesc
            $backupPath = $bk.Path
            $note = ''
            if ($bk.Deduped) { $note = ' (identical backup already existed; reused)' }
            Write-Log 'INFO' ('BACKUP: ' + $backupPath + ' (sha=' + $edSha.Substring(0, 12) + ', ' + $edHead.SizeBytes + ' bytes' + $note + ')')
        } catch {
            Write-LogOnce $errKey 'ERROR' ('backup failed, aborting swap (editor craft untouched): ' + $_.Exception.Message)
            return
        }
    }

    $craftDir = Split-Path -Parent $ed.Path
    if (-not (Test-Path -LiteralPath $craftDir -PathType Container)) {
        Write-LogOnce $errKey 'ERROR' ('craft designs dir missing at swap time: ' + $craftDir + '; editor craft NOT touched')
        return
    }
    $tmp = Join-Path $craftDir ('.guard-swap-' + [guid]::NewGuid().ToString('N') + '.tmp')
    try { [System.IO.File]::Copy($script:PayloadPath, $tmp, $true) }
    catch {
        Write-LogOnce $errKey 'ERROR' ('cannot write temp swap file, aborting (editor craft untouched): ' + $_.Exception.Message)
        return
    }

    $procs = @(Get-GameProcessList)
    if ($procs.Count -gt 0) {
        Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue
        $pids = (@($procs | ForEach-Object { [string]$_.Id }) -join ',')
        Write-Log 'INFO' ('DEFERRED: game process started during recovery (pid ' + $pids + '); editor craft left untouched, will retry')
        return
    }

    try {
        if (Test-Path -LiteralPath $ed.Path -PathType Leaf) { [System.IO.File]::Replace($tmp, $ed.Path, [System.Management.Automation.Language.NullString]::Value, $true) }
        else { [System.IO.File]::Move($tmp, $ed.Path) }
    } catch {
        Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue
        Write-LogOnce $errKey 'ERROR' ('atomic replace failed, editor craft NOT touched: ' + $_.Exception.Message)
        return
    }

    $newSha = $null
    try { $newSha = Get-Sha256 $ed.Path } catch { }
    if ($newSha -ne $payload.Sha256) {
        Write-LogOnce $errKey 'ERROR' ('post-swap verification FAILED: editor sha ' + [string]$newSha + ' != payload ' + $payload.Sha256 + '; left as-is for retry')
        return
    }

    if ($edExists) {
        Write-Log 'INFO' ('SWAPPED: editor craft [' + $ed.Path + '] <- Wasp 3.1 (sha ' + $payload.Sha256.Substring(0, 12) + ', ' + $payload.SizeBytes + ' bytes); previous craft safe in backup: ' + $backupPath)
        if ($null -ne $backupPath) { Remove-OldBackups -ProtectPath $backupPath }
    } else {
        Write-Log 'INFO' ('CREATED: editor craft was missing; created from Wasp 3.1 payload [' + $ed.Path + '] (sha ' + $payload.Sha256.Substring(0, 12) + ')')
    }
    Add-HandledTriggers $Triggers $(if ($edExists) { 'swapped' } else { 'created' })
}

function Invoke-CheckCycle {
    $procs = @(Get-GameProcessList)
    if ($procs.Count -gt 0) { return }

    $candidates = @(Get-LogCandidates)
    $rx = [string](Get-Cfg 'crashRegex' '(?m)^StackOverflowException:|The requested operation caused a stack overflow')
    $triggers = @()
    foreach ($c in $candidates) {
        try {
            $text = Read-TextShared $c.Path
            $sha = Get-Sha256 $c.Path
        } catch { continue }
        if ([regex]::IsMatch($text, $rx, [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)) {
            if (-not (Test-Handled $sha)) {
                $triggers += [pscustomobject]@{ Name = $c.Name; Path = $c.Path; Sha = $sha }
            }
        }
    }
    if ($triggers.Count -eq 0) { return }

    $settle = [int](Get-Cfg 'settleDelayMs' 800)
    if ($settle -gt 0) { Start-Sleep -Milliseconds $settle }
    $procs = @(Get-GameProcessList)
    if ($procs.Count -gt 0) {
        $desc = (@($triggers | ForEach-Object { $_.Name + ' [' + $_.Sha.Substring(0, 12) + ']' } | Sort-Object) -join ', ')
        $pids = (@($procs | ForEach-Object { [string]$_.Id }) -join ',')
        Write-LogOnce ('defer-running|' + $desc) 'WARN' ('crash log signature present (' + $desc + ') but a game process is running (pid ' + $pids + '); deferring until it exits')
        return
    }
    Invoke-CrashRecovery -Triggers $triggers
}

# ---------------------------------------------------------------- process / mutex / status

function Get-GuardProcesses {
    $out = @()
    try {
        $all = @(Get-CimInstance Win32_Process -Filter "Name = 'powershell.exe'" -ErrorAction SilentlyContinue)
        $dir = [string]$script:ConfigDir
        foreach ($p in $all) {
            if ([int]$p.ProcessId -eq $PID) { continue }
            $cmd = [string]$p.CommandLine
            if ($cmd.IndexOf('StackOverflowGuard.ps1', [System.StringComparison]::OrdinalIgnoreCase) -lt 0) { continue }
            # Only count guards that belong to THIS config folder; another copy of the guard
            # running for a different folder must not be reported as this one.
            if (-not [string]::IsNullOrWhiteSpace($dir) -and $cmd.IndexOf($dir, [System.StringComparison]::OrdinalIgnoreCase) -lt 0) { continue }
            $out += $p
        }
    } catch { }
    return $out
}

function Get-MutexName {
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try { $bytes = $sha.ComputeHash([System.Text.Encoding]::UTF8.GetBytes($script:ConfigDir)) } finally { $sha.Dispose() }
    $hex = ([System.BitConverter]::ToString($bytes) -replace '-', '')
    return 'Local\JunoStackOverflowGuard_' + $hex.Substring(0, 16)
}

function Enter-GuardMutex {
    try {
        $name = Get-MutexName
        $script:Mutex = New-Object System.Threading.Mutex($false, $name)
        if ($script:Mutex.WaitOne(0)) { $script:MutexHeld = $true; return $true }
        return $false
    } catch { return $true }
}

function Show-Status {
    $script:LogConsole = $true
    Write-Output '=== Juno StackOverflowGuard status (read-only) ==='
    Write-Output ('version    : ' + $script:GuardVersion)
    Write-Output ('config     : ' + $script:ConfigPath)
    Write-Output ('userData   : ' + $script:UserDataRoot)
    $gps = @(Get-GuardProcesses)
    if ($gps.Count -gt 0) { Write-Output ('guard      : RUNNING (pid ' + ((@($gps | ForEach-Object { [string]$_.ProcessId })) -join ', ') + ')') }
    else { Write-Output 'guard      : not running' }
    $startup = [Environment]::GetFolderPath('Startup')
    $vbs = @(Get-ChildItem -LiteralPath $startup -Filter 'JunoStackOverflowGuard*.vbs' -ErrorAction SilentlyContinue | Select-Object -First 1)
    if ($vbs.Count -gt 0) { Write-Output ('autostart  : ' + $vbs[0].FullName) }
    else { Write-Output 'autostart  : not installed' }
    $p = Get-PayloadInfo
    if ($p.Ok) { Write-Output ('payload    : OK  ' + $p.SizeBytes + ' bytes sha256=' + $p.Sha256 + ' name=[' + [string]$p.Name + ']') }
    else { Write-Output ('payload    : INVALID  ' + $p.Reason) }
    $ed = Resolve-EditorCraft
    if ($ed.Ok) {
        if (Test-Path -LiteralPath $ed.Path -PathType Leaf) {
            $h = Get-Sha256 $ed.Path
            $head = Get-CraftHeadInfo $ed.Path
            $isWasp = ($null -ne $p.Sha256 -and $h -eq $p.Sha256)
            Write-Output ('editor     : ' + $ed.Path)
            Write-Output ('             name=[' + (Get-NameOrUnknown ([string]$head.Name)) + '] size=' + $head.SizeBytes + ' sha256=' + $h + ' isWasp31=' + $isWasp)
            Write-Output ('resolvedBy : ' + $ed.Source)
        } else { Write-Output ('editor     : MISSING ' + $ed.Path) }
    } else { Write-Output ('editor     : UNRESOLVED  ' + $ed.Reason) }
    $n = @($script:State.handled).Count
    Write-Output ('handled    : ' + $n + ' crash log signature(s)')
    $k = 0
    foreach ($h in @($script:State.handled)) {
        if ($k -ge 3) { break }
        $k++
        $sha = [string](Get-JsonProp $h 'sha256')
        $short = $sha
        if ($sha.Length -ge 12) { $short = $sha.Substring(0, 12) }
        Write-Output ('             ' + [string](Get-JsonProp $h 'at') + '  ' + [string](Get-JsonProp $h 'file') + '  ' + $short + '  -> ' + [string](Get-JsonProp $h 'action'))
    }
    $bks = @(Get-ChildItem -LiteralPath $script:BackupsDir -Filter 'editor-crashed-*.xml' -File -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending)
    Write-Output ('backups    : ' + $bks.Count + ' file(s) in ' + $script:BackupsDir)
    $k = 0
    foreach ($b in $bks) {
        if ($k -ge 3) { break }
        $k++
        Write-Output ('             ' + $b.Name + '  ' + $b.Length + ' bytes  ' + $b.LastWriteTime.ToString('yyyy-MM-dd HH:mm:ss'))
    }
    $procs = @(Get-GameProcessList)
    if ($procs.Count -gt 0) { Write-Output ('game       : RUNNING (pid ' + ((@($procs | ForEach-Object { [string]$_.Id })) -join ', ') + ')') }
    else { Write-Output 'game       : not running' }
    if (Test-Path -LiteralPath $script:LogFile -PathType Leaf) {
        Write-Output '--- last guard.log lines ---'
        $tail = @(Get-Content -LiteralPath $script:LogFile -Tail 5 -Encoding UTF8 -ErrorAction SilentlyContinue)
        foreach ($l in $tail) { Write-Output ([string]$l) }
    }
}

# ---------------------------------------------------------------- main

$exitCode = 0
try {
    Initialize-Guard
    Load-State
    if ($Status) { Show-Status; exit 0 }
    if ($Once) { $script:LogConsole = $true }
    if (-not $NoMutex) {
        if (-not (Enter-GuardMutex)) {
            if ($script:LogConsole) { Write-Output 'another StackOverflowGuard instance is already running for this config; exiting' }
            exit 0
        }
    }
    $poll = [int](Get-Cfg 'pollIntervalMs' 2000)
    if ($poll -lt 100) { $poll = 100 }
    Write-Log 'INFO' ('guard started: version=' + $script:GuardVersion + ' pid=' + $PID + ' config=' + $script:ConfigPath + ' poll=' + $poll + 'ms payload=' + $script:PayloadPath)
    $p = Get-PayloadInfo
    if ($p.Ok) { Write-Log 'INFO' ('payload OK: ' + $p.SizeBytes + ' bytes sha256=' + $p.Sha256 + ' name=[' + [string]$p.Name + ']') }
    else { Write-Log 'ERROR' ('startup payload check FAILED: ' + $p.Reason + ' (guard keeps running; crashes will NOT be recovered until this is fixed)') }
    Remove-StaleSwapTemps
    $loop = 0
    while ($true) {
        $loop++
        try { Invoke-CheckCycle } catch { Write-Log 'ERROR' ('cycle error: ' + $_.Exception.Message) }
        if ($Once) { break }
        if ($MaxLoops -gt 0 -and $loop -ge $MaxLoops) { break }
        Start-Sleep -Milliseconds $poll
    }
    Write-Log 'INFO' 'guard stopping'
} catch {
    $fatalMsg = 'fatal: ' + $_.Exception.Message
    try { Write-Log 'ERROR' $fatalMsg } catch { }
    try { if ($null -eq $script:LogFile -or $script:LogConsole) { [Console]::Error.WriteLine($fatalMsg) } } catch { }
    $exitCode = 1
} finally {
    if ($script:MutexHeld) { try { $script:Mutex.ReleaseMutex() } catch { } }
    if ($null -ne $script:Mutex) { try { $script:Mutex.Dispose() } catch { } }
}
exit $exitCode
