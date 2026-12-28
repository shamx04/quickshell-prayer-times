# Contributing

Issues and pull requests are welcome.

**Wrong time?** Please include the city, date, calculation method, Asr school, the time you see, and the time you expect with its source.

**Changing the code**

Run the tests:

```bash
python3 -m unittest discover tests
```

Try the window without touching your own settings:

```bash
PRAYER_DIR=/tmp/prayer-test qs -p shell
```

```bash
qs -p shell ipc call prayer open
```

After editing `shell/sky.frag`, compile it (package `qt6-shadertools`):

```bash
/usr/lib/qt6/bin/qsb --qt6 -o shell/sky.frag.qsb shell/sky.frag
```

Keep it light: standard library Python, no new dependencies without a good reason.
