<p align="center"><img src="docs/images/icon.png" width="128" alt="Encore icon"></p>

<h1 align="center">Encore</h1>

<p align="center">A native macOS app for the OPPO Enco Air5 Pro: every earbud setting, and LHDC V5 hi-res audio in one click.</p>

![The equalizer in Encore](docs/images/equalizer.png)

## What it does

- **Hi-res audio:** streams LHDC V5 in 24-bit. macOS itself only sends AAC. One switch turns it on, and another click hands the earbuds back to macOS.
- **Bit rate graph:** shows the live bit rate, both for Encore's stream and for the one macOS sends.
- **Noise control:** noise cancelling with its levels, transparency, or off.
- **Equalizer:** OPPO's presets, your own 10-band presets and bass boost.
- **Touch controls:** choose what taps, holds and slides do on each earbud.
- **Devices:** see and switch the devices the earbuds are connected to.
- **Everything else:** battery for both earbuds and the case, 3D audio, low latency, find your earbuds, and a menu bar panel.

![Touch controls in Encore](docs/images/touch-controls.png)

## Requirements

- A Mac with Apple silicon and macOS 26 or later
- OPPO Enco Air5 Pro, paired in Bluetooth settings. Other earbuds are not supported.

## Install

1. Download the DMG from [Releases](https://github.com/lazyshrey/encore/releases/latest), open it, and drag Encore into Applications.
2. Open Encore. macOS blocks it the first time, because the app is not notarized by Apple.
3. Go to System Settings > Privacy & Security, scroll down, and click **Open Anyway**.
4. Allow Bluetooth when macOS asks.

### Build it yourself

This needs Xcode 26 or later.

```sh
git clone https://github.com/lazyshrey/encore.git
cd encore
scripts/build-app.sh --install
```

This builds Encore and puts it in your Applications folder. Without `--install`, the app stays in `build/Encore.app`. `scripts/build-dmg.sh` makes the DMG.

The build is signed ad hoc, so macOS may ask for Bluetooth access again after each rebuild. Set `SIGN_IDENTITY` to sign with your own certificate.

## Hi-res audio

The earbuds support LHDC 5.0, AAC and SBC. They do not support LDAC. To send LHDC, Encore takes over the audio connection from macOS.

- The first time, it installs a virtual audio device and asks for an administrator password. The device is called "Encore" in Sound settings and is only there while hi-res audio is on. The same step removes Blue Bloom's audio device if there is one.
- The earbuds' microphone does not work while hi-res audio is on.
- Turning it off makes the earbuds reconnect to macOS, which takes about five seconds.
- With hi-res audio off, the graph reads macOS's Bluetooth log, which needs an administrator account.
- It uses private macOS Bluetooth interfaces, so a macOS update can break it.

## If something goes wrong

- **"Another app has the controls":** close HeyMelody on your phone. The earbuds share their settings with one app at a time.
- **Encore can't use Bluetooth:** allow it in System Settings, under Privacy & Security.
- **Anything else:** Settings > Log shows the log file. It contains your earbuds' Bluetooth address, so remove that before you share it.

To remove Encore, quit it, then delete `/Applications/Encore.app` and `/Library/Audio/Plug-Ins/HAL/Encore.driver`.

## Development

```sh
swift build
swift test    # needs no earbuds
```

| Folder | What is in it |
| --- | --- |
| `Sources/Encore` | The app: `Views` for the interface, `Stage` for the 3D scene, `Audio` for hi-res audio, `Debug` for checks left out of release builds |
| `Sources/EncoreCore` | The earbuds' protocol and state, without any interface or Bluetooth |
| `Sources/Engine` | The Bluetooth streaming engine and the settings channel |
| `Sources/CLHDC`, `CLDAC`, `CSBC` | Codec libraries |
| `Driver` | The virtual audio device |
| `Resources` | Icons, 3D models and the DMG artwork |
| `Tests` | Unit tests, with a simulator that stands in for the earbuds |
| `scripts` | Builds the app, its icon and the DMG |
| `tools/models` | Generates the 3D models |

## Credits

- The streaming engine and audio driver come from [Blue Bloom](https://github.com/bluebloom-app/bluebloom) (MIT), changed for Encore.
- [Earshot](https://github.com/samiifound/Earshot) inspired the app, and [QuickBuds](https://github.com/spizganed/QuickBuds) helped with understanding the earbuds' protocol.
- The licences of all bundled code are in [`licenses`](licenses).

## License

Encore is licensed under the [GNU AGPL v3](LICENSE). Bundled third-party code keeps its own licence.

Encore is an independent project and is not affiliated with OPPO.
