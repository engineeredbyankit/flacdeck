# Third-party notices

FlacDeck is built with these open source libraries. They're compiled into the app, so their
notices ship with it too (FlacDeck → About FlacDeck).

## GRDB.swift

The library index, listening history and playlists are stored with GRDB.
https://github.com/groue/GRDB.swift

```
Copyright (C) 2015-2025 Gwendal Roué

Permission is hereby granted, free of charge, to any person obtaining a copy of this software and associated documentation files (the "Software"), to deal in the Software without restriction, including without limitation the rights to use, copy, modify, merge, publish, distribute, sublicense, and/or sell copies of the Software, and to permit persons to whom the Software is furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE.
```

## Swift Atomics

The audio thread and the decoder thread share the sample buffer through Swift Atomics,
without locks.
https://github.com/apple/swift-atomics

Licensed under the Apache License, Version 2.0, with the Runtime Library Exception.
The full license: https://github.com/apple/swift-atomics/blob/main/LICENSE.txt

## Lyrics

Lyrics that aren't in your files come from [lrclib.net](https://lrclib.net), a free lyrics
database. FlacDeck asks it about the song you're playing while "Look for lyrics online" is on
in Settings → Lyrics, and whenever you press Search Again or Download Lyrics for All Songs.
