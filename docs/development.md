# Working on FlacDeck

## How it's put together

- `FlacDeck/Audio/`: the player engine on AVAudioEngine. A decoder thread decodes a few seconds ahead into a lock-free ring buffer, and the audio thread only copies samples (plus an 8 ms fade on pause, resume and seek, and FlacDeck's own volume on outputs whose volume macOS can't set). Output devices and sample rates go through the Core Audio HAL. `OutputVolume.swift` follows and sets the Mac's own volume for its output, which is what the volume bar shows.
- `FlacDeck/Library/`: a FLAC header reader (stream info, tags, pictures), AVFoundation for the other formats, the GRDB (SQLite) index, rescans and folder watching, lyrics, albums and artists (`Catalog.swift`).
- `FlacDeck/Player/`: the queue (shuffle, repeat, Up Next), the sleep timer, Now Playing and media keys, and the state saved between launches.
- `FlacDeck/Views/`: the SwiftUI screens, plus the AppKit table for All Songs (`SongTableView.swift`). `Theme.swift` has the metal play button, the bars and the other shared pieces.
- `FlacDeckWidget/`: the desktop widget. The app writes the playing song and the look to `~/Library/Application Support/FlacDeck/Widget`, which the widget is allowed to read. A click outside the widget's buttons opens `flacdeck://open`, which brings FlacDeck's window up.
- `Shared/`: code in both the app and the widget: the colors (`Palette.swift`) and the widget's buttons. The buttons are audio playback intents, so macOS runs them inside FlacDeck and starts it if needed.
- `Config/Signing.xcconfig`: reads your team from `Config/Local.xcconfig`, which stays out of git. The TelemetryDeck app ID for the usage count (`TELEMETRYDECK_APP_ID`, see `FlacDeck/App/UsageCount.swift`) goes there too. Without it a build sends nothing and Settings doesn't show the switch.
- `FlacDeck/AppIcon.icon`: the app icon, an Icon Composer file. It has the silver look for the Default icon style and the black one for Dark, and macOS picks between them. Xcode makes the plain icons for macOS 14 and 15 from it.
- `tools/make-dmg.sh`: the installer DMG.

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

`.debug/library-root.txt` (one path) points a debug build at a test music folder instead of your real one.
