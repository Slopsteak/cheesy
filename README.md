# Cheesy

A native macOS app (SwiftUI, Liquid Glass, macOS 26+) for managing GameCube SD cards that run
[Swiss](https://github.com/emukidid/swiss-gc), with game libraries on local folders or SMB shares.

## What it does

- **Swiss and GBI**: detects the installed versions (reading the version from inside the DOL), checks
  GitHub / Extrems' Corner for releases, and installs or updates in place. Settings, game configs,
  cheats and saves on the card stay untouched.
- **Libraries**: local folders or SMB shares. Disc metadata and banners are read from ISO, NKit, TGC,
  CISO, GCZ and RVZ/WIA (zstd) images and cached.
- **Syncing**: "Sync to…" in a library compares it with each card in both directions. Games
  missing from the card are installed; games on the card that the library lacks are copied into
  the library (keeping their folder below `Games/`; this direction can be switched off). Games
  are matched by game ID, disc and revision, so a converted ISO on the card matches its RVZ or
  GCZ original, then by a 64-sample fingerprint. Formats Swiss can't boot are converted first,
  into the library's `.swissmanager/converted` folder. Nothing in a library is deleted or
  overwritten, and per-game Swiss configs are synced both ways (newest wins).
- **NKit conversion** (default; Settings › Converting switches to plain ISO): conversions write
  NKit images, which leave out the filler between a disc's files and boot in Swiss directly.
  Full-size ISOs that NKit shrinks by 5% or more are converted too, and a sync replaces a card's
  full ISO with the NKit copy. The writer (`Disc/NKit.swift`, hot loops in `Disc/nkit_junk.c`)
  follows Nanook's NKit exactly, so its output is byte-identical to NKit's. Each new image is
  rebuilt in memory and only kept if its CRC matches the original disc. Diagnostic discs and
  trimmed images stay ISO.
- **No fragmentation**: files are written sequentially with `F_NOCACHE`. macOS's FAT driver fills
  gaps first-fit and ignores `F_ALLOCATECONTIG`, so before each large file the app reads the card's
  free-space map and reserves the gaps with a preallocated filler file (see `FreeSpaceProbe.swift`).
  Card Health reads the FAT directly and can rewrite fragmented files or rebuild the whole card.
- **Formatting**: FAT32 (or exFAT) with the cluster size chosen for the card and the data region
  aligned to 4 MiB erase blocks. Afterwards it writes the markers that stop Spotlight, fseventsd,
  Trash and Time Machine from writing to the card.
- **Clean unmount**: the sidebar eject button removes `._*`, `.DS_Store` and similar files (found with
  raw `readdir`, because Foundation hides `._*` files on FAT) before ejecting.
- **Config editor**: global `swiss/settings/global.ini` and per-game `swiss/settings/game/<ID>.ini`.

## Building

Open `SwissManager.xcodeproj` and run the `SwissManager` scheme. The project signs ad hoc. Sign with
your own Apple Development identity if you rebuild often, because macOS's "removable volume" privacy
grant is tied to the signature:

```sh
xcodebuild -project SwissManager.xcodeproj -scheme SwissManager -derivedDataPath build/DerivedData \
  CODE_SIGN_IDENTITY="Apple Development" build
```

Tests use Swift Testing. Fixtures come from a backup of a real card (`SWISS_TEST_CARD`), and the FAT
integration tests use a small FAT32 disk image mounted at `/Volumes/TESTCARD`. The destructive format
test only runs on a separate scratch image you name with
`TEST_RUNNER_SWISS_TEST_FORMAT_VOLUME=/Volumes/FMTTEST`. Use a different `-derivedDataPath` for
tests than for the app you run, because the test build is coverage-instrumented.
`TEST_RUNNER_SWISS_TEST_NKIT` (NKit images made by Nanook's NKit, separated by `|`) checks that each
rebuilds to its original disc and converts back to the same bytes; `TEST_RUNNER_SWISS_TEST_ISO`
converts real full-size ISOs.

## Privileges

Most USB card readers' raw devices belong to root. Card Health, gap-aware placement and
formatting open the device through Apple's `/usr/libexec/authopen`, which asks for an
administrator password (with the app's own prompt) and passes the open file descriptor back to
the app. Everything else happens in the app process: the FAT is read in-process, and
`newfs_msdos` / `newfs_exfat` get the device as their stdin. No root helper runs.

`authopen` checks the app's **Removable Volumes** permission, so allow that when macOS asks.
Disk images need no password. Gap-aware placement can be turned off in Settings.

For debugging, `Cheesy --analyze-fat /dev/rdiskNsM out.json` writes a fragmentation
report (run it with `sudo` for a real card reader).

## Other consoles

Console specifics live behind `ConsolePlatform`, `LoaderComponent`, `ConfigSpec` and `StorageBackend`
(`Platform/`). A PS2 / PSBBN version would add a `PS2Platform` and an APA/PFS `StorageBackend`, since
PSBBN drives aren't FAT and macOS can't mount them.

## Third-party code

`SwissManager/Vendor/zstd`: the zstd decompressor (single-file build of v1.5.7), BSD license.

`SwissManager/Disc/NKit.swift` and `nkit_junk.c`: ported from Nanook's NKit v1 (junk generator, NKit
writer and reader, CRC forcing), MIT License, Copyright (c) 2019 Nanook.
