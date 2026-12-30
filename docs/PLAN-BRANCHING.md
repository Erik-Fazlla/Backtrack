# Plan: more than one destination in a journey

Status: waiting for approval. Nothing is built yet.

## The idea

You walk to peak 1 and press Take me back. On the way down you decide to visit
peak 2. The app records that too, and then leads you home over the trails you
walked, all in one journey.

```
              peak 1                 peak 2
                 \                    /
                  \  blue            /  blue
                   \                /
                    B--------------'      B = where you turned off
                    |
                    |  blue going, green coming back
                    |
                  start
```

Way home from peak 2: back to B, then from B to the start. Not over peak 1.

## How you use it

| Where you are | Buttons |
|---|---|
| Walking out | **Take me back**, Stop |
| Being led back | **New destination**, Stop |
| Walking to peak 2 | **Take me back**, Stop |
| Back at the start | **Save** |

- Take me back works while recording. Today you must press Stop first.
- New destination is one tap. You do not pick a place on the map: you just
  walk, and the app records. Off-trail and wrong-way warnings pause until you
  press Take me back.
- You can do this as often as you like: peak 3, peak 4.
- Pressed by accident: Take me back again. Guiding continues as before.
- Arriving at the start ends the recording, so the drive home is not recorded.
- Stop still works anywhere, and what you have so far can be saved.

## What you see afterwards

- Map and 3D: blue for going, green for coming back. The green line is thinner
  and drawn on top, so both stay visible where they overlap.
- Totals for the whole walk, plus distance going and coming back.
- Altitude chart over the whole walk, in the same two colours.
- Journeys you already saved keep their look and their numbers.

## How it works

1. **Parts.** A journey becomes a list of parts in the order you walked them,
   each marked going or returning.
2. **The way home stays one simple line.** At New destination, the line home is
   cut at B and the new part is added to it. Take me back follows that line in
   reverse. The guiding and the warnings that exist today can follow it as they
   are; no route search is needed.
3. **Where B is.** Your nearest place on the trail when you press the button.
   If you had already left the trail, the steps since you left it are included,
   so there is no gap in the way home.
4. **If the phone restarts or the app is closed by the system.** Parts and
   turn-off points are written to the recording file as they happen. Opening the
   app continues the recording, and the guiding if you were on the way back.
   Today the guiding is lost.
5. **Saving.** The database gets one new table for the parts (version 4). The
   app copies the old database first, as it did last time. Older app versions
   cannot open the new one.

## Build order

1. Parts and the way home (`lib/core`), tested first with made-up routes.
2. Recording that continues on the way back, and recovery after a restart.
3. Buttons on the Record and guiding screens.
4. Saving, then the map, details, chart and 3D in two colours.
5. Independent review, full tests, install.

## How it is checked

- Made-up routes: one branch, two branches, a branch from a branch, pressed by
  accident, pressed while off the trail, a trail that crosses itself.
- Your real walks joined into branched journeys: the way home must be complete,
  must not go over peak 1, and must cause no false warnings.
- App killed during every step, then reopened.
- A copy of a version 3 database upgraded with nothing lost.
- On the phone: a short walk with one turn-off, phone in the pocket.

## Risks

- Going and returning use the same GPS connection. When it was shared before,
  background GPS was lost, so this gets its own tests.
- If the trail to peak 2 comes close to the first trail nearer the start, the
  way home still goes back through B. It is safe, but can be longer.

## Not in this version

- Finding shortcuts, or paths you have not walked.
- Choosing a destination on the map.
- Following a saved branched journey out to a chosen peak. Following it back to
  the start works.
