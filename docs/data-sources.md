# Data sources

Peak Scout uses public data sources that can be loaded directly by a native app.

## Elevation terrain

**Source:** Mapzen/Tilezen Terrain Tiles, hosted as an AWS Open Data bucket  
**Endpoint:** `https://elevation-tiles-prod.s3.amazonaws.com/terrarium/{z}/{x}/{y}.png`  
**Coverage:** worldwide, zoom levels 0–15 depending on source coverage  
**Format:** 256×256 Web Mercator PNG tiles. Elevations are encoded as:

```text
(red * 256 + green + blue / 256) - 32768
```

The app stitches a tile matrix around the selected area, bilinearly samples it into a mesh grid, keeps a bounded decoded-tile memory cache, and persists downloaded tiles in an on-device disk cache for repeat/offline use.

Attribution and source lineage: <https://github.com/tilezen/joerd/blob/master/docs/attribution.md>

## Trails

**Source:** OpenStreetMap  
**Endpoint:** `https://overpass.nextgis.com/api/interpreter`
**Query:** hiking-oriented ways such as `highway=path`, `footway`, `track`, `bridleway`, and `steps`, plus hiking routes where present.

Trail metadata uses OSM tags including `name`, `sac_scale`, `surface`, and `trail_visibility`. Responses are cached on device as an offline fallback. OSM data is © OpenStreetMap contributors and available under ODbL. Public Overpass infrastructure is best-effort; a production app should use a paid/self-hosted endpoint or preprocessed regional trail extracts.

## Imagery

**Source:** Esri World Imagery tile service  
**Endpoint:** `https://services.arcgisonline.com/ArcGIS/rest/services/World_Imagery/MapServer/tile/{z}/{y}/{x}`

The prototype uses this imagery only as a draped visualization layer and displays attribution in the interface. Before distribution, review Esri's current terms of use and consider replacing this with Apple MapKit imagery or a licensed commercial imagery provider.

## Places and geocoding

**Source:** Apple MapKit local search. No separate geocoding key is required.

## Privacy and tracking

Location is used only on device in the prototype. Route recording currently works while the app remains in the foreground; reliable background hike recording requires a native background-location mode and explicit product privacy review.
