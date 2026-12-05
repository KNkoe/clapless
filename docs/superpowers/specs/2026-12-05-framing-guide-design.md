# Framing guide: grid lines and live position feedback

2026-12-05. Status: draft, waiting for approval.

Lines marked **(my call)** were filled in by the writer. Everything else was asked for or agreed.

## Intent

The user films alone with an iPhone and watches the shot in the Clapless Mac window. They want to
place the phone properly. They asked for grid lines on the Mac, and for the app to be smart enough to
say what is wrong with the current position, the way it already gives feedback on light.

## Goals

- Grid lines over the Mac's live picture.
- Live feedback on position that changes as the problem is fixed and never sits there stale.
- Two target positions: a **default** one that works right away, and a **custom** one the user saves
  from a shot they like.

## Non-goals (my call)

- No grid or tips on the iPhone's screen.
- Position never blocks the record button.
- No auto crop, zoom or reframing of the video.
- No more than one custom position.
- No sound or voice prompts.

## Anti-goals

- Anything from the guide appearing in `camera.mov`, the screen recording or the finished video.
- Tips that flicker, contradict each other, or send the user the wrong way.
- An interface that fights for attention (the app's "schematic" look: hairlines, square corners,
  spaced captions, Space Grotesk, video first).
- Noticeably more heat on the iPhone.

## Constraints

- Existing apps in this repo: SwiftUI, macOS 26 and iOS 26. Shared logic in `Shared/`, tested with
  `swift test`.
- The Mac receives a 540 px wide JPEG preview about 8 times a second (`iOS/CameraController.swift`).
- Live previews are mirrored on screen for both cameras. The files are never mirrored.
- All processing stays on the user's devices. No pictures of the face are saved, only numbers.
- The working tree already holds uncommitted teleprompter and pause work. Build on top of it and do
  not revert or commit it.

## Approaches

1. **The Mac does the thinking (chosen).** The Mac finds the face in the preview it already receives,
   using Apple's Vision framework. The iPhone only adds its tilt. Little extra work and heat on the
   phone, and grid, tips and saved position live in one place. Works only while linked, which is
   fine because the tips are read on the Mac.
2. **The iPhone finds the face** and sends position and tilt. Sharper input and maybe quicker, but
   more work and heat while filming 4K, and more change to the code that records.
3. Mac only, no iPhone change (dropped): the picture of a face cannot reliably show a tilted phone.

The user picked 1.

## What the user sees (my call on the details)

```
┌────────────────────────────┐
│ ■ READY           4K BACK  │
│                 LIGHT OFF  │
│        │        │  GUIDE   │
│ ───────┼────────┼───────   │
│ - - - -│- (oo) -│- - - -   │  eye line and target head outline
│        │        │          │
│ ───────┼────────┼───────   │
│        │        │          │
│ ⚠ Move to your right       │
│        [ SAVE POSITION ]   │
│        [ DEFAULT | MINE ]  │
└────────────────────────────┘
```

- A **Guide** tag joins the lens and light tags. It turns the whole guide (grid, target, tips) on and
  off. It is on by default and the choice is remembered. A menu item does the same.
- When on: faint rule of thirds lines, a dashed eye line, and a faint head outline where the face
  should be for the active target.
- **Save position** stores the current shot as the custom one and makes it active. It is available
  only while a face is seen. It averages about one second, confirms briefly, and saving again
  replaces the old one.
- Once a custom position exists, a **Default | Mine** switch picks the target. The choice and the
  saved position survive a restart.
- One position tip at a time, in its own row at the bottom of the existing warnings box. Other
  warnings keep their two rows above it. The position tip is never folded into the "+N" count.
- When everything is within tolerance, the tip is replaced by a small green **Position good** mark.

The guide is hidden while a take is starting, recording or saving, while there is no live picture,
and while the takes list or another sheet covers the picture.

## What is measured

| Measure | From | Default target (my call, to be tuned on the real phone) |
|---|---|---|
| Eye midpoint, across | face in preview | centre |
| Eye midpoint, down | face in preview | 34% from the top (the eye line in `Mac/Placeholder.swift`) |
| Face width | face in preview | about 32% of the frame width |
| Roll (leaning sideways) | iPhone motion sensor | level |
| Pitch (camera aimed up or down) | iPhone motion sensor | straight ahead |

A custom position stores all five. Pitch is stored as where the active camera is aiming, so the same
saved position makes sense with the front and the back camera **(my call)**. With several faces, the
largest one counts.

## Tips (my call)

Checked in this order; only the first failure is shown.

| Problem | Tip |
|---|---|
| No face for about 2 s | Can't see your face |
| Roll off by more than about 2° | Phone is leaning: straighten it (a level line on the picture shows which way) |
| Pitch off by more than about 5° | Aim the camera a bit higher / lower |
| Face too small / too big | Move closer / Move back |
| Face left or right of target | Move to your right / left |
| Eyes below / above target | Lower / Raise the phone a little |

- Left and right are the user's own left and right, matching the mirrored preview.
- A tip appears only after the problem has lasted about a second, and clears only once the value is
  clearly inside tolerance, so it does not flicker at the edge.

## Phone and link

- The iPhone reads gravity from Core Motion and sends roll and pitch a few times a second, only while
  linked and ready.
- A new Mac with an older iPhone app still gives grid and face tips, skips the tilt tips, and says in
  the guide that updating the iPhone app adds tilt. An older peer must not lose the link because of
  the new data.
- Both apps need to be installed again.

## Command line

`status` from `scripts/clapless` gains a `framing` entry: guide on or off, which target, and the
current tip or "good" **(my call)**.

## Checking it

- The rules (targets, order, tolerances, anti-flicker, left and right under mirroring) live in
  `Shared/` as plain code with tests.
- Only the real iPhone and Mac can confirm: tilt signs on both cameras, direction words, tolerances,
  the default face size, and that the phone runs no hotter. The user's recorded files must show no
  trace of the guide.

## Left to the builder

Which Vision request to use, how often to run it (skipping frames while busy is fine), how to estimate
eyes when landmarks are missing, exact line weights and placement within the existing look, file and
type names, and the wire format for tilt.
