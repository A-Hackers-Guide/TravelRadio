# TravelRadio — App Store notes

One universal, **free** listing: iPhone, iPad, Mac (Mac Catalyst), Apple TV, Apple Watch and Apple Vision Pro, bundle ID `com.ahackersguide.travelradio` (Watch app `…travelradio.watchkitapp`, widgets `…travelradio.widgets`, complications `…travelradio.watchkitapp.widgets`). Team `356BJ4JVMN`.

## Two builds from one project

| | App Store build | Sideload build |
|---|---|---|
| Xcode configuration | **Debug** and **Release** (`APPSTORE` flag). Archive uses Release. | **Sideload** (no flag), made by `scripts/build_release.sh` |
| Platforms | iOS, iPadOS, Mac, tvOS, watchOS, visionOS | iOS + Mac zip |
| Self-updater, apps.json, AltStore/SideStore/SideHub links | compiled out (`UpdateChecker.swift`, Update/What's New sheets, Sideloading settings, `LSApplicationQueriesSchemes`) | kept |
| Studio: recording, Smart Splitter, Radio Generator, speech labels | compiled out (files wrapped in `#if !APPSTORE`; Speech usage string removed) | kept |
| Music-video previews (Now Playing background, animated lock screen from video) | off; lock screen animates the still cover instead | kept |
| TuneIn / iHeartRadio private APIs (extra streams, HD2/HD3) | off (`MediaPolicy.privateDirectoryAPIs`) | kept |
| CarPlay entitlement | not in the entitlements until Apple approves it (below) | kept |
| Info.plist / entitlements | `Config/iOS-Info.plist`, `Config/TravelRadio.entitlements`, `Config/TravelRadio-Mac.entitlements` | `Config/iOS-Sideload-Info.plist`, `Config/TravelRadio-Sideload.entitlements` |

## App Review decisions

1. **Recording radio streams (Studio recorder, clip recorder).** Guideline 5.2.3 forbids saving or downloading media from third-party sources without permission, and the stations haven't given it. Even "personal time-shift" means saving station audio to disk. **Removed from the App Store build.** The sideload build keeps it.
2. **Radio Generator** (rebuilds a station from recorded IDs, liners and DJ breaks). It replays parts of copyrighted broadcasts without permission (5.2.1/5.2.3), so it's **removed from the App Store build**.
3. **Lock-screen art from iTunes music-video previews.** Apple's terms for iTunes Search API content allow previews only to promote the content, streamed and unchanged, with a link to buy or listen. Downloading a preview and re-cutting it into a looping lock-screen video changes and caches it. **The App Store build never downloads video previews.** It shows the still album art (from the same API) with a slow zoom, plus an Apple Music link. The 30-second audio preview button stays, because it streams the unchanged preview next to an Apple Music link, which the terms allow.
4. **TuneIn and iHeartRadio APIs.** The app called undocumented TuneIn (`opml.radiotime.com`) and iHeart (`api.iheart.com`) endpoints. Guideline 5.2.2 requires permission to use a third-party service, and neither has a public licence. **Off in the App Store build.** Streams come from Radio Browser (open data), the stations' own Triton/StreamTheWorld endpoints, and the FCC.
5. **CarPlay audio** needs the `com.apple.developer.carplay-audio` entitlement. Apple has to grant it, so it is not in the store entitlements yet (signing would fail without it). To request it:
   1. Sign in at <https://developer.apple.com/contact/carplay/> with the 356BJ4JVMN account holder's Apple ID.
   2. Choose **Audio** as the CarPlay app type. Describe TravelRadio: "Live AM/FM/HD radio stations near the driver, streamed from the stations' public streams, with favorites, recents and a road-trip lineup. Uses CPTabBarTemplate/CPListTemplate and CPNowPlayingTemplate."
   3. When Apple approves, add the key to `Config/TravelRadio.entitlements` (`<key>com.apple.developer.carplay-audio</key><true/>`), then turn it on for the App ID in Certificates, Identifiers & Profiles and regenerate the profile. The CarPlay code (`TravelRadio/App/CarPlay.swift`) is already in the store build: Nearby, Favorites, Road Trip and Recents tabs.
6. **Arbitrary loads (ATS).** Many radio stations stream over plain `http://` (Icecast/Shoutcast). Review note text: "TravelRadio plays live radio streams published by broadcast stations. Many stations only offer http:// streams, so `NSAllowsArbitraryLoads` is needed for media playback. No user data is sent over these connections."
7. **Station logos** (favicons from Radio Browser) are shown only to identify the station being played. This is normal for radio directories, so the risk is low.
8. **Location.** "When In Use" only. Only a position rounded to about 1 km (`Geo.coarse`) is ever sent, to the FCC, Radio Browser and (sideload only) TuneIn, to look up nearby stations.
9. **Age rating.** Third-party live audio (talk and music) can contain profanity that the app can't control. The Family Filter cleans text and can mute songs marked explicit. Answer the questionnaire as below, which gives a 13+ rating.

## Listing

- **Name:** TravelRadio: AM FM Road Trip
- **Subtitle:** Local radio wherever you drive
- **Category:** Music (primary), Travel (secondary)
- **Price:** Free, no in-app purchases, no ads
- **Keywords:** `radio,am,fm,hd radio,local stations,road trip,fcc,scanner,tuner,news,talk,country,sports,stream,live`
- **Promotional text:** Plan the radio for your next drive: TravelRadio lines up the stations along your route and switches between them for you as each one fades.
- **Description:**

  TravelRadio finds every AM and FM station broadcasting around you, straight from the FCC's licence database, and plays the ones that stream online. Your road trip soundtrack stays on even when you drive out of range.

  NEAR YOU
  • Every licensed AM, FM, low-power FM and translator station within range, with distance, direction and an estimated signal strength
  • HD Radio channels and sister streams where stations publish them
  • A tuner dial, car-radio style Scan, and stations coming up ahead on your route
  • Online stations from the area, plus thousands of streams by genre

  ROAD TRIP
  • Pick a destination and get a station lineup for the whole drive, with as few dial changes as possible
  • Drive mode switches to the next station as each one fades
  • CarPlay (when approved), Live Activity on the Lock Screen and in the Dynamic Island

  EVERY DEVICE
  • iPhone and iPad widgets, a Control Center button, and Siri: "Play TravelRadio", "Play a local station on TravelRadio", "Set a sleep timer in TravelRadio"
  • Apple Watch: stream on its own over Wi-Fi or cellular with Bluetooth headphones, remote-control your iPhone, find stations near you, and add complications
  • Apple TV: browse stations by area and genre on the big screen
  • Apple Vision Pro: Now Playing and station-map windows
  • Mac: the full app on your desktop
  • Favorites sync through iCloud, and Handoff passes the station from one device to another

  MORE
  • Song titles with album art and Apple Music links, and a list of songs you've heard
  • Listening history by day, and your yearly Radio Wrapped
  • Discover new formats, or tap Surprise Me
  • Sleep timer, Wake to Radio alarms (iPhone), SharePlay listening with friends
  • Family Filter for station names and song titles
  • Over-the-air TV channel finder
  • VoiceOver labels throughout

  Station data: FCC CDBS (public). Streams: radio-browser.info community directory and the stations' own stream providers. TravelRadio isn't affiliated with any station or network.

- **Support URL:** https://a-hackers-guide.github.io/apps/travelradio/
- **Privacy Policy URL:** https://a-hackers-guide.github.io/apps/travelradio/privacy.html (also linked from Settings › About in the app; shown as text on Apple TV)

### Age rating questionnaire (answers)
- Cartoon/realistic violence: None · Sexual content/nudity: None · Profanity or crude humor: **Infrequent/Mild** (live third-party radio) · Alcohol/tobacco/drugs references: **Infrequent/Mild** (song lyrics, talk radio) · Mature/suggestive themes: **Infrequent/Mild** · Horror/fear: None · Medical: None · Gambling/simulated gambling: None · Contests: None
- Unrestricted web access: **No** (no browser; links open Safari) · User-generated content: **No** · Messaging/chat: **No** · Advertising: **No** · Age assurance/parental controls: **No**
- Result: **13+**

### App Privacy ("nutrition label")
- Tracking: **No**
- Data used to track you: none
- Data not linked to you: **Location > Coarse Location**, purpose **App Functionality** (sent rounded to about 1 km to look up stations; not stored by us)
- Everything else: not collected. Favorites, history and listening stats stay on the device or in the user's own iCloud.
- `Shared/PrivacyInfo.xcprivacy` (apps) and `Widgets/`, `WatchWidgets/` manifests list UserDefaults (CA92.1, 1C8F.1) and file timestamps (C617.1).

## Review notes for Apple
> TravelRadio needs no account. On first launch, allow location, or tap the location name on the Nearby tab to pick any US city (for example "Nashville, TN"). Station facts come from the FCC's public CDBS database. Streams are the stations' own public internet streams, found through the open radio-browser.info directory. The app never records or downloads audio.
> Apple Watch: the watch app streams on its own and needs Bluetooth headphones or a speaker (watchOS requires this for long-form audio). If the iPhone app is playing, the watch's Remote page controls it.
> Apple TV: Settings > Change Area picks a city, because Apple TV has no GPS.
> CarPlay: we have asked for the CarPlay audio entitlement; the CarPlay scene is inert until it's granted.
> SharePlay: start a FaceTime call, open Now Playing and tap the SharePlay button.

## Screenshots to take (simulator, light mode, a populated city such as Nashville)
- iPhone 6.9" (and 6.5"): Nearby list · Dial · Road Trip lineup with map · Now Playing with album art · Library (favorites + widgets) · Lock Screen Live Activity
- iPad 13": Nearby + Now Playing · Road Trip map · Discover
- Mac (1280×800 or larger): Nearby list · Now Playing
- Apple TV (1920×1080): Near You shelves · Now Playing full screen · Genres
- Apple Watch (Ultra 49 mm + Series 46 mm): Now Playing · Nearby · Favorites · complication on a watch face
- Vision Pro (3840×2160): main window with ornament · Now Playing window · Station Map window

## Tested (2.0.0 build 12, Debug = store flags)
Built and launched on the shared simulators with a simulated Denver location, all showing live FCC station data:
- iPhone 17 and iPad Pro 13": Nearby list (239 stations), tabs Nearby/Dial/Trips/Library/Search, no Studio tab.
- Mac (Catalyst, ad-hoc signed locally): Nearby list and search toolbar.
- Apple TV 4K: Near You shelves (strongest signals, FM dial), area picker.
- Apple Watch Ultra 4: standalone now-playing screen.
- Apple Vision Pro: main window with tab ornament and player ornament.
Store screenshots still need to be captured at the sizes App Store Connect asks for.

## What the user still has to do
1. Team **356BJ4JVMN** is now in Xcode. In App Store Connect, accept the agreements and create the app record for `com.ahackersguide.travelradio` with every platform.
2. In Certificates, Identifiers & Profiles, turn on these capabilities: App Groups (`group.com.ahackersguide.travelradio`) for the app, widgets, watch app and complications; iCloud key-value storage; Group Activities (SharePlay). Automatic signing does this when building with the team.
3. Request the CarPlay audio entitlement (step 5 above).
4. ~~Support and privacy URLs~~: done (GitHub Pages).
5. Archive each platform (Product › Archive with the iOS, tvOS and visionOS schemes; Mac via "My Mac (Mac Catalyst)"; the watch app goes inside the iOS archive), then upload and submit. Claude never uploads or signs in.

## Risks still open
- Radio Browser stream URLs point to third-party streams. Apple has accepted many radio-directory apps that work this way, but a reviewer may ask for proof of rights. The answer: these are the stations' own free public streams, played unchanged with their station ID.
- Without the TuneIn/iHeart lookups, fewer HD2/HD3 sub-channels and fewer iHeart-owned stations have streams in the App Store build.
- The watch can't play audio through its own speaker. watchOS only allows long-form audio over Bluetooth, which is why the review note mentions headphones.
