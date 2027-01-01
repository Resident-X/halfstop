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

## A slider says "Not set"

Halfstop can't ask a light what it is set to, so it doesn't know until you set it once. Move any slider of that light,
or choose **White** or **Colour**. Halfstop fills in the rest, and you can change it.

## A slider for All Lights says "Mixed"

Your lights differ in that value, or Halfstop doesn't know it for one of them. Nothing changes until you move the
slider. Then all lights get the same value.

## All Lights shows only the brightness

Some of your lights give white and others colour. Choose **White** or **Colour** under **All Lights** to see the other
sliders. Each light goes back to the white or colour it had last.

## My lights aren't equally bright when I dim them together

The brightness of **All Lights** keeps the difference you set. Lights at 80% and 40% go to 50% and 25%. The slider shows
the brightest light.

To make them equal, click **Match** beside **Brightness**. All lights then get as bright as the brightest. You see
**Match** only while your lights differ, or while one of them still says "Not set".

## One light stays dark when I raise All Lights

That light is at 0%, and the others aren't. Raise it by itself, or click **Match**.

## I moved a slider and nothing happened

The light is off. It takes the new value when you switch it on.
