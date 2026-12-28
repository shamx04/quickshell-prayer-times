# Prayer times for Quickshell

Prayer times, reminders and the azaan for Wayland desktops, built with [Quickshell](https://quickshell.org).
The sky behind the window is the real sky of the current prayer, and moves with the time.

![The window during Maghrib](docs/maghrib.webp)

| Fajr | Dhuhr | Asr | Isha |
|---|---|---|---|
| ![Fajr](docs/fajr.webp) | ![Dhuhr](docs/dhuhr.webp) | ![Asr](docs/asr.webp) | ![Isha](docs/isha.webp) |

## What it does

- **All the times.** The five prayers, plus Ishraq, Duha, Awwabin and Tahajjud. They are calculated on your computer from the sun's position, so it works offline.
- **A reminder when a prayer starts**, silent or with the azaan and its soundwave.
- **A reminder before it ends**, which stays until you say you have prayed. You can snooze it.
- **Polite sound.** Other sound pauses for the azaan. If you are on a call, the azaan stays silent.
- **A Waybar module.** `+12:05` means the current prayer started 12 minutes ago, `-22:41` that it ends in 22.
- **Settings in the window.** City, calculation method, Asr school, minutes to match your mosque, azaan volume, 12 or 24-hour clock.

| Reminder | Settings |
|---|---|
| ![The start reminder](docs/reminder.webp) | ![Settings](docs/settings.webp) |

## Install

On Arch:

```bash
sudo pacman -S --needed quickshell python mpv ffmpeg pipewire wireplumber playerctl inter-font ttf-jetbrains-mono-nerd
```

```bash
git clone https://github.com/shamx04/quickshell-prayer-times && cd quickshell-prayer-times && ./install.sh
```

Then run `prayer` and type your city. There are no reminders until you have chosen one.

It needs a compositor with layer-shell support. It is used daily on Hyprland. Sway, niri and others should work but have not been tested.

### The azaan

No recording is included, because recordings belong to whoever made them. Put your own here:

```
~/.local/share/prayer/azaan.mp3
~/.local/share/prayer/azaan-fajr.mp3    (optional, for Fajr only)
```

Any format mpv can play will do.

## Set it up

**Start it with your desktop, and open it with a key.** For Hyprland's Lua config:

```lua
hl.on("hyprland.start", function() hl.exec_cmd("~/.local/bin/prayer start") end)
hl.bind("ALT + P", hl.dsp.exec_cmd("~/.local/bin/prayer toggle"))
```

[extras/hyprland.lua](extras/hyprland.lua) has this and the blur behind the window. On other compositors, run the same two commands from their autostart and key settings.

**Waybar:** add `custom/prayer` to your modules, then copy [extras/waybar.jsonc](extras/waybar.jsonc) and [extras/waybar.css](extras/waybar.css).

**Terminal:**

```bash
prayer times
```

**Quran:** with [quickshell-quran](https://github.com/shamx04/quickshell-quran) installed, a button in the window opens it full screen.

## Accuracy

Times are tested against [Aladhan](https://aladhan.com/prayer-times-api), an independent calculation, for Makkah, London and Istanbul in three seasons. All are within 2 minutes.

Things to know:

- Mosques often add a few minutes. Use − and + in the settings to match yours.
- With the Makkah method, Isha is always 90 minutes after Maghrib. The official calendar uses 120 in Ramadan.
- Where the sky never gets fully dark in summer, Fajr and Isha use a share of the night (the angle-based rule).
- Times are shown in your computer's time zone.

## Privacy

There is no account and no tracking. The only thing ever sent is the city name you type, to [Open-Meteo](https://open-meteo.com), to find its coordinates.

## Files

| | |
|---|---|
| `shell/shell.qml` | the window and reminders |
| `shell/prayer_times.py` | the calculation, Waybar and terminal output |
| `shell/azaan.py` | plays the azaan, pauses other sound, detects calls |
| `shell/sky.frag` | the skies |
| `~/.local/share/prayer/` | your settings, reminders and azaan |

Remove it with `./install.sh --uninstall`. Your settings stay.

## Contributing

Corrections to times are especially welcome. See [CONTRIBUTING.md](CONTRIBUTING.md).

## Licence

[MIT](LICENSE)
