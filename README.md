# Halfstop

Halfstop is a Mac menu bar app that runs your video lights so you look good on calls.

It isn't ready to use yet. The plan is written and the app is being built.

## What it will do

- Turn your lights on when a camera starts, and put them back after the call.
- Learn the look you like and hold it as the daylight changes, slowly enough that nobody on the call notices.
- Keep to a brightness your eyes are comfortable with.
- Give you white, colour and effects by hand when you're not on a call.

## Lights

The first supported lights are the Neewer TL97C and TL97C-2. Two TL97C-2 lights have been controlled from a Mac with a
test program. The original TL97C hasn't been tried yet. Halfstop isn't connected with Neewer.

## Privacy

Halfstop looks at the camera picture on your Mac, in memory. It won't save pictures or send them anywhere.

## Development

`specs/` holds the requirements and the plan. [AGENTS.md](AGENTS.md) explains how changes are made.

Halfstop builds on what [NeewerLite](https://github.com/keefo/NeewerLite) and
[Neewer-Bridge](https://github.com/Fohdeesha/Neewer-Bridge) learned about these lights.

## Licence

[Apache 2.0](LICENSE)
