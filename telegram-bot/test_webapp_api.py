import hashlib
import hmac
import json
import os
import tempfile
import time
import unittest
import uuid
from urllib.parse import urlencode

from aiohttp.test_utils import TestClient, TestServer

os.environ.setdefault("BOT_TOKEN", "unit-test-token")
os.environ.setdefault("ALLOWED_TELEGRAM_USER_IDS", "10001")
os.environ.setdefault("DATA_DIR", tempfile.mkdtemp(prefix="mimusic-webapp-tests-"))

import webapp_api  # noqa: E402


def signed_init_data(user_id=10001, auth_date=None):
    values = {
        "auth_date": str(auth_date or int(time.time())),
        "query_id": "AAExample",
        "user": json.dumps({"id": user_id, "first_name": "Test"}, separators=(",", ":")),
    }
    check = "\n".join(f"{key}={value}" for key, value in sorted(values.items()))
    secret = hmac.new(b"WebAppData", webapp_api.TOKEN.encode(), hashlib.sha256).digest()
    values["hash"] = hmac.new(secret, check.encode(), hashlib.sha256).hexdigest()
    return urlencode(values)


class TelegramInitDataTests(unittest.TestCase):
    def test_valid_init_data_returns_telegram_user(self):
        result = webapp_api.validate_init_data(signed_init_data())
        self.assertEqual(result, {"id": 10001, "first_name": "Test"})

    def test_expired_init_data_is_rejected(self):
        expired = int(time.time()) - 90000
        self.assertIsNone(webapp_api.validate_init_data(signed_init_data(auth_date=expired)))

    def test_tampered_user_data_is_rejected(self):
        data = signed_init_data().replace("Test", "Attacker")
        self.assertIsNone(webapp_api.validate_init_data(data))

    def test_unknown_user_can_authenticate_but_is_not_admin(self):
        user = webapp_api.validate_init_data(signed_init_data(user_id=99999))
        self.assertEqual(user["id"], 99999)
        self.assertNotIn(user["id"], webapp_api.ADMIN_IDS)

    def test_future_auth_date_is_rejected(self):
        future = int(time.time()) + 600
        self.assertIsNone(webapp_api.validate_init_data(signed_init_data(auth_date=future)))

    def test_duplicate_init_data_fields_are_rejected(self):
        data = signed_init_data()
        self.assertIsNone(webapp_api.validate_init_data(data + "&auth_date=" + str(int(time.time()))))



class AdminCatalogDeletionTests(unittest.IsolatedAsyncioTestCase):
    async def asyncSetUp(self):
        webapp_api.init_catalog_db()
        self.client = TestClient(TestServer(webapp_api.create_app()))
        await self.client.start_server()
        with webapp_api.connect() as con:
            con.execute("DELETE FROM catalog_selections")
            con.execute("DELETE FROM catalog_tracks")
            con.execute("DELETE FROM catalog_artists")
        self.headers = {"X-Telegram-Init-Data": signed_init_data()}

    async def asyncTearDown(self):
        await self.client.close()

    def create_artist(self, image_filename=None):
        artist_id = str(uuid.uuid4())
        with webapp_api.connect() as con:
            con.execute(
                "INSERT INTO catalog_artists(id,name,bio,image_filename,created_at) VALUES(?,?,?,?,?)",
                (artist_id, "Test Artist " + artist_id[:8], "", image_filename, time.time()),
            )
        return artist_id

    def create_track(self, artist_id):
        track_id = str(uuid.uuid4())
        audio_filename = track_id + ".mp3"
        audio_path = webapp_api.CATALOG_AUDIO / audio_filename
        audio_path.write_bytes(b"test audio")
        digest = hashlib.sha256(b"test audio").hexdigest()
        with webapp_api.connect() as con:
            con.execute(
                """INSERT INTO catalog_tracks
                   (id,artist_id,title,album,duration,audio_filename,artwork_filename,published,created_at,content_hash)
                   VALUES(?,?,?,?,?,?,?,?,?,?)""",
                (track_id, artist_id, "Test Track", "", 1, audio_filename, None, 1, time.time(), digest),
            )
            con.execute(
                "INSERT INTO catalog_selections(telegram_user_id,track_id,selected_at) VALUES(?,?,?)",
                (10001, track_id, time.time()),
            )
        return track_id, audio_path

    async def test_delete_track_removes_media_and_user_selections(self):
        artist_id = self.create_artist()
        track_id, audio_path = self.create_track(artist_id)
        response = await self.client.delete(f"/api/admin/tracks/{track_id}", headers=self.headers)
        self.assertEqual(response.status, 200)
        self.assertFalse(audio_path.exists())
        with webapp_api.connect() as con:
            self.assertIsNone(con.execute("SELECT id FROM catalog_tracks WHERE id=?", (track_id,)).fetchone())
            self.assertIsNone(con.execute("SELECT track_id FROM catalog_selections WHERE track_id=?", (track_id,)).fetchone())

    async def test_artist_with_tracks_cannot_be_deleted(self):
        artist_id = self.create_artist()
        self.create_track(artist_id)
        response = await self.client.delete(f"/api/admin/artists/{artist_id}", headers=self.headers)
        self.assertEqual(response.status, 409)
        with webapp_api.connect() as con:
            self.assertIsNotNone(con.execute("SELECT id FROM catalog_artists WHERE id=?", (artist_id,)).fetchone())

    async def test_empty_artist_can_be_deleted_with_artwork(self):
        artist_id = str(uuid.uuid4())
        image_filename = artist_id + ".jpg"
        image_path = webapp_api.CATALOG_ART / image_filename
        image_path.write_bytes(b"test image")
        with webapp_api.connect() as con:
            con.execute(
                "INSERT INTO catalog_artists(id,name,bio,image_filename,created_at) VALUES(?,?,?,?,?)",
                (artist_id, "Empty Artist " + artist_id[:8], "", image_filename, time.time()),
            )
        response = await self.client.delete(f"/api/admin/artists/{artist_id}", headers=self.headers)
        self.assertEqual(response.status, 200)
        self.assertFalse(image_path.exists())


if __name__ == "__main__":
    unittest.main()
