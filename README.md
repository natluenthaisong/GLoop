# GLoop

A macOS video player for guitar practice. Open a local video, select a phrase,
and repeat it at your chosen speed.

## Features

- A/B loops and 5, 10, 30, 50 or unlimited plays.
- Audio waveform with draggable loop markers, a playhead, and loop zoom.
- Pitch-preserving playback at 25–125% speed, in 1% steps.
- Pitch transposition in semitones (−12 to +12), saved per clip.
- Automatic increases of 1 or 5 percentage points per loop, up to 100%.
- Buffered audio loops without a video-seek pause between repeats.
- Local BPM estimation, manual BPM entry and half/double-time correction.
- Metronome that follows playback speed, with adjustable beat alignment.
- Searchable local library and settings saved per clip. ⌘F finds a section;
  Return opens the first match. Missing video files are flagged in the list.
- Local practice time, completed loops, speed history and manual clean marks with Undo.
- Optional ACP agent connection for trim suggestions, with opt-in loop audio sharing.
- Export the current loop to a separate MP4 at original speed and pitch.
- Record & Compare (3.9 development build): USB guitar takes, local comparison, trimmed audio/video export and experimental single-note trainers.
- Dark, light and system appearance.
- Paste a YouTube link (⌘V, ⌘L or File → Open YouTube Link…, or drop it on the
  video) to download the video into the library and loop it. A link with a time
  (`t=`) starts the loop there.
- Import `.gloop` practice files from Chrome, download the YouTube video or select
  an existing copy, and continue with the same loop and speed settings.

## Download

Download [GLoop 3.5.1 for Apple Silicon](https://github.com/natluenthaisong/GLoop/releases/latest) as a disk image, open it and drag GLoop into Applications.
It includes direct YouTube links, the waveform editor, pitch shifting, practice
stats, keyboard-first section finding, in-app updates and optional AI trim.
The Mac app is Developer ID signed and notarized by Apple, so it opens normally
after downloading. Later releases arrive through **GLoop → Check for Updates…**.

The downloads contain an empty library and no media, personal settings or AI agent
configuration. See [installation instructions](docs/INSTALL.md) for requirements
and signing status. The release also includes the optional unpacked Chrome extension.

## Updates

GLoop checks the project's GitHub releases once a day, about 15 seconds after
launch, and offers newer stable releases in a sheet; **GLoop → Check for
Updates…** checks right away. The check is one anonymous HTTPS request for the
public release list and sends nothing about you or your library. Turn it off with
**GLoop → Check for Updates Automatically**. Installing an update downloads the
release ZIP, verifies it against the published SHA-256 checksum, the code
signature, the same developer team and Apple notarization, swaps the app in
place and relaunches it. Library, settings and practice history live in
Application Support and are not touched. Previews and unnotarized candidates are
never installed automatically.

## Requirements

- Apple Silicon Mac, macOS 13 or later.
- MP4, M4V or MOV supported by macOS; H.264/HEVC video with AAC audio is recommended.
  Playback, buffered loops, BPM detection and the metronome need no additional
  software or internet connection.
- Optional: FFmpeg for **File → Convert Video to MP4…**, including MKV/WebM imports.
  Conversion creates a separate copy.
- Optional: yt-dlp and FFmpeg for YouTube downloads. External tools are located
  at `/opt/homebrew/bin` or `/usr/local/bin`.

The [Chrome extension](extension/README.md) provides A/B loops and speed control
on YouTube. Building the Mac app from source additionally requires Apple's
command-line developer tools (`xcode-select --install`) and Python 3.

## Build

```sh
python3 build.py
open dist/GLoop.app
```

The default development build is ad-hoc signed. A distribution build can use
`--sign-identity` with a Developer ID Application identity. Signing alone does
not notarize the app. No VLC or other third-party libraries are linked.

To build into `~/Applications/GLoop.app`, quit an existing GLoop first, then run:

```sh
python3 build.py --install
```

A fresh build has an empty library. Use **Open video…** or drag a video into the
player. Media stays in its original location. Allow file access when macOS asks.

An optional local library JSON can be supplied with `--library Library.local.json`.
It is an array of objects with `title`, `song`, absolute `path`, and `duration`
(in seconds) fields. Local libraries and media are excluded by `.gitignore`.

## Getting started (3.11 development build)

On the **Start practicing** screen, choose **Play this section** (or press
**Return**) to play the remembered section with its saved settings. Choose
**Choose another section…** to browse the library by song or lesson. If the library is empty,
choose **Open a video…**. **Locate video…** appears when a saved video is missing: choose the
file at its new location and the section keeps its loop, speed, tempo, pitch, favorite and
practice history.

In the player, set **Speed** on the right to a comfortable pace. Drag across
the waveform and turn on **Repeat** to practice a short phrase. Use **Set up a
session…** on Start for a 10- or 20-minute routine, or **Open recorder…** to
record and compare a take. Without a video, the recorder opens a built-in trainer.

Choose **Go to player** to skip Start, or uncheck **Show this screen when GLoop
opens** to skip it on later launches. **Start** in the library or **⌘1** returns
to the screen and pauses playback. **⌘F** searches sections, **⌘K** opens Practice
Session, and **⌘R** opens Record & Compare. These instructions describe the local
development build; the public download above remains the existing release.

### Find a section in the Library

Press **⌘2**, choose **View → Library**, or use **Browse library…** in the player.
Choose a song or lesson on the left, then a section on the right. Counts beside
songs reflect the current search and collection. Library first opens at your
current or remembered song; choose **All songs** to browse everything.

Search words in any order, such as `puppets intro`. Search ignores case and
accents and checks both song and section titles. Typing a search or changing
**All sections / Favorites / Recently opened** returns the song scope to
**All songs**. Click the star beside a section to add or remove a local favorite.
**Recently opened** shows up to 50 unique clips from local open history and
practice history; favorites and recent opens are remembered between launches.

Press **Return**, double-click a section, or choose **Open section** to load it
paused with its saved settings. Press **Space** in the player to begin. Browsing
pauses playback; **Back** returns to Start or the player. **⌘F** focuses search,
and **Down** from search moves into the sections. If a video is missing, the
button reads **Locate video…** (also **File → Locate Missing Video…** for the
section chosen in the player's list). Choose the file where it is now; the entry is
updated in place instead of being added again, and GLoop asks first when the file's
length differs from the section's. Saved takes keep the location they were recorded
from. Empty lists explain how to find or add sections. During recording or export, Library access returns to
Record & Compare so the active target stays protected.

Library search/order/filter checks: `dist/GLoop.app/Contents/MacOS/GLoop --library-test`.

## AI trim

**Ask AI…** connects to a separately installed ACP agent. Ask for a loop boundary,
review the suggested times, then choose **Use loop** or **Undo loop change**.
**Export current loop…** saves a new MP4. Audio sharing is off by default; an
agent and its model provider may require their own sign-in and fees.
See [AI Trim setup and privacy](docs/AI-TRIM.md).

## Practice

To practice a YouTube video, copy its link and press **⌘V** in GLoop (or **⌘L**,
**File → Open YouTube Link…**, or drop the link on the video). Confirm
**Download**; the video goes into `~/Movies/GLoop`, appears in the library under
**YouTube**, and opens with Repeat on. Drag across the waveform to pick the loop.
`watch?v=`, `youtu.be`, `shorts` and `embed` links work, and a `t=` time starts the
loop there. A video already in the library opens without downloading again, and a
copy already in `~/Movies/GLoop` is reused instead of being downloaded twice.
The [Chrome extension](extension/README.md) can also **Save for Mac…** with a
chosen loop: open the resulting `.gloop` file in GLoop 2.3 or later, then choose
**Download** or **Choose video…**. Downloading requires separately installed
yt-dlp and FFmpeg (`brew install yt-dlp ffmpeg`). Full videos and a copy of the
practice file are saved under `~/Movies/GLoop`. No browser cookies are read. Unavailable or
restricted videos may fail to download; existing local videos still work.

1. Select a clip and set the speed. Press Space right away if you like: playback
   starts as soon as the audio is ready.
2. Drag across the waveform to select a loop, then drag **A** or **B** to refine it.
   **Zoom to loop** enlarges the selection; **Fit clip** shows the whole recording.
   You can also seek and press **A/B**, or edit the times as `m:ss.mmm`. In the
   A or B field, Up and Down arrows nudge the marker by 0.05 s (0.5 s with Shift).
   **Whole clip** clears the markers.
3. Enable **Repeat**, choose the play count, and press **Space**.
4. Enable **Auto speed** for +1% or +5% per new loop. For example, 75 → 76 → 77.
5. Enter or detect the original BPM, then enable the metronome. Its tempo follows
   playback speed. Expand **Beat alignment** to set a known beat position.

Use **Pitch − / +** to change the audio one semitone (half step) at a time:
**−1** lowers E to E♭; **+1** raises E♭ to E. **Reset** restores the original pitch.
Pitch is independent of speed, auto speed, loop timing and the metronome. The
video's printed tablature stays unchanged. Each clip remembers its pitch setting.
Pitch controls are available after buffered audio loads; regular playback of
videos over 20 minutes or videos without decodable audio has no pitch shifting.

The play count includes the first play. Playback pauses at the target; press
Space to restart. Video and metronome volume are independent.

| Key | Action |
| --- | --- |
| Space | Play / pause / restart |
| Return or Home | Back to A |
| A / B | Set loop start / end |
| [ / ] | Speed down / up by 5 percentage points |
| Shift + [ / ] | Speed down / up by 1 percentage point |
| 0 | Normal speed |
| Left / Right | Seek one second |
| Shift + Left / Right | Seek five seconds |
| L | Toggle repeat |
| C | Mark the last completed loop as played cleanly |
| N / P | Next / previous clip |
| Command + F | Find a section (Return opens the first match, Down moves to the list) |
| Command + O | Open video |
| Command + L | Open a YouTube link |
| Command + V | Paste a YouTube link to download it (when no text field is active) |
| Control + Command + F | Full screen |
| Command + J | Practice stats |
| Command + K | Guided practice session |
| Command + R | Record & Compare |

With Full Keyboard Access, a focused button, slider or menu keeps Space and the
arrow keys; the shortcuts above apply when the player itself has focus.

Open **Practice stats…** below the transport (or **View → Practice Stats**) for
all-clip or current-clip totals, today's time, sessions, speed history and completed
loops. Time counts only while media advances; pauses, stalls and seeks are excluded.
A full A–B pass counts as one loop. A partial pass after seeking does not count.
**Played cleanly** marks the most recently completed loop at its recorded speed;
**Undo** removes your most recent clean mark, even after another loop finishes. This is a manual assessment, not pitch or timing analysis.
Manual speed changes within a loop are shown as a speed range.

History begins with version 3.1. It is stored only in
`~/Library/Application Support/GLoop/PracticeStats.json`, independently of clip
settings. GLoop checkpoints it every 10 seconds, on pause and clean marks, when
changing clips, and on quit. A crash may lose the most recent unsaved seconds.
A new session starts when changing clips, restarting GLoop, or resuming after five
minutes without playback. The history tables show the latest 300 entries; totals
include all entries. Removing a clip from the library keeps its practice history.
No accounts, telemetry or uploads are used for practice stats.

Settings and imported file paths are stored in
`~/Library/Application Support/GLoop/State.json`. GLoop reads legacy
Riff Practice settings when no GLoop settings exist. No media is uploaded.
The last readable settings file is retained as `State.backup.json`. If settings
are damaged, GLoop preserves the unreadable file and attempts backup recovery.
**File → Remove from Library** removes an entry without deleting its video.

## Playback limits

Audio clips up to 20 minutes are decoded once and queued in memory. Repeats do
not seek the audio node. Short edge ramps reduce clicks without adding a pause.
The speed/pitch unit reads 60–100 ms of audio ahead of what it plays; the playhead,
loop count, metronome and video follow the sound rather than what has been read, and
the last repeat plays out before playback stops. When the audio output changes
(headphones unplugged, another output chosen) the loop is queued again on the new
output and keeps playing; this has been checked with a simulated engine stop, not
with real hardware.
Silence inside the recording remains; trim it with A/B markers. Video still seeks,
so it may briefly freeze at a boundary. Longer files or failed audio preparation
fall back to native video-player audio and may have a loop gap. Videos without
an audio track can still play. A 20-minute stereo buffer uses approximately
460 MB before the active phrase buffer; shorter practice sections use less memory.

BPM detection estimates a fixed tempo from up to 90 seconds of audio. Solos,
short clips and changing tempos can produce inaccurate or half-time estimates.
Correct the value manually when needed. Metronome and video synchronization are
approximate and affected by playback/device latency.

## Performance

Loop buffers are reused when their boundaries stay the same. Seeking copies only
a 32-frame onset and retains a view of the prepared phrase. Initial phrase copying
runs on the decoder queue. See [measured results](docs/PERFORMANCE.md) and the
profiling scripts for the Swift/native/Rust comparison.

## Verification

After building:

```sh
dist/GLoop.app/Contents/MacOS/GLoop --self-test
dist/GLoop.app/Contents/MacOS/GLoop --handoff-test
dist/GLoop.app/Contents/MacOS/GLoop --state-test
dist/GLoop.app/Contents/MacOS/GLoop --stats-test
dist/GLoop.app/Contents/MacOS/GLoop --pitch-test
dist/GLoop.app/Contents/MacOS/GLoop --takes-test
dist/GLoop.app/Contents/MacOS/GLoop --media-test /absolute/path/to/test.mp4
dist/GLoop.app/Contents/MacOS/GLoop --bpm-test
dist/GLoop.app/Contents/MacOS/GLoop --metronome-test
dist/GLoop.app/Contents/MacOS/GLoop --gapless-test
```

These check settings, loop counts, BPM estimation, metronome timing, and offline
rendered audio across loop joins. `--gapless-test` also renders bursts at 25–125% speed
and checks that the reported position is within 15 ms of the sound, that the last
repeat is not cut short, and that playback resumes after the engine is stopped the
way an output change stops it. `--launch-timing` prints launch milestones for
the installed library without saving anything, and `--switch-timing a.mp4 b.mp4 …`
reports how long rapid clip switching takes until the last clip is ready.
`--ui-test --ui-test-file a.mp4 … --ui-test-snapshots DIR` opens a test library and
answers `request-<name>` files in `DIR` with window snapshots and `cmd-*` files
with key, click, drag, menu, window, appearance, state and record commands (see
`runUICommand` in `main.swift`); `record 6.8 30` writes timestamped frames for a
demo video, and `--ui-test-library` shows the saved library read-only.
Setting `GLOOP_SUPPORT_DIR=/path/to/copy` runs the app against a copy of the data
folder so personal settings and history stay untouched. A muted integration check requires a local video
with at least two seconds of audio:

```sh
dist/GLoop.app/Contents/MacOS/GLoop --smoke-ramp1 --smoke-file /absolute/path/to/video.mp4
```

It opens a window, plays five short loops at 90–94%, checks video output and
metronome scheduling, then exits. Inspect `success` in
`~/Library/Application Support/GLoop/smoke-ramp1.json`. Use `--smoke-ramp` for the
5% progression or `--smoke-test` for fixed-speed playback. Smoke tests do not
save clip settings.

## License

[MIT](LICENSE). Third-party dependencies retain their own licenses; see
[THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md). No practice media is included.

## Package a release

Build without `--library`, then run `python3 scripts/package_release.py` for a
candidate ZIP. For a notarized stable release, store notarytool credentials once
(`xcrun notarytool store-credentials GLoop --apple-id … --team-id …`), then run
`python3 scripts/notarize.py --profile GLoop`, which submits, staples and runs the
public packager. The packager rejects a nonempty library, unexpected app files,
personal build paths and external shared-library dependencies. Only the app,
installation instructions, license and dependency notices go into the ZIP.
The `--public` option additionally requires Developer ID signing, a valid stapled
notarization ticket and Gatekeeper acceptance. See [release checks](docs/RELEASE.md).

## Practice several sections together

Choose **Join sections…** above the library (or **File → Join Sections…**).
Choose a song, the first section and the last section, then **Create clip**.
GLoop joins every section between them in library order and opens the new clip.
Use Repeat to loop the whole passage, or turn Repeat off to play it once.
Auto speed increases after each complete passage.

The new MP4 is saved in `~/Movies/GLoop/Joined Sections` and added to the library.
Original clips, per-clip settings and practice history stay unchanged. Joining
uses complete clips, not their saved A/B selections. The new clip starts with
the first section's speed, pitch and repeat settings; its metronome starts off
so you can align it to the new passage. Joined clips have their own stats.

Select sections from the same source with matching video size and orientation,
up to 20 minutes total. One media file avoids loading pauses between sections;
any silence or musical discontinuity already in the source cuts remains.
No additional tools or downloads are required.

### Building speed with clean plays

Choose **Speed → Progression → After clean plays**. Complete a loop, then click **Played cleanly** (or press **C**) if you played it accurately. Five distinct clean marks at the current speed and A–B range earn a **+1 percentage point** increase when the next loop starts, up to 100%. If the play limit has been reached, the increase applies on Replay.

Clean-play progression is your own assessment; this feature does not listen to or grade your guitar. Use **Reset count** after a mistake, or **Too fast −5%** to lower the speed and start a new count. Undo retracts a clean mark and cancels a pending increase; it does not reverse an increase already applied. Switching clip, changing the loop, pitch, speed, or progression mode resets credit. Mode and speed are saved per clip; the count starts fresh each session. Existing practice stats remain saved.

**Manual** and **Every loop** remain available. Every loop retains the +1% and +5% options. Metronome tempo follows playback speed in all modes.

Clean progression checks: `dist/GLoop.app/Contents/MacOS/GLoop --self-test`; playback integration: `--smoke-clean --smoke-file /absolute/path/to/fixture.mp4` (use `GLOOP_SUPPORT_DIR` for isolated reports).

### Guided practice and progress checks

Open **Session…** in the player or press **⌘K**. Choose a 20-minute routine
(2 minutes warming up, 6 on one phrase, 6 connecting sections, 6 playing for
enjoyment), or a 10-minute routine (1 + 3 + 3 + 3). Only active playback counts.
Each stage stops its clock at the goal; choose Next stage and Resume when ready.
You can end early and keep the actual time. Closing the window pauses the clock.
An unfinished session reopens paused after restarting GLoop.

For a baseline, select a short A–B phrase and start **Five-take check**. GLoop
holds the current speed, pauses after each full take, and waits for your Clean
or Needs work rating. Play next take starts again at A. Five ratings save one
result, compared only with checks of the same clip, markers, speed and pitch.
The first baseline stays visible alongside recent results. Check ratings are final; the player’s Undo applies only to ordinary clean marks. The highest speed with five clean ratings is also shown. These are self-ratings,
not audio analysis. Changing the clip, markers, speed or pitch cancels an
unfinished check. Your saved progression setting resumes after the check.

History is local in `GuidedPractice.json`, separate from the library, clip
settings and existing practice stats. Unknown or unreadable history is kept
unchanged and reported rather than overwritten. A previous save is retained
as a backup. Guided practice uses no microphone, account or network service; Record & Compare is a separate feature.

Guided-practice model/persistence checks: `dist/GLoop.app/Contents/MacOS/GLoop --guided-test`.

## Record & Compare (3.9 development build)

Press **⌘R** or choose **View → Record & Compare…**. Select **Current video phrase**
to use the player’s A–B range, speed and pitch. Choose your USB guitar input in
**Input**, then **Record one phrase** and allow microphone access when macOS
asks. If access is denied, enable GLoop under **System Settings → Privacy &
Security → Microphone**. Use **Refresh inputs** after connecting a device.

The reference plays once after a one-second ready period. Its duration must be
at most two minutes **at the selected speed**; slow practice may require a
shorter A–B range. Reference volume is independent of the captured guitar.
Practice audio uses the Mac’s selected output; GLoop adds no live input monitoring.
Watch the input meter and lower the USB recording level if it clips. **Stop**
saves a partial take; interrupted takes can be replayed but are not scored.
If the input is unplugged or stops sending audio while you play, the part you
played is saved as an interrupted take that ends where the audio ended; before the
phrase starts, nothing is kept. If GLoop itself is closed mid-take (a crash or a
force-quit), the recording is listed as an interrupted take the next time the
recorder opens. The input list follows devices as they are connected or removed.

Select a saved take and listen to **Your guitar**, **Reference** or **Both**.
Takes are listed with the time to the second, so several takes of one phrase in the
same minute each keep their own row.
The saved target shows the phrase boundaries, speed, pitch and input used for
that recording. Guitar gain offers **1×, 2×, 4× and 8×** for listening and export,
without modifying the original capture. Waveform heights are scaled separately.
Set **Alignment (ms)** between −1000 and +1000 by listening and comparing the
waveforms: **positive moves your recording earlier**. This saved correction
also applies to analysis and export. Device latency is not calibrated automatically.

For ordinary video phrases, the attack comparison is an experimental timing
estimate. Drums and other instruments can hide or resemble guitar attacks;
it is not a playing-accuracy score. Use listening as the primary comparison.

### Export a take

Set **Export from / to** within the saved take, then choose **Export audio…**
for M4A or **Export for Facebook…** for a 720 × 720 H.264 MP4 with a title image.
Exports contain your guitar by default. Check **Include practice audio in
export** only if you want the reference mixed in. Gain and alignment are applied
and an overly loud mix is reduced to avoid clipping.

The export is a local file to review and upload yourself. GLoop never posts to
Facebook, and the MP4 does not include the source lesson video. Existing export
files are not overwritten; choose a new filename. Cancelling export keeps the take.

### Single-note trainer

Choose **Trainer: E minor string changes** or **Trainer: low E picking pulse**
for original exercises with a synthesized reference, or use **Import note chart…**.
Set trainer speed and follow the moving string/fret targets. Use a clean guitar
signal. Experimental pitch and timing feedback appears **after** recording,
with a ±80 ms timing window. Uncertain pitch detections remain ungraded.
The trainer does not score chords, bends, fingering, muting or expression,
and it does not automatically transcribe notes from a video.

An imported JSON chart has this format:

```json
{
  "version": 1,
  "title": "Two-note practice",
  "tuning": [64, 59, 55, 50, 45, 40],
  "notes": [
    {"time": 1.0, "duration": 0.35, "string": 5, "fret": 0},
    {"time": 1.5, "duration": 0.35, "string": 5, "fret": 3}
  ]
}
```

`tuning` contains six MIDI pitches **high-to-low**. String `0` is the highest
string and `5` the lowest; the display labels them 1–6. Times and durations are
seconds at **100% speed**, adjusted for trainer playback. Supply 1–256 ordered,
non-overlapping notes, with durations from 0.15 to 8 seconds and frets 0–24.
Charts, including their half-second ending tail, must fit within two minutes;
the recording must also fit within two minutes after slowing down.

### Storage and verification

Takes are stored under `~/Library/Application Support/GLoop/Takes/<UUID>`:
`raw.caf` preserves the original capture, `reference.wav` preserves the rendered
practice audio, and `take.json` stores phrase boundaries, speed, pitch, input,
alignment and any trainer chart. **Show takes in Finder** opens the take library.
Existing videos, clip settings, practice stats and guided five-take self-ratings
are preserved; recorded feedback does not replace those self-ratings.

`--takes-test` covers USB PCM channel conversion, generated chart pitches and timing, silence, wrong notes,
delayed takes, manual alignment, speed/pitch rendering, metadata persistence,
trimmed M4A/MP4 exports and overwrite protection. It also checks that failed or
cancelled exports, a failed save and an unreadable take leave every take file
byte-identical, and it runs the take analysis checks below.

`--take-analysis-test` grades generated guitar-like audio whose true attack times and
pitches are known: a re-picked ringing low E, an amp-driven signal over mains hum,
known early and late notes, a fixed delay, rushed spacing, wrong pitches, a held note,
silence, noise, hum alone, clipping and playing during the pre-roll. Timing is graded
only for notes whose pick attack was found; the rest are listed as not graded, with
the reason. A constant offset is reported as measured and never shifted away.
`--take-analysis-sweep` prints how results change as hum approaches the playing level.
`--analyze-take <take folder>` prints the report for one saved take without modifying it.
Passing these generated cases does not show that human playing is graded accurately.

`--load-test` covers the clip-audio retry used when macOS has not yet let GLoop read a
file, dropping results for a clip that is no longer selected, and the recorder's
phases and deadlines (`TakeSession.swift`). `--decode-timing <files…>` prints how long
each file takes to decode.

Tests can run against a copy of the data folder with `GLOOP_SUPPORT_DIR=<folder>`.
Preferences then use a separate domain named after that folder instead of
`local.gloop.player`. Implementation is in
`TakeAudio.swift`, `TakeAnalysis.swift`, `TakeExport.swift`, `TakeUI.swift` and
`TakeTests.swift`, with menu/test integration in `main.swift` and build/permission
configuration in `build.py`.

USB capture has been checked with an idle amp, not a human performance. Human
playing accuracy remains unverified. The public download section describes the
existing release; these 3.9 features are in the local development build.
