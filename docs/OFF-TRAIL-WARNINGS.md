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

## Rules now

| Warning | When | Buzz |
|---|---|---|
| Leaving the trail | more than 20 m from every part of the trail for 2 s | 1.5 s of alarm sound, two of 0.9 s; at most once a minute |
| Off trail | more than 30 m for 2 s, then every 15 s unless you come 8 m closer | 4 s of alarm sound, five long (5.6 s) |
| Wrong way | 40 m further from the goal while on the trail, again every 100 m | 4 s of alarm sound, twelve quick (5 s) |
| No GPS | no usable position for 60 s, or Location switched off | 4 s of alarm sound, one of 3.5 s; again every 5 minutes |
| Back on trail | within 15 m, or within 20 m for 15 s, after a warning | two light |
| Arrived | within 15 m of the goal; guiding and GPS end | short, short, long |

The phone's motor already runs at full power, so stronger means longer. Sound
uses the alarm volume and also plays when the phone is on silent. Guiding starts
with 1.5 s of it, so you hear whether the alarm volume is up.

- With a GPS accuracy worse than 10 m, the distances grow by the difference.
- Starting more than 100 m from a saved trail: no warnings until you reach it.
- A trail that passes the same place twice: you stay on the part you were on
  until another part is 10 m closer.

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
