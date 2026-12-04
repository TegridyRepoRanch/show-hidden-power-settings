# Show hidden Windows 11 power settings (processor boost mode missing from Power Options)

A PowerShell script that lists every Windows power setting the Power Options dialog leaves out, shows which flag is keeping each one out, and can put them back in the dialog after writing a CSV backup of every flag. One file, Windows PowerShell 5.1 or PowerShell 7.

I wrote it after finding that "Processor performance boost mode" wasn't in Power Options on my Windows 11 mini PC. Back in August I'd run the unhide command every guide gives on it, and assumed it had been visible ever since. On a Modern Standby machine that command wasn't enough.

## Why a setting isn't in the dialog

Every setting has a DWORD called `Attributes`:

```
HKLM\SYSTEM\CurrentControlSet\Control\Power\PowerSettings\<subgroup GUID>\<setting GUID>\Attributes
```

The Windows SDK's `powrprof.h` names two bits in it: `POWER_ATTRIBUTE_HIDE` (1) and `POWER_ATTRIBUTE_SHOW_AOAC` (2). AoAC is Modern Standby (S0 low power idle). Bit 0 hides a setting. On my Modern Standby machine the dialog also wanted bit 1. I read its tree control on 30 November 2026 and none of the 22 named settings at value 0 were listed, while 119 of the 133 at value 2 were (the other 14 want a battery, a lid or a brightness control).

The usual fix is

```
powercfg -attributes SUB_PROCESSOR be337238-0d82-4146-a960-4f3749d470c7 -ATTRIB_HIDE
```

and afterwards the value reads 0. My August script ran it on boost mode, which read 0 when I looked in November, and 0 keeps it out of the dialog. On 30 November I used this script to change that one value from 0 to 2, and the Processor power management group in the dialog went from 74 items to 75, boost mode the new one. Reverting from the script's backup put it back to 0 and it was gone again.

The plain Minimum processor state, Maximum processor state and energy performance preference are at 0 here too, and the dialog listed only their "for Processor Power Efficiency Class 1" and "Class 2" copies. Don't read that as a Windows default. The same August script ran that command on 17 processor settings, these and boost mode among them, and all 17 are in today's 24 processor settings at 0. I never recorded what they read before it ran and I haven't seen an untouched install, so your list may be a lot shorter. Of the 25 settings stuck at a value without bit 1, 24 are in Processor power management and the other is Sleep > Hibernate after.

`powercfg` won't show you any of this. On the active plan here `powercfg /q` prints 169 settings and skips the ones with bit 0 set, `/qh` prints 178, and neither looks at bit 1, so neither can say what the dialog will show.

The flags don't stay where you put them, either. Nine NVMe, AHCI and USB settings I'd set to 2 in August were back at 1 by mid November. All nine keys were last written in the same second on 14 November, about a minute before the first of three boots that morning, the day Windows installed KB5132061. Run the list again after a big update.

## Running it

A file saved through a browser carries the mark of the web, and under `RemoteSigned` `.\show-hidden-power-settings.ps1` refuses to load (I marked a copy and checked). `-ExecutionPolicy Bypass -File` applies to that one process only:

```powershell
# list what the dialog doesn't show (default), then every setting with its flag
powershell -NoProfile -ExecutionPolicy Bypass -File .\show-hidden-power-settings.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File .\show-hidden-power-settings.ps1 -All

# write every current flag to a CSV and change nothing else
powershell -NoProfile -ExecutionPolicy Bypass -File .\show-hidden-power-settings.ps1 -Backup .\flags-before.csv

# print each registry write -Apply would make; writes nothing, not even the backup
powershell -NoProfile -ExecutionPolicy Bypass -File .\show-hidden-power-settings.ps1 -Apply -WhatIf

# elevated: back up every flag, then unhide. -SettingGuid <guid> for one setting, -ProcessorOnly for that group
powershell -NoProfile -ExecutionPolicy Bypass -File .\show-hidden-power-settings.ps1 -Apply

# elevated: put every flag back the way the CSV has it
powershell -NoProfile -ExecutionPolicy Bypass -File .\show-hidden-power-settings.ps1 -Revert .\power-attributes-backup-YYYYMMDD-HHMMSS.csv
```

Swap `powershell` for `pwsh` if you prefer 7. The output was identical apart from timestamps. I've never run the plain `-Apply` line (more on that in the last section).

The default list on my machine (Ryzen AI 9 HX 470 mini PC, Windows 11 25H2 build 26200.9974), cut to three groups and to a few of the 24 processor lines:

```
Sleep model: Modern Standby (S0 low power idle)
On my Modern Standby machine only settings with Attributes bit 1 (value 2) were in Power Options.
To open the dialog from PowerShell: control.exe 'powercfg.cpl,,3'
182 settings in 20 groups.
  HIDDEN    9   bit 0 set
  NOSHOW   25   Modern Standby, value present without bit 1
  NOVALUE   9   Modern Standby, no Attributes value at all
  shown   139   (some of these still need hardware you may not have: battery, lid, brightness)

== Processor power management  54533251-82be-4824-96c1-47b60b740d00   (98 settings: 0 hidden, 24 noshow, 0 novalue)
   NOSHOW  attr 0      bc5038f7-23e0-4960-96da-33abaf5935ec  Maximum processor state
   NOSHOW  attr 0      893dee8e-2bef-41e0-89c6-b55d0929964c  Minimum processor state
   NOSHOW  attr 0      36687f9e-e3a5-4dbf-b1dc-15eb381c6863  Processor energy performance preference policy
   NOSHOW  attr 0      be337238-0d82-4146-a960-4f3749d470c7  Processor performance boost mode
   NOSHOW  attr 0      45bcc044-d885-43e2-8605-ee0ec6e96b59  Processor performance boost policy

== Sleep  238c9fa8-0aad-41ed-83f4-97be242c8f20   (10 settings: 0 hidden, 1 noshow, 1 novalue)
   NOVALUE attr absent 94ac6d29-73ce-41a6-809f-6363ba21b47e  Allow hybrid sleep
   NOSHOW  attr 0      9d7815a6-7ee4-497e-8888-515a05f02364  Hibernate after

== USB settings  2a737441-1930-4402-8d77-b2bebba308a3   (4 settings: 3 hidden, 0 noshow, 1 novalue)
   HIDDEN  attr 1      0853a681-27c8-4100-a2fd-82013e970683  Hub Selective Suspend Timeout
   HIDDEN  attr 1      498c044a-201b-4631-a522-5c744ed4e678  Setting IOC on all TDs
   HIDDEN  attr 1      d4e98f31-5ffe-4ce1-be31-1b38b384c009  USB 3 Link Power Mangement
   NOVALUE attr absent 48e6b7a6-50f5-4782-a5d4-53bb8f07e226  USB selective suspend setting
```

The spelling of "Mangement" is Windows'. The names come from the power API, and settings with no name registered (three in the processor group here) are listed by GUID. `-SettingGuid` takes the GUID as printed.

| State | Meaning | What `-Apply` does |
|---|---|---|
| `HIDDEN` | bit 0 set | clears bit 0, so 1 becomes 2 on Modern Standby and 0 on classic sleep |
| `NOSHOW` | Modern Standby, value present without bit 1 | sets bit 1 |
| `NOVALUE` | Modern Standby, no `Attributes` value at all | nothing, unless you add `-IncludeAbsent` or name the setting with `-SettingGuid`; either writes 2 |

The script reads Modern Standby from the `AoAc` field of `GetPwrCapabilities`, and uses the bit 0 rule alone when that field is 0. Here `-Apply -WhatIf` plans 34 writes (25 from 0 to 2, 9 from 1 to 2), 24 with `-ProcessorOnly` and 43 with `-IncludeAbsent`.

## What -Apply writes, and the way back

Listing, `-All`, `-Backup` and anything with `-WhatIf` only read the registry, and run as a normal user. `-Apply` and `-Revert` write the `Attributes` value under HKLM, so they need an elevated shell. Without one they print a warning, change nothing and exit 1. Neither ever touches a power value or a plan. All they change is what the dialog lists.

Before its first write, `-Apply` exports every flag (183 rows here: the 182 settings and one subgroup that carries a flag of its own) to `power-attributes-backup-YYYYMMDD-HHMMSS.csv` next to the script, or to `-BackupPath`, reads the file back and stops if the row count is off. Answer N to the backup under `-Confirm` and nothing is written. When it's done it prints the `-Revert` command for that backup, in the same `powershell -ExecutionPolicy Bypass -File` form as above.

`-Revert` writes a fresh backup of the flags as they are now before it changes anything, so a revert from the wrong CSV can itself be undone. It only acts on rows whose path is a key one or two GUIDs below `PowerSettings` and whose value is `absent` or 0 to 3, and skips anything else with a warning. A row saying `absent` deletes the value, which puts a setting that had none back the way it was.

Close and reopen Power Options afterwards to see the change.

## How far it's been tested

On 4 December 2026 I ran the default list, `-All`, `-Backup` to a temp file, and `-Apply -WhatIf` plain and with `-ProcessorOnly`, `-SettingGuid` and `-IncludeAbsent`, in Windows PowerShell 5.1 and PowerShell 7.6.10, from an elevated shell. All exited 0, and a read of all 1,157 keys under `PowerSettings` before and after matched. Under `-WhatIf` it wrote no backup file either.

The real write path has run once, on 30 November, on one setting: `-Apply -SettingGuid` on boost mode (0 to 2, and it appeared in the dialog), then `-Revert` in Windows PowerShell 5.1 from the backup `-Apply` had written (2 to 0, and it was gone). A snapshot of every flag afterwards matched the one taken before. The refusals without admin and a `-Revert -WhatIf` on a CSV of bad rows were tested the same day.

I've never run `-Apply` without `-SettingGuid`, the 1-to-2 and absent-to-2 writes, or anything on a machine with classic S3 sleep, because I don't have one. On such a machine the code has `-Apply` write 0 where it finds 1, but I haven't seen it happen. Run `-Apply -WhatIf` first and read what it plans to do.

## The guide this came out of

I turned CPU boost off on that mini PC in August and got several things wrong before I measured them. The write-up covers what boost off cost in clocks, watts and time, which processor settings reach which cores on a chip with two core types, and what the scheduling values did. It comes with a read-only status script that checks every plan. It's $9 on Gumroad: [Boost off on a Ryzen AI mini PC: what I measured and what I got wrong](https://tegridyreporanch.gumroad.com/l/cool-quiet-boost-off).

MIT licensed, see [LICENSE](LICENSE).
