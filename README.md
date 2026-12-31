<p align="center">
  <img src="docs/header.png" alt="Cheesy" width="640">
</p>

Cheesy is a native Mac app for managing GameCube SD cards that run
[Swiss](https://github.com/emukidid/swiss-gc). It prepares the card, installs Swiss, and keeps the card
in sync with a folder of games on your Mac or network. It needs macOS 26 or later.

It exists because copying games to a card with Finder tends to cause "too fragmented" errors in Swiss.
Finder can leave a game scattered across the card in many pieces, and Swiss can't load a game that is
split into too many. Cheesy writes each game in one piece instead.

## Features

- **Installs and updates Swiss** for PicoBoot, PicoLoader, FlippyDrive, GC Loader, SD2SP2, Action Replay
  and the Wii Homebrew Channel, and Game Boy Interface too. Your settings and saves stay on the card.
- **Syncs game libraries** from local folders or SMB shares to your cards, and copies games that only
  the card has back to the library.
- **Reads ISO, NKit, CISO, GCZ, TGC, RVZ and WIA**, with titles and banners. Formats Swiss can't boot are
  converted automatically, and your originals are kept.
- **Saves space with NKit.** Filler data is left out, and every converted game is checked against the
  original disc.
- **Prevents fragmentation**, which can stop Swiss from loading a game, and repairs cards that already
  have it.
- **Formats cards** as FAT32 or exFAT with settings suited to Swiss.
- **Edits Swiss settings**, both global and per game.
- **Ejects cleanly**, removing the hidden files macOS leaves on cards.

## Quick start

This sets up a new SD card with Swiss and a folder of games. You need a GameCube or Wii that can already
start Swiss from an SD card, for example through one of the mods or loaders listed above.

1. **Install Cheesy.** Download the DMG from the
   [latest release](https://github.com/Slopsteak/cheesy/releases/latest), open it, and drag Cheesy to
   Applications.
2. **Insert the SD card** and open Cheesy. Allow access to removable volumes when macOS asks. The card
   appears in the sidebar under **Swiss**. If it doesn't, click **+** next to **Swiss** and choose it.
3. **Format the card.** Select it, open **Card Actions** (the **…** button in the toolbar) and choose
   **Format Card…**. Keep the suggested FAT32 settings, turn off **Keep my files**, type the card's name
   and click **Erase**. **This erases everything on the card, so check that you selected the right one.**
4. **Install Swiss.** Click **Install Swiss…**, choose your **Boot Method**, and click **Install**.
5. **Add your games.** Click **+** next to **Library**, choose **Local Folder…**, pick the folder that
   holds your games, and click **Add**.
6. **Copy them to the card.** With the library selected, click **Sync to…**, then **Sync** next to your
   card. To copy only some games, select them first. macOS may ask for your password, because Cheesy
   reads the card directly to keep each game in one piece.
7. **Eject.** When the sync finishes, click the eject button next to the card in the sidebar. Put the
   card in your console, start Swiss, and open the **Games** folder.

When you add games to the folder later, repeat steps 6 and 7.

## AI usage disclosure

Cheesy was built with heavy use of AI coding tools, including Anthropic's Claude. That covers the code,
the tests and this documentation. Expect mistakes a human author might not have made, and please
[report](https://github.com/Slopsteak/cheesy/issues) any you find.

The app itself has no AI features and sends none of your data to an AI service.

## Liability warning

**Use Cheesy at your own risk.** It formats drives, and it rewrites and deletes files on SD cards. A bug, a
failing card or a wrong click can cause permanent data loss. Back up your cards, saves and games first.

Cheesy is provided "as is", without warranty of any kind. To the extent the law allows, its authors and
contributors are not liable for lost data, damaged hardware or any other harm that comes from using it.

Cheesy includes no games. Use only games you have the legal right to copy. It is an independent project,
not affiliated with or endorsed by Nintendo, or by the makers of Swiss, Game Boy Interface or the
hardware named here.

## Development

Open `SwissManager.xcodeproj` in Xcode 26 or later and run the `SwissManager` scheme.
[docs/DEVELOPMENT.md](docs/DEVELOPMENT.md) covers how the app works, tests and releases.

## License

Cheesy is licensed under the [GNU General Public License, version 3](LICENSE). If you distribute Cheesy or
a modified version of it, you must offer its source code under the same license.

It includes code from these projects. Their notices are in [NOTICE.txt](SwissManager/NOTICE.txt).

- [Project Nayuki](https://www.nayuki.io/page/forcing-a-files-crc-to-any-value): CRC forcing, GPL version 3
  or later. Used in `SwissManager/Disc/NKit.swift`.
- [NKit v1](https://github.com/Nanook/NKitv1) by Nanook: NKit writer and reader, MIT License.
  Used in `SwissManager/Disc/NKit.swift` and `nkit_junk.c`.
- [Dolphin](https://github.com/dolphin-emu/dolphin) (CC0) and [nod](https://github.com/encounter/nod) (MIT
  License): junk generator. Used in `SwissManager/Disc/nkit_junk.c` and `WIADiscSource.swift`.
- [Zstandard](https://github.com/facebook/zstd): decompressor (single-file build of v1.5.7), BSD License.
  Used in `SwissManager/Vendor/zstd`.
