# Telescope Control Framework (Processing 4.x)

Single-file **Processing (Java mode)** UI for browsing astrophotography frames and driving an **Alt/Az telescope mount** over HTTP. Includes image viewport tools (zoom/pan/rotate, auto-stretch, blink), click-to-offset nudges, a status sidebar, and optional plate-solving via **ANSVR**.

> This README documents the code as provided (a single `.pde` sketch). Some panels referenced in the sketch (e.g., `GuidePanel`, `CameraDerotatorPanel`) may live in sections not included in the snippet—treat those as optional modules.

---

## Features

### Image Viewer / Analysis
- Directory-based image browser with **auto-rescan** for new frames
- Supports: `.jpg/.jpeg/.png/.gif/.tif/.tiff/.cr2`
- **CR2 preview loading**:
  - Uses sidecar JPEG if present (`IMG_0001.JPG`)
  - Otherwise tries cached preview
  - Otherwise tries `dcraw -e` or `exiftool -b -PreviewImage`
- Viewport controls:
  - **Mouse wheel**: zoom (cursor-anchored)
  - **Right-drag**: pan
  - **Ctrl/Cmd + wheel**: rotate image (HUD shows angle)
  - **Z**: reset view
- Stretch tools:
  - **A**: auto-stretch on/off
  - **, / .**: gamma down/up
  - **M**: toggle *asinh* stretch
  - **9 / 0**: asinh strength −/+
  - **G**: green SCNR toggle
- Blink comparison:
  - **B**: blink on/off
  - **N**: cycle blink N (2..5)
- Star overlay (if enabled in your build):
  - **F**: toggle star overlay

### Telescope Control
- Arrow keys for **Alt/Az nudges** via HTTP endpoint
- Adjustable step size (`+` / `-`, also UI controls)
- Click-to-target: click in the image to compute Alt/Az offset and send steps
- Status sidebar polling (`/system_status`) with:
  - Current/target Alt/Az
  - Steps, steps-per-degree (calibration)
  - Site lat/lon and epoch
  - Trim values

### Plate Solving (Optional)
- Background submit to local **ANSVR** server (`http://127.0.0.1:8100`)
- Uploads newest image automatically (based on file mtime)
- Fetches calibration (RA/Dec, pixscale, orientation) and annotations/objects-in-field

---

## Requirements

### Core
- **Processing 4.x** (Java mode)
- Java runtime compatible with `java.net.http.HttpClient` (**Java 11+**)

### Optional (CR2 previews)
- **dcraw** (for embedded preview extraction): `dcraw -e`
- **exiftool** (alternative preview extraction): `exiftool -b -PreviewImage`

Make sure these executables are on your system `PATH` if you want automatic RAW previews.

### Optional (Plate Solving)
- **ANSVR** running locally and reachable at `http://127.0.0.1:8100`
- API key in the sketch is set to `"ansvr"` (adjust if your ANSVR config differs)

---

## Quick Start

1. **Create a Processing sketch**
   - In Processing: `File → New`
   - Save the sketch (e.g., `TelescopeControlFramework`)
   - Paste the code into the main `.pde` file (single-file sketch)

2. **Set configuration constants** (top of the sketch)

```java
final String IMAGE_DIR = "C:/path/to/frames";
final String API_BASE  = "http://192.168.1.25";
final int    API_PORT  = 80;
```

Also review:
- `STATUS_POLL_MS` (status refresh cadence)
- `HTTP_TIMEOUT_MS`
- `START_STEP`
- `IMAGE_AUTOSCAN_MS`
- `ALT_STEPS_PER_DEGREE_DEFAULT`, `AZ_STEPS_PER_DEGREE_DEFAULT`
- `IMG_SCALE_FOV_X`, `IMG_SCALE_FOV_Y` (used for click-to-offset)

3. **Run**
   - Press **Run** in Processing

---

## Controls

### Keyboard
- **Arrow keys**: nudge telescope (Alt/Az steps)
  - Hold **Shift** for ×5 nudge
- **+ / -**: increase/decrease step size
- **T**: toggle tracking (calls `/track_on` or `/track_off`)
- **S**: poll status immediately
- **R**: rescan image directory
- **[ / ]** (or Page Up / Page Down): previous/next image

### Image tools
- **Z**: reset zoom/pan
- **A**: toggle auto-stretch
- **, / .**: gamma − / +
- **B**: toggle blink
- **N**: cycle blink N (2..5)
- **M**: toggle asinh stretch
- **9 / 0**: asinh strength − / +
- **G**: toggle green SCNR
- **F**: toggle star overlay (if enabled)

### Mouse
- **Wheel**: zoom (cursor anchored) when over image viewport
- **Ctrl/Cmd + Wheel**: rotate displayed image
- **Right-drag**: pan image
- **Left-click** in viewport: set click target (used for step calculation)
- Click UI buttons:
  - **🏠**: choose image folder
  - **⚙**: open settings window

---

## HTTP API Expectations

The sketch assumes a telescope controller reachable at:

```
{API_BASE}:{API_PORT}
```

### Endpoints used by this UI

| Purpose | Method | Endpoint |
|---|---:|---|
| Tracking on/off | GET | `/track_on`, `/track_off` |
| Relative move (steps) | GET | `/move_relative_steps?alt_delta=...&az_delta=...` |
| Status poll | GET | `/system_status` |
| Push steps/degree calibration | GET | `/set_config?stepsPerDegreeAlt=...&stepsPerDegreeAz=...` |
| Sync time (NTP) | GET | `/set_time?ntp=true` |
| Target name goto | GET | `/goto_target?target=...` |
| Set mount from target | GET | `/set_from_target?target=...` |
| RA/Dec trim (arcsec/s) | GET | `/set_rate_trim?dra_asps=...&ddec_asps=...` |
| Alt/Az trim (steps/s) | GET | `/set_altaz_rate_trim?alt_sps=...&az_sps=...` |

### Derotator (optional)
The `RotationPanel` comments reference a separate derotator endpoint, e.g.:

- `http://192.168.1.38/api/derot/set_rate?dps=...`

If you use this panel, adapt it to your derotator’s actual host/IP and endpoint.

---

## Status JSON Schema (expected keys)

The status panel parses these keys (if present):

- `alt`, `az`
- `alt_target`, `az_target`
- `alt_step_count`, `az_step_count`
- `alt_steps_per_degree`, `az_steps_per_degree`
- `alt_home_degree`, `az_home_degree`
- `tracking_target`
- `lat`, `lon`
- `epoch`
- `tracking`
- `tracked_ra_hours`, `tracked_dec_degrees`
- `alt_trim`, `az_trim`

Missing fields are displayed as `—`.

---

## RAW (CR2) Preview Notes

When opening a `.cr2`, the loader tries, in order:

1. Sidecar JPEG with matching basename in the same folder
2. Cached preview in `raw_cache/`
3. `dcraw -e <file.cr2>` → expects `<basename>.thumb.jpg`
4. `exiftool -b -PreviewImage <file.cr2>` → writes to cache

If none work, the image will not display.

---

## Project Layout

This sketch creates a local folder for preview caching:

```
<your_sketch_folder>/
  raw_cache/
```

No other files are required beyond the `.pde`, unless you split modules into separate `.pde` tabs.

---

## Troubleshooting

### UI shows “No images”
- Confirm `IMAGE_DIR` points to a real folder containing supported image types.
- Use the **🏠** folder picker to set a directory at runtime.

### CR2 files don’t display
- Prefer saving sidecar JPEGs in your capture workflow.
- Otherwise install `dcraw` or `exiftool` and ensure they’re available on `PATH`.
- Check the console output for `[CR2]` messages.

### HTTP requests appear “busy”
- The `Http` helper enforces a single in-flight request (`Http.inFlight`).
- If your controller is slow, increase `MIN_HTTP_INTERVAL_MS` and/or reduce polling.

### Status never updates
- Verify `API_BASE` and `API_PORT`.
- Open `{API_BASE}:{API_PORT}/system_status` in a browser.
- Increase `HTTP_TIMEOUT_MS` if your network is slow.

### Plate solving never triggers
- Ensure ANSVR is running at `127.0.0.1:8100`.
- The solver auto-submits the *newest* image when it sees a new file modification time.

---

## Safety Notes

Moving a telescope remotely can be hazardous. Use appropriate limits and interlocks in your mount firmware (altitude limits, collision avoidance, emergency stop).

---

## License

Add your preferred license here (MIT/BSD/GPL/etc.). If you do not add one, the default is “all rights reserved”.

---

## Acknowledgements

- Processing (Java mode)
- ANSVR / Astrometry.net API style (for plate solve workflow)
- dcraw, exiftool (RAW preview extraction)
