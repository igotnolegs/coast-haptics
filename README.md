## Trackpad Haptics

> **Note:** Trackpad haptics from this fork have been merged upstream into [seastwood/coast](https://github.com/seastwood/coast) starting in **v2.1** (with additional presets, smooth push clicks, and edge bumps). You can download the official release directly from [seastwood/coast/releases](https://github.com/seastwood/coast/releases), or continue using this fork if you prefer its standalone defaults.

Coast Haptics extends [seastwood/coast](https://github.com/seastwood/coast) with native Taptic Engine feedback via macOS's `MultitouchSupport` actuator APIs, giving your trackpad the mechanical feel of a weighted trackball.

### Features

- **Velocity-Scaled Trackball Detents:** Fires crisp tactile ticks as the cursor glides across the screen or during smooth two-finger trackpad scrolling, spaced proportionally to distance traveled.
- **Finger-Catch Brake Thuds:** Delivers a low-frequency thud the instant you touch the trackpad to stop a coasting cursor or catch inertial page scrolling, scaled to the momentum you just arrested.
- **Tunable Haptics Submenu:** Configure your feel directly from the menu bar under **Haptics**:
  - **Haptic Strength:** Adjusts actuator intensity from subtle taps to firm mechanical clicks (with low-end compensation so catch thuds remain distinct even at lower settings).
  - **Detent Density:** Controls the pixel travel distance between ticks.
  - **Detent Curve:** Choose how tick spacing responds to speed:
    - *Linear:* Constant pixel distance per tick regardless of velocity.
    - *Momentum:* Widens tick spacing at high speeds to prevent buzz, then tightens as the cursor slows down.
    - *Fine Tail:* Keeps wide spacing during fast flicks and clusters fine, high-precision ticks at the end of a glide.

### Configuration

All preferences are persisted locally in `~/.coast-haptics.json` and survive app restarts and updates.

## Troubleshooting

### Cursor Coasting or Haptics Not Working

Coast Haptics requires two macOS privacy permissions to observe trackpad movement and post inertial cursor events:

1. Open **System Settings > Privacy & Security > Input Monitoring** and make sure **CoastHaptics** is enabled.
2. Open **System Settings > Privacy & Security > Accessibility** and make sure **CoastHaptics** is enabled.
3. Quit and reopen **CoastHaptics** after granting permissions.

**Upgrading from an older release?** If macOS stopped recognizing your permissions after an update, select **CoastHaptics** in both **Input Monitoring** and **Accessibility**, click the **`-`** button to remove it, and add it back from `/Applications/CoastHaptics.app` using **`+`** (toggling the switch off and on alone does not refresh the app signature).

### Gatekeeper Warning on First Launch

Because the release DMG is self-signed rather than notarized with a paid Apple Developer ID, macOS may block it on first launch. Right-click **CoastHaptics.app** in `/Applications`, choose **Open**, and confirm **Open** in the dialog (or click **Open Anyway** under **System Settings > Privacy & Security**).

## Building from Source

Requires macOS with Xcode or the Xcode Command Line Tools (`xcode-select --install`) and a Mac with a Force Touch / Taptic Engine trackpad.

### Quick Build & Run

```bash
git clone [https://github.com/igotnolegs/coast-haptics.git](https://github.com/igotnolegs/coast-haptics.git)
cd coast-haptics
swift build -c release
.build/release/Coast

# 1. Generate a local self-signed code-signing identity (one-time setup)
./make_cert.sh

# 2. Build CoastHaptics.app and package CoastHaptics.dmg
./build_dmg.sh

# 3. Install to /Applications and launch
ditto dist/CoastHaptics.app /Applications/CoastHaptics.app
open /Applications/CoastHaptics.app
