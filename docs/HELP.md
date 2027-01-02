# Help

## My light isn't found

1. Check that the light is switched on and near your Mac.
2. Close the Neewer app on your phone. A light can only be used by one app at a time.
3. Check that your light is a Neewer TL97C or TL97C-2. Halfstop doesn't show other lights.
4. Leave the panel open. Halfstop looks for new lights only while you can see the panel.

## A light I added is greyed out

Halfstop can't reach the light, so you can't set it. The panel still shows its last values. Under its name you see
"Looking for this light…", and after 10 seconds "Not found".

If it says "Waiting for Bluetooth", Bluetooth is [off](#halfstop-says-bluetooth-is-off) or
[not allowed](#halfstop-says-bluetooth-isnt-allowed). Otherwise:

1. Check that the light is switched on and near your Mac.
2. Close the Neewer app on your phone.
3. Wait a few seconds. The light comes back by itself.

If the light is on when it comes back, it takes the values shown for it. If it says "Not set", it stays as it is. If the
light is off when it comes back, it stays off. It takes the values shown when you next switch it on.

Halfstop switches a light that comes back in these cases:

- A call needs it. Halfstop switches it on, or off if you [kept it off for calls](#one-light-stays-off-on-a-call).
- You switched it in Halfstop just as it was lost. Halfstop switches it as you did.
- You set or added it yourself during a call that is still going. Halfstop switches it on or off, as you left it.
- You chose a [scene](#i-want-to-save-my-lights-and-bring-them-back) that it is in, while it was greyed out. Halfstop
  switches it on or off, as in the scene, unless you quit Halfstop before that.

If Halfstop had set the light for a call that ended meanwhile, the light goes back to how it was before the call. If you
switched **All Lights** or chose a scene that it is in after the camera stopped, that counts instead. A light that was
lost [while Halfstop measured](#halfstop-couldnt-measure-my-lights) also goes back to how it was.

The switch for **All Lights** also counts for a light that is greyed out, on as well as off. The light is switched when
it comes back, unless you quit Halfstop before that. Other changes to **All Lights** leave it out.

## A light says it hasn't confirmed on or off

Halfstop has switched the light, but the light hasn't answered that it is on or off as asked. The switch in the panel
shows what you or a call asked for. Halfstop keeps trying, and the message goes away once the light confirms.

1. Look at the light. It may not be as the switch shows.
2. If the message stays, check that the light has power and is near your Mac.

Lights confirm only on and off. They never confirm brightness, white or colour, so look at the light to check those.

## I want to remove a light

1. Click the light bulb in the menu bar.
2. Click **Remove…** under the name of the light.
3. Halfstop asks you first. Click **Remove**, or **Cancel** to keep the light.

The light also leaves your [scenes](#i-want-to-save-my-lights-and-bring-them-back). A scene in which no other light is
on is deleted. The question names it first.

The light stays as it is at that moment, and Halfstop leaves it alone. If a call or a measurement had switched it on, it
stays on. Switch it off at the light if you don't want that. You can also remove a light that is out of reach.

To use the light again, [add it](../README.md#add-your-light) like a new one. Halfstop has forgotten its name, its
values and what you kept for calls, and it is in none of your scenes.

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

Click **Open System Settings** and turn Bluetooth on. Lights you have added
[come back by themselves](#a-light-i-added-is-greyed-out). If you were adding a light, open the panel again and Halfstop
goes on looking. If you weren't and have no light yet, click **Add a Light**.

## My lights didn't come on for a call, or came on late

Your lights normally come on within 2 seconds of the camera.

1. Check that the light bulb is in the menu bar. Halfstop has to be running. If you open it during a call, it turns the
   lights on then. It can also [open after login](#halfstop-doesnt-open-after-login).
2. Click the light bulb and check that **Turn on lights for calls** is on.
3. Click **Cameras** and check that the camera you use is selected.
4. Check that the call app shows your picture. Halfstop follows the camera, so a call without video doesn't count.
5. Look for a message under the light's name. A light that Halfstop can't reach comes on once it is found.
6. Check that the panel doesn't say that the light [stays off](#one-light-stays-off-on-a-call).

Halfstop also leaves a light alone for the rest of the call in these cases:

- You added the light during the call. It joins in from the next one.
- You switched **All Lights**, or chose a scene that the light is in, during the call. This counts for a light that is
  greyed out too.
- You were setting the light just as the call started.

## I want to save my lights and bring them back

Save them as a scene. It keeps which lights are on, and the brightness and the white or colour of each.

1. Set your lights as you like them.
2. Click **Save Scene…** beside **Scenes**.
3. Type a name, or keep the one that is there.
4. Click **Save**.

To bring the lights back, click the name of the scene. Lights that aren't in the scene stay as they are.

To change a scene:

1. Click the name of the scene, so that your lights are as in the scene.
2. Change what you want to change.
3. Click **Save Scene…**.
4. Type the name of the scene.
5. Click **Replace**.

Halfstop saves each light it can as it is at that moment.

To delete a scene, click **Delete…** beside its name, then **Delete**. Your lights stay as they are. You can't undo
this.

If you choose a scene during a call, it lasts until the call ends. Your lights then go back to how they were before the
call. To change the light that every call starts with, use [Keep for Calls](#i-want-another-light-on-calls).

A light that was greyed out, so that the call hadn't set it yet, keeps the scene after the call. So does every light in
the scene if you choose it after the camera stops, unless a camera is used again within 10 seconds.

## A light is missing from my scene

- Halfstop couldn't reach the light when you saved the scene.
- The light was on and said "Not set". Move one of its sliders first.
- You added the light after you saved the scene.

The panel names the lights it leaves out before you save. To put a light in:

1. Click the name of the scene, so that your other lights are as in the scene.
2. Set the missing light as you want it in the scene.
3. Click **Save Scene…**.
4. Type the name of the scene.
5. Click **Replace**.

If a light can't be saved then, it stays as it was in the scene, and the panel says that too.

## I can't save or choose a scene

**Save** or **Replace** is greyed out while there is nothing to save. A scene needs a light that is on and above 0%,
that Halfstop can reach, and that doesn't say "Not set".

The name of a scene is greyed out while Halfstop can't reach any of its lights. Look for a message under the names of
your lights.

## I want another light on calls

1. Set your lights as you like them.
2. Click **Keep for Calls**.

Each light then takes its own part of that setting on your calls: on or off, brightness, and white or colour. If you
click it during a call, it counts from the next one. After a call, your lights still go back to how they were before it.

To return to 30% and daylight white for all lights, click **Use the Default**.

## My lights are dimmer on a call than I set them

Halfstop turns no light on above 30% for a call, so that it doesn't dazzle you. A light that you kept at 60% comes on at
30%. A light that you kept at 20% comes on at 20%. Halfstop remembers what you set and changes only what the call gets.

If you want more light during a call, raise the brightness in the panel. That lasts until the call ends.

## One light stays off on a call

The light was off, or at 0%, when you clicked **Keep for Calls**. The panel then says that it stays off.

1. Switch the light on and raise its brightness.
2. Set your other lights as you want them on calls.
3. Click **Keep for Calls** again.

You can also switch the light on by hand during a call.

## I can't click "Keep for Calls"

- All your lights are off or at 0%. Switch at least one on.
- The light says "Not set". Move one of its sliders first.
- Halfstop can't reach any of your lights. Look for a message under their names.
- Calls already use what the panel shows, so there is nothing to keep.

When you click **Keep for Calls**, a light that is out of reach keeps the part it had. So does a light that is on and
says "Not set". If such a light had no part yet, it uses the default setting.

## Halfstop doesn't open after login

Halfstop opens after login only if you choose it. It offers this once, after you add a light.

1. Move Halfstop to the Applications folder and open it there.
2. Click the light bulb and switch on **Open after login**.
3. If a message appears under the switch, do what it says. macOS has the last word, under **Login Items** in System
   Settings.

To end it, switch **Open after login** off.

This opens Halfstop only when you log in. If you quit it, open it again yourself.

## My lights stayed on after a call, or went back late

- Your lights go back 10 seconds after the camera stops, so that a short break doesn't switch them.
- Another app may still be using a camera. Close it, or
  [leave that camera out](#one-of-my-cameras-shouldnt-turn-on-the-lights).
- A light that was out of reach goes back when Halfstop finds it again. If you switched **All Lights** or
  chose a scene that it is in after the camera stopped, that counts instead.
- A light that you set after the camera stopped, by itself or with a scene, stays as you set it.
- A light that you [removed](#i-want-to-remove-a-light) during the call stays as it was.
- If Halfstop stopped unexpectedly during the call or while it measured, open it again. The lights then go back.

A light that you set during a call also goes back to how it was before the call, in white or colour. If it
said "Not set" before the call, it keeps what you set. So does a light that the call hadn't set yet.

## One of my cameras shouldn't turn on the lights

1. Click the light bulb in the menu bar, then **Cameras**.
2. Deselect the camera.

macOS may list a camera as a new one, for example after you plug it into another port. Deselect it again then.

## I don't want my lights to come on for calls

Click the light bulb and switch off **Turn on lights for calls**. If you do this during a call, the lights stay as they
are and go back when it ends.

## I want to know what each light does to my face

1. Close any app that uses your camera.
2. Click the light bulb, then **See What Each Light Does**.
3. Sit as you do on a call, look at the camera and click **Start**.
4. If macOS asks whether Halfstop may use the camera, choose **Allow**.
5. Keep still until the result appears. Two lights take about 20 seconds, and three about 25.

The result says which side of your face each light reaches, and how much of the light there it gives. Left means your
own left. The rest comes from the room. Measure again after you move or
remove a light, or move your chair.

Your lights go on and off at up to 30% while Halfstop measures. Afterwards, each goes back to how it was. Halfstop never
saves, shows or sends a picture. It uses only how bright parts of the picture are, and where your eyes are.

## Halfstop couldn't measure my lights

The window says what went wrong, and your lights go back to how they were. Do the following, then click **Try Again**.

- If Halfstop couldn't see your face, have your whole face in the picture. In a dark room, or with a bright window
  behind you, switch your lights on first.
- If you moved, keep your head still and look at the camera until the result appears.
- If the light in the room changed, wait until the sun is steady. Leave other lamps and bright screens as they are.
- If part of your face was too bright, move your lights further away, or keep the sun off your face.
- If the camera gave no picture, check that it's connected and not covered, or choose another one
  under **Camera**.
- If a light was lost, check that it has power and is near your Mac.
- If you changed a light or chose a scene, leave the lights alone until the result appears. What you changed stays as you
  set it, and your other lights go back.
- If another app started to use a camera, wait until it has finished. On a call, your lights stay on for the call.

If you can't click **Start**, the window says why. Halfstop doesn't measure during a call, while another app uses the
camera, or when it can't reach any of your lights. After each measurement, the button is also grey for about 2 seconds
while the camera switches off.

## The result says "Not known"

Halfstop gives no figure where the pictures leave it open. It usually still says which side the light reaches. Most often:

- two of your lights stand close together. With three or more lights, Halfstop can't tell those two apart.
- other light is in the room, such as a bright window behind you, and you have only one or two lights. Close the curtains,
  switch lamps off and click **Measure Again**.

If it says that a light was left out, Halfstop couldn't reach it. See
[A light I added is greyed out](#a-light-i-added-is-greyed-out).

## I didn't allow the camera

Everything else works without it. Only measuring needs it, as Halfstop has to see your face for that.

1. Click the light bulb, then **See What Each Light Does**.
2. Click **Open System Settings**.
3. Turn on Halfstop in the list under **Camera**. If macOS asks to quit Halfstop, agree, and open it again.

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

## What hasn't been tried with real lights

So far, calls, scenes and lights that come back have been tried only with simulated lights. The part of Halfstop that
watches cameras has seen a built-in and an external camera start and stop. These haven't been tried yet:

- a call with a real light
- saving or choosing a scene with real lights
- a real light that comes back after it had no power, was out of range or your Mac slept
- sleep, quitting or shutting down during a real call
- removing a real light, or adding it again
- a real light that doesn't confirm that it is on or off
- a real login with **Open after login** switched on
- **Tint**, since its direction was corrected: **Green** should make the light greener
- an iPhone used as a camera, and cameras that are made by an app
- measuring with a real camera, a real face and real lights. It has been tried with a made-up room, and finding the eyes
  with a face drawn by computer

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
