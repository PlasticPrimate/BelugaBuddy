# Beluga Buddy (Prototype)

Ultra-minimalist, handcrafted ADHD accountability companion, AI pet, and assistant for macOS & iOS.

## Running the Borderless macOS Floating Prototype

Requires macOS 14+ with Xcode Command Line Tools (`swift`).

```sh
git clone https://github.com/PlasticPrimate/BelugaBuddy.git
cd BelugaBuddy
swift run
```

Or build a standalone double-clickable `BelugaBuddy.app`:

```sh
swift build -c release
./Tools/package_app.sh
open dist/BelugaBuddy.app
```

### Controls
- **Click & drag** anywhere on Beluga to move it across your desktop.
- **Double-click** Beluga to blow hand-drawn watercolor bubbles.
- **Right-click** Beluga (or click the **wave icon** in the menu bar) to resize, trigger `Eyes Closed` / `Tail Swish`, toggle the active clip label, or quit.
