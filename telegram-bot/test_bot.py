import asyncio
import json
import os
import tempfile
import unittest
import uuid
from pathlib import Path
from types import SimpleNamespace
from zipfile import ZIP_STORED, ZipFile

# bot.py validates its runtime configuration at import time. These values are
# test-only and never used by the GitHub Actions workflow to contact Telegram.
os.environ.setdefault("BOT_TOKEN", "unit-test-token")
os.environ.setdefault("ALLOWED_TELEGRAM_USER_IDS", "10001")
os.environ.setdefault("DATA_DIR", tempfile.mkdtemp(prefix="mimusic-bot-tests-"))

import bot  # noqa: E402


class PackageContractTests(unittest.TestCase):
    def test_access_is_limited_to_allowlisted_private_chats(self):
        private_message = SimpleNamespace(
            from_user=SimpleNamespace(id=10001),
            chat=SimpleNamespace(type="private"),
        )
        group_message = SimpleNamespace(
            from_user=SimpleNamespace(id=10001),
            chat=SimpleNamespace(type="group"),
        )
        unauthorized_message = SimpleNamespace(
            from_user=SimpleNamespace(id=99999),
            chat=SimpleNamespace(type="private"),
        )
        self.assertTrue(bot.allowed(private_message))
        self.assertFalse(bot.allowed(group_message))
        self.assertFalse(bot.allowed(unauthorized_message))

    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(prefix="mimusic-package-")
        root = Path(self.temp.name)
        bot.DATA_DIR = root
        bot.AUDIO_DIR = root / "audio"
        bot.ART_DIR = root / "artwork"
        bot.DB_PATH = root / "library.sqlite3"
        bot.AUDIO_DIR.mkdir()
        bot.ART_DIR.mkdir()
        bot.init_db()

    def tearDown(self):
        self.temp.cleanup()

    def add_fixture_track(self, user_id=10001, *, audio_exists=True, artwork=True):
        track_id = str(uuid.uuid4())
        audio_name = f"{track_id}.mp3"
        audio_path = bot.AUDIO_DIR / audio_name
        if audio_exists:
            audio_path.write_bytes(b"ID3-test-audio-payload")
        artwork_name = f"{track_id}.jpg" if artwork else None
        if artwork_name:
            (bot.ART_DIR / artwork_name).write_bytes(b"fake-jpeg-payload")
        added_at = 1_800_000_000.0
        bot.add_track(user_id, (
            track_id, user_id, "Тестовый трек", "Тестовый артист", "Тестовый альбом",
            123.5, str(audio_path), audio_name, artwork_name, added_at
        ))
        return track_id, added_at

    def test_builds_native_compatible_stored_zip(self):
        track_id, added_at = self.add_fixture_track()
        archive_path, count = asyncio.run(bot.build_package(10001, {track_id}))

        self.assertEqual(count, 1)
        self.assertIsNotNone(archive_path)
        with ZipFile(archive_path) as archive:
            self.assertIsNone(archive.testzip())
            self.assertTrue(all(item.compress_type == ZIP_STORED for item in archive.infolist()))
            names = set(archive.namelist())
            self.assertTrue({
                "metadata/package.json",
                "metadata/library.json",
                "metadata/playlists.json",
                "metadata/recent.json",
                "metadata/artists.json",
                f"Audio/{track_id}.mp3",
                f"Artwork/{track_id}.jpg",
            }.issubset(names))

            marker = json.loads(archive.read("metadata/package.json"))
            self.assertEqual(marker["format"], "mimusic-package")
            self.assertEqual(marker["version"], 1)

            tracks = json.loads(archive.read("metadata/library.json"))
            self.assertEqual(len(tracks), 1)
            track = tracks[0]
            self.assertEqual(track["id"], track_id)
            self.assertEqual(track["fileName"], f"{track_id}.mp3")
            self.assertEqual(track["artworkFileName"], f"{track_id}.jpg")
            self.assertAlmostEqual(track["dateAdded"], added_at - 978307200)
            self.assertEqual(json.loads(archive.read("metadata/playlists.json")), [])
            self.assertEqual(json.loads(archive.read("metadata/recent.json")), [])
            self.assertEqual(json.loads(archive.read("metadata/artists.json")), {})

        archive_path.unlink(missing_ok=True)

    def test_user_cannot_export_another_users_tracks(self):
        track_id, _ = self.add_fixture_track(user_id=20002)
        archive_path, count = asyncio.run(bot.build_package(10001, {track_id}))
        self.assertIsNone(archive_path)
        self.assertEqual(count, 0)

    def test_missing_audio_is_not_added_to_package(self):
        track_id, _ = self.add_fixture_track(audio_exists=False)
        archive_path, count = asyncio.run(bot.build_package(10001, {track_id}))
        self.assertIsNone(archive_path)
        self.assertEqual(count, 0)

    def test_empty_selection_returns_no_archive(self):
        archive_path, count = asyncio.run(bot.build_package(10001, set()))
        self.assertIsNone(archive_path)
        self.assertEqual(count, 0)


if __name__ == "__main__":
    unittest.main()
