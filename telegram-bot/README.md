# MiMusic Library Bot

Telegram-based companion for building a personal MiMusic collection and exporting selected tracks as an iOS-importable ZIP package.

## Product flow

1. A user sends an audio file to the bot, or searches the public music metadata catalog by artist / track / album.
2. The bot reads embedded tags where available and offers metadata corrections. It can look up metadata and cover artwork; it never pretends that a catalog result includes a full audio file.
3. The user adds the audio they own or are authorized to use to their private library.
4. The user selects tracks, albums, artists, or the whole collection.
5. The bot creates a ZIP package containing audio, cover art, artist artwork, and MiMusic-compatible JSON metadata.
6. On iPhone, the user opens the ZIP in MiMusic. Package import is additive and skips already-imported track IDs; it does not replace the existing library.

## Sources and rights

- Audio comes from files uploaded by the user (or another source the user is authorized to use).
- Metadata lookup and artwork lookup are separate from audio acquisition.
- Do not scrape streaming services, bypass DRM, or download copyrighted recordings from unauthorized sources.
- A search result is metadata only unless an actual audio file is attached by the user.

## Planned implementation

- Python 3.12 + aiogram 3.
- SQLite for per-user library metadata in the first self-hosted version.
- Local/object storage adapter for audio and artwork.
- Mutagen for embedded tags and duration.
- MusicBrainz / Cover Art Archive and iTunes Search API as metadata/artwork lookup providers, with attribution and provider-specific rate limits.
- ZIP output uses the uncompressed ZIP "store" method because the current native iOS ZIP reader supports method 0 only.
- Telegram bot token and allowed Telegram user IDs are environment secrets; never commit them.

## Configuration

The running bot will require:
- `BOT_TOKEN`
- `ALLOWED_TELEGRAM_USER_IDS` (comma-separated numeric Telegram user IDs)
- `DATA_DIR` (persistent storage directory)

The first version is private-by-default: only IDs in the allowlist can use it. Do not deploy with an empty allowlist.

## Package contract

See [FORMAT.md](FORMAT.md). The contract intentionally matches the native app's current backup folder names and `Track` Codable fields, with a `metadata/package.json` marker that tells MiMusic to merge the package rather than restore a full backup.

## Current status

This directory defines the product and interchange contract. Bot runtime, hosting, and the additive iOS package importer are separate implementation steps; no bot is live yet.
