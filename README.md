# Segue for iOS and the Mac

Plays a [segue](https://github.com/NIH-Industries/segue) collection on a phone, an iPad or a Mac, straight from the bucket or web
server it's mirrored to. Tracks crossfade or cut from one to the next, and play at an even loudness, going by what
`segue analyse` found.

Only a prototype so far: search, a queue, and playback.

## Installing on a Mac

    brew trust nih-industries/tap
    brew install --cask nih-industries/tap/segue-app

It needs macOS 15 or later, and starts with a demo to listen to. The iPhone and iPad app isn't in the App Store yet.

## Building

Needs Xcode and [xcodegen](https://github.com/yonaskolb/XcodeGen).

    xcodegen generate
    open Segue.xcodeproj

## Where the music is

It starts with a demo: a few Creative Commons tracks from [nih-industries.github.io/segue-demo](https://nih-industries.github.io/segue-demo).
Choose another in the settings to play your own:

| Source | What it needs |
| --- | --- |
| Backblaze B2 | an application key that can only read, and only the music bucket. One that can reach every bucket is refused |
| S3 | the server, bucket and a read-only key, for Amazon or anything that works like it, such as R2, Wasabi or MinIO |
| Web address | a folder on a web server or WebDAV, and a name and password. `rclone serve http --user --pass` will do at home |

[Play your own music](https://nih-industries.github.io/segue/) goes through setting up a collection from start to finish.

**Keep your collection private.** The demo is only public because its music is free to share. Don't put your own on
GitHub Pages, in a public bucket, or anywhere else that doesn't ask for a key or password: anyone could copy it, and
sharing music you don't have the rights to is likely to be against the law. The app warns you if it finds that anyone could get at it.

To set up another device, choose **Show a code for another device** in the settings and point its camera at it. It asks for
your face, fingerprint or passcode first. The code is
a `segue://source` link holding the key or password, so don't keep a picture of it. `SourceLink.swift` has the format.

Keys and passwords are kept in the keychain. Each source has a library and downloads of its own, which are still there
when you change back to it. Changing stops what's playing and empties the queue.

## On the Mac

    bin/install-mac

It lives in the menu bar, and doesn't need the terminal segue or its library. Click the icon to search, see the queue
and what is playing; right click it for a menu. It's signed with a Developer ID, so change `CODE_SIGN_IDENTITY` and
`DEVELOPMENT_TEAM` in `project.yml` to your own.

| Key | What it does |
| --- | --- |
| ↑ ↓ | choose a track |
| ↩ | queue it |
| ⌥↩ | play it next |
| ⌘↩ | queue its album |
| ⌘R | start or stop random play |
| esc | clear the search, and then close |

The media keys and Control Centre work too. Going back starts the track again, or goes to the one before in its first
three seconds. It pauses when the headphones are unplugged or the Mac goes to sleep.
There's no Siri on the Mac yet.

## The library

The app fetches the library, covers and waveforms from beside the music, where segue puts them:

    segue scan /Volumes/music
    segue analyse       # where tracks start, stop and hand over, how loud they are, and their shape
    segue covers        # album art
    segue quality       # how good each track sounds
    segue publish       # puts them beside the music, for the next sync to take along

It looks for a newer one whenever it's opened, and every hour on a Mac, and carries on with the one it has when there's no signal.

## The demo collection

    bin/publish-demo ~/code/github/NIH-Industries/segue-demo

Its tracks, and who made them, are in [segue-demo](https://github.com/NIH-Industries/segue-demo).

Never make it with `segue scan` and `segue publish` alone. segue has the one library, so scanning the demo would take the
place of your own collection, and publishing would put everything in it on the internet. The script keeps the demo's library in
`~/.segue-demo`, and removes what it made if anything but the demo turns up in it.

## Random play

The shuffle button plays the whole collection at random until it's turned off, leaving out what sounds worse than the
quality chosen in settings. Anything queued by hand goes ahead of the random tracks. It downloads ten tracks ahead
rather than three, to last through places with no signal.

## Cover Roulette

A wall of covers, as many as fit, with one changing for another every second or so. Tap or click one to queue its album.
On the phone and iPad it's the grid at the top of the search, and on a Mac it's in the menu, as a window that can fill the
screen. Albums without a cover don't appear. If there are too few to go round, some are there more than once.

## With no internet

Hold a track, or right click it on a Mac, to download it or its album. Downloads are kept until they are removed, and
the settings say how much room they take. They only arrive while the app is open or playing, and carry on from where
they were the next time it is.

With no internet, or on wifi that leads nowhere, search and random play find only what's downloaded. Anything else in the
queue is stepped over, and played once there's a signal again.

## Siri

"Shuffle Segue" plays at random without opening the app. "Play Segue", "Pause Segue" and "Next track on Segue" work
too, and all four are in the Shortcuts app. If Siri mishears the name, "Segue Player" is harder to get wrong.

If Siri opens the Shortcuts app instead, it needs to be allowed to use Segue's shortcuts first.

## Scrobbling

Sign in to Last.fm in the settings with an API key and secret, which can be the same ones segue uses. They are
checked before you are asked to sign in. A track counts
once half of it, or four minutes, has been heard. Anything played with no signal is sent later.

## Trying it without a key

`bin/fake-b2 b2:markryall-music` stands in for Backblaze on localhost, fetching through rclone. Given a second place, it
looks for `.segue` there instead. In a debug
build these environment variables are read at launch:

| Variable | What it does |
| --- | --- |
| `SEGUE_B2_API` | where to sign in, `http://localhost:8799` for the fake |
| `SEGUE_WEB` | a web address to play from instead, with any name and password in it |
| `SEGUE_QUEUE` | words to search for, queueing the first five tracks found |
| `SEGUE_RANDOM` | starts playing at random |
| `SEGUE_SEARCH` | words to start with in the search box |
| `SEGUE_SHOW_QUEUE` | starts with the queue open, or the popover on a Mac |
| `SEGUE_SHOW_SETTINGS` | starts with the settings open |
| `SEGUE_SHOW_CODE` | shows the code for another device, once the settings are open |
| `SEGUE_SHOW_ROULETTE` | starts with Cover Roulette open |
| `SEGUE_SIDEWAYS` | starts with a phone on its side |
| `SEGUE_ENDINGS` | plays only the start and end of each track |
| `SEGUE_OFFLINE` | behaves as if there's no internet |
| `SEGUE_MUTE` | plays silently |

## How it works

`SegueKit` is everything but the screens. `App` is the phone and iPad, `Mac` is the Mac, and `Shared` is what they have in common. Tracks are downloaded whole, the next three ahead of time, into a cache
of up to 5GB. Two decks on an `AVAudioEngine` take turns to play them. The rules for where tracks start, stop and
hand over are ported from segue's `cues.rb`, `transitions.rb` and `loudness.rb`, and tested against the answers it gives in
`playing-rules.json`, a copy of the one in its `spec/fixtures`. `bin/test` says when the copy is out of date.

`bin/test` runs the tests on the Mac. The player's play for real, with the output muted, and check the recording.

## Releasing

Set `MARKETING_VERSION` in `project.yml` and give the version a heading in the changelog, then:

    bin/release            # builds, signs and notarises the Mac app into tmp/release
    bin/release publish    # puts that on GitHub, and the cask in ../homebrew-tap for you to push

## License

[MIT](LICENSE.txt)
