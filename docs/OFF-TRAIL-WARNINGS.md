# Off-trail warnings

Rules: `lib/core/trail_alarm.dart`. Guiding: `lib/services/trail_follower.dart`.
Buzz and lock-screen text: `lib/services/guide_alerts.dart` and `GuideAlerts.kt`.

## What went wrong on 2026-12-30

- **Silent in the pocket.** geolocator has one GPS stream for the whole app and
  the first listener decides its settings. The foreground-only warm-up was
  still listening when Take me back started, so guiding got a stream that
  stopped with the screen. The phone's history showed no foreground service
  after the recording was stopped. `TrailFollower` now ends the warm-up first.
- **Late.** "More than 30 m for 10 s" spoke up at about 45 m at walking speed.

## What went wrong on 2026-12-31 (0.4.1)

GPS and guiding ran with the phone locked, and Android reports that the motor
ran at full strength for 5.6 s at 31 m. The walker did not feel it. The first
warning they noticed was the repeat 30 s later, the first one with sound, at
62 m. So a buzz alone does not count as a warning: every warning now sounds
from the first time on.

Checked afterwards with 0.4.2 on the locked phone (Location switched off by
cable): the alarm sound was heard with the screen off. A warning that ends after
a few seconds can still be missed, so from 0.4.3 the strong ones ring like a
phone call until they are noticed.

## Rules now

| Warning | When | Buzz |
|---|---|---|
| Leaving the trail | more than 20 m from every part of the trail for 2 s | 1.5 s of alarm sound, two of 0.9 s; at most once a minute |
| Off trail | more than 30 m for 2 s | **rings until noticed**: alarm sound with five long buzzes, over and over |
| Wrong way | 40 m further from the goal while on the trail, again every 100 m | **rings until noticed**, twelve quick buzzes |
| No GPS | no usable position for 60 s, or Location switched off | **rings until noticed**, one buzz of 3.5 s; again every 5 minutes |
| Back on trail | within 15 m, or within 20 m for 15 s, after a warning | two light |
| Arrived | within 15 m of the goal; guiding and GPS end | short, short, long |

Noticed means any of: Silence on the lock-screen message, the message swiped
away, the phone unlocked, Backtrack opened, 8 m closer to the trail for three
positions in a row, back on the trail, 20 m back the right way, GPS back, or
guiding stopped. After Silence, unlocking or opening the app the same warning
stays quiet for 60 s; still off the trail and not coming closer, or 10 m further
the wrong way, it rings again. No GPS rings again after 5 minutes.
With Backtrack open on the screen a warning plays once (4 s of sound, about 5 s
of buzz) and does not ring; off the trail it repeats every 15 s.

The phone's motor already runs at full power, so stronger means longer. Sound
uses the alarm volume and also plays when the phone is on silent. Guiding starts
with 1.5 s of it, so you hear whether the alarm volume is up.

- With a GPS accuracy worse than 10 m, the distances grow by the difference.
- Starting more than 100 m from a saved trail: no warnings until you reach it.
- A trail that passes the same place twice: you stay on the part you were on
  until another part is 10 m closer.

## The arrow, and which way you face

Code: `lib/core/steps_back.dart`, `trail_guide.dart` (`aimPoint`),
`lib/core/facing.dart`, `PhoneDirection.kt`.

- **On the trail** it points up to 30 m further along it.
- **Off the trail** (more than 15 m) it leads back the way you came, shown as a
  dashed line: that ground is known to be walkable. 8 m closer by another road,
  or a detour of over 150 m and three times the straight line, and it points
  straight at the line instead. The banner says which of the two it is.
- Until 0.5.2 it always aimed 30 m further along the trail. On the walk of
  2026-12-31 that was a median of 52 degrees away from the roads walked, now 13;
  `test/real_arrow_test.dart` measures both.
- **Facing** is true north, from Google's orientation when the phone has it.
  On the evening walk of 2026-12-31 it was closer to the way walked than our
  own reading (median 5 against 7 degrees, near iron 14 against 24).
- The magnetic field is compared with the one expected here. Up to 25 %
  strength and 12 degrees dip off is good, up to 40 % and 18 degrees usable,
  beyond that disturbed. The first limits (25 % and 12) hid the arrow for more
  than half of that walk; `test/real_compass_test.dart`.
- **While disturbed the gyroscope carries north on** (`heading_keeper.dart`): no
  magnet can bend it. It learns north from the good compass or from the way you
  walk, and counts as 10 degrees less sure per minute.
- A compass that disagrees with the way you walk by over 50 degrees for 5
  positions is not used until it agrees.
- Old readings are dropped: walking direction after 3 s, compass after 2 s, and
  no arrow at all without GPS.
- Your own steps are used only while the alarm says off trail, and not across a
  GPS gap: that ground was never seen.
- Logged with every position: aim, compass, its error, Google's own estimate.

## The position

- The start keeps following the GPS until you walk off, for at most 90 s and
  10 m, never after a gap or restart: phones claim 3 m while they still creep
  5 to 7 m. "GPS ready" also needs the creeping to stop.
- While walking, the GPS chip's own speed and direction carry the position
  forward between readings.
- **The phone's accuracy number is not to be trusted.** On that walk the GPS lay
  9 to 11 m beside the trail for over a minute while claiming 3 m, then jumped
  back while standing still. No app can see that at the time, so the blue
  circle is never drawn smaller than 10 m.
- The dot is not pulled onto the trail: that would hide that you left it.

## The position runs behind (0.7.1)

Walk of 2026-12-31, evening: warned at 23 m by the phone's reckoning, really at
about 40 to 45 m. The gyroscope shows the phone standing still from 325 s on,
while Android's blended position went on "walking" from 29 to 45 m, at a claimed
1 m/s and an accuracy of 3 m. Our own smoothing added at most 2 m and the
delivery 0.1 s, so the delay is in the position Android hands out.

- `ChipGps.kt` / `chip_gps.dart` read the GPS chip directly, next to the blended
  position, while recording or guiding.
- Only for the warnings, and only to make them come sooner: once the blended
  position is 8 m off the line, the chip counts if it is further off (25 m more
  at most, accuracy 12 m or better, not older than 3 s). On the line a stray
  chip can not raise an alarm.
- The dot and the recorded line still use the blended position. **Not proven
  yet:** no walk has compared the two. The next one logs both, with the steps
  walked, in `sessions/chip_<time>.jsonl`; if the chip is better, the line
  should use it too.

## Stop is a pause (0.7.0)

People press Stop on the peak and decide on the way down to go on to another
one. So the journey is over only when you are back at the start, when you begin
a new one, or 16 hours after its last point.

- After Stop, **Take me back** records the way home into the same journey and
  **Go further** records the way on. On the way home New destination works as
  always. Saved already: the journey in the Library is updated.
- If recording goes on more than 20 m from where it had ended (also after the
  phone closed the app), the way in between is marked as not recorded: dashed
  on the map, not counted in the distance.
- Guiding across such a part: a message once, the arrow points to where the
  trail goes on, and the off-trail limits are wider by half the length of the
  part (75 m at most), because the straight line is only a guess. "Wrong way"
  comes when you get 80 m further from where the trail goes on. On
  the recorded trail the normal limits count again.

## Saying what is going on (0.7.2)

- The Record screen always says whether you are warned: "Recording - warnings
  off", "Taking you back - warnings on" or "Stopped - not recording".
- Buttons say what you get: Take me back "With warnings", Go further "No
  warnings" (was Continue), New destination "Warnings stop". Green and blue are
  the colours of the lines they draw.
- The key to the lines shows only the kinds that are on the map.
- "How Backtrack works" opens once by itself, then from the ? button.

## Every way is drawn once (0.8.0)

- The GPS strays 9 to 11 m, so the same street walked twice gave two lines. A
  way within 15 m of a line already drawn is not drawn again
  (`lib/core/drawn_once.dart`). Green is only for new ways on the way back.
- For the eye only: recorded points, distance, arrow and warnings do not use it.
- Limits of 10, 12, 15 and 20 m drew the recorded walks almost the same.
- The price: real paths closer than 15 m are drawn as one.

Walk of 2026-12-31 18:25 (0.7.3): first warning at 21 m on the blended position
and 24 m on the GPS chip, stopped at 32 m; the way back and the second
destination gave no false warning, and guiding ended by itself at the start.

## Checked on real walks

Every recorded walk replayed backwards gives no warning. Different walks on the
same streets: real departures were warned at 28 to 36 m instead of 45 to 49 m,
with one short false nudge (22 m).

## Log

Guiding writes `sessions/follow_<time>.jsonl` on the phone: the trail, every
GPS reading with distance off the trail and distance left, and every warning.

## Limits

Guiding ends if the app is swiped away from the recent apps. If Location is
switched off, it restarts when Backtrack is opened again (Android rule).

## GPS strays left out of the line (0.12.1)

On the walk of 2027-01-02 the GPS chip itself landed up to 31 m away between
houses, was more than 15 m off for 25 seconds and claimed 3 m all the time. The
same place was right 14 minutes later. The phone hears only one GPS frequency
(L1), so reflections are hard for it to tell.

- `lib/core/jump_check.dart`: a position that moves 5 m further than the speed
  explains is a jump. What follows is kept aside. Back within walking distance:
  it was a stray and is left out. Not back within 50 s, or after 20 m of walking:
  everything is recorded as it came, so a bend is never cut off. Take me back and Stop do not wait.
- Meanwhile the dot stays where the speed says you are, with a larger circle.
- A jump of more than 8 m no longer counts as walking.
- **Warnings do not use it.** They take every position, so they can not get
  later. Ten recorded walks replayed with and without it
  (`test/real_jump_test.dart`): every warning at the same second.
- At that place the line was 27 m off at worst, now 18 m; more than 10 m off
  for 21 % of the way there instead of 35 %. Other walks: about the same.
- A slow slide of 5 to 15 m looks like walking and can not be recognised.
- Trusting the movement more strongly everywhere was tried and made most
  walks worse.
- `sessions/chip_<time>.jsonl` now also holds satellites seen, in use and high
  in the sky, their strength, and whether the screen was on.

## Spoken directions (0.12.0)

Code: `lib/core/trail_cues.dart` (where), `trail_talk.dart` (what and when),
`lib/services/trail_voice.dart`, `Voice.kt`. A switch on the guiding screen, off
by default. **The alarm stays the warning.** The voice only listens to the
guiding: when it fails, guiding and alarms go on, and it is silent while an
alarm sounds and cut off when one begins.

- It speaks at junctions on the offline map, and at bends of 50 degrees or more
  where the map shows no path. A bend with no other way to go stays silent.
- About 35 m early, because the GPS runs late, and as "the trail goes left",
  never "turn left": look first.
- "On the trail. 1.6 kilometres left." after 3 minutes without a word.
- Off the trail: how far, and "Go back the way you came" when those steps are
  known. Left, right, ahead or behind only when the walking direction is known;
  on the recorded walks it was unknown half the time, so no clock directions.
- Nothing about turns in a part that was not recorded.
- It uses an English voice stored on the phone and the alarm volume. Without
  such a voice the screen says so.
- Every sentence is logged in `sessions/voice_<time>.jsonl`.
- Replayed on two real ways back (`test/real_voice_test.dart`): four turns, all
  to the right side. **Not proven yet:** hearing it in a pocket or in wind, and
  a mountain trail.

## The phone holds you to the street (0.13.0)

On the walk of 2027-01-02 17:00 two warnings were false and the line showed a
corner nobody walked. The GPS of the Redmi Note 13 Pro+ itself keeps the walking
direction at that of the street: exact whole degrees, repeated every second, and
the position slides along with it, up to 31 m from the real path. We do not know
which part of the phone does this. A phone that only reports whole degrees is
never judged this way and keeps the strict limits.

- The recorder marks points while the direction is held and 15 s after. The
  marks are saved with the journey.
- Within 25 m of a mark the limits are 35 m (left the trail) and 45 m (clearly
  off) instead of 20 and 30 m.
- **Not when you walk straight away from the trail**: when at least 85 % of the
  last 20 m led away from it, the strict limits count until you are back.
- No "slightly left/right" is spoken there. Corners of 50 degrees and more are.
- Replayed on all 11 recorded walks: both false warnings gone, every real
  departure told at the same second as before.
- The price: drifting away from a street at a slant is told at 35 m, not 20 m.
- The line itself is not better. `gnss_*.csv` now keeps what every satellite
  measured (first 2 hours, last 5 recordings) and `chip_*.jsonl` how far you
  turned, to find out whether a position without the street is possible.
