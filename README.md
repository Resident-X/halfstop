# Halfstop

Halfstop is a Mac menu bar app for your video lights. It turns them on when a call starts and puts them back when it
ends. You can also switch, dim and warm them by hand.

<img src="docs/images/panel.png" width="300" alt="The Halfstop panel with controls for two lights and a switch for calls">

*The panel with two simulated lights.*

## What it works with

Neewer TL97C-2 and TL97C lights, and macOS 14 or later.

Halfstop has controlled two real TL97C-2 lights from a Mac with macOS 26.

**Not tried yet:** the original TL97C, and macOS 14 and 15.

Halfstop isn't connected with Neewer.

## Build and open it

There is no download yet. You need Apple's command line tools (`xcode-select --install`).

```sh
git clone https://github.com/Resident-X/halfstop.git
cd halfstop
scripts/build-app
open dist/Halfstop.app
```

A light bulb appears in the menu bar.

## Add your light

1. Switch the light on, and close the Neewer app on your phone.
2. Click the light bulb in the menu bar, then **Add a Light**.
3. Click **Continue**, and allow Bluetooth when macOS asks. If the panel closes, click the light bulb again.
4. Click **Flash** to see which light is which, and type a name.
5. Click **Add**, then **Done**.

## On a call

When an app starts using a camera, your lights come on within 2 seconds, at 30% brightness and 5600 K, like daylight.
Ten seconds after the camera stops, they go back to how they were. They also go back if your Mac sleeps or you quit.

To stop this, switch off **Turn on lights for calls**. To ignore one camera, click **Cameras** and deselect it.

**Not tried yet:** a call with real lights and a real camera.

## Open it from the keyboard

Press Control-Shift-Command-L in any application to open the panel. Press it again, or press Escape, to close it.

If something doesn't work, see [Help](docs/HELP.md).

## Limits

- The Neewer app on your phone can't use a light while Halfstop is running.
- You can't remove or rename a light yet, or change the keyboard shortcut.
- You can't choose the light for calls yet, or use colour or effects.

## Privacy

Halfstop uses Bluetooth, and sees which cameras you have and whether one is in use. It takes no pictures, never asks for
the camera permission, and doesn't use the internet.

## Development

`scripts/check` runs every check. `scripts/build-app` lists, in its first lines, how to run Halfstop with simulated
lights. `specs/` holds the requirements and the plan, and [AGENTS.md](AGENTS.md) explains how changes are made.

Halfstop builds on what [NeewerLite](https://github.com/keefo/NeewerLite) and
[Neewer-Bridge](https://github.com/Fohdeesha/Neewer-Bridge) learned about these lights.

## Licence

[Apache 2.0](LICENSE)
