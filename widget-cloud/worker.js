const MAX_BODY_BYTES = 24 * 1024;
const CHANNEL_PATTERN = /^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;

function json(body, status = 200) {
  return new Response(JSON.stringify(body), {
    status,
    headers: {
      "content-type": "application/json; charset=utf-8",
      "cache-control": "no-store, max-age=0",
      "access-control-allow-origin": "*",
      "access-control-allow-methods": "GET, PUT, OPTIONS",
      "access-control-allow-headers": "content-type",
    },
  });
}

function cleanTrack(value) {
  if (!value || typeof value !== "object") return null;
  const id = typeof value.id === "string" ? value.id.slice(0, 80) : "";
  const title = typeof value.title === "string" ? value.title.trim().slice(0, 180) : "";
  const artist = typeof value.artist === "string" ? value.artist.trim().slice(0, 180) : "";
  if (!id || !title) return null;
  return { id, title, artist };
}

export default {
  async fetch(request, env) {
    if (request.method === "OPTIONS") return new Response(null, {
      status: 204,
      headers: {
        "access-control-allow-origin": "*",
        "access-control-allow-methods": "GET, PUT, OPTIONS",
        "access-control-allow-headers": "content-type",
      },
    });

    const url = new URL(request.url);
    const match = url.pathname.match(/^\/v1\/snapshot\/([^/]+)$/);
    if (!match || !CHANNEL_PATTERN.test(match[1])) return json({ error: "not_found" }, 404);
    if (!env.WIDGET_SNAPSHOTS) return json({ error: "storage_not_configured" }, 503);

    const key = "snapshot:" + match[1].toLowerCase();

    if (request.method === "GET") {
      const value = await env.WIDGET_SNAPSHOTS.get(key);
      return new Response(value || JSON.stringify({
        version: 1, currentTrack: null, favorites: [], isPlaying: false,
        updatedAt: new Date().toISOString(),
      }), {
        headers: {
          "content-type": "application/json; charset=utf-8",
          "cache-control": "no-store, max-age=0",
          "access-control-allow-origin": "*",
        },
      });
    }

    if (request.method !== "PUT") return json({ error: "method_not_allowed" }, 405);

    const declaredLength = Number(request.headers.get("content-length") || 0);
    if (declaredLength > MAX_BODY_BYTES) return json({ error: "payload_too_large" }, 413);
    const raw = await request.text();
    if (new TextEncoder().encode(raw).byteLength > MAX_BODY_BYTES) {
      return json({ error: "payload_too_large" }, 413);
    }

    let input;
    try { input = JSON.parse(raw); }
    catch { return json({ error: "invalid_json" }, 400); }

    const snapshot = {
      version: 1,
      currentTrack: cleanTrack(input.currentTrack),
      favorites: Array.isArray(input.favorites)
        ? input.favorites.slice(0, 12).map(cleanTrack).filter(Boolean)
        : [],
      isPlaying: input.isPlaying === true,
      updatedAt: new Date().toISOString(),
    };

    await env.WIDGET_SNAPSHOTS.put(key, JSON.stringify(snapshot), { expirationTtl: 2592000 });
    return json({ ok: true, updatedAt: snapshot.updatedAt });
  },
};
