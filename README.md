# Halfstop

Halfstop is a Mac menu bar app for your video lights. It will run them for you on calls. This first version lets you
switch and dim them by hand, and choose their white or colour.

<img src="docs/images/panel.png" width="300" alt="The Halfstop panel with two lights. Left gives white, with warmth and tint. Right gives orange, with colour and strength. Each has a switch and a brightness, and so do all lights together.">

*The panel with two simulated lights.*

## What it works with

Neewer TL97C-2 and TL97C lights, and macOS 14 or later.

Halfstop has controlled two real TL97C-2 lights from a Mac with macOS 26.

**Not tried yet:** tint and colour set from Halfstop on real lights, the original TL97C, and macOS 14 and 15.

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

## Set your lights

- Choose **White** to set the warmth and the tint, from green to magenta. Choose **Colour** to set the colour and its
  strength.
- **All Lights** sets them together. Its brightness keeps one light dimmer than the other, as you set them.
- Click **Match** to make all lights as bright as the brightest.

## Open it from the keyboard

Press Control-Shift-Command-L in any application to open the panel. Press it again, or press Escape, to close it.

If something doesn't work, see [Help](docs/HELP.md).

## Limits

- The Neewer app on your phone can't use a light while Halfstop is running.
- You can't remove or rename a light yet, or change the keyboard shortcut.
- Halfstop doesn't react to your camera yet, and has no effects.

## Privacy

Halfstop uses Bluetooth and nothing else. It doesn't use your camera or the internet.

## Development

`scripts/check` runs every check. `scripts/build-app` lists, in its first lines, how to run Halfstop with simulated
lights. `specs/` holds the requirements and the plan, and [AGENTS.md](AGENTS.md) explains how changes are made.

Halfstop builds on what [NeewerLite](https://github.com/keefo/NeewerLite) and
[Neewer-Bridge](https://github.com/Fohdeesha/Neewer-Bridge) learned about these lights.

## Licence

[Apache 2.0](LICENSE)
