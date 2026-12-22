# MiMusic ZIP package format — v1

The archive is an additive import package, not a full backup.

## Required entries

```
metadata/
  package.json
  library.json
  playlists.json
  recent.json
  artists.json
Audio/
  <safe-audio-filename>
Artwork/
  <safe-image-filename>
ArtistArtwork/
  <safe-image-filename>
```

All paths are relative, use forward slashes, and contain no parent-directory segments. ZIP entries must use compression method **0 (ZIP_STORED)** until the native reader supports deflate.

## package.json

```json
{
  "format": "mimusic-package",
  "version": 1,
  "createdAt": "2026-12-23T00:00:00Z",
  "source": "MiMusic Library Bot"
}
```

## library.json

A JSON array of objects matching the native Swift `Track` Codable model:

- `id`: UUID string
- `title`, `artist`, `album`: strings
- `duration`: seconds as a number
- `fileName`: filename located under `Audio/`
- `artworkFileName`: optional filename located under `Artwork/`
- `isFavorite`: boolean
- `dateAdded`: seconds since 2001-01-01T00:00:00Z (Foundation's default JSONEncoder Date representation)

Filenames must be unique within their respective folders. IDs must be stable across exports so repeated imports can be de-duplicated.

## Other metadata

- `playlists.json`: JSON array; initially empty for bot-created selections.
- `recent.json`: JSON array of UUID strings; initially empty.
- `artists.json`: object keyed by artist name, with `playCount`, `listenedSeconds`, and optional `artworkFileName`. It may be empty.

## Import semantics

When `metadata/package.json` exists and validates:
1. Validate every path and required metadata before writing files.
2. Import only tracks whose IDs are not already present.
3. Copy audio and artwork into the app's private library directories.
4. Preserve existing tracks, playlists, favorites, listening history, and artist statistics.
5. Rebuild indexes and persist once the package has been processed.
6. Report imported, duplicate, invalid, and missing-audio counts.

Legacy full-backup ZIPs without `metadata/package.json` retain their existing restore behavior. A package must never silently trigger full-library replacement.
