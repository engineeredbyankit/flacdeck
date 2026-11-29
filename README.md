# FlacDeck

A free and open source FLAC player for the Mac.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/now-playing-dark.png">
  <img alt="FlacDeck's Now Playing page with synced lyrics" src="docs/screenshots/now-playing-light.png">
</picture>

<p>
  <img alt="FlacDeck's Home page" src="docs/screenshots/home.png" width="49%">
  <img alt="Now Playing in pure black" src="docs/screenshots/now-playing-black.png" width="49%">
</p>

I keep all my music as FLAC files in folders, and I wanted a Mac player that works the way Poweramp does on Android: browse by folder, play the files bit-perfect, and look good doing it. I couldn't find one I liked, so I made FlacDeck.

It plays FLAC, ALAC, MP3, AAC, WAV and AIFF, but FLAC is what it's built for.

## What it does

- **Folders first.** Your music shows up folder by folder, as a grid of covers or a list. Play or shuffle any folder, with everything inside it.
- **More than one music folder, on any drive.** Add as many as you like in Settings → Library, on your Mac or on external drives. When a drive isn't plugged in its songs stay in your library, hidden, and they come back on their own when you plug it in. Ejecting a drive while a song on it plays just pauses the song.
- **Albums, Artists and All Songs** for when you want them. All Songs is one big table you can sort, with the format of every file (FLAC 16/44.1, 24/96 and so on), and like a playlist it shows how long all your songs are.
- **Bit-perfect playback.** FlacDeck switches your Mac's output to each song's sample rate and to the most bits the output has (24 or 32), so a 24/96 file plays at 96 kHz with all its 24 bits. Both go back when you quit. Songs at the same rate play gapless. If your DAC cuts the first notes or pops when the rate changes, Settings → Sound can add a little silence first.
- **Exclusive mode** (Settings → Sound, off by default). While a song plays, FlacDeck has the output to itself: macOS moves other apps and alert sounds to another output, like your Mac's speakers, so they don't mix into the music, and Now Playing shows when a song plays bit-perfect. The volume keys move with them, so use FlacDeck's volume bar. When you pause, everything goes back.
- **Synced lyrics** that scroll with the song. They come from your files, an .lrc file next to the song or [lrclib.net](https://lrclib.net), and once found they're saved, so they work offline too.
- **Up Next you can edit.** Play Next and Add to Queue put songs right after the playing one, ahead of the rest of the playlist. Drag songs to reorder them, take them out, or clear the whole thing.
- **Sleep timer** for 15 to 90 minutes, or until the song ends. With a set time the music fades out over the last 10 seconds.
- **Volume** that is your Mac's volume, so the bar moves with the volume keys and FlacDeck sends the music untouched. On outputs macOS can't set the volume of, like some USB DACs, the bar turns FlacDeck down itself, so keep it at 100% for bit-perfect playback. Now Playing says so when that's the only thing in the way.
- **Home** shows your week of listening, what you played last, what you play most and what you added recently.
- **Playlists**, a **mini player** that stays on top of other windows, and a **desktop widget** in four sizes. The widget's play button works even when FlacDeck is closed.
- **Black and silver.** Pure black in dark mode, silver in light mode, with metal controls. On macOS 26 and later you can also pick Liquid Glass, in light and dark mode. The accent is silver, or it can take its color from the playing song's cover.
- Media keys, headphone buttons and Control Center work, and it opens where you left off.

## What's new in 1.2

- More than one music folder, on your Mac or on external drives (Settings → Library). Songs on a drive that isn't plugged in stay in your library and come back on their own when you plug it in.
- The output also switches to the most bits it has (24 or 32), not only to the song's sample rate.
- Exclusive mode in Settings → Sound (off by default), and Now Playing shows when a song plays bit-perfect.
- Silence after a rate change (off by default), for DACs that cut the first notes or pop when the rate changes.
- All Songs shows how long all your songs are.
- Faster with big libraries, and no dark bar at the top in full screen (macOS 15 and later).

Everything that changed in each version is in [CHANGELOG.md](CHANGELOG.md).

## Install

1. Download the newest `FlacDeck-<version>.dmg` from [Releases](https://github.com/engineeredbyankit/flacdeck/releases).
2. Open it and drag FlacDeck onto Applications.
3. The first time, macOS won't open it because it isn't notarized by Apple. Go to System Settings → Privacy & Security, scroll down and click Open Anyway. After that it opens normally.
4. FlacDeck uses the `Flac Music` folder in your Documents if there is one. Otherwise it asks you to pick your music folder. You can add more folders later in Settings → Library.
5. For the widget, right-click the desktop, choose Edit Widgets and search for FlacDeck.

From 1.1, FlacDeck updates itself. On the second launch it asks if it should check for updates by itself, and FlacDeck → Check for Updates… checks right away. When there's a new version it asks before installing it, and an update installed this way doesn't need the Open Anyway step. 1.0 can't update itself, so if you have it, download the newest DMG once by hand (step 3 may come up once more).

FlacDeck needs a Mac with Apple silicon and macOS 14 or later, and Liquid Glass needs macOS 26. I use it and test it on the latest macOS, so if something looks off on 14 or 15, please open an issue.

## Keyboard

| Keys | Action |
| --- | --- |
| Space | Play / pause |
| ⌘→ / ⌘← | Next / previous |
| ⌥⌘→ / ⌥⌘← | Forward / back 10 seconds |
| ⌘S | Shuffle on / off |
| ⌘R | Repeat: off, all, one |
| ⌘L | Show the playing song |
| ⇧⌘P | Now Playing |
| ⌘0 / ⌘1 / ⌘2 / ⌘3 / ⌘4 | Home / Folders / All Songs / Albums / Artists |
| ⌘F | Search |
| ⌘N | New playlist |
| ⌥⌘M | Mini player |
| ⇧⌘D | Switch between light and dark |
| Delete | Remove the selected songs from Up Next or a playlist |

The sleep timer is in the toolbar (the moon) and in the Playback menu.

## Privacy

There's no account. FlacDeck goes online for three things only:

- Lyrics: it looks them up on lrclib.net for the song you're playing while "Look for lyrics online" is on in Settings → Lyrics, and when you press Search Again or Download Lyrics for All Songs.
- Updates: it downloads `appcast.xml` from FlacDeck's newest release here on GitHub to see if there's a new version, once a day while "Check for updates automatically" is on in Settings → General (it asks on the second launch), and when you click Check for Updates. It's a plain download with FlacDeck's version in it. A new version is downloaded only after you say yes, and it installs only if it's signed by me. Updates go through [Sparkle](https://sparkle-project.org).
- Usage count: once a day it tells [TelemetryDeck](https://telemetrydeck.com) that it was used, so I can see how many people use FlacDeck. It sends a random ID made on your Mac (hashed before it leaves) and the app version. No song names, no files, nothing about your music. You can turn it off in Settings → General. The code is in `FlacDeck/App/UsageCount.swift` if you want to see exactly what goes out. Only the DMG from Releases sends it; a build you make yourself sends nothing.

Your library index, playlists, listening history and saved lyrics stay on your Mac, in `~/Library/Application Support/FlacDeck`.

## Building it yourself

You need Xcode 26 or later.

1. Clone the repo and open `FlacDeck.xcodeproj`.
2. Make a file `Config/Local.xcconfig` with your Apple developer team in it: `DEVELOPMENT_TEAM = YOUR_TEAM_ID`. A free Apple ID works. You can also pick a team under Signing & Capabilities instead.
3. Press Run. The first time, Xcode fetches the three packages FlacDeck uses, [GRDB](https://github.com/groue/GRDB.swift), [Swift Atomics](https://github.com/apple/swift-atomics) and [Sparkle](https://github.com/sparkle-project/Sparkle).

`sh tools/make-dmg.sh` makes a Release build and packs it into `dist/FlacDeck-<version>.dmg`. With FlacDeck's update key in the Keychain (so on my Mac) it also makes `dist/appcast.xml` for the update check. How the code is laid out, and the debug commands, are in [docs/development.md](docs/development.md).

## Support

FlacDeck is free. If it's useful to you and you'd like to help, you can [sponsor me on GitHub](https://github.com/sponsors/engineeredbyankit) or [send something through PayPal](https://paypal.me/AnkitChoudhary277). Bug reports and ideas are welcome in Issues too.

## License

MIT, see [LICENSE](LICENSE). The libraries FlacDeck uses are listed in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
