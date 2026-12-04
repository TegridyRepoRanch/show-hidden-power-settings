<#
show-hidden-power-settings.ps1

Lists every Windows power setting that the Power Options dialog does not show, grouped by
subgroup. By default it only lists. It changes something only with -Apply or -Revert.

Where the flag lives:
  HKLM\SYSTEM\CurrentControlSet\Control\Power\PowerSettings\<subgroup>\<setting>\Attributes
  bit 0 (value 1) = POWER_ATTRIBUTE_HIDE
  bit 1 (value 2) = POWER_ATTRIBUTE_SHOW_AOAC   (AoAC = Modern Standby)
(names from powrprof.h in the Windows SDK)

What I observed on my Modern Standby machine on 30 November 2026, by reading the dialog:
of the named settings, 119 of 133 with value 2 were listed and 0 of 22 with value 0 were.
Boost mode was one of the 22. After "powercfg -attributes <sub> <setting> -ATTRIB_HIDE"
the value reads 0, and my August script had run that on boost mode. See TESTED below
for the one flip I have made.

Usage
  .\show-hidden-power-settings.ps1                  list what is not shown (default)
  .\show-hidden-power-settings.ps1 -All             list every setting with its flag
  .\show-hidden-power-settings.ps1 -Backup a.csv    write the current flags to a CSV, change nothing
  .\show-hidden-power-settings.ps1 -Apply -WhatIf   print every registry write, change nothing
  .\show-hidden-power-settings.ps1 -Apply           back up to CSV, then make them visible
  .\show-hidden-power-settings.ps1 -Revert a.csv    put every flag back to what the CSV says

  With -Apply:
  -SettingGuid <g>  touch one setting only (its GUID, as the list prints it)
  -ProcessorOnly    touch only Processor power management
  -IncludeAbsent    also give a value to settings that have no Attributes value at all
                    (driver-registered ones, mostly). Off by default.
  -BackupPath <f>   where the backup goes. Default: next to this script.

  -Revert also writes a backup of the flags as they are now, before it changes any,
  so a revert from the wrong CSV can itself be undone.

What -Apply writes
  HIDDEN  (bit 0 set):                       clears bit 0 (a whole subgroup: bit 0 only)
  NOSHOW  (Modern Standby, value has no bit 1): sets bit 1
  NOVALUE (Modern Standby, no value at all):  writes 2, only with -IncludeAbsent or -SettingGuid
  So 1 becomes 2 on a Modern Standby machine and 0 on a classic one.

This is display only. It never touches a power value or a plan.

Admin: needed for -Apply and -Revert (they write under HKLM). Listing, -Backup and
-WhatIf run as a normal user. Windows PowerShell 5.1 and PowerShell 7.

TESTED, 30 November 2026, Windows 11 25H2 build 26200.9974, both shells, elevated and not:
list, -All, -Backup, the -WhatIf previews, and a CSV of bad rows that -Revert must skip.
The real write path has run ONCE, on ONE setting. -Apply -SettingGuid on boost mode took
Attributes from 0 to 2 and the setting appeared in Power Options (74 processor items
became 75). -Revert from the backup that -Apply had written took it back to 0 and the
setting was gone again. A -Confirm answered N at the backup prompt changed nothing.
NOT RUN: an unrestricted -Apply, the 1-to-2 and absent-to-2 writes, and the whole
classic-sleep branch (I have no machine without Modern Standby).
#>
[CmdletBinding(SupportsShouldProcess = $true, DefaultParameterSetName = 'List')]
param(
    [Parameter(ParameterSetName = 'List')][switch]$All,
    [Parameter(ParameterSetName = 'Backup', Mandatory = $true)][string]$Backup,
    [Parameter(ParameterSetName = 'Apply', Mandatory = $true)][switch]$Apply,
    [Parameter(ParameterSetName = 'Apply')][Parameter(ParameterSetName = 'Revert')][string]$BackupPath,
    [Parameter(ParameterSetName = 'Apply')][switch]$ProcessorOnly,
    [Parameter(ParameterSetName = 'Apply')][string]$SettingGuid,
    [Parameter(ParameterSetName = 'Apply')][switch]$IncludeAbsent,
    [Parameter(ParameterSetName = 'Revert', Mandatory = $true)][string]$Revert
)

$ErrorActionPreference = 'Stop'

if (-not ('CqAttr2' -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
using System.Text;

public static class CqAttr2
{
    [DllImport("powrprof.dll")] static extern uint PowerReadFriendlyName(IntPtr root, IntPtr scheme, ref Guid sub, ref Guid setting, byte[] buffer, ref uint size);
    [DllImport("powrprof.dll")] static extern uint PowerReadFriendlyName(IntPtr root, IntPtr scheme, ref Guid sub, IntPtr setting, byte[] buffer, ref uint size);
    [DllImport("powrprof.dll")] static extern byte GetPwrCapabilities(byte[] caps);

    static string Decode(byte[] buf) { return Encoding.Unicode.GetString(buf).TrimEnd('\0').Trim(); }

    public static string SettingName(Guid sub, Guid setting)
    {
        try
        {
            uint size = 0;
            PowerReadFriendlyName(IntPtr.Zero, IntPtr.Zero, ref sub, ref setting, null, ref size);
            if (size == 0) return "";
            byte[] buf = new byte[size];
            if (PowerReadFriendlyName(IntPtr.Zero, IntPtr.Zero, ref sub, ref setting, buf, ref size) != 0) return "";
            return Decode(buf);
        }
        catch { return ""; }
    }

    public static string SubgroupName(Guid sub)
    {
        try
        {
            uint size = 0;
            PowerReadFriendlyName(IntPtr.Zero, IntPtr.Zero, ref sub, IntPtr.Zero, null, ref size);
            if (size == 0) return "";
            byte[] buf = new byte[size];
            if (PowerReadFriendlyName(IntPtr.Zero, IntPtr.Zero, ref sub, IntPtr.Zero, buf, ref size) != 0) return "";
            return Decode(buf);
        }
        catch { return ""; }
    }

    // 1 = Modern Standby (S0 low power idle), 0 = classic, -1 = unknown.
    // AoAc is byte 20 of SYSTEM_POWER_CAPABILITIES.
    public static int ModernStandby()
    {
        byte[] caps = new byte[128];
        if (GetPwrCapabilities(caps) == 0) return -1;
        return caps[20] != 0 ? 1 : 0;
    }
}
'@
}

$ROOT = 'HKLM:\SYSTEM\CurrentControlSet\Control\Power\PowerSettings'
$G = '[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}'
$GUIDRX = '^' + $G + '$'
# a CSV row may only name a key one or two GUIDs below the PowerSettings root, nothing else
$PATHRX = '^HKLM:\\SYSTEM\\CurrentControlSet\\Control\\Power\\PowerSettings\\' + $G + '(\\' + $G + ')?$'
$NOSUB = [Guid]'fea3413e-7e05-4911-9a71-700331f1c294'      # NO_SUBGROUP_GUID
$PROCESSOR = '54533251-82be-4824-96c1-47b60b740d00'

function Get-RegName($props) {
    # FriendlyName looks like "@%SystemRoot%\system32\powrprof.dll,-728,Processor performance boost mode"
    if ($null -eq $props -or $null -eq $props.PSObject.Properties['FriendlyName']) { return '' }
    $f = [string]$props.FriendlyName
    if ($f.StartsWith('@')) { $p = $f -split ',', 3; if ($p.Count -eq 3) { return $p[2].Trim() } else { return '' } }
    return $f.Trim()
}

function Get-Attr($props) {
    if ($null -eq $props) { return $null }
    $v = $props.PSObject.Properties['Attributes']
    if ($null -eq $v) { return $null }
    return [int]$v.Value
}

function Get-State($attr, [bool]$aoac) {
    if ($null -eq $attr) { if ($aoac) { return 'NOVALUE' } else { return 'visible' } }
    if ($attr -band 1) { return 'HIDDEN' }
    if ($aoac -and -not ($attr -band 2)) { return 'NOSHOW' }
    return 'visible'
}

function Read-Settings([bool]$aoac) {
    $rows = @()
    foreach ($top in Get-ChildItem $ROOT) {
        if ($top.PSChildName -notmatch $GUIDRX) { continue }
        $tp = Get-ItemProperty -LiteralPath $top.PSPath
        $kids = @(Get-ChildItem -LiteralPath $top.PSPath | Where-Object { $_.PSChildName -match $GUIDRX })
        $topGuid = [Guid]$top.PSChildName
        if ($kids.Count -eq 0) {
            # a setting that lives outside any subgroup
            $name = [CqAttr2]::SettingName($NOSUB, $topGuid); if (-not $name) { $name = Get-RegName $tp }
            $attr = Get-Attr $tp
            $rows += [pscustomobject]@{ Kind = 'setting'; SubGuid = ''; SubName = '(no subgroup)'; Guid = $top.PSChildName.ToLower()
                Name = $name; Attributes = $attr; State = (Get-State $attr $aoac); Path = ('{0}\{1}' -f $ROOT, $top.PSChildName) }
            continue
        }
        $subName = [CqAttr2]::SubgroupName($topGuid); if (-not $subName) { $subName = Get-RegName $tp }
        if (-not $subName) { $subName = '(unnamed subgroup)' }
        $subAttr = Get-Attr $tp
        if ($null -ne $subAttr) {
            # a subgroup can carry the flag itself; only bit 0 matters for it
            $st = 'visible'; if ($subAttr -band 1) { $st = 'HIDDEN' }
            $rows += [pscustomobject]@{ Kind = 'subgroup'; SubGuid = $top.PSChildName.ToLower(); SubName = $subName; Guid = $top.PSChildName.ToLower()
                Name = '(the subgroup itself)'; Attributes = $subAttr; State = $st; Path = ('{0}\{1}' -f $ROOT, $top.PSChildName) }
        }
        foreach ($k in $kids) {
            $kp = Get-ItemProperty -LiteralPath $k.PSPath
            $name = [CqAttr2]::SettingName($topGuid, [Guid]$k.PSChildName); if (-not $name) { $name = Get-RegName $kp }
            $attr = Get-Attr $kp
            $rows += [pscustomobject]@{ Kind = 'setting'; SubGuid = $top.PSChildName.ToLower(); SubName = $subName; Guid = $k.PSChildName.ToLower()
                Name = $name; Attributes = $attr; State = (Get-State $attr $aoac); Path = ('{0}\{1}\{2}' -f $ROOT, $top.PSChildName, $k.PSChildName) }
        }
    }
    return $rows
}

function Format-Attr($a) { if ($null -eq $a) { return 'absent' } else { return [string]$a } }

function Test-Admin {
    $id = [Security.Principal.WindowsIdentity]::GetCurrent()
    return (New-Object Security.Principal.WindowsPrincipal($id)).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Resolve-Full([string]$p) { return $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($p) }

# Writes the CSV and reads it back. Returns the row count. Never called under -WhatIf.
function Write-BackupCsv($rows, [string]$path) {
    $out = $rows | ForEach-Object { [pscustomobject]@{ Path = $_.Path; Original = (Format-Attr $_.Attributes); Name = $_.Name; Subgroup = $_.SubName } }
    $out | Export-Csv -LiteralPath $path -NoTypeInformation -Encoding UTF8 -WhatIf:$false -Confirm:$false
    $check = @(Import-Csv -LiteralPath $path)
    if ($check.Count -ne @($rows).Count) { throw "Backup check failed: wrote $(@($rows).Count) rows, read back $($check.Count). Nothing was changed." }
    return $check.Count
}

function New-Value($attr, [bool]$aoac, [string]$kind) {
    $a = 0; if ($null -ne $attr) { $a = $attr }
    $n = $a -band (-bnot 1)
    if ($aoac -and $kind -ne 'subgroup') { $n = $n -bor 2 }
    return $n
}

$ms = [CqAttr2]::ModernStandby()
$aoac = ($ms -eq 1)

# ------------------------------------------------------------------ revert
if ($PSCmdlet.ParameterSetName -eq 'Revert') {
    if (-not (Test-Path -LiteralPath $Revert)) { Write-Warning "Backup not found: $Revert"; exit 1 }
    if (-not $WhatIfPreference -and -not (Test-Admin)) { Write-Warning 'Not elevated. -Revert writes under HKLM, so run it from an elevated shell. Add -WhatIf to preview as a normal user. Nothing was changed.'; exit 1 }
    $csv = @(Import-Csv -LiteralPath $Revert)
    # Back up the flags as they are now before changing any. No backup, no writes.
    $current = @(Read-Settings $aoac)
    if (-not $BackupPath) {
        $dir = $PSScriptRoot; if (-not $dir) { $dir = (Get-Location).Path }
        $BackupPath = Join-Path $dir ('power-attributes-before-revert-{0}.csv' -f (Get-Date -Format 'yyyyMMdd-HHmmss'))
    }
    $BackupPath = Resolve-Full $BackupPath
    if ($PSCmdlet.ShouldProcess($BackupPath, ('Write backup of all {0} current Attributes values' -f $current.Count))) {
        $n = Write-BackupCsv $current $BackupPath
        ('Backup of the current flags: {0} rows -> {1}' -f $n, $BackupPath)
    } elseif (-not $WhatIfPreference) {
        'Backup declined, so nothing was changed.'
        return
    }
    $changed = 0; $same = 0; $missing = 0; $failed = 0; $skipped = 0
    foreach ($r in $csv) {
        # accepts this script's CSV (Path, Original) and my August 2026 one (Path, Attributes)
        $want = $null
        if ($r.PSObject.Properties['Original']) { $want = [string]$r.Original } elseif ($r.PSObject.Properties['Attributes']) { $want = [string]$r.Attributes }
        $path = [string]$r.Path
        if ($path -notmatch $PATHRX) { $skipped++; Write-Warning "Skipped, not a power setting key: $path"; continue }
        if ($null -eq $want -or $want -notmatch '^(absent|[0-3])$') { $skipped++; Write-Warning "Skipped, value is not absent or 0 to 3: '$want' for $path"; continue }
        if (-not (Test-Path -LiteralPath $path)) { $missing++; continue }
        $cur = Get-Attr (Get-ItemProperty -LiteralPath $path)
        if ((Format-Attr $cur) -eq $want) { $same++; continue }
        $what = 'Set Attributes {0} -> {1}' -f (Format-Attr $cur), $want
        if ($PSCmdlet.ShouldProcess($path, $what)) {
            try {
                if ($want -eq 'absent') { Remove-ItemProperty -LiteralPath $path -Name Attributes -ErrorAction Stop }
                else { Set-ItemProperty -LiteralPath $path -Name Attributes -Value ([int]$want) -Type DWord -ErrorAction Stop }
                $changed++
            } catch { $failed++; Write-Warning ('FAILED {0} :: {1}' -f $path, $_.Exception.Message) }
        } elseif ($WhatIfPreference) { $changed++ }
    }
    $verb = 'restored'; if ($WhatIfPreference) { $verb = 'would restore' }
    ('{0}: {1}   already matching: {2}   key no longer exists: {3}   skipped: {4}   failed: {5}   (rows in file: {6})' -f $verb, $changed, $same, $missing, $skipped, $failed, $csv.Count)
    return
}

$rows = @(Read-Settings $aoac)
$settings = @($rows | Where-Object { $_.Kind -eq 'setting' })

# ------------------------------------------------------------------ backup only
if ($PSCmdlet.ParameterSetName -eq 'Backup') {
    $full = Resolve-Full $Backup
    if ($PSCmdlet.ShouldProcess($full, ('Write {0} current Attributes values' -f $rows.Count))) {
        $n = Write-BackupCsv $rows $full
        ('Wrote {0} rows to {1}. Nothing else was changed.' -f $n, $full)
    } elseif ($WhatIfPreference) {
        ('Would write {0} rows to {1}. Nothing was written.' -f $rows.Count, $full)
    } else { 'Declined. Nothing was written.' }
    return
}

# ------------------------------------------------------------------ apply
if ($PSCmdlet.ParameterSetName -eq 'Apply') {
    if (-not $WhatIfPreference -and -not (Test-Admin)) { Write-Warning 'Not elevated. -Apply writes under HKLM, so run it from an elevated shell. Add -WhatIf to preview as a normal user. Nothing was changed.'; exit 1 }
    if (-not $WhatIfPreference) { 'Note: I have run this write path on one setting only, with -SettingGuid. See the header.' }
    $want = @('HIDDEN', 'NOSHOW'); if ($IncludeAbsent) { $want += 'NOVALUE' }
    $targets = @($rows | Where-Object { $want -contains $_.State })
    if ($ProcessorOnly) { $targets = @($targets | Where-Object { $_.SubGuid -eq $PROCESSOR }) }
    if ($SettingGuid) {
        if ($SettingGuid -notmatch $GUIDRX) { Write-Warning "Not a GUID: $SettingGuid. Nothing was changed."; exit 1 }
        $one = @($rows | Where-Object { $_.Kind -eq 'setting' -and $_.Guid -eq $SettingGuid.ToLower() })
        if ($one.Count -eq 0) { Write-Warning "No setting with GUID $SettingGuid. Nothing was changed."; exit 1 }
        # a single named setting is taken whatever its state, so one with no value can be given one
        $targets = @($one | Where-Object { $_.State -ne 'visible' })
        if ($targets.Count -eq 0) { ('{0} is already visible (Attributes {1}). Nothing to do.' -f $one[0].Name, (Format-Attr $one[0].Attributes)); return }
    }
    $left = 0
    if (-not $SettingGuid) { $left = @($rows | Where-Object { $_.State -eq 'NOVALUE' -and (-not $ProcessorOnly -or $_.SubGuid -eq $PROCESSOR) }).Count }
    if ($targets.Count -eq 0) { 'Nothing to do: no setting in scope is hidden.'; return }
    if (-not $BackupPath) {
        $dir = $PSScriptRoot; if (-not $dir) { $dir = (Get-Location).Path }
        $BackupPath = Join-Path $dir ('power-attributes-backup-{0}.csv' -f (Get-Date -Format 'yyyyMMdd-HHmmss'))
    }
    $BackupPath = Resolve-Full $BackupPath

    # No backup, no writes. Declining the backup under -Confirm stops everything.
    if ($PSCmdlet.ShouldProcess($BackupPath, ('Write backup of all {0} current Attributes values' -f $rows.Count))) {
        $n = Write-BackupCsv $rows $BackupPath
        ('Backup: {0} rows -> {1}' -f $n, $BackupPath)
    } elseif (-not $WhatIfPreference) {
        'Backup declined, so nothing was changed.'
        return
    }
    $done = 0; $failed = 0
    foreach ($t in $targets) {
        $new = New-Value $t.Attributes $aoac $t.Kind
        if ($null -ne $t.Attributes -and $new -eq $t.Attributes) { continue }
        $nm = $t.Name; if (-not $nm) { $nm = '(no name registered)' }
        $what = 'Set Attributes {0} -> {1}  [{2} / {3}]' -f (Format-Attr $t.Attributes), $new, $t.SubName, $nm
        if ($PSCmdlet.ShouldProcess($t.Path, $what)) {
            try { Set-ItemProperty -LiteralPath $t.Path -Name Attributes -Value $new -Type DWord -ErrorAction Stop; $done++ }
            catch { $failed++; Write-Warning ('FAILED {0} :: {1}' -f $t.Path, $_.Exception.Message) }
        } elseif ($WhatIfPreference) { $done++ }
    }
    if ($WhatIfPreference) {
        $vw = 'values'; if ($done -eq 1) { $vw = 'value' }
        ('Would change {0} {1}. Nothing was written, not even the backup.' -f $done, $vw)
    } else {
        ('Changed {0}, failed {1}.' -f $done, $failed)
        ('Undo, from an elevated shell: powershell -NoProfile -ExecutionPolicy Bypass -File "{0}" -Revert "{1}"' -f $PSCommandPath, $BackupPath)
        "Close and reopen Power Options to see them: control.exe 'powercfg.cpl,,3'"
    }
    if ($left -gt 0 -and -not $IncludeAbsent) { ('{0} settings with no Attributes value were left alone. -IncludeAbsent covers them.' -f $left) }
    return
}

# ------------------------------------------------------------------ list (default)
$msText = 'unknown'; if ($ms -eq 1) { $msText = 'Modern Standby (S0 low power idle)' } elseif ($ms -eq 0) { $msText = 'classic sleep (S3 class)' }
''
('Sleep model: {0}' -f $msText)
if ($aoac) { 'On my Modern Standby machine only settings with Attributes bit 1 (value 2) were in Power Options.' }
'To open the dialog from PowerShell: control.exe ''powercfg.cpl,,3'''
$hid = @($settings | Where-Object { $_.State -eq 'HIDDEN' }).Count
$nos = @($settings | Where-Object { $_.State -eq 'NOSHOW' }).Count
$nov = @($settings | Where-Object { $_.State -eq 'NOVALUE' }).Count
('{0} settings in {1} groups.' -f $settings.Count, @($settings | Group-Object SubName).Count)
('  HIDDEN  {0,3}   bit 0 set' -f $hid)
('  NOSHOW  {0,3}   Modern Standby, value present without bit 1' -f $nos)
('  NOVALUE {0,3}   Modern Standby, no Attributes value at all' -f $nov)
('  shown   {0,3}   (some of these still need hardware you may not have: battery, lid, brightness)' -f ($settings.Count - $hid - $nos - $nov))

foreach ($g in ($settings | Group-Object SubGuid | Sort-Object { $_.Group[0].SubName })) {
    $list = @($g.Group); if (-not $All) { $list = @($list | Where-Object { $_.State -ne 'visible' }) }
    if ($list.Count -eq 0) { continue }
    $counts = @('HIDDEN', 'NOSHOW', 'NOVALUE') | ForEach-Object { $st = $_; '{0} {1}' -f @($g.Group | Where-Object { $_.State -eq $st }).Count, $st.ToLower() }
    ''
    $sw = 'settings'; if ($g.Group.Count -eq 1) { $sw = 'setting' }
    ('== {0}  {1}   ({2} {3}: {4})' -f $g.Group[0].SubName, $g.Name, $g.Group.Count, $sw, ($counts -join ', '))
    foreach ($s in ($list | Sort-Object Name, Guid)) {
        $nm = $s.Name; if (-not $nm) { $nm = '(no name registered)' }
        ('   {0,-7} attr {1,-6} {2}  {3}' -f $s.State, (Format-Attr $s.Attributes), $s.Guid, $nm)
    }
}
$subHidden = @($rows | Where-Object { $_.Kind -eq 'subgroup' -and $_.State -eq 'HIDDEN' })
if ($subHidden.Count -gt 0) { ''; 'Whole subgroups hidden by flag:'; $subHidden | ForEach-Object { '   ' + $_.SubName + '  ' + $_.Guid } }
''
'Nothing was changed. -Apply -WhatIf prints what -Apply would write.'
