# Changelog

What changed in each version of FlacDeck. The DMGs are on the [Releases](https://github.com/engineeredbyankit/flacdeck/releases) page.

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
