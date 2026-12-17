# filet

![the opening: notes glint on a stream; a net drops, closes, and its knots become the title](screenshots/opening.png)

A net cast over the last two minutes of your playing. filet listens all
the time, without anyone pressing record. When a passage was good, press
K3: it finds, in what it just heard, the loop of 1, 2, 4 or 8 bars that
closes best, sets it on its tempo and plays it on, coming in where your
next bar would have. Play over it and press K3 again: another layer,
caught on the loop's bars. Every catch is written in a notebook; keep
the ones you like as files. No instrument at hand? The demo player lays
down a marimba riff, then a bass, then a reed, as a player would.

## Install

- **norns-js**: open the scripts store (the bag button, top right), find it on the *made for
  norns-js* shelf, press **get**, then **restart** when the page asks.
- **norns**: in maiden, `;install https://github.com/pinktentacle/filet`,
  then SYSTEM > RESTART once so its engine is loaded.

In a browser, the page asks to use the microphone the first time: filet
needs it to hear you (or use the demo player).

## Play

| | |
|---|---|
| K3 | on the net: catch the loop (then, over it: a layer) |
| K2 | the loops stop / go |
| K1 + K2 | drop the last layer |
| E1 | page: the net, the loops, the notebook |

**The net** — play. When it was good, K3. E2 the tempo (*heard*, or a
tempo you set), E3 the length (*the best*, or 1, 2, 4, 8 bars), K1 + E2
the beats in a bar, K1 + K3 let all the loops go (they stay in the
notebook). With loops playing, K3 catches what you played over them: the
bars of the loop's clock that end on the last bar line you played (if
you press just before a bar line, it waits for it).

While you play, the net page shows what is heard flowing in from the right, a line for each note, and the tempo it hears at the top.

![listening: what is heard flows in from the right, a dot for each note; the tempo heard above](screenshots/listening.png)

After K3, the stretch that was caught is the checked block at the bottom right; the screen says how many bars it is and at what tempo.

![K3: the net is cast on the stretch that closes best, and hauled up](screenshots/casting.png)

With loops playing, each one is a ring on the right that turns, with its length and the number of loops on the left. The stream goes on under them, with the bar lines of the loop.

![three loops, as rings that turn; the stream goes on under them, with the loop's bar lines](screenshots/loops.png)

**The loops** — E2 a loop, E3 its level, K1 + E3 its pan, K3 mute it,
K1 + K3 drop it. On the screen each line is a loop: its number and its length in bars, then its outline with a bright mark where it is now. A dotted line is free for the next one.

![the loops: each one's outline and where it is; level and pan](screenshots/mix.png)

**The notebook** — E2 a page, K3 bring it back (with the loops playing
if it fits their bars, else it starts anew), K1 + K3 keep it: a WAV
file that loops by itself, in `dust/data/filet/`. On the screen each catch is a page: its outline as a ring, its length and tempo, and when it was caught. The squares on the right are the pages, the white one is the page you see.

![the notebook: a page for each catch](screenshots/notebook.png)

**The grid** (64, 128 or 256): rows 1 to 4 are the loops (their outline
and where they are; a press mutes one), row 6 the notebook's pages (a
press brings one back), row 8 catches. On a 256 each of these rows is two
keys high.

**With speakers or headphones.** On headphones, each layer is added to
the others. With the microphone and **speakers** (the default), the
microphone hears the loops as well as you: a new layer then takes them
with it, and replaces them — sound on sound, as on a tape loop. Set
*you listen on* in the parameters.

**The way back.** The loop comes in in step with what you heard, not
with what the microphone heard: filet needs the time from the speakers
back to the microphone. *measure the way back* (in the parameters, with
speakers) plays a click and listens for it; or set it by hand (30 ms by
default).

## How it plays

**Hearing.** The microphone is written into a ring of two minutes, in
memory only. A spectral onset detector (with a second one on the lows)
marks each note or stroke, with where it is in the ring and how loud it
was. A quiet microphone (a phone's has no gain control of its own) is
heard as a loud one: what the detectors listen to is lifted from the
room's own floor, by 30 dB at most, and a note counts only if it stands
out of that floor, so the room's noise is not taken for one. A loop
caught from the microphone is brought to the demo player's level (-8
dBFS at its peak, raised by 40 dB at most, never lowered).

**The tempo.** Every pair of notes less than two seconds apart adds its
interval to a histogram: the autocorrelation of the notes, cheaply. The
beat is the interval that scores best with its double, under a broad
preference for moderate tempi (as in Ellis, *Beat tracking by dynamic
programming*, 2007).

**The loop.** For each length (1, 2, 4, 8 bars) and each note that
could begin it, so that it ends about when K3 was pressed, filet weighs:
how much the stretch is like the one before it (a figure played again
is a loop), how strong and low its first note is (a downbeat), whether
it is played through (no beat left empty, above all not the last),
whether its notes sit on a grid of sixteenths, and how close it ends to
the press. A longer loop wins when it repeats as well as a short one.
The exact length is read off the notes themselves (the first note of the
next turn, or of the last one), and both ends are put on the attack's
sample in the ring.

**The seam.** The loop is copied out with what was played just before
it; its last 20 ms are crossfaded into that, so it closes without a
click — in filet and in any file kept.

**The clock.** One clock, a bar long, runs for all the loops; each loop
is a whole number of its bars. It starts in phase with the playing the
first loop was caught from, so the loop comes in where your next bar
would have, and every layer is caught on its bars.

## Measured

Headless, with a simulated player at the microphone (a two-bar figure at
112 bpm, notes up to 8 ms early or late): the loop caught is two bars at
111.85 bpm, starts on the figure's first note, and its bar lines, as
heard, fall 3 ms from the player's. A layer played over it starts on
the bar line heard to the sample. The demo player (96 bpm): 95.9 bpm,
the loop's bar lines 0.4 ms from its own. The tempo finder alone: 72,
96 (with eighths), 128, 150 (in three) and 88 bpm found.

**In norns-js**, with the engine: the demo player caught three times, at
96.00 bpm when the loop took four bars, 95.8 when it took two
(its length then 10 ms long: two of the ear's steps), its next bars 0 to
10 ms from the loop's; a seam cut through a held reed
note shows no step (the sample-to-sample jump 0.0002, the highs around
it as anywhere else in the file). Level: RMS 0.06 with one loop and the
demo playing, 0.08 with three, peaks under 0.8. The engine at 3 % CPU on
average, 5 % at its peak. With a synthetic microphone (taps at -45 dBFS
in a -65 dBFS room): 26 notes heard of 26 (19 without the lift), at -55
dBFS 25 (9 without), the room alone none; a loop caught from it raised
35 dB, to -8 dBFS.

The demo's sounds are synthetic and a simulation is not a room: **your
playing is the real test**.

## Parameters

- **filet**: tempo (heard, or 40-240), beats a bar, loop length (the
  best, 1, 2, 4, 8 bars)
- **listening**: listening, listen to (the microphone, the demo player),
  you listen on (speakers, headphones), the way back (ms), measure the
  way back, mic gain, sensitivity, demo player level
- **loops**: level and pan of each
- **effects**: reverb, reverb size, compression, bass, treble, level

Nothing that was heard is written anywhere unless you ask: the ring and
the notebook live in memory; **K1 + K3** on a page writes that loop to
`dust/data/filet/loop-NNN.wav` (and a list of them, `notebook.lua`). The
pages kept come back in the notebook the next time. The settings are
kept in `dust/data/filet/`.

## Licence

MIT
