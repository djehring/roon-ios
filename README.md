# Roon Remote

Native SwiftUI clients for [roon-web-stack](https://github.com/djehring/roon-web-stack).
The apps talk to the Docker/extension API over HTTP on the LAN.

Open `RoonRemote.xcodeproj` (generated from `project.yml` via XcodeGen) and
pick a scheme:

| Scheme | Platform |
|--------|----------|
| **Roon Remote** | iPhone / iPad |
| **RoonRemoteWatch** | Apple Watch (companion) |
| **RoonRemoteTV** | Apple TV |

Simulator can pair if you type the bridge `host:port` during onboarding.

## Pairing

1. Run [`djehring/roon-web-stack`](https://hub.docker.com/r/djehring/roon-web-stack)
   so the API is on HTTP port `3000` (not 3443). See the stack
   [deploy guide](https://github.com/djehring/roon-web-stack/blob/main/doc/deploy.md).
2. In the web Settings dialog, read the six-digit PIN.
3. On the device, allow Local Network, pick the advertised
   `_roon-web-stack._tcp` service (or enter `192.168.0.14:3000`), and
   type that PIN.
4. Enable the extension in Roon if it is not already paired, wait until
   the bridge reports `SYNC`, then pick a zone.

`client_id` is stored in the Keychain. Unpair from Settings.

If Roon removes or recreates the saved room, the next synced room list selects
the first available room and saves its current ID. This keeps browsing and
controls aligned with the displayed room without requiring another pairing.
Temporary server reconnects preserve the saved selection until sync completes.

Playing a track, album, or playlist from Library shows a playback confirmation
with the selected room, then opens Now Playing on iPhone, iPad, and Apple TV.
Queue and Play Next keep the browse screen open. Failed actions show an error
without navigating away.

On iPhone and iPad, playlist and album track menus include **Play From Here**:
start the selected track, then queue the remaining tracks in collection order.
**Play This Track**, **Play Next** and **Add to End** apply to the individual track.
Less common actions, including **Start Radio**, are under **More…**.

On iPhone and iPad, tap an artist name in Now Playing to open their discography
in Library. Each performer has a separate link. Album credits are resolved through
the bridge's read-only music browser so classical recordings can show performers
when the transport metadata names the composer. Albums and tracks remain browsable
without changing playback.

## Recently played

Library includes **Recently played** on iPhone, iPad and Apple TV, with Albums,
Tracks and room filtering. The matching bridge update records qualifying plays
while connected, retaining up to **14 days / 10,000 plays**. Collection continues
when the native apps are closed; Roon's older history cannot be imported.
See [Recently played](docs/recently-played.md) for counting, replay and rollout.

## Apple Watch

Companion of the iPhone app (the Watch does not talk to the bridge). Open House
Remote on the phone with a zone playing to start its Live Activity on the Watch
Smart Stack. With APNs configured on the bridge, track updates can arrive while
the phone app is suspended. Tap the card to open the Watch app.

Watch updates are saved by its background receiver even when the Watch app's
screen is closed. See [Now Playing updates](docs/now-playing-updates.md) for the
Live Activity/complication update paths, background limits and device diagnostics.

Now Playing is full-bleed cover:

- Tap: play / pause
- Swipe left / right: next / previous
- Swipe up: queue (tap a row to play from here)
- Swipe down, or the speaker button: rooms
- Digital Crown: volume
- Long-press: stop, mute, transfer to another room

## Siri

House Remote controls playback on Roon equipment. Siri music requests use the
bridge's AI Search, then send its track list and the named room's zone ID back
to the bridge. The music plays in that Roon room, not on the iPhone.

On iOS 27, House Remote exposes AI music search and playback to Siri AI using
Apple's [audio search and playback integration](https://developer.apple.com/documentation/mediaintents/responding-to-audio-search-and-playback-requests).
Siri's music query goes to the same bridge AI Search used in the app. The returned
tracks are kept as one collection so a request can play the entire result list.
**Current status:** the new Siri AI conversation has reached House Remote's AI
search, presented its Roon room list, and submitted the tracks to the bridge for
Office. The user confirmed working playback. Spotify is not used or required. See the
[verification record](docs/siri-ai.md#device-verification).

The verified flow in the **Siri AI conversation interface** is:

> Play British jazz from the 1960s using House Remote.

Then choose the Roon room from the list. Including the room in the initial
sentence has not yet proved reliable in Siri AI. The user also confirmed
`Play top Paul Simon hits using House Remote` worked after omitting `in Office`.

Room follow-ups such as **“Play that in Office”** reuse the recent music results
for up to five minutes. The app strips its own name from complete utterances so
“in Office with House Remote” still identifies Office. Without recent music,
a room-only request asks for the music rather than generating unrelated results.

Search opens the AI Search tab for review without starting playback. Playback
requires an explicit Roon room. If no room reaches House Remote, the play handler
presents the available rooms before playback. The app never substitutes its
currently selected room. The chosen room must still be available when playback starts.

The older **House Remote** App Shortcuts remain available on iOS 18 and later.
They are a separate integration from the Siri AI conversation interface and include **Search
music** and **Play in a room**, plus volume, stop, play/pause, next/previous track,
and mute controls. Use **Search music with House Remote** and answer Siri's music
request prompt. **Play in a room** tries the existing station/album lookup first,
then AI Search if nothing matches.

> Hey Siri, play Radio 3 in the Kitchen with House Remote
> Hey Siri, turn it up with House Remote
> Hey Siri, stop with House Remote
> Hey Siri, skip with House Remote

Add a room for a different zone than the phone, for example "turn it up in the
Kitchen with House Remote". Volume moves about 10% of that output's range.

Pair the phone first and keep it on the same network as the bridge. AI requests
need the bridge's OpenAI API key, just like in-app AI Search; Apple Intelligence
does not replace that service. Opening search may require unlocking the phone.
"with Roon" can hit the official Roon app or the Watch instead.

Siri AI playback currently supports play-now and shuffled result lists. Queue
insertion and repeat requests report that they are unsupported. Requests without
music details and media URLs return no suggested collection. Recent Siri results
are stored locally (up to 20 searches), scoped to the bridge, so playback does
not generate a different list. See [device verification](docs/siri-ai.md).

## Apple TV

Roon on Apple TV is an independent app (same pairing flow as iPhone). Tabs:
**Now Playing**, **Library**, **Search**, **Rooms**, **Settings**. Focus-first
layout inspired by Apple Music on TV. Camera / cover recognition is iPhone-only.

Leave the remote alone on Now Playing for eight seconds while music plays and the
cover art takes the whole screen with a slow Ken Burns drift, naming the track and
artist along the bottom and following each change of track. The remote's back
button returns the controls; so does pausing.
It waits for the full-size cover, stays away while the volume, queue, or Cinema
is up, and holds still under Reduce Motion or VoiceOver.

## Search & Story

On iPhone and iPad, **Search** opens a matching artist or album directly from
Roon. Try “Cara Dillon”, “albums by Cara Dillon” or “Old Sock by Eric Clapton”.
Tap a cover to load its tracks, use the heart to save a favourite artist on this
device, or switch to Tracks for song suggestions. The camera beside the search
field recognises album covers. Other requests still use verified AI discovery.
Deploy the [matching bridge](docs/ai-music-discovery.md) before installing the app.

On iPhone and iPad, **Recent searches** reopens saved results from the last
ten searches per bridge for up to 14 days. Tap **Search again** for fresh
results. Playback still needs a connection to Roon.

Track story opens
from Now Playing (Story chip) and also calls the bridge. Paste the OpenAI
API key once in the web Settings. Those routes return HTTP 503 until a
key is set on the sidecar.

## Cinema / Time Capsules

Choose **Create Cinema** from an album, Roon playlist, room queue or AI Search,
or **+ New Cinema** in the Cinema library. **Music** lets you reorder tracks,
remove them with Undo, and add tracks, albums, playlists or the current queue.
Each Cinema owns an independent soundtrack; saving never alters the source or
starts room playback. Saved items use **Edit → Music** for the same controls.
Albums, playlists and queues start with **Album artwork**, which needs no AI key.
AI searches suggest a period, artist or musical-work companion with relevant topics. On iPhone and iPad,
**My photos** also supports selected photos or an album snapshot shared through your paired bridge.
The album browser shows Photos album names, folder paths, cover thumbnails, and a
photo preview before selection. Albums larger than 200 photos remain browsable;
choose up to 200 pictures from the preview to save with the montage.
In **Presentation**, enable **Show track title** to keep the current song and artist
visible after controls fade. **Picture motion** offers Still, Gentle motion and
Ken Burns pan and zoom, including continuous movement for a single album cover.
Choose picture captions, order, and a 5-, 8- or 16-second pace. Presentation changes
save without rebuilding pictures; Reduce Motion keeps them still.
The selected tracks remain the soundtrack. Pictures continue across songs. Swipe or use the
photograph controls to move between pictures, or hold the montage while the music keeps playing.
No historical programme is bundled.
Open **Cinema** from Now Playing to replay saved programmes. On Apple TV, select
the same Roon room and choose **Join** to follow its programme without restarting music.

All cinemas appear on iPhone, iPad and Apple TV paired to the same bridge.
Choose **Sync to this device** to download the saved pictures without rebuilding
the cinema or choosing its music and settings again. Downloads resume after
failures and remain available for offline picture playback. New and existing
personal-photo cinemas upload when their source device opens Cinema; personal
photo sharing requires the accompanying bridge update (`syncVersion: 1`).
The library refreshes while open. Roon music playback still needs the bridge.

Music importing and editing require the accompanying bridge update (`musicVersion: 1`).
Research-based pictures require an OpenAI API key on the bridge; album artwork and
personal photos do not. Music snapshots support up to 1,000 tracks. See [implementation and setup](docs/time-capsule.md) and the
[Cinema design](docs/design/time-capsule.md). Native viewing is implemented;
AirPlay video export and licensed newspaper archive integration are future work.

Regenerate the Xcode project after editing `project.yml`:

```bash
xcodegen generate
```

## Tests

`RoonRemoteTests` is a logic-only bundle (no host app), so it covers the pure
types and local photo storage. `RoonRemoteUITests` checks the adaptive Cinema setup
on iPhone and iPad with deterministic demo content. Run the **Roon Remote** scheme:

```bash
xcodebuild test -project RoonRemote.xcodeproj -scheme RoonRemote \
  -destination 'platform=iOS Simulator,name=iPhone 17'
```

`CinemaPhotoAlbumUITests` creates real sample albums in the simulator's Photos
library and checks permission handling, album previews, folder search, cancellation,
large-album subsets, saving, playback, and reopening after launch. These tests need
no bridge or iCloud account; Photos authorization is handled by the UI test.

Files under test are listed explicitly in the target's `sources`, so add new
ones there when they need coverage.

### Checking layouts without a bridge

With no bridge on the network the app never leaves onboarding, so Debug builds
accept `-roon-demo-store` to fill the store with stand-in zones, a track, and a
queue, then skip to the main session:

```bash
xcrun simctl launch <device> com.djehring.roonremote -roon-demo-store
```

Demo content includes sample browse pages, artwork, and simulated playback;
these actions do not control a real room. `BrowsePlaybackUITests` and
`BrowsePlaybackRemoteUITests` exercise browse feedback and navigation with this
content on iPhone/iPad and Apple TV respectively.
