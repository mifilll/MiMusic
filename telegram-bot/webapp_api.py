import hashlib
import hmac
import html
import io
import json
import logging
import mimetypes
import os
import secrets
import sqlite3
import time
import uuid
from datetime import datetime, timezone
from pathlib import Path
from urllib.parse import parse_qsl
from zipfile import ZIP_STORED, ZipFile

from aiohttp import web

log = logging.getLogger("mimusic-webapp")
TOKEN = os.environ.get("BOT_TOKEN", "").strip()
ADMIN_IDS = {
    int(value.strip()) for value in os.environ.get("ALLOWED_TELEGRAM_USER_IDS", "").split(",")
    if value.strip().isdigit()
}
DATA_DIR = Path(os.environ.get("DATA_DIR", "./data")).resolve()
CATALOG_AUDIO = DATA_DIR / "catalog" / "audio"
CATALOG_ART = DATA_DIR / "catalog" / "artwork"
DB_PATH = DATA_DIR / "library.sqlite3"
WEBAPP_DIR = Path(__file__).parent / "webapp"
AUDIO_EXTENSIONS = {".mp3", ".m4a", ".aac", ".wav", ".aif", ".aiff", ".flac", ".mp4"}
IMAGE_EXTENSIONS = {".jpg", ".jpeg", ".png", ".webp", ".heic"}
MAX_AUDIO_BYTES = 100 * 1024 * 1024
MAX_IMAGE_BYTES = 12 * 1024 * 1024
MAX_EXPORT_BYTES = 49 * 1024 * 1024


def connect():
    con = sqlite3.connect(DB_PATH, timeout=30)
    con.row_factory = sqlite3.Row
    con.execute("PRAGMA foreign_keys=ON")
    con.execute("PRAGMA busy_timeout=30000")
    return con


def init_catalog_db():
    DATA_DIR.mkdir(parents=True, exist_ok=True)
    CATALOG_AUDIO.mkdir(parents=True, exist_ok=True)
    CATALOG_ART.mkdir(parents=True, exist_ok=True)
    with connect() as con:
        con.execute("""
            CREATE TABLE IF NOT EXISTS catalog_artists (
                id TEXT PRIMARY KEY,
                name TEXT NOT NULL COLLATE NOCASE UNIQUE,
                bio TEXT NOT NULL DEFAULT '',
                image_filename TEXT,
                created_at REAL NOT NULL
            )
        """)
        con.execute("""
            CREATE TABLE IF NOT EXISTS catalog_tracks (
                id TEXT PRIMARY KEY,
                artist_id TEXT NOT NULL,
                title TEXT NOT NULL,
                album TEXT NOT NULL DEFAULT '',
                duration REAL NOT NULL DEFAULT 0,
                audio_filename TEXT NOT NULL,
                artwork_filename TEXT,
                published INTEGER NOT NULL DEFAULT 1,
                created_at REAL NOT NULL,
                content_hash TEXT NOT NULL UNIQUE,
                FOREIGN KEY (artist_id) REFERENCES catalog_artists(id) ON DELETE RESTRICT
            )
        """)
        con.execute("CREATE INDEX IF NOT EXISTS idx_catalog_tracks_artist ON catalog_tracks(artist_id)")
        con.execute("CREATE INDEX IF NOT EXISTS idx_catalog_tracks_published ON catalog_tracks(published, created_at DESC)")
        con.execute("""
            CREATE TABLE IF NOT EXISTS catalog_selections (
                telegram_user_id INTEGER NOT NULL,
                track_id TEXT NOT NULL,
                selected_at REAL NOT NULL,
                PRIMARY KEY (telegram_user_id, track_id),
                FOREIGN KEY (track_id) REFERENCES catalog_tracks(id) ON DELETE CASCADE
            )
        """)


def validate_init_data(init_data: str):
    if not init_data or not TOKEN:
        return None
    try:
        parsed_pairs = parse_qsl(init_data, keep_blank_values=True, strict_parsing=True)
        if len({key for key, _ in parsed_pairs}) != len(parsed_pairs):
            return None
        pairs = dict(parsed_pairs)
        received_hash = pairs.pop("hash", "")
        auth_date = int(pairs.get("auth_date", "0"))
        now = time.time()
        if not received_hash or auth_date <= 0 or now - auth_date > 86400 or auth_date - now > 300:
            return None
        data_check_string = "\n".join(f"{key}={value}" for key, value in sorted(pairs.items()))
        secret_key = hmac.new(b"WebAppData", TOKEN.encode(), hashlib.sha256).digest()
        calculated = hmac.new(secret_key, data_check_string.encode(), hashlib.sha256).hexdigest()
        if not hmac.compare_digest(calculated, received_hash):
            return None
        user_data = json.loads(pairs.get("user", "{}"))
        user_id = int(user_data["id"])
        return {"id": user_id, "first_name": str(user_data.get("first_name", ""))[:80]}
    except (ValueError, KeyError, TypeError, json.JSONDecodeError):
        return None


@web.middleware
async def auth_middleware(request, handler):
    if request.path.startswith("/api/"):
        user = validate_init_data(request.headers.get("X-Telegram-Init-Data", ""))
        if user is None:
            raise web.HTTPUnauthorized(text=json.dumps({"detail": "Открой Mini App через Telegram, чтобы продолжить."}), content_type="application/json")
        request["tg_user"] = user
        request["is_admin"] = user["id"] in ADMIN_IDS
    return await handler(request)


def artist_json(row):
    return {
        "id": row["id"], "name": row["name"], "bio": row["bio"],
        "image_url": f"/media/artwork/{row['image_filename']}" if row["image_filename"] else None,
    }


def track_json(row):
    return {
        "id": row["id"], "artist_id": row["artist_id"], "title": row["title"],
        "artist_name": row["artist_name"], "album": row["album"],
        "duration": row["duration"],
        "artwork_url": f"/media/artwork/{row['artwork_filename']}" if row["artwork_filename"] else None,
    }


def fetch_catalog():
    with connect() as con:
        artists = con.execute("""
            SELECT a.* FROM catalog_artists a
            ORDER BY a.name COLLATE NOCASE
        """).fetchall()
        tracks = con.execute("""
            SELECT t.*, a.name AS artist_name FROM catalog_tracks t
            JOIN catalog_artists a ON a.id=t.artist_id
            WHERE t.published=1 ORDER BY t.created_at DESC LIMIT 300
        """).fetchall()
    return [artist_json(a) for a in artists], [track_json(t) for t in tracks]


async def catalog(request):
    user_id = request["tg_user"]["id"]
    artists, tracks = fetch_catalog()
    with connect() as con:
        selected = [r["track_id"] for r in con.execute(
            "SELECT s.track_id FROM catalog_selections s JOIN catalog_tracks t ON t.id=s.track_id WHERE s.telegram_user_id=? AND t.published=1",
            (user_id,),
        ).fetchall()]
    return web.json_response({"artists": artists, "tracks": tracks, "selected_ids": selected, "is_admin": request["is_admin"]})


async def artist_detail(request):
    artist_id = request.match_info["artist_id"]
    with connect() as con:
        artist = con.execute("SELECT * FROM catalog_artists WHERE id=?", (artist_id,)).fetchone()
        if artist is None:
            raise web.HTTPNotFound(text=json.dumps({"detail": "Артист не найден"}), content_type="application/json")
        rows = con.execute("""
            SELECT t.*, a.name AS artist_name FROM catalog_tracks t
            JOIN catalog_artists a ON a.id=t.artist_id
            WHERE t.artist_id=? AND t.published=1 ORDER BY t.created_at DESC
        """, (artist_id,)).fetchall()
    return web.json_response({"artist": artist_json(artist), "tracks": [track_json(t) for t in rows]})


async def save_selection(request):
    user_id = request["tg_user"]["id"]
    payload = await request.json()
    requested = payload.get("track_ids", [])
    if not isinstance(requested, list) or len(requested) > 500:
        raise web.HTTPBadRequest(text=json.dumps({"detail": "Некорректный список треков."}), content_type="application/json")
    ids = list(dict.fromkeys(str(value)[:64] for value in requested))
    with connect() as con:
        con.execute("DELETE FROM catalog_selections WHERE telegram_user_id=?", (user_id,))
        if ids:
            placeholders = ",".join("?" for _ in ids)
            valid = [row["id"] for row in con.execute(
                f"SELECT id FROM catalog_tracks WHERE published=1 AND id IN ({placeholders})", ids
            ).fetchall()]
            con.executemany(
                "INSERT INTO catalog_selections(telegram_user_id,track_id,selected_at) VALUES(?,?,?)",
                ((user_id, track_id, time.time()) for track_id in valid),
            )
    return web.json_response({"selected_ids": valid if ids else []})


async def export_package(request):
    user_id = request["tg_user"]["id"]
    payload = await request.json()
    requested = payload.get("track_ids", [])
    if not isinstance(requested, list) or not requested or len(requested) > 500:
        raise web.HTTPBadRequest(text=json.dumps({"detail": "Выбери от 1 до 500 треков."}), content_type="application/json")
    ids = list(dict.fromkeys(str(value)[:64] for value in requested))
    placeholders = ",".join("?" for _ in ids)
    with connect() as con:
        rows = con.execute(f"""
            SELECT t.*, a.name AS artist_name FROM catalog_tracks t
            JOIN catalog_artists a ON a.id=t.artist_id
            WHERE t.published=1 AND t.id IN ({placeholders})
        """, ids).fetchall()
    if len(rows) != len(ids):
        raise web.HTTPBadRequest(text=json.dumps({"detail": "Часть выбранных треков больше недоступна. Обнови каталог и попробуй снова."}), content_type="application/json")
    missing_files = [
        row["audio_filename"] for row in rows
        if not (CATALOG_AUDIO / row["audio_filename"]).is_file()
    ]
    if missing_files:
        raise web.HTTPBadRequest(text=json.dumps({"detail": "Один или несколько аудиофайлов временно недоступны."}), content_type="application/json")
    estimated_size = sum((CATALOG_AUDIO / row["audio_filename"]).stat().st_size for row in rows)
    estimated_size += sum(
        (CATALOG_ART / row["artwork_filename"]).stat().st_size
        for row in rows
        if row["artwork_filename"] and (CATALOG_ART / row["artwork_filename"]).is_file()
    )
    if estimated_size > MAX_EXPORT_BYTES:
        raise web.HTTPRequestEntityTooLarge(max_size=MAX_EXPORT_BYTES, actual_size=estimated_size)
    memory = io.BytesIO()
    tracks_json = []
    with ZipFile(memory, "w", compression=ZIP_STORED) as archive:
        archive.writestr("metadata/package.json", json.dumps({
            "format": "mimusic-package", "version": 1,
            "createdAt": datetime.now(timezone.utc).isoformat(),
            "source": "MiMusic Public Catalog",
        }, ensure_ascii=False))
        for row in rows:
            audio_path = CATALOG_AUDIO / row["audio_filename"]
            archive.write(audio_path, f"Audio/{row['audio_filename']}")
            artwork_name = row["artwork_filename"]
            if artwork_name and (CATALOG_ART / artwork_name).is_file():
                archive.write(CATALOG_ART / artwork_name, f"Artwork/{artwork_name}")
            else:
                artwork_name = None
            tracks_json.append({
                "id": row["id"], "title": row["title"], "artist": row["artist_name"],
                "album": row["album"], "duration": row["duration"],
                "fileName": row["audio_filename"], "artworkFileName": artwork_name,
                "isFavorite": False, "dateAdded": row["created_at"] - 978307200,
            })
        if not tracks_json:
            raise web.HTTPBadRequest(text=json.dumps({"detail": "Файлы выбранных треков недоступны."}), content_type="application/json")
        archive.writestr("metadata/library.json", json.dumps(tracks_json, ensure_ascii=False))
        archive.writestr("metadata/playlists.json", "[]")
        archive.writestr("metadata/recent.json", "[]")
        archive.writestr("metadata/artists.json", "{}")
    data = memory.getvalue()
    if len(data) > MAX_EXPORT_BYTES:
        raise web.HTTPRequestEntityTooLarge(max_size=MAX_EXPORT_BYTES, actual_size=len(data))
    with connect() as con:
        con.executemany(
            "INSERT OR IGNORE INTO catalog_selections(telegram_user_id,track_id,selected_at) VALUES(?,?,?)",
            ((user_id, track_id, time.time()) for track_id in ids),
        )
        con.executemany(
            "DELETE FROM catalog_selections WHERE telegram_user_id=? AND track_id=?",
            ((user_id, track_id) for track_id in ids),
        )
    return web.Response(
        body=data, content_type="application/zip",
        headers={"Content-Disposition": 'attachment; filename="MiMusic-Library.zip"'},
    )


async def read_upload(part, limit):
    data = await part.read(decode=False)
    if not data or len(data) > limit:
        raise web.HTTPBadRequest(text=json.dumps({"detail": "Файл пустой или превышает допустимый размер."}), content_type="application/json")
    return data


async def admin_add_artist(request):
    if not request["is_admin"]:
        raise web.HTTPForbidden(text=json.dumps({"detail": "Недостаточно прав."}), content_type="application/json")
    reader = await request.multipart()
    fields = {}
    image_data = None
    image_ext = None
    while part := await reader.next():
        if part.name == "image" and part.filename:
            image_ext = Path(part.filename).suffix.lower()
            if image_ext not in IMAGE_EXTENSIONS:
                raise web.HTTPBadRequest(text=json.dumps({"detail": "Неподдерживаемый формат изображения."}), content_type="application/json")
            image_data = await read_upload(part, MAX_IMAGE_BYTES)
        else:
            fields[part.name] = (await part.text())[:4000]
    name = fields.get("name", "").strip()
    if not name:
        raise web.HTTPBadRequest(text=json.dumps({"detail": "Укажи имя артиста."}), content_type="application/json")
    artist_id = str(uuid.uuid4())
    image_filename = f"{artist_id}{image_ext}" if image_data else None
    try:
        with connect() as con:
            con.execute(
                "INSERT INTO catalog_artists(id,name,bio,image_filename,created_at) VALUES(?,?,?,?,?)",
                (artist_id, name[:160], fields.get("bio", "").strip(), image_filename, time.time()),
            )
        if image_data:
            (CATALOG_ART / image_filename).write_bytes(image_data)
    except sqlite3.IntegrityError:
        raise web.HTTPConflict(text=json.dumps({"detail": "Такой артист уже есть в каталоге."}), content_type="application/json")
    return web.json_response({"id": artist_id, "message": "Артист добавлен."}, status=201)


async def admin_add_track(request):
    if not request["is_admin"]:
        raise web.HTTPForbidden(text=json.dumps({"detail": "Недостаточно прав."}), content_type="application/json")
    reader = await request.multipart()
    fields = {}
    audio_data = None
    audio_ext = None
    artwork_data = None
    artwork_ext = None
    while part := await reader.next():
        if part.name == "audio" and part.filename:
            audio_ext = Path(part.filename).suffix.lower()
            if audio_ext not in AUDIO_EXTENSIONS:
                raise web.HTTPBadRequest(text=json.dumps({"detail": "Неподдерживаемый аудиоформат."}), content_type="application/json")
            audio_data = await read_upload(part, MAX_AUDIO_BYTES)
        elif part.name == "artwork" and part.filename:
            artwork_ext = Path(part.filename).suffix.lower()
            if artwork_ext not in IMAGE_EXTENSIONS:
                raise web.HTTPBadRequest(text=json.dumps({"detail": "Неподдерживаемый формат обложки."}), content_type="application/json")
            artwork_data = await read_upload(part, MAX_IMAGE_BYTES)
        else:
            fields[part.name] = (await part.text())[:1000]
    title = fields.get("title", "").strip()
    artist_id = fields.get("artist_id", "").strip()
    if not title or not artist_id or not audio_data:
        raise web.HTTPBadRequest(text=json.dumps({"detail": "Нужны аудиофайл, название и исполнитель."}), content_type="application/json")
    with connect() as con:
        artist = con.execute("SELECT id FROM catalog_artists WHERE id=?", (artist_id,)).fetchone()
    if artist is None:
        raise web.HTTPBadRequest(text=json.dumps({"detail": "Выбранный артист не найден."}), content_type="application/json")
    digest = hashlib.sha256(audio_data).hexdigest()
    with connect() as con:
        if con.execute("SELECT 1 FROM catalog_tracks WHERE content_hash=?", (digest,)).fetchone():
            raise web.HTTPConflict(text=json.dumps({"detail": "Этот аудиофайл уже есть в каталоге."}), content_type="application/json")
    track_id = str(uuid.uuid4())
    audio_filename = f"{track_id}{audio_ext}"
    artwork_filename = f"{track_id}{artwork_ext}" if artwork_data else None
    audio_path = CATALOG_AUDIO / audio_filename
    artwork_path = CATALOG_ART / artwork_filename if artwork_filename else None
    audio_path.write_bytes(audio_data)
    if artwork_data and artwork_path:
        artwork_path.write_bytes(artwork_data)
    try:
        # Duration is read by the optional metadata parser when installed.
        duration = 0.0
        try:
            from mutagen import File as MutagenFile
            parsed = MutagenFile(io.BytesIO(audio_data))
            duration = float(parsed.info.length) if parsed and parsed.info else 0.0
        except Exception:
            log.info("Duration metadata unavailable for uploaded track")
        with connect() as con:
            con.execute("""
                INSERT INTO catalog_tracks(id,artist_id,title,album,duration,audio_filename,artwork_filename,published,created_at,content_hash)
                VALUES(?,?,?,?,?,?,?,?,?,?)
            """, (track_id, artist_id, title[:200], fields.get("album", "").strip()[:200], duration,
                  audio_filename, artwork_filename, 1, time.time(), digest))
    except Exception:
        audio_path.unlink(missing_ok=True)
        if artwork_path:
            artwork_path.unlink(missing_ok=True)
        raise
    return web.json_response({"id": track_id, "message": "Трек опубликован в каталоге."}, status=201)


async def admin_delete_track(request):
    if not request["is_admin"]:
        raise web.HTTPForbidden(text=json.dumps({"detail": "Недостаточно прав."}), content_type="application/json")
    track_id = request.match_info["track_id"]
    with connect() as con:
        row = con.execute(
            "SELECT audio_filename, artwork_filename FROM catalog_tracks WHERE id=?",
            (track_id,),
        ).fetchone()
        if row is None:
            raise web.HTTPNotFound(text=json.dumps({"detail": "Трек не найден."}), content_type="application/json")
        con.execute("DELETE FROM catalog_tracks WHERE id=?", (track_id,))
    for root, filename in ((CATALOG_AUDIO, row["audio_filename"]), (CATALOG_ART, row["artwork_filename"])):
        if filename:
            try:
                (root / filename).unlink(missing_ok=True)
            except OSError:
                log.exception("Could not remove catalog media file %s", filename)
    return web.json_response({"message": "Трек удалён из каталога."})


async def admin_delete_artist(request):
    if not request["is_admin"]:
        raise web.HTTPForbidden(text=json.dumps({"detail": "Недостаточно прав."}), content_type="application/json")
    artist_id = request.match_info["artist_id"]
    with connect() as con:
        row = con.execute(
            "SELECT image_filename FROM catalog_artists WHERE id=?",
            (artist_id,),
        ).fetchone()
        if row is None:
            raise web.HTTPNotFound(text=json.dumps({"detail": "Артист не найден."}), content_type="application/json")
        track_count = con.execute(
            "SELECT COUNT(*) FROM catalog_tracks WHERE artist_id=?",
            (artist_id,),
        ).fetchone()[0]
        if track_count:
            raise web.HTTPConflict(
                text=json.dumps({"detail": "Сначала удали все треки этого артиста."}),
                content_type="application/json",
            )
        con.execute("DELETE FROM catalog_artists WHERE id=?", (artist_id,))
    if row["image_filename"]:
        try:
            (CATALOG_ART / row["image_filename"]).unlink(missing_ok=True)
        except OSError:
            log.exception("Could not remove artist artwork %s", row["image_filename"])
    return web.json_response({"message": "Артист удалён из каталога."})


async def serve_media(request):
    kind = request.match_info["kind"]
    filename = request.match_info["filename"]
    if Path(filename).name != filename or kind not in {"audio", "artwork"}:
        raise web.HTTPNotFound()
    root = CATALOG_AUDIO if kind == "audio" else CATALOG_ART
    path = root / filename
    if not path.is_file():
        raise web.HTTPNotFound()
    content_type = mimetypes.guess_type(filename)[0] or "application/octet-stream"
    return web.FileResponse(path, headers={"Content-Type": content_type, "Cache-Control": "public, max-age=86400"})


async def health(request):
    return web.json_response({"status": "ok"})


def create_app():
    init_catalog_db()
    app = web.Application(middlewares=[auth_middleware], client_max_size=MAX_AUDIO_BYTES + MAX_IMAGE_BYTES + 1024 * 1024)
    app.router.add_get("/healthz", health)
    app.router.add_get("/api/catalog", catalog)
    app.router.add_get("/api/artists/{artist_id}", artist_detail)
    app.router.add_post("/api/export", export_package)
    app.router.add_post("/api/selection", save_selection)
    app.router.add_post("/api/admin/artists", admin_add_artist)
    app.router.add_post("/api/admin/tracks", admin_add_track)
    app.router.add_delete("/api/admin/tracks/{track_id}", admin_delete_track)
    app.router.add_delete("/api/admin/artists/{artist_id}", admin_delete_artist)
    app.router.add_get("/media/{kind}/{filename}", serve_media)
    app.router.add_get("/", lambda request: web.FileResponse(WEBAPP_DIR / "index.html"))
    app.router.add_static("/", WEBAPP_DIR, show_index=False, follow_symlinks=False)
    return app


async def start_webapp(host="0.0.0.0", port=8080):
    runner = web.AppRunner(create_app(), access_log=log)
    await runner.setup()
    site = web.TCPSite(runner, host, port)
    await site.start()
    log.info("MiMusic Mini App web server listening on %s:%s", host, port)
    return runner
