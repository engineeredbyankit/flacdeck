# Changelog

What changed in each version of FlacDeck. The DMGs are on the [Releases](https://github.com/engineeredbyankit/flacdeck/releases) page.

## 1.4 (2026-12-19)

- Three looks to pick from in the new Settings → Appearance, each with its own layout, in dark and light. Switching takes effect right away
- Liquid Glass (macOS 26 and later, the default there): nearly black with the colors of your wallpaper, or of the playing song if you pick that under Glass color. A new Home with the last song big at the top, and a new Now Playing with bigger lyrics and Up Next in a silver card. The card folds into a slim bar when you want to see more of the lyrics, and stays that way until you open it again
- Gallery (the default before macOS 26, and in place of Standard): the player and Up Next in a panel on the left, the sections as tabs along the top, and big covers
- Studio: small section icons on the left, and the cover, controls and Up Next always on the right. The tiles with the format, the output and the album fold into a slim bar too, for more of the lyrics
- A Playlists page with every playlist as a cover, in Gallery and Studio
- Albums, Artists and Playlists can be a grid of covers or a list, like Folders. The toggle is at the top of each page, and each page remembers its own
- New logo: the music note in steel on a spun metal disc, with the inside of the ribbon in copper. The app icon has a light and a dark version and works with the clear and tinted icon styles
- The desktop widget is redone to match: the play button in metal, the logo on the cover, a thin progress bar, and in the large sizes the song's format and Up Next with covers in a silver card. It's dark or light like your Mac, and with macOS's clear and tinted widget styles it's on glass
- All Songs: the Time column isn't cut off anymore, and only hi-res songs have the box around their format, so they stand out
- Settings doesn't overlap the playlists at the bottom of the sidebar anymore, and New Playlist is the + next to Playlists
- Page titles are at the same height on every page
- When another app stops using the output, the note about it goes away after a few seconds and the song plays at its own sample rate again. It used to stay until FlacDeck was started again
- Selected songs have the same soft highlight in every list, and their names are easy to read in light mode too
- Long lines of synced lyrics aren't cut off at the end while they're sung
- Every song's lyrics start at the top. They used to stay where the last song's were scrolled to, until the first line was sung
- Tiling, zooming or resizing the window in the moment the song or the page changes can't make FlacDeck quit anymore
- With the accent from the cover, every icon and name takes the next song's color. Now and then one stayed in the last song's color
- Artist and album pages scroll as a whole, so there's room for more songs, and songs fade out before they get to the player bar
- Home doesn't show a playlist and the folder with the same name next to each other
- Save… in Up Next is now called Save as Playlist
- ⌘L shows the playing song from every page, and right after launch. It used to work only once the Playback menu had been opened

## 1.3 (2026-12-19)

- Equalizer in Settings, off by default: ten faders, bass and treble knobs, a live curve, normal presets, popular ones people share online, and your own. It turns the music down by as much as the curve goes up, so nothing clips
- Import equalizer settings: presets from Poweramp, EasyEffects, Rockbox and foobar2000, AutoEq's settings for your headphones, and filters from Equalizer APO and Room EQ Wizard
- Import Lyrics File… in a song's right-click menu and in the lyrics menu, for .lrc and .txt files
- Opus, Ogg Vorbis, Monkey's Audio (APE), WavPack and DSD (DSF and DFF) files play, with their tags, covers, lyrics and ReplayGain. APE and WavPack play bit for bit, DSD is converted to PCM at 88.2 or 96 kHz
- Output picker: the speaker button next to the volume and in Settings → Sound. FlacDeck can play through your DAC while the rest of the Mac uses another output
- CUE sheets: an album in one file shows and plays as its songs, from a .cue next to it or a CUESHEET tag
- Crossfade in Settings → Playback, 2 to 12 seconds, off by default. Songs that follow each other on an album play without a fade, and so do songs at different sample rates
- Favorites: a heart in the player bar, on Now Playing and in the right-click menu, and a Favorites page in the sidebar and the View menu (⌘5), newest first
- Open With: FlacDeck is in Finder's Open With menu for every format it plays, and Settings → General can make it the default player. Files that aren't in a music folder play without being added to the library
- Drag songs or folders from Finder onto the window, the mini player or the Dock icon to play them
- Import Playlist… and Export… for M3U8 and M3U playlists. After an import it says how many songs aren't in the library
- Save Up Next as a playlist, in the same order
- Get Info on a song: format, sample rate, bit depth, size, path and every tag in the file
- ReplayGain in the new Settings → Playback (off by default), by track or by album. Nothing clips
- ReplayGain for songs without the tags: Scan in Settings → Playback measures them. The result stays in FlacDeck's library, your files aren't changed. Without a scan they play as they are
- FlacDeck's own volume, on outputs whose volume macOS can't set, is dithered at the output's bit depth. At 100% the music still plays untouched
- The sleep timer only counts while music plays
- Now Playing says "Switching to 96 kHz…" while the output changes its sample rate
- Shuffle and repeat have their own color when they're on, and the mini player has both
- The sleep timer, mini player and light/dark buttons also show on folder, album and artist pages
- New dark app icon
- Playlists can hold the same song more than once

## 1.2 (2026-11-29)

- More than one music folder, on any drive: Add Folder… in Settings → Library, and each folder is watched
- A drive that isn't plugged in keeps its songs, hidden, and they come back on their own when it's plugged in again. Ejecting a drive while a song on it plays pauses the song
- In playlists and Up Next, songs on a drive that isn't plugged in show greyed out and get skipped
- When the music folder isn't there at launch, FlacDeck keeps it instead of switching to Documents/Flac Music
- Bit depth: the output also goes to the most bits it has (24 or 32), and both rate and bits go back when you quit (after a crash, at the next quit)
- Exclusive mode in the new Settings → Sound (off by default): FlacDeck has the output to itself while a song plays, and Now Playing shows when a song plays bit-perfect
- Silence after a rate change in Settings → Sound (off by default), for DACs that cut the first notes of a song or pop when the rate changes
- Now Playing shows the bits the song plays with: a 24-bit song in a 32-bit output says 24-bit
- On outputs macOS can't set the volume of, Now Playing says when FlacDeck's own volume is the only thing keeping a song from bit-perfect
- When another app uses the output, the note shows the app's name, not the bundle ID of one of its helpers
- Full screen (macOS 15 and later): no dark bar at the top, the toolbar shows when the pointer goes to the top of the screen
- Lyrics say "from the song file" instead of "from Saved in the song file"
- All Songs shows how long all your songs are, like playlists do
- Faster with big libraries (tried with about 108,000 songs): launch, search, albums and artists

## 1.1 (2026-11-29)

- Updates with Sparkle: FlacDeck → Check for Updates…, and an Updates row in Settings → General
- 1.0 can't update itself, so going from 1.0 to a newer version takes one download by hand
- tools/make-dmg.sh also makes appcast.xml, signed with the update key
- README: updates, Apple silicon, PayPal

## 1.0 (2026-11-28)

First release. A FLAC player for the Mac, inspired by Poweramp. Folders, albums and artists, bit-perfect playback that switches the output to each song's sample rate, synced lyrics, an Up Next you can edit, a sleep timer, a mini player and a desktop widget. Black and silver look, with Liquid Glass on macOS 26 and later.
