# Clapless

An open-source iPhone camera and Mac recorder that make one take without a clap. The iPhone
films you in 4K, the Mac records the screen and your microphone, the camera file comes to the
Mac over an encrypted link on your own network, and the two are matched by sound.

Part of [Reel Studio](https://github.com/KNkoe/reel-studio), which turns the takes into
finished vertical videos.

**State:** early. Camera, screen and microphone takes with verified transfer and sound
matching have worked on one set-up (an M1 Pro Mac and one iPhone). Recording a single app's
window is new: it builds and its sums are tested, but it has not been tried in a real take.
Editing inside the app is new: it hands the take to a command-line agent and a video skill.

## You need

- An Apple silicon Mac with Xcode, on macOS 26 or later (built on macOS 27.2).
- An iPhone on the same Wi-Fi, and an Apple Account signed in to Xcode (free is enough).
- For sound matching: `uv`, `ffmpeg` and the `panel-reel` skill from Reel Studio, linked with
  its `scripts/setup.sh --link`. Cloning Reel Studio with `--recurse-submodules` gets both.

## Use it

1. `scripts/setup.sh` writes your signing team into `Config/Local.xcconfig` (never committed).
2. `scripts/mac.sh` builds the Mac app into `~/Applications` and opens it.
3. `scripts/phone.sh` builds the iPhone app and installs it. Free signing lasts 7 days; run it
   again after that. The iPhone needs Developer Mode on and your certificate trusted.
4. Open Clapless on the iPhone (unlocked, on the same Wi-Fi). Pair once: both screens show the
   same six digits.
5. The first time, click **Allow** on the screen row, switch Clapless on under Screen Recording,
   then quit and reopen it.
6. Pick a microphone, or leave it on **Mac default**, which follows System Settings. If the one
   you picked is off, the Mac's default stands in and the window says so; if a microphone drops
   during a take, the sound carries on from the next one. Then press the red button. It asks what to record: a whole screen, one
   app's window, or no screen. The last answer is already picked, so Return starts the take.

Takes are saved in `~/Movies/Clapless/<date_time>/`: `camera.mov`, `screen.mp4`, `mic.m4a`,
`take.json`. The screen and mic files begin at the same moment; the camera is matched to them
by sound. The iPhone keeps its own copy of every take until you delete the take: the bin button in
the Takes list removes it from the Mac (at once, or by way of the Trash) and from the iPhone, the
next time it connects if it is away.

Record only people who have agreed to it, and check what is on your screen before you share
a take.

## Editor

Clapless shows one thing at a time: the recorder or the editor. **Record | Edit** at the top middle
of each switches (⌘1, ⌘2). When a take stops, its editor opens (switch this off under **Take → Open
Editor After Each Take**; **Edit** in the Takes list, ⇧⌘E or `scripts/clapless edit [TAKE]` open it
later).

- **Middle:** the camera, the screen and every finished version. **Play** (⌘P) hides everything
  else; click, Space or Esc to come back.
- **Bottom:** the video's frames. Click for a moment or drag across a stretch, then write a comment.
- **Right, Edit tab:** the style, agent and model behind one menu, notes for the agent, comments and
  **Edit** (⌘E). While it edits, a spinner and what the agent is doing now.
- **Take tab:** what the take holds, media you add (drop it on the panel; it is copied into
  `<take>/edit/media/`), **Record more…** to carry the video on with another take, and **Delete take…**.
- **History tab:** every edit, its summary, project folder and log.
- **Library** (⌘L) lists every take, to open or delete one. Deleting the take in the editor stops its
  edit and goes back to recording.

A style is a skill that edits whole videos (with anything you want added to it). The first one found
of `reel` and `panel-reel` is the default; **Add a style…** adds more. Agents found on your PATH are
offered: Claude Code (Sonnet 5.5 by default), Codex and OpenCode, with their models, and Ollama
models under "On this Mac". The last choice is remembered.

In the Mac editor, choose **Background** before starting an edit. **Style default** follows
the selected skill. **Live Studio** gives the agent a Blender set for Reel's portrait
presenter shots. **Original camera** asks it to keep the recorded room. The choice stays
with the take. Each studio run gets the Blender set script, studio image, animation script, monitor clip
and room configuration. The monitor plays a cropped, accelerated version of
[Rotating Blue Marble](https://svs.gsfc.nasa.gov/3639/) by Adam Martin, NASA Scientific
Visualization Studio, with Blue Marble data courtesy of Reto Stockli (NASA/GSFC).
The editing agent applies the choice during rendering, so the source preview stays unchanged.

**Edit** starts the agent in the background, unattended and with your own user's rights (it does
not stop to ask permission for each command), in `~/Movies/Reels`. It never stops to ask questions:
what it would have asked goes in its summary. It carries on if you close the window or quit
Clapless, and you are notified when the video is ready. A take still arriving or still being lined
up waits, then starts by itself. After a video is ready, **Revise** sends your new comments and
notes to the same project as a new version. A run ends as soon as its result is written: Clapless stops the agent
then, even if it would carry on. Each run's prompt, log and result are in
`<take>/edit/runs/<n>/`.

## Framing guide

Over the live picture, the Mac window draws rule of thirds lines, an eye line and a faint head
outline showing where your face should be. The Mac finds your face in the preview (nothing is sent
anywhere and no picture is kept), the iPhone says how it is held, and one tip at a time tells you
what to fix: straighten or aim the phone, move closer or back, move left or right, raise or lower
the phone. **Position good** means you are there.

- The guides are on to begin with. **Framing guides** under the gear at the top, or ⌘G, turns the
  lines and tips on and off, and the choice is remembered.
- The **Default** position is face in the middle with your eyes about a third from the top. Set up
  a shot you like and press **Save position** to keep your own; **Default | Mine** switches.
- The guide goes while a take is recording and is never in your files. It never stops a take.
- Tilt tips need the iPhone app from the same version; an older one still gets the face tips.

## Teleprompter

The lines button at the top of the Mac window (or ⌘T) opens a floating script window. It stays on
top as you move between desktops and full-screen apps, and clicking it does not bring Clapless
forward or take the keyboard from the app you are showing. Drag it by the text or the top strip, and
resize it from its edges; it remembers where it was.

- **Scripts:** **Open** a `.md` or `.txt` file (it starts in `~/Movies/Scripts` if that exists) or
  **Paste** text. The last one comes back next time, and a file is read again when it changes.
  Open is off during a take, because the file window would be recorded.
- **What is shown:** if lines start with `SAY:`, only the spoken text: each `SAY:` line and what
  follows it, up to the next `SHOW:`, `VIEW:`, `LINK:` or heading. Otherwise the whole text, with
  Markdown symbols removed. A `## Cue card` section adds a switch between script and cue card.
- **Scrolling:** play and pause, back to top, speed in words a minute (140 to begin with) and text
  size. Scroll by hand at any time and play carries on from there.
- **Keys,** from any app, while the teleprompter is open: ⌃⇧⌘P play or pause, ⌃⇧⌘[ slower,
  ⌃⇧⌘] faster, ⌃⇧⌘T back to top. Point at a button to see its key. They need no Accessibility
  permission.
- **Staying put:** keeping the window still while desktops are swiped uses window-server calls that
  Apple does not document (`Mac/HoldStill.swift`). It then also covers menus, Spotlight and
  notifications that open where it sits. Without those calls it is still on every space and under
  those, but it vanishes while two full-screen spaces slide past.

Clapless leaves all of its own windows, this one included, out of its screen recordings. It also
asks macOS to keep the window out of other captures. On macOS 27.2 the system's screenshots and
screen recording, and a ScreenCaptureKit screenshot that excluded nothing, did not show it. Do not
count on that: other recorders and other macOS versions may.

## Teleprompter audio mode

Open the single teleprompter with ⌘T. In its gear menu, turn **Audio** on for
spoken cues or off for ordinary scrolling text. Both use the same current script,
saved library, window and font size. Previous audio drafts and saved scripts
are migrated into the library; existing loaded visual scripts stay loaded.

- Open a .md or .txt file, paste from the clipboard, or use the pencil editor.
  Save a named script to the library. Audio splits the selected script into short cues.
- Select connected headphones as the Mac output. Native speech is rendered to PCM
  and sent to a CoreAudio queue explicitly bound to the headset. Speakers and
  unknown output devices are refused. Soundcore R50i is recognized by model name.
- In the gear menu choose manual or auto mode, voice, speech speed and response pause.
  Manual mode waits for Next; auto mode uses cue length to pace the response.
- Enable **Start with recording** to opt into automatic cue playback for a take.
  Missing script or headphone output blocks that automatic start. Audio off never
  requires headphones. Switching modes pauses playback. The first cue plays when
  the iPhone confirms recording; stopping the take stops speech.
- Resize the same window by dragging its edges, and use the text-size buttons.
  Headphone route changes or sleep pause speech. Reconnect and press Play to resume.

The screen recorder does not capture system audio, and the speech is not digitally mixed into
the microphone or camera tracks. Acoustic bleed is still possible with loud or open headphones:
use a sealed earbud at low volume. A hardware-specific playback and isolation check is required
before relying on it for a take. Calls that do not disrupt the audio route or recording cannot
be universally detected by macOS; use Pause for those.

### Manual audio prompt checks

1. Build and open the Mac app with `scripts/mac.sh` (stop any active take first). Connect
   headphones to the Mac, select them as output, open ⇧⌘T, paste two short sentences and one
   long sentence, split, edit, save and reopen the app. Check draft and named script persistence.
2. Preview in Manual mode. Check that speech ends before **Your turn**, Next advances,
   Previous and Repeat replay the correct cue, and Pause stops output. Check that a different
   installed voice and speed change playback.
3. Switch to Auto. Compare a two-word cue with a longer cue; increase the pause multiplier.
   Check that the next cue waits for the response window and the final cue finishes.
4. With no headphones selected, enable audio prompting in the recording chooser. Confirm a
   visible warning, that recording is blocked, and that switching prompting off restores the
   ordinary recording flow. Check empty script, permission-denied and disconnected-phone states.
5. With headphones connected, start a short camera and screen take with audio prompting enabled.
   Confirm the prompt only begins after recording starts. Disconnect the headphones mid-cue
   (and try an incoming call or sleep); ensure no sound switches to speakers and the prompt
   pauses. Reconnect, press Play, and stop the take during a cue and during the repeat window.
6. Listen to the saved Mac mic and iPhone camera tracks, including the moments when you were
   silent while the cue played. Confirm no audible prompt or bleed. Inspect the screen file for
   absence of prompt audio and the prompt panel. Repeat with each headset you intend to use.

## Command line

`scripts/clapless status | start | stop | takes | mic NAME|default | lens back|front | light off|low|medium|high | disconnect | connect | speedtest [MB] | direct on|off | screen on|off|full|app NAME | apps | sync [TAKE] | prompter show|hide|play|pause|top|status|load PATH`

## Light

**Light** in the Mac window turns on the iPhone's flashlight (back camera only), at low, medium or
high. Set it before a take: it is locked while recording. It goes out when the Mac disconnects or
you switch cameras. It warms the phone, and iOS may turn it off if the phone gets hot.

## Heat

Between takes the iPhone's camera runs at 15 frames a second (takes are 30). With a Mac
connected the phone's screen goes black after 20 seconds; tap it to see the picture. After
three minutes with no Mac and no touch the camera switches off, and after five Clapless closes itself.

**Disconnect** in the Mac window stops the iPhone's camera and light at once and closes Clapless on
the phone 90 seconds later (tap the phone to keep it open). A take still being sent is let through
first. A take being recorded is never cut off. To film again, open Clapless on the phone and press
**Connect**. Closing ends the app's process, which suits a personal app but not the App Store.

Each `take.json` notes how warm the iPhone got.

## Limits

iOS stops the camera when Clapless is in the background or the phone is locked, so open the
app once per session and leave it on screen.

## Tests

`swift test` covers pairing, the encrypted link, segments, checksums, the camera, microphone
and screen files, the pre-take warnings, the framing guide's rules and the teleprompter's script reading and speed, using
made-up pictures, sound and text.

## Contributing

Issues and pull requests are welcome, especially reports from other Macs and iPhones. Never
commit recordings or signing settings.

## Licence

The code is [MIT](LICENSE). The bundled fonts are under the SIL Open Font License; their
licence texts sit beside them in `Resources/Fonts` and `design/earlier-fonts`.

### Pause and resume a take

During a recording, click Pause beside the stop button (or press ⇧⌘P).
Resume continues the same take. The elapsed recording time excludes pauses.
Camera, phone scratch sound, Mac mic and screen use synchronized host-clock
boundaries and remove the paused time from their file timestamps. The preview
remains live. An in-progress teleprompter pauses and resumes with the take.
Both apps must support the pause protocol; if the phone fails to acknowledge
a scheduled change, the Mac stops the take rather than silently desynchronizing.
The status stays at recording internally while paused, with a separate paused flag.

### Manage local takes

Open Takes, choose Select, and check individual takes or Select all. Delete
selected offers permanent deletion or Move to Trash, with a count and combined
size. Explicit deletion also requests removal of the corresponding iPhone copies;
takes still being recorded or checked cannot be selected. Folders removed
outside Clapless disappear from the list automatically, without requesting
deletion of the phone backup. Returning a valid take folder restores its row.
