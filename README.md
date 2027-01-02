# Halfstop

Halfstop is a Mac menu bar app for your video lights. It turns them on for a call and puts them back when it ends. It
also shows what each light does to your face.

<img src="docs/images/panel.png" width="300" alt="The Halfstop panel with two lights and a scene.">

*Two simulated lights.*

## What it works with

Neewer TL97C-2 and TL97C lights, and macOS 14 or later.

Halfstop has controlled two real TL97C-2 lights on macOS 26.

**Not tried yet:** measuring, calls or scenes with real lights, a real light lost or removed, a real login, the corrected
tint, the original TL97C, and macOS 14 and 15.

Halfstop isn't connected with Neewer.

## Build and open it

There's no download yet. You need Apple's command line tools (`xcode-select --install`).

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
[30% at most](docs/HELP.md#my-lights-are-dimmer-on-a-call-than-i-set-them).

To stop this, switch off **Turn on lights for calls**.

Halfstop has to be running. Let it [open after login](docs/HELP.md#halfstop-doesnt-open-after-login).

## See what each light does

Click **See What Each Light Does**, then **Start**, and keep still for about 20 seconds. You then see how much light
each gives either side of your face.

## Set your lights

- Choose **White** or **Colour** for each light.
- **All Lights** sets them together.
- **Save Scene…** saves your lights for [another time](docs/HELP.md#i-want-to-save-my-lights-and-bring-them-back).
- Press Control-Shift-Command-L to open or close the panel.

A greyed-out light [comes back by itself](docs/HELP.md#a-light-i-added-is-greyed-out). If something doesn't work, see
[Help](docs/HELP.md).

## Limits

- The Neewer app can't use a light while Halfstop runs.
- You can [remove a light](docs/HELP.md#i-want-to-remove-a-light), but not rename it. There are no effects.

## Privacy

On calls, Halfstop sees only that a camera is in use. It looks at pictures only while you measure. It never saves, shows or
sends one, and doesn't use the internet.

## Development

`scripts/build-app` explains simulated lights, [AGENTS.md](AGENTS.md) how changes are made.

Halfstop builds on what [NeewerLite](https://github.com/keefo/NeewerLite) and
[Neewer-Bridge](https://github.com/Fohdeesha/Neewer-Bridge) learned about these lights.

## Licence

[Apache 2.0](LICENSE)
