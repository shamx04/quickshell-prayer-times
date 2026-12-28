#!/usr/bin/env python3
"""Prayer times, for the prayer window, Waybar and the terminal.

Bar (minutes:seconds): "+12:05" = the current prayer started 12 min 5 s ago,
"-22:41" = it ends in 22 min 41 s, no sign = time until Dhuhr (after sunrise).

Calculated locally from the sun's position (no network). Location, method and the
other settings are changed in the prayer window (gear icon) and kept in
~/.local/share/prayer/settings.json.
Usage: prayer_times.py              Waybar JSON, once
       prayer_times.py --watch      Waybar JSON, every second
       prayer_times.py --data       all prayers with start and end, for the prayer window
       prayer_times.py --panel      today's times as JSON, for your own widgets
       prayer_times.py YYYY-MM-DD   print that day's times
"""
import json
import os
import sys
import time as clock
from datetime import date, datetime, time, timedelta, timezone
from functools import lru_cache
from math import acos, asin, atan, atan2, cos, degrees, floor, radians, sin, tan

SETTINGS = os.path.join(os.environ.get("PRAYER_DIR") or os.path.expanduser("~/.local/share/prayer"), "settings.json")
ENDING_MINUTES = 30         # switch from plus to minus this long before the end
# Fajr angle, Isha angle, or minutes after Maghrib for Isha
METHODS = {
    "karachi": (18, 18, 0),       # University of Islamic Sciences, Karachi
    "mwl": (18, 17, 0),           # Muslim World League
    "isna": (15, 15, 0),          # Islamic Society of North America
    "egypt": (19.5, 17.5, 0),     # Egyptian General Authority of Survey
    "makkah": (18.5, 0, 90),      # Umm al-Qura
}


def configure():
    """Read the settings; anything missing keeps its default."""
    global LAT, LON, FAJR_ANGLE, ISHA_ANGLE, ISHA_AFTER, ASR_SHADOW, TIME_FORMAT, ADJUST, SETUP
    try:
        with open(SETTINGS) as f:
            s = json.load(f)
        SETUP = False
    except (OSError, ValueError):
        s, SETUP = {}, True                      # no city chosen yet
    LAT, LON = float(s.get("lat", 21.4225)), float(s.get("lon", 39.8262))    # Makkah
    FAJR_ANGLE, ISHA_ANGLE, ISHA_AFTER = METHODS.get(s.get("method"), METHODS["makkah"])
    ASR_SHADOW = 2 if s.get("asr") == 2 else 1       # 2 = Hanafi, 1 = the other schools
    TIME_FORMAT = "%H:%M" if s.get("h24") else "%-I:%M %p"
    ADJUST = {k: int(v) for k, v in (s.get("adjust") or {}).items()}         # minutes, to match a mosque
    times.cache_clear()


def settings_stamp():
    try:
        return os.stat(SETTINGS).st_mtime_ns
    except OSError:
        return 0


def sun(day, utc_hours):
    """Sun declination (degrees) and equation of time (hours)."""
    d = day.toordinal() - date(2000, 1, 1).toordinal() - 0.5 + utc_hours / 24
    g = radians((357.529 + 0.98560028 * d) % 360)
    q = (280.459 + 0.98564736 * d) % 360
    lam = radians(q + 1.915 * sin(g) + 0.020 * sin(2 * g))
    e = radians(23.439 - 0.00000036 * d)
    ra = degrees(atan2(cos(e) * sin(lam), cos(lam))) % 360
    eqt = (q - ra + 180) % 360 - 180
    return degrees(asin(sin(e) * sin(lam))), eqt / 15


@lru_cache(maxsize=8)
def times(day):
    """Prayer times for a day, as local datetimes rounded to the minute."""
    lat = radians(LAT)

    def hour(altitude, side, guess):
        """UTC hour when the sun is at that altitude, or None if it never gets there that day."""
        t = guess - LON / 15
        for _ in range(3):
            dec, eqt = sun(day, t)
            t = 12 - LON / 15 - eqt
            if side:
                alt = radians(altitude(dec))
                dec = radians(dec)
                h = (sin(alt) - sin(lat) * sin(dec)) / (cos(lat) * cos(dec))
                if abs(h) > 1:
                    return None
                t += side * degrees(acos(h)) / 15
        return t

    def asr(dec):
        return degrees(atan(1 / (ASR_SHADOW + tan(abs(lat - radians(dec))))))

    sunrise = hour(lambda _: -0.833, -1, 6)
    sunset = hour(lambda _: -0.833, 1, 18)
    noon = hour(None, 0, 12)
    if sunrise is None or sunset is None:        # polar day or night: fall back to a 12-hour day
        sunrise, sunset = noon - 6, noon + 6
    night = 24 - (sunset - sunrise)
    # far north or south in summer the sky never gets dark enough: use a share of the night instead
    fajr = hour(lambda _: -FAJR_ANGLE, -1, 5)
    if fajr is None:
        fajr = sunrise - night * FAJR_ANGLE / 60
    if ISHA_AFTER:
        isha = sunset + ISHA_AFTER / 60
    else:
        isha = hour(lambda _: -ISHA_ANGLE, 1, 19)
        if isha is None:
            isha = sunset + night * ISHA_ANGLE / 60
    afternoon = hour(asr, 1, 15)
    if afternoon is None:
        afternoon = (noon + sunset) / 2

    midnight = datetime.combine(day, time(), timezone.utc)
    hours = {"Fajr": fajr, "Sunrise": sunrise, "Dhuhr": noon, "Asr": afternoon, "Maghrib": sunset, "Isha": isha}
    return {n: (midnight + timedelta(minutes=floor(h * 60 + 0.5) + ADJUST.get(n, 0))).astimezone() for n, h in hours.items()}


def span(minutes):
    return f"{minutes // 60}h {minutes % 60:02d}m" if minutes >= 60 else f"{minutes}m"


def current(now):
    """(name, start, end) of the prayer whose time it is, or None (sunrise to Dhuhr)."""
    today = times(now.date())
    yesterday = times(now.date() - timedelta(days=1))
    tomorrow = times(now.date() + timedelta(days=1))
    periods = [
        ("Isha", yesterday["Isha"], today["Fajr"]),
        ("Fajr", today["Fajr"], today["Sunrise"]),
        ("Dhuhr", today["Dhuhr"], today["Asr"]),
        ("Asr", today["Asr"], today["Maghrib"]),
        ("Maghrib", today["Maghrib"], today["Isha"]),
        ("Isha", today["Isha"], tomorrow["Fajr"]),
    ]
    return next((p for p in periods if p[1] <= now < p[2]), None)


def clockspan(delta):
    seconds = max(0, int(delta.total_seconds()))
    return f"{seconds // 60}:{seconds % 60:02d}"


def status(now):
    """(state, name, bar text, heading) for a moment."""
    active = current(now)
    if not active:  # between sunrise and Dhuhr no prayer is running
        left = times(now.date())["Dhuhr"] - now
        return "waiting", "", clockspan(left), f"Dhuhr in {span(int(left.total_seconds() // 60) + 1)}"
    name, start, end = active
    left = end - now
    heading = f"{name} ends in {span(int(left.total_seconds() // 60) + 1)}"
    if left <= timedelta(minutes=ENDING_MINUTES):
        return "ending", name, "-" + clockspan(left), heading
    return "started", name, "+" + clockspan(now - start), heading


def bar(now):
    if SETUP:
        return json.dumps({"text": "Prayer", "class": "setup", "tooltip": "Click to choose your city"})
    state, name, text, heading = status(now)
    rows = []
    for n, t in times(now.date()).items():
        row = f"{n:<8} {t.strftime(TIME_FORMAT):>8}"
        rows.append(f"<b>{row}</b>" if n == name else row)
    return json.dumps({"text": text, "class": state, "tooltip": heading + "\n\n" + "\n".join(rows)})


def schedule(day):
    """Every prayer from Fajr of this day to the next Fajr, with start and end."""
    t, after = times(day), times(day + timedelta(days=1))
    fajr = after["Fajr"]
    minutes = lambda n: timedelta(minutes=n)
    quarter = t["Fajr"] + (t["Maghrib"] - t["Fajr"]) / 4      # a quarter of the fasting day
    last_third = fajr - (fajr - t["Maghrib"]) / 3             # last third of the night
    ishraq = t["Sunrise"] + minutes(15)
    duha = max(quarter, ishraq + minutes(15))
    items = [
        ("Fajr", "fard", t["Fajr"], t["Sunrise"]),
        ("Dhuhr", "fard", t["Dhuhr"], t["Asr"]),
        ("Asr", "fard", t["Asr"], t["Maghrib"]),
        ("Maghrib", "fard", t["Maghrib"], t["Isha"]),
        ("Isha", "fard", t["Isha"], fajr),
        ("Ishraq", "nafl", ishraq, duha),
        ("Duha", "nafl", duha, t["Dhuhr"] - minutes(10)),
        ("Awwabin", "nafl", t["Maghrib"], t["Isha"]),
        ("Tahajjud", "nafl", last_third, fajr),
    ]
    return [
        {"id": f"{day}/{n}", "name": n, "kind": k,
         "start": int(a.timestamp()) // 60 * 60000, "end": int(b.timestamp()) // 60 * 60000}
        for n, k, a, b in items
    ]


def main():
    arg = sys.argv[1] if len(sys.argv) > 1 else ""
    now = datetime.now().astimezone()
    configure()
    if arg == "--watch":
        stamp = settings_stamp()
        while True:
            if settings_stamp() != stamp:        # changed in the prayer window
                stamp = settings_stamp()
                configure()
            print(bar(datetime.now().astimezone()), flush=True)
            clock.sleep(1 - clock.time() % 1)
    elif arg == "--data":
        print(json.dumps([schedule(now.date() + timedelta(days=d)) for d in (-1, 0, 1)]))
    elif arg == "--panel":
        state, name, _, _ = status(now)
        print(json.dumps([
            {"name": n, "time": t.strftime(TIME_FORMAT), "state": state if n == name else ""}
            for n, t in times(now.date()).items()
        ]))
    elif arg:
        for name, t in times(date.fromisoformat(arg)).items():
            print(f"{name:<8} {t.strftime(TIME_FORMAT)}")
    else:
        print(bar(now))


if __name__ == "__main__":
    main()
