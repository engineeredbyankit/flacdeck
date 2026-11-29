# Working on FlacDeck

## How it's put together

- `FlacDeck/Audio/`: the player engine on AVAudioEngine. A decoder thread decodes a few seconds ahead into a lock-free ring buffer, and the audio thread only copies samples (plus an 8 ms fade on pause, resume and seek, and FlacDeck's own volume on outputs whose volume macOS can't set). Output devices, sample rates, bit depth (the output stream's physical format) and exclusive mode (hog mode) go through the Core Audio HAL. What FlacDeck changed on an output stays in its settings until it's put back, so after a crash or a force quit the next quit still puts it back. Settings → Sound can add silence after a rate change (off by default) for DACs that need a moment to lock to the new rate. `OutputVolume.swift` follows and sets the Mac's own volume for its output, which is what the volume bar shows.
- `FlacDeck/Library/`: a FLAC header reader (stream info, tags, pictures), AVFoundation for the other formats, the GRDB (SQLite) index, rescans and folder watching, lyrics, albums and artists (`Catalog.swift`). There can be several music folders (`MusicFolder.swift`). One that isn't there, like a drive that's unplugged, keeps its songs in the index, hidden, and a scan only removes songs when it could read the whole folder and the folder is still there at the end. `LibraryModel.swift` picks drives back up when macOS mounts them, and `DriveEjectWatcher.swift` closes a song on a drive that's being ejected so the eject goes through.
- `FlacDeck/Player/`: the queue (shuffle, repeat, Up Next), the sleep timer, Now Playing and media keys, and the state saved between launches.
- `FlacDeck/Views/`: the SwiftUI screens, plus the AppKit table for All Songs (`SongTableView.swift`). `Theme.swift` has the metal play button, the bars and the other shared pieces.
- `FlacDeckWidget/`: the desktop widget. The app writes the playing song and the look to `~/Library/Application Support/FlacDeck/Widget`, which the widget is allowed to read. A click outside the widget's buttons opens `flacdeck://open`, which brings FlacDeck's window up.
- `Shared/`: code in both the app and the widget: the colors (`Palette.swift`) and the widget's buttons. The buttons are audio playback intents, so macOS runs them inside FlacDeck and starts it if needed.
- `Config/Signing.xcconfig`: reads your team from `Config/Local.xcconfig`, which stays out of git. The TelemetryDeck app ID for the usage count (`TELEMETRYDECK_APP_ID`, see `FlacDeck/App/UsageCount.swift`) goes there too. Without it a build sends nothing and Settings doesn't show the switch.
- `FlacDeck/AppIcon.icon`: the app icon, an Icon Composer file. It has the silver look for the Default icon style and the black one for Dark, and macOS picks between them. Xcode makes the plain icons for macOS 14 and 15 from it.
- `FlacDeck/App/Updates.swift`: updates through [Sparkle](https://sparkle-project.org): the Check for Updates… menu item and the Updates row in Settings → General. Where FlacDeck looks for updates (`SUFeedURL`) and the public half of the update key (`SUPublicEDKey`) are in `FlacDeck-Info.plist`.
- `tools/make-dmg.sh`: the installer DMG and `appcast.xml`, see Making a release.

## Making a release

1. Raise the version in the project: `MARKETING_VERSION` and `CURRENT_PROJECT_VERSION`, both the same number, like `1.2`. Sparkle compares `CURRENT_PROJECT_VERSION`, so it has to go up every release.
2. Add the version to `CHANGELOG.md`, and change "What's new" in the README to it.
3. `sh tools/make-dmg.sh`. It makes `dist/FlacDeck-<version>.dmg` and `dist/appcast.xml`.
4. On GitHub, make a release with the tag `<version>` (just the number, like `1.2`), attach both files as they are and keep "Set as the latest release" on.

FlacDeck reads `appcast.xml` from `releases/latest/download/`, so the release marked latest is what everyone gets offered. The appcast links the DMG under the tag, which is why the tag has to be the version exactly.

The update key: the private half is in my login Keychain, where Sparkle's `generate_keys` made it (Keychain Access shows it as "Private key for signing Sparkle updates"). The public half is `SUPublicEDKey`. An update has to be signed with this key (Sparkle also takes one whose app has the same Apple signature as the installed one, which is how keys can be changed), so the key needs a backup: `generate_keys -x <file>` exports it and `generate_keys -f <file>` puts it into the Keychain on another Mac. Sparkle's tools are in `DerivedData/FlacDeck/SourcePackages/artifacts/sparkle/Sparkle/bin/` after a build.

## Debugging

Debug builds write a log to `.debug/flacdeck.log` in the project folder and read commands from `.debug/commands.txt`, one per line (the file is used up as it's read):

```
status | devices | library | queue
play <file or folder path> | playall | pause | resume | toggle | next | prev | stop
seek <seconds> | shuffle | repeat | rescan | reveal
view home|folders|songs|albums|artists|now|playlist <id> | album <title> | artist <name>
search <text> | bench <file> | verify <file>|all
theme system|light|dark | style glass|standard | accent silver|cover | layout grid|list
volume <0 to 1>|mute | macvolume <0 to 1> | macmute on|off | pick <n> | sleep <minutes>|song|off | upnext [move <from> <to>|remove <index>|clear|add <title words>|next <title words>]
scrolltest | shot [name] | lyrics [download|missing|verify|deleteall|probe <text>] | history | playlists
playlist new <name> | add <id> <count> | delete <id> | play <id>
widget | widget restart | widget cmd|run <message> | watch on|off
window close|status|tables|settings|sidebar|about | openurl <url>
```

`openurl flacdeck://open` does what a click on the widget does (try it after `window close`). `macvolume 0.3` and `macmute on` change the Mac's volume the way the keys do, and the volume bar should follow. `pick 4` plays the first 4 songs of All Songs the way Play does on a selection of 4. `widget` prints what the widget reads. `widget cmd toggle` runs a widget command directly, and `widget run toggle` goes the way a widget button does and logs how long it took. Messages: `toggle`, `next`, `previous`, `shuffle`, `repeat`, `seek:0.5` (0 to 1) and `playlist:<id>`.

`scrolltest` scrolls through All Songs at a steady speed and logs the frame rate (open All Songs first). `bench` times opening, seeking and decoding a file. `verify` decodes FLAC files and checks the samples against the MD5 in each file's header, which shows the decoder output is bit-exact. `shot` saves each open window as a PNG in `.debug/shots` (effects behind the window, like Liquid Glass, don't show in it, and neither do the sidebar's rows: `window sidebar` draws those on their own). `sleep 0.25` starts a 15 second sleep timer, to try the fade.

`.debug/library-root.txt` (one path) points a debug build at a test music folder instead of your real one. `.debug/data-root.txt` (one path) makes a debug build keep its library index, playlists and history in that folder, and its settings in their own place (`com.engineeredbyankit.flacdeck.test`), so tests don't touch your real library, playlists or settings.

More commands for the music folders and the output:

```
folders | addfolder <path> | removefolder <path> | checkfolders | playlist pathadd <id> <path>
exclusive on|off | silence <seconds> | appname <bundle ID or -> [pid] | fixedvolume on|off | mem | searchbench <text> | recentbench | quit
```
