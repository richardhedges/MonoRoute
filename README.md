# MonoRoute

MonoRoute is a native macOS menu-bar audio utility with two deliberately
separate jobs:

1. Turn any Core Audio input device into a simple mono, 48 kHz virtual
   microphone named `MonoRoute Mic`.
2. Route individual applications to selected output devices without changing
   the macOS default input or output device.

![MonoRoute menu showing virtual microphone input selection and per-application output routing](docs/monoroute-menu.png)

The virtual microphone is intended for voice applications that behave poorly
with multichannel audio interfaces - looking at you Discord! MonoRoute reads
the selected interface, uses its preferred stereo pair when available,
downmixes to mono, and feeds a one-channel virtual input.

Per-application output routing uses the public Core Audio process-tap APIs
available on macOS 15. An explicit route mutes only the tapped application's
normal path and forwards its audio to the chosen device. Choosing “System
Default (Unmanaged)” removes the tap and returns that application to normal
macOS routing.

Automatic output icons recognise common virtual channels from GoXLR, Elgato
Wave Link, SteelSeries Sonar, RØDECaster, and BEACN. A manually selected icon
always takes precedence over this name-based inference.

## Safety invariant

MonoRoute never writes:

- `kAudioHardwarePropertyDefaultInputDevice`
- `kAudioHardwarePropertyDefaultOutputDevice`
- `kAudioHardwarePropertyDefaultSystemOutputDevice`

The source tree includes a build-time invariant check that fails if the app
starts writing Core Audio object properties.

## Requirements

- macOS 15 or later
- Administrator authorization once to install the virtual microphone
- Microphone permission for virtual-mic capture
- Screen & System Audio Recording permission when using per-app routing

## Install the beta

1. Download `MonoRoute-v0.1.0-beta.4-macOS-universal.zip` from the latest
   GitHub pre-release.
2. Extract it and move `MonoRoute.app` to `/Applications`.
3. Open MonoRoute and choose **Install or repair virtual mic…** from its
   menu-bar icon.
4. Select the source microphone and choose `MonoRoute Mic` in the voice app.

This beta is ad-hoc signed but not Apple-notarized. On first launch, macOS may
require you to control-click the app and choose **Open**, or approve it under
**System Settings → Privacy & Security**.

## Build

The current command-line build requires Apple's command-line developer tools
and the pinned BlackHole source submodule:

```sh
git clone --recurse-submodules https://github.com/richardhedges/MonoRoute.git
cd MonoRoute
Scripts/build.sh
```

The build produces a universal application at:

```text
.build/MonoRoute.app
```

If the repository was cloned without submodules, run:

```sh
git submodule update --init --recursive
```

Developers can override the dependency path with
`MONOROUTE_BLACKHOLE_ROOT=/path/to/BlackHole`.

## Run

```sh
Scripts/run.sh
```

Use the menu-bar icon to:

- Turn the virtual microphone on or off.
- Install or repair `MonoRoute Mic`.
- Select any available input device.
- Route an actively playing application to an output device.
- Assign recognizable icons to output devices and their routed applications.
- Return an application to `System Default (Unmanaged)`.
- Configure MonoRoute to launch automatically when you log in.

Installing or repairing the virtual-mic driver restarts Core Audio once so
macOS can load the plug-in. MonoRoute does not select a default device during
that restart, but macOS or third-party aggregate-device software can
re-enumerate devices. Check System Settings once after installation if an
existing interface restores the wrong default. Normal MonoRoute launches,
source changes, and application routes do not restart Core Audio.

## Audio behavior

- Virtual mic output: one channel, Float32 LPCM, 48 kHz.
- One-channel inputs pass through unchanged.
- Multichannel inputs use the device's preferred stereo pair when advertised.
- Devices without a preferred pair fall back to channels 1/2.
- Input and virtual-output clocks are bridged with an adaptive ring buffer.
- Per-application routes disable the wrapped output device's hardware input
  streams, preventing duplex interfaces from activating a microphone-monitor
  path.

## License

MonoRoute is GPL-3.0 because its virtual audio driver is based on BlackHole and
its process-routing design adapts GPL-3.0 work from FineTune. See
[THIRD_PARTY.md](THIRD_PARTY.md).
