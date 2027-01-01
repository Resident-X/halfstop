# Halfstop

Halfstop is a Mac menu bar app for your video lights. It turns them on for a call and puts them back when it ends. You
can also set them by hand.

<img src="docs/images/panel.png" width="300" alt="The Halfstop panel with two lights, a saved scene, and switches for calls and login.">

*Two simulated lights.*

## What it works with

Neewer TL97C-2 and TL97C lights, and macOS 14 or later.

Halfstop has controlled two real TL97C-2 lights on macOS 26.

**Not tried yet with real lights:** calls, scenes, lost or removed lights, the corrected tint, and the original TL97C.
Opening after a real login and macOS 14 and 15 are also untried.

Halfstop isn't connected with Neewer.

## Build and open it

There is no download yet. You need Apple's command line tools (`xcode-select --install`).

```sh
git clone https://github.com/Resident-X/halfstop.git
cd halfstop
scripts/build-app
open dist/Halfstop.app
```

## Add your light

1. Switch the light on, and close the Neewer app on your phone.
2. Click the light bulb in the menu bar, then **Add a Light**.
3. Click **Continue**, and allow Bluetooth. If the panel closes, click the light bulb again.
4. Click **Flash** to see which light is which, and type a name.
5. Click **Add**, then **Done**.

## On a call

When an app uses a camera, your lights come on within 2 seconds, at 30% and 5600 K. Ten seconds after the
camera stops, or when your Mac sleeps or you quit, they go back.

For your own setting, set your lights, then click **Keep for Calls**. They come on at
[30% at most](docs/HELP.md#my-lights-are-dimmer-on-a-call-than-i-set-them). To go back, click **Use the Default**.

To stop this, switch off **Turn on lights for calls**.

Halfstop has to be running. Let it [open after login](docs/HELP.md#halfstop-doesnt-open-after-login).

## Set your lights

- Choose **White** for warmth and tint, or **Colour** for colour and strength.
- **All Lights** sets them together, and dims them in proportion.
- **Save Scene…** saves your lights, to [bring them back](docs/HELP.md#i-want-to-save-my-lights-and-bring-them-back).
- Press Control-Shift-Command-L to open or close the panel.

A greyed-out light is out of reach and [returns by itself](docs/HELP.md#a-light-i-added-is-greyed-out). If something
doesn't work, see [Help](docs/HELP.md).

## Limits

- Your phone's Neewer app can't use a light while Halfstop is running.
- You can [remove a light](docs/HELP.md#i-want-to-remove-a-light), but not rename it or change the
  shortcut. There are no effects.

## Privacy

Halfstop sees which cameras you have and whether one is in use. It takes no pictures, never asks for the camera
permission, and doesn't use the internet.

## Development

`scripts/build-app` says how to use simulated lights. [AGENTS.md](AGENTS.md) explains how changes are made.

Halfstop builds on what [NeewerLite](https://github.com/keefo/NeewerLite) and
[Neewer-Bridge](https://github.com/Fohdeesha/Neewer-Bridge) learned about these lights.

## Licence

[Apache 2.0](LICENSE)
