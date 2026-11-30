## Trackpad Haptics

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
