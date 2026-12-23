# MiMusic Catalog Bot

A Telegram Mini App for browsing a shared music catalog, selecting tracks, and exporting an iOS-importable ZIP package. Catalog management is restricted to the configured administrator Telegram IDs.

## Product direction\n\n- Public-facing catalog UI with five sections: Home, Artists, Search, Library, and Settings.\n- A private administrator area for adding artists and publishing audio tracks with artwork.\n- Per-user catalog selection stored separately from the shared catalog.\n- ZIP export preserves the native MiMusic package contract and uses uncompressed ZIP entries (`ZIP_STORED`).\n- Telegram Mini App authentication is verified server-side using Telegram `initData` and the bot token; the admin role is checked on the server against `ALLOWED_TELEGRAM_USER_IDS`.\n\n## Current functionality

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
   - `DATA_DIR`: persistent storage directory.\n   - `WEBAPP_URL`: public HTTPS URL serving the Mini App (required for the Telegram launch button).\n   - `WEBAPP_HOST` / `WEBAPP_PORT`: web server bind address; defaults to `0.0.0.0:8080`.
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

A Dockerfile is included. It serves the Mini App and API on port `8080`. Mount a persistent volume at `/data` and pass the bot token, administrator ID allowlist, and public `WEBAPP_URL` securely. Put the service behind HTTPS (for example, a reverse proxy or managed app host) before registering the Mini App URL with Telegram. Never commit `.env`, the bot token, or the `data/` directory.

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

The Mini App UI and catalog API are implemented in the prototype branch, but the service still needs a public HTTPS deployment and end-to-end testing in Telegram. The administrator can add artists and publish tracks; users can browse the shared catalog, keep a private selection, and export an iOS-importable ZIP. Catalog audio is uploaded directly to the service, not fetched from streaming platforms. The legacy private-library bot commands remain available during this transition and can be removed after the public catalog flow is validated.

No paid services are required for local development. Hosting, persistent storage, and Telegram bot creation still need to be configured before the bot can be used outside a local test.
