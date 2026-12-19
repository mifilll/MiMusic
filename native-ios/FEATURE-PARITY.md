# MiMusic 2.0 — feature parity plan

This document tracks the native iOS rebuild against the existing MiMusic web app in `main:index.html`.
The native app is intentionally a separate SwiftUI application. The legacy web app remains unchanged.

## Product constraints

- Native iPhone app; SwiftUI + AVFoundation.
- Local-first music library. No account or streaming backend is assumed.
- Keep ordinary track transitions. Do not port DJ crossfade, beat analysis, tempo matching, or audio-mixing graph.
- Playback speed must be reliable and must not silently alter pitch unless the user explicitly selects a pitch mode.
- Visual redesign is a separate phase. Keep current UI functional and accessible; do not spend time polishing animations before feature parity.

## Existing web-app capabilities to preserve or consciously replace

Inventory checked against the current `main:index.html` source (2026-12-19):

- Home screen with recently added tracks and the animated “Моя волна” / vibe entry point.
- Library filters: all tracks, favorites, playlists, artists.
- Artist parsing for multiple artists per track; artist profiles, custom artist avatars, track counts, listening-time statistics, and play-all-by-artist.
- Track metadata and artwork import; manual track title/artist editing.
- Playlist creation, editing (including cover and author), deleting, and adding/removing existing tracks.
- Queue panel, next/previous, shuffle, repeat, favorites, and recent listening history.
- Playback speed, tempo/pitch controls, and saved playback settings.
- Full player, mini-player, animated vibe/visualizer elements, and Now Playing integration.
- Theme palette and predefined themes (including KID and seasonal styling).
- Full music-library backup export/import (legacy implementation uses a ZIP archive).

## Native implementation status

### Working in the current native branch

- SwiftUI app structure and five navigation tabs.
- Local audio-file import from Files and copy into app storage.
- Basic title/artist/album/duration metadata extraction.
- Local library persistence.
- Favorites and recent history.
- Playlist create/delete and add/remove tracks.
- JSON metadata/playlist manifest export and import.
- AVPlayer playback, seek, previous/next, playback-rate selection.
- Background audio session and lock-screen / headset remote commands.
- Mini-player and Now Playing sheet.
- iOS Simulator build, app launch, and core model tests pass in GitHub Actions.

### Missing or incomplete compared with the web app

- Manual cover selection and artwork display in the full-screen player; embedded artwork extraction/persistence and library/mini-player display are implemented, with device-file verification still pending.
- Manual cover selection and artwork display in the full-screen player; embedded artwork extraction/persistence and library/mini-player display are implemented, with device-file verification still pending.
- Artist and album browsing with detail pages, track counts, and play-all; multi-artist splitting supports comma, semicolon, ampersand, and feat./ft./featuring separators.
- Artist pages, custom avatars, play-all, and listening statistics.
- Track metadata editor (title, artist, and album editing from the library context menu).
- Playlist cover and author editing.
- Adding arbitrary tracks to the active queue and clearing the queue.
- Persisting shuffle/repeat preferences across app launches.
- Recent additions / home discovery sections and vibe entry point.
- Playback tempo / pitch controls and persistence of playback settings.
- Theme system and theme persistence.
- Complete backup that includes audio files and artwork, not just a JSON manifest.
- Runtime verification with real audio files: import, metadata, playback, background playback, headset controls, and restore.
- Accessibility, error handling, storage management, and edge-case tests.

## Delivery sequence

1. **Playback correctness:** queue state, queue UI/reordering, shuffle/repeat, end-of-track behavior, and model tests are implemented. Verify with bundled test audio in Simulator.
2. **Library parity:** embedded artwork extraction/persistence and library/mini-player display are implemented; track metadata editing and artist/album browsing/detail pages are implemented. Next are manual artwork selection, custom artist avatars, listening-time statistics, and richer multi-disc album grouping.
3. **Playlist parity:** cover/author editing, queue insertion, robust reorder and deletion.
4. **Data portability:** ZIP backup/restore including audio and artwork; validate partial failures and duplicate handling.
5. **Player settings:** reliable speed presets, explicit pitch mode if supported, saved preferences. Keep DJ mixing excluded.
6. **Home and themes:** bring over useful home/library navigation concepts; defer final visual language and animation implementation to the design pass.
7. **Release hardening:** accessibility, storage/error states, automated tests, physical-device verification, signing and distribution.

## Rules for completion

A feature is not “done” merely because it compiles. Mark it complete only after:
- a focused unit or integration test where practical;
- a Simulator smoke test for UI flows;
- explicit manual verification for device-only behavior such as background audio and headset controls.

Do not merge the feature branch into `main` until the native app is demonstrably usable.
