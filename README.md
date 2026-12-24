# Peak Scout

Native iPhone app for scouting hiking areas with interactive 3D terrain, mapped trails, imported routes, elevation analysis, and foreground route recording.

## Current prototype

- Orbit, pan, pinch, and zoom around real 3D terrain rendered with SceneKit
- Terrain elevation from worldwide Mapzen/Tilezen Terrarium tiles hosted on AWS Open Data
- Optional satellite imagery draped over the terrain mesh
- OpenStreetMap hiking paths fetched live through Overpass API
- Place search through Apple MapKit local search
- Tap terrain to inspect elevation, slope, and coordinates
- GPS location display and foreground route recording
- Yosemite, Rainier, Zion, Tetons, and Banff starting areas

Planned core workflow: import GPX/TCX trails, inspect them on the terrain, scrub an elevation profile, and analyze meaningful climb/descent sections.

## Build

```sh
brew install xcodegen
xcodegen generate
xcodebuild -scheme PeakScout -destination 'platform=iOS Simulator,name=iPhone 17' build
```

Then open `PeakScout.xcodeproj` in Xcode and run on an iPhone simulator or device.

## Data and attribution

See [docs/data-sources.md](docs/data-sources.md). Elevation, imagery, and trail data retain their source licenses and attribution requirements.
