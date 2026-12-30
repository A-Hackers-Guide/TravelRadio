# 📻 TravelRadio

**Every AM & FM station around you — with the facts, the streams and the songs.**

TravelRadio pulls every licensed AM, FM, low-power FM and FM-translator station near you straight from the FCC database, then finds an internet stream for each one so you can listen anywhere — even far outside its broadcast area.

<img src="docs/icon.png" width="128" alt="TravelRadio icon">

## Install

| Installer | Add the source |
|---|---|
| **SideHub** | `sidehub://source?url=https://raw.githubusercontent.com/A-Hackers-Guide/TravelRadio/main/apps.json` |
| **SideStore** | `sidestore://source?url=https://raw.githubusercontent.com/A-Hackers-Guide/TravelRadio/main/apps.json` |
| **AltStore** | `altstore://source?url=https://raw.githubusercontent.com/A-Hackers-Guide/TravelRadio/main/apps.json` |

Or download `TravelRadio.ipa` from the [latest release](https://github.com/A-Hackers-Guide/TravelRadio/releases/latest) and open it in your sideloading app.
The Mac version is `TravelRadio-Mac.zip` on the same page (right-click ▸ Open the first time).

TravelRadio checks GitHub for updates by itself and hands the new IPA to SideHub, SideStore or AltStore with one tap.

## 2.0: every Apple device

TravelRadio 2.0 runs on **iPhone, iPad, Mac, Apple TV, Apple Watch and Apple Vision Pro**, and comes as an App Store build and a sideload build. It adds a **Road Trip planner** with station handoff while you drive, widgets, a Live Activity, a Control Center button, more Siri commands, SharePlay, iCloud-synced favorites, Handoff, listening history, Discover, a standalone watch player with complications, a big-screen TV app and Vision Pro windows. See [FEATURES.md](FEATURES.md) for the full list and [STORE.md](STORE.md) for how the two builds differ.

## Features

- **Every station near you** – FCC CDBS data for AM, FM, LPFM and translators: call sign, frequency, channel, class, power (day & night), antenna height, licensee, tower coordinates, facility ID, status.
- **Real names & streams** – matched across Radio Browser, TuneIn, iHeartRadio and StreamTheWorld.
- **HD Radio subchannels** (HD2, HD3…) and **sister streams** (e.g. K-LOVE Christmas, K-LOVE 80s, Air1 Worship).
- **Reception estimate** – signal bars, typical range, direction arrow to the tower, coverage circle on the map.
- **Road-trip mode** – distances update as you drive; the list reloads every N miles; warns when you leave a station's area.
- **Scan** – like a car radio's SCAN button: hear a few seconds of each station (FM, AM, favorites or the current list), tap *Stop here* to keep one.
- **Coming up ahead** – while driving, see which stations you'll drive into range of and in how many minutes.
- **Siri & Shortcuts** – "Play WSIX on TravelRadio", "Scan stations in TravelRadio", "What's playing on TravelRadio", "Stop TravelRadio".
- **Wake to Radio** – real system alarms (iPhone) with a *Play radio* button that turns on your station.
- **Over-the-air TV** (Library) – every digital (DTV), Class A, low-power, translator and analog (ATV) TV station near you from the FCC: the channel your TV shows, the real RF channel, VHF/UHF band, power, owner, estimated signal, and which way to point your antenna.
- **Lock screen** – full-screen artwork for every song and station, and moving lock screen art on iOS 26 from the song's music video (or a slow zoom over the cover).
- **Car-radio Dial** – drag the tuner or seek between stations; auto-plays when you land on one.
- **Now Playing** – song title, artist, album art, full-screen music-video previews, lock-screen art, AirPlay, sleep timer.
- **Song links** – open any song in Apple Music, Spotify, YouTube Music, Amazon Music, TIDAL, Deezer, Pandora, or see the lyrics.
- **Playlists** – build them from songs you heard, export for TuneMyMusic/SongShift/Soundiiz, CSV.
- **Radio Generator (Studio tab)** – pair a playlist with a station. While you listen, TravelRadio learns its format clock (songs per break, break length, top-of-hour IDs) and keeps the station's own sound — IDs, features like a Verse of the Day, DJ breaks — never its songs or ads. Then it plays *your* playlist the way that station would, online or fully offline.
- **Recordings + smart splitter** – record any station; the recording is cut into songs, features, station IDs and DJ talk, named properly (catalog names, on-device speech for unlabeled breaks), ads, repeats and cut-off songs dropped, all compressed for offline play.
- **Family filter** – Off, Loose, Loose · Bible, Medium, Medium · Bible, Strict, Strict · Bible. Masks words in titles and names; strict levels mute explicit songs.
- **CarPlay** – Nearby, Favorites, Recents and your generated stations (needs the CarPlay entitlement on a developer-signed build).
- **Radio Wrapped** – your year in radio: top stations, songs, genres, places, streaks.
- **Explore anywhere** – see what's on the air in any city before your trip.
- **Liquid Glass** design, Mac app, backups, deep links (`travelradio://play?call=WBGO`, `travelradio://scan`).

## Updates

TravelRadio checks the same `apps.json` source AltStore, SideStore and SideHub read, so the app and your installer always agree. When a new version is out it offers a one-tap update through the app you installed it with, saves a backup of your favorites and settings first (Files › TravelRadio › Backups), and shows what's new after.

The source lists each version's build number, SHA-256 and every permission the app uses. AltStore and SideStore refuse an update if any of those don't match the IPA, so `scripts/make_source.py` reads them straight from the built IPA.

## Build

```sh
brew install xcodegen
xcodegen generate
./scripts/build_release.sh   # dist/TravelRadio.ipa + dist/TravelRadio-Mac.zip
```

Requires Xcode 26+ (iOS 26 / macOS 26).

## Data sources

FCC CDBS public query tools · [radio-browser.info](https://www.radio-browser.info) · TuneIn OPML · iHeartRadio · Triton StreamTheWorld · iTunes Search API. Reception ranges are estimates.
