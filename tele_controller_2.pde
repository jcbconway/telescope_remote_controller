import java.nio.file.*;
import java.util.stream.*;
import java.io.IOException;
import java.io.File;
import processing.event.MouseEvent;
import processing.awt.PGraphicsJava2D;
import java.awt.RenderingHints;


// Processing 4.x — Telescope Control Framework
// ------------------------------------------------
// Drop this into a single .pde file and run in Processing (Java mode).
// Edit the CONFIG section to match your setup.

// ===== CONFIG =====
final String IMAGE_DIR = "";   // TODO: set your folder
final String API_BASE  = "http://192.168.1.25"; // e.g. http://scope.local or http://192.168.1.50
final int    API_PORT  = 80;                    // e.g. 80 or 8080
final int    STATUS_POLL_MS = 10000;             // status refresh cadence
static final int    HTTP_TIMEOUT_MS = 15000;            // network timeout
final int    START_STEP = 6000;                   // default nudge steps per key press
final int    MIN_HTTP_INTERVAL_MS = 50;             // avoid spamming API
final int    IMAGE_AUTOSCAN_MS   = 1000;           // rescan images every N ms for new files

// ===== Calibration defaults (editable at runtime) =====
// Initial steps/degree; the Status panel will overwrite these if your /api/status
// returns alt_steps_per_degree / az_steps_per_degree.
final float ALT_STEPS_PER_DEGREE_DEFAULT = 6354.322754;
final float AZ_STEPS_PER_DEGREE_DEFAULT  = 13972.2222222;

// Image scale in **degrees per pixel** for X (right) and Y (up).
// Example for Canon 6D @ ~1250mm: ~1.08"/px ≈ 0.0003 deg/px
final float IMG_SCALE_DEG_PER_PX_X = 0.00027414f;   // +X pixels → +Az degrees * sign below
final float IMG_SCALE_DEG_PER_PX_Y = 0.00027414f;   // +Y pixels (screen down) is handled via ORIENT_ALT_SIGN

final float IMG_SCALE_FOV_X = 1.500022f;   // +X pixels → +Az degrees * sign below
final float IMG_SCALE_FOV_Y = 1.000046f;   // +Y pixels (screen down) is handled via ORIENT_ALT_SIGN

// Orientation: how image axes map to Alt/Az.
// +1 means: right-click offset increases that axis; -1 flips it.
final int ORIENT_AZ_SIGN  = +1;  // +X (right) → +Az if +1, else -Az
final int ORIENT_ALT_SIGN = +1;  // +Y (screen down) is inverted inside calcs; this sign applies after that
// avoid spamming API

// ===== GLOBALS =====
ImageBrowser imageBrowser;
TelescopeController scope;
StatusPanel statusPanel;
Calibration cal;
ClickTargetPanel clickPanel;
NudgePanel nudgePanel;
StepsPerDegreePanel spdPanel;
RateTrimPanel trimPanel;
PlateSolver plateSolver;
GuidePanel guidePanel;   // new
AltAzTrimPanel altAzTrimPanel;
RotationPanel rotationPanel;
CameraDerotatorPanel camDerotPanel;

Config cfg;
boolean settingsOpen = false;
UIHub ui;
PFont uiFont;
File rawCacheDir;
TargetGotoPanel gotoPanel;
TargetSetFromPanel setFromPanel;



void setup() {
  rawCacheDir = new File(sketchPath("raw_cache"));
  rawCacheDir.mkdirs();
  noSmooth();                 // disable bilinear filtering at the Processing level
  forceJava2DNearestNeighbor(); // enforce it on the underlying Graphics2D as well
  surface.setTitle("Telescope Control Framework");
  uiFont = createFont("Inter", 14, true);
  textFont(uiFont);
  ui = new UIHub();

  // Settings/config with defaults matching current layout
  cfg = new Config();
  surface.setSize(cfg.windowW, cfg.windowH);

  cal = new Calibration(ALT_STEPS_PER_DEGREE_DEFAULT, AZ_STEPS_PER_DEGREE_DEFAULT);
  imageBrowser = new ImageBrowser(IMAGE_DIR);
  plateSolver  = new PlateSolver(imageBrowser);
  scope = new TelescopeController();
  statusPanel = new StatusPanel();
  clickPanel = new ClickTargetPanel();
  spdPanel = new StepsPerDegreePanel();
  nudgePanel = new NudgePanel();
  guidePanel = new GuidePanel(plateSolver, statusPanel, scope);
  //camDerotPanel = new CameraDerotatorPanel();               // 1) construct safely
  //camDerotPanel.attach(statusPanel, guidePanel);            // 2) attach when ready

  gotoPanel = new TargetGotoPanel();
  setFromPanel = new TargetSetFromPanel();
  trimPanel = new RateTrimPanel();
  altAzTrimPanel = new AltAzTrimPanel();
  rotationPanel = new RotationPanel();
  // UI: Prev/Next buttons for images
  ui.add(new UIButton(16, 16, 84, 30, "⟵ Prev", () -> imageBrowser.prev()));
  ui.add(new UIButton(108, 16, 84, 30, "Next ⟶", () -> imageBrowser.next()));

  // UI: Choose image directory (home icon)
  ui.add(new UIButton(300, 16, 36, 30, "🏠", () -> openFolderPicker()));
  ui.add(new UIButton(340, 16, 36, 30, "⚙", () -> openSettings()));

  // UI: Tracking toggle (bound to /api/tracking)
  ui.add(new UIToggle(388, 16, 160, 30, "Tracking", scope::isTracking, (nv) -> scope.setTracking(nv)));
}


void draw() {
  background(18);
  // auto-detect new images
  if (plateSolver != null) plateSolver.tick();
  if (guidePanel != null) guidePanel.tick();
  if (imageBrowser != null) imageBrowser.tick();

  // Layout: left = image viewport, right = sidebar
  int sidebarW = cfg.sidebarW;
  int viewportW = width - sidebarW - 24;
  int viewportH = height - 24 - 60; // leave room for footer
  int vpX = cfg.vpX, vpY = 60;

  // Draw image area and click overlay
  pushMatrix();
  translate(vpX, vpY);
  imageBrowser.draw(viewportW, viewportH);
  clickPanel.drawOverlay(imageBrowser, viewportW, viewportH); // draws crosshair/arrow if any
  popMatrix();

  // Draw sidebar
  int sideX = width - sidebarW;
  pushMatrix();
  translate(sideX, 0);
  statusPanel.draw(sidebarW, height);
  popMatrix();

  // Panels drawn as overlays near bottom of sidebar
  // HTTP panel
 
  // Others
  clickPanel.drawSidebar(sideX + cfg.sidebarPad, cfg.clickY, sidebarW - 2*cfg.sidebarPad, cfg.clickH);
  nudgePanel.drawSidebar(sideX + cfg.sidebarPad, cfg.nudgeY, sidebarW - 2*cfg.sidebarPad, cfg.nudgeH);
  spdPanel.drawSidebar(sideX + cfg.sidebarPad, cfg.spdY, sidebarW - 2*cfg.sidebarPad, cfg.spdH);
  // New name-based target panels
  gotoPanel.drawSidebar(sideX + cfg.sidebarPad, cfg.gotoY, cfg.sidebarW - 2*cfg.sidebarPad, cfg.gotoH);
  setFromPanel.drawSidebar(sideX + cfg.sidebarPad, cfg.setFromY, cfg.sidebarW - 2*cfg.sidebarPad, cfg.setFromH);
  //trimPanel.drawSidebar(sideX + cfg.sidebarPad, cfg.trimY, sidebarW - 2*cfg.sidebarPad, cfg.trimH);
  altAzTrimPanel.drawLeft(sideX + cfg.sidebarPad, cfg.altazTrimY, sidebarW - 2*cfg.sidebarPad, cfg.altazTrimH);
  rotationPanel.drawRight(sideX + cfg.sidebarPad, cfg.rotTrimY, sidebarW - 2*cfg.sidebarPad, cfg.rotTrimH);
  // right bar: 
  // LEFT panel (plate solving / guiding)
  if (guidePanel != null) {
    int lpX = 0; // anchored to the very left
    int lpW = cfg.leftPanelW;
    int lpH = height; // full height; panel itself uses cfg.guideY/guideH
    // The panel draws its own rounded rect background
    guidePanel.drawSidebar(cfg.leftPad, cfg.guideY, lpW - 2*cfg.leftPad, cfg.guideH);
    //camDerotPanel.drawLeft(cfg.leftPad, cfg.guideCamY , lpW - 2*cfg.leftPad, cfg.guideCamH);
  }
  // Top bar (buttons already drawn by UIHub)
  ui.draw();
  // NEW: simple HTTP activity light in the top bar
  drawHttpLightTopBar();
  // Footer/help bar
  drawFooter();
}

void forceJava2DNearestNeighbor() {
  try {
    PGraphicsJava2D g2d = (PGraphicsJava2D) g;
    g2d.g2.setRenderingHint(RenderingHints.KEY_INTERPOLATION,
      RenderingHints.VALUE_INTERPOLATION_NEAREST_NEIGHBOR);
    g2d.g2.setRenderingHint(RenderingHints.KEY_RENDERING,
      RenderingHints.VALUE_RENDER_SPEED);
    g2d.g2.setRenderingHint(RenderingHints.KEY_ALPHA_INTERPOLATION,
      RenderingHints.VALUE_ALPHA_INTERPOLATION_SPEED);
  }
  catch (Throwable ignore) {
    // Non-JAVA2D renderer; nothing to do
  }
}

PImage loadImageSmart(String path) {
  String lower = path.toLowerCase();
  if (lower.endsWith(".cr2")) {
    PImage raw = loadCR2Preview(path);
    if (raw != null) return raw;
    println("[CR2] Failed to load preview for " + path);
    return null;
  }
  return loadImage(path);
}

PImage loadCR2Preview(String path) {
  try {
    File f = new File(path);
    String base = f.getName().replaceFirst("(?i)\\.cr2$", "");
    // 1) Sidecar JPEG next to RAW (common in capture workflows)
    File sideJpg = new File(f.getParentFile(), base + ".JPG");
    if (sideJpg.exists()) return loadImage(sideJpg.getAbsolutePath());
    File sidejpg = new File(f.getParentFile(), base + ".jpg");
    if (sidejpg.exists()) return loadImage(sidejpg.getAbsolutePath());

    // 2) Cached preview (path+mtime key)
    long mt = f.lastModified();
    File cached = new File(rawCacheDir, base + "_" + mt + ".jpg");
    if (cached.exists()) return loadImage(cached.getAbsolutePath());

    // 3) Try dcraw -e (extract embedded JPEG thumbnail/preview)
    if (extractWithDcraw(path)) {
      File thumb = new File(f.getParentFile(), base + ".thumb.jpg");
      if (thumb.exists()) {
        try {
          java.nio.file.Files.copy(thumb.toPath(), cached.toPath(),
            java.nio.file.StandardCopyOption.REPLACE_EXISTING);
        }
        catch (Exception ignore) {
        }
        return loadImage(cached.getAbsolutePath());
      }
    }

    // 4) Fallback: exiftool -b -PreviewImage (if installed)
    if (extractWithExiftool(path, cached)) {
      if (cached.exists() && cached.length() > 0) {
        return loadImage(cached.getAbsolutePath());
      }
    }
  }
  catch (Exception e) {
    println("[CR2] preview load error: " + e);
  }
  return null;
}

boolean extractWithDcraw(String path) {
  try {
    // Produces <basename>.thumb.jpg next to the RAW
    Process p = new ProcessBuilder("dcraw", "-e", path)
      .redirectErrorStream(true).start();
    p.waitFor();
    return true;
  }
  catch (Exception e) {
    println("[CR2] dcraw not available or failed: " + e);
    return false;
  }
}

boolean extractWithExiftool(String path, File outJpg) {
  try {
    Process p = new ProcessBuilder("exiftool", "-b", "-PreviewImage", path)
      .redirectOutput(outJpg)
      .redirectErrorStream(true)
      .start();
    int code = p.waitFor();
    return code == 0 && outJpg.exists() && outJpg.length() > 0;
  }
  catch (Exception e) {
    println("[CR2] exiftool not available or failed: " + e);
    return false;
  }
}

void drawFooter() {
  int h = 56;                       // a bit taller to fit two lines
  fill(28);
  noStroke();
  rect(0, height - h, width, h);

  fill(230);
  textAlign(LEFT, CENTER);

  int y1 = height - h + 18;         // first row
  int y2 = height - 18;             // second row

  // Row 1: existing controls
  String help1 =
    "Arrow Keys: Nudge  |  +/-: Step ±  |  [: Prev  ]: Next  |  🏠: Set Folder  |  ⚙: Settings  |  R: Rescan  |  T: Toggle Tracking  |  S: Poll Status  ||  Z: Reset View  |  A: Auto-Stretch  |  ,/.: Gamma ±  |  B: Blink  |  N: Blink N";

  // Row 2: new auto-stretch controls
  String help2 =
    "M: Asinh ON/OFF  |  9/0: Asinh Strength −/+  |  G: Green SCNR ON/OFF ";

  text(help1, 16, y1);
  text(help2, 16, y2);

  // Step size (right-aligned, bottom row)
  String stepStr = "Step=" + scope.stepSize + " (hold SHIFT ×5)";
  textAlign(RIGHT, CENTER);
  text(stepStr, width - 16, y2);
}

// ===== INPUT ROUTING =====
void mouseWheel(processing.event.MouseEvent e) {
  int sidebarW = cfg.sidebarW;
  int viewportW = width - sidebarW - 24;
  int viewportH = height - 24 - 60;
  int vpX = cfg.vpX, vpY = 60;
  if (imageBrowser != null) imageBrowser.onWheel(e, vpX, vpY, viewportW, viewportH);

  if (statusPanel != null) {
    int sideX = width - sidebarW;
    statusPanel.onWheel(e, sideX, 0, sidebarW, height);
  }
}

void mouseDragged() {
  if (imageBrowser != null) imageBrowser.handleMouseDragged(mouseX, mouseY);
}

void mouseReleased() {
  if (imageBrowser != null) imageBrowser.handleMouseReleased();
}

void mouseMoved() {
  ui.mouseMoved(mouseX, mouseY);
}

void mousePressed() {
  ui.mousePressed(mouseX, mouseY);
  // Route clicks to panels
  if (clickPanel != null) clickPanel.mousePressed(mouseX, mouseY);
  if (spdPanel != null) spdPanel.mousePressed(mouseX, mouseY);

  if (nudgePanel != null) nudgePanel.mousePressed(mouseX, mouseY);
  if (statusPanel != null) statusPanel.mousePressed(mouseX, mouseY);
  // Detect clicks inside image viewport for target picking
  int sidebarW = 380;
  int viewportW = width - sidebarW - 24;
  int viewportH = height - 24 - 60;
  int vpX = 12, vpY = 60;
  if (guidePanel != null) guidePanel.mousePressed(mouseX, mouseY);
  if (clickPanel != null) clickPanel.handleViewportClick(mouseX, mouseY, vpX, vpY, viewportW, viewportH);
  if (imageBrowser != null) imageBrowser.handleMousePressed(mouseButton, mouseX, mouseY, vpX, vpY, viewportW, viewportH);
  if (gotoPanel   != null) gotoPanel.mousePressed(mouseX, mouseY);
  if (setFromPanel!= null) setFromPanel.mousePressed(mouseX, mouseY);
  if (trimPanel != null) trimPanel.mousePressed(mouseX, mouseY);
  if (altAzTrimPanel != null) altAzTrimPanel.mousePressed(mouseX, mouseY);
  if (rotationPanel != null) rotationPanel.mousePressed(mouseX, mouseY);
  if (camDerotPanel != null) camDerotPanel.mousePressed(mouseX, mouseY);
}


void openFolderPicker() {
  selectFolder("Select image folder", "onImageDirChosen");
}

void onImageDirChosen(File selection) {
  if (selection == null) return;
  if (imageBrowser != null) imageBrowser.setDir(selection.getAbsolutePath());
}

void openSettings() {
  if (settingsOpen) return;
  settingsOpen = true;
  SettingsWindow sw = new SettingsWindow(this, cfg, () -> {
    settingsOpen = false;
  }
  );
  String[] args = { "Settings" };
  PApplet.runSketch(args, sw);
}

void keyTyped() {
  if (gotoPanel != null && gotoPanel.field != null && gotoPanel.field.handleKeyTyped(key)) return;
  if (setFromPanel != null && setFromPanel.field != null && setFromPanel.field.handleKeyTyped(key)) return;
  
}

void keyPressed() {
  if (gotoPanel != null && gotoPanel.field != null && gotoPanel.field.handleKeyPressed(key, keyCode)) return;
  if (setFromPanel != null && setFromPanel.field != null && setFromPanel.field.handleKeyPressed(key, keyCode)) return;
  
  // Image navigation shortcuts
  if (keyCode == java.awt.event.KeyEvent.VK_PAGE_UP || key == '[') {
    imageBrowser.prev();
    return;
  } else if (keyCode == java.awt.event.KeyEvent.VK_PAGE_DOWN || key == ']') {
    imageBrowser.next();
    return;
  }

  // Status & utility
  if (key == 'r' || key == 'R') {
    imageBrowser.rescan();
    return;
  }
  if (key == 's' || key == 'S') {
    statusPanel.forcePoll();
    return;
  }
  if (key == 't' || key == 'T') {
    scope.toggleTracking();
    return;
  }

  // Step size adjust
  if (key == '+' || key == '=') {
    scope.adjustStep(+1);
    return;
  }
  if (key == '-') {
    scope.adjustStep(-1);
    return;
  }

  // Arrow-key nudging (uses shift for ×5)
  scope.handleKeyNudge(keyCode, keyEvent != null && keyEvent.isShiftDown());
  // --- Image tools ---
  if (key == 'z' || key == 'Z') {
    imageBrowser.resetView();
    return;
  }         // reset zoom/pan
  if (key == 'a' || key == 'A') {
    imageBrowser.toggleAutoStretch();
    return;
  } // toggle auto-stretch
  if (key == ',') {
    imageBrowser.adjustGamma(1.0f/1.1f);
    return;
  } // gamma down
  if (key == '.') {
    imageBrowser.adjustGamma(1.1f);
    return;
  }      // gamma up
  if (key == 'b' || key == 'B') {
    imageBrowser.toggleBlink();
    return;
  }       // toggle blink
  if (key == 'n' || key == 'N') {
    imageBrowser.cycleBlinkN();
    return;
  }       // blink N: 2..5
  // Add in keyPressed():
  if (key == 'g') {
    imageBrowser.scnrGreen = !imageBrowser.scnrGreen;
    imageBrowser.stretchDirty = true;
  }
  if (key == 'm') {
    imageBrowser.stretchUseAsinh = !imageBrowser.stretchUseAsinh;
    imageBrowser.stretchDirty = true;
  }
  if (key == '9') {
    imageBrowser.asinhStrength = max(1, imageBrowser.asinhStrength - 1);
    imageBrowser.stretchDirty = true;
  }
  if (key == '0') {
    imageBrowser.asinhStrength = min(30, imageBrowser.asinhStrength + 1);
    imageBrowser.stretchDirty = true;
  }
  if (key == 'f' || key == 'F') {
    imageBrowser.toggleStarOverlay();
    return;
  }
}

class Config {
  int windowW = 1920, windowH = 1300;
  int sidebarW = 380;
  int sidebarPad = 16;
  int vpX = 12;
  
  // LEFT panel (new)
  int leftPanelW = 340;   // width of the new left panel
  int leftPad    = 12;    // inner padding for left panel
  int guideY     = 60;    // top Y of the Guide/Plate panel in the left column
  int guideH     = 280;   // height of the panel (tweak as you like)
  int guideCamY     = 850;    // top Y of the Guide/Plate panel in the left column
  int guideCamH     = 280;   // height of the panel (tweak as you like)
  
  // Panel positions/heights (absolute from top of window)
  int clickY = 300, clickH = 120;
  int nudgeY = 430, nudgeH = 160;
  int spdY = 600, spdH = 114;
  int trimY = 720, trimH = 114;   // Rate Trim panel position/height
  int altazTrimY = 720, altazTrimH = 144;    // panel height
  int rotTrimY = 870, rotTrimH = 144;    // panel height
  int gotoY = 1020, gotoH = 36;
  int setFromY = 1060, setFromH = 36;
  

  
  
  
  // NEW: total image FOV (full frame) in floating-point degrees
  float fovAzDeg  = IMG_SCALE_FOV_X;  // horizontal FOV
  float fovAltDeg = IMG_SCALE_FOV_Y;  // vertical   FOV
}

// =============================================================
// MODULE: ImageBrowser — show images from a directory (+ star overlay)
// =============================================================
class ImageBrowser {

  // --- Better Image Tools state ---
  float userZoom = 1;       // 1.0 = fit-to-window scale multiplier
  float panX = 0, panY = 0; // pixels offset in viewport
  boolean panning = false;
  int panLastX=0, panLastY=0;

  // --- Center image rotation state ---
  float rotDeg = 0f;                 // current rotation angle (degrees)
  float rotStepPerNotch = 1.0f;      // degrees per wheel notch when Ctrl/Cmd held
  boolean rotHudOn = false;
  long rotHudUntilMs = 0;

  boolean autoStretch = false;
  float gamma = 1;                 // midtone gamma; 0.2..3.0
  boolean stretchDirty = true;
  PImage processed = null;         // cached stretched image

  boolean blinkEnabled = false;
  int blinkN = 2;                  // blink among last N images (2..5)
  float blinkHz = 2;               // blink speed

  String dir;
  java.util.List<Path> files = new ArrayList<>();
  int index = 0;                   // current image index
  PImage current = null;           // lazily loaded

  // Last draw geometry for coordinate mapping
  float lastScale = 1;
  float lastDrawLeft = 0, lastDrawTop = 0; // within local (0,0)-(w,h)

  // Auto-scan bookkeeping
  long lastScanAt = 0L;
  long lastNewestMtime = 0L;

  int processedForIndex = -1;

  PImage[] blinkBuf = new PImage[5];
  int[]    blinkBufIndex = {-1, -1, -1, -1, -1};
  int      blinkPtr = 0;

  // --- Advanced Auto Stretch controls ---
  boolean stretchUseAsinh = true;   // asinh vs simple gamma/MTF
  float   asinhStrength   = 8.0f;   // 4..20 is a good range
  boolean scnrGreen       = true;   // reduce green cast after stretch
  float   scnrAmount      = 0.60f;  // 0..1, how strongly to remove green

  // LUTs rebuilt when stretchDirty == true
  int[] lutR = new int[256];
  int[] lutG = new int[256];
  int[] lutB = new int[256];

  // Cached black/white for info/consistency
  float lastBlack = 0, lastWhite = 255;

  // --- Star detection overlay ---
  boolean starOverlay = false;
  ArrayList<StarMark> stars = new ArrayList<>();
  int  starsForIndex = -1;
  boolean starsDirty = true;
  static final int MAX_STARS_TO_DRAW = 10;   // cap how many boxes we draw

  // detection knobs
  final int   WIN_R       = 7;      // half window radius for stats (px @ full res)
  final float THRESH_K    = 1.6f;   // mean + K*std on downsampled luminance
  final int   TARGET_LONG = 1200;   // longest side after downsample for detection

  class StarMark {
    float cx, cy;         // centroid in image pixels
    float sigmaA, sigmaB; // major/minor (pixel std dev)
    float angle;          // radians (reserved)
    float roundness;      // b/a in [0..1]; 1.0 ≈ round
    float flux;           // sum of weights (brightness-ish)
    StarMark(float cx, float cy, float sa, float sb, float ang, float r, float flux) {
      this.cx=cx;
      this.cy=cy;
      this.sigmaA=sa;
      this.sigmaB=sb;
      this.angle=ang;
      this.roundness=r;
      this.flux=flux;
    }
  }

  void toggleStarOverlay() {
    starOverlay = !starOverlay;
    starsDirty = true;
  }

  ImageBrowser(String dir) {
    this.dir = dir;
    rescan(true); // initial load → jump to newest
  }

  void setDir(String newDir) {
    if (newDir == null) return;
    this.dir = newDir;
    rescan(true);
  }

  PImage getImageAt(int idx) {
    if (idx == index && current != null) return current;
    for (int i = 0; i < blinkBuf.length; i++) {
      if (blinkBufIndex[i] == idx && blinkBuf[i] != null) return blinkBuf[i];
    }
    try {
      PImage img = loadImageSmart(files.get(idx).toString());
      blinkBuf[blinkPtr] = img;
      blinkBufIndex[blinkPtr] = idx;
      blinkPtr = (blinkPtr + 1) % blinkBuf.length;
      return img;
    }
    catch (Exception e) {
      return current;
    }
  }

  void tick() {
    if (millis() - lastScanAt < IMAGE_AUTOSCAN_MS) return;
    lastScanAt = millis();
    try {
      java.util.List<Path> list = Files.list(Paths.get(dir))
        .filter(p -> hasImageExt(p))
        .collect(Collectors.toList());
      long newest = 0L;
      for (Path p : list) {
        try {
          newest = Math.max(newest, Files.getLastModifiedTime(p).toMillis());
        }
        catch (IOException ignore) {
        }
      }
      if (list.size() != files.size() || newest != lastNewestMtime) {
        // sort oldest → newest so Next means newer in time
        list.sort((a, b) -> {
          try {
            return Files.getLastModifiedTime(a).compareTo(Files.getLastModifiedTime(b));
          }
          catch (IOException e) {
            return 0;
          }
        }
        );
        files = list;
        lastNewestMtime = newest;
        // always jump to newest on change per request
        index = max(0, files.size() - 1);
        loadCurrent();
      }
    }
    catch (Exception ignore) {
      // ignore transient errors
    }
  }

  void rescan() {
    rescan(false);
  }
  void rescan(boolean jumpToNewest) {
    try {
      files = Files.list(Paths.get(dir))
        .filter(p -> hasImageExt(p))
        .sorted((a, b) -> {
        try {
          return Files.getLastModifiedTime(a).compareTo(Files.getLastModifiedTime(b));
        }
        catch (IOException e) {
          return 0;
        }
      }
      )
      .collect(Collectors.toList());
      long newest = 0L;
      for (Path p : files) {
        try {
          newest = Math.max(newest, Files.getLastModifiedTime(p).toMillis());
        }
        catch (IOException ignore) {
        }
      }
      lastNewestMtime = newest;
    }
    catch (Exception e) {
      println("[ImageBrowser] Rescan failed: " + e);
      files.clear();
    }
    if (files.size() == 0) {
      index = 0;
      current = null;
    } else {
      if (jumpToNewest) index = files.size() - 1;
      else index = constrain(index, 0, files.size()-1);
      loadCurrent();
    }
  }

  boolean hasImageExt(Path p) {
    String n = p.getFileName().toString().toLowerCase();
    return n.endsWith(".jpg") || n.endsWith(".jpeg") || n.endsWith(".png")
      || n.endsWith(".gif") || n.endsWith(".tif") || n.endsWith(".tiff")
      || n.endsWith(".cr2");
  }

  void next() {
    if (files.size() == 0) return;
    index = (index + 1) % files.size();
    loadCurrent();
  }
  void prev() {
    if (files.size() == 0) return;
    index = (index - 1 + files.size()) % files.size();
    loadCurrent();
  }

  void loadCurrent() {
    current = null;
    if (files.size() == 0) return;
    try {
      current = loadImageSmart(files.get(index).toString());
      stretchDirty = true;
    }
    catch (Exception e) {
      println("[ImageBrowser] load failed: " + e);
    }
    // star overlay must recompute for new image
    starsDirty = true;
    starsForIndex = -1;
  }

  // Reset view
  void resetView() {
    userZoom = 1;
    panX = panY = 0;
  }

  // Auto-stretch toggles
  void toggleAutoStretch() {
    autoStretch = !autoStretch;
    stretchDirty = true;
    starsDirty = true; // keep stars in sync with what's displayed
  }
  void adjustGamma(float mult) {
    gamma = constrain(gamma * mult, 0.2f, 3.0f);
    if (autoStretch) {
      stretchDirty = true;
      starsDirty = true;
    }
  }

  // Blink controls
  void toggleBlink() {
    blinkEnabled = !blinkEnabled;
  }
  void cycleBlinkN() {
    blinkN = (blinkN < 5 ? blinkN+1 : 2);
  }

  // keep angle in [-180, +180)
  float wrapAngle(float deg) {
    deg = deg % 360f;
    if (deg >= 180f) deg -= 360f;
    if (deg < -180f) deg += 360f;
    return deg;
  }
  
  // Wheel zoom anchored at cursor, OR rotate when Ctrl/Cmd is held
  void onWheel(processing.event.MouseEvent e, int vpX, int vpY, int vpW, int vpH) {
    if (current == null) return;
  
    // only react if pointer is inside the image viewport
    int mx = mouseX, my = mouseY;
    if (mx < vpX || my < vpY || mx > vpX+vpW || my > vpY+vpH) return;
  
    boolean ctrl = e.isControlDown() || e.isMetaDown();
  
    if (ctrl) {
      // --- ROTATE with Ctrl/Cmd + wheel ---
      float notches = e.getCount();   // +down, -up
      rotDeg = wrapAngle(rotDeg + notches * rotStepPerNotch);
  
      // brief HUD
      rotHudOn = true;
      rotHudUntilMs = millis() + 800;
      return; // do not zoom when rotating
    }
  
    // --- ZOOM (existing behavior) ---
    float factor = pow(1.1f, -e.getCount()); // wheel up -> zoom in
    float oldDrawW = current.width * lastScale;
    float oldDrawH = current.height * lastScale;
    float oldLeft  = lastDrawLeft, oldTop = lastDrawTop;
  
    float lx = mx - vpX, ly = my - vpY;
    float nx = (oldDrawW > 0) ? (lx - oldLeft) / oldDrawW : 0.5f;
    float ny = (oldDrawH > 0) ? (ly - oldTop)  / oldDrawH : 0.5f;
  
    userZoom = constrain(userZoom * factor, 0.2f, 10.0f);
  
    // Recompute new draw sizes using updated scale (approx via base fit)
    float baseScale = min((vpW-16.0f)/current.width, (vpH-32.0f)/current.height);
    float newScale = baseScale * userZoom;
    float newDrawW = current.width * newScale;
    float newDrawH = current.height * newScale;
    float centerLeft = (vpW - newDrawW)/2.0f;
    float centerTop  = (vpH - newDrawH)/2.0f + 10;
  
    // Pan so the point under cursor remains fixed
    panX = (lx - nx*newDrawW) - centerLeft;
    panY = (ly - ny*newDrawH) - centerTop;
  }

  // Right-button pan start/drag/end
  void handleMousePressed(int btn, int mx, int my, int vpX, int vpY, int vpW, int vpH) {
    if (mx < vpX || my < vpY || mx > vpX+vpW || my > vpY+vpH) return;
    if (btn == RIGHT) {
      panning = true;
      panLastX = mx;
      panLastY = my;
    }
  }
  void handleMouseDragged(int mx, int my) {
    if (panning) {
      panX += (mx - panLastX);
      panY += (my - panLastY);
      panLastX = mx;
      panLastY = my;
    }
  }
  void handleMouseReleased() {
    panning = false;
  }

  // ====== Auto-stretch v2: robust stats + arcsinh + optional SCNR ======
  void applyAutoStretch(PImage src, PImage dst, float gammaVal) {
    // 1) Build luminance histogram (sampled for speed)
    int[] hist = new int[256];
    src.loadPixels();
    int totalSamples = 0;
    int step = max(1, src.pixels.length / 300_000); // sample up to ~300k px
    for (int i = 0; i < src.pixels.length; i += step) {
      int c = src.pixels[i];
      int r = (c >> 16) & 0xFF;
      int g = (c >> 8)  & 0xFF;
      int b = (c)       & 0xFF;
      int y = (int)(0.2126f*r + 0.7152f*g + 0.0722f*b + 0.5f);
      y = constrain(y, 0, 255);
      hist[y]++;
      totalSamples++;
    }
    if (totalSamples == 0) {
      dst.copy(src, 0, 0, src.width, src.height, 0, 0, src.width, src.height);
      return;
    }

    // 2) Robust statistics from histogram
    int p16  = histPercentile(hist, 0.16f);
    int p50  = histPercentile(hist, 0.50f); // median
    int p84  = histPercentile(hist, 0.84f);
    int p999 = histPercentile(hist, 0.999f);

    float robustSigma = max(1f, (p84 - p16) * 0.5f); // ≈ σ for near-normal background
    float black = p50 - 2.5f * robustSigma;          // lift shadows but keep background dark
    float white = min(p50 + 10.0f * robustSigma, p999); // avoid clipping cores

    // sanity
    if (white - black < 16f) {
      black = max(0, p16 - 2);
      white = min(255, p84 + 20);
    }
    black = constrain(black, 0, 240);
    white = constrain(white, black + 8, 255);

    lastBlack = black;
    lastWhite = white;

    // 3) Precompute mapping LUTs per-channel
    buildStretchLUT(lutR, 1.0f, black, white, asinhStrength, gammaVal, stretchUseAsinh);
    buildStretchLUT(lutG, 1.0f, black, white, asinhStrength, gammaVal, stretchUseAsinh);
    buildStretchLUT(lutB, 1.0f, black, white, asinhStrength, gammaVal, stretchUseAsinh);

    // 4) Apply LUTs + optional SCNR green reduction
    dst.loadPixels();
    for (int i = 0; i < src.pixels.length; i++) {
      int c = src.pixels[i];
      int r = (c >> 16) & 0xFF;
      int g = (c >> 8)  & 0xFF;
      int b = (c)       & 0xFF;

      int rr = lutR[r];
      int gg = lutG[g];
      int bb = lutB[b];

      if (scnrGreen) {
        int avgRB = (rr + bb) >> 1;
        int excess = max(0, gg - avgRB);
        gg = gg - (int)(scnrAmount * excess + 0.5f);
        if (gg < 0) gg = 0;
      }

      dst.pixels[i] = 0xFF000000 | (rr << 16) | (gg << 8) | bb;
    }
    dst.updatePixels();
  }

  // ---- helpers for stretch ----
  int histPercentile(int[] hist, float q) {
    int total = 0;
    for (int v : hist) total += v;
    int target = (int)max(0, min(total - 1, floor(q * (total - 1))));
    int acc = 0;
    for (int i = 0; i < 256; i++) {
      acc += hist[i];
      if (acc > target) return i;
    }
    return 255;
  }

  float fasinh(float x) {
    return (float)Math.log(x + Math.sqrt(x*x + 1.0));
  }

  void buildStretchLUT(int[] lut, float gain, float black, float white,
    float asinhK, float gammaVal, boolean useAsinh) {
    float range = max(1f, white - black);
    float invAsinhDen = (asinhK > 0f) ? (1f / fasinh(asinhK)) : 1f;
    float invGamma = (gammaVal <= 0f) ? 1f : (1f / gammaVal);

    for (int v = 0; v < 256; v++) {
      float vg = constrain(v * gain, 0, 255);
      float t = (vg - black) / range; // normalize
      if (t < 0f) t = 0f;
      else if (t > 1f) t = 1f;

      float y;
      if (useAsinh) {
        y = fasinh(asinhK * t) * invAsinhDen;
      } else {
        y = pow(t, invGamma);
      }
      y = pow(max(0f, min(1f, y)), invGamma);

      int out = (int)(255f * y + 0.5f);
      if (out < 0) out = 0;
      else if (out > 255) out = 255;
      lut[v] = out;
    }
  }

  PImage ensureProcessedFor(PImage src, int idx) {
    if (processed == null || processed.width != src.width || processed.height != src.height) {
      processed = createImage(src.width, src.height, RGB);
      stretchDirty = true;
    }
    if (stretchDirty || processedForIndex != idx) {
      applyAutoStretch(src, processed, gamma);
      stretchDirty = false;
      processedForIndex = idx;
    }
    return processed;
  }

  int stretchChannel(int v, int lo, float inv, float ginv) {
    float x = constrain((v - lo) * inv, 0, 1);
    x = pow(x, ginv);
    return (int)(x * 255 + 0.5f);
  }

  void draw(int w, int h) {
    // frame
    stroke(50);
    noFill();
    rect(0, 0, w, h);
  
    if (files.isEmpty()) {
      fill(230);
      textAlign(CENTER, TOP);
      text("No images", w/2, 6);
      return;
    }
  
    // Pick which index to show (blink-aware) without loadImage() inside draw
    int drawIdx = index;
    if (blinkEnabled && files.size() >= 2) {
      int n = constrain(blinkN, 2, min(5, files.size()));
      int step = (int)floor((millis() / (1000f / blinkHz)) % n);
      drawIdx = max(0, files.size() - 1 - step);
    }
  
    PImage src = getImageAt(drawIdx);  // cached
    if (src == null) return;
  
    // header for the actually displayed image
    fill(230);
    textAlign(CENTER, TOP);
    String header = String.format("%d / %d — %s", (drawIdx + 1), files.size(),
      files.get(drawIdx).getFileName());
    text(header, w/2, 6);
  
    // Fit scale then apply user zoom & pan
    float baseScale = min((w-16.0f)/src.width, (h-32.0f)/src.height);
    lastScale = baseScale * userZoom;
  
    float imgW = src.width  * lastScale;
    float imgH = src.height * lastScale;
  
    // top-left of the (unrotated) image rect with pan offsets
    lastDrawLeft = (w - imgW)/2.0f + panX;
    lastDrawTop  = (h - imgH)/2.0f + 10 + panY;
  
    // Choose processed or raw image
    PImage srcToBlit = src;
    if (autoStretch) {
      srcToBlit = ensureProcessedFor(src, drawIdx);
    }
  
    // === Draw image (rotated when rotDeg != 0) ===
    if (abs(rotDeg) < 0.001f) {
      // ---- Clipped blit: only draw what's visible inside [0..w]x[0..h] ----
      float dx0f = max(0, lastDrawLeft);
      float dy0f = max(0, lastDrawTop);
      float dx1f = min((float)w, lastDrawLeft + imgW);
      float dy1f = min((float)h, lastDrawTop + imgH);
  
      int dx0 = (int)ceil(dx0f);
      int dy0 = (int)ceil(dy0f);
      int dx1 = (int)floor(dx1f);
      int dy1 = (int)floor(dy1f);
      int dw  = dx1 - dx0;
      int dh  = dy1 - dy0;
  
      if (dw > 0 && dh > 0) {
        float sx0f = (dx0f - lastDrawLeft) / lastScale;
        float sy0f = (dy0f - lastDrawTop)  / lastScale;
        float sx1f = (dx1f - lastDrawLeft) / lastScale;
        float sy1f = (dy1f - lastDrawTop)  / lastScale;
  
        int sx0 = (int)floor(sx0f);
        int sy0 = (int)floor(sy0f);
        int sx1 = (int)ceil(sx1f);
        int sy1 = (int)ceil(sy1f);
  
        image(srcToBlit, dx0, dy0, dw, dh, sx0, sy0, sx1, sy1);
      }
    } else {
      // ---- Rotated draw: pivot at the image center (no clipping) ----
      float cx = lastDrawLeft + imgW/2f;
      float cy = lastDrawTop  + imgH/2f;
  
      pushMatrix();
      translate(cx, cy);
      rotate(radians(rotDeg));
      imageMode(CENTER);
      image(srcToBlit, 0, 0, imgW, imgH);
      imageMode(CORNER);
      popMatrix();
    }
  
    // === Overlays & HUD (draw AFTER image so they are not rotated) ===
  
    // Overlay: zoom / auto / blink / stars (kept as-is)
    fill(0, 150);
    noStroke();
    rect(8, h-28, 520, 20, 6);
    fill(230);
    textAlign(LEFT, CENTER);
    String ztxt = String.format("Zoom %.0f%%", userZoom*100);
    String atxt = autoStretch ? String.format("Auto (γ=%.2f)", gamma) : "Auto OFF";
    String stxt = String.format(" Asinh=%.1f ", asinhStrength);
    String btxt = blinkEnabled ? ("Blink N=" + blinkN) : "Blink OFF";
    text(ztxt + "  |  " + atxt + "  |  " + stxt + " | " + btxt, 600, h - 50);
  
    // Rotation HUD (top-right of the image frame)
    if (rotHudOn && millis() < rotHudUntilMs) {
      String ang = String.format(java.util.Locale.US, "Rot: %.1f°  (Ctrl+Wheel, Ctrl+0 reset)", rotDeg);
      int pad = 8;
      float tw = textWidth(ang);
      float bx = w - tw - pad*2 - 10;
      float by = 12;
      noStroke(); fill(0, 170); rect(bx, by, tw + pad*2, 22, 6);
      fill(255); textAlign(LEFT, CENTER); text(ang, bx + pad, by + 11);
    } else {
      rotHudOn = false;
    }
  }



  // Convert absolute screen to image pixel coordinates; return null if outside
  PVector screenToImage(int mx, int my, int vpX, int vpY) {
    if (current == null) return null;
    float lx = mx - vpX; // local within viewport
    float ly = my - vpY;
    float iw = current.width * lastScale;
    float ih = current.height * lastScale;
    if (lx < lastDrawLeft || ly < lastDrawTop || lx > lastDrawLeft + iw || ly > lastDrawTop + ih) return null;
    float ix = (lx - lastDrawLeft) / lastScale;
    float iy = (ly - lastDrawTop)  / lastScale;
    return new PVector(ix, iy);
  }

  // Convert image pixel coords back to local draw coords (relative to viewport origin)
  PVector imageToLocal(float ix, float iy) {
    float lx = lastDrawLeft + ix * lastScale;
    float ly = lastDrawTop  + iy * lastScale;
    return new PVector(lx, ly);
  }
}
// =============================================================

// MODULE: TelescopeController — arrow key nudging + tracking toggle
// =============================================================
class TelescopeController {
  int stepSize = START_STEP;
  boolean tracking = false; // local cached state
  boolean nudgingEnabled = true; // new: gate for arrow-key nudges
  int lastArrowKey = -1;       // for UI flash in NudgePanel
  long lastArrowAt = 0L;       // timestamp of last arrow press
  long lastHttpAt = 0L;

  void handleKeyNudge(int keyCode, boolean shift) {
    if (!nudgingEnabled) return;
    int s = stepSize * (shift ? 5 : 1);
    int alt = 0, az = 0;
    if (keyCode == UP)    alt = +s;
    else if (keyCode == DOWN) alt = -s;
    else if (keyCode == RIGHT) az = +s;
    else if (keyCode == LEFT)  az = -s;
    else return;
    sendNudge(alt, az);
    // record for UI flash
    lastArrowKey = keyCode;
    lastArrowAt  = millis();
  }

  void adjustStep(int dir) {
    if (dir > 0) stepSize = min(100000, (int)(stepSize * 1.25 + 1));
    else stepSize = max(1, (int)ceil(stepSize / 1.25));
  }

  void toggleTracking() {
    setTracking(!tracking);
  }

  void setTracking(boolean enable) {
    tracking = enable;

    throttleHttp(() -> {
      String url;
      if (enable) {
        url = String.format("%s:%d/track_on", API_BASE, API_PORT);
      } else {
        url = String.format("%s:%d/track_off", API_BASE, API_PORT);
      }

      Http.get(url);
      statusPanel.forcePollSoon();
    }
    );
  }

  boolean isTracking() {
    return tracking;
  }
  boolean isNudgingEnabled() {
    return nudgingEnabled;
  }
  void setNudgingEnabled(boolean on) {
    nudgingEnabled = on;
  }

  void sendNudge(int altSteps, int azSteps) {
    if (altSteps == 0 && azSteps == 0) return;
    throttleHttp(() -> {
      String url = String.format("%s:%d/move_relative_steps?alt_delta=%d&az_delta=%d", API_BASE, API_PORT, altSteps, azSteps);
      Http.get(url);
    }
    );
  }

  void throttleHttp(Runnable r) {
    long now = millis();
    if (now - lastHttpAt >= MIN_HTTP_INTERVAL_MS) {
      lastHttpAt = now;
      new Thread(r).start();
    }
  }
}


// =============================================================
// MODULE: StatusPanel — compact side-by-side Alt/Az layout
// =============================================================
class StatusPanel {
  // raw + timing
  String lastRaw = "(no data)";
  long   lastPoll = 0L;
  long   lastOkAt = 0L;

  // settings
  boolean autoRefreshEnabled = true;      // toggle to allow/disallow background polling

  // parsed fields (nullable so we can show "—" before first poll)
  Float alt=null, az=null, altTarget=null, azTarget=null;
  Long altSteps=null, azSteps=null;
  Float altSPD=null, azSPD=null;
  Float altHome=null, azHome=null;
  String trackingTarget=null;
  Float lat=null, lon=null;
  // New status values
  Float trackedRAHours = null;     // "tracked_ra_hours"
  Float trackedDecDeg  = null;     // "tracked_dec_degrees"
  Float altSps        = null;     // "dra_asps"
  Float azSps       = null;     // "ddec_asps"
  Long epoch=null;
  Boolean tracking=null;
  java.awt.Rectangle refreshBtn = new java.awt.Rectangle();
  java.awt.Rectangle syncBtn    = new java.awt.Rectangle();
  
  // UI state
  java.awt.Rectangle refreshBtnAbs = new java.awt.Rectangle(); // absolute coords
  java.awt.Rectangle autoBtnAbs    = new java.awt.Rectangle(); // absolute coords

  void draw(int w, int h) {
    // Auto poll (if enabled)
    if (autoRefreshEnabled && millis() - lastPoll >= STATUS_POLL_MS) pollAsync();

    // Panel bg
    noStroke(); fill(24); rect(0, 0, w, h);

    // Header
    fill(230); textAlign(LEFT, TOP); textSize(18);
    text("System Status", 16, 16); textSize(14);

    // Where the sidebar starts in absolute coords (caller did translate(sideX,0))
    int sideX = width - w;

    // --- Top-right Refresh button (LOCAL drawing, ABS bounds for hit-test)
    int btnW = 20, btnH = 26;
    int btnX = w - btnW - 40;
    int btnY = 14;
    refreshBtnAbs.setBounds(sideX + btnX, btnY, btnW, btnH);
    boolean hovR = refreshBtnAbs.contains(mouseX, mouseY);
    noStroke(); fill(hovR ? color(70,120,255) : 58);
    rect(btnX, btnY, btnW, btnH, 6);
    fill(240); textAlign(CENTER, CENTER);
    text("R", btnX + btnW/2f, btnY + btnH/2f + 1);

    // --- Auto toggle pill to the left of Refresh
    int pillW = 120, pillH = 26;
    int pillX = btnX - pillW - 10;
    int pillY = btnY;
    autoBtnAbs.setBounds(sideX + pillX, pillY, pillW, pillH);
    boolean hovA = autoBtnAbs.contains(mouseX, mouseY);
    noStroke(); fill(hovA ? 70 : 58); rect(pillX, pillY, pillW, pillH, pillH/2);
    // inner switch
    float sw = 40, sh = 20;
    float px = pillX + pillW - sw - 8;
    float py = pillY + (pillH - sh)/2f;
    fill(autoRefreshEnabled ? color(70,200,120) : 80); rect(px, py, sw, sh, sh/2);
    fill(255); circle(autoRefreshEnabled ? (px + sw - sh/2) : (px + sh/2), py + sh/2, sh-6);
    fill(230); textAlign(LEFT, CENTER);
    text("Auto", pillX + 8, pillY + pillH/2);
    
    // ---- Sync Time button (left of Refresh) ----
    int bw2 = 20, bh2 = 26;
    
    // Local coordinates (same row, to the left of Refresh)
    int localX2 =  btnX + 30;
    int localY2 = btnY;
    
    // Absolute bounds for hit-testing (because the panel is translated)
    int absX2 = sideX + localX2;
    int absY2 = localY2;
    syncBtn.setBounds(absX2, absY2, bw2, bh2);
    
    // Draw using LOCAL coordinates
    boolean hov2 = syncBtn.contains(mouseX, mouseY);
    noStroke();
    fill(hov2 ? color(70,120,255) : 58);
    rect(localX2, localY2, bw2, bh2, 6);
    fill(240);
    textAlign(CENTER, CENTER);
    text("S", localX2 + bw2/2, localY2 + bh2/2 + 1);

    // Age line
    fill(180); textAlign(LEFT, TOP);
    String ageTxt;
    if (lastOkAt == 0) {
      ageTxt = "Status age: —";
    } else {
      double ageSec = (millis() - lastOkAt) / 1000; // force double math
      ageTxt = String.format("Status age: %.1fs", ageSec);
    }
    text(ageTxt, 16, 38);

    // ---------- Compact table (side-by-side Alt/Az) ----------
    int y = 70;           // table start
    int rowH = 20;
    int padX = 12;

    // Column layout: [Label] [Alt] [Az]
    int labelW = 120;
    int colW   = (w - padX*2 - labelW - 20) / 2; // 20 ~ spacing between Alt/Az cols
    int xLabel = 16;
    int xAlt   = xLabel + labelW;
    int xAz    = xAlt   + colW + 20;

    fill(200);
    // header row for the table
    textAlign(LEFT, TOP);
    text("Metric", xLabel, y);
    text("Alt",    xAlt,   y);
    text("Az",     xAz,    y);
    y += rowH;

    // helper to draw a single side-by-side row
    y = drawRowAZ("Current (°)", f6(alt), f6(az), xLabel, xAlt, xAz, y, rowH);
    y = drawRowAZ("Target (°)",  f6(altTarget), f6(azTarget), xLabel, xAlt, xAz, y, rowH);
    y = drawRowAZ("RA/DEC (°)",  f6(trackedRAHours), f6(trackedDecDeg), xLabel, xAlt, xAz, y, rowH);
    y = drawRowAZ("Steps",       istr(altSteps), istr(azSteps), xLabel, xAlt, xAz, y, rowH);
    y = drawRowAZ("Steps/°",     f3(altSPD), f3(azSPD), xLabel, xAlt, xAz, y, rowH);
    y = drawRowAZ("Trim",        f3(altSps), f3(azSps), xLabel, xAlt, xAz, y, rowH);
    y = drawRowAZ("Home (°)",    f3(altHome), f3(azHome), xLabel, xAlt, xAz, y, rowH);
    y = drawRowAZ("Site (°)",    f5(lat), f5(lon), xLabel, xAlt, xAz, y, rowH);

    // single-line fields (full width)
    y += 6;
    drawKV("Tracking", bstr(tracking), 16, y); y += rowH;
    drawKV("Epoch",    istr(epoch), 16, y); y += rowH;

    // Optional: raw JSON could be shown below if you like (commented to stay compact)
    // y += 8; fill(160); text("Raw:", 16, y); y += rowH;
    // fill(140); y = drawWrappedText(lastRaw, 16, y, w - 32, rowH);

    // Keep UI overlays on top if any
    ui.drawOverlays();
  }

  // --- helpers: drawing ---
  int drawRowAZ(String label, String altVal, String azVal,
                int xLabel, int xAlt, int xAz, int y, int rowH) {
    fill(220); textAlign(LEFT, TOP);
    text(label, xLabel, y);
    fill(230); text(altVal, xAlt, y);
    text(azVal,  xAz,  y);
    return y + rowH;
  }
  void drawKV(String k, String v, int x, int y) {
    fill(220); textAlign(LEFT, TOP); text(k + ": ", x, y);
    float wKey = textWidth(k + ": ");
    fill(230); text(v, x + wKey + 2, y);
  }

  // --- mouse handling ---
  void mousePressed(int mx, int my) {
    if (refreshBtnAbs.contains(mx, my)) { forcePoll(); return; }
    if (autoBtnAbs.contains(mx, my))    { autoRefreshEnabled = !autoRefreshEnabled; return; }
    if (syncBtn != null && syncBtn.contains(mx, my)) {
      syncTimeNTP();             
      return;
    }
  }
  // kept for compatibility with your global mouseWheel() router
  void onWheel(processing.event.MouseEvent e, int panelAbsX, int panelAbsY, int panelW, int panelH) {
    // no scroll needed in compact layout; kept as a no-op
  }
  void syncTimeNTP() {
    String url = String.format("%s:%d/set_time?ntp=true", API_BASE, API_PORT);
    Http.get(url);
  }
  // --- networking ---
  void pollAsync() {
    lastPoll = millis();
    new Thread(() -> {
      String url = String.format("%s:%d/system_status", API_BASE, API_PORT);
      String resp = Http.get(url);
      if (resp != null && resp.length() > 0) {
        lastRaw = resp;

        // parse fields
        alt  = jFloat(resp, "alt",  alt);
        az   = jFloat(resp, "az",   az);
        altTarget = jFloat(resp, "alt_target", altTarget);
        azTarget  = jFloat(resp, "az_target",  azTarget);
        altSteps  = jLong(resp, "alt_step_count", altSteps);
        azSteps   = jLong(resp, "az_step_count",  azSteps);
        altSPD    = jFloat(resp, "alt_steps_per_degree", altSPD);
        azSPD     = jFloat(resp, "az_steps_per_degree",  azSPD);
        altHome   = jFloat(resp, "alt_home_degree", altHome);
        azHome    = jFloat(resp, "az_home_degree", azHome);
        trackingTarget = jString(resp, "tracking_target", trackingTarget);
        lat = jFloat(resp, "lat", lat);
        lon = jFloat(resp, "lon", lon);
        epoch = jLong(resp, "epoch", epoch);
        tracking = jBool(resp, "tracking", tracking);
        trackedRAHours = jFloat(resp, "tracked_ra_hours", trackedRAHours);
        trackedDecDeg = jFloat(resp, "tracked_dec_degrees", trackedDecDeg);
        altSps = jFloat(resp, "alt_trim", altSps);
        azSps = jFloat(resp, "az_trim", azSps);

        // propagate to other modules
        if (tracking != null) scope.tracking = tracking.booleanValue();
        if (altSPD != null)   cal.altSPD = altSPD;
        if (azSPD  != null)   cal.azSPD  = azSPD;

        lastOkAt = millis();
        

        // If you parse epoch with a long parser, just use that instead.
    
        if (lat != null && lon != null) {
          if (plateSolver != null) {
            plateSolver.updateSite(lat.doubleValue(), lon.doubleValue(), epoch != null ? epoch.longValue() : 0L);
          }
        }

      }
    }).start();
  }
  void forcePoll() { pollAsync(); }
  void forcePollSoon() { lastPoll = 0; }

  // --- small JSON helpers (regex-based) ---
  Float jFloat(String json, String key, Float fallback) {
    try {
      java.util.regex.Matcher m = java.util.regex.Pattern
        .compile("\\\"" + key + "\\\"\\s*:\\s*([-+]?\\d*\\.?\\d+(?:[eE][-+]?\\d+)?)")
        .matcher(json);
      if (m.find()) return Float.parseFloat(m.group(1));
    } catch (Exception ignore) {}
    return fallback;
  }
  Long jLong(String json, String key, Long fallback) {
    try {
      java.util.regex.Matcher m = java.util.regex.Pattern
        .compile("\\\"" + key + "\\\"\\s*:\\s*(-?\\d+)")
        .matcher(json);
      if (m.find()) return Long.parseLong(m.group(1));
    } catch (Exception ignore) {}
    return fallback;
  }
  String jString(String json, String key, String fallback) {
    try {
      java.util.regex.Matcher m = java.util.regex.Pattern
        .compile("\\\"" + key + "\\\"\\s*:\\s*\\\"([^\\\"]*)\\\"")
        .matcher(json);
      if (m.find()) return m.group(1);
    } catch (Exception ignore) {}
    return fallback;
  }
  Boolean jBool(String json, String key, Boolean fallback) {
    try {
      java.util.regex.Matcher m = java.util.regex.Pattern
        .compile("\\\"" + key + "\\\"\\s*:\\s*(true|false)")
        .matcher(json);
      if (m.find()) return Boolean.parseBoolean(m.group(1));
    } catch (Exception ignore) {}
    return fallback;
  }

  // --- formatting helpers ---
  String f6(Float v){ return v==null? "—" : String.format("%.6f", (double)v); }
  String f5(Float v){ return v==null? "—" : String.format("%.5f", (double)v); }
  String f3(Float v){ return v==null? "—" : String.format("%.3f", (double)v); }
  String istr(Long v){ return v==null? "—" : Long.toString(v); }
  String sstr(String s){ return (s==null||s.length()==0)? "—" : s; }
  String bstr(Boolean b){ return b==null? "—" : (b? "true" : "false"); }
}

// =============================================================

// UI primitives
// =============================================================
interface UIComponent {
  void draw();
  void mouseMoved(int mx, int my);
  void mousePressed(int mx, int my);
}

class UIHub {
  ArrayList<UIComponent> comps = new ArrayList<>();
  ArrayList<Runnable> overlayDraw = new ArrayList<>();

  void add(UIComponent c) {
    comps.add(c);
  }
  void draw() {
    for (UIComponent c : comps) c.draw();
  }
  void drawOverlays() {
    for (Runnable r : overlayDraw) r.run();
  }
  void mouseMoved(int mx, int my) {
    for (UIComponent c : comps) c.mouseMoved(mx, my);
  }
  void mousePressed(int mx, int my) {
    for (UIComponent c : comps) c.mousePressed(mx, my);
  }
}

class UIButton implements UIComponent {
  float x, y, w, h;
  String label;
  Runnable onClick;
  boolean hover = false;
  UIButton(float x, float y, float w, float h, String label, Runnable onClick) {
    this.x=x;
    this.y=y;
    this.w=w;
    this.h=h;
    this.label=label;
    this.onClick=onClick;
  }
  public void draw() {
    noStroke();
    fill(hover? color(70, 120, 255) : 48);
    rect(x, y, w, h, 8);
    fill(hover? 255 : 230);
    textAlign(CENTER, CENTER);
    text(label, x + w/2, y + h/2);
  }
  public void mouseMoved(int mx, int my) {
    hover = (mx>=x && mx<=x+w && my>=y && my<=y+h);
  }
  public void mousePressed(int mx, int my) {
    if (hover && onClick!=null) onClick.run();
  }
}

class UIToggle implements UIComponent {
  float x, y, w, h;
  String label;
  java.util.function.Supplier<Boolean> getter;
  java.util.function.Consumer<Boolean> setter;
  boolean hover=false;
  UIToggle(float x, float y, float w, float h, String label, java.util.function.Supplier<Boolean> getter, java.util.function.Consumer<Boolean> setter) {
    this.x=x;
    this.y=y;
    this.w=w;
    this.h=h;
    this.label=label;
    this.getter=getter;
    this.setter=setter;
    // Draw on top of panels
    // drawn in normal UI pass; no overlay needed
  }
  public void draw() {
    boolean state = getter.get();
    noStroke();
    fill(hover? 56 : 48);
    rect(x, y, w, h, 8);

    // pill switch
    float pillW = 46, pillH = 20;
    float px = x + w - pillW - 10;
    float py = y + (h - pillH)/2;
    fill(state? color(70, 200, 120) : 80);
    rect(px, py, pillW, pillH, pillH/2);
    fill(255);
    float knob = state? (px + pillW - pillH/2) : (px + pillH/2);
    circle(knob, py + pillH/2, pillH-6);

    // label
    fill(230);
    textAlign(LEFT, CENTER);
    text(label + ": " + (state?"ON":"OFF"), x+10, y + h/2);
  }
  public void mouseMoved(int mx, int my) {
    hover = (mx>=x && mx<=x+w && my>=y && my<=y+h);
  }
  public void mousePressed(int mx, int my) {
    if (hover) setter.accept(!getter.get());
  }
}

class UITextField {
  float x, y, w, h;
  String placeholder;
  String value = "";
  boolean focused = false;
  java.util.function.Consumer<String> onSubmit;

  UITextField active = null;

  UITextField(float x, float y, float w, float h, String placeholder, java.util.function.Consumer<String> onSubmit) {
    this.x=x;
    this.y=y;
    this.w=w;
    this.h=h;
    this.placeholder=placeholder;
    this.onSubmit = onSubmit;
  }

  void draw() {
    // box
    noStroke();
    fill(focused ? 62 : 48);
    rect(x, y, w, h, 6);

    // text
    fill(230);
    textAlign(LEFT, CENTER);
    String shown = value.length() == 0 ? placeholder : value;
    int tx = (int)(x + 10), ty = (int)(y + h/2);
    if (value.length() == 0) fill(150);
    text(shown, tx, ty);

    // caret
    if (focused && (millis()/500)%2==0) {
      float tw = textWidth(value);
      stroke(230);
      line(tx + tw + 1, y + 6, tx + tw + 1, y + h - 6);
    }
  }

  void mousePressed(int mx, int my) {
    boolean inside = (mx>=x && mx<=x+w && my>=y && my<=y+h);
    if (inside) {
      focused = true;
      active = this;
    } else {
      focused = false;
      if (active == this) active = null;
    }
  }

  
  boolean handleKeyPressed(char key, int keyCode) {
    if (active == null) return false;
    if (key == BACKSPACE) {
      if (active.value.length() > 0) active.value = active.value.substring(0, active.value.length()-1);
      return true;
    }
    if (key == ENTER || key == RETURN) {
      if (active.onSubmit != null) active.onSubmit.accept(active.value.trim());
      return true;
    }
    if (key == ESC) {
      active.focused = false;
      active = null;
      return true;
    }
    return false;
  }

  boolean handleKeyTyped(char k) {
    if (active == null) return false;
    // printable
    if (k >= 32 && k != 127) {
      active.value += k;
      return true;
    }
    return false;
  }
}

// =============================================================
// HTTP helper (Java 11+ HttpClient)
// =============================================================

interface HttpListener {
  void onStart(String url);
  void onResponse(String url, int status, String body);
  void onError(String url, String message);
  void onBusy(String url);
}

static class Http {
  static final java.net.http.HttpClient client = java.net.http.HttpClient.newBuilder()
    .version(java.net.http.HttpClient.Version.HTTP_1_1)
    .connectTimeout(java.time.Duration.ofMillis(HTTP_TIMEOUT_MS))
    .build();

  static volatile boolean inFlight = false;   // allow only one request at a time
  static HttpListener listener;               // hook for UI logging

  static String postJson(String url, String json) {
    if (inFlight) { if (listener != null) listener.onBusy(url); /* non-blocking is fine */ }
    try {
      java.net.http.HttpRequest req = java.net.http.HttpRequest.newBuilder()
        .uri(java.net.URI.create(url))
        .timeout(java.time.Duration.ofMillis(HTTP_TIMEOUT_MS))
        .header("Content-Type", "application/json; charset=utf-8")
        .POST(java.net.http.HttpRequest.BodyPublishers.ofString(json))
        .build();
      if (listener != null) listener.onStart(url + " [POST json]");
      java.net.http.HttpResponse<String> res = client.send(req, java.net.http.HttpResponse.BodyHandlers.ofString());
      if (listener != null) {
        if (res.statusCode() >= 200 && res.statusCode() < 300) listener.onResponse(url, res.statusCode(), res.body());
        else listener.onError(url, "HTTP " + res.statusCode());
      }
      return (res.statusCode() >= 200 && res.statusCode() < 300) ? res.body() : null;
    } catch (Exception e) {
      if (listener != null) listener.onError(url, "EXCEPTION " + e);
      return null;
    }
  }
  
  static String postMultipart(String url, java.nio.file.Path file, String fileField, java.util.Map<String,String> fields) {
    String boundary = "----ansvr-boundary-" + System.currentTimeMillis();
    String CRLF = "\r\n";
    try {
      // Build multipart body in-memory (ok for single DSLR frames)
      java.io.ByteArrayOutputStream baos = new java.io.ByteArrayOutputStream();
      java.nio.charset.Charset utf8 = java.nio.charset.StandardCharsets.UTF_8;
  
      if (fields != null) {
        for (java.util.Map.Entry<String,String> e : fields.entrySet()) {
          baos.write(("--" + boundary + CRLF).getBytes(utf8));
          baos.write(("Content-Disposition: form-data; name=\"" + e.getKey() + "\"" + CRLF + CRLF).getBytes(utf8));
          baos.write((e.getValue() + CRLF).getBytes(utf8));
        }
      }
  
      // file part
      String filename = file.getFileName().toString();
      baos.write(("--" + boundary + CRLF).getBytes(utf8));
      baos.write(("Content-Disposition: form-data; name=\"" + fileField + "\"; filename=\"" + filename + "\"" + CRLF).getBytes(utf8));
      baos.write(("Content-Type: application/octet-stream" + CRLF + CRLF).getBytes(utf8));
      baos.write(java.nio.file.Files.readAllBytes(file));
      baos.write(CRLF.getBytes(utf8));
  
      // end
      baos.write(("--" + boundary + "--" + CRLF).getBytes(utf8));
  
      java.net.http.HttpRequest req = java.net.http.HttpRequest.newBuilder()
        .uri(java.net.URI.create(url))
        .timeout(java.time.Duration.ofMillis(HTTP_TIMEOUT_MS))
        .header("Content-Type", "multipart/form-data; boundary=" + boundary)
        .POST(java.net.http.HttpRequest.BodyPublishers.ofByteArray(baos.toByteArray()))
        .build();
  
      if (listener != null) listener.onStart(url + " [POST multipart " + filename + "]");
      java.net.http.HttpResponse<String> res = client.send(req, java.net.http.HttpResponse.BodyHandlers.ofString());
      if (listener != null) {
        if (res.statusCode() >= 200 && res.statusCode() < 300) listener.onResponse(url, res.statusCode(), res.body());
        else listener.onError(url, "HTTP " + res.statusCode());
      }
      return (res.statusCode() >= 200 && res.statusCode() < 300) ? res.body() : null;
    } catch (Exception e) {
      if (listener != null) listener.onError(url, "EXCEPTION " + e);
      return null;
    }
  }
  static String get(String url) {
    if (inFlight) {
      if (listener != null) listener.onBusy(url);
      return null;
    }
    inFlight = true;
    if (listener != null) listener.onStart(url);
    try {
      java.net.http.HttpRequest req = java.net.http.HttpRequest.newBuilder()
        .uri(java.net.URI.create(url))
        .timeout(java.time.Duration.ofMillis(HTTP_TIMEOUT_MS))
        .GET()
        .build();
      java.net.http.HttpResponse<String> res = client.send(req, java.net.http.HttpResponse.BodyHandlers.ofString());
      int code = res.statusCode();
      String body = res.body();
      if (code >= 200 && code < 300) {
        if (listener != null) listener.onResponse(url, code, body);
        return body;
      } else {
        if (listener != null) listener.onError(url, "HTTP " + code);
        println("[HTTP] " + code + " " + url);
        return null;
      }
    }
    catch (java.net.http.HttpTimeoutException te) {
      if (listener != null) listener.onError(url, "TIMEOUT");
      println("[HTTP] TIMEOUT " + url);
      return null;
    }
    catch (Exception e) {
      if (listener != null) listener.onError(url, "EXCEPTION " + e);
      println("[HTTP] GET failed: " + e + " url=" + url);
      return null;
    }
    finally {
      inFlight = false;
    }
  }
}

void drawHttpLightTopBar() {
  // Position: right side of the top bar (buttons are ~y=16..46)
  int cy = 31;                  // vertical center of your 30px buttons
  int r  = 7;                   // radius of the dot
  int padRight = 400;            // right padding from window edge
  int cx = width - padRight;    // x position

  // Label "HTTP" to the left of the dot for clarity
  String label = "HTTP";
  textAlign(RIGHT, CENTER);
  fill(200);
  text(label, cx - 16, cy);     // label ends 16px left of the dot

  // Dot: orange when a request is in flight, green when idle
  noStroke();
  fill(Http.inFlight ? color(255, 200, 80) : color(80, 200, 120));
  circle(cx, cy, r * 2);
}

boolean parseBool(String json, String key, boolean fallback) {
  try {
    String pattern = "";
    java.util.regex.Pattern p = java.util.regex.Pattern.compile(pattern);
    java.util.regex.Matcher m = p.matcher(json);
    if (m.find()) return "true".equals(m.group(1));
  }
  catch (Exception ignore) {
  }
  return fallback;
}

int drawWrappedText(String s, int x, int y, int maxW, int lh) {
  String[] words = splitTokens(s, " \n\t");
  String line = "";
  for (String w : words) {
    String test = line.length()==0 ? w : line + " " + w;
    if (textWidth(test) > maxW) {
      text(line, x, y);
      y += lh;
      line = w;
    } else line = test;
  }
  if (line.length()>0) {
    text(line, x, y);
    y += lh;
  }
  return y;
}

// =============================================================
// Extra helpers/classes appended
// =============================================================
Float parseFloatField(String json, String key) {
  try {
    String pattern = "\\\"" + key + "\\\"\\s*:\\s*([-+]?\\d*\\.?\\d+(?:[eE][-+]?\\d+)?)";
    java.util.regex.Matcher m = java.util.regex.Pattern.compile(pattern).matcher(json);
    if (m.find()) return Float.parseFloat(m.group(1));
  }
  catch (Exception ignore) {
  }
  return null;
}
String parseStringField(String json, String key) {
  try {
    java.util.regex.Matcher m = java.util.regex.Pattern
      .compile("\\\"" + key + "\\\"\\s*:\\s*\\\"(.*?)\\\"").matcher(json);
    if (m.find()) return m.group(1);
  } catch (Exception ignore) {}
  return null;
}
Long parseLongFieldLoose(String json, String key) {
  try {
    // Matches: "key": 123   OR   "key": "123"
    java.util.regex.Matcher m = java.util.regex.Pattern
      .compile("\\\"" + key + "\\\"\\s*:\\s*\\\"?(-?\\d+)\\\"?")
      .matcher(json);
    if (m.find()) return Long.parseLong(m.group(1));
  } catch (Exception ignore) {}
  return null;
}
Long parseLongField(String json, String key) {
  try {
    java.util.regex.Matcher m = java.util.regex.Pattern
      .compile("\\\"" + key + "\\\"\\s*:\\s*(-?\\d+)").matcher(json);
    if (m.find()) return Long.parseLong(m.group(1));
  } catch (Exception ignore) {}
  return null;
}


class Calibration {
  float altSPD; // steps per degree
  float azSPD;  // steps per degree
  Calibration(float altSPD, float azSPD) {
    this.altSPD = altSPD;
    this.azSPD = azSPD;
  }
}

class ClickTargetPanel {
  Float lastIX = null, lastIY = null; // image pixels
  int altSteps = 0, azSteps = 0;

  java.awt.Rectangle btnSend = new java.awt.Rectangle();
  java.awt.Rectangle btnZero = new java.awt.Rectangle();
  java.awt.Rectangle altMinus = new java.awt.Rectangle();
  java.awt.Rectangle altPlus  = new java.awt.Rectangle();
  java.awt.Rectangle azMinus  = new java.awt.Rectangle();
  java.awt.Rectangle azPlus   = new java.awt.Rectangle();

  void drawOverlay(ImageBrowser ib, int w, int h) {
    if (lastIX == null || lastIY == null || ib.current == null) return;

    // Image-space click → local draw-space
    PVector p  = ib.imageToLocal(lastIX, lastIY);
    PVector cL = ib.imageToLocal(ib.current.width/2f, ib.current.height/2f);

    // Center marker
    stroke(180);
    line(cL.x-8, cL.y, cL.x+8, cL.y);
    line(cL.x, cL.y-8, cL.x, cL.y+8);

    if(azSteps != 0 && altSteps != 0){
       // Click crosshair
      noFill();
      stroke(255);
      circle(p.x, p.y, 14);
      line(p.x-10, p.y, p.x+10, p.y);
      line(p.x, p.y-10, p.x, p.y+10);
      // Center-to-click guide
      stroke(255, 220);
      line(cL.x, cL.y, p.x, p.y);
      // Readout near click (steps)
      fill(0, 160);
      noStroke();
      float rx = p.x + 12, ry = p.y - 26;
      float rw = 160, rh = 40;
      rect(rx, ry, rw, rh, 6);
      fill(240);
      textAlign(LEFT, TOP);
      text(String.format("Az:%d  Alt:%d", azSteps, altSteps), rx + 8, ry + 8);
    }
    
  }

  void drawSidebar(int x, int y, int w, int h) {
    noStroke();
    fill(30);
    rect(x, y, w, h, 10);
    fill(235);
    textAlign(LEFT, TOP);
    

    float innerY = y + 10;
    fill(210);
    int rowH = 26;
    innerY += 6;
    drawStepper(x+10, (int)innerY, w-20, rowH, true);
    innerY += rowH + 8;
    drawStepper(x+10, (int)innerY, w-20, rowH, false);
    innerY += rowH + 10;

    int bw = 80, bh = 28;
    btnSend.setBounds(x + w - bw - 10, (int)innerY, bw, bh);
    btnZero.setBounds(x + 10, (int)innerY, 70, bh);
    drawButton(btnZero, "Zero");
    drawButton(btnSend, "Send");
  }

  void drawStepper(int x, int y, int w, int h, boolean isAz) {
    java.awt.Rectangle minus = isAz ? azMinus : altMinus;
    java.awt.Rectangle plus  = isAz ? azPlus  : altPlus;
    minus.setBounds(x, y, 28, h);
    plus.setBounds(x + w - 28, y, 28, h);

    int val = isAz ? azSteps : altSteps;

    noStroke();
    fill(48);
    rect(x, y, w, h, 6);
    fill(minus.contains(mouseX, mouseY) ? 90 : 70);
    rect(minus.x, minus.y, minus.width, minus.height, 6);
    fill(plus.contains(mouseX, mouseY) ? 90 : 70);
    rect(plus.x, plus.y, plus.width, plus.height, 6);
    fill(240);
    textAlign(CENTER, CENTER);
    text("-", minus.x + minus.width/2, minus.y + minus.height/2);
    text("+", plus.x + plus.width/2, plus.y + plus.height/2);

    fill(230);
    String label = isAz ? "Az" : "Alt";
    textAlign(CENTER, CENTER);
    text(label + ": " + val, x + w/2, y + h/2);
  }

  void drawButton(java.awt.Rectangle r, String label) {
    boolean hov = r.contains(mouseX, mouseY);
    noStroke();
    fill(hov ? 78 : 58);
    rect(r.x, r.y, r.width, r.height, 6);
    fill(240);
    textAlign(CENTER, CENTER);
    text(label, r.x + r.width/2, r.y + r.height/2);
  }

  void mousePressed(int mx, int my) {
    if (btnZero.contains(mx, my)) {
      altSteps = 0;
      azSteps = 0;
      return;
    }
    if (azMinus.contains(mx, my)) {
      azSteps -= stepDelta();
      return;
    }
    if (azPlus.contains(mx, my)) {
      azSteps += stepDelta();
      return;
    }
    if (altMinus.contains(mx, my)) {
      altSteps -= stepDelta();
      return;
    }
    if (altPlus.contains(mx, my)) {
      altSteps += stepDelta();
      return;
    }
    if (btnSend.contains(mx, my)) {
      scope.sendNudge(altSteps, azSteps);
    }
  }

  int stepDelta() {
    return (keyPressed && keyEvent != null && keyEvent.isShiftDown()) ? 10 : 1;
  }

  void handleViewportClick(int mx, int my, int vpX, int vpY, int vpW, int vpH) {
    if (mouseButton != LEFT) return;   // only left-click selects a target
    if (mx < vpX || my < vpY || mx > vpX+vpW || my > vpY+vpH) return;
    PVector img = imageBrowser.screenToImage(mx, my, vpX, vpY);
    if (img == null) return; // outside the drawn image

    lastIX = img.x;
    lastIY = img.y;

    // normalized signed offsets from center (edges ≈ ±0.5)
    float cx = imageBrowser.current.width  / 2f;
    float cy = imageBrowser.current.height / 2f;
    float nx = (img.x - cx) / imageBrowser.current.width;   // +right
    float ny = (cy  - img.y) / imageBrowser.current.height; // +up

    // high-precision FOV (full-frame) in degrees
    float fovAzDeg  = cfg.fovAzDeg;
    float fovAltDeg = cfg.fovAltDeg;

    // degrees offset from center
    float degAz  = nx * fovAzDeg  * ORIENT_AZ_SIGN;
    float degAlt = ny * fovAltDeg * ORIENT_ALT_SIGN;

    // steps
    azSteps  = round(degAz  * cal.azSPD);
    altSteps = round(degAlt * cal.altSPD);
  }
}



class StepsPerDegreePanel {
  java.awt.Rectangle altMinus = new java.awt.Rectangle();
  java.awt.Rectangle altPlus  = new java.awt.Rectangle();
  java.awt.Rectangle azMinus  = new java.awt.Rectangle();
  java.awt.Rectangle azPlus   = new java.awt.Rectangle();
  java.awt.Rectangle btnApply = new java.awt.Rectangle();
  java.awt.Rectangle btnPush  = new java.awt.Rectangle();

  void drawSidebar(int x, int y, int w, int h) {
    noStroke();
    fill(30);
    rect(x, y, w, h, 10);
    fill(235);
    textAlign(LEFT, TOP);
    

    int rowY = y + 5;
    drawSPDStepper(x+10, rowY, w-20, 26, true);
    rowY += 32;
    drawSPDStepper(x+10, rowY, w-20, 26, false);
    rowY += 8;

    int bw = 84, bh = 26;

    btnPush.setBounds(x + w - bw - 10, rowY + 30, bw, bh);
    drawButton(btnPush, "Push");
  }

  void drawSPDStepper(int x, int y, int w, int h, boolean isAlt) {
    java.awt.Rectangle minus = isAlt ? altMinus : azMinus;
    java.awt.Rectangle plus  = isAlt ? altPlus  : azPlus;
    minus.setBounds(x, y, 28, h);
    plus.setBounds(x + w - 28, y, 28, h);

    float val = isAlt ? cal.altSPD : cal.azSPD;

    noStroke();
    fill(48);
    rect(x, y, w, h, 6);
    fill(minus.contains(mouseX, mouseY) ? 90 : 70);
    rect(minus.x, minus.y, minus.width, minus.height, 6);
    fill(plus.contains(mouseX, mouseY) ? 90 : 70);
    rect(plus.x, plus.y, plus.width, plus.height, 6);
    fill(240);
    textAlign(CENTER, CENTER);
    text("-", minus.x + minus.width/2, minus.y + minus.height/2);
    text("+", plus.x + plus.width/2, plus.y + plus.height/2);

    fill(230);
    String label = isAlt ? "Alt steps/°" : "Az steps/°";
    textAlign(CENTER, CENTER);
    text(label + ": " + nf(val, 0, 2), x + w/2, y + h/2);
  }

  void drawButton(java.awt.Rectangle r, String label) {
    boolean hov = r.contains(mouseX, mouseY);
    noStroke();
    fill(hov ? 78 : 58);
    rect(r.x, r.y, r.width, r.height, 6);
    fill(240);
    textAlign(CENTER, CENTER);
    text(label, r.x + r.width/2, r.y + r.height/2);
  }

  void mousePressed(int mx, int my) {
    float delta = (keyPressed && keyEvent != null && keyEvent.isShiftDown()) ? 100 : 10; // hold Shift for ×10
    if (altMinus.contains(mx, my)) {
      cal.altSPD = max(1, cal.altSPD - delta);
      return;
    }
    if (altPlus.contains(mx, my)) {
      cal.altSPD = cal.altSPD + delta;
      return;
    }
    if (azMinus.contains(mx, my)) {
      cal.azSPD  = max(1, cal.azSPD - delta);
      return;
    }
    if (azPlus.contains(mx, my)) {
      cal.azSPD  = cal.azSPD + delta;
      return;
    }
    if (btnApply.contains(mx, my)) { /* already applied locally */
      return;
    }
    if (btnPush.contains(mx, my)) {
      String url = String.format("%s:%d/set_config?stepsPerDegreeAlt=%s&stepsPerDegreeAz=%s", API_BASE, API_PORT, nf(cal.altSPD, 0, 2), nf(cal.azSPD, 0, 2));
      Http.get(url);
      statusPanel.forcePollSoon();
    }
  }
}

// =============================================================
// HTTP Activity Panel — shows in-flight status & a scrollable log
// =============================================================
class HttpStatusPanel implements HttpListener {
  ArrayList<String> log = new ArrayList<>();
  boolean busy = false;
  String activeUrl = null;
  int scroll = 0; // how many lines from the end to skip (for scrolling)

  // UI controls
  java.awt.Rectangle upBtn = new java.awt.Rectangle();
  java.awt.Rectangle dnBtn = new java.awt.Rectangle();

  void drawSidebar(int x, int y, int w, int h) {
    noStroke();
    fill(30);
    rect(x, y, w, h, 10);
    // Header
    fill(235);
    textAlign(LEFT, TOP);
    text("HTTP Activity", x+10, y+8);

    // Indicator light
    int r = 7;
    int ix = x + w - 18;
    int iy = y + 18;
    noStroke();
    fill(busy ? color(255, 200, 80) : color(80, 200, 120));
    circle(ix, iy, r*2);

    // Active URL (truncated)
    fill(200);
    textAlign(LEFT, TOP);
    String shortUrl = activeUrl == null ? "idle" : activeUrl;
    if (shortUrl.length() > 54) shortUrl = shortUrl.substring(0, 54) + "…";
    text(shortUrl, x+10, y+28);

    // Scroll buttons
    int sbY = y + h - 28;
    upBtn.setBounds(x + w - 54, sbY, 20, 20);
    dnBtn.setBounds(x + w - 28, sbY, 20, 20);
    drawButton(upBtn, "▲");
    drawButton(dnBtn, "▼");

    // Log viewport
    int top = y + 52;
    int bottom = sbY - 6;
    int lineH = 16;
    int maxLines = max(0, (bottom - top) / lineH);

    int end = max(0, log.size() - scroll);
    int start = max(0, end - maxLines);

    fill(210);
    textAlign(LEFT, TOP);
    for (int i = start, yy = top; i < end; i++, yy += lineH) {
      String s = log.get(i);
      // simple truncation to panel width
      String shown = s;
      while (textWidth(shown) > w - 20 && shown.length() > 3) shown = shown.substring(1);
      text(shown, x+10, yy);
    }
  }

  void drawButton(java.awt.Rectangle r, String label) {
    boolean hov = r.contains(mouseX, mouseY);
    noStroke();
    fill(hov ? 78 : 58);
    rect(r.x, r.y, r.width, r.height, 6);
    fill(240);
    textAlign(CENTER, CENTER);
    text(label, r.x + r.width/2, r.y + r.height/2);
  }

  void mousePressed(int mx, int my) {
    if (upBtn.contains(mx, my)) {
      scroll = min(max(0, log.size()), scroll + 3);
    }
    if (dnBtn.contains(mx, my)) {
      scroll = max(0, scroll - 3);
    }
  }

  // ---- HttpListener hooks ----
  public void onStart(String url) {
    busy = true;
    activeUrl = url;
    add("→ GET " + url);
  }
  public void onResponse(String url, int status, String body) {
    busy = false;
    add("← " + status + " OK " + url + " (" + (body==null?0:body.length()) + "B)");
    activeUrl = null;
  }
  public void onError(String url, String message) {
    busy = false;
    add("× " + message + " " + url);
    activeUrl = null;
  }
  public void onBusy(String url) {
    add("! BUSY: attempted " + url);
  }

  void add(String msg) {
    String ts = new java.text.SimpleDateFormat("HH:mm:ss").format(new java.util.Date());
    log.add("[" + ts + "] " + msg);
    if (log.size() > 500) log.remove(0);
  }
}

// ================================
// SettingsWindow — popup settings
// ================================
class SettingsWindow extends PApplet {
  // Parent sketch + config + optional callback when the popup closes
  final PApplet owner;
  final Config cfg;
  final Runnable onClose;
  ArrayList<SFloatField> fieldsFloat = new ArrayList<>();

  // UI
  PFont f;
  ArrayList<SField> fields = new ArrayList<>();
  java.awt.Rectangle btnSave = new java.awt.Rectangle();
  java.awt.Rectangle btnCancel = new java.awt.Rectangle();

  // Ensure we only dispose this window (not the main app)
  boolean _closed = false;

  // ---- ctor ----
  SettingsWindow(PApplet owner, Config cfg, Runnable onClose) {
    this.owner = owner;
    this.cfg = cfg;
    this.onClose = onClose;
  }

  // ---- Processing lifecycle ----
  public void settings() {
    size(520, 900);
  }

  public void setup() {
    surface.setTitle("Settings");
    f = createFont("Inter", 14, true);
    textFont(f);

    // Build fields (adjust/remove if you expose fewer settings)
    int y = 60;
    int lh = 34;

    addField("Window Width", () -> cfg.windowW, v -> cfg.windowW = v, 20, y);
    y += lh;
    addField("Window Height", () -> cfg.windowH, v -> cfg.windowH = v, 20, y);
    y += lh;

    addField("Sidebar Width", () -> cfg.sidebarW, v -> cfg.sidebarW = v, 10, y);
    y += lh;
    addField("Sidebar Pad", () -> cfg.sidebarPad, v -> cfg.sidebarPad = v, 2, y);
    y += lh;
    addField("Viewport X", () -> cfg.vpX, v -> cfg.vpX = v, 2, y);
    y += lh;

    // Panel positions/heights (absolute Y & H)
    addField("Click Y", () -> cfg.clickY, v -> cfg.clickY = v, 10, y);
    y += lh;
    addField("Click H", () -> cfg.clickH, v -> cfg.clickH = v, 10, y);
    y += lh;
    addField("Nudge Y", () -> cfg.nudgeY, v -> cfg.nudgeY = v, 10, y);
    y += lh;
    addField("Nudge H", () -> cfg.nudgeH, v -> cfg.nudgeH = v, 10, y);
    y += lh;
    addField("SPD Y", () -> cfg.spdY, v -> cfg.spdY   = v, 10, y);
    y += lh;
    addField("SPD H", () -> cfg.spdH, v -> cfg.spdH   = v, 10, y); y += lh;
    addField("Trim Y",       () -> cfg.trimY, v -> cfg.trimY = v, 10, y); y += lh;
    addField("Trim H",       () -> cfg.trimH, v -> cfg.trimH = v, 10, y); y += lh;
    addField("Goto Panel Y",      () -> cfg.gotoY, v -> cfg.gotoY = v, 10, y); y += lh;
    addField("Goto Panel H",      () -> cfg.gotoH, v -> cfg.gotoH = v, 10, y); y += lh;
    addField("SetFrom Panel Y",   () -> cfg.setFromY,  v -> cfg.setFromY  = v, 10, y); y += lh;
    addField("SetFrom Panel H",   () -> cfg.setFromH,  v -> cfg.setFromH  = v, 10, y); y += lh;
    addFloatField("FOV Az (deg)", () -> cfg.fovAzDeg, v -> cfg.fovAzDeg  = v, 0.001f, y); y += lh;
    addFloatField("FOV Alt (deg)", () -> cfg.fovAltDeg, v -> cfg.fovAltDeg = v, 0.001f, y); y += lh;
    
  }

  public void draw() {
    background(24);
    fill(230);
    textAlign(LEFT, TOP);
    text("Settings", 20, 16);

    for (SField f : fields) f.draw();
    for (SFloatField f : fieldsFloat) f.draw();
    // Buttons
    btnSave.setBounds(width - 200, height - 44, 80, 28);
    btnCancel.setBounds(width - 110, height - 44, 80, 28);
    drawButton(btnSave, "Save");
    drawButton(btnCancel, "Cancel");
  }

  // ---- Input ----
  public void mousePressed() {
    // Stepper fields first
    for (SField f : fields) {
      if (f.mousePressed(mouseX, mouseY)) return;
    }

    // Save: apply things that affect the main window here
    if (btnSave.contains(mouseX, mouseY)) {
      // Example: apply window size to the main sketch
      //owner.surface.setSize(cfg.windowW, cfg.windowH);

      if (onClose != null) onClose.run(); // e.g., clear settingsOpen flag in parent
      closeSelf();                        // close ONLY this popup
      return;
    }

    // Cancel: just close the popup (do not apply changes)
    if (btnCancel.contains(mouseX, mouseY)) {
      if (onClose != null) onClose.run();
      closeSelf();                        // close ONLY this popup
      return;
    }
  }

  // ---- Helpers ----
  void addField(String name,
    java.util.function.Supplier<Integer> get,
    java.util.function.Consumer<Integer> set,
    int step,
    int y) {
    fields.add(new SField(name, get, set, step, 20, y, 480, 28));
  }

  void drawButton(java.awt.Rectangle r, String label) {
    boolean hov = r.contains(mouseX, mouseY);
    noStroke();
    fill(hov ? color(70, 120, 255) : 48);
    rect(r.x, r.y, r.width, r.height, 6);
    fill(240);
    textAlign(CENTER, CENTER);
    text(label, r.x + r.width / 2, r.y + r.height / 2);
  }

  void closeSelf() {
    if (_closed) return;
    _closed = true;
    // Hide and dispose ONLY this window
    surface.setVisible(false);
    dispose();
  }

  // Ensure OS window "X" only closes this popup
  @Override
    public void exit() {
    closeSelf();
  }

  void addFloatField(String name,
    java.util.function.Supplier<Float> get,
    java.util.function.Consumer<Float> set,
    float step,
    int y) {
    fieldsFloat.add(new SFloatField(name, get, set, step, 20, y, 480, 28));
  }


  class SFloatField {
    final String name;
    final java.util.function.Supplier<Float> get;
    final java.util.function.Consumer<Float> set;
    final float step;
    final java.awt.Rectangle minus, plus, box;
    final int x, y, w, h;

    SFloatField(String name,
      java.util.function.Supplier<Float> get,
      java.util.function.Consumer<Float> set,
      float step, int x, int y, int w, int h) {
      this.name = name;
      this.get = get;
      this.set = set;
      this.step = step;
      this.x = x;
      this.y = y;
      this.w = w;
      this.h = h;
      minus = new java.awt.Rectangle(x + w - 140, y, 28, h);
      plus  = new java.awt.Rectangle(x + w - 36, y, 28, h);
      box   = new java.awt.Rectangle(x + w - 108, y, 68, h);
    }

    void draw() {
      fill(200);
      textAlign(LEFT, CENTER);
      text(name, x + 6, y + h / 2);

      // value box
      noStroke();
      fill(48);
      rect(box.x, box.y, box.width, box.height, 6);
      fill(230);
      textAlign(CENTER, CENTER);
      text(nf(get.get(), 0, 4), box.x + box.width / 2, box.y + box.height / 2);

      // steppers
      noStroke();
      fill(minus.contains(mouseX, mouseY) ? 90 : 70);
      rect(minus.x, minus.y, minus.width, minus.height, 6);
      fill(plus.contains(mouseX, mouseY) ? 90 : 70);
      rect(plus.x, plus.y, plus.width, plus.height, 6);
      fill(240);
      textAlign(CENTER, CENTER);
      text("-", minus.x + minus.width / 2, minus.y + minus.height / 2);
      text("+", plus.x + plus.width / 2, plus.y + plus.height / 2);
    }

    boolean mousePressed(int mx, int my) {
      float delta = (keyPressed && keyEvent != null && keyEvent.isShiftDown()) ? step * 10f : step;
      if (minus.contains(mx, my)) {
        set.accept(get.get() - delta);
        return true;
      }
      if (plus.contains(mx, my)) {
        set.accept(get.get() + delta);
        return true;
      }
      return false;
    }
  }
  // ---- Inner class: numeric field with +/- steppers ----
  class SField {
    final String name;
    final java.util.function.Supplier<Integer> get;
    final java.util.function.Consumer<Integer> set;
    final int step;
    final java.awt.Rectangle minus, plus, box;
    final int x, y, w, h;

    SField(String name,
      java.util.function.Supplier<Integer> get,
      java.util.function.Consumer<Integer> set,
      int step, int x, int y, int w, int h) {
      this.name = name;
      this.get = get;
      this.set = set;
      this.step = step;
      this.x = x;
      this.y = y;
      this.w = w;
      this.h = h;
      minus = new java.awt.Rectangle(x + w - 140, y, 28, h);
      plus  = new java.awt.Rectangle(x + w - 36, y, 28, h);
      box   = new java.awt.Rectangle(x + w - 108, y, 68, h);
    }

    void draw() {
      fill(200);
      textAlign(LEFT, CENTER);
      text(name, x + 6, y + h / 2);

      // value box
      noStroke();
      fill(48);
      rect(box.x, box.y, box.width, box.height, 6);
      fill(230);
      textAlign(CENTER, CENTER);
      text(str(get.get()), box.x + box.width / 2, box.y + box.height / 2);

      // steppers
      noStroke();
      fill(minus.contains(mouseX, mouseY) ? 90 : 70);
      rect(minus.x, minus.y, minus.width, minus.height, 6);
      fill(plus.contains(mouseX, mouseY) ? 90 : 70);
      rect(plus.x, plus.y, plus.width, plus.height, 6);
      fill(240);
      textAlign(CENTER, CENTER);
      text("-", minus.x + minus.width / 2, minus.y + minus.height / 2);
      text("+", plus.x + plus.width / 2, plus.y + plus.height / 2);
    }

    boolean mousePressed(int mx, int my) {
      int delta = (keyPressed && keyEvent != null && keyEvent.isShiftDown()) ? step * 5 : step;
      if (minus.contains(mx, my)) {
        set.accept(max(0, get.get() - delta));
        return true;
      }
      if (plus.contains(mx, my)) {
        set.accept(get.get() + delta);
        return true;
      }
      return false;
    }
  }
}

// =============================================================
// NudgePanel — enable/disable arrow-key nudging & step size controls
// =============================================================
class NudgePanel {
  java.awt.Rectangle toggleRect = new java.awt.Rectangle();
  java.awt.Rectangle minusRect  = new java.awt.Rectangle();
  java.awt.Rectangle plusRect   = new java.awt.Rectangle();
  // Arrow pad rects
  java.awt.Rectangle upRect     = new java.awt.Rectangle();
  java.awt.Rectangle downRect   = new java.awt.Rectangle();
  java.awt.Rectangle leftRect   = new java.awt.Rectangle();
  java.awt.Rectangle rightRect  = new java.awt.Rectangle();

  void drawSidebar(int x, int y, int w, int h) {
    // panel bg
    noStroke();
    fill(30);
    rect(x, y, w, h, 10);
    fill(235);
    textAlign(LEFT, TOP);
    text("Nudge Control", x+10, y+8);

    // Toggle pill (right side)
    boolean on = scope.isNudgingEnabled();
    int pillW = 60, pillH = 26;
    int px = x + w - pillW - 12;
    int py = y + 8;
    toggleRect.setBounds(px, py, pillW, pillH);

    boolean hov = toggleRect.contains(mouseX, mouseY);
    noStroke();
    fill(on ? color(70, 200, 120) : (hov ? 90 : 70));
    rect(px, py, pillW, pillH, pillH/2);
    fill(255);
    float knobX = on ? (px + pillW - pillH/2) : (px + pillH/2);
    circle(knobX, py + pillH/2, pillH-6);

    // Label next to pill
    fill(230);
    textAlign(LEFT, CENTER);
    text(on ? "Enabled" : "Disabled", x + 10, 10 + py + pillH/2);

    // Arrow pad (center)
    int cx = x + w/2;
    int cy = y + 92; // slightly below toggle
    int s  = 34;     // square size
    int g  = 6;      // gap

    upRect.setBounds   (cx - s/2, cy - s - g, s, s);
    downRect.setBounds (cx - s/2, cy + g, s, s);
    leftRect.setBounds (cx - s - g, cy - s/2, s, s);
    rightRect.setBounds(cx + g, cy - s/2, s, s);

    drawArrowKeyRect(upRect, on, UP, "▲");
    drawArrowKeyRect(downRect, on, DOWN, "▼");
    drawArrowKeyRect(leftRect, on, LEFT, "◀");
    drawArrowKeyRect(rightRect, on, RIGHT, "▶");

    // Step size row
    int rowY = y + h - 34;
    int rowH = 26;
    int btnW = 30;
    minusRect.setBounds(x + 10, rowY, btnW, rowH);
    plusRect.setBounds(x + w - btnW - 10, rowY, btnW, rowH);

    noStroke();
    fill(minusRect.contains(mouseX, mouseY) ? 90 : 70);
    rect(minusRect.x, minusRect.y, minusRect.width, minusRect.height, 6);
    fill(plusRect.contains(mouseX, mouseY) ? 90 : 70);
    rect(plusRect.x, plusRect.y, plusRect.width, plusRect.height, 6);
    fill(240);
    textAlign(CENTER, CENTER);
    text("-", minusRect.x + minusRect.width/2, minusRect.y + minusRect.height/2);
    text("+", plusRect.x + plusRect.width/2, plusRect.y + plusRect.height/2);

    // Step display
    fill(230);
    textAlign(CENTER, CENTER);
    text("Step size: " + scope.stepSize + (keyPressed && keyEvent != null && keyEvent.isShiftDown() ? " (×5 w/ Shift)" : ""), x + w/2, rowY + rowH/2);
  }

  void drawArrowKeyRect(java.awt.Rectangle r, boolean enabled, int keyCode, String glyph) {
    boolean hov = r.contains(mouseX, mouseY);
    boolean flash = (scope.lastArrowKey == keyCode) && (millis() - scope.lastArrowAt < 200);
    noStroke();
    int base = enabled ? 70 : 50;
    fill(flash ? color(90, 160, 255) : (hov ? max(90, base) : base));
    rect(r.x, r.y, r.width, r.height, 6);
    fill(240);
    textAlign(CENTER, CENTER);
    text(glyph, r.x + r.width/2, r.y + r.height/2 + 1);
  }

  void mousePressed(int mx, int my) {
    if (toggleRect.contains(mx, my)) {
      scope.setNudgingEnabled(!scope.isNudgingEnabled());
      return;
    }
    int delta = (keyPressed && keyEvent != null && keyEvent.isShiftDown()) ? 10 : 1;
    if (minusRect.contains(mx, my)) {
      scope.stepSize = max(1, scope.stepSize - delta);
      return;
    }
    if (plusRect.contains(mx, my)) {
      scope.stepSize = min(100000, scope.stepSize + delta);
      return;
    }

    // Clickable D-pad
    if (scope.isNudgingEnabled()) {
      boolean shifted = (keyPressed && keyEvent != null && keyEvent.isShiftDown());
      if (upRect.contains(mx, my)) {
        scope.handleKeyNudge(UP, shifted);
        return;
      }
      if (downRect.contains(mx, my)) {
        scope.handleKeyNudge(DOWN, shifted);
        return;
      }
      if (leftRect.contains(mx, my)) {
        scope.handleKeyNudge(LEFT, shifted);
        return;
      }
      if (rightRect.contains(mx, my)) {
        scope.handleKeyNudge(RIGHT, shifted);
        return;
      }
    }
  }
}

class TargetGotoPanel {
  UITextField field;
  java.awt.Rectangle btn = new java.awt.Rectangle();

  TargetGotoPanel() {
    // field created lazily in drawSidebar because we need absolute coords
  }

  void drawSidebar(int x, int y, int w, int h) {
    // panel bg
    noStroke();
    fill(30);
    rect(x, y, w, h, 10);
    // header
    fill(235);
    textAlign(LEFT, TOP);
  

    // lay out text field and button
    float fy = y + 5;
    float fh = 26;
    float fw = w - 110;
    float fx = x + 10;

    if (field == null) {
      field = new UITextField(fx, fy, fw, fh, "Goto By Target Name", (name) -> submit(name));
    } else {
      // keep it positioned with the panel
      field.x = fx;
      field.y = fy;
      field.w = fw;
      field.h = fh;
    }
    field.draw();

    // button
    int bw = 80, bh = (int)fh;
    btn.setBounds(x + w - bw - 10, (int)fy, bw, bh);
    boolean hov = btn.contains(mouseX, mouseY);
    noStroke();
    fill(hov ? 78 : 58);
    rect(btn.x, btn.y, btn.width, btn.height, 6);
    fill(240);
    textAlign(CENTER, CENTER);
    text("GoTo", btn.x + btn.width/2, btn.y + btn.height/2);
  }

  void mousePressed(int mx, int my) {
    if (field != null) field.mousePressed(mx, my);
    if (btn.contains(mx, my)) submit(field != null ? field.value.trim() : "");
  }

  void submit(String name) {
    if (name == null || name.isEmpty()) return;
    String url = String.format("%s:%d/goto_target?target=%s", API_BASE, API_PORT, urlEncode(name));
    Http.get(url);
  }
}

class TargetSetFromPanel {
  UITextField field;
  java.awt.Rectangle btn = new java.awt.Rectangle();

  TargetSetFromPanel() {
  }

  void drawSidebar(int x, int y, int w, int h) {
    noStroke();
    fill(30);
    rect(x, y, w, h, 10);
    fill(235);
    textAlign(LEFT, TOP);
 

    float fy = y + 5;
    float fh = 26;
    float fw = w - 110;
    float fx = x + 10;

    if (field == null) {
      field = new UITextField(fx, fy, fw, fh, "Set From Target Name", (name) -> submit(name));
    } else {
      field.x = fx;
      field.y = fy;
      field.w = fw;
      field.h = fh;
    }
    field.draw();

    int bw = 80, bh = (int)fh;
    btn.setBounds(x + w - bw - 10, (int)fy, bw, bh);
    boolean hov = btn.contains(mouseX, mouseY);
    noStroke();
    fill(hov ? 78 : 58);
    rect(btn.x, btn.y, btn.width, btn.height, 6);
    fill(240);
    textAlign(CENTER, CENTER);
    text("Set", btn.x + btn.width/2, btn.y + btn.height/2);
  }

  void mousePressed(int mx, int my) {
    if (field != null) field.mousePressed(mx, my);
    if (btn.contains(mx, my)) submit(field != null ? field.value.trim() : "");
  }

  void submit(String name) {
    if (name == null || name.isEmpty()) return;
    String url = String.format("%s:%d/set_from_target?target=%s", API_BASE, API_PORT, urlEncode(name));
    Http.get(url);
  }
}

// =============================================================
// RateTrimPanel — fine RA/Dec rate trims (arcsec/second)
// GET /set_rate_trim?dra_asps=<arcsec/s>&ddec_asps=<arcsec/s>
// =============================================================
class RateTrimPanel {
  // UI rects
  private final java.awt.Rectangle raMinus = new java.awt.Rectangle();
  private final java.awt.Rectangle raPlus  = new java.awt.Rectangle();
  private final java.awt.Rectangle deMinus = new java.awt.Rectangle();
  private final java.awt.Rectangle dePlus  = new java.awt.Rectangle();
  private final java.awt.Rectangle btnApply = new java.awt.Rectangle();

  // Stored values (arcsec/s)
  float dra_asps  = 0.00f;
  float ddec_asps = 0.00f;

  // Limits (tweak if you want wider)
  final float MIN_TRIM = -50f;
  final float MAX_TRIM =  50f;

  void drawSidebar(int x, int y, int w, int h) {
    noStroke(); fill(30); rect(x, y, w, h, 10);


    int rowY = y + 10;
    drawTrimStepper(x+10, rowY, w-20, 26, true);  rowY += 32; // RA
    drawTrimStepper(x+10, rowY, w-20, 26, false); rowY += 10; // Dec

    int bw = 84, bh = 26;
    btnApply.setBounds(x + w - bw - 10, rowY + 30, bw, bh);
    drawButton(btnApply, "Push");
  }

  private void drawTrimStepper(int x, int y, int w, int h, boolean isRA) {
    java.awt.Rectangle minus = isRA ? raMinus : deMinus;
    java.awt.Rectangle plus  = isRA ? raPlus  : dePlus;
    minus.setBounds(x, y, 28, h);
    plus.setBounds(x + w - 28, y, 28, h);

    float val = isRA ? dra_asps : ddec_asps;

    noStroke(); fill(48); rect(x, y, w, h, 6);
    fill(minus.contains(mouseX, mouseY) ? 90 : 70); rect(minus.x, minus.y, minus.width, minus.height, 6);
    fill(plus.contains(mouseX, mouseY) ? 90 : 70);  rect(plus.x,  plus.y,  plus.width,  plus.height,  6);
    fill(240); textAlign(CENTER, CENTER);
    text("-", minus.x + minus.width/2, minus.y + minus.height/2);
    text("+", plus.x  + plus.width/2,  plus.y  + plus.height/2);

    fill(230);
    String label = isRA ? "ΔRA" : "ΔDec";
    textAlign(CENTER, CENTER);
    // show two decimals
    text(label + ": " + nf(val, 0, 2), x + w/2, y + h/2);
  }

  private void drawButton(java.awt.Rectangle r, String label) {
    boolean hov = r.contains(mouseX, mouseY);
    noStroke(); fill(hov ? 78 : 58); rect(r.x, r.y, r.width, r.height, 6);
    fill(240); textAlign(CENTER, CENTER); text(label, r.x + r.width/2, r.y + r.height/2);
  }

  void mousePressed(int mx, int my) {
    // step = 0.01 arcsec/s; hold Shift for ×10 (0.10), Ctrl for ×100 (1.00)
    float step = 0.01f;
    if (keyPressed && keyEvent != null) {
      if (keyEvent.isShiftDown()) step *= 10f;
      if (keyEvent.isControlDown()) step *= 100f;
    }

    if (raMinus.contains(mx, my)) { dra_asps  = constrain(dra_asps  - step, MIN_TRIM, MAX_TRIM); return; }
    if (raPlus.contains(mx, my))  { dra_asps  = constrain(dra_asps  + step, MIN_TRIM, MAX_TRIM); return; }
    if (deMinus.contains(mx, my)) { ddec_asps = constrain(ddec_asps - step, MIN_TRIM, MAX_TRIM); return; }
    if (dePlus.contains(mx, my))  { ddec_asps = constrain(ddec_asps + step, MIN_TRIM, MAX_TRIM); return; }

    if (btnApply.contains(mx, my)) {
      // format with two decimals
      String url = String.format("%s:%d/set_rate_trim?dra_asps=%s&ddec_asps=%s",
          API_BASE, API_PORT, nf(dra_asps, 0, 2), nf(ddec_asps, 0, 2));
      Http.get(url);


    }
  }
}
// =============================================================
// MODULE: PlateSolver — background ANSVR submit + overlay (+ deep debug)
// =============================================================
class PlateSolver {
  final String BASE = "http://127.0.0.1:8100";
  final ImageBrowser browser;

  String session = null;
  volatile boolean inFlight = false;

  long lastSubmittedMtime = 0L;
  Path lastSubmittedPath = null;
  
  // ---- expose last solve for other modules ----
  volatile Float lastRaDeg = null;     // J2000 RA degrees of the last solved frame
  volatile Float lastDecDeg = null;    // J2000 Dec degrees of the last solved frame
  volatile long   lastSolveEpochSec = 0; // UTC epoch (seconds) when we stored it

  class Ann {
    final float x, y;      // pixel coords (origin top-left)
    final float radiusPx;  // optional
    final String name;
    Ann(float x, float y, float r, String n){ this.x=x; this.y=y; this.radiusPx=r; this.name=n; }
  }
  final java.util.Map<String, java.util.List<Ann>> annsByPath = new java.util.HashMap<>();

  PlateSolver(ImageBrowser browser){ this.browser = browser; }

  // Call each frame from draw()
  void tick() {
    if (browser == null || browser.files == null || browser.files.isEmpty()) return;
    Path newest = browser.files.get(browser.files.size()-1);
    long mt = mtime(newest);
    if (!inFlight && mt > lastSubmittedMtime) {
      lastSubmittedMtime = mt;
      lastSubmittedPath = newest;
      println("[PlateSolver] New file detected → submit: " + newest.getFileName() + " (mtime=" + mt + ")");
      startSolve(newest);
    }
  }

  // ---- Site/time for Alt/Az (set by StatusPanel) ----
  double siteLatDeg = Double.NaN;   // +N (deg)
  double siteLonDeg = Double.NaN;   // +E (deg; West is negative)
  long   siteEpochSec = 0L;         // UTC seconds
  
  void updateSite(double latDeg, double lonDeg, long epochSec) {
    siteLatDeg   = latDeg;
    siteLonDeg   = lonDeg;
    siteEpochSec = epochSec;
  }
  
  // ----- Astronomy helpers: RA/Dec -> Alt/Az -----
  double[] raDecToAltAz(double raDeg, double decDeg, long epochSecondsUTC, double latDeg, double lonDeg) {
    double raRad  = Math.toRadians(raDeg);
    double decRad = Math.toRadians(decDeg);
    double latRad = Math.toRadians(latDeg);
  
    double lstHours = lstHoursFromEpoch(epochSecondsUTC, lonDeg);
    double lstDeg   = lstHours * 15.0d;
  
    double haDeg = normalizeDeg(lstDeg - raDeg);
    double haRad = Math.toRadians(haDeg);
  
    double sinAlt = Math.sin(decRad)*Math.sin(latRad)
                  + Math.cos(decRad)*Math.cos(latRad)*Math.cos(haRad);
    double altRad = Math.asin(clamp(sinAlt, -1.0d, 1.0d));
  
    double y = -Math.sin(haRad) * Math.cos(decRad);
    double x =  Math.sin(decRad) * Math.cos(latRad)
              - Math.cos(decRad) * Math.sin(latRad) * Math.cos(haRad);
    double azRad = Math.atan2(y, x);
  
    double altDeg = Math.toDegrees(altRad);
    double azDeg  = normalizeDeg(Math.toDegrees(azRad));
    return new double[]{ altDeg, azDeg };
  }
  
  // LST hours from epoch + longitude (deg East; West negative)
  double lstHoursFromEpoch(long epochSecondsUTC, double lonDeg) {
    double jd = jdFromUnixSeconds(epochSecondsUTC);
    double d  = jd - 2451545.0d;
    double gmstHours = 18.697374558d + 24.06570982441908d * d; // Meeus
    double lst = gmstHours + (lonDeg / 15.0d);
    lst = lst % 24.0d; if (lst < 0) lst += 24.0d;
    return lst;
  }

  double jdFromUnixSeconds(long epochSecondsUTC) {
    if (epochSecondsUTC > 1_000_000_000_000L) epochSecondsUTC /= 1000L; // guard ms
    return (epochSecondsUTC / 86400.0d) + 2440587.5d;
  }
  
  double normalizeDeg(double a) { a %= 360.0d; return (a < 0) ? (a + 360.0d) : a; }
  double clamp(double v, double lo, double hi) { return v < lo ? lo : (v > hi ? hi : v); }

  // Draw overlay for a particular file (if solved)
  void drawOverlayFor(Path path, ImageBrowser ib, int viewportW, int viewportH) {
    if (path == null) return;
    java.util.List<Ann> list = annsByPath.get(path.toString());
    if (list == null || list.isEmpty()) return;

    stroke(255,60,60); fill(255,60,60);
    textAlign(LEFT, TOP);
    for (Ann a : list) {
      PVector p0 = ib.imageToLocal(a.x - 10, a.y - 10);
      PVector p1 = ib.imageToLocal(a.x + 10, a.y + 10);
      if (p1.x < 0 || p1.y < 0 || p0.x > viewportW || p0.y > viewportH) continue;

      noFill();
      stroke(255,60,60);
      rect(p0.x, p0.y, p1.x - p0.x, p1.y - p0.y);

      fill(255,60,60);
      text(a.name, p0.x + 1, p0.y - 12);
    }
  }

  // ---------- solve pipeline ----------
  void startSolve(Path file) {
    inFlight = true;
    new Thread(() -> {
      try {
        println("[PlateSolver] Starting solve for: " + file.getFileName());
        if (session == null) session = login();
        if (session == null) throw new RuntimeException("ANSVR login failed");

        long subId = upload(file, session);
        if (subId <= 0) throw new RuntimeException("Upload failed");
        println("[PlateSolver] Submission id: " + subId);

        int jobId = waitForJob(subId, 60);
        if (jobId <= 0) throw new RuntimeException("No job created");
        println("[PlateSolver] Job id: " + jobId);

        // Log job status + calibration so we know it actually solved
        logJobStatusAndCalibration(jobId);

        // Try annotations (pixel coords + names)
        java.util.List<Ann> list = fetchAnnotations(jobId);
        int count = (list == null ? 0 : list.size());
        println("[PlateSolver] Annotations parsed: " + count + " for " + file.getFileName());
        if (count > 0) {
          for (int i = 0; i < Math.min(5, list.size()); i++) {
            Ann a = list.get(i);
            println("  • " + a.name + " @ (" + nf(a.x,0,1) + ", " + nf(a.y,0,1) + ")");
          }
          annsByPath.put(file.toString(), list);
          println("[PlateSolver] Stored overlays for " + file.getFileName());
        } else {
          // As a sanity check, show objects_in_field (names only)
          java.util.List<String> names = fetchObjectsInField(jobId);
          if (!names.isEmpty()) {
            println("[PlateSolver] objects_in_field (" + names.size() + "): " +
                    (names.size() <= 8 ? names : names.subList(0,8)) + (names.size()>8 ? " …" : ""));
          } else {
            println("[PlateSolver] objects_in_field: (empty)");
          }
        }
      } catch (Exception ex) {
        println("[PlateSolver] ERROR: " + ex);
      } finally {
        inFlight = false;
      }
    }).start();
  }

  String login() {
    try {
      String url = BASE + "/api/login";
      String payload = "{\"apikey\":\"ansvr\"}";
      String resp = Http.postJson(url, payload);
      String sess = parseStringField(resp, "session");
      if (sess != null && sess.length() > 0) {
        println("[PlateSolver] Logged in (session=" + sess + ")");
        return sess;
      }
      println("[PlateSolver] Login response without session: " + resp);
    } catch (Exception e) {
      println("[PlateSolver] login failed: " + e);
    }
    return null;
  }

  long upload(Path file, String sess) {
    try {
      String url = BASE + "/api/upload";
      String reqJson = "{\"session\":\"" + sess + "\","
                     + "\"allow_commercial_use\":\"d\","
                     + "\"publicly_visible\":\"n\"}";
      java.util.Map<String,String> fields = new java.util.HashMap<>();
      fields.put("request-json", reqJson);

      println("[PlateSolver] Uploading: " + file.getFileName());
      String resp = Http.postMultipart(url, file, "file", fields);
      if (resp == null) { println("[PlateSolver] upload: null response"); return -1L; }

      String status = parseStringField(resp, "status");
      if (status == null || !"success".equalsIgnoreCase(status)) {
        println("[PlateSolver] upload: non-success response: " + resp);
        return -1L;
      }
      Long subid = parseLongFieldLoose(resp, "subid");
      if (subid == null) subid = parseLongFieldLoose(resp, "submissionid");
      if (subid == null) { println("[PlateSolver] upload: no subid in: " + resp); return -1L; }
      return subid.longValue();

    } catch (Exception e) {
      println("[PlateSolver] upload failed: " + e);
      return -1L;
    }
  }

  int waitForJob(long subId, int maxPolls) {
    for (int i = 0; i < maxPolls; i++) {
      try {
        String resp = Http.get(BASE + "/api/submissions/" + subId);
        int jobId = firstJobId(resp);
        if (jobId > 0) return jobId;
        if (i == 0 || (i+1) % 10 == 0) println("[PlateSolver] waiting for job… poll " + (i+1));
      } catch (Exception ignore) {}
      try { Thread.sleep(1500); } catch (InterruptedException ie) {}
    }
    println("[PlateSolver] waitForJob timed out");
    return -1;
  }

  // ---- NEW: log job status + calibration ----
  void logJobStatusAndCalibration(int jobId) {
    try {
      String jobInfo = Http.get(BASE + "/api/jobs/" + jobId);
      String status = parseStringField(jobInfo, "status");
      println("[PlateSolver] job status: " + status + " raw=" +
              (jobInfo == null ? "null" : (jobInfo.length()>180? jobInfo.substring(0,180)+"…" : jobInfo)));

      String calib = Http.get(BASE + "/api/jobs/" + jobId + "/calibration");
      if (calib != null) {
        Float ra   = parseFloatField(calib, "ra");
        Float dec  = parseFloatField(calib, "dec");
        Float pix  = parseFloatField(calib, "pixscale");
        Float rot  = parseFloatField(calib, "orientation");
        Integer parity = null;
        try {
          Float pf = parseFloatField(calib, "parity");
          if (pf != null) parity = pf.intValue();
        } catch (Exception ignore) {}
        println("[PlateSolver] calibration: RA=" + ra + " Dec=" + dec + " pix=" + pix + " \u2033/px  rot=" + rot + "°  parity=" + parity);
        // ---- Alt/Az logging (uses siteLatDeg/siteLonDeg/siteEpochSec) ----
        
        long ep = (siteEpochSec > 0 ? siteEpochSec : System.currentTimeMillis()/1000L);
        double[] altaz = raDecToAltAz(ra, dec, ep, siteLatDeg, siteLonDeg);
        double lstH = lstHoursFromEpoch(ep, siteLonDeg);
        println(String.format("[PlateSolver] Alt/Az ≈ %.3f° / %.3f° (LST=%.3fh @ lat=%.5f lon=%.5f)",altaz[0], altaz[1], lstH, siteLatDeg, siteLonDeg));
        this.lastRaDeg = ra;
        this.lastDecDeg = dec;
        guidePanel.updateSolvedRADec(ra, dec);
        // use "now" as the epoch of this solve (good enough for Stage 1)
        this.lastSolveEpochSec = System.currentTimeMillis() / 1000L;
        println("[PlateSolver] stored solution raDeg=" + ra + " decDeg=" + dec + " @ epoch=" + this.lastSolveEpochSec);
        
      } else {
        println("[PlateSolver] calibration: (null)");
      }
    } catch (Exception e) {
      println("[PlateSolver] logJobStatusAndCalibration error: " + e);
    }
  }

  java.util.List<Ann> fetchAnnotations(int jobId) {
    try {
      String url = BASE + "/api/jobs/" + jobId + "/annotations";
      String resp = Http.get(url);
      if (resp == null) {
        println("[PlateSolver] annotations: null response");
        return java.util.Collections.emptyList();
      }
      // show a preview of what ANSVR returned
      String preview = resp.length() > 400 ? resp.substring(0, 400) + "…" : resp;
      println("[PlateSolver] annotations raw (" + resp.length() + " chars): " + preview);

      String st = parseStringField(resp, "status");
      if (st != null && !"success".equalsIgnoreCase(st)) {
        println("[PlateSolver] annotations status=" + st);
      }

      return parseAnnotations(resp);
    } catch (Exception e) {
      println("[PlateSolver] annotations failed: " + e);
      return java.util.Collections.emptyList();
    }
  }

  // Names only (no pixel coords) – useful to confirm field recognition when annotations are empty
  java.util.List<String> fetchObjectsInField(int jobId) {
    java.util.List<String> out = new java.util.ArrayList<>();
    try {
      String url = BASE + "/api/jobs/" + jobId + "/objects_in_field";
      String resp = Http.get(url);
      if (resp == null) return out;
      // crude parse of JSON array of strings
      java.util.regex.Matcher m = java.util.regex.Pattern.compile("\\\"([^\\\"]+)\\\"").matcher(resp);
      while (m.find()) {
        String s = m.group(1);
        if (s != null && s.length() > 0) out.add(s);
      }
    } catch (Exception ignore) {}
    return out;
  }

  // ---------- helpers ----------
  long mtime(Path p) {
    try { return java.nio.file.Files.getLastModifiedTime(p).toMillis(); }
    catch (Exception e) { return 0L; }
  }

  int firstJobId(String json) {
    if (json == null) return -1;
    java.util.regex.Matcher m = java.util.regex.Pattern
      .compile("\\\"jobs\\\"\\s*:\\s*\\[(.*?)\\]").matcher(json);
    if (m.find()) {
      String inside = m.group(1);
      java.util.regex.Matcher m2 = java.util.regex.Pattern.compile("(-?\\d+)").matcher(inside);
      if (m2.find()) {
        int v = Integer.parseInt(m2.group(1));
        return v > 0 ? v : -1;
      }
    }
    return -1;
  }

  java.util.List<Ann> parseAnnotations(String json) {
    java.util.List<Ann> list = new java.util.ArrayList<>();
    if (json == null) return list;

    // handle either {"annotations":[{...}, ...]} or a flat list of objects
    java.util.regex.Matcher m = java.util.regex.Pattern
      .compile("\\{[^\\{\\}]*\\}").matcher(json);
    while (m.find()) {
      String obj = m.group();
      String name = parseStringField(obj, "name");
      Float px = parseFloatField(obj, "pixelx");
      Float py = parseFloatField(obj, "pixely");
      Float rad = parseFloatField(obj, "radius"); // may be null
      if (name != null && px != null && py != null) {
        list.add(new Ann(px, py, rad == null ? 0f : rad, name));
      }
    }
    return list;
  }
}

// =============================================================
// AltAzTrimPanel — left-side rate trim for Alt/Az (steps/s)
// Endpoint: /set_altaz_rate_trim?alt_sps=..&az_sps=..
// Now uses 0.1 sps increments and float sends
// =============================================================
class AltAzTrimPanel {
  // steps per second (floats now)
  double altSps = 0.0;
  double azSps  = 0.0;

  // UI bounds
  java.awt.Rectangle altMinus = new java.awt.Rectangle();
  java.awt.Rectangle altPlus  = new java.awt.Rectangle();
  java.awt.Rectangle azMinus  = new java.awt.Rectangle();
  java.awt.Rectangle azPlus   = new java.awt.Rectangle();
  java.awt.Rectangle btnApply = new java.awt.Rectangle();
  java.awt.Rectangle btnZero  = new java.awt.Rectangle();

  // behavior
  final double step   = 0.1;   // 0.1 sps increments
  final double maxSps = 30.0;  // clamp to ±30 (match GuidePanel)

  void drawLeft(int x, int y, int w, int h) {
    // panel bg
    noStroke(); fill(30); rect(x, y, w, h, 10);
    // header
    fill(235); textAlign(LEFT, TOP); text("Alt/Az Rate Trim (steps/s, 0.1)", x+10, y+8);

    int rowY = y + 36;
    int rowH = 26;

    // ALT row
    drawStepper(x+10, rowY, w-20, rowH, true);  rowY += rowH + 8;
    // AZ row
    drawStepper(x+10, rowY, w-20, rowH, false); rowY += rowH + 12;

    // Buttons
    int bw = 84, bh = 26;
    btnZero.setBounds(x + 10,           rowY, 70, bh);
    btnApply.setBounds(x + w - bw - 10, rowY, bw, bh);
    drawButton(btnZero,  "Zero");
    drawButton(btnApply, "Apply");
  }

  void drawStepper(int x, int y, int w, int h, boolean isAlt) {
    java.awt.Rectangle minus = isAlt ? altMinus : azMinus;
    java.awt.Rectangle plus  = isAlt ? altPlus  : azPlus;
    minus.setBounds(x,          y, 28, h);
    plus.setBounds (x + w - 28, y, 28, h);

    // track
    noStroke(); fill(48); rect(x, y, w, h, 6);
    // buttons
    fill(minus.contains(mouseX, mouseY) ? 90 : 70); rect(minus.x, minus.y, minus.width, minus.height, 6);
    fill(plus.contains(mouseX,  mouseY) ? 90 : 70); rect(plus.x,  plus.y,  plus.width,  plus.height,  6);
    fill(240); textAlign(CENTER, CENTER);
    text("-", minus.x + minus.width/2, minus.y + minus.height/2);
    text("+", plus.x  + plus.width/2,  plus.y  + plus.height/2);

    // value (one decimal)
    fill(230); textAlign(CENTER, CENTER);
    double val = isAlt ? altSps : azSps;
    text((isAlt ? "Alt sps: " : "Az sps: ") + String.format(java.util.Locale.US, "%.1f", val),
         x + w/2, y + h/2);
  }

  void drawButton(java.awt.Rectangle r, String label) {
    boolean hov = r.contains(mouseX, mouseY);
    noStroke(); fill(hov ? 78 : 58); rect(r.x, r.y, r.width, r.height, 6);
    fill(240); textAlign(CENTER, CENTER); text(label, r.x + r.width/2, r.y + r.height/2);
  }

  // helpers
  double clamp(double v, double lo, double hi){ return Math.max(lo, Math.min(hi, v)); }
  double round01(double v){ return Math.round(v * 10.0) / 10.0; } // keep clean 0.1 grid

  void mousePressed(int mx, int my) {
    if (altMinus.contains(mx, my)) { altSps = round01(clamp(altSps - step, -maxSps, maxSps)); return; }
    if (altPlus.contains(mx,  my)) { altSps = round01(clamp(altSps + step, -maxSps, maxSps)); return; }
    if (azMinus.contains(mx,  my)) { azSps  = round01(clamp(azSps  - step, -maxSps, maxSps)); return; }
    if (azPlus.contains(mx,   my)) { azSps  = round01(clamp(azSps  + step, -maxSps, maxSps)); return; }

    if (btnZero.contains(mx,  my)) { altSps = 0.0; azSps = 0.0; return; }

    if (btnApply.contains(mx, my)) {
      String url = String.format(java.util.Locale.US,
        "%s:%d/set_altaz_rate_trim?alt_sps=%.3f&az_sps=%.3f",
        API_BASE, API_PORT, altSps, azSps);
      Http.get(url);
      return;
    }
  }
}

// =============================================================
// RotationPanel — Derotation rate control (deg/s, float)
// API: http://192.168.1.38/api/derot/set_rate?dps=xxxx
// - Default step: 0.05 dps (Shift: 0.5, Ctrl/Cmd: 2.5)
// - Zero button to stop rotation immediately
// - Float-safe HTTP with 3 decimals
// - Rounds to nearest 0.05 to avoid float creep when nudging
// =============================================================
class RotationPanel {

  // current rate (deg/s)
  double rateDps = 0.0;

  // UI
  java.awt.Rectangle btnMinus = new java.awt.Rectangle();
  java.awt.Rectangle btnPlus  = new java.awt.Rectangle();
  java.awt.Rectangle btnZero  = new java.awt.Rectangle();
  java.awt.Rectangle btnApply = new java.awt.Rectangle();

  // step sizes
  final double STEP_FINE   = 0.05;  // default per click
  final double STEP_MED    = 0.50;  // Shift
  final double STEP_COARSE = 2.50;  // Ctrl/Cmd

  // (optional) send throttle
  int    minSendMs = 400;
  long   lastSendAt = 0;

  // ---- right-pane draw ----
  void drawRight(int x, int y, int w, int h) {
    // background
    noStroke(); fill(30); rect(x, y, w, h, 10);

    // header
    fill(235); textAlign(LEFT, TOP);
    text("Field Derotation (deg/s)", x + 10, y + 8);

    int rowY = y + 40;
    int rowH = 32;

    // stepper row
    drawStepper(x + 10, rowY, w - 20, rowH); 
    rowY += rowH + 12;

    // buttons row
    int bw = 92, bh = 28;
    btnZero.setBounds (x + 10,           rowY, 72, bh);
    btnApply.setBounds(x + w - bw - 10,  rowY, bw,  bh);
    drawButton(btnZero,  "Zero");
    drawButton(btnApply, "Apply");

    // hint
    fill(180); textAlign(LEFT, TOP);
    text("Step: 0.05  (Shift: 0.5, Ctrl/Cmd: 2.5)", x + 10, rowY + bh + 6);
  }

  void drawStepper(int x, int y, int w, int h) {
    btnMinus.setBounds(x,         y, 36, h);
    btnPlus.setBounds (x + w - 36, y, 36, h);

    // track
    noStroke(); fill(48); rect(x, y, w, h, 6);

    // buttons
    fill(btnMinus.contains(mouseX, mouseY) ? 90 : 70);
    rect(btnMinus.x, btnMinus.y, btnMinus.width, btnMinus.height, 6);
    fill(btnPlus.contains (mouseX, mouseY) ? 90 : 70);
    rect(btnPlus.x,  btnPlus.y,  btnPlus.width,  btnPlus.height,  6);

    // labels on buttons
    fill(240); textAlign(CENTER, CENTER);
    text("-", btnMinus.x + btnMinus.width/2, btnMinus.y + btnMinus.height/2);
    text("+", btnPlus.x  + btnPlus.width/2,  btnPlus.y  + btnPlus.height/2);

    // value (centered)
    fill(230); textAlign(CENTER, CENTER);
    String vtxt = String.format(java.util.Locale.US, "Rate: %.2f dps", rateDps);
    text(vtxt, x + w/2, y + h/2);
  }

  void drawButton(java.awt.Rectangle r, String label) {
    boolean hov = r.contains(mouseX, mouseY);
    noStroke(); fill(hov ? 78 : 58); rect(r.x, r.y, r.width, r.height, 6);
    fill(240); textAlign(CENTER, CENTER); text(label, r.x + r.width/2, r.y + r.height/2);
  }

  void mousePressed(int mx, int my) {
    double step = STEP_FINE;
    if (keyPressed && keyEvent != null) {
      if (keyEvent.isShiftDown()) step = STEP_MED;
      if (keyEvent.isControlDown() || keyEvent.isMetaDown()) step = STEP_COARSE;
    }

    if (btnMinus.contains(mx, my)) { nudge(-step); return; }
    if (btnPlus.contains (mx, my)) { nudge(+step); return; }

    if (btnZero.contains(mx, my)) {
      rateDps = 0.0;
      sendRate(rateDps);
      return;
    }

    if (btnApply.contains(mx, my)) {
      sendRate(rateDps);
      return;
    }
  }

  void nudge(double delta) {
    rateDps = roundToStep(rateDps + delta, STEP_FINE);
    // Optional: live-send on nudge (comment out if you prefer Apply-only)
    // sendRate(rateDps);
  }

  double roundToStep(double v, double step) {
    // round to nearest step (e.g., 0.05) to avoid float creep
    double k = Math.round(v / step);
    return k * step;
  }

  void keyPressed(int keyCode, char key) {
    // quick keyboard shortcuts (optional)
    if (key == '0') { rateDps = 0.0; sendRate(rateDps); }
    if (key == '[') { nudge(-STEP_FINE); }
    if (key == ']') { nudge(+STEP_FINE); }
  }

  // ---- HTTP send (float-safe; throttled) ----
  void sendRate(double dps) {
    long now = millis();
    if (now - lastSendAt < minSendMs) return;
    lastSendAt = now;

    String url = String.format(java.util.Locale.US,
      "http://192.168.1.38/api/derot/set_rate?dps=%.3f", dps);

    Http.get(url);
  }
}

// =============================================================
// CameraDerotatorPanel — Site/Time/Target + Auto Derotation (NPE-safe)
//  - No dependence on GuidePanel internals at construction
//  - Use attach(status, guide) after both exist (or pass them in ctor; both safe)
//  - All reads of status/guide are null-guarded
// =============================================================
class CameraDerotatorPanel {

  // NOTE: nullable on purpose
  StatusPanel status;
  GuidePanel  guide;

  // editable values
  double latDeg = 0.0, lonDeg = 0.0;
  long   epochSec = 0L;
  double raHours = 0.0, decDeg = 0.0;
  boolean autoOn = false;

  // HTTP throttle
  int  minSendMs = 400;
  long lastSendAt = 0;

  // UI rects
  java.awt.Rectangle btnSyncSite  = new java.awt.Rectangle();
  java.awt.Rectangle btnSyncTime  = new java.awt.Rectangle();
  java.awt.Rectangle btnSyncTgt   = new java.awt.Rectangle();
  java.awt.Rectangle btnSendSite  = new java.awt.Rectangle();
  java.awt.Rectangle btnSendTime  = new java.awt.Rectangle();
  java.awt.Rectangle btnSendTgt   = new java.awt.Rectangle();
  java.awt.Rectangle btnSendAll   = new java.awt.Rectangle();
  java.awt.Rectangle btnAuto      = new java.awt.Rectangle();

  // steppers
  Stepper latStep, lonStep, epochStep, raStep, decStep;

  // --- constructors ---
  CameraDerotatorPanel(StatusPanel status, GuidePanel guide) {
    // Do NOT assume non-null; just store and seed safely.
    this.status = status;
    this.guide  = guide;
    safeSeedFromStatus();
  }
  CameraDerotatorPanel() {
    // allow 2-step init
    safeSeedFromStatus();
  }
  void attach(StatusPanel status, GuidePanel guide) {
    this.status = status;
    this.guide  = guide;
    safeSeedFromStatus();
    println("[CameraDerotatorPanel] attached: status=" + status + " guide=" + guide);
  }

  void safeSeedFromStatus() {
    long nowSec = System.currentTimeMillis()/1000L;
    if (status != null) {
      try {
        latDeg   = status.lat;
        lonDeg   = status.lon;
        epochSec = (status.epoch > 0 ? status.epoch : nowSec);
      } catch (Exception ex) {
        println("[CameraDerotatorPanel] seed-from-status failed: " + ex);
        epochSec = nowSec;
      }
    } else {
      epochSec = nowSec;
    }
  }

  // compact +/- control
  class Stepper {
    final String label;
    final double stepFine, stepCoarse, stepMega, minv, maxv;
    double[] ref; int idx;
    java.awt.Rectangle minus = new java.awt.Rectangle();
    java.awt.Rectangle plus  = new java.awt.Rectangle();
    Stepper(String label, double[] ref, int idx,
            double stepFine, double stepCoarse, double stepMega,
            double minv, double maxv){
      this.label=label; this.ref=ref; this.idx=idx;
      this.stepFine=stepFine; this.stepCoarse=stepCoarse; this.stepMega=stepMega;
      this.minv=minv; this.maxv=maxv;
    }
    double get(){ return ref[idx]; }
    void set(double v){ ref[idx] = constrain((float)v, (float)minv, (float)maxv); }
    void draw(int x,int y,int w,int h){
      minus.setBounds(x, y, 28, h);
      plus.setBounds (x+w-28, y, 28, h);
      noStroke(); fill(minus.contains(mouseX,mouseY)?90:70); rect(minus.x,minus.y,minus.width,minus.height,6);
      fill(plus.contains(mouseX,mouseY)?90:70);  rect(plus.x, plus.y, plus.width, plus.height, 6);

      fill(230); textAlign(LEFT,CENTER); text(label, x+36, y+h/2);
      String vtxt =
        label.startsWith("RA")  ? String.format(java.util.Locale.US, "%.4f h", get()) :
        label.startsWith("Dec") ? String.format(java.util.Locale.US, "%.4f°", get()) :
        label.startsWith("Lat") ? String.format(java.util.Locale.US, "%.4f°", get()) :
        label.startsWith("Lon") ? String.format(java.util.Locale.US, "%.4f°", get()) :
                                   String.format(java.util.Locale.US, "%.0f s", get());
      textAlign(RIGHT,CENTER); text(vtxt, x + w - 36, y + h/2);
    }
    boolean mousePressed(int mx,int my, boolean fine, boolean mega){
      double d = fine? stepFine : (mega? stepMega : stepCoarse);
      if (minus.contains(mx,my)) { set(get()-d); return true; }
      if (plus.contains (mx,my)) { set(get()+d); return true; }
      return false;
    }
  }

  void initUI(){
    // Steps: fine / coarse / mega
    latStep   = new Stepper("Lat",  new double[]{latDeg}, 0, 0.01, 0.10, 1.00, -90.0,  90.0) { @Override double get(){return latDeg;}  @Override void set(double v){latDeg=v;} };
    lonStep   = new Stepper("Lon",  new double[]{lonDeg}, 0, 0.01, 0.10, 1.00, -180.0, 180.0){ @Override double get(){return lonDeg;}  @Override void set(double v){lonDeg=v;} };
    epochStep = new Stepper("Epoch",new double[]{epochSec},0, 10,   60,   300,  0,  9e12)     { @Override double get(){return epochSec;}@Override void set(double v){epochSec=(long)Math.round(v);} };
    raStep    = new Stepper("RA",   new double[]{raHours},0, 0.001, 0.01, 0.10, 0.0, 24.0)    { @Override double get(){return raHours;} @Override void set(double v){raHours = (v<0? v+24 : (v>=24? v-24 : v));} };
    decStep   = new Stepper("Dec",  new double[]{decDeg}, 0, 0.001, 0.01, 0.10, -90.0, 90.0)  { @Override double get(){return decDeg;}  @Override void set(double v){decDeg=v;} };
  }

  // draw in left pane, below GuidePanel
  void drawLeft(int x,int y,int w,int h){
    if (latStep == null) initUI();

    noStroke(); fill(30); rect(x, y, w, h, 10);
    fill(235); textAlign(LEFT, TOP);
    text("Camera Derotator (Site/Time/Target + Auto)", x+10, y+8);

    int rowY = y + 34;
    int bh = 26, gap = 6;

    // Site
    latStep.draw(x+10, rowY, w-20, bh); rowY += bh + gap;
    lonStep.draw(x+10, rowY, w-20, bh); rowY += bh + gap;
    btnSyncSite.setBounds(x+10,       rowY, 72, bh);
    btnSendSite.setBounds(x+w-10-88,  rowY, 88, bh);
    drawBtn(btnSyncSite, "Sync");
    drawBtn(btnSendSite, "Send");
    rowY += bh + 10;

    // Time
    epochStep.draw(x+10, rowY, w-20, bh); rowY += bh + gap;
    btnSyncTime.setBounds(x+10,      rowY, 72, bh);
    btnSendTime.setBounds(x+w-10-88, rowY, 88, bh);
    drawBtn(btnSyncTime, "Sync");
    drawBtn(btnSendTime, "Send");
    rowY += bh + 10;

    // Target
    raStep.draw (x+10, rowY, w-20, bh); rowY += bh + gap;
    decStep.draw(x+10, rowY, w-20, bh); rowY += bh + gap;
    btnSyncTgt.setBounds(x+10,      rowY, 72, bh);
    btnSendTgt.setBounds(x+w-10-88, rowY, 88, bh);
    drawBtn(btnSyncTgt, "Sync");
    drawBtn(btnSendTgt, "Send");
    rowY += bh + 10;

    // Auto + Send All
    int bw = (w - 20 - 8)/2;
    btnAuto.setBounds    (x+10,        rowY, bw, bh);
    btnSendAll.setBounds (x+10 + bw+8, rowY, bw, bh);
    drawBtn(btnAuto,    autoOn ? "Auto: ON" : "Auto: OFF", autoOn);
    drawBtn(btnSendAll, "Send All", false);

    // hint
    fill(180); textAlign(LEFT, TOP);
    text("Shift=fine  Ctrl/Cmd=coarse", x+10, rowY + bh + 6);
  }

  void drawBtn(java.awt.Rectangle r, String label){ drawBtn(r, label, false); }
  void drawBtn(java.awt.Rectangle r, String label, boolean on){
    boolean hov = r.contains(mouseX, mouseY);
    noStroke(); fill(on? color(70,200,120) : (hov?90:70));
    rect(r.x, r.y, r.width, r.height, 6);
    fill(240); textAlign(CENTER, CENTER); text(label, r.x + r.width/2, r.y + r.height/2);
  }

  // events
  void mousePressed(int mx,int my){
    boolean fine = keyPressed && keyEvent != null && keyEvent.isShiftDown();
    boolean mega = keyPressed && keyEvent != null && (keyEvent.isControlDown() || keyEvent.isMetaDown());

    if (btnSyncSite.contains(mx,my))  { syncSite();  return; }
    if (btnSyncTime.contains(mx,my))  { syncTime();  return; }
    if (btnSyncTgt.contains(mx,my))   { syncTargetFromSolve(); return; }

    if (btnSendSite.contains(mx,my))  { sendSite();  return; }
    if (btnSendTime.contains(mx,my))  { sendTime();  return; }
    if (btnSendTgt.contains(mx,my))   { sendTarget();return; }
    if (btnSendAll.contains(mx,my))   { sendSite(); sendTime(); sendTarget(); return; }
    if (btnAuto.contains(mx,my))      { autoOn = !autoOn; sendAuto(autoOn); return; }

    if (latStep.mousePressed(mx,my,fine,mega)) return;
    if (lonStep.mousePressed(mx,my,fine,mega)) return;
    if (epochStep.mousePressed(mx,my,fine,mega)) return;
    if (raStep.mousePressed(mx,my,fine,mega)) return;
    if (decStep.mousePressed(mx,my,fine,mega)) return;
  }

  // sync helpers (all null-guarded)
  void syncSite(){
    if (status != null) {
      try {
        latDeg = status.lat;
        lonDeg = status.lon;
      } catch (Exception ex) {
        println("[CameraDerotatorPanel] syncSite error: " + ex);
      }
    } else {
      println("[CameraDerotatorPanel] syncSite skipped (status=null)");
    }
  }
  void syncTime(){
    long nowSec = System.currentTimeMillis()/1000L;
    if (status != null && status.epoch > 0) epochSec = status.epoch;
    else epochSec = nowSec;
  }
  void syncTargetFromSolve(){
    if (guide == null) {
      println("[CameraDerotatorPanel] syncTarget skipped (guide=null)");
      return;
    }
    double raDeg = guide.latestRaDeg;
    double deDeg = guide.latestDecDeg;
    if (Double.isNaN(raDeg) || Double.isNaN(deDeg)) {
      println("[CameraDerotatorPanel] syncTarget skipped (no solve yet)");
      return;
    }
    raHours = raDeg / 15.0;
    if (raHours < 0) raHours += 24.0;
    if (raHours >= 24.0) raHours -= 24.0;
    decDeg = deDeg;
  }

  // HTTP senders (no NPE; just send current local fields)
  void sendSite(){
    String url = String.format(java.util.Locale.US,
      "http://192.168.1.38/api/site?lat=%.6f&lon=%.6f", latDeg, lonDeg);
    httpGetThrottle(url);
  }
  void sendTime(){
    String url = String.format(java.util.Locale.US,
      "http://192.168.1.38/api/time/set?epoch=%d", epochSec);
    httpGetThrottle(url);
  }
  void sendTarget(){
    String url = String.format(java.util.Locale.US,
      "http://192.168.1.38/api/target/radec?ra_h=%.6f&dec_d=%.6f", raHours, decDeg);
    httpGetThrottle(url);
  }
  void sendAuto(boolean on){
    String url = String.format(java.util.Locale.US,
      "http://192.168.1.38/api/derot/auto?on=%d", on ? 1 : 0);
    httpGetThrottle(url);
  }

  void httpGetThrottle(String url){
    long now = millis();
    if (now - lastSendAt < minSendMs) return;
    lastSendAt = now;
    Http.get(url);
  }
}

// =============================================================
// MODULE (DROP-IN): GuidePanel — Simple 15-min Plate-Solve Nudge (RA/Dec)
//  - Same class name, ctor, and public surface as your original
//  - Text-entry fields for Target RA(h) and Dec(°)
//    • RA accepts decimal hours or H:M:S
//    • Dec accepts decimal degrees or D:M:S
//  - On each solve: ΔRA (wrap ±180°) & ΔDec, with DEC sign from side-of-Polaris
//    • east side  ⇒ + toward Polaris
//    • west side  ⇒ − toward Polaris
//  - Every 15 minutes: request solve (hook) → when solve lands, send relative move:
//    GET http://192.168.1.36/api/axis/move?ra_deg=...&dec_deg=...&vmax_deg_s=...&accel_deg_s2=...
//  - HTTP: tries project Http.get(url); else uses built-in HttpURLConnection
//  - Minimal sidebar UI: Enable, Solve Now, Move Now, fields, and vmax/accel steppers
// =============================================================
import java.awt.event.KeyEvent; // for VK_* key codes

class GuidePanel {

  // ---- wiring (kept for compatibility) ----
  final PlateSolver solver;        // presence only; solves come via updateSolvedRADec()
  final StatusPanel status;        // unused in this simplified module, retained for API stability
  final TelescopeController scope; // unused, retained for API stability

  GuidePanel(PlateSolver solver, StatusPanel status, TelescopeController scope) {
    this.solver = solver; this.status = status; this.scope = scope;
  }

  // ---- config ----
  String MOVE_BASE_URL = "http://192.168.1.24";
  String MOVE_PATH     = "/api/axis/move";
  double vmax_deg_s    = 0.50;
  double accel_deg_s2  = 2.00;
  long   periodMs      = 20L * 60L * 1000L;   // 20 minutes
  //long   periodMs      = 1000L;   // 1 second for testing
  static final double POLARIS_RA_DEG = 37.954; // ~02h31m49s

  // ---- target ----
  double targetRaHours = 9.02764;  // RA in hours
  double targetDecDeg  = 78.0406;  // Dec in degrees

  // ---- latest plate-solve (deg) ----
  double latestRaDeg = Double.NaN, latestDecDeg = Double.NaN;
  volatile boolean newSolve = false;
  long lastSolveArrivedMs = 0;

  // ---- state ----
  boolean guidingEnabled = false;
  long lastCycleMs = 0;

  // ===========================================================
  // Public API (same entry points)
  // ===========================================================
  void updateSolvedRADec(double raDeg, double decDeg) {
    latestRaDeg = raDeg; latestDecDeg = decDeg;
    newSolve = true;
    lastSolveArrivedMs = millis();
    println("RA: " + raDeg + "    DEC: " + decDeg); 
  }

  void tick() {
    // Fresh solve → compute deltas and send move
    if (newSolve) {
      newSolve = false;
      computeAndSendMove();
    }
  }

  // ===========================================================
  // Core logic
  // ===========================================================
  void computeAndSendMove() {
    long now = millis();
    if (Double.isNaN(targetRaHours) || Double.isNaN(targetDecDeg)) return;
    if (Double.isNaN(latestRaDeg)  || Double.isNaN(latestDecDeg))  return;
     
    if(latestRaDeg == 0 || latestDecDeg == 0){
      println("aborting correction because sovle retuened a 0 value");
      return; 
    }
    // ignore stale solves (>10 min old)
    if (millis() - lastSolveArrivedMs > 10L * 60L * 1000L) return;
    
    double targetRaDeg = targetRaHours * 15.0;

    // ΔRA wrapped to ±180°
    double dRa = wrapPM180(latestRaDeg - targetRaDeg );
    
    // Raw ΔDec
    double dDec =  targetDecDeg - latestDecDeg;

    // Side-of-Polaris decides Dec sign (east=+ toward Polaris, west=− toward Polaris)
    //boolean eastSide = isEastOfPolaris(targetRaDeg);
    //double decMove = eastSide ? (+dDec) : (-dDec);
    println("Calculated move RA: " + dRa + "  DEC: " + dDec); 
    if(dDec >= 3 || dRa >= 3){
       println("Adjustment out of margin "); 
       return; 
    }
    
   
    if (!guidingEnabled) return;
    // Periodic solve trigger
    if (lastCycleMs == 0 || (now - lastCycleMs) >= periodMs) {
      println("Adjusting"); 
      lastCycleMs = now; 
      sendMoveRelative(dRa, dDec, vmax_deg_s, accel_deg_s2);
    }else{
      println("Skipping adjutment for settle."); 
    }
    
  }

  boolean isEastOfPolaris(double raDeg) {
    double diff = wrapPM180(raDeg - POLARIS_RA_DEG);
    return diff > 0.0;
  }

  // ===========================================================
  // HTTP (instrumented)
  // ===========================================================
  boolean sendMoveRelative(double ra_deg, double dec_deg, double vmax, double accel) {
    String base = (MOVE_BASE_URL != null) ? MOVE_BASE_URL.trim() : "";
    String path = (MOVE_PATH != null) ? MOVE_PATH.trim() : "";
    // normalize join
    if (base.endsWith("/")) base = base.substring(0, base.length()-1);
    if (!path.startsWith("/")) path = "/" + path;
  
    String url = String.format(java.util.Locale.US,
      "%s%s?ra_deg=%.6f&dec_deg=%.6f&vmax_deg_s=%.6f&accel_deg_s2=%.6f",
      base, path, ra_deg, dec_deg, vmax, accel);
  
    System.out.println("[GuidePanel] sendMoveRelative URL: " + url);
  
    // --- Try project Http.get(url) reflectively ---
    try {
      Class<?> httpCls = null;
      try { httpCls = Class.forName("Http"); } catch (Throwable ignored) {}
      if (httpCls != null) {
        try {
          java.lang.reflect.Method m = httpCls.getMethod("get", String.class);
          Object res = m.invoke(null, url);
          System.out.println("[GuidePanel] Http.get OK (reflective). Result=" + String.valueOf(res));
          return true;
        } catch (Throwable ex) {
          System.out.println("[GuidePanel] Http.get threw: " + ex.getClass().getName() + ": " + ex.getMessage());
          // fall through to URLConnection
        }
      }
    } catch (Throwable t) {
      System.out.println("[GuidePanel] Reflection error: " + t);
      // fall through
    }
  
    // --- Fallback minimal GET with logging ---
    java.net.HttpURLConnection c = null;
    try {
      java.net.URL u = new java.net.URL(url);
      c = (java.net.HttpURLConnection) u.openConnection();
      c.setConnectTimeout(4000);
      c.setReadTimeout(6000);
      c.setInstanceFollowRedirects(false);
      c.setRequestMethod("GET");
      c.setRequestProperty("User-Agent", "GuidePanel/1.0");
      c.setRequestProperty("Accept", "*/*");
  
      int code = c.getResponseCode();
      String body = readBodySafe(c, code);
      System.out.println("[GuidePanel] HTTP code=" + code + " body=" + body);
  
      return (code >= 200 && code < 300);
    } catch (Throwable t) {
      System.out.println("[GuidePanel] HTTP error: " + t.getClass().getName() + ": " + t.getMessage());
      return false;
    } finally {
      if (c != null) try { c.disconnect(); } catch (Throwable ignored) {}
    }
  }
  
  // Read up to ~2KB safely for logging
  private String readBodySafe(java.net.HttpURLConnection c, int code){
    java.io.InputStream is = null;
    try {
      is = (code >= 200 && code < 400) ? c.getInputStream() : c.getErrorStream();
      if (is == null) return "<no body>";
      java.io.ByteArrayOutputStream bos = new java.io.ByteArrayOutputStream(2048);
      byte[] buf = new byte[512];
      int n, total = 0;
      while ((n = is.read(buf)) > 0) {
        int take = Math.min(n, Math.max(0, 2048 - total));
        if (take > 0) {
          bos.write(buf, 0, take);
          total += take;
        }
        if (total >= 2048) break;
      }
      String s = new String(bos.toByteArray(), java.nio.charset.StandardCharsets.UTF_8);
      if (is.available() > 0) s += " …<truncated>";
      return s.isEmpty() ? "<empty>" : s;
    } catch (Throwable t){
      return "<read error: " + t.getClass().getSimpleName() + ": " + t.getMessage() + ">";
    } finally {
      if (is != null) try { is.close(); } catch (Throwable ignored) {}
    }
  }


  // ===========================================================
  // UI — minimal sidebar with text input fields + steppers
  // ===========================================================
  java.awt.Rectangle btnGuide  = new java.awt.Rectangle();
  java.awt.Rectangle btnSolve  = new java.awt.Rectangle();
  java.awt.Rectangle btnMove   = new java.awt.Rectangle();

  // Simple text input widget
  class TextInput {
    java.awt.Rectangle r = new java.awt.Rectangle();
    String label, placeholder;
    String text = "";
    boolean focused = false;
    long lastBlinkMs = 0;
    boolean showCaret = true;

    TextInput(String label, String placeholder){ this.label=label; this.placeholder=placeholder; }
    void setBounds(int x,int y,int w,int h){ r.setBounds(x,y,w,h); }
    void set(String s){ text = s!=null? s : ""; }
    String get(){ return text; }
    void blur(){ focused=false; }
    void focus(){ focused=true; lastBlinkMs=millis(); showCaret=true; }
    boolean contains(int mx,int my){ return r.contains(mx,my); }

    void draw(){
      // frame
      noStroke(); fill(40); rect(r.x, r.y, r.width, r.height, 6);
      // label
      fill(200); textAlign(LEFT, BOTTOM); text(label, r.x+6, r.y-2);
      // caret blink
      if (focused) {
        if (millis() - lastBlinkMs > 500) { showCaret = !showCaret; lastBlinkMs = millis(); }
      } else showCaret=false;

      // text
      String disp = (text.isEmpty() && !focused) ? placeholder : text;
      fill(text.isEmpty() && !focused ? 110 : 240);
      textAlign(LEFT, CENTER);
      int tx = r.x + 8, ty = r.y + r.height/2;
      text(disp, tx, ty);

      // caret
      if (focused && showCaret) {
        float tw = textWidth(text);
        stroke(240); line(tx + tw + 1, r.y+6, tx + tw + 1, r.y + r.height - 6);
      }
    }
  }

  TextInput raInput  = new TextInput("Target RA (h or H:M:S)",  "e.g. 12.345 or 12:20:44");
  TextInput decInput = new TextInput("Target Dec (° or D:M:S)", "e.g. -23.45 or -23:27:00");

  // Tiny stepper used only for vmax/accel
  class Stepper {
    final String label; double val; final double step, minv, maxv;
    java.awt.Rectangle minus = new java.awt.Rectangle(), plus = new java.awt.Rectangle();
    Stepper(String label, double init, double step, double minv, double maxv){
      this.label=label; this.val=init; this.step=step; this.minv=minv; this.maxv=maxv;
    }
    double get(){ return val; }
    void set(double v){ val = constrain((float)v, (float)minv, (float)maxv); }
    void draw(int x,int y,int w,int h){
      minus.setBounds(x,y,24,h); plus.setBounds(x+w-24,y,24,h);
      noStroke(); fill(minus.contains(mouseX,mouseY)?90:70); rect(minus.x,minus.y,minus.width,minus.height,6);
      fill(plus.contains(mouseX,mouseY)?90:70); rect(plus.x,plus.y,plus.width,plus.height,6);
      fill(230); textAlign(LEFT,CENTER); text(label,x+30,y+h/2);
      textAlign(RIGHT,CENTER);
      text(String.format(java.util.Locale.US,"%.3f", get()), x+w-30, y+h/2);
    }
    boolean mousePressed(int mx,int my,boolean fine){
      double d = fine? step*0.2: step;
      if(minus.contains(mx,my)){ set(get()-d); return true; }
      if(plus.contains(mx,my)) { set(get()+d); return true; }
      return false;
    }
  }

  Stepper vmaxStep = new Stepper("Vmax (°/s)",     vmax_deg_s,   0.05, 0.05, 5.0);
  Stepper accStep  = new Stepper("Accel (°/s²)",   accel_deg_s2, 0.10, 0.10, 10.0);

  void drawSidebar(int x,int y,int w,int h){
    // background
    int bgH = Math.max(h, height - y - 10);
    noStroke(); fill(30); rect(x,y,w,bgH,10);

    // header
    fill(235); textAlign(LEFT,TOP);
    text("Simple RA/Dec Nudge (15 min)", x+10, y+10);

    // buttons row
    int bw = (w - 20 - 10*2)/3;
    int bh = 30, rowY = y+38;
    btnGuide.setBounds(x+10 + (bw+10)*0, rowY, bw, bh);
    btnSolve.setBounds(x+10 + (bw+10)*1, rowY, bw, bh);
    btnMove .setBounds(x+10 + (bw+10)*2, rowY, bw, bh);
    drawBtn(btnGuide, guidingEnabled? "ON":"OFF", guidingEnabled);
    drawBtn(btnSolve, "Solve Now", false);
    drawBtn(btnMove,  "Move Now",  false);
    rowY += bh + 12;

    // text inputs
    int fieldH = 26;
    raInput.setBounds (x+10, rowY, w-20, fieldH); raInput.draw(); rowY += fieldH + 8;
    decInput.setBounds(x+10, rowY, w-20, fieldH); decInput.draw(); rowY += fieldH + 12;

    // optional tuning
    vmaxStep.draw(x+10, rowY, w-20, 26); rowY+=32;
    accStep.draw (x+10, rowY, w-20, 26); rowY+=36;
    vmax_deg_s   = vmaxStep.get();
    accel_deg_s2 = accStep.get();

    // readouts
    fill(210); textAlign(LEFT, TOP);
    String curTxt = (Double.isNaN(latestRaDeg) ? "Cur: —" :
      String.format(java.util.Locale.US, "Cur: RA %.5f°  Dec %.5f°", latestRaDeg, latestDecDeg));
    text(curTxt, x+10, rowY); rowY += 18;

    if (!Double.isNaN(targetRaHours) && !Double.isNaN(targetDecDeg)) {
      String tgtTxt = String.format(java.util.Locale.US,
        "Tgt: RA %.5f° (%.5f h)  Dec %.5f°", targetRaHours*15.0, targetRaHours, targetDecDeg);
      text(tgtTxt, x+10, rowY); rowY += 18;

      if (!Double.isNaN(latestRaDeg) && !Double.isNaN(latestDecDeg)) {
        double dRa = wrapPM180(targetRaHours*15.0 - latestRaDeg);
        double dDecRaw = targetDecDeg - latestDecDeg;
        boolean east = isEastOfPolaris(targetRaHours*15.0);
        double dDecCmd = east ? (+dDecRaw) : (-dDecRaw);
        text(String.format(java.util.Locale.US,
              "ΔRA %.4f°  ΔDec raw %.4f°  side=%s  cmd Dec %.4f°",
              dRa, dDecRaw, east?"E":"W", dDecCmd), x+10, rowY);
      }
    }
  }

  void drawBtn(java.awt.Rectangle r, String label, boolean on){
    boolean hov = r.contains(mouseX,mouseY);
    noStroke(); fill(on? color(70,200,120) : (hov?90:70));
    rect(r.x,r.y,r.width,r.height,6);
    fill(240); textAlign(CENTER,CENTER); text(label, r.x+r.width/2, r.y+r.height/2);
  }

  void mousePressed(int mx,int my){
    boolean fine = keyPressed && keyEvent!=null && keyEvent.isShiftDown();

    // focus handling for inputs
    if (raInput.contains(mx,my))  { raInput.focus();  decInput.blur(); return; }
    if (decInput.contains(mx,my)) { decInput.focus(); raInput.blur();  return; }
    raInput.blur(); decInput.blur();

    if (btnGuide.contains(mx,my)){ guidingEnabled = !guidingEnabled; return; }
    if (btnSolve.contains(mx,my)){ requestSolveHook(); return; }
    if (btnMove.contains(mx,my)) { computeAndSendMove(); return; }

    if (vmaxStep.mousePressed(mx,my,fine)){ vmax_deg_s   = vmaxStep.get(); return; }
    if (accStep .mousePressed(mx,my,fine)){ accel_deg_s2 = accStep.get();  return; }
  }

  // ===========================================================
  // Keyboard handling — robust across different forwarders
  // ===========================================================
  // Central handler used by the shims below
  private void handleKey(char key, int keyCode){
    // If typing into RA/Dec fields, accept characters
    if (raInput.focused || decInput.focused){
      TextInput ti = raInput.focused ? raInput : decInput;

      // ENTER commits, ESC cancels, BACKSPACE/DELETE edit
      if (keyCode == KeyEvent.VK_ENTER || key == '\n' || key == '\r') {
        if (ti == raInput) {
          Double hrs = parseRAHours(ti.get());
          if (hrs != null) targetRaHours = hrs;
        } else {
          Double deg = parseDecDegrees(ti.get());
          if (deg != null) targetDecDeg = deg;
        }
        ti.blur();
        return;
      }
      if (keyCode == KeyEvent.VK_ESCAPE) {
        // reset field text from current targets
        if (ti == raInput) ti.set(formatRAForField(targetRaHours));
        else ti.set(formatDecForField(targetDecDeg));
        ti.blur();
        return;
      }
      if (keyCode == KeyEvent.VK_BACK_SPACE || key == 8) {
        if (!ti.text.isEmpty()) ti.text = ti.text.substring(0, ti.text.length()-1);
        return;
      }
      if (keyCode == KeyEvent.VK_DELETE) {
        ti.text = "";
        return;
      }

      // Accept characters for numeric entry
      if ((key >= '0' && key <= '9') || key=='+' || key=='-' || key=='.' || key==':' || key==' ' ||
          key=='h' || key=='H' || key=='d' || key=='D' || key=='m' || key=='M' || key=='s' || key=='S') {
        ti.text += key;
      }
      return;
    }

    // Not editing: hotkeys
    if(key=='g' || key=='G'){ guidingEnabled = !guidingEnabled; }
    if(key=='s' || key=='S'){ requestSolveHook(); }
    if(key=='m' || key=='M'){ computeAndSendMove(); }
  }

  // Support multiple forwarding styles
  void keyPressed(int keyCode, char key){ handleKey(key, keyCode); } // (keyCode, key)
  void keyPressed(char key, int keyCode){ handleKey(key, keyCode); } // (key, keyCode)
  void keyTyped(char key){ handleKey(key, 0); }                      // only char

  // ===========================================================
  // Solve trigger hook — replace with your call if you have one
  // ===========================================================
  void requestSolveHook(){
    // Example: if (solver != null) solver.requestSolve();
  }

  // ===========================================================
  // Parsing & formatting
  // ===========================================================
  // RA: decimal hours OR H:M:S
  Double parseRAHours(String s){
    if (s==null) return null;
    s = s.trim();
    if (s.isEmpty()) return null;
    if (s.indexOf(':') >= 0){ // H:M[:S]
      String[] p = s.split(":");
      try{
        double H = (p.length>0)? Double.parseDouble(p[0].trim()) : 0;
        double M = (p.length>1)? Double.parseDouble(p[1].trim()) : 0;
        double S = (p.length>2)? Double.parseDouble(p[2].trim()) : 0;
        double sign = (H<0)? -1: 1; H = Math.abs(H);
        return sign * (H + M/60.0 + S/3600.0);
      }catch(Exception e){ return null; }
    }else{
      try{ return Double.parseDouble(s); }catch(Exception e){ return null; }
    }
  }

  // Dec: decimal degrees OR D:M:S (sign can be on D)
  Double parseDecDegrees(String s){
    if (s==null) return null;
    s = s.trim();
    if (s.isEmpty()) return null;
    if (s.indexOf(':') >= 0){ // D:M[:S]
      String[] p = s.split(":");
      try{
        double D = (p.length>0)? Double.parseDouble(p[0].trim()) : 0;
        double M = (p.length>1)? Double.parseDouble(p[1].trim()) : 0;
        double S = (p.length>2)? Double.parseDouble(p[2].trim()) : 0;
        double sign = (D<0)? -1: 1; D = Math.abs(D);
        return sign * (D + M/60.0 + S/3600.0);
      }catch(Exception e){ return null; }
    }else{
      try{ return Double.parseDouble(s); }catch(Exception e){ return null; }
    }
  }

  String formatRAForField(double raH){
    if (Double.isNaN(raH)) return "";
    return String.format(java.util.Locale.US, "%.6f", raH);
  }
  String formatDecForField(double decD){
    if (Double.isNaN(decD)) return "";
    return String.format(java.util.Locale.US, "%.6f", decD);
  }

  // ===========================================================
  // Utils
  // ===========================================================
  double wrapPM180(double deg){
    double r = deg % 360.0; if (r < -180.0) r += 360.0; else if (r > 180.0) r -= 360.0; return r;
  }
  long millis(){ return System.currentTimeMillis(); }
  double clamp(double v,double lo,double hi){ return Math.max(lo, Math.min(hi,v)); }
}
