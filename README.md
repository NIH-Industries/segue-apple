# Segue for iOS

Plays a [segue](https://github.com/markryall/segue) collection on a phone, straight from the Backblaze B2 bucket
it's mirrored to. Tracks crossfade or cut from one to the next, and play at an even loudness, going by what
`segue analyse` found.

Only a prototype so far: search, a queue, and playback.

## Building

Needs Xcode and [xcodegen](https://github.com/yonaskolb/XcodeGen).

    segue covers        # collects album art, with the music drive attached
    segue quality       # measures how good each track sounds, likewise
    bin/snapshot        # copies the library and covers into the app
    xcodegen generate
    open Segue.xcodeproj

The library is built into the app, so after a scan, an analyse or new covers, run `bin/snapshot` and install it again.

In the app's settings, enter a B2 application key that can only read, and only the music bucket. A key that can
reach every bucket is refused. It's kept in the keychain.

## Trying it without a key

`bin/fake-b2 b2:markryall-music` stands in for Backblaze on localhost, fetching through rclone. In a debug
build these environment variables are read at launch:

| Variable | What it does |
| --- | --- |
| `SEGUE_B2_API` | where to sign in, `http://localhost:8799` for the fake |
| `SEGUE_QUEUE` | words to search for, queueing the first five tracks found |
| `SEGUE_SEARCH` | words to start with in the search box |
| `SEGUE_SHOW_QUEUE` | starts with the queue open |
| `SEGUE_ENDINGS` | plays only the start and end of each track |
| `SEGUE_MUTE` | plays silently |

## How it works

`SegueKit` is everything but the screens. Tracks are downloaded whole, the next three ahead of time, into a cache
of up to 5GB. Two decks on an `AVAudioEngine` take turns to play them. The rules for where tracks start, stop and
hand over are ported from segue's `cues.rb`, `transitions.rb` and `loudness.rb`.

`bin/test` runs the tests on the Mac. The player's play for real, with the output muted, and check the recording.
