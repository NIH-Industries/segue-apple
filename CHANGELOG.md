# Changelog

## Unreleased

- Show the shape of the playing track, as segue does, and drag along it to move through. Holding a pointer or a Pencil over
  it shows the time there. It needs a library published by a segue that sends them
- Skip the long silence before a hidden track
- The Mac app has the same bundle id as the phone's, name.ryall.segue, so macOS takes it for a new app. It starts
  with its settings and downloads empty, and may ask to use the keys it saved before. What the old one kept is in
  `~/Library/Containers/name.ryall.segue-mac`, which can be deleted

## 0.3.0 - 2027-01-02

- Show a code in the settings that sets up another device with the same music, whatever kind of source it is.
  It checks that it's you first
- Codes work for S3 and web addresses, as well as Backblaze

## 0.2.0 - 2027-01-02

- Cover Roulette: a wall of album covers that keep changing. Choose one to queue its album
- Settings link to the privacy policy

## 0.1.2 - 2026-12-31

- Point the camera at the code that `segue setup` shows to play your own music, with nothing to type

## 0.1.1 - 2026-12-30

- While it's on the demo, it says how to play your own music
- Warns about a Backblaze bucket that anyone could get at, as it does for the other sources

## 0.1.0 - 2026-12-30

- Search a segue library and queue tracks or whole albums
- Play from a Backblaze B2 bucket, downloading the next few tracks ahead of time
- Crossfade, cut and even out loudness as segue does
- Control playback from the lock screen and headphones
- Show album covers
- Show how good each track sounds, and hide poor ones from search
- Fetch the library and covers from the bucket, and newer ones when they are published
- Scrobble to Last.fm, keeping what's played with no signal to send later
- Play the whole collection at random, for as long as you like
- Show what is playing beside the search on an iPad
- Turn the phone on its side for a big cover and buttons, as in a car
- Keep Last.fm's page open the first time you sign in, and check the key and secret before offering to
- Carry on into a track with a different sample rate, or in mono, rather than crashing
- Ask Siri to shuffle, play, pause or skip
- Have an icon
- Play from the menu bar on a Mac
- Go back to the start of a track, or to the one before
- Hold a track to download it or its album, and play what's downloaded when there's no internet
- Play from S3 and whatever works like it, or from a web server or WebDAV
- Start with a demo collection, before there's one of your own
- Warn when a collection is on the internet for anyone to take
- Show the size of what's downloaded from every source, not only the one in use
