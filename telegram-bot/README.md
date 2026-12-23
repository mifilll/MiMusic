# MiMusic Library Bot

A private Telegram companion for building a personal MiMusic collection and exporting selected tracks as an iOS-importable ZIP package.

## Current functionality

- Private bot access restricted by `ALLOWED_TELEGRAM_USER_IDS`.
- Accepts user-supplied audio files (MP3, M4A, AAC, WAV, AIFF, FLAC).
- Reads embedded title, artist, album, duration, and cover art where supported by Mutagen.
- If embedded cover art is absent, optionally searches iTunes for artwork. This lookup supplies metadata/artwork only; it does not download the recording.
- Maintains a separate SQLite library and media folders for each authorized Telegram user.
- Shows the library with multi-selection persisted in SQLite, so selection survives bot restarts.
- Searches your own library by track title, artist, or album with `/search <query>`.
- Reports personal library totals and listening duration with `/stats`.
- Lets you remove a track from your personal library with a confirmation step; its stored audio, cover, and selection are removed together.
- Detects repeat uploads by SHA-256 per user and avoids adding the same audio file twice; different users can independently store the same file.
- ZIP files use `ZIP_STORED` (no compression), matching the native iOS reader.

## Product flow

1. Send an audio file to the bot.
2. The bot reads embedded tags and artwork; if the artwork is missing, it tries an iTunes artwork lookup.
3. Open **Моя библиотека** or search your collection with `/search <artist or title>`, select tracks, remove unwanted entries with the `✕` action if needed, and tap **Собрать ZIP из выбранного**.
4. Save the ZIP to the iPhone and open it with MiMusic.
5. In MiMusic, use **Настройки → Импорт из MiMusic Bot**. The importer adds new tracks and skips duplicate IDs; it never replaces the existing library.

## Sources and rights

Audio comes from files uploaded by the user or another source the user is authorized to use. The bot does not scrape streaming services, bypass DRM, or download copyrighted recordings from unauthorized sources. A catalog lookup is metadata/artwork only, not an audio download.

## Run locally or on a server

Requirements: Python 3.12 and a persistent writable data directory.

1. Create a Telegram bot with `@BotFather`.
2. Copy `.env.example` to `.env` and set:
   - `BOT_TOKEN`: token from BotFather.
   - `ALLOWED_TELEGRAM_USER_IDS`: comma-separated numeric Telegram user IDs. Do not leave this empty.
   - `DATA_DIR`: persistent storage directory.
3. Install and start:

```bash
python -m venv .venv
source .venv/bin/activate
pip install -r requirements.txt
export BOT_TOKEN="..."
export ALLOWED_TELEGRAM_USER_IDS="123456789"
export DATA_DIR="./data"
python bot.py
```

On Windows, the included `run-local.ps1` asks for the token and Telegram user ID, creates `.venv`, installs dependencies, and starts the bot. The token is entered as a secure prompt and is not written to `.env` or another file. Run it from PowerShell with `powershell -ExecutionPolicy Bypass -File .\\run-local.ps1`. Alternatively, set `$env:BOT_TOKEN`, `$env:ALLOWED_TELEGRAM_USER_IDS`, and `$env:DATA_DIR` manually.

A Dockerfile is included. Mount a persistent volume at `/data` and pass the two required environment variables securely. Never commit `.env`, the bot token, or the `data/` directory.

## Telegram file size

The standard hosted Telegram Bot API currently limits bot downloads to 20 MB. Larger files require a separately hosted local Telegram Bot API server or a different authorized upload path. The bot reports this limit instead of silently failing.

## Package contract

See [FORMAT.md](FORMAT.md). The archive contains:
- `metadata/package.json` — format marker, version, and creation metadata.
- `metadata/library.json` — array of native MiMusic `Track` records.
- `metadata/playlists.json`, `metadata/recent.json`, `metadata/artists.json` — empty initial companion metadata.
- `Audio/` and optional `Artwork/` files.

Track IDs are stable in the bot database, allowing the app to skip already-imported tracks on subsequent exports.

## Current status and limitations

The bot implementation and additive iOS importer are in the prototype branch. The bot is not deployed yet. Selection is persisted in SQLite, repeated uploads of identical audio bytes are detected per user, and `/search` filters the personal library by title, artist, or album. Tracks can be deleted with a confirmation step, and `/stats` reports track/artist counts and total duration. Upload handling now verifies the actual downloaded file size, cleans up failed/oversized imports, and handles concurrent duplicate uploads safely. It does not yet provide a text-based catalog search for adding tracks without an uploaded audio file.

No paid services are required for local development. Hosting, persistent storage, and Telegram bot creation still need to be configured before the bot can be used outside a local test.
