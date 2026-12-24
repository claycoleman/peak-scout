# Peak Scout

Native iPhone app for scouting hiking areas with interactive 3D terrain, mapped trails, imported routes, elevation analysis, and foreground route recording.

## Current prototype

- Orbit, pan, pinch, and zoom around real 3D terrain rendered with SceneKit
- Terrain elevation from worldwide Mapzen/Tilezen Terrarium tiles hosted on AWS Open Data, with bounded on-device caching
- Optional satellite imagery draped over the terrain mesh
- OpenStreetMap hiking paths fetched live through Overpass API, with tap-to-analyze elevation profiles
- Place search through Apple MapKit local search
- Tap terrain to inspect elevation, slope, and coordinates
- GPS location display and foreground route recording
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
