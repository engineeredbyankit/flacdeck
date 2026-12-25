<img alt="FlacDeck's logo" src="docs/screenshots/logo.png" width="112">

# FlacDeck

A free and open source FLAC and hi-res music player for the Mac. Get it at [engineeredbyankit.in/app/flacdeck](https://engineeredbyankit.in/app/flacdeck/).

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/glass-home-dark.png">
  <img alt="FlacDeck's Home page in the Liquid Glass look" src="docs/screenshots/glass-home-light.png">
</picture>

<p>
  <img alt="Now Playing in Liquid Glass, with synced lyrics and Up Next" src="docs/screenshots/glass-now-playing.png" width="32%">
  <img alt="The Gallery look, with the player on the left" src="docs/screenshots/gallery.png" width="32%">
  <img alt="The Studio look, with the player on the right" src="docs/screenshots/studio.png" width="32%">
</p>

I keep all my music as FLAC files in folders, and I wanted a Mac player that works the way Poweramp does on Android: browse by folder, play the files bit-perfect, and look good doing it. I couldn't find one I liked, so I made FlacDeck.

It plays FLAC, ALAC, MP3, AAC, WAV and AIFF, and also Opus, Ogg Vorbis, Monkey's Audio (APE), WavPack and DSD (DSF and DFF, played as PCM). FLAC is what it's built for.

## What it does

- **Folders first.** Your music shows up folder by folder, as a grid of covers or a list. Play or shuffle any folder, with everything inside it.
- **More than one music folder, on any drive.** Add as many as you like in Settings → Library, on your Mac or on external drives. When a drive isn't plugged in its songs stay in your library, hidden, and they come back on their own when you plug it in. Ejecting a drive while a song on it plays just pauses the song.
- **Albums, Artists and All Songs** for when you want them. Albums and artists can be a grid of covers or a list, and each page remembers which. All Songs is one big table you can sort, with the format of every file (FLAC 16/44.1, 24/96 and so on), and like a playlist it shows how long all your songs are.
- **Bit-perfect playback.** FlacDeck switches your Mac's output to each song's sample rate and to the most bits the output has (24 or 32), so a 24/96 file plays at 96 kHz with all its 24 bits. Both go back when you quit. Songs at the same rate play gapless. If your DAC cuts the first notes or pops when the rate changes, Settings → Sound can add a little silence first.
- **Pick the output.** The speaker button next to the volume sends the music to your DAC while the rest of your Mac stays on its speakers. Unplug the DAC and the music pauses, plug it in again and FlacDeck goes back to it.
- **Exclusive mode** (Settings → Sound, off by default). While a song plays, FlacDeck has the output to itself: macOS moves other apps and alert sounds to another output, like your Mac's speakers, so they don't mix into the music, and Now Playing shows when a song plays bit-perfect. The volume keys move with them, so use FlacDeck's volume bar. When you pause, everything goes back.
- **ReplayGain for untagged songs.** FlacDeck can measure songs without the tags (ReplayGain 2.0, the same loudness standard streaming services use) and keeps the result in its own library. Your files aren't changed.
- **Crossfade** (Settings → Playback, off by default). Songs fade into each other, except the ones that follow each other on an album.
- **Equalizer.** Ten faders, bass and treble knobs and a live curve, with normal presets, popular ones people share online, and your own. It imports presets from Poweramp, EasyEffects, Rockbox and foobar2000, [AutoEq](https://autoeq.app)'s settings for your headphones, and filters from Equalizer APO and Room EQ Wizard. Off by default, and off the music plays untouched.
- **CUE sheets.** An album in one long file with a .cue next to it (or in its tags) shows up as its songs, and they play without a gap.
- **Synced lyrics** that scroll with the song. They come from your files, an .lrc file next to the song or [lrclib.net](https://lrclib.net), and once found they're saved, so they work offline too. When you want to see more of them, what's under them folds into a slim bar.
- **Up Next you can edit.** Play Next and Add to Queue put songs right after the playing one, ahead of the rest of the playlist. Drag songs to reorder them, take them out, clear the whole thing, or save it as a playlist.
- **Sleep timer** for 15 to 90 minutes, or until the song ends. With a set time the music fades out over the last 10 seconds. The time only counts while music plays, so pausing for a while doesn't use it up.
- **Volume** that is your Mac's volume, so the bar moves with the volume keys and FlacDeck sends the music untouched. On outputs macOS can't set the volume of, like some USB DACs, the bar turns FlacDeck down itself, with dither at the output's bit depth so quiet parts stay clean. Keep it at 100% for bit-perfect playback. Now Playing says so when that's the only thing in the way.
- **ReplayGain** (Settings → Playback, off by default). Plays songs about equally loud, by track or by album, from the ReplayGain tags in your files. Songs without the tags play as they are, nothing is turned up so far that it clips, and Now Playing shows what it does to each song.
- **Opens music from Finder.** FlacDeck is in Finder's Open With menu for every format it plays, and Settings can make it your default music player. Drag songs or folders from Finder onto the window, the mini player or the Dock icon and they play. A file that isn't in one of your music folders plays all the same, without being added to the library.
- **Home** shows your week of listening, what you played last, what you play most and what you added recently.
- **Favorites.** Click the heart in the player bar or on Now Playing, or right-click any song. They have their own page, newest first.
- **Get Info.** Right-click a song to see its format, sample rate, bit depth, size, path and every tag in the file.
- **Playlists in and out.** File → Import Playlist reads M3U8 and M3U files from other players and says how many songs aren't in your library. Export writes a playlist as an M3U8 that other players open too. Only songs from a CUE sheet don't open in them, and FlacDeck says how many of those there are.
- **Playlists**, a **mini player** that stays on top of other windows, and a **desktop widget** in four sizes. The widget's play button works even when FlacDeck is closed.
- **Three looks.** Liquid Glass (macOS 26 and later) lets your wallpaper or the playing song color the window. Gallery puts the player on the left and big covers next to it. Studio keeps the player and Up Next on the right, always there. Each one has a dark and a light version with silver metal controls, and you switch in Settings whenever you like. The accent is silver, or it can take its color from the playing song's cover.
- Media keys, headphone buttons and Control Center work, and it opens where you left off.

## What's new in 1.4

- A new logo, in steel and copper.
- Three looks: Liquid Glass, Gallery and Studio. Pick one in Settings → Appearance, in dark or light.
- Liquid Glass takes its color from your wallpaper, or from the playing song.
- A new Home with the last song big at the top, and a new Now Playing with bigger lyrics and Up Next.
- Only hi-res songs have the box around their format in All Songs, so you spot them right away.
- When another app stops using your output, the music goes back to its own sample rate by itself.

Everything that changed in each version is in [CHANGELOG.md](CHANGELOG.md).

## Install

1. Download the newest `FlacDeck-<version>.dmg` from [FlacDeck's page](https://engineeredbyankit.in/app/flacdeck/) or from [Releases](https://github.com/engineeredbyankit/flacdeck/releases).
2. Open it and drag FlacDeck onto Applications.
3. The first time, macOS won't open it because it isn't notarized by Apple. Go to System Settings → Privacy & Security, scroll down and click Open Anyway. After that it opens normally.
4. FlacDeck uses the `Flac Music` folder in your Documents if there is one. Otherwise it asks you to pick your music folder. You can add more folders later in Settings → Library.
5. For the widget, right-click the desktop, choose Edit Widgets and search for FlacDeck.

If you use [Homebrew](https://brew.sh), this does steps 1 and 2:

```sh
brew install --cask engineeredbyankit/tap/flacdeck
```

Press `y` when it asks if you trust it, then go on with step 3.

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
| ⌘0 / ⌘1 / ⌘2 / ⌘3 / ⌘4 / ⌘5 | Home / Folders / All Songs / Albums / Artists / Favorites |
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
