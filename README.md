# Peak Scout

Native iPhone app for scouting hiking areas with interactive 3D terrain, mapped trails, imported routes, elevation analysis, and foreground route recording.

## Current prototype

- Map-style camera: one-finger pan, pinch zoom, two-finger rotate and tilt, clamped above the horizon
- Continuous terrain streaming: panning toward an edge prefetches neighboring elevation, imagery, and trails, then recenters seamlessly mid-pan
- Zoom-dependent level of detail: pinching in reloads terrain at higher resolution (down to roughly 20 m per mesh vertex); pinching out widens coverage
- Terrain elevation from worldwide Mapzen/Tilezen Terrarium tiles hosted on AWS Open Data, with bounded on-device caching
- Optional satellite imagery draped over the terrain mesh; edges dissolve into atmospheric haze under a sunny sky dome
- Named mountain peaks from OpenStreetMap rendered as floating billboard labels with elevations
- Slope-shading mode color-codes terrain steepness for scouting strenuous sections
- Offline area packs: download elevation, imagery, and trail data for the visible region, pinned against cache eviction for backcountry use
- OpenStreetMap hiking paths fetched live through Overpass API, with tap-to-analyze elevation profiles
- Place search through Apple MapKit local search
- Tap terrain to inspect elevation, slope, and coordinates
- GPS location display, foreground route recording, north compass, and reopening where you left off
- Yosemite, Rainier, Zion, Tetons, and Banff starting areas

- Import GPX/TCX routes exported from AllTrails, Gaia, CalTopo, Garmin, or other hiking apps
- Center terrain on imported routes, render them along the 3D terrain, and inspect a bundled Mist Trail sample
- Scrub an elevation profile while a blue position marker moves along the route in 3D
- Compare total, meaningful, and big-climb elevation analysis modes with gain/loss and strenuousness-colored sections
- Build custom point-to-point or loop routes from tapped waypoints, reorder them, and route across connected OpenStreetMap trails when possible
- Save imported, built, analyzed, or recorded routes in a local on-device library and share active routes as GPX

## Build

```sh
brew install xcodegen
xcodegen generate
xcodebuild -scheme PeakScout -destination 'platform=iOS Simulator,name=iPhone 17' build
```

Then open `PeakScout.xcodeproj` in Xcode and run on an iPhone simulator or device.

## Data and attribution

See [docs/data-sources.md](docs/data-sources.md). Elevation, imagery, and trail data retain their source licenses and attribution requirements.
