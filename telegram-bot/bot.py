import asyncio
import hashlib
import json
import logging
import os
import sqlite3
import uuid
from contextlib import contextmanager
from datetime import datetime, timezone
from pathlib import Path
from zipfile import ZIP_STORED, ZipFile

import aiohttp
from aiogram import Bot, Dispatcher, F
from aiogram.filters import Command, CommandStart
from aiogram.types import (
    CallbackQuery, InlineKeyboardButton, InlineKeyboardMarkup,
    Message, WebAppInfo,
)
from mutagen import File as MutagenFile
from mutagen.id3 import APIC

logging.basicConfig(level=logging.INFO)
log = logging.getLogger("mimusic-bot")

TOKEN = os.environ.get("BOT_TOKEN", "").strip()
ALLOWED_IDS = {
    int(value.strip()) for value in os.environ.get("ALLOWED_TELEGRAM_USER_IDS", "").split(",")
    if value.strip().isdigit()
}
DATA_DIR = Path(os.environ.get("DATA_DIR", "./data")).resolve()
AUDIO_DIR = DATA_DIR / "audio"
ART_DIR = DATA_DIR / "artwork"
DB_PATH = DATA_DIR / "library.sqlite3"
PAGE_SIZE = 8
WEBAPP_URL = os.environ.get("WEBAPP_URL", "").strip()
AUDIO_EXTENSIONS = {".mp3", ".m4a", ".aac", ".wav", ".aif", ".aiff", ".flac", ".mp4"}

if not TOKEN:
    raise RuntimeError("BOT_TOKEN is required")
if not ALLOWED_IDS:
    raise RuntimeError("ALLOWED_TELEGRAM_USER_IDS must contain at least one numeric Telegram user ID")

DATA_DIR.mkdir(parents=True, exist_ok=True)
AUDIO_DIR.mkdir(parents=True, exist_ok=True)
ART_DIR.mkdir(parents=True, exist_ok=True)


@contextmanager
def db():
    connection = sqlite3.connect(DB_PATH, timeout=30)
    connection.row_factory = sqlite3.Row
    connection.execute("PRAGMA foreign_keys=ON")
    connection.execute("PRAGMA busy_timeout=30000")
    try:
        yield connection
        connection.commit()
    except Exception:
        connection.rollback()
        raise
    finally:
        connection.close()


def init_db():
    with db() as con:
        con.execute("""
            CREATE TABLE IF NOT EXISTS tracks (
                id TEXT PRIMARY KEY,
                user_id INTEGER NOT NULL,
                title TEXT NOT NULL,
                artist TEXT NOT NULL,
                album TEXT NOT NULL,
                duration REAL NOT NULL,
                audio_path TEXT NOT NULL,
                audio_filename TEXT NOT NULL,
                artwork_filename TEXT,
                added_at REAL NOT NULL
            )
        """)
        columns = {row["name"] for row in con.execute("PRAGMA table_info(tracks)").fetchall()}
        if "content_hash" not in columns:
            con.execute("ALTER TABLE tracks ADD COLUMN content_hash TEXT")
        con.execute("""
            CREATE UNIQUE INDEX IF NOT EXISTS idx_tracks_user_content_hash
            ON tracks(user_id, content_hash) WHERE content_hash IS NOT NULL
        """)
        con.execute("""
            CREATE TABLE IF NOT EXISTS selected_tracks (
                user_id INTEGER NOT NULL,
                track_id TEXT NOT NULL,
                selected_at REAL NOT NULL,
                PRIMARY KEY (user_id, track_id),
                FOREIGN KEY (track_id) REFERENCES tracks(id) ON DELETE CASCADE
            )
        """)
        con.execute("CREATE INDEX IF NOT EXISTS idx_selected_user ON selected_tracks(user_id)")


def allowed(message_or_callback) -> bool:
    user = message_or_callback.from_user
    chat = getattr(message_or_callback, "chat", None)
    if chat is None:
        chat = getattr(getattr(message_or_callback, "message", None), "chat", None)
    # A personal music library must never be exposed in group chats.
    return bool(user and user.id in ALLOWED_IDS and chat and chat.type == "private")


def clean_text(value, fallback):
    if isinstance(value, (list, tuple)):
        value = value[0] if value else ""
    text = str(value or "").strip()
    return text[:200] if text else fallback


def tag_value(tags, *keys):
    if not tags:
        return None
    for key in keys:
        try:
            value = tags.get(key)
            if value:
                return value
        except Exception:
            pass
    return None


def extract_cover(media):
    try:
        tags = media.tags
        if not tags:
            return None
        # ID3
        for frame in tags.values():
            if isinstance(frame, APIC) and frame.data:
                return frame.data
        # MP4/M4A
        for key in ("covr", "cover"):
            value = tags.get(key)
            if value:
                item = value[0]
                return bytes(item)
        # FLAC / Ogg picture blocks
        pictures = getattr(media, "pictures", None)
        if pictures:
            return pictures[0].data
    except Exception:
        log.exception("Cover extraction failed")
    return None


async def lookup_artwork(title: str, artist: str):
    query = f"{artist} {title}".strip()
    if not query:
        return None
    url = "https://itunes.apple.com/search"
    timeout = aiohttp.ClientTimeout(total=8)
    try:
        async with aiohttp.ClientSession(timeout=timeout) as session:
            async with session.get(url, params={"term": query, "entity": "song", "limit": 1}) as response:
                if response.status != 200:
                    return None
                payload = await response.json()
                results = payload.get("results") or []
                if not results:
                    return None
                artwork_url = results[0].get("artworkUrl100")
                if not artwork_url:
                    return None
                artwork_url = artwork_url.replace("100x100bb", "600x600bb")
                async with session.get(artwork_url) as image_response:
                    if image_response.status == 200:
                        data = await image_response.read()
                        return data if len(data) <= 8 * 1024 * 1024 else None
    except Exception:
        log.info("Artwork lookup unavailable for %s - %s", artist, title)
    return None


def add_track(user_id, track, content_hash=None):
    with db() as con:
        con.execute("""
            INSERT INTO tracks
            (id,user_id,title,artist,album,duration,audio_path,audio_filename,artwork_filename,added_at,content_hash)
            VALUES (?,?,?,?,?,?,?,?,?,?,?)
        """, (*track, content_hash))


def find_duplicate_track(user_id, content_hash):
    with db() as con:
        return con.execute(
            "SELECT * FROM tracks WHERE user_id=? AND content_hash=? LIMIT 1",
            (user_id, content_hash),
        ).fetchone()


def get_selected_ids(user_id):
    with db() as con:
        rows = con.execute(
            """SELECT s.track_id FROM selected_tracks s
               JOIN tracks t ON t.id=s.track_id AND t.user_id=s.user_id
               WHERE s.user_id=?""",
            (user_id,),
        ).fetchall()
        return {row["track_id"] for row in rows}


def toggle_selected(user_id, track_id):
    with db() as con:
        exists = con.execute(
            "SELECT 1 FROM selected_tracks WHERE user_id=? AND track_id=?",
            (user_id, track_id),
        ).fetchone()
        if exists:
            con.execute(
                "DELETE FROM selected_tracks WHERE user_id=? AND track_id=?",
                (user_id, track_id),
            )
            return False
        con.execute(
            "INSERT INTO selected_tracks(user_id,track_id,selected_at) VALUES(?,?,?)",
            (user_id, track_id, datetime.now(timezone.utc).timestamp()),
        )
        return True


def clear_selected(user_id):
    with db() as con:
        con.execute("DELETE FROM selected_tracks WHERE user_id=?", (user_id,))


def clear_selected_ids(user_id, track_ids):
    # Clear only the snapshot that was exported. Tracks selected while the ZIP
    # is being uploaded must remain selected for the next export.
    with db() as con:
        con.executemany(
            "DELETE FROM selected_tracks WHERE user_id=? AND track_id=?",
            ((user_id, track_id) for track_id in track_ids),
        )


def get_tracks(user_id):
    with db() as con:
        return con.execute(
            "SELECT * FROM tracks WHERE user_id=? ORDER BY added_at DESC", (user_id,)
        ).fetchall()


def get_library_stats(user_id):
    with db() as con:
        row = con.execute(
            """SELECT COUNT(*) AS track_count,
                      COUNT(DISTINCT artist) AS artist_count,
                      COALESCE(SUM(duration), 0) AS total_duration
               FROM tracks WHERE user_id=?""",
            (user_id,),
        ).fetchone()
        return row


def get_track(user_id, track_id):
    with db() as con:
        return con.execute(
            "SELECT * FROM tracks WHERE user_id=? AND id=?", (user_id, track_id)
        ).fetchone()


def search_tracks(user_id, query):
    query = query.strip()
    if not query:
        return []
    escaped = query.replace("!", "!!").replace("%", "!%").replace("_", "!_")
    pattern = f"%{escaped}%"
    with db() as con:
        return con.execute(
            """SELECT * FROM tracks WHERE user_id=?
               AND (title LIKE ? ESCAPE '!' OR artist LIKE ? ESCAPE '!' OR album LIKE ? ESCAPE '!')
               ORDER BY added_at DESC LIMIT 20""",
            (user_id, pattern, pattern, pattern),
        ).fetchall()


def delete_track(user_id, track_id):
    with db() as con:
        row = con.execute(
            "SELECT * FROM tracks WHERE user_id=? AND id=?", (user_id, track_id)
        ).fetchone()
        if row is None:
            return None
        con.execute("DELETE FROM tracks WHERE user_id=? AND id=?", (user_id, track_id))
    # Resolve only generated basenames inside the bot's managed media directories.
    (AUDIO_DIR / row["audio_filename"]).unlink(missing_ok=True)
    if row["artwork_filename"]:
        (ART_DIR / row["artwork_filename"]).unlink(missing_ok=True)
    return row

def menu():
    rows = []
    if WEBAPP_URL:
        rows.append([InlineKeyboardButton(text="Открыть MiMusic", web_app=WebAppInfo(url=WEBAPP_URL))])
    else:
        rows.append([InlineKeyboardButton(text="Каталог скоро появится", callback_data="help")])
    rows.append([InlineKeyboardButton(text="Справка", callback_data="help")])
    return InlineKeyboardMarkup(inline_keyboard=rows)


def library_keyboard(rows, page, selected):
    buttons = []
    start = page * PAGE_SIZE
    for row in rows[start:start + PAGE_SIZE]:
        mark = "☑" if row["id"] in selected else "☐"
        label = f"{mark} {row['artist']} — {row['title']}"[:54]
        buttons.append([
            InlineKeyboardButton(text=label, callback_data=f"toggle:{row['id']}:{page}"),
            InlineKeyboardButton(text="✕", callback_data=f"delete:{row['id']}:{page}"),
        ])
    navigation = []
    if page > 0:
        navigation.append(InlineKeyboardButton(text="←", callback_data=f"library:{page-1}"))
    if start + PAGE_SIZE < len(rows):
        navigation.append(InlineKeyboardButton(text="→", callback_data=f"library:{page+1}"))
    if navigation:
        buttons.append(navigation)
    buttons.append([InlineKeyboardButton(text=f"Выбрано: {len(selected)} · Снять выбор", callback_data="clear")])
    buttons.append([InlineKeyboardButton(text="Собрать ZIP из выбранного", callback_data="export")])
    buttons.append([InlineKeyboardButton(text="Меню", callback_data="menu")])
    return InlineKeyboardMarkup(inline_keyboard=buttons)


async def show_library(target, user_id, page=0):
    rows = get_tracks(user_id)
    selected = get_selected_ids(user_id)
    if not rows:
        text = "Библиотека пока пуста. Просто отправь мне аудиофайл."
        keyboard = menu()
    else:
        pages = max(1, (len(rows) + PAGE_SIZE - 1) // PAGE_SIZE)
        page = max(0, min(page, pages - 1))
        text = f"Твоя библиотека: {len(rows)} треков\nСтраница {page+1}/{pages}. Нажимай на треки, чтобы выбрать их для ZIP."
        keyboard = library_keyboard(rows, page, selected)
    if isinstance(target, Message):
        await target.answer(text, reply_markup=keyboard)
    else:
        await target.message.edit_text(text, reply_markup=keyboard)


async def build_package(user_id, selected_ids):
    rows = get_tracks(user_id)
    chosen = [row for row in rows if row["id"] in selected_ids]
    if not chosen:
        return None, 0
    package_id = uuid.uuid4().hex[:8]
    zip_path = DATA_DIR / f"MiMusic-{package_id}.zip"
    tracks_json = []
    added = 0
    with ZipFile(zip_path, "w", compression=ZIP_STORED) as archive:
        marker = {
            "format": "mimusic-package",
            "version": 1,
            "createdAt": datetime.now(timezone.utc).isoformat(),
            "source": "MiMusic Library Bot",
        }
        archive.writestr("metadata/package.json", json.dumps(marker, ensure_ascii=False, indent=2))
        for row in chosen:
            audio_path = Path(row["audio_path"])
            if not audio_path.is_file():
                continue
            archive.write(audio_path, f"Audio/{row['audio_filename']}")
            artwork_name = row["artwork_filename"]
            if artwork_name:
                artwork_path = ART_DIR / artwork_name
                if artwork_path.is_file():
                    archive.write(artwork_path, f"Artwork/{artwork_name}")
                else:
                    artwork_name = None
            # Foundation JSONEncoder's default Date strategy is seconds since 2001-01-01.
            date_added = row["added_at"] - 978307200
            tracks_json.append({
                "id": row["id"],
                "title": row["title"],
                "artist": row["artist"],
                "album": row["album"],
                "duration": row["duration"],
                "fileName": row["audio_filename"],
                "artworkFileName": artwork_name,
                "isFavorite": False,
                "dateAdded": date_added,
            })
            added += 1
        if not tracks_json:
            zip_path.unlink(missing_ok=True)
            return None, 0
        archive.writestr("metadata/library.json", json.dumps(tracks_json, ensure_ascii=False, indent=2))
        archive.writestr("metadata/playlists.json", "[]")
        archive.writestr("metadata/recent.json", "[]")
        archive.writestr("metadata/artists.json", "{}")
    return zip_path, added


async def handle_audio(message: Message, bot: Bot):
    if not allowed(message):
        return
    media = message.audio or message.document
    if not media:
        return
    original_name = getattr(media, "file_name", None) or f"audio_{uuid.uuid4().hex}.mp3"
    extension = Path(original_name).suffix.lower()
    if extension not in AUDIO_EXTENSIONS:
        await message.answer("Этот формат пока не поддерживается. Пришли MP3, M4A, AAC, WAV, AIFF, FLAC.")
        return
    if media.file_size and media.file_size > 20 * 1024 * 1024:
        await message.answer("Файл больше 20 МБ — облачный Telegram Bot API не позволяет боту скачать его. Для больших файлов понадобится отдельный локальный Bot API сервер.")
        return

    track_id = str(uuid.uuid4())
    audio_name = f"{track_id}{extension}"
    audio_path = AUDIO_DIR / audio_name
    artwork_path = None
    track_inserted = False
    try:
        telegram_file = await bot.get_file(media.file_id)
        await bot.download_file(telegram_file.file_path, destination=audio_path)
        actual_size = audio_path.stat().st_size
        if actual_size == 0:
            raise ValueError("Telegram returned an empty audio file")
        if actual_size > 20 * 1024 * 1024:
            raise ValueError("Downloaded file exceeds the hosted Telegram Bot API limit")
        parsed = MutagenFile(str(audio_path), easy=True)
        if parsed is None or not getattr(parsed, "info", None):
            raise ValueError("Uploaded file is not a supported/decodable audio file")
        tags = parsed.tags if parsed else None
        title = clean_text(tag_value(tags, "title"), Path(original_name).stem)
        artist = clean_text(tag_value(tags, "artist", "albumartist"), "Unknown Artist")
        album = clean_text(tag_value(tags, "album"), "Unknown Album")
        duration = float(parsed.info.length) if parsed and getattr(parsed, "info", None) else 0.0
        content_hash = hashlib.sha256(audio_path.read_bytes()).hexdigest()
        duplicate = find_duplicate_track(message.from_user.id, content_hash)
        if duplicate:
            audio_path.unlink(missing_ok=True)
            await message.answer(
                f"Этот аудиофайл уже есть в библиотеке:\n{duplicate['title']}\n{duplicate['artist']}",
                reply_markup=menu(),
            )
            return
        raw_media = MutagenFile(str(audio_path))
        cover = extract_cover(raw_media) if raw_media else None
        if not cover:
            cover = await lookup_artwork(title, artist)
        artwork_name = None
        if cover:
            if cover.startswith(b"\x89PNG\r\n\x1a\n"):
                artwork_ext = ".png"
            elif cover.startswith(b"RIFF") and cover[8:12] == b"WEBP":
                artwork_ext = ".webp"
            else:
                artwork_ext = ".jpg"
            artwork_name = f"{track_id}{artwork_ext}"
            artwork_path = ART_DIR / artwork_name
            artwork_path.write_bytes(cover)
        add_track(message.from_user.id, (
            track_id, message.from_user.id, title, artist, album, max(0.0, duration),
            str(audio_path), audio_name, artwork_name, datetime.now(timezone.utc).timestamp()
        ), content_hash)
        track_inserted = True
        await message.answer(
            f"Добавлено в библиотеку MiMusic:\n{title}\n{artist}\nАльбом: {album}",
            reply_markup=menu(),
        )
    except sqlite3.IntegrityError:
        audio_path.unlink(missing_ok=True)
        if artwork_path:
            artwork_path.unlink(missing_ok=True)
        duplicate = find_duplicate_track(message.from_user.id, content_hash)
        if duplicate:
            await message.answer(
                f"Этот аудиофайл уже есть в библиотеке:\n{duplicate['title']}\n{duplicate['artist']}",
                reply_markup=menu(),
            )
        else:
            log.exception("Database integrity error while importing audio")
            await message.answer("Не получилось сохранить трек из-за конфликта базы данных. Попробуй ещё раз.")
    except Exception:
        if not track_inserted:
            audio_path.unlink(missing_ok=True)
            if artwork_path:
                artwork_path.unlink(missing_ok=True)
        log.exception("Audio import failed")
        await message.answer("Не получилось обработать файл. Попробуй отправить его как аудио или документ.")


async def main():
    init_db()
    bot = Bot(TOKEN)
    dp = Dispatcher()
    from webapp_api import start_webapp
    web_runner = await start_webapp(
        host=os.environ.get("WEBAPP_HOST", "0.0.0.0"),
        port=int(os.environ.get("PORT", os.environ.get("WEBAPP_PORT", "8080"))),
    )

    @dp.message(CommandStart())
    async def start(message: Message):
        if not message.chat or message.chat.type != "private":
            return
        await message.answer(
            "Добро пожаловать в MiMusic! Открой каталог, найди нужные треки и собери ZIP для импорта в приложение.",
            reply_markup=menu(),
        )

    @dp.message(Command("library"))
    async def library_command(message: Message):
        if allowed(message):
            await show_library(message, message.from_user.id)

    @dp.message(Command("search"))
    async def search_command(message: Message):
        if not allowed(message):
            return
        query_text = (message.text or "").partition(" ")[2].strip()
        if not query_text:
            await message.answer("Напиши запрос после команды, например:\n/search Daft Punk")
            return
        matches = search_tracks(message.from_user.id, query_text)
        if not matches:
            await message.answer(f"По запросу «{query_text[:80]}» ничего не найдено.")
            return
        buttons = []
        selected = get_selected_ids(message.from_user.id)
        for row in matches:
            mark = "☑" if row["id"] in selected else "☐"
            label = f"{mark} {row['artist']} — {row['title']}"[:60]
            buttons.append([InlineKeyboardButton(text=label, callback_data=f"toggle:{row['id']}:0")])
        buttons.append([InlineKeyboardButton(text="Открыть библиотеку", callback_data="library:0")])
        await message.answer(
            f"Найдено: {len(matches)} (показаны первые 20). Нажимай на трек, чтобы выбрать его для ZIP.",
            reply_markup=InlineKeyboardMarkup(inline_keyboard=buttons),
        )

    @dp.message(Command("stats"))
    async def stats_command(message: Message):
        if not allowed(message):
            return
        stats = get_library_stats(message.from_user.id)
        total_seconds = int(stats["total_duration"])
        hours, remainder = divmod(total_seconds, 3600)
        minutes = remainder // 60
        await message.answer(
            f"Твоя библиотека MiMusic:\n"
            f"Треков: {stats['track_count']}\n"
            f"Исполнителей: {stats['artist_count']}\n"
            f"Общая длительность: {hours} ч {minutes} мин",
            reply_markup=menu(),
        )

    @dp.message(Command("export"))
    async def export_command(message: Message):
        if allowed(message):
            await send_export(message, message.from_user.id, bot)

    @dp.message(F.audio | F.document)
    async def audio_message(message: Message):
        await handle_audio(message, bot)

    @dp.callback_query(F.data == "menu")
    async def menu_callback(query: CallbackQuery):
        if not allowed(query):
            await query.answer()
            return
        await query.message.edit_text("MiMusic Library Bot", reply_markup=menu())
        await query.answer()

    @dp.callback_query(F.data == "help")
    async def help_callback(query: CallbackQuery):
        if not allowed(query):
            await query.answer()
            return
        await query.message.edit_text(
            "Как пользоваться MiMusic Bot:\n"
            "• Отправь MP3, M4A, AAC, WAV, AIFF или FLAC — я добавлю его в личную библиотеку.\n"
            "• /library — открыть библиотеку, выбрать треки или удалить ненужные.\n"
            "• /search запрос — найти трек по названию, исполнителю или альбому.\n"
            "• /stats — посмотреть количество треков, исполнителей и общее время музыки.\n"
            "• /export — собрать ZIP из выбранных треков.\n\n"
            "Я читаю встроенные теги и обложки; если обложки нет, могу найти её в iTunes. Это поиск обложки, а не скачивание аудио. Отправляй только музыку, которую имеешь право использовать.",
            reply_markup=menu(),
        )
        await query.answer()

    @dp.callback_query(F.data.startswith("library:"))
    async def library_callback(query: CallbackQuery):
        if not allowed(query):
            await query.answer()
            return
        page = int(query.data.split(":")[1])
        await show_library(query, query.from_user.id, page)
        await query.answer()

    @dp.callback_query(F.data.startswith("toggle:"))
    async def toggle_callback(query: CallbackQuery):
        if not allowed(query):
            await query.answer()
            return
        _, track_id, page = query.data.split(":")
        if not get_track(query.from_user.id, track_id):
            await query.answer("Трек не найден", show_alert=True)
            return
        toggle_selected(query.from_user.id, track_id)
        await show_library(query, query.from_user.id, int(page))
        await query.answer()

    @dp.callback_query(F.data.startswith("delete:"))
    async def delete_callback(query: CallbackQuery):
        if not allowed(query):
            await query.answer()
            return
        _, track_id, page = query.data.split(":")
        row = get_track(query.from_user.id, track_id)
        if not row:
            await query.answer("Трек уже отсутствует", show_alert=True)
            return
        keyboard = InlineKeyboardMarkup(inline_keyboard=[
            [InlineKeyboardButton(text="Удалить навсегда", callback_data=f"delete_yes:{track_id}:{page}")],
            [InlineKeyboardButton(text="Отмена", callback_data=f"library:{page}")],
        ])
        await query.message.edit_text(
            f"Удалить из библиотеки?\n{row['artist']} — {row['title']}\nАудиофайл и обложка тоже будут удалены.",
            reply_markup=keyboard,
        )
        await query.answer()

    @dp.callback_query(F.data.startswith("delete_yes:"))
    async def delete_confirm_callback(query: CallbackQuery):
        if not allowed(query):
            await query.answer()
            return
        _, track_id, page = query.data.split(":")
        row = delete_track(query.from_user.id, track_id)
        if not row:
            await query.answer("Трек уже отсутствует", show_alert=True)
            return
        await show_library(query, query.from_user.id, int(page))
        await query.answer("Трек удалён")

    @dp.callback_query(F.data == "clear")
    async def clear_callback(query: CallbackQuery):
        if not allowed(query):
            await query.answer()
            return
        clear_selected(query.from_user.id)
        await show_library(query, query.from_user.id)
        await query.answer("Выбор очищен")

    @dp.callback_query(F.data == "export")
    async def export_callback(query: CallbackQuery):
        if not allowed(query):
            await query.answer()
            return
        await query.answer("Готовлю ZIP…")
        await send_export(query.message, query.from_user.id, bot)

    try:
        await dp.start_polling(bot)
    finally:
        await web_runner.cleanup()


async def send_export(message: Message, user_id: int, bot: Bot):
    selected = get_selected_ids(user_id)
    if not selected:
        await message.answer("Сначала выбери треки в разделе «Моя библиотека».")
        return
    zip_path, count = await build_package(user_id, selected)
    if not zip_path:
        await message.answer("Не удалось собрать архив: выбранные аудиофайлы не найдены.")
        return
    try:
        if zip_path.stat().st_size > 49 * 1024 * 1024:
            await message.answer("Архив получился больше 49 МБ — Telegram не сможет отправить его одним файлом. Уменьши выбор и собери ZIP частями.")
            return
        from aiogram.types import FSInputFile
        await message.answer_document(
            FSInputFile(zip_path, filename=zip_path.name),
            caption=f"ZIP для MiMusic готов. Треков: {count}. Открой архив на iPhone через MiMusic → Настройки → Импорт из MiMusic Bot.",
        )
        clear_selected_ids(user_id, selected)
    finally:
        zip_path.unlink(missing_ok=True)


if __name__ == "__main__":
    asyncio.run(main())
