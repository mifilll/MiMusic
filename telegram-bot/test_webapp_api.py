import hashlib
import hmac
import json
import os
import tempfile
import time
import unittest
from urllib.parse import urlencode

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


if __name__ == "__main__":
    unittest.main()
