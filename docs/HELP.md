# Help

## My light isn't found

1. Check that the light is switched on and near your Mac.
2. Close the Neewer app on your phone. A light can only be used by one app at a time.
3. Check that your light is a Neewer TL97C or TL97C-2. Halfstop doesn't show other lights.
4. Leave the panel open. Halfstop looks for new lights only while you can see the panel.

## I can't click "Add a Light" or "Add Another Light"

Halfstop can't look for lights while Bluetooth is off or not allowed. Do what the message in the panel says:

- If it shows **Open System Settings**, follow the steps for [a permission](#halfstop-says-bluetooth-isnt-allowed) or
  for [Bluetooth](#halfstop-says-bluetooth-is-off).
- If it shows **Ask Again**, click that.
- If macOS is asking, choose **Allow**.

You can add a light again as soon as Bluetooth is ready.

## Halfstop says Bluetooth isn't allowed

1. In Halfstop, click **Open System Settings**.
2. Turn on Halfstop in the list. If it isn't there, add it with the **+** button.
3. If macOS asks to quit Halfstop, agree, and open it again.

## Halfstop says Bluetooth is off

Click **Open System Settings** and turn Bluetooth on. Lights you have added come back by
themselves. If you were adding a light, open the panel again and Halfstop goes on looking. If you weren't and have no
light yet, click **Add a Light**.

## My lights didn't come on for a call, or came on late

Your lights normally come on within 2 seconds of the camera.

1. Check that the light bulb is in the menu bar. Halfstop has to be running. If you open it during a call, it turns the
   lights on then.
2. Click the light bulb and check that **Turn on lights for calls** is on.
3. Click **Cameras** and check that the camera you use is selected.
4. Check that the call app shows your picture. Halfstop follows the camera, so a call without video doesn't count.
5. Look for a message under the light's name. A light that Halfstop can't reach comes on once it is found.

Halfstop also leaves a light alone for the rest of the call in two cases:

- You added the light during the call. It joins in from the next one.
- You were setting the light just as the call started.

## My lights stayed on after a call, or went back late

- Your lights go back 10 seconds after the camera stops, so that a short break doesn't switch them.
- Another app may still be using a camera. Close it, or
  [leave that camera out](#one-of-my-cameras-shouldnt-turn-on-the-lights).
- A light that was out of reach goes back when Halfstop finds it again.
- A light that you set after the camera stopped stays as you set it.
- If Halfstop stopped unexpectedly during the call, open it again. The lights then go back.

A light that you set during a call also goes back to how it was before the call.

## One of my cameras shouldn't turn on the lights

1. Click the light bulb in the menu bar, then **Cameras**.
2. Deselect the camera.

macOS may list a camera as a new one, for example after you plug it into another port. Deselect it again then.

## I don't want my lights to come on for calls

Click the light bulb and switch off **Turn on lights for calls**. If you do this during a call, the lights stay as they
are and go back when it ends.

## The keyboard shortcut doesn't open the panel

The shortcut is Control-Shift-Command-L. Press it again, or press Escape, to close the panel.

1. Check that the light bulb is in the menu bar. The shortcut works only while Halfstop is running.
2. If your keyboard has its letters in another order, such as Dvorak, press the key where L is on a US keyboard.
3. Click the light bulb. If the panel doesn't name the shortcut at its end, macOS has refused it. Quit Halfstop and
   open it again.
4. Another application may use the same keys. Quit that application and try again.

You can't choose other keys yet. A click on the light bulb always opens the panel.

## macOS asks for Bluetooth again after each build

The build could not make a signing identity, and says so when it ends. Halfstop still works.

If the build stops and says that the identity could not be used, try again. If it stops each time, move the folder it
names to the Trash and build again. macOS then asks for Bluetooth once more.

## What hasn't been tried with calls

So far, calls have been tried only with simulated lights and a simulated camera. These haven't been tried yet:

- a call with a real light, and a built-in or external camera
- sleep, quitting or shutting down during a real call
- an iPhone used as a camera, and cameras that are made by an app

## A slider says "Not set"

Halfstop doesn't know the light's brightness or warmth until you set it once. Move the slider to set it.

## I moved a slider and nothing happened

The light is off. It takes the new value when you switch it on.
