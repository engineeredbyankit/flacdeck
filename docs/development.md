# Working on FlacDeck

## How it's put together

- `FlacDeck/Audio/`: the player engine on AVAudioEngine. A decoder thread decodes a few seconds ahead into a lock-free ring buffer, and the audio thread only copies samples (plus an 8 ms fade on pause, resume and seek, and FlacDeck's own volume on outputs whose volume macOS can't set). Below 100% that volume dithers to the bit depth the output keeps (TPDF, `RenderContext.swift`), 16 or 24 bits. Outputs that take floats or 32 bits get the plain volume, since nothing is cut off there. At 100% the samples aren't touched. ReplayGain (off by default) travels with the samples in the ring buffer, one gain per frame, and is multiplied with the volume in that same step, so there's one dither and a gapless change from a song with tags to one without is exact to the sample. The tags are read from the file when a song is opened (`CustomTags.swift`, `ReplayGain.swift`), not from the library. Output devices, sample rates, bit depth (the output stream's physical format) and exclusive mode (hog mode) go through the Core Audio HAL. FlacDeck plays through the Mac's output, or the one picked with the output picker (kept by UID, so a DAC that comes back is picked up again; the Mac's output while it's away). What FlacDeck changed on an output stays in its settings until it's put back, so after a crash or a force quit the next quit still puts it back. Settings → Sound can add silence after a rate change (off by default) for DACs that need a moment to lock to the new rate. `OutputVolume.swift` follows and sets the Mac's own volume for its output, which is what the volume bar shows.
- `FlacDeck/Library/`: a FLAC header reader (stream info, tags, pictures), AVFoundation for the other formats, the GRDB (SQLite) index, rescans and folder watching, lyrics, albums and artists (`Catalog.swift`). There can be several music folders (`MusicFolder.swift`). One that isn't there, like a drive that's unplugged, keeps its songs in the index, hidden, and a scan only removes songs when it could read the whole folder and the folder is still there at the end. `LibraryModel.swift` picks drives back up when macOS mounts them, and `DriveEjectWatcher.swift` closes a song on a drive that's being ejected so the eject goes through.
- `FlacDeck/Player/`: the queue (shuffle, repeat, Up Next), the sleep timer, Now Playing and media keys, and the state saved between launches.
- `FlacDeck/Views/`: the SwiftUI screens, plus the AppKit table for All Songs (`SongTableView.swift`). Each look (Liquid Glass, Gallery, Studio) has its own window, Home and Now Playing in `Glass/`, `Gallery/` and `Studio/`; the other pages are shared and take their sizes from `PageStyle` in `PageContent.swift`. `Theme.swift` has the metal play button, the bars and the other shared pieces.
- `FlacDeckWidget/`: the desktop widget. The app writes the playing song, its colors, Up Next and their covers to `~/Library/Application Support/FlacDeck/Widget`, which the widget is allowed to read. On the desktop macOS often draws a widget in one color and puts its own glass behind it; only pictures keep their colors. So the metal, the logo and the Up Next card are drawn as pictures first (`ColorPicture`). A click outside the widget's buttons opens `flacdeck://open`, which brings FlacDeck's window up.
- `Shared/`: code in both the app and the widget: the colors (`Palette.swift`), the brushed silver (`SilverMetal.swift`) and the widget's buttons. The buttons are audio playback intents, so macOS runs them inside FlacDeck and starts it if needed.
- `Config/Signing.xcconfig`: reads your team from `Config/Local.xcconfig`, which stays out of git. The TelemetryDeck app ID for the usage count (`TELEMETRYDECK_APP_ID`, see `FlacDeck/App/UsageCount.swift`) goes there too. Without it a build sends nothing and Settings doesn't show the switch.
- `FlacDeck/AppIcon.icon`: the app icon, an Icon Composer file. It has one picture for the Default icon style (`logo-light.png`), one for Dark (`logo-dark.png`), and the note alone in greys for Clear and Tinted (`note-mono.png`). The two pictures fill the icon shape exactly, with the edge of the metal drawn in. Xcode makes the plain icons for macOS 14 and 15 from it. The logo inside the app is `BrandIcon` in `Assets.xcassets`, always the dark one.
- `FlacDeck/App/Updates.swift`: updates through [Sparkle](https://sparkle-project.org): the Check for Updates… menu item and the Updates row in Settings → General. Where FlacDeck looks for updates (`SUFeedURL`) and the public half of the update key (`SUPublicEDKey`) are in `FlacDeck-Info.plist`.
- `tools/make-dmg.sh`: the installer DMG and `appcast.xml`, see Making a release.

The equalizer is twelve filters in `Equalizer.swift`: ten bands, and a low and a high shelf for bass and treble. They run on the audio thread and glide on every sample when something moves. The presets, with where the popular ones are from, are in `EqualizerPreset.swift`. `EqualizerImport.swift` reads other programs' presets and fits the ten bands and the two knobs to the ones made for other bands. A preset with a kind of filter it doesn't know is refused, since leaving the filter out would change the sound.

`FlacDeck/Audio/Decoders/` has the formats Apple's decoders don't play on every macOS FlacDeck supports. `BlockDecoder` is the part they share, and `ExtraFormats` picks the right one. Opus goes through libopus with FlacDeck's own Ogg reader (`OggPackets.swift`), Vorbis through libvorbisfile, WavPack through libwavpack and APE through the Monkey's Audio SDK, which is C++ and has a small C face (`MonkeysAudio.h`). DSD has no library: `DSDDecoder.swift` reads DSF and DFF files and turns the one-bit stream into PCM with a low-pass filter, at the level it was recorded. DFF files compressed with DST don't play. `ExtraTags.swift` reads the tags of all of them into the same struct as a FLAC file's. Every library is BSD licensed and built from source. A new one has to be MIT or BSD too, and its notice goes into `THIRD_PARTY_NOTICES.md` and `FlacDeck/Credits.html` (About FlacDeck).

A song of a CUE sheet is a row of its own in the library, with the path `Album.flac#cue03` (`CueSheet.swift`). `Track.filePath` and `Track.url` are the audio file, `Track.path` is only the song's name in the library, playlists, favorites and history. The player opens the file through `PartDecoder`, which makes the part look like a file of its own.

## Making a release

1. Raise the version in the project: `MARKETING_VERSION` and `CURRENT_PROJECT_VERSION`, both the same number, like `1.2`. Sparkle compares `CURRENT_PROJECT_VERSION`, so it has to go up every release.
2. Add the version to `CHANGELOG.md`, and change "What's new" in the README to it.
3. `sh tools/make-dmg.sh`. It makes `dist/FlacDeck-<version>.dmg` and `dist/appcast.xml`.
4. On GitHub, make a release with the tag `<version>` (just the number, like `1.2`), attach both files as they are and keep "Set as the latest release" on.
5. In [homebrew-tap](https://github.com/engineeredbyankit/homebrew-tap), change `version` and `sha256` in `Casks/flacdeck.rb`. `shasum -a 256 dist/FlacDeck-<version>.dmg` prints the checksum.

FlacDeck reads `appcast.xml` from `releases/latest/download/`, so the release marked latest is what everyone gets offered. The appcast links the DMG under the tag, which is why the tag has to be the version exactly.

The update key: the private half is in my login Keychain, where Sparkle's `generate_keys` made it (Keychain Access shows it as "Private key for signing Sparkle updates"). The public half is `SUPublicEDKey`. An update has to be signed with this key (Sparkle also takes one whose app has the same Apple signature as the installed one, which is how keys can be changed), so the key needs a backup: `generate_keys -x <file>` exports it and `generate_keys -f <file>` puts it into the Keychain on another Mac. Sparkle's tools are in `DerivedData/FlacDeck/SourcePackages/artifacts/sparkle/Sparkle/bin/` after a build.

## Debugging

Debug builds write a log to `.debug/flacdeck.log` in the project folder and read commands from `.debug/commands.txt`, one per line (the file is used up as it's read):

```
status | devices | library | queue
play <file or folder path> | playall | pause | resume | toggle | next | prev | stop
seek <seconds> | shuffle | repeat | rescan | reveal
view home|folders|songs|albums|artists|favorites|playlists|now|playlist <id> | album <title> | artist <name>
search <text> | bench <file> | verify <file>|all
theme system|light|dark | style glass|gallery|studio | glasscolor wallpaper|song | size <width> <height> | type <search text> | accent silver|cover | layout [folders|albums|artists|playlists] grid|list
volume <0 to 1>|mute | macvolume <0 to 1> | macmute on|off | pick <n> | sleep <minutes>|song|off|status | upnext [move <from> <to>|remove <index>|clear|add <title words>|next <title words>]
scrolltest | shot [name] | realshot [name] | lyrics [download|missing|verify|deleteall|probe <text>] | history | playlists
playlist new <name> | add <id> <count> | delete <id> | play <id>
widget | widget restart | widget cmd|run <message> | watch on|off
window close|status|tables|settings|sidebar|about|mini|fullscreen|drops | openurl <url> | openfiles <path>[|<path>…]
```

`openurl flacdeck://open` does what a click on the widget does (try it after `window close`). `macvolume 0.3` and `macmute on` change the Mac's volume the way the keys do, and the volume bar should follow. `pick 4` plays the first 4 songs of All Songs the way Play does on a selection of 4. `widget` prints what the widget reads. `widget cmd toggle` runs a widget command directly, and `widget run toggle` goes the way a widget button does and logs how long it took. Messages: `toggle`, `next`, `previous`, `shuffle`, `repeat`, `seek:0.5` (0 to 1) and `playlist:<id>`.

`scrolltest` scrolls through All Songs at a steady speed and logs the frame rate (open All Songs first). `bench` times opening, seeking and decoding a file. `verify` decodes FLAC files and checks the samples against the MD5 in each file's header, which shows the decoder output is bit-exact. `shot` saves each open window as a PNG in `.debug/shots` (effects behind the window, like Liquid Glass, don't show in it, and neither do the sidebar's rows: `window sidebar` draws those on their own). `sleep 0.25` starts a 15 second sleep timer, to try the fade. `mouse` clicks or drags in one of the debug build's own windows and `keys` types into it, without moving the real pointer (bring the window to the front first). `compare` decodes any file and a WAV of what should come out, and logs how far apart they are, also after 60 seeks: "exact" for a lossless format. `dithertest` runs the volume code on a very quiet tone and logs what comes out: the same samples at 100%, and below that whole steps of the output's bit depth with an error that is noise (variance 0.25) and no distortion left after averaging. `capture start`, then `capture <file>`, writes exactly what FlacDeck sent to the output in between as raw stereo floats, to compare with the decoded song; with `silent on` the output itself gets silence meanwhile.

`.debug/library-root.txt` (one path) points a debug build at a test music folder instead of your real one. `.debug/data-root.txt` (one path) makes a debug build keep its library index, playlists and history in that folder, and its settings in their own place (`com.engineeredbyankit.flacdeck.test`, plus the folder's name when it isn't `data`), so tests don't touch your real library, playlists or settings.

More commands for the music folders and the output:

```
folders | addfolder <path> | removefolder <path> | checkfolders | playlist pathadd <id> <path> | playlist import <file> | playlist export <id> <file>
exclusive on|off | silence <seconds> | appname <bundle ID or -> [pid] | fixedvolume on|off | dithertest | favorite current|<title words>|list | info current|<title words>|off | replaygain off|track|album | capture start|<file> | silent on|off | output mac|<name> | testoutput on|off | eq off|<10 gains> [<bass> <treble>] | crossfade <seconds> | gainscan [stop] | compare <file>|<reference WAV> | mouse <window title>|<x> <y> [<to x> <to y>] [double] | keys <window title>|<text> | import lyrics <title words>|<file> | import eq <file>[|<file>…] | mem | searchbench <text> | recentbench | quit
```
