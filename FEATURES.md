# TravelRadio 2.0: features by device

The App Store build and the sideload build share all of this, except the items marked *sideload only*. STORE.md explains why.

## New in 2.0

| Feature | iPhone | iPad | Mac | Apple TV | Watch | Vision Pro |
|---|---|---|---|---|---|---|
| **Road Trip planner**: route via MapKit, FCC stations sampled every ~25 km, a lineup with the fewest dial changes (genre and favorites weighting), map + timeline | ✓ (Trips tab) | ✓ | ✓ | | | ✓ |
| **Drive-mode handoff**: switches to the next planned station as each one fades, and shows "Next: … in N min" | ✓ | ✓ | | | | |
| **CarPlay Road Trip tab** (lineup in the car) | ✓ (needs entitlement) | | | | | |
| **Live Activity + Dynamic Island**: station, song, sleep countdown, play/pause, next favorite | ✓ | | | | | |
| **Widgets**: Favorites (small/medium/large, one tap plays), Now Playing (Home and Lock Screen) | ✓ | ✓ | | | | |
| **Control Center / Action button control**: Play/Pause Radio | ✓ | ✓ | | | | |
| **Siri & Shortcuts**: Play Strongest Local Station (optionally by format), Next Favorite, Set Sleep Timer (on top of Play Station, Play My Radio, Scan, What's Playing, Stop) | ✓ | ✓ | ✓ | | | ✓ |
| **SharePlay "Listen Together"**: everyone streams the same station and follows station changes | ✓ | ✓ | ✓ | ✓ | | ✓ |
| **iCloud sync** of favorites and saved places (key-value store, no server) | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| **Handoff**: carry the station you're playing to another device | ✓ | ✓ | ✓ | ✓ | | ✓ |
| **Listening history**: by day, with time, minutes, place and the songs heard, one tap to replay | ✓ | ✓ | ✓ | | | ✓ |
| **Discover**: nearby stations by format, picks from your top genre, popular streams, "Surprise me" | ✓ | ✓ | ✓ | | | ✓ |
| **Accessibility**: VoiceOver labels and actions on station rows, Now Playing controls, the road trip lineup, widgets, TV and watch controls | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| **Privacy**: only a ~1 km rounded position is sent to station lookups | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |

## Apple TV app
- Tabs: Now Playing, Near You, Genres, Favorites, Search, Settings
- Near You: shelves for Strongest signals, FM dial, AM dial, With HD channels, and Online stations from the area
- Change Area: Apple TV has no GPS, so pick a city by search or from a list of popular cities
- Genres: local stations grouped by format, plus online streams in 12 genres
- Full-screen Now Playing with blurred album art, HD channel switcher, favorites, SharePlay and sleep timer
- Long-press a card to favorite it or play its HD channels; favorites arrive from the other devices through iCloud

## Apple Watch app
- Plays on its own over Wi-Fi or cellular (Bluetooth headphones or speaker), with Now Playing and Digital Crown volume
- Favorites (synced by iCloud and sent from the iPhone), Recents, and Nearby (the watch's own location, or the iPhone's list)
- "Play strongest" picks the best local station in one tap
- iPhone Remote page: play/pause, previous/next favorite, volume, strongest station
- Complications: Now Playing (circular, corner, rectangular, inline) and Favorite Stations (rectangular)
- Sleep timer, add/remove favorites, station details

## Apple Vision Pro app
- The full iPad app built natively for visionOS
- The mini player floats in an ornament under the window, with buttons that open a separate Now Playing window and a large Station Map window

## Already in 1.x (all kept)
FCC station finder (AM/FM/LPFM/translators), stream matching, HD2/HD3 channels, sister streams, tuner dial, Scan, "coming up ahead", station map with coverage circles, song titles with album art and Apple Music links, songs heard, playlists, Radio Wrapped, Family Filter, sleep timer, Wake to Radio (AlarmKit), over-the-air TV list, backup/restore, CarPlay, Mac app.
*Sideload only:* Studio recorder, Smart Splitter, Radio Generator, music-video lock screen art, TuneIn/iHeart lookups, self-updater.
