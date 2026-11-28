# Coast Haptics

Trackball-style cursor inertia for macOS trackpads with Steam Deck–style haptic detents, inertial scroll notches, and tactile catch feedback.

> Forked from [seastwood/coast](https://github.com/seastwood/coast) by Seth Eastwood, adding Force Touch trackpad actuation via `MultitouchSupport` while preserving zero-latency cursor coasting and instant finger-touch braking.

## Features

* **Inertial Cursor Coasting:** Flick the trackpad and lift your finger—the cursor keeps gliding at your release velocity and slows naturally under configurable friction.
* **Instant Touch Brake + Catch Thud:** Touching the trackpad mid-glide stops the cursor immediately with a low-frequency tactile catch thud, and lets you re-flick without any input suppression delay.
* **Trackpad Detent Clicks:** Distance-quantized haptic pulses scaled dynamically to cursor velocity during both active finger movement and post-release coasting.
* **Inertial Scroll Wheel Haptics:** Continuous two-finger scrolling and macOS native scroll inertia trigger notched detent clicks as pages glide past.
* **Live Menu Bar Controls:**
  * **Glide** (Short to Long friction decay)
  * **Flick sensitivity** (Low to High launch threshold)
  * **Trackball haptics** toggle
  * **Haptic strength** slider with live tactile preview
  * **Detent density** slider (Coarse to Fine spacing) with notched tactile preview
* **Trackpad-Only & Capture-Aware:** Uses `MultitouchSupport` device families so standard mice and Magic Mice are unaffected, and supports relative-delta cursor capture in games and remote desktop clients (such as Moonlight).

## Requirements

* macOS with a Force Touch trackpad (MacBook Pro, MacBook Air, or external Magic Trackpad 2/3)
* **Accessibility** and **Input Monitoring** permissions granted in **System Settings → Privacy & Security**

## Installation

### From Releases

1. Download **`CoastHaptics.dmg`** from [Releases](https://github.com/igotnolegs/coast-haptics/releases).
2. Open the DMG and drag **CoastHaptics** into **Applications**.
3. Launch **Coast** from Applications (if macOS blocks an unsigned/self-signed download, open **System Settings → Privacy & Security** and click **Open Anyway**).
4. Grant both **Input Monitoring** and **Accessibility** permissions when prompted, then relaunch CoastHaptics.

### Build from Source

Building with a persistent local self-signed certificate keeps macOS from revoking your Accessibility and Input Monitoring permissions every time you recompile:

```bash
git clone [https://github.com/igotnolegs/coast-haptics.git](https://github.com/igotnolegs/coast-haptics.git)
cd coast-haptics

# 1. Generate the local self-signed code-signing certificate (includes -legacy for OpenSSL 3)
./make_cert.sh

# 2. Build and sign CoastHaptics.app + CoastHaptics.dmg
./build_dmg.sh

# 3. Install (or update) in /Applications
ditto dist/CoastHaptics.app /Applications/CoastHaptics.app
