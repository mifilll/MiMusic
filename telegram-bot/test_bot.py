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

    def test_selection_persists_in_database_and_is_user_scoped(self):
        track_id, _ = self.add_fixture_track(user_id=10001)
        other_track_id, _ = self.add_fixture_track(user_id=20002)

        self.assertTrue(bot.toggle_selected(10001, track_id))
        self.assertEqual(bot.get_selected_ids(10001), {track_id})
        self.assertEqual(bot.get_selected_ids(20002), set())

        # A fresh SQLite connection sees the same persisted selection.
        with bot.db() as con:
            persisted = con.execute(
                "SELECT track_id FROM selected_tracks WHERE user_id=?", (10001,)
            ).fetchall()
        self.assertEqual({row["track_id"] for row in persisted}, {track_id})

        self.assertTrue(bot.toggle_selected(20002, other_track_id))
        self.assertEqual(bot.get_selected_ids(20002), {other_track_id})
        bot.clear_selected(10001)
        self.assertEqual(bot.get_selected_ids(10001), set())
        self.assertEqual(bot.get_selected_ids(20002), {other_track_id})

    def test_export_clears_only_the_selection_snapshot(self):
        first_id, _ = self.add_fixture_track(user_id=10001)
        second_id, _ = self.add_fixture_track(user_id=10001)
        later_id, _ = self.add_fixture_track(user_id=10001)

        bot.toggle_selected(10001, first_id)
        bot.toggle_selected(10001, second_id)
        exported_selection = bot.get_selected_ids(10001)

        # Simulate the user selecting another track while Telegram uploads the ZIP.
        bot.toggle_selected(10001, later_id)
        bot.clear_selected_ids(10001, exported_selection)

        self.assertEqual(bot.get_selected_ids(10001), {later_id})

    def test_library_stats_are_scoped_to_user(self):
        self.add_fixture_track(user_id=10001)
        self.add_fixture_track(user_id=10001)
        self.add_fixture_track(user_id=20002)
        own = bot.get_library_stats(10001)
        other = bot.get_library_stats(20002)
        self.assertEqual(own["track_count"], 2)
        self.assertEqual(own["artist_count"], 1)
        self.assertEqual(other["track_count"], 1)

    def test_search_matches_title_artist_and_album_and_escapes_wildcards(self):
        track_id, _ = self.add_fixture_track()
        self.assertEqual([row["id"] for row in bot.search_tracks(10001, "Тестовый артист")], [track_id])
        self.assertEqual([row["id"] for row in bot.search_tracks(10001, "альбом")], [track_id])
        self.assertEqual(bot.search_tracks(10001, "%"), [])
        self.assertEqual(bot.search_tracks(20002, "Тестовый"), [])

    def test_delete_track_removes_only_owned_media_and_selection(self):
        track_id, _ = self.add_fixture_track(user_id=10001, artwork=True)
        row = bot.get_track(10001, track_id)
        audio_path = bot.AUDIO_DIR / row["audio_filename"]
        artwork_path = bot.ART_DIR / row["artwork_filename"]
        bot.toggle_selected(10001, track_id)

        deleted = bot.delete_track(10001, track_id)

        self.assertIsNotNone(deleted)
        self.assertFalse(audio_path.exists())
        self.assertFalse(artwork_path.exists())
        self.assertIsNone(bot.get_track(10001, track_id))
        self.assertEqual(bot.get_selected_ids(10001), set())
        self.assertIsNone(bot.delete_track(20002, track_id))

    def test_selected_rows_cascade_when_track_is_deleted(self):
        track_id, _ = self.add_fixture_track()
        bot.toggle_selected(10001, track_id)
        with bot.db() as con:
            con.execute("DELETE FROM tracks WHERE id=?", (track_id,))
        self.assertEqual(bot.get_selected_ids(10001), set())

    def test_same_audio_hash_is_duplicate_only_within_one_user(self):
        track_id, _ = self.add_fixture_track(user_id=10001)
        row = bot.get_track(10001, track_id)
        digest = "a" * 64
        with bot.db() as con:
            con.execute("UPDATE tracks SET content_hash=? WHERE id=?", (digest, track_id))

        self.assertEqual(bot.find_duplicate_track(10001, digest)["id"], track_id)
        self.assertIsNone(bot.find_duplicate_track(20002, digest))

        other_track_id, _ = self.add_fixture_track(user_id=20002)
        with bot.db() as con:
            con.execute("UPDATE tracks SET content_hash=? WHERE id=?", (digest, other_track_id))
        self.assertEqual(bot.find_duplicate_track(20002, digest)["id"], other_track_id)


if __name__ == "__main__":
    unittest.main()
