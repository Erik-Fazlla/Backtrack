# Backtrack

Offline trail recorder for Android. Record where you walk with no signal and
no internet, see it on an offline map, and follow it back to the start.
Save journeys to reuse later.

Everything stays on your phone: no account, no cloud, no tracking.

## Features

- **Record** your trail from GPS alone (works with no signal or mobile data).
  A GPS indicator turns green when the position is accurate enough to start.
- **Take me back / Follow** a trail: an arrow shows which way to turn, the
  distance left counts down, and the phone rings and vibrates if you leave the
  trail, also when it is locked. GPS can be 20 m off or late: always look
  around you too. Not yet tested on a long mountain walk.
- **Spoken directions** (optional, off by default): hear where the trail turns
  at a junction, with a voice stored on the phone.
- **Offline maps** (Protomaps `.pmtiles`), light or dark style, rotatable map,
  compass and a direction beam on your position. Full-screen map mode.
- **Library** of saved journeys with search, sorting and categories
  (Run, Hike, Walk, Bike, Other, plus your own with custom colours).
- **Map** of all saved journeys; tap a line to highlight it and fade the rest.
  Where trails overlap, step through them one by one.
- **3D view** of a journey on the real landscape: turn, tilt and zoom. Offline.
- **Elevation**: uphill / downhill totals and an elevation profile, corrected
  with real ground heights when a height file is installed.
- Optional snap-to-path display.

## Install

No download right now: the next version is being tested on real walks first.
Until then, build it from source (below).

Allow location and notifications. Recording keeps running with the screen off
(shown as a notification).

Android 7.0 or newer. Not on the Play Store.

## Offline maps

The app does not include map data. Cut a region from the free Protomaps
planet build with [`tools/cut_region.ps1`](tools/cut_region.ps1) (uses the
official `pmtiles` CLI), copy the `.pmtiles` file to the phone, then in
Backtrack open Settings (gear) -> Offline maps -> Import map file. Without a
map the trail still records and shows on a plain background.

For the 3D view and accurate altitude, make a height file the same way
(`cut_region.ps1 -Country GR -Terrain`) and import it too.

## Build from source

```
flutter pub get
flutter test
flutter build apk --release
```

Flutter 3.44 / Dart 3.12. See [docs/SPEC.md](docs/SPEC.md) for the design and
[docs/TESTING-ON-PC.md](docs/TESTING-ON-PC.md) for testing with recorded GPS logs.

## Credits

Map data © [OpenStreetMap](https://www.openstreetmap.org/copyright)
contributors, tiles by [Protomaps](https://protomaps.com).
Ground heights © [Mapterhorn](https://mapterhorn.com/attribution).
Maps drawn by [MapLibre](https://maplibre.org) (BSD). Map labels use Roboto
(Apache 2.0).

## License

© 2026 Erik Fazlla. [All rights reserved](LICENSE).
