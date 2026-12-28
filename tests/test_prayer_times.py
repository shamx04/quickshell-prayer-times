"""Run with: python3 -m unittest discover tests"""
import json
import os
import sys
import tempfile
import unittest
from datetime import date, datetime, timedelta, timezone

sys.path.insert(0, os.path.join(os.path.dirname(__file__), "..", "shell"))
import prayer_times as pt  # noqa: E402

NAMES = ("Fajr", "Sunrise", "Dhuhr", "Asr", "Maghrib", "Isha")
# UTC times from api.aladhan.com, an independent calculation
REFERENCE = [
    ({"lat": 21.4225, "lon": 39.8262, "method": "makkah", "asr": 1}, {
        "2026-03-15": "02:14 03:30 09:30 12:53 15:30 17:30",
        "2026-06-21": "01:11 02:39 09:22 12:42 16:06 17:36",
        "2026-12-21": "02:32 03:54 09:19 12:23 14:44 16:14"}),
    ({"lat": 51.5074, "lon": -0.1278, "method": "mwl", "asr": 1}, {
        "2026-03-15": "04:23 06:15 12:09 15:19 18:05 19:51",
        "2026-06-21": "01:31 03:43 12:02 16:25 20:22 22:27",
        "2026-12-21": "05:59 08:04 11:59 13:38 15:53 17:51"}),
    ({"lat": 41.0082, "lon": 28.9784, "method": "mwl", "asr": 2}, {
        "2026-03-15": "02:45 04:16 10:13 14:24 16:11 17:37",
        "2026-06-21": "00:24 02:32 10:06 15:21 17:40 19:38",
        "2026-12-21": "03:46 05:25 10:02 12:58 14:39 16:13"}),
]


class Times(unittest.TestCase):
    def setUp(self):
        self.folder = tempfile.TemporaryDirectory()
        self.addCleanup(self.folder.cleanup)
        pt.SETTINGS = os.path.join(self.folder.name, "settings.json")

    def use(self, **settings):
        with open(pt.SETTINGS, "w") as f:
            json.dump(settings, f)
        pt.configure()

    def test_against_an_independent_calculation(self):
        for settings, days in REFERENCE:
            self.use(**settings)
            for day, expected in days.items():
                got = pt.times(date.fromisoformat(day))
                for name, clock in zip(NAMES, expected.split()):
                    if day == "2026-03-15" and settings["method"] == "makkah" and name == "Isha":
                        continue            # Ramadan: Umm al-Qura uses 120 minutes, this program always 90
                    with self.subTest(day=day, lat=settings["lat"], prayer=name):
                        at = datetime.fromisoformat(f"{day}T{clock}+00:00")
                        self.assertLessEqual(abs(got[name] - at), timedelta(minutes=2))

    def test_always_in_order(self):
        for lat in (-60, -34, 0, 21, 45, 60):
            self.use(lat=lat, lon=0, method="mwl")
            for n in range(0, 366, 5):
                t = list(pt.times(date(2026, 1, 1) + timedelta(days=n)).values())
                self.assertEqual(t, sorted(t), f"latitude {lat}, day {n}")

    def test_polar_day_and_night_still_give_times(self):
        self.use(lat=69.65, lon=18.96, method="mwl")
        for day in (date(2026, 6, 21), date(2026, 12, 21)):
            self.assertEqual(len(pt.times(day)), 6)

    def test_minutes_to_match_a_mosque(self):
        self.use(lat=51.5, lon=0, method="mwl")
        before = pt.times(date(2026, 3, 15))["Asr"]
        self.use(lat=51.5, lon=0, method="mwl", adjust={"Asr": 7})
        self.assertEqual(pt.times(date(2026, 3, 15))["Asr"] - before, timedelta(minutes=7))

    def test_bar_counts_up_then_down(self):
        self.use(lat=51.5, lon=0, method="mwl")
        t = pt.times(date(2026, 3, 15))
        self.assertEqual(pt.status(t["Asr"] + timedelta(minutes=12, seconds=5))[2], "+12:05")
        self.assertEqual(pt.status(t["Maghrib"] - timedelta(minutes=22, seconds=41))[2], "-22:41")
        self.assertEqual(pt.status(t["Dhuhr"] - timedelta(minutes=5))[0], "waiting")

    def test_asks_for_a_city_first(self):
        pt.configure()
        self.assertEqual(json.loads(pt.bar(datetime.now(timezone.utc).astimezone()))["class"], "setup")

    def test_voluntary_prayers_never_overlap_the_next_day(self):
        self.use(lat=21.4, lon=39.8, method="makkah")
        for p in pt.schedule(date(2026, 3, 15)):
            self.assertLess(p["start"], p["end"], p["name"])


if __name__ == "__main__":
    unittest.main()
