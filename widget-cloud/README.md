# MiMusic widget cloud bridge (free prototype)

This is a small Cloudflare Worker + KV bridge for WidgetKit. It transfers **track metadata only**: title, artist, playback state, and up to 12 favorites. It does not upload audio files, artwork, listening history, or Apple account data.

## Why this exists

The current widget extension reads its snapshot from an App Group container. On this installation, iOS reports that the App Group container is unavailable after free Apple-ID signing. A WidgetKit extension cannot read the app's private sandbox. Apple does allow a widget timeline provider to make network requests, so this bridge is the proposed no-App-Group fallback.

This is a prototype, not yet wired into the iOS app. Do not remove the existing App Group implementation until the bridge has been deployed and tested on the iPhone.

## Free deployment

Cloudflare Workers Free currently includes 100,000 Worker requests per day. Workers KV Free currently includes 100,000 reads and 1,000 writes per day. MiMusic should write only when the current track/playback/favorites change; widget reads are controlled by WidgetKit and may be delayed or throttled.

1. Create a free Cloudflare account and open **Workers & Pages**.
2. Open **KV** and create a namespace named `MIMUSIC_WIDGET_SNAPSHOTS`.
3. Create a Worker named `mimusic-widget-bridge`.
4. Paste the contents of `worker.js` into the Worker editor.
5. In Worker settings, add a KV Namespace binding:
   - Variable name: `WIDGET_SNAPSHOTS`
   - KV namespace: `MIMUSIC_WIDGET_SNAPSHOTS`
6. Deploy the Worker and copy its public URL.

API:
- `GET /v1/snapshot/{channel-uuid}` — fetch latest snapshot.
- `PUT /v1/snapshot/{channel-uuid}` — publish a snapshot.

The channel UUID will be a long, random, unguessable per-installation address. Treat it as a secret: anyone who obtains it can read and overwrite that one snapshot. Do not put personal information in widget metadata. This prototype deliberately has no account system or user identity.

Example payload:

```json
{
  "currentTrack": { "id": "track-id", "title": "Track", "artist": "Artist" },
  "favorites": [],
  "isPlaying": true
}
```

## Important limitations

- WidgetKit decides when it asks for a new timeline. A cloud bridge cannot force an immediate refresh while the app is closed; the displayed track may be stale.
- Cloudflare KV is eventually consistent. A just-written value may take a short time to appear at another edge location.
- This prototype sends metadata only. Local artwork cannot be read by the widget without a shared container; artwork transfer is a separate step.
- The Worker URL and channel UUID will be configured in both app and extension after deployment. No paid Apple Developer membership is part of this design.
- Keep the existing App Group diagnostics for now; they remain useful for installations that do support App Groups.

