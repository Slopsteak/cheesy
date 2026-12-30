# Cheesy wording audit

All 217 user-facing descriptions, messages and status lines in the app, as of 2026-12-14.

- `{braces}` mark text filled in by the app. `{game/games}` means it picks one.
- Not included: window titles, short button, menu and field labels, the names of individual Swiss settings, and error text that comes from macOS itself.
- “Swiss” is filled in from the platform setting in a few rows, so a future console version would show its own loader's name there.

## Settings window

| # | Text | Where and when | Source |
|---|---|---|---|
| 1 | Verify with full checksums | Installing: switch | [Sheets.swift:360](SwissManager/Views/Sheets.swift#L360) |
| 2 | By default, games are compared by size and a 64-sample fingerprint. Full checksums read every byte on both sides and are much slower on SD cards. | Installing: under the checksum switch | [Sheets.swift:361](SwissManager/Views/Sheets.swift#L361) |
| 3 | Write games in one piece on cards with gaps | Installing: switch | [Sheets.swift:363](SwissManager/Views/Sheets.swift#L363) |
| 4 | macOS fills gaps left by deleted files first, which splits new games into many pieces. Cheesy reads the card's free-space map to avoid this. Most card readers need your password once per install. | Installing: under the gaps switch | [Sheets.swift:364](SwissManager/Views/Sheets.swift#L364) |
| 5 | NKit leaves out the filler data between a disc's files, so most games take much less space on the card. Swiss boots NKit directly. Full-size ISOs that NKit shrinks by 5% or more are converted when you sync, and every NKit copy is checked to rebuild the original disc exactly. Diagnostic discs always stay ISO. | Converting: when NKit is chosen | [Sheets.swift:373](SwissManager/Views/Sheets.swift#L373) |
| 6 | Games Swiss can't boot (RVZ, GCZ, WIA, CISO) are converted to full 1.4 GB ISO images. ISO files are copied as they are. | Converting: when ISO is chosen | [Sheets.swift:374](SwissManager/Views/Sheets.swift#L374) |

## Library screen

| # | Text | Where and when | Source |
|---|---|---|---|
| 7 | Add a library with the + button next to Library, or insert a Swiss SD card. | Main window, nothing selected (under “No Selection”) | [ContentView.swift:63](SwissManager/Views/ContentView.swift#L63) |
| 8 | Add ISO, NKit, CISO, GCZ or RVZ files to {library folder}. | Empty library (under “No Games”) | [LibraryView.swift:88](SwissManager/Views/LibraryView.swift#L88) |
| 9 | {count} {game/games} must be converted to {NKit/ISO} before Swiss can boot {it/them}. | Banner, part 1: the library has games Swiss can't boot | [LibraryView.swift:104](SwissManager/Views/LibraryView.swift#L104) |
| 10 | {count} full-size {ISO/ISOs} can be stored as NKit, saving about {size} on cards. | Banner, part 2: NKit is chosen and full-size ISOs would shrink | [LibraryView.swift:109](SwissManager/Views/LibraryView.swift#L109) |
| 11 | Originals are kept; converted copies are stored inside the library. | Banner, last part: always follows part 1 or 2 | [LibraryView.swift:111](SwissManager/Views/LibraryView.swift#L111) |
| 12 | The folder is not available. | Banner: the library's folder can't be found | [Collections.swift:37](SwissManager/Model/Collections.swift#L37) |
| 13 | {count} {game/games} · {size} · {folder or share address} · reading {count}… | Line under the library name (“reading” only while discs load) | [LibraryView.swift:116](SwissManager/Views/LibraryView.swift#L116) |
| 14 | macOS asks for your credentials and can save them in your Keychain. | Add SMB Library: under the fields | [Sheets.swift:197](SwissManager/Views/Sheets.swift#L197) |
| 15 | Create New Library in Home Folder | Add Local Library: button | [Sheets.swift:188](SwissManager/Views/Sheets.swift#L188) |

## Sync panel

| # | Text | Where and when | Source |
|---|---|---|---|
| 16 | Insert an SD card to sync games. | No card connected | [LibraryView.swift:197](SwissManager/Views/LibraryView.swift#L197) |
| 17 | Copy games from the card that aren’t in this library | Checkbox, only when syncing the whole library | [LibraryView.swift:208](SwissManager/Views/LibraryView.swift#L208) |
| 18 | Games that match on both sides are skipped. If the card has a different version of a game, the library’s version replaces it. Games in your library are never replaced. Swiss game settings are synced both ways. | Bottom of the panel | [LibraryView.swift:212](SwissManager/Views/LibraryView.swift#L212) |
| 19 | Reading games… | Card row: discs still loading | [LibraryView.swift:257](SwissManager/Views/LibraryView.swift#L257) |
| 20 | Up to date · {size} free | Card row: nothing to sync | [LibraryView.swift:259](SwissManager/Views/LibraryView.swift#L259) |
| 21 | {count} to card · {size} of {size} free | Card row: games to copy (red if they don't fit) | [LibraryView.swift:263](SwissManager/Views/LibraryView.swift#L263) |
| 22 | {count} to shrink as NKit · saves {size} | Card row: full ISOs on the card will be replaced | [LibraryView.swift:269](SwissManager/Views/LibraryView.swift#L269) |
| 23 | {count} to library · {size} | Card row: card games to copy back (red if they don't fit) | [LibraryView.swift:275](SwissManager/Views/LibraryView.swift#L275) |
| 24 | Not enough free space on {card}. Select fewer games. | Tooltip on a disabled Sync button | [LibraryView.swift:285](SwissManager/Views/LibraryView.swift#L285) |
| 25 | Not enough free space for {library}. | Tooltip on a disabled Sync button | [LibraryView.swift:286](SwissManager/Views/LibraryView.swift#L286) |
| 26 | Install Swiss on {card} first. | Tooltip on a disabled Sync button | [LibraryView.swift:287](SwissManager/Views/LibraryView.swift#L287) |

## Card screen

| # | Text | Where and when | Source |
|---|---|---|---|
| 27 | Select a library and use Sync to… to copy games to this card. | Empty card (under “No Games on {card}”) | [DriveView.swift:34](SwissManager/Views/DriveView.swift#L34) |
| 28 | {count} {game/games} · {file system} · {size} KiB clusters · reading {count}… | Line under the card name (“reading” only while discs load) | [DriveView.swift:112](SwissManager/Views/DriveView.swift#L112) |
| 29 | {size} free of {size} | Right side of the capacity bar | [DriveView.swift:262](SwissManager/Views/DriveView.swift#L262) |
| 30 | Swiss can't read {file system} volumes. Format the card as FAT32. | Banner: card isn't FAT or exFAT | [DriveView.swift:119](SwissManager/Views/DriveView.swift#L119) |
| 31 | Swiss isn't installed on this card yet. | Banner: no Swiss on the card | [DriveView.swift:123](SwissManager/Views/DriveView.swift#L123) |
| 32 | {count} {file is/files are} too fragmented for Swiss to boot. | Banner, red: after a health check | [DriveView.swift:133](SwissManager/Views/DriveView.swift#L133) |
| 33 | {count} {file is/files are} fragmented. | Banner, orange: after a health check | [DriveView.swift:134](SwissManager/Views/DriveView.swift#L134) |
| 34 | Could not check for updates ({component}: {reason}) | Banner: GitHub or the GBI site can't be reached | [AppModel.swift:152](SwissManager/Model/AppModel.swift#L152) |
| 35 | Delete {count} {game/games} from {card}? | Delete confirmation: title | [DriveView.swift:98](SwissManager/Views/DriveView.swift#L98) |
| 36 | The files are removed from the card. Copies in your libraries are not affected. | Delete confirmation: message | [DriveView.swift:106](SwissManager/Views/DriveView.swift#L106) |
| 37 | Choose an SD card (or a folder) that holds a Swiss install. | Folder picker opened by the sidebar's + button next to Swiss | [AppModel.swift:48](SwissManager/Model/AppModel.swift#L48) |
| 38 | Insert an SD card | Sidebar: no cards connected | [SidebarView.swift:55](SwissManager/Views/SidebarView.swift#L55) |

## Install or update Swiss and GBI

| # | Text | Where and when | Source |
|---|---|---|---|
| 39 | Files are updated in place. Settings, game configs, cheats and saves on the card are kept. | Bottom of the Swiss sheet (fresh installs and updates) | [GameCubePlatform.swift:57](SwissManager/Platform/GameCubePlatform.swift#L57) |
| 40 | Files are updated in place. Your GBI settings and any extra files in GBI/ are kept. | Bottom of the GBI sheet (fresh installs and updates) | [GameCubePlatform.swift:108](SwissManager/Platform/GameCubePlatform.swift#L108) |
| 41 | Installs ipl.dol and the apploader patch. Updates a .uf2 firmware file if one is on the card. | Boot Method: PicoBoot or PicoLoader | [SwissReleaseService.swift:39](SwissManager/Services/SwissReleaseService.swift#L39) |
| 42 | Installs boot.dol to the card root. | Boot Method: FlippyDrive | [SwissReleaseService.swift:40](SwissManager/Services/SwissReleaseService.swift#L40) |
| 43 | Installs boot.iso to the card root. | Boot Method: GC Loader | [SwissReleaseService.swift:41](SwissManager/Services/SwissReleaseService.swift#L41) |
| 44 | Installs apps/swiss-gc for the Homebrew Channel. | Boot Method: Wii Homebrew Channel | [SwissReleaseService.swift:42](SwissManager/Services/SwissReleaseService.swift#L42) |
| 45 | Installs swiss_rXXXX.dol to the card root for exploit or IPL loaders. | Boot Method: SD2SP2 / Memory Card Exploit | [SwissReleaseService.swift:43](SwissManager/Services/SwissReleaseService.swift#L43) |
| 46 | Installs AUTOEXEC.DOL and swiss_rXXXX.dol for the SD Media Launcher. | Boot Method: Action Replay | [SwissReleaseService.swift:44](SwissManager/Services/SwissReleaseService.swift#L44) |
| 47 | Game Boy Interface | Edition: Standard | [GameCubePlatform.swift:112](SwissManager/Platform/GameCubePlatform.swift#L112) |
| 48 | Accurate timing and colors, more demanding | Edition: High Fidelity | [GameCubePlatform.swift:113](SwissManager/Platform/GameCubePlatform.swift#L113) |
| 49 | Hardware-accurate timing for speedruns | Edition: Speedrunning | [GameCubePlatform.swift:114](SwissManager/Platform/GameCubePlatform.swift#L114) |

## Format Card sheet

| # | Text | Where and when | Source |
|---|---|---|---|
| 50 | {size} · currently {file system}, {size} KiB clusters | Under the title | [Sheets.swift:20](SwissManager/Views/Sheets.swift#L20) |
| 51 | Align to 4 MiB erase blocks | Switch | [Sheets.swift:34](SwissManager/Views/Sheets.swift#L34) |
| 52 | Keep my files (back up, format, restore) | Switch | [Sheets.swift:36](SwissManager/Views/Sheets.swift#L36) |
| 53 | Everything on the card is copied to your Mac, the card is formatted, and every file is written back one at a time. This also removes all fragmentation. Backups are kept in Application Support/Cheesy/Card Backups. | Keep my files is on | [Sheets.swift:41](SwissManager/Views/Sheets.swift#L41) |
| 54 | Everything on the card will be erased. | Keep my files is off (red) | [Sheets.swift:42](SwissManager/Views/Sheets.swift#L42) |
| 55 | Type {card} to confirm | Text field, Keep my files is off | [Sheets.swift:47](SwissManager/Views/Sheets.swift#L47) |
| 56 | FAT32 with large clusters is the most compatible choice for Swiss. After formatting, Spotlight, Trash and fseventsd are disabled on the card. | Bottom of the sheet, always | [Sheets.swift:49](SwissManager/Views/Sheets.swift#L49) |

## Card Health sheet

| # | Text | Where and when | Source |
|---|---|---|---|
| 57 | Checking reads the card's file allocation table directly to find files split into pieces. Most card readers need your password for this, because the card is read as a raw device. | Before the first check | [Sheets.swift:144](SwissManager/Views/Sheets.swift#L144) |
| 58 | No fragmented files. Every game is stored in one piece. | Result: nothing fragmented (green) | [Sheets.swift:111](SwissManager/Views/Sheets.swift#L111) |
| 59 | Every file is within Swiss's limit of 40 fragments, so all games will load. Rewriting is optional. | Result: some fragments, all bootable (green) | [Sheets.swift:123](SwissManager/Views/Sheets.swift#L123) |
| 60 | {count} {file has/files have} more than 40 fragments, which Swiss can't load. Rewrite or rebuild to fix {it/them}. | Result: some files won't boot (red) | [Sheets.swift:127](SwissManager/Views/Sheets.swift#L127) |
| 61 | Rewriting moves each file into one free run on the card. Rebuilding copies everything off, formats, and writes it all back in order. | Above the Rewrite and Rebuild buttons | [Sheets.swift:131](SwissManager/Views/Sheets.swift#L131) |
| 62 | Aligned (relative to partition) | Data alignment row | [Sheets.swift:160](SwissManager/Views/Sheets.swift#L160) |
| 63 | Data starts at {size} KiB | Data alignment row, when not aligned | [Sheets.swift:160](SwissManager/Views/Sheets.swift#L160) |
| 64 | {count}, {count} fragmented | Files row | [Sheets.swift:103](SwissManager/Views/Sheets.swift#L103) |
| 65 | {size} in {count} {run/runs}; largest {size} | Free space row | [Sheets.swift:105](SwissManager/Views/Sheets.swift#L105) |

## Game info sheet

| # | Text | Where and when | Source |
|---|---|---|---|
| 66 | {format} images must be converted before Swiss can boot them. | Warning on the Info tab, and tooltip on the ⚠ in the grid | [DiscMetadata.swift:63](SwissManager/Disc/DiscMetadata.swift#L63) |
| 67 | This disc is not playable in NKit format. Convert it back to a full ISO with NKit. | Same places, for diagnostic discs stored as NKit | [DiscMetadata.swift:66](SwissManager/Disc/DiscMetadata.swift#L66) |
| 68 | Stored as NKit, this disc takes about {size} instead of {size} on a card. | Info tab, when NKit would save space | [GameDetailView.swift:88](SwissManager/Views/GameDetailView.swift#L88) |

## Tooltips

Not listed elsewhere.

| # | Text | Where and when | Source |
|---|---|---|---|
| 69 | Add a library | + next to Library in the sidebar | [SidebarView.swift:36](SwissManager/Views/SidebarView.swift#L36) |
| 70 | Add a drive or folder that holds a Swiss install | + next to Swiss in the sidebar | [SidebarView.swift:67](SwissManager/Views/SidebarView.swift#L67) |
| 71 | Not available | ⚠ on an unreachable library in the sidebar | [SidebarView.swift:111](SwissManager/Views/SidebarView.swift#L111) |
| 72 | Update available | Arrow on a card in the sidebar | [SidebarView.swift:137](SwissManager/Views/SidebarView.swift#L137) |
| 73 | Remove macOS metadata files and unmount | Eject button on a card in the sidebar | [SidebarView.swift:147](SwissManager/Views/SidebarView.swift#L147) |
| 74 | On the selected card | Green check on a game | [GameGrid.swift:127](SwissManager/Views/GameGrid.swift#L127) |
| 75 | Add a component | + next to the version badges on the card screen | [DriveView.swift:196](SwissManager/Views/DriveView.swift#L196) |
| 76 | Up to date | Green check on a version badge | [DriveView.swift:220](SwissManager/Views/DriveView.swift#L220) |

## Activity: task names

The title of each task in the Activity popover. Also the start of the error alert if the task fails.

| # | Text | Where and when | Source |
|---|---|---|---|
| 77 | Syncing {library} with {card} | Sync | [AppModel.swift:191](SwissManager/Model/AppModel.swift#L191) |
| 78 | Installing to {card} | Copy to Card | [AppModel.swift:226](SwissManager/Model/AppModel.swift#L226) |
| 79 | Copying to {library} | Copy to Library | [AppModel.swift:279](SwissManager/Model/AppModel.swift#L279) |
| 80 | Converting {game} | Convert | [AppModel.swift:241](SwissManager/Model/AppModel.swift#L241) |
| 81 | {Installing/Updating} {component} {version} on {card} | Install or update Swiss or GBI | [AppModel.swift:173](SwissManager/Model/AppModel.swift#L173) |
| 82 | Unmounting {card} | Clean & Unmount | [AppModel.swift:125](SwissManager/Model/AppModel.swift#L125) |
| 83 | Removing macOS metadata from {card} | Remove macOS Metadata | [AppModel.swift:388](SwissManager/Model/AppModel.swift#L388) |
| 84 | Checking {card} for fragmentation | Card Health: Check Now | [AppModel.swift:298](SwissManager/Model/AppModel.swift#L298) |
| 85 | Defragmenting {card} | Card Health: Rewrite Fragmented Files | [AppModel.swift:313](SwissManager/Model/AppModel.swift#L313) |
| 86 | Rebuilding {card} | Format with Keep my files on | [AppModel.swift:350](SwissManager/Model/AppModel.swift#L350) |
| 87 | Formatting {card} | Format with Keep my files off | [AppModel.swift:376](SwissManager/Model/AppModel.swift#L376) |

## Activity: status lines

The line under a task's progress bar, also kept in its Details list.

| # | Text | Where and when | Source |
|---|---|---|---|
| 88 | No recent activity | Empty Activity popover | [Sheets.swift:275](SwissManager/Views/Sheets.swift#L275) |
| 89 | Cancelling… / Cancelled | Any task, after it's cancelled | [TaskCenter.swift:30](SwissManager/Model/TaskCenter.swift#L30) |
| 90 | Waiting for games to finish loading | Sync or copy | [AppModel.swift:216](SwissManager/Model/AppModel.swift#L216) |
| 91 | Comparing {count} {game/games} with the card | Sync or copy to card | [AppModel.swift:200](SwissManager/Model/AppModel.swift#L200) |
| 92 | Converting {game} to {NKit/ISO} | Sync or copy to card | [GameInstaller.swift:139](SwissManager/Services/GameInstaller.swift#L139) |
| 93 | Removing old copy of {game} | Sync or copy to card: replacing a game | [GameInstaller.swift:154](SwissManager/Services/GameInstaller.swift#L154) |
| 94 | Copying {game} ({number} of {total}) | Sync or copy to card | [GameInstaller.swift:160](SwissManager/Services/GameInstaller.swift#L160) |
| 95 | Copying {game} to {library} ({number} of {total}) | Sync or copy to library | [GameInstaller.swift:238](SwissManager/Services/GameInstaller.swift#L238) |
| 96 | Installed {count} {game/games}, skipped {count} | End of a sync or copy to card | [GameInstaller.swift:180](SwissManager/Services/GameInstaller.swift#L180) |
| 97 | Copied {count} {game/games} from {card} to {library} | End of a copy to library | [GameInstaller.swift:253](SwissManager/Services/GameInstaller.swift#L253) |
| 98 | {count} {game is/games are} already in {library} | Copy to library | [AppModel.swift:284](SwissManager/Model/AppModel.swift#L284) |
| 99 | {game} is already in {library} | Sync or copy to library | [GameInstaller.swift:235](SwissManager/Services/GameInstaller.swift#L235) |
| 100 | Skipped {game}: a different file named {file} is already in the library | Sync or copy to library | [GameInstaller.swift:236](SwissManager/Services/GameInstaller.swift#L236) |
| 101 | Skipped {count} {file/files} that could not be read as a disc | Copy to library | [AppModel.swift:285](SwissManager/Model/AppModel.swift#L285) |
| 102 | Updated {game ID}.ini on card | Syncing a game's Swiss settings | [GameInstaller.swift:104](SwissManager/Services/GameInstaller.swift#L104) |
| 103 | Updated {game ID}.ini in library | Syncing a game's Swiss settings | [GameInstaller.swift:106](SwissManager/Services/GameInstaller.swift#L106) |
| 104 | Copied {game ID}.ini to card | Syncing a game's Swiss settings | [GameInstaller.swift:108](SwissManager/Services/GameInstaller.swift#L108) |
| 105 | Saved {game ID}.ini to library | Syncing a game's Swiss settings | [GameInstaller.swift:110](SwissManager/Services/GameInstaller.swift#L110) |
| 106 | Config sync failed for {game ID}: {reason} | Syncing a game's Swiss settings | [GameInstaller.swift:115](SwissManager/Services/GameInstaller.swift#L115) |
| 107 | Fragmentation prevention is off for this job: {reason} | Sync, copy or install: password declined or card can't be read | [FreeSpaceProbe.swift:51](SwissManager/Services/FreeSpaceProbe.swift#L51) |
| 108 | Writing NKit, then checking it rebuilds the original disc | Convert | [AppModel.swift:247](SwissManager/Model/AppModel.swift#L247) |
| 109 | Saved {file} ({size}) | End of a conversion | [AppModel.swift:256](SwissManager/Model/AppModel.swift#L256) |
| 110 | Downloading Swiss {version} | Install Swiss | [GameCubePlatform.swift:89](SwissManager/Platform/GameCubePlatform.swift#L89) |
| 111 | Swiss {version} installed ({boot method}) | End of a Swiss install | [GameCubePlatform.swift:96](SwissManager/Platform/GameCubePlatform.swift#L96) |
| 112 | Downloading Game Boy Interface {date} | Install GBI | [GameCubePlatform.swift:152](SwissManager/Platform/GameCubePlatform.swift#L152) |
| 113 | GBI {date} installed | End of a GBI install | [GameCubePlatform.swift:159](SwissManager/Platform/GameCubePlatform.swift#L159) |
| 114 | No update found for {file}; left as is | Install GBI: a GBI file on the card isn't in the new release | [GBIService.swift:122](SwissManager/Services/GBIService.swift#L122) |
| 115 | Writing {file} | Install Swiss or GBI | [SwissInstallService.swift:178](SwissManager/Services/SwissInstallService.swift#L178) |
| 116 | Removing {file} | Install Swiss: an older Swiss file | [SwissInstallService.swift:182](SwissManager/Services/SwissInstallService.swift#L182) |
| 117 | Removing macOS metadata files | Unmount | [AppModel.swift:126](SwissManager/Model/AppModel.swift#L126) |
| 118 | Removed {count} metadata {item/items} | Unmount | [AppModel.swift:128](SwissManager/Model/AppModel.swift#L128) |
| 119 | Unmounting | Unmount | [AppModel.swift:129](SwissManager/Model/AppModel.swift#L129) |
| 120 | {card} can be removed safely | End of an unmount | [AppModel.swift:133](SwissManager/Model/AppModel.swift#L133) |
| 121 | Removed {count} {item/items}; markers: {file names} | End of Remove macOS Metadata | [AppModel.swift:390](SwissManager/Model/AppModel.swift#L390) |
| 122 | Reading file allocation table | Card Health check | [AppModel.swift:299](SwissManager/Model/AppModel.swift#L299) |
| 123 | No fragmented files | End of a Card Health check | [AppModel.swift:304](SwissManager/Model/AppModel.swift#L304) |
| 124 | {count} fragmented {file/files} | End of a Card Health check | [AppModel.swift:304](SwissManager/Model/AppModel.swift#L304) |
| 125 | Rewriting {file} ({number} of {total}) | Rewrite Fragmented Files | [AppModel.swift:320](SwissManager/Model/AppModel.swift#L320) |
| 126 | Rewrote {count} {file/files} | End of Rewrite Fragmented Files | [AppModel.swift:341](SwissManager/Model/AppModel.swift#L341) |
| 127 | Backing up {card} to {folder} | Rebuild Card | [AppModel.swift:354](SwissManager/Model/AppModel.swift#L354) |
| 128 | Backed up {count} files | Rebuild Card | [AppModel.swift:358](SwissManager/Model/AppModel.swift#L358) |
| 129 | Restoring files | Rebuild Card | [AppModel.swift:363](SwissManager/Model/AppModel.swift#L363) |
| 130 | Rebuild complete. Backup kept at {folder} | End of Rebuild Card | [AppModel.swift:369](SwissManager/Model/AppModel.swift#L369) |
| 131 | Partitioning {device} (MBR) | Format or Rebuild Card | [SDFormatter.swift:88](SwissManager/Services/SDFormatter.swift#L88) |
| 132 | {size} KiB clusters are too large for a card this small; using {size} KiB | Format or Rebuild Card | [SDFormatter.swift:107](SwissManager/Services/SDFormatter.swift#L107) |
| 133 | Creating FAT32 with {size} KiB clusters, {count} reserved sectors | Format or Rebuild Card | [SDFormatter.swift:113](SwissManager/Services/SDFormatter.swift#L113) |
| 134 | Creating exFAT with {size} KiB clusters | Format or Rebuild Card | [SDFormatter.swift:116](SwissManager/Services/SDFormatter.swift#L116) |
| 135 | Formatted as {card} | Format or Rebuild Card | [SDFormatter.swift:132](SwissManager/Services/SDFormatter.swift#L132) |
| 136 | Disabled macOS metadata ({file names}) | End of Format or Rebuild Card | [AppModel.swift:368](SwissManager/Model/AppModel.swift#L368) |

## Error messages

Shown in an alert titled “Something went wrong”, after the task's name (“Syncing Games with GAMECUBE: …”), and in the Activity popover, unless noted.

| # | Text | Where and when | Source |
|---|---|---|---|
| 137 | Not enough space: {size} needed, {size} available. | Sync or copy to card | [GameInstaller.swift:129](SwissManager/Services/GameInstaller.swift#L129) |
| 138 | Not enough space in {library}: {size} needed, {size} available. | Sync or copy to library | [GameInstaller.swift:225](SwissManager/Services/GameInstaller.swift#L225) |
| 139 | {library} is not available. Connect it and try again. | Sync or copy to library | [GameInstaller.swift:220](SwissManager/Services/GameInstaller.swift#L220) |
| 140 | Cannot open {file}: {reason} | Any copy | [ContiguousCopier.swift:36](SwissManager/Services/ContiguousCopier.swift#L36) |
| 141 | Cannot create file on destination: {reason} | Any copy | [ContiguousCopier.swift:49](SwissManager/Services/ContiguousCopier.swift#L49) |
| 142 | Not enough free space for {file}. | Any copy | [ContiguousCopier.swift:63](SwissManager/Services/ContiguousCopier.swift#L63) |
| 143 | Read failed: {reason} | Any copy | [ContiguousCopier.swift:75](SwissManager/Services/ContiguousCopier.swift#L75) |
| 144 | {disk} is full. | Any copy; names the disk being written to | [ContiguousCopier.swift:83](SwissManager/Services/ContiguousCopier.swift#L83) |
| 145 | Write failed: {reason} | Any copy | [ContiguousCopier.swift:83](SwissManager/Services/ContiguousCopier.swift#L83) |
| 146 | Source changed while copying. | Any copy | [ContiguousCopier.swift:90](SwissManager/Services/ContiguousCopier.swift#L90) |
| 147 | Could not finish writing to {disk}. | Any copy; names the disk being written to | [ContiguousCopier.swift:91](SwissManager/Services/ContiguousCopier.swift#L91) |
| 148 | Could not finalize {file}: {reason} | Any copy | [ContiguousCopier.swift:98](SwissManager/Services/ContiguousCopier.swift#L98) |
| 149 | No {component} release is available. Check your internet connection. | Install Swiss or GBI (no task name) | [AppModel.swift:167](SwissManager/Model/AppModel.swift#L167) |
| 150 | Swiss {version} is no longer listed on GitHub. | Install Swiss | [GameCubePlatform.swift:86](SwissManager/Platform/GameCubePlatform.swift#L86) |
| 151 | Checksum mismatch for {file}. The download may be damaged. | Install Swiss | [SwissReleaseService.swift:149](SwissManager/Services/SwissReleaseService.swift#L149) |
| 152 | Release is missing {file} | Install Swiss | [SwissInstallService.swift:133](SwissManager/Services/SwissInstallService.swift#L133) |
| 153 | Download failed (HTTP {code}) | Install Swiss or GBI | [SwissReleaseService.swift:162](SwissManager/Services/SwissReleaseService.swift#L162) |
| 154 | GitHub returned HTTP {code} | Update check: the reason in the card screen's banner | [SwissReleaseService.swift:98](SwissManager/Services/SwissReleaseService.swift#L98) |
| 155 | Could not find the device for {card}. | Card Health (no task name) or Format | [AppModel.swift:295](SwissManager/Model/AppModel.swift#L295) |
| 156 | Unsupported file system: not a FAT volume | Card Health | [FATAnalyzer.swift:62](SwissManager/Services/FATAnalyzer.swift#L62) |
| 157 | Could not read the card: {reason} | Card Health | [FATAnalyzer.swift:63](SwissManager/Services/FATAnalyzer.swift#L63) |
| 158 | Only FAT and exFAT cards can be rewritten in place. | Rewrite Fragmented Files | [FreeSpaceProbe.swift:54](SwissManager/Services/FreeSpaceProbe.swift#L54) |
| 159 | Verification failed for {file}; the original was kept. | Rewrite Fragmented Files | [AppModel.swift:326](SwissManager/Model/AppModel.swift#L326) |
| 160 | Could not rename the rewritten copy of {file}: {reason}. It is on the card as {file}. | Rewrite Fragmented Files | [AppModel.swift:334](SwissManager/Model/AppModel.swift#L334) |
| 161 | Size mismatch after copying {file} | Rebuild Card | [AppModel.swift:439](SwissManager/Model/AppModel.swift#L439) |
| 162 | The card did not remount. Your files are safe in {folder}. | Rebuild Card | [AppModel.swift:362](SwissManager/Model/AppModel.swift#L362) |
| 163 | Could not find the card's disk. | Format or Rebuild Card | [SDFormatter.swift:42](SwissManager/Services/SDFormatter.swift#L42) |
| 164 | {card} is on an internal disk. Cheesy only formats removable cards. | Format or Rebuild Card | [SDFormatter.swift:51](SwissManager/Services/SDFormatter.swift#L51) |
| 165 | The disk is larger than 2 TB, which is not an SD card Swiss can use. | Format or Rebuild Card | [SDFormatter.swift:54](SwissManager/Services/SDFormatter.swift#L54) |
| 166 | The card has no partition after erasing. | Format or Rebuild Card | [SDFormatter.swift:143](SwissManager/Services/SDFormatter.swift#L143) |
| 167 | Unexpected diskutil output | Format or Rebuild Card | [SystemTools.swift:59](SwissManager/Services/SystemTools.swift#L59) |
| 168 | Could not open {device}: {reason} | Anything that reads the card directly | [RawDevice.swift:38](SwissManager/Services/RawDevice.swift#L38) |
| 169 | Could not start authorization ({code}). | Anything that reads the card directly | [RawDevice.swift:59](SwissManager/Services/RawDevice.swift#L59) |
| 170 | Authorization was cancelled. | Password prompt dismissed | [RawDevice.swift:83](SwissManager/Services/RawDevice.swift#L83) |
| 171 | Authorization was denied. An administrator account is needed. | Password prompt | [RawDevice.swift:84](SwissManager/Services/RawDevice.swift#L84) |
| 172 | Authorization failed ({code}). | Password prompt | [RawDevice.swift:85](SwissManager/Services/RawDevice.swift#L85) |
| 173 | Could not pass the authorization to authopen. | Anything that reads the card directly | [RawDevice.swift:89](SwissManager/Services/RawDevice.swift#L89) |
| 174 | Could not create a socket: {reason} | Anything that reads the card directly | [RawDevice.swift:100](SwissManager/Services/RawDevice.swift#L100) |
| 175 | macOS did not allow Cheesy to open the card (authopen exit {code}). | Anything that reads the card directly | [RawDevice.swift:129](SwissManager/Services/RawDevice.swift#L129) |
| 176 | Enter a share address like smb://server/share | Add SMB Library: under the fields | [Library.swift:59](SwissManager/Model/Library.swift#L59) |
| 177 | {folder} doesn't exist on the share. | Add SMB Library: under the fields | [Sheets.swift:244](SwissManager/Views/Sheets.swift#L244) |
| 178 | Sign-in was cancelled. | Add SMB Library: under the fields, or the library's banner | [Library.swift:52](SwissManager/Model/Library.swift#L52) |
| 179 | Could not connect to the share (error {code}). | Add SMB Library: under the fields, or the library's banner | [Library.swift:52](SwissManager/Model/Library.swift#L52) |

## Disc errors

Shown on the game's Info tab and as a tooltip on its red ⛔ in the grid. If it happens during a conversion or sync, it appears in the alert and Activity popover instead. The entries marked “Full message” are what people see; the rest fill in {detail}.

| # | Text | Where and when | Source |
|---|---|---|---|
| 180 | The file is not a GameCube disc image. | Full message | [DiscSource.swift:16](SwissManager/Disc/DiscSource.swift#L16) |
| 181 | Could not read the file: {detail} | Full message | [DiscSource.swift:15](SwissManager/Disc/DiscSource.swift#L15) |
| 182 | Unsupported disc format: {detail} | Full message | [DiscSource.swift:17](SwissManager/Disc/DiscSource.swift#L17) |
| 183 | The disc image is damaged: {detail} | Full message | [DiscSource.swift:18](SwissManager/Disc/DiscSource.swift#L18) |
| 184 | The operation was cancelled. | Full message | [DiscSource.swift:20](SwissManager/Disc/DiscSource.swift#L20) |
| 185 | fsync failed | After “Could not read the file:”, converting | [DiscConverter.swift:41](SwissManager/Disc/DiscConverter.swift#L41) |
| 186 | Wii discs are not supported | After “Unsupported disc format:” | [WIADiscSource.swift:48](SwissManager/Disc/WIADiscSource.swift#L48) |
| 187 | {format} compression method {number}; re-save as RVZ (zstd) in Dolphin | After “Unsupported disc format:” | [WIADiscSource.swift:53](SwissManager/Disc/WIADiscSource.swift#L53) |
| 188 | {format} does not need conversion | After “Unsupported disc format:”, converting | [DiscConverter.swift:24](SwissManager/Disc/DiscConverter.swift#L24) |
| 189 | The converted copy failed its check, so it was not kept. Your original file is unchanged. ({detail}) | Full message, converting. {detail} is #190, #195–197, or “It does not rebuild the original disc exactly” | [DiscSource.swift:19](SwissManager/Disc/DiscSource.swift#L19) |
| 190 | Converted image is invalid | {detail} in #189 | [DiscConverter.swift:46](SwissManager/Disc/DiscConverter.swift#L46) |
| 191 | Disc header is truncated | After “The disc image is damaged:”, converting to NKit | [NKit.swift:285](SwissManager/Disc/NKit.swift#L285) |
| 192 | Invalid FST location | After “The disc image is damaged:”, converting to NKit | [NKit.swift:292](SwissManager/Disc/NKit.swift#L292) |
| 193 | Unaligned gap | After “The disc image is damaged:”, converting to NKit | [NKit.swift:333](SwissManager/Disc/NKit.swift#L333) |
| 194 | Disc was not read to the end | After “The disc image is damaged:”, converting to NKit | [NKit.swift:356](SwissManager/Disc/NKit.swift#L356) |
| 195 | Not an NKit image | {detail} in #189 | [NKit.swift:570](SwissManager/Disc/NKit.swift#L570) |
| 196 | NKit rebuild lost its place after {file} (entry {number}, at {offset}, wrote {offset}) | {detail} in #189 | [NKit.swift:733](SwissManager/Disc/NKit.swift#L733) |
| 197 | Rebuilt disc is {count} bytes, expected {count} | {detail} in #189 | [NKit.swift:740](SwissManager/Disc/NKit.swift#L740) |
| 198 | CISO header truncated | After “The disc image is damaged:” | [CompressedSources.swift:20](SwissManager/Disc/CompressedSources.swift#L20) |
| 199 | Invalid CISO block size | After “The disc image is damaged:” | [CompressedSources.swift:22](SwissManager/Disc/CompressedSources.swift#L22) |
| 200 | GCZ header truncated | After “The disc image is damaged:” | [CompressedSources.swift:80](SwissManager/Disc/CompressedSources.swift#L80) |
| 201 | Invalid GCZ header | After “The disc image is damaged:” | [CompressedSources.swift:85](SwissManager/Disc/CompressedSources.swift#L85) |
| 202 | GCZ block {number} is empty | After “The disc image is damaged:” | [CompressedSources.swift:108](SwissManager/Disc/CompressedSources.swift#L108) |
| 203 | Decompression failed | After “The disc image is damaged:” | [CompressedSources.swift:147](SwissManager/Disc/CompressedSources.swift#L147) |
| 204 | WIA header truncated | After “The disc image is damaged:” (RVZ too) | [WIADiscSource.swift:40](SwissManager/Disc/WIADiscSource.swift#L40) |
| 205 | WIA header 2 truncated | After “The disc image is damaged:” (RVZ too) | [WIADiscSource.swift:46](SwissManager/Disc/WIADiscSource.swift#L46) |
| 206 | Group index out of range | After “The disc image is damaged:” (RVZ too) | [WIADiscSource.swift:125](SwissManager/Disc/WIADiscSource.swift#L125) |
| 207 | RVZ seed truncated | After “The disc image is damaged:” | [WIADiscSource.swift:161](SwissManager/Disc/WIADiscSource.swift#L161) |
| 208 | RVZ literal truncated | After “The disc image is damaged:” | [WIADiscSource.swift:167](SwissManager/Disc/WIADiscSource.swift#L167) |
| 209 | zstd error {code} | After “The disc image is damaged:” (RVZ too) | [WIADiscSource.swift:249](SwissManager/Disc/WIADiscSource.swift#L249) |

## macOS password and permission prompts

macOS shows these in its own dialogs and adds its own text around them.

| # | Text | Where and when | Source |
|---|---|---|---|
| 210 | Cheesy wants to read the SD card directly so new games are written in one piece. | Password prompt: sync, copy, install or rewrite | [FreeSpaceProbe.swift:71](SwissManager/Services/FreeSpaceProbe.swift#L71) |
| 211 | Cheesy wants to read the SD card directly to check it for fragmentation. | Password prompt: Card Health | [SystemTools.swift:94](SwissManager/Services/SystemTools.swift#L94) |
| 212 | Cheesy needs permission to erase {card}. | Password prompt: Format or Rebuild Card | [SDFormatter.swift:95](SwissManager/Services/SDFormatter.swift#L95) |
| 213 | Cheesy wants to format {card} with Swiss-optimized settings. | Password prompt: Format or Rebuild Card | [SDFormatter.swift:123](SwissManager/Services/SDFormatter.swift#L123) |
| 214 | Cheesy manages Swiss installs and games on SD cards. | Permission: removable volumes | Info.plist setting |
| 215 | Cheesy reads and writes game libraries stored on network shares. | Permission: network volumes | Info.plist setting |
| 216 | Cheesy can keep game libraries in your Documents folder. | Permission: Documents | Info.plist setting |
| 217 | Cheesy can keep game libraries in your Downloads folder. | Permission: Downloads | Info.plist setting |

## Added on 2026-12-29

| # | Text | Where and when | Source |
|---|---|---|---|
| 218 | Detected on this card: {boot method or edition} | Install or update sheet, under the choice (orange if you pick a different one) | [DriveView.swift:332](SwissManager/Views/DriveView.swift#L332) |
| 219 | This card's files work with both PicoBoot and PicoLoader. Choose the one you have. | Swiss sheet, instead of #218 when nothing on the card tells the two apart | [GameCubePlatform.swift:76](SwissManager/Platform/GameCubePlatform.swift#L76) |
