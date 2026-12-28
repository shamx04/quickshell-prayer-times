#!/usr/bin/env python3
"""Plays the azaan for the prayer window, and keeps it polite.

  azaan.py play FILE [--loop] [--keep]
                               play it. Other sound is paused (unless --keep); on a call it stays silent.
  azaan.py wave FILE           the loudness of the recording as JSON (cached), for the soundwave
  azaan.py heal                unmute apps that closed while they were muted

Prints "playing" or "call" as things change. Stop it with SIGTERM.
"On a call" means an app is using the microphone right now.
Media players are paused (and stay paused). Sound that can't be paused is muted, then unmuted afterwards.
"""
import array
import ctypes
import json
import os
import signal
import subprocess
import sys
import time

DIR = os.environ.get("PRAYER_DIR") or os.path.expanduser("~/.local/share/prayer")
MUTED = f"{DIR}/muted.json"          # app names still to be unmuted
NAME = os.environ.get("AZAAN_NAME", "prayer-azaan")
STEP = 0.12                          # seconds per bar of the soundwave


def run(*cmd):
    try:
        return subprocess.run(cmd, capture_output=True, text=True, timeout=4).stdout
    except (OSError, subprocess.TimeoutExpired):
        return ""


def streams(kind):
    """Running audio streams: {id: (name, muted, props)}. kind: Input (recording) or Output (playing)."""
    try:
        objects = json.loads(run("pw-dump") or "[]")
    except json.JSONDecodeError:
        return {}
    found = {}
    for o in objects:
        info = o.get("info") or {}
        p = info.get("props") or {}
        if p.get("media.class") == f"Stream/{kind}/Audio" and info.get("state") == "running":
            vol = next((x for x in (info.get("params") or {}).get("Props", []) if "mute" in x), {})
            found[o["id"]] = (p.get("application.name") or p.get("node.name") or "", vol.get("mute", False), p)
    return found


def on_call():
    yes = (True, "true")
    return any(
        name != "cava" and p.get("stream.capture.sink") not in yes and p.get("stream.monitor") not in yes
        for name, _, p in streams("Input").values()
    )


def load_muted():
    try:
        with open(MUTED) as f:
            return json.load(f)
    except (OSError, ValueError):
        return []


def save_muted(names):
    if names:
        with open(MUTED, "w") as f:
            json.dump(sorted(set(names)), f)
    elif os.path.exists(MUTED):
        os.remove(MUTED)


def heal():
    """Unmute what we muted. Apps that are gone stay on the list until they play again."""
    names = load_muted()
    if not names:
        return
    for i, (name, muted, _) in streams("Output").items():
        if name in names:
            if muted:
                run("wpctl", "set-mute", str(i), "0")
            names = [n for n in names if n != name]
    save_muted(names)


def quiet(seen):
    """Pause players, then mute whatever has kept playing since the last look."""
    for line in run("playerctl", "-a", "status", "-f", "{{playerInstance}} {{status}}").splitlines():
        player, _, state = line.rpartition(" ")
        if state == "Playing":
            run("playerctl", "-p", player, "pause")
    now = {i: s for i, s in streams("Output").items() if s[0] != NAME and not s[1]}
    stubborn = [i for i in now if i in seen]
    if stubborn:
        save_muted(load_muted() + [now[i][0] for i in stubborn])      # written first, so a crash can't leave an app muted
        for i in stubborn:
            run("wpctl", "set-mute", str(i), "1")
    return set(now) - set(stubborn)


def play(path, loop, keep):
    libc = ctypes.CDLL(None)

    def die_with_parent():
        libc.prctl(1, signal.SIGKILL)

    def stop(*_):
        raise SystemExit

    signal.signal(signal.SIGTERM, stop)
    signal.pthread_sigmask(signal.SIG_UNBLOCK, {signal.SIGTERM})
    libc.prctl(1, signal.SIGTERM)        # if the prayer window goes away, stop and tidy up too
    player, said, seen = None, "", set()

    def say(word):
        nonlocal said
        if word != said:
            print(word, flush=True)
            said = word

    try:
        while True:
            if on_call():
                say("call")
                if player:
                    player.kill()
                    player.wait()
                    player = None
                    heal()
                if not loop:
                    return
            else:
                if not player:
                    seen = set() if keep else quiet(set())
                    player = subprocess.Popen(
                        ["mpv", "--no-config", "--load-scripts=no", f"--audio-client-name={NAME}", "--no-video", "--really-quiet",
                         "--no-input-terminal", "--loop-file=" + ("inf" if loop else "no"), "--", path],
                        stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, preexec_fn=die_with_parent)
                    say("playing")
                else:
                    seen = set() if keep else quiet(seen)
            if player:
                try:
                    player.wait(1)
                    return
                except subprocess.TimeoutExpired:
                    pass
            else:
                time.sleep(2)
    finally:
        if player and player.poll() is None:
            player.kill()
        heal()


def wave(path):
    cache = f"{DIR}/{os.path.basename(path)}.wave.json"
    stamp = os.path.getmtime(path)
    try:
        with open(cache) as f:
            old = json.load(f)
        if old["stamp"] == stamp:
            print(json.dumps(old))
            return
    except (OSError, ValueError, KeyError):
        pass
    rate = 4000
    pcm = subprocess.run(["ffmpeg", "-v", "error", "-i", path, "-vn", "-ac", "1", "-ar", str(rate), "-f", "s16le", "-"], capture_output=True).stdout
    samples = array.array("h", pcm[: len(pcm) // 2 * 2])
    size = int(rate * STEP)
    level = [(sum(x * x for x in samples[i:i + size]) / size) ** 0.5 for i in range(0, len(samples), size)]
    top = sorted(level)[int(len(level) * 0.98)] if level else 1
    bars = [round(min(1, v / (top or 1)) ** 1.4, 3) for v in level]
    out = {"stamp": stamp, "step": STEP, "seconds": round(len(samples) / rate, 2), "bars": bars}
    with open(cache, "w") as f:
        json.dump(out, f)
    print(json.dumps(out))


if __name__ == "__main__":
    mode = sys.argv[1] if len(sys.argv) > 1 else ""
    if mode == "play":
        play(sys.argv[2], "--loop" in sys.argv, "--keep" in sys.argv)
    elif mode == "wave":
        wave(sys.argv[2])
    elif mode == "heal":
        heal()
    else:
        sys.exit(__doc__)
