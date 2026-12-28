// Prayer window and on-screen reminders.
// Times come from prayer_times.py --data, next to this file (it reads the settings below).
// Reminders and what you have prayed: ~/.local/share/prayer/state.json
// Location, method, volume...: ~/.local/share/prayer/settings.json (also read by prayer_times.py)
// Azaan: ~/.local/share/prayer/azaan.* and, if you want a different one for Fajr, azaan-fajr.*
// Open: prayer toggle

import QtQuick
import QtQuick.Effects
import Quickshell
import Quickshell.Io
import Quickshell.Services.Pipewire
import Quickshell.Wayland
import Quickshell.Widgets

ShellRoot {
    id: root
    readonly property string home: Quickshell.env("HOME")
    // PRAYER_DIR: use another folder for state and sounds (for testing)
    readonly property string dir: Quickshell.env("PRAYER_DIR") || home + "/.local/share/prayer"
    readonly property string font: "Inter"
    readonly property string iconFont: "JetBrainsMono Nerd Font"

    property bool open: false
    property double now: Date.now()
    property var days: []                 // [yesterday, today, tomorrow], each Fajr → next Fajr

    // ---------- colours: these defaults, or the wallpaper's when Wallust writes them for Waybar ----------
    QtObject {
        id: c
        property color bg: "#011627"
        property color text: "#d6deeb"
        property color accent: "#7fdbca"
        readonly property color blue: "#82AAFF"
        readonly property color red: "#EF5350"
        readonly property color muted: Qt.tint(text, Qt.rgba(bg.r, bg.g, bg.b, 0.45))
        readonly property color surf: Qt.tint(bg, Qt.rgba(text.r, text.g, text.b, 0.06))
        readonly property color hover: Qt.tint(bg, Qt.rgba(text.r, text.g, text.b, 0.12))
        readonly property color line: Qt.tint(bg, Qt.rgba(text.r, text.g, text.b, 0.14))
    }
    FileView {
        path: root.home + "/.config/waybar/wallust/colors-waybar.css"
        printErrors: false
        watchChanges: true
        onFileChanged: reload()
        onLoaded: {
            const t = text(), get = k => { const m = t.match(new RegExp("@define-color\\s+" + k + "\\s+(#[0-9a-fA-F]{6})")); return m ? m[1] : ""; };
            if (get("background")) c.bg = get("background");
            if (get("cursor")) c.text = get("cursor");
            if (get("color14")) c.accent = get("color14");
        }
    }

    // ---------- times ----------
    Process {
        id: dataProc
        command: [Quickshell.shellPath("prayer_times.py"), "--data"]
        running: true
        stdout: StdioCollector { onStreamFinished: { try { root.days = JSON.parse(text); root.syncPending(); root.tick(); } catch (e) { console.warn("prayer times:", e); } } }
    }
    Timer { interval: 600000; repeat: true; running: true; onTriggered: dataProc.running = true }
    Timer { interval: 1000; repeat: true; running: true; onTriggered: root.tick() }

    // the "prayer day" runs from Fajr to the next Fajr, so after midnight Isha and Tahajjud stay with last evening
    readonly property var day: days.find(d => now >= d[0].start && now < d[4].end) || days[1] || []
    readonly property var fard: day.filter(p => p.kind === "fard")
    readonly property var nafl: day.filter(p => p.kind === "nafl")
    readonly property var current: fard.find(p => now >= p.start && now < p.end) || null
    readonly property bool currentEnding: current !== null && current.end - now <= 30 * 60000

    function hm(ms) { return Qt.formatDateTime(new Date(ms), opt.h24 ? "HH:mm" : "h:mm AP"); }
    function ms(v) { const s = Math.max(0, Math.floor(v / 1000)); return Math.floor(s / 60) + ":" + String(s % 60).padStart(2, "0"); }

    // ---------- location, method, volume ----------
    property var opt: ({ city: "Makkah", lat: 21.4225, lon: 39.8262, zone: "Asia/Riyadh", method: "makkah", asr: 1, h24: false, adjust: {}, volume: 40, others: "pause" })
    property bool settingsOpen: false
    property bool setup: false            // no city chosen yet: open on the settings, and remind of nothing
    FileView {
        id: optFile
        path: root.dir + "/settings.json"
        blockLoading: true
        printErrors: false
        onSaved: { dataProc.running = false; dataProc.running = true; }      // the times follow
    }
    function setOpt(o) { setup = false; opt = Object.assign({}, opt, o); optSave.restart(); }
    Timer { id: optSave; interval: 150; onTriggered: optFile.setText(JSON.stringify(root.opt, null, 1)) }
    function adjust(name, by) {
        const a = Object.assign({}, opt.adjust), v = Math.max(-30, Math.min(30, (a[name] || 0) + by));
        if (v) a[name] = v; else delete a[name];
        setOpt({ adjust: a });
    }

    property string clockZone: ""
    Process {
        running: true
        command: ["sh", "-c", "readlink -f /etc/localtime | sed 's|.*/zoneinfo/||'"]
        stdout: StdioCollector { onStreamFinished: root.clockZone = text.trim() }
    }

    // city search (Open-Meteo). Only what you type is sent.
    property var places: []
    property string placeNote: ""
    property int searchId: 0
    function search(name) {
        const id = ++searchId;
        placeNote = ""; places = [];
        if (name.trim().length < 2) return;
        const x = new XMLHttpRequest();
        x.onreadystatechange = () => {
            if (x.readyState !== XMLHttpRequest.DONE || id !== root.searchId) return;
            try {
                if (x.status !== 200) throw 0;
                root.places = (JSON.parse(x.responseText).results || []).slice(0, 3);
                root.placeNote = root.places.length ? "" : "No place found";
            } catch (e) { root.placeNote = "Can't search right now. Are you online?"; }
        };
        x.open("GET", "https://geocoding-api.open-meteo.com/v1/search?count=3&name=" + encodeURIComponent(name.trim()));
        x.send();
    }

    // ---------- reminder settings and state ----------
    //  start / end: "off" | "silent" | "azaan"
    property var cfg: ({ start: "silent", end: "silent", lead: 30, snooze: 5, bells: { Fajr: true, Dhuhr: true, Asr: true, Maghrib: true, Isha: true } })
    property var prayed: ({})             // id -> when
    property var announced: ({})          // id -> when the start reminder was shown
    property var pending: ({})            // id -> { id, name, end, until }  (until: snoozed until)
    property bool ready: false

    FileView {
        id: store
        path: root.dir + "/state.json"
        blockLoading: true
        printErrors: false
    }
    Component.onCompleted: {
        Quickshell.execDetached(["mkdir", "-p", root.dir]);
        try {
            const s = JSON.parse(store.text());
            root.cfg = Object.assign({}, root.cfg, s.cfg);
            root.prayed = s.prayed || {}; root.announced = s.announced || {}; root.pending = s.pending || {};
        } catch (e) {}                    // first run: keep the defaults
        try { root.opt = Object.assign({}, root.opt, JSON.parse(optFile.text())); } catch (e) { root.setup = true; }
        root.ready = true;
        soundProc.running = true;
    }
    function keep(o, test) { const r = {}; for (const k in o) if (test(o[k])) r[k] = o[k]; return r; }
    function save() {
        const cut = Date.now() - 4 * 86400000;
        const recent = o => keep(o, v => v > cut);
        store.setText(JSON.stringify({ cfg: cfg, prayed: recent(prayed), announced: recent(announced), pending: pending }, null, 1));
    }
    function set(key, value) {
        const n = Object.assign({}, cfg); n[key] = value; cfg = n;
        if (key === "end" && value === "off") pending = {};
        save(); tick();
    }
    function toggleBell(name) {
        const b = Object.assign({}, cfg.bells); b[name] = !b[name];
        if (!b[name]) pending = keep(pending, p => p.name !== name);
        set("bells", b);
    }
    function setPrayed(id, yes) {
        const p = Object.assign({}, prayed);
        if (yes) p[id] = Date.now(); else delete p[id];
        prayed = p;
        if (yes) { const q = Object.assign({}, pending); delete q[id]; pending = q; }
        save(); tick();
    }
    // when the times change, waiting reminders move with them
    function syncPending() {
        const q = Object.assign({}, pending);
        for (const p of [].concat(...days)) if (q[p.id]) q[p.id] = Object.assign({}, q[p.id], { start: p.start, end: p.end });
        pending = q;
    }
    function snooze(id) {
        const q = Object.assign({}, pending);
        q[id] = Object.assign({}, q[id], { until: Date.now() + cfg.snooze * 60000 });
        pending = q; save(); tick();
    }

    // ---------- reminders ----------
    property var starting: null           // start reminder on screen
    property var ending: null             // end reminder on screen: stays until prayed or snoozed

    // the Quran button is shown when quickshell-quran is installed too
    property string quran: ""
    Process {
        running: true
        command: ["sh", "-c", 'PATH="$HOME/.local/bin:$PATH" command -v quran']
        stdout: StdioCollector { onStreamFinished: root.quran = text.trim() }
    }
    function openQuran() {
        open = false;
        Quickshell.execDetached([quran, "full"]);
    }
    function tick() {
        now = Date.now();
        if (!ready || !days.length || setup) return;
        let dirty = false;
        for (const p of [].concat(...days)) {
            if (!cfg.bells[p.name]) continue;
            // 10 minutes of grace, so waking the laptop just after the start still counts
            if (cfg.start !== "off" && now >= p.start && now < Math.min(p.end, p.start + 600000) && !announced[p.id]) {
                const a = Object.assign({}, announced); a[p.id] = now; announced = a; dirty = true;
                if (!prayed[p.id]) { onCall = false; starting = p; startHide.restart(); }
            }
            if (cfg.end !== "off" && p.kind === "fard" && now >= p.end - cfg.lead * 60000 && now < p.end && !prayed[p.id] && !pending[p.id]) {
                const q = Object.assign({}, pending); q[p.id] = { id: p.id, name: p.name, start: p.start, end: p.end, until: 0 }; pending = q; dirty = true;
            }
        }
        const due = Object.values(pending).filter(p => now >= p.until).sort((a, b) => a.end - b.end)[0] || null;
        if ((due ? due.id : "") !== (ending ? ending.id : "")) ending = due;
        if (dirty) save();
    }
    // silent: 20 seconds. Azaan: until it finishes (see player)
    Timer { id: startHide; interval: 20000; onTriggered: if (!player.running) root.starting = null }

    // ---------- azaan ----------
    property string azaan: ""
    property string azaanFajr: ""
    property bool preview: false
    Process {
        id: soundProc
        command: ["sh", "-c", 'cd "$1" 2>/dev/null || exit 0; for n in azaan azaan-fajr; do for f in "$n".*; do [ -f "$f" ] && echo "$n $PWD/$f" && break; done; done', "sh", root.dir]
        stdout: StdioCollector {
            onStreamFinished: {
                root.azaan = ""; root.azaanFajr = "";
                for (const l of text.trim().split("\n")) {
                    const i = l.indexOf(" ");
                    if (l.slice(0, i) === "azaan") root.azaan = l.slice(i + 1);
                    else if (l.slice(0, i) === "azaan-fajr") root.azaanFajr = l.slice(i + 1);
                }
            }
        }
    }
    // what should be playing now; the end reminder repeats, the start reminder plays once
    readonly property string playing: {
        const pick = n => n === "Fajr" && azaanFajr ? azaanFajr : azaan;
        if (ending && cfg.end === "azaan") return pick(ending.name);
        if (starting && cfg.start === "azaan") return pick(starting.name);
        return preview ? azaan : "";
    }
    readonly property bool repeat: ending !== null && cfg.end === "azaan"
    readonly property string playKey: playing ? playing + "|" + repeat : ""
    onPlayKeyChanged: { player.running = false; onCall = false; if (playKey) playSoon.restart(); }
    Timer { id: playSoon; interval: 150; onTriggered: if (root.playKey) { waveProc.running = true; player.running = true; } }
    // The azaan always sounds at the volume you chose, whatever the system volume is: the player makes up the difference.
    readonly property real azaanVolume: opt.volume / 100
    PwObjectTracker { objects: [Pipewire.defaultAudioSink, root.azaanStream] }
    readonly property var azaanStream: Pipewire.nodes.values.find(n => n.isStream && n.name === "prayer-azaan") || null
    readonly property real sinkVolume: Pipewire.defaultAudioSink && Pipewire.defaultAudioSink.audio ? Pipewire.defaultAudioSink.audio.volume : 1
    readonly property real azaanGain: azaanVolume / Math.max(0.05, sinkVolume)
    function levelAzaan() {
        const a = azaanStream && azaanStream.ready ? azaanStream.audio : null;
        if (a && Math.abs(a.volume - azaanGain) > 0.005) a.volume = azaanGain;
    }
    onAzaanGainChanged: levelAzaan()
    Timer { interval: 100; repeat: true; running: player.running; onTriggered: root.levelAzaan() }
    // azaan.py pauses other sound first, and stays silent while you are on a call
    readonly property string helper: Quickshell.shellPath("azaan.py")
    property bool sounding: false         // the azaan can be heard right now
    property bool onCall: false           // it was silenced by a call
    property double soundStart: 0
    Process {
        id: player
        command: [root.helper, "play", root.playing].concat(root.repeat ? ["--loop"] : [], root.opt.others === "keep" ? ["--keep"] : [])
        stdout: SplitParser {
            onRead: line => {
                root.onCall = line === "call";
                root.sounding = line === "playing";
                if (root.sounding) root.soundStart = new Date().getTime() + 120;   // the player needs a moment to start
            }
        }
        onExited: { root.sounding = false; if (!playSoon.running && !root.repeat) { root.preview = false; if (!startHide.running) root.starting = null; } }
    }
    // the shape of the recording that is playing: { step, seconds, bars }
    property var wave: ({ step: 0.12, seconds: 0, bars: [] })
    Process {
        id: waveProc
        command: [root.helper, "wave", root.playing]
        stdout: StdioCollector { onStreamFinished: { try { root.wave = JSON.parse(text); } catch (e) {} } }
    }
    // an app that closed while muted would come back muted: undo that as soon as it plays again
    readonly property int streams: Pipewire.nodes.values.length
    onStreamsChanged: healSoon.restart()
    Timer { id: healSoon; interval: 400; onTriggered: if (!player.running) healProc.running = true }
    Process { id: healProc; command: ["sh", "-c", '[ -f "$1/muted.json" ] && exec "$2" heal || true', "sh", root.dir, root.helper] }
    onOpenChanged: { if (open) { settingsOpen = setup; soundProc.running = true; dataProc.running = true; } else { preview = false; settingsOpen = false; } }

    IpcHandler {
        target: "prayer"
        function toggle(): void { root.open = !root.open; }
        function open(): void { root.open = true; }
        function close(): void { root.open = false; }
    }

    // ---------- design tokens ----------
    //  spacing: multiples of 8 (4 inside small controls). Every text column starts at 48.
    //  type: 12 caption · 14 body · 16 label · 24 time · 48 name · 64 countdown
    //  sky: sky.frag draws the real sky of each prayer (dawn, noon, low sun, sunset, night) and moves it with the time.
    readonly property var scenes: ["Fajr", "Morning", "Dhuhr", "Asr", "Maghrib", "Isha"]
    readonly property var next: { now; const all = [].concat(...days).filter(p => p.kind === "fard" && p.start > now); return all[0] || null; }
    // moon age 0..1 from a known new moon (6 Jan 2000, 18:14 UTC)
    readonly property real moon: ((now / 86400000 - 10962.76) / 29.530588853) % 1
    // how much of the current stretch has passed, 0 to 1 (between sunrise and Dhuhr: the wait)
    readonly property real progress: {
        if (!next && !current) return 0;
        const a = current ? current.start : fard.length ? fard[0].end : now, b = current ? current.end : next.start;
        return Math.max(0, Math.min(1, (now - a) / Math.max(1, b - a)));
    }
    function alpha(col, a) { return Qt.rgba(col.r, col.g, col.b, a); }

    // ---------- building blocks ----------
    component T: Text {
        // weight and optical size are set on the variable font directly: font.weight has no effect with Inter here
        property int wt: 400
        property int size: 14
        renderType: Text.NativeRendering
        font.family: "Inter Variable"; font.variableAxes: ({ "wght": wt, "opsz": Math.max(14, Math.min(32, size)) })
        font.pixelSize: size; color: c.text; verticalAlignment: Text.AlignVCenter }
    component M: T { color: root.alpha(c.text, 0.68); size: 12 }
    component Click: MouseArea { anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor }

    // the living sky. It only moves while `live`, at 25 frames a second.
    component Sky: ShaderEffect {
        id: sk
        property bool live: false
        property real time: 0
        property real progress: 0
        property real scene: 1
        property real moon: root.moon
        property real horizon: 0.44
        property size size: Qt.size(width, height)
        property color ground: c.bg
        fragmentShader: Qt.resolvedUrl("sky.frag.qsb")
        Timer { interval: 40; repeat: true; running: sk.live && sk.visible; onTriggered: sk.time += 0.04 }
        Component.onCompleted: time = Math.random() * 60
    }
    // a pane of glass: catches light along its top. `raised` sits on top of another pane.
    component Glass: Rectangle {
        property bool raised: false
        border.width: 1; border.color: root.alpha(c.text, raised ? 0.22 : 0.10)
        gradient: Gradient {
            GradientStop { position: 0; color: root.alpha(c.text, raised ? 0.18 : 0.08) }
            GradientStop { position: 1; color: root.alpha(c.text, raised ? 0.10 : 0.05) }
        }
    }
    // a time with a quieter AM/PM
    component Clock: Row {
        id: ck
        property double at: 0
        property int size: 24
        property real strength: 1
        property int weight: Font.Medium
        spacing: size > 20 ? 4 : 3
        T { id: ckT; text: root.hm(ck.at).split(" ")[0]; size: ck.size; wt: ck.weight; font.features: ({ "tnum": 1 }); color: root.alpha(c.text, ck.strength) }
        T { anchors.baseline: ckT.baseline; text: root.hm(ck.at).split(" ")[1] || ""; size: 12; color: root.alpha(c.text, ck.strength * 0.68) }
    }
    // the time now: the colon is bright for the first half of each real second and dim for the second half
    component LiveClock: Row {
        id: lc
        property double at: Date.now()
        readonly property var parts: root.hm(at).split(/[: ]/)
        function beat() {
            at = Date.now();
            colon.opacity = at % 1000 < 500 ? 1 : 0.2;
            beatTimer.interval = 502 - at % 500;        // aim for the next half second, so it never drifts
            beatTimer.restart();
        }
        onVisibleChanged: if (visible) beat(); else beatTimer.stop()
        Component.onCompleted: if (visible) beat()
        Timer { id: beatTimer; onTriggered: lc.beat() }
        T { id: lcH; text: lc.parts[0]; size: 24; wt: 500; font.features: ({ "tnum": 1 }) }
        T {
            id: colon
            width: 10; horizontalAlignment: Text.AlignHCenter
            text: ":"; size: 24; wt: 500; font.features: ({ "case": 1 })
            Behavior on opacity { NumberAnimation { duration: 140; easing.type: Easing.OutQuad } }
        }
        T { text: lc.parts[1]; size: 24; wt: 500; font.features: ({ "tnum": 1 }) }
        T { leftPadding: 4; anchors.baseline: lcH.baseline; text: lc.parts[2] || ""; size: 12; color: root.alpha(c.text, 0.68) }
    }
    // thin line that fills as time passes
    component Line: Rectangle {
        property real value: 0
        property color tint: c.text
        height: 2; radius: 1; color: root.alpha(c.text, 0.14)
        Rectangle { width: parent.width * parent.value; height: 2; radius: 1; color: root.alpha(parent.tint, 0.90) }
    }
    component Btn: Rectangle {
        id: b
        property string text
        property bool primary: false
        signal clicked()
        implicitWidth: bt.implicitWidth + 32; implicitHeight: 40; radius: 12
        color: primary ? (bm.containsMouse ? "#ffffff" : c.text) : root.alpha(c.text, bm.containsMouse ? 0.20 : 0.10)
        border.width: primary ? 0 : 1; border.color: root.alpha(c.text, 0.16)
        T { id: bt; anchors.centerIn: parent; text: b.text; wt: Font.DemiBold; color: b.primary ? c.bg : c.text }
        Click { id: bm; onClicked: b.clicked() }
    }
    // a row of choices, one selected
    component Seg: Column {
        id: sg
        property string label
        property var options: []          // [[value, label], ...]
        property var value
        signal picked(var v)
        width: 224; spacing: 8
        M { text: sg.label; height: 16 }
        Rectangle {
            width: parent.width; height: 32; radius: 10
            color: root.alpha(c.text, 0.07)
            Row {
                x: 4; y: 4
                Repeater {
                    model: sg.options
                    Rectangle {
                        id: so
                        required property var modelData
                        readonly property bool on: sg.value === modelData[0]
                        width: (sg.width - 8) / sg.options.length; height: 24; radius: 7
                        color: root.alpha(c.text, on ? 0.90 : som.containsMouse ? 0.10 : 0)
                        T { anchors.centerIn: parent; text: so.modelData[1]; size: 12; wt: so.on ? Font.DemiBold : Font.Normal; color: so.on ? c.bg : c.text }
                        Click { id: som; anchors.topMargin: -4; anchors.bottomMargin: -4; onClicked: sg.picked(so.modelData[0]) }
                    }
                }
            }
        }
    }
    component Bell: Rectangle {
        id: bl
        property string name
        readonly property bool on: !!root.cfg.bells[name]
        width: 32; height: 32; radius: 10
        color: root.alpha(c.text, blm.containsMouse ? 0.14 : 0)
        Text { anchors.centerIn: parent; font.family: root.iconFont; font.pixelSize: 16; text: bl.on ? "\u{F009A}" : "\u{F009B}"; color: root.alpha(c.text, bl.on ? 0.80 : 0.32) }
        Click { id: blm; onClicked: root.toggleBell(bl.name) }
    }
    component Step: Rectangle {
        id: sp
        property string icon
        signal clicked()
        width: 24; height: 24; radius: 8
        color: root.alpha(c.text, spm.containsMouse ? 0.24 : 0.12)
        Text { anchors.centerIn: parent; font.family: root.iconFont; font.pixelSize: 14; text: sp.icon; color: c.text }
        Click { id: spm; anchors.margins: -6; onClicked: sp.clicked() }
    }
    component FardTile: Item {
        id: ft
        required property var modelData
        readonly property bool active: root.now >= modelData.start && root.now < modelData.end
        readonly property bool started: root.now >= modelData.start
        readonly property bool done: !!root.prayed[modelData.id]
        readonly property real strength: started && !active ? 0.62 : 1
        width: 176; height: 112
        Glass { anchors.fill: parent; radius: 12; raised: true; visible: ft.active }
        T { x: 16; y: 16; height: 16; text: ft.modelData.name; wt: ft.active ? Font.DemiBold : Font.Normal; color: root.alpha(c.text, ft.active ? 1 : 0.75) }
        Bell { visible: !root.settingsOpen; x: 136; y: 8; name: ft.modelData.name }
        Clock { x: 16; y: 41; at: ft.modelData.start; weight: ft.active ? Font.DemiBold : Font.Normal; strength: ft.strength }
        M { visible: !root.settingsOpen; x: 16; y: 80; height: 16; text: ft.started && fm.containsMouse ? (ft.done ? "Undo" : "Mark prayed") : "to " + root.hm(ft.modelData.end) }
        Rectangle {
            visible: ft.started && !root.settingsOpen
            x: 144; y: 80; width: 16; height: 16; radius: 8
            color: ft.done ? c.text : "transparent"
            border.width: 1.5; border.color: root.alpha(c.text, ft.done ? 0 : fm.containsMouse ? 1 : 0.50)
            Text { anchors.centerIn: parent; visible: ft.done; font.family: root.iconFont; font.pixelSize: 11; text: "\u{F012C}"; color: c.bg }
        }
        Item {
            visible: root.settingsOpen
            readonly property int by: root.opt.adjust[ft.modelData.name] || 0
            id: adj
            x: 16; y: 78; width: 144; height: 24
            Step { icon: "\u{F0374}"; onClicked: root.adjust(ft.modelData.name, -1) }
            M { anchors.centerIn: parent; text: (adj.by > 0 ? "+" : adj.by < 0 ? "\u2212" : "") + Math.abs(adj.by) + " min"; color: root.alpha(c.text, adj.by ? 1 : 0.68); wt: adj.by ? 600 : 400 }
            Step { anchors.right: parent.right; icon: "\u{F0415}"; onClicked: root.adjust(ft.modelData.name, 1) }
        }
        Click { id: fm; visible: !root.settingsOpen; enabled: ft.started; anchors.topMargin: 72; onClicked: root.setPrayed(ft.modelData.id, !ft.done) }
    }

    // ======================================================================
    //  the window: 960 × 544
    // ======================================================================
    PanelWindow {
        id: win
        visible: root.open || card.opacity > 0
        color: "transparent"
        anchors { left: true; right: true; top: true; bottom: true }
        exclusionMode: ExclusionMode.Ignore
        WlrLayershell.namespace: "prayer"
        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.keyboardFocus: root.open ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None

        Rectangle { anchors.fill: parent; color: "#000000"; opacity: card.opacity * 0.4 }
        MouseArea { anchors.fill: parent; onClicked: root.open = false }

        ClippingRectangle {
            id: card
            anchors.centerIn: parent
            width: 960; height: 544
            radius: 24
            color: root.alpha(c.bg, 0.82)      // the compositor can blur what is behind (see the README)
            border.width: 1; border.color: root.alpha(c.text, 0.18)
            opacity: root.open ? 1 : 0
            scale: root.open ? 1 : 0.98
            Behavior on opacity { NumberAnimation { duration: 160 } }
            Behavior on scale { NumberAnimation { duration: 220; easing.type: Easing.OutCubic } }
            focus: true
            Keys.onEscapePressed: { if (root.settingsOpen) root.settingsOpen = false; else root.open = false; }
            MouseArea { anchors.fill: parent }

            // ---- the sky, edge to edge ----
            Sky {
                id: sky
                anchors.fill: parent
                live: win.visible
                scene: root.current ? root.scenes.indexOf(root.current.name) : 1
                progress: root.progress
            }

            // ---- hero ----
            T {
                id: heroName
                x: 46; anchors.baseline: parent.top; anchors.baselineOffset: 96
                size: 48; wt: Font.DemiBold; font.letterSpacing: -1.5
                text: root.current ? root.current.name : root.next ? root.next.name : ""
            }
            T {
                x: 48; y: 112; height: 24; size: 16; color: root.alpha(c.text, 0.78)
                text: root.current ? "Ends at " + root.hm(root.current.end) : root.next ? "Starts at " + root.hm(root.next.start) : ""
            }
            T {
                anchors { right: parent.right; rightMargin: 48; baseline: heroName.baseline }
                size: 64; wt: Font.Light; font.letterSpacing: -2; font.features: ({ "tnum": 1 })
                color: root.currentEnding ? "#ff9089" : c.text
                text: root.current ? (root.currentEnding ? "\u2212" + root.ms(root.current.end - root.now) : "+" + root.ms(root.now - root.current.start)) : root.next ? root.ms(root.next.start - root.now) : ""
            }
            T {
                anchors { right: parent.right; rightMargin: 48 }
                y: 112; height: 24; size: 16; color: root.alpha(c.text, 0.78)
                text: (root.settingsOpen ? root.opt.city + ", " : "") + (root.day.length ? Qt.formatDateTime(new Date(root.day[0].start), root.settingsOpen ? "ddd d MMM" : "dddd, d MMMM") : "")
            }
            Line { x: 48; y: 151; width: 864; value: root.progress; tint: root.currentEnding ? "#ff9089" : c.text }

            // ---- the five prayers: one sheet of glass, the current one raised on it ----
            ClippingRectangle {
                x: 24; y: 176; width: 912; height: 128; radius: 20
                color: "transparent"
                ShaderEffectSource { id: behind; anchors.fill: parent; sourceItem: sky; sourceRect: Qt.rect(24, 176, 912, 128); visible: false }
                MultiEffect { anchors.fill: parent; source: behind; blurEnabled: true; blur: 1; blurMax: 32; autoPaddingEnabled: false }
                Rectangle { anchors.fill: parent; color: root.alpha(c.bg, 0.40) }
            }
            Glass {
                x: 24; y: 176; width: 912; height: 128; radius: 20
                Row { x: 8; y: 8; spacing: 4; Repeater { model: root.fard; FardTile {} } }
            }

            // ---- the time now ----
            LiveClock { anchors { right: parent.right; rightMargin: 48 } y: 12 }

            // ---- open the Quran, full screen ----
            Rectangle {
                visible: root.quran !== ""
                x: 40; y: 12; width: qrT.implicitWidth + 44; height: 32; radius: 10
                color: root.alpha(c.text, qrm.containsMouse ? 0.16 : 0)
                Text { x: 9; height: 32; verticalAlignment: Text.AlignVCenter; font.family: root.iconFont; font.pixelSize: 18; text: "\u{F00BE}"; color: root.alpha(c.text, 0.80) }
                T { id: qrT; x: 34; height: 32; text: "Quran"; wt: 500; color: root.alpha(c.text, 0.85) }
                Click { id: qrm; onClicked: root.openQuran() }
            }

            // ---- gear ----
            Rectangle {
                x: 916; y: 12; width: 32; height: 32; radius: 10
                color: root.alpha(c.text, root.settingsOpen ? 0.90 : gm.containsMouse ? 0.16 : 0)
                Text { anchors.centerIn: parent; font.family: root.iconFont; font.pixelSize: 18; text: "\u{F0493}"; color: root.settingsOpen ? c.bg : root.alpha(c.text, 0.80) }
                Click { id: gm; onClicked: root.settingsOpen = !root.settingsOpen }
            }

            Item {
            id: mainView
            anchors.fill: parent
            opacity: root.settingsOpen ? 0 : 1; visible: opacity > 0; enabled: !root.settingsOpen
            Behavior on opacity { NumberAnimation { duration: 160 } }
            // ---- voluntary ----
            T { x: 48; y: 328; height: 24; text: "Voluntary"; size: 16; wt: Font.DemiBold }
            Column {
                x: 48; y: 368; width: 336
                Repeater {
                    model: root.nafl
                    Item {
                        id: nr
                        required property var modelData
                        readonly property bool active: root.now >= modelData.start && root.now < modelData.end
                        width: parent.width; height: 32
                        T { height: 32; text: nr.modelData.name; wt: nr.active ? Font.DemiBold : Font.Normal; color: root.alpha(c.text, nr.active ? 1 : 0.78) }
                        Clock { x: 104; anchors.verticalCenter: parent.verticalCenter; size: 14; at: nr.modelData.start; weight: nr.active ? Font.DemiBold : Font.Medium }
                        M { x: 192; height: 32; text: "to " + root.hm(nr.modelData.end) }
                        Bell { anchors { right: parent.right; rightMargin: -8 } name: nr.modelData.name }
                    }
                }
            }
            Rectangle { x: 408; y: 336; width: 1; height: 160; color: root.alpha(c.text, 0.10) }

            // ---- reminders ----
            T { x: 440; y: 328; height: 24; text: "Reminders"; size: 16; wt: Font.DemiBold }
            M {
                visible: root.azaan === "" && (root.cfg.start === "azaan" || root.cfg.end === "azaan")
                anchors { right: parent.right; rightMargin: 48 } y: 328; height: 24
                color: "#ff9089"; text: "No sound yet. Add ~/.local/share/prayer/azaan.mp3"
            }
            Grid {
                x: 440; y: 368; columns: 2; columnSpacing: 24; rowSpacing: 16
                Seg { label: "When it starts"; options: [["off", "Off"], ["silent", "Silent"], ["azaan", "Azaan"]]; value: root.cfg.start; onPicked: v => root.set("start", v) }
                Seg { label: "Before it ends"; options: [["off", "Off"], ["silent", "Silent"], ["azaan", "Azaan"]]; value: root.cfg.end; onPicked: v => root.set("end", v) }
                Seg { label: "Snooze, minutes"; options: [3, 5, 10, 15].map(n => [n, String(n)]); value: root.cfg.snooze; onPicked: v => root.set("snooze", v) }
                Seg { label: "Minutes before the end"; options: [10, 15, 20, 30, 45].map(n => [n, String(n)]); value: root.cfg.lead; onPicked: v => root.set("lead", v) }
            }
            }

            // ---- settings ----
            Item {
                id: setView
                anchors.fill: parent
                opacity: root.settingsOpen ? 1 : 0; visible: opacity > 0; enabled: root.settingsOpen
                Behavior on opacity { NumberAnimation { duration: 160 } }
                onEnabledChanged: { placeIn.text = ""; root.search(""); card.forceActiveFocus(); }

                T { x: 48; y: 328; height: 24; text: "Settings"; size: 16; wt: 600 }
                M { anchors { right: parent.right; rightMargin: 48 } y: 328; height: 24; text: root.setup ? "Type your city below to begin" : root.opt.zone && root.clockZone && root.opt.zone !== root.clockZone ? "Times are shown in your computer's time zone, " + root.clockZone : "Use \u2212 and + above to match your mosque" }

                Grid {
                    x: 48; y: 368; columns: 3; columnSpacing: 24; rowSpacing: 16
                    // location
                    Column {
                        width: 272; spacing: 8
                        M { height: 16; text: "Location" }
                        Rectangle {
                            width: parent.width; height: 32; radius: 10
                            color: root.alpha(c.text, placeIn.activeFocus ? 0.14 : 0.07)
                            Text { x: 10; height: 32; verticalAlignment: Text.AlignVCenter; font.family: root.iconFont; font.pixelSize: 14; text: placeIn.activeFocus ? "\u{F0349}" : "\u{F034E}"; color: root.alpha(c.text, 0.78) }
                            T { x: 34; width: parent.width - 44; height: 32; elide: Text.ElideRight; visible: placeIn.text === ""; text: placeIn.activeFocus ? "Type a city" : root.opt.city; color: root.alpha(c.text, placeIn.activeFocus ? 0.50 : 1) }
                            TextInput {
                                id: placeIn
                                x: 34; width: parent.width - 44; height: 32; clip: true
                                verticalAlignment: TextInput.AlignVCenter
                                font.family: "Inter Variable"; font.pixelSize: 14; color: c.text; selectionColor: root.alpha(c.text, 0.3)
                                onTextChanged: placeWait.restart()
                                Keys.onEscapePressed: { text = ""; root.search(""); card.forceActiveFocus(); }
                                Keys.onReturnPressed: if (root.places.length) setView.pick(root.places[0])
                                Timer { id: placeWait; interval: 350; onTriggered: root.search(placeIn.text) }
                            }
                            HoverHandler { cursorShape: Qt.IBeamCursor }
                        }
                    }
                    Seg { width: 272; label: "Calculation method"; options: [["karachi", "Karachi"], ["mwl", "MWL"], ["isna", "ISNA"], ["egypt", "Egypt"], ["makkah", "Makkah"]]; value: root.opt.method; onPicked: v => root.setOpt({ method: v }) }
                    // volume
                    Column {
                        width: 272; spacing: 8
                        Item {
                            width: parent.width; height: 16
                            M { height: 16; text: "Azaan volume" }
                            M {
                                anchors.right: parent.right; height: 16
                                visible: root.azaan !== ""
                                text: root.preview || root.sounding ? "Stop" : "Play"; wt: 600; color: root.alpha(c.text, pvm.containsMouse ? 1 : 0.85)
                                Click { id: pvm; anchors.margins: -8; onClicked: { if (root.sounding && root.starting) root.starting = null; else root.preview = !root.preview; } }
                            }
                        }
                        Item {
                            id: vol
                            width: parent.width; height: 32
                            readonly property real track: width - 48
                            readonly property real part: (root.opt.volume - 5) / 95
                            Rectangle { y: 14; width: vol.track; height: 4; radius: 2; color: root.alpha(c.text, 0.16) }
                            Rectangle { y: 14; width: vol.track * vol.part; height: 4; radius: 2; color: root.alpha(c.text, 0.90) }
                            Rectangle { x: (vol.track - 16) * vol.part; y: 8; width: 16; height: 16; radius: 8; color: c.text }
                            T { anchors.right: parent.right; height: 32; text: root.opt.volume + "%"; font.features: ({ "tnum": 1 }) }
                            MouseArea {
                                width: vol.track; height: 32; cursorShape: Qt.PointingHandCursor
                                function put(x) { root.setOpt({ volume: Math.round((5 + 95 * Math.max(0, Math.min(1, (x - 8) / (vol.track - 16)))) / 5) * 5 }); }
                                onPressed: m => put(m.x)
                                onPositionChanged: m => put(m.x)
                                onWheel: w => root.setOpt({ volume: Math.max(5, Math.min(100, root.opt.volume + (w.angleDelta.y > 0 ? 5 : -5))) })
                            }
                        }
                    }
                    Seg { width: 272; label: "Asr"; options: [[2, "Hanafi"], [1, "Shafi\u2019i and others"]]; value: root.opt.asr; onPicked: v => root.setOpt({ asr: v }) }
                    Seg { width: 272; label: "Clock"; options: [[false, "12-hour"], [true, "24-hour"]]; value: root.opt.h24; onPicked: v => root.setOpt({ h24: v }) }
                    Seg { width: 272; label: "Other sound during azaan"; options: [["pause", "Pause"], ["keep", "Keep playing"]]; value: root.opt.others; onPicked: v => root.setOpt({ others: v }) }
                }
                // clicking anywhere else leaves the search box
                function pick(p) {
                    root.setOpt({ city: p.name, lat: p.latitude, lon: p.longitude, zone: p.timezone || "" });
                    placeIn.text = ""; root.search(""); card.forceActiveFocus();
                }
                Rectangle {
                    visible: placeIn.activeFocus && (root.places.length > 0 || root.placeNote !== "")
                    x: 48; y: 428; width: 416; height: 8 + 32 * Math.max(1, root.places.length); radius: 12
                    color: Qt.tint(c.bg, root.alpha(c.text, 0.12)); border.width: 1; border.color: root.alpha(c.text, 0.18)
                    MouseArea { anchors.fill: parent }
                    M { visible: root.placeNote !== ""; x: 16; height: parent.height; text: root.placeNote }
                    Column {
                        x: 4; y: 4; width: parent.width - 8
                        Repeater {
                            model: root.places
                            Rectangle {
                                id: pl
                                required property var modelData
                                width: parent.width; height: 32; radius: 8; color: root.alpha(c.text, plm.containsMouse ? 0.12 : 0)
                                T { id: plT; x: 12; height: 32; text: pl.modelData.name; wt: 500 }
                                M { anchors { left: plT.right; leftMargin: 8; right: parent.right; rightMargin: 12 } height: 32; elide: Text.ElideRight; text: [pl.modelData.admin1, pl.modelData.country].filter(x => x).join(", ") }
                                Click { id: plm; onClicked: setView.pick(pl.modelData) }
                            }
                        }
                    }
                }
            }
        }
    }

    // ======================================================================
    //  reminder cards, top centre. They never take the keyboard, so you can keep typing.
    // ======================================================================
    component RemCard: ClippingRectangle {
        id: rc
        property var p: null
        readonly property bool over: p !== null && root.now >= p.end
        readonly property real gone: !p ? 0 : Math.max(0, Math.min(1, 1 - (p.end - root.now) / (root.cfg.lead * 60000)))
        visible: p !== null
        width: 480; height: 200
        radius: 24
        color: root.alpha(c.bg, 0.84)
        border.width: 1; border.color: root.alpha(c.text, 0.18)

        Sky {
            anchors.fill: parent
            horizon: 0.62                // no `live`: this card can wait for a long time, so its sky holds still
            scene: rc.p ? Math.max(0, root.scenes.indexOf(rc.p.name)) : 1
            progress: !rc.p ? 0 : Math.max(0, Math.min(1, (root.now - rc.p.start) / Math.max(1, rc.p.end - rc.p.start)))
        }
        Rectangle { anchors.fill: parent; color: root.alpha(c.bg, 0.22) }

        T {
            id: rcName
            x: 23; anchors.baseline: parent.top; anchors.baselineOffset: 56
            size: 40; wt: 600; font.letterSpacing: -1
            text: rc.p ? rc.p.name : ""
        }
        T {
            x: 24; y: 72; height: 24; color: root.alpha(c.text, 0.78); size: 16
            text: !rc.p ? "" : rc.over ? "Ended at " + root.hm(rc.p.end) + ". Have you prayed?" : "Ends at " + root.hm(rc.p.end)
        }
        T {
            visible: !rc.over
            anchors { right: parent.right; rightMargin: 24; baseline: rcName.baseline }
            size: 40; wt: Font.Light; font.letterSpacing: -1; font.features: ({ "tnum": 1 }); color: "#ff9089"
            text: rc.p ? "\u2212" + root.ms(rc.p.end - root.now) : ""
        }
        Line { x: 24; y: 111; width: 432; value: rc.gone; tint: "#ff9089" }
        Row {
            x: 24; y: 136; spacing: 8
            Btn { width: 264; primary: true; text: "I have prayed"; onClicked: root.setPrayed(rc.p.id, true) }
            Btn { width: 160; text: "Snooze " + root.cfg.snooze + " min"; onClicked: root.snooze(rc.p.id) }
        }
    }
    PanelWindow {
        visible: !root.open && root.ending !== null
        color: "transparent"
        anchors { top: true }
        margins { top: 56 }
        implicitWidth: 480; implicitHeight: 200
        exclusionMode: ExclusionMode.Ignore
        WlrLayershell.namespace: "prayer-reminder"
        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
        RemCard { p: root.ending }
    }

    // ======================================================================
    //  a prayer starts: the same size and shape as the window. Never takes the keyboard.
    // ======================================================================
    // the azaan's own soundwave, moving past the middle as it plays. One bar is `step` seconds.
    component Wave: Item {
        id: wv
        property real at: 0               // seconds into the recording
        readonly property int pitch: 8
        readonly property int half: Math.floor(width / pitch / 2)
        readonly property real pos: at / root.wave.step
        readonly property int first: Math.floor(pos)
        Repeater {
            model: wv.half * 2 + 1
            Rectangle {
                required property int index
                readonly property int bar: wv.first + index - wv.half
                readonly property real off: bar - wv.pos                 // bars away from now
                readonly property real level: root.wave.bars[bar] || 0
                readonly property real near: Math.exp(-off * off / 14)   // it swells as it is heard
                width: 4; radius: 2
                x: wv.width / 2 + off * wv.pitch - 2
                height: 4 + level * (wv.height - 4) * (0.55 + 0.45 * near)
                y: (wv.height - height) / 2
                visible: bar >= 0 && bar < root.wave.bars.length
                color: root.alpha(c.text, (off <= 0 ? 0.62 + 0.38 * near : 0.30 + 0.30 * near) * Math.min(1, (wv.half - Math.abs(off)) / 14))
            }
        }
    }
    function clock(s) { s = Math.max(0, Math.floor(s)); return Math.floor(s / 60) + ":" + String(s % 60).padStart(2, "0"); }
    property bool startHidden: false      // hidden while the azaan goes on
    onStartingChanged: startHidden = false

    PanelWindow {
        id: startWin
        readonly property bool wanted: !root.open && !root.startHidden && root.starting !== null
        property var p: null              // kept while it fades out
        readonly property var starting: root.starting
        onStartingChanged: if (starting) p = starting
        visible: wanted || hello.opacity > 0
        color: "transparent"
        implicitWidth: 960; implicitHeight: 544       // no anchors: centred
        exclusionMode: ExclusionMode.Ignore
        WlrLayershell.namespace: "prayer-reminder"
        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

        ClippingRectangle {
            id: hello
            anchors.fill: parent
            radius: 24
            color: root.alpha(c.bg, 0.82)
            border.width: 1; border.color: root.alpha(c.text, 0.18)
            opacity: startWin.wanted ? 1 : 0
            Behavior on opacity { NumberAnimation { duration: 400; easing.type: Easing.OutCubic } }

            Sky {
                id: helloSky
                anchors.fill: parent
                live: startWin.visible
                horizon: 0.60
                scene: startWin.p ? Math.max(0, root.scenes.indexOf(startWin.p.name)) : 1
                progress: startWin.p ? Math.max(0, Math.min(1, (root.now - startWin.p.start) / Math.max(1, startWin.p.end - startWin.p.start))) : 0
            }

            T {
                id: helloName
                x: 44; anchors.baseline: parent.top; anchors.baselineOffset: 136
                size: 96; wt: 600; font.letterSpacing: -4
                text: startWin.p ? startWin.p.name : ""
            }
            T { x: 48; y: 160; height: 32; size: 24; color: root.alpha(c.text, 0.88); text: "It is time to pray" }
            T {
                anchors { right: parent.right; rightMargin: 48; baseline: helloName.baseline }
                size: 64; wt: 300; font.letterSpacing: -2; font.features: ({ "tnum": 1 })
                text: startWin.p ? root.hm(startWin.p.start).split(" ")[0] : ""
            }
            T { anchors { right: parent.right; rightMargin: 48 } y: 160; height: 32; size: 16; color: root.alpha(c.text, 0.88); text: startWin.p ? "Until " + root.hm(startWin.p.end) : "" }

            Wave {
                id: helloWave
                x: 48; y: 336; width: 864; height: 96
                opacity: root.sounding && root.wave.bars.length ? 1 : 0
                Behavior on opacity { NumberAnimation { duration: 500 } }
                at: { helloSky.time; return root.sounding ? (new Date().getTime() - root.soundStart) / 1000 : 0; }
            }
            Row {
                x: 48; y: 456; spacing: 8
                Btn { width: 176; primary: true; text: root.sounding ? "Stop azaan" : "OK"; onClicked: root.starting = null }
                Btn { visible: root.sounding; width: 176; text: "Hide window"; onClicked: root.startHidden = true }
            }
            T {
                anchors { right: parent.right; rightMargin: 48 }
                y: 456; height: 40; size: 14; font.features: ({ "tnum": 1 }); color: root.alpha(c.text, 0.78)
                text: root.sounding ? root.clock(helloWave.at) + " / " + root.clock(root.wave.seconds) : root.onCall ? "Azaan silenced, you are on a call" : ""
            }
        }
    }
}
