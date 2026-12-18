# RenderTuner

**One panel for WoW Forever's graphics.** Upscaling and quality presets you can click while you watch the world change, a live control for about 160 graphics settings the game's own options page never shows, and a way back to what you had.

Type `/tuner` to open it.

## What it does

- **Upscaling presets.** Potato 33%, Performance 50%, Balanced 58%, Crisp 67% and Native 100%. Each sets the render scale, and the ones under 100% switch on the FSR 1.0 upscale. One click, no restart.
- **Quality presets.** Low, Fair, Good, High and Ultra are points on the game's own quality slider. A bar under one of them marks the level the game recommends for your machine.
- **Extreme.** Ultra, and then everything the game's slider does not reach, turned all the way up: view distance, shadow cascades, 8x multisampling, a 32-bit render format, and ground clutter at more than five times the density of the game's top setting. It asks first, and a lower level puts everything back as it was.
- **Auto-set.** Measures your frame rate for six seconds and takes one step up or down for you. **Undo** puts it back.
- **About 160 settings, in sixteen groups.** Shadows, lighting and fog, ambient occlusion, textures, view distance, water, particles, anti-aliasing, HDR, frame rate limits, screenshots and more. Each one has a line saying what it does, its range, and the client's default.
- **Search.** Type "shadow" or "fog" and get every setting that matches, whatever group it is in.
- **Always a way back.** Every change applies at once, so you see it. **Keep** marks a set you like, **Revert** returns to it, and a row's own Revert puts back one setting. Under More... are the client's defaults and the settings you had before you ever installed RenderTuner.
- **Stays out of the way.** Compact folds the panel down to the two preset rows. Hold Peek to see the world through it.

## What it cannot do

The Forever client has **no DLSS, DLAA, XeSS or FSR 2**. No addon can add them, and this one does not pretend to. The upscaler is FSR 1.0: it raises your frame rate the way a DLSS preset does, and it does not look the same.

RenderTuner only sets console variables the client allows an addon to set. It does not inject anything into the game.

## Experimental settings

A few settings are marked **experimental** in the panel: dynamic render scale, HDR output, the render format, ray traced shadows and variable rate shading. They depend on your hardware and driver, and some can crash the game. RenderTuner asks before turning one on.

## Good to know

- **Commands:** `/tuner` opens the panel. `/tuner preset crisp`, `/tuner auto`, `/tuner undo`, `/tuner keep` and `/tuner revert` do what the buttons do. `/tuner help` lists the rest.
- **Also opens from** the addon list beside the minimap (right-click it for the upscaling presets) and from a key you bind under Options, Keybindings, AddOns.
- **RenderTuner needs Keel**, a small library addon, beside it in `Interface\AddOns`. On CurseForge the app installs Keel with it; the downloads from Wago and GitHub have both folders inside.
- **In the AddOns list** it sits under a Graphics heading.
- **Some changes need a restart.** Multisampling and HDR need the graphics engine restarted, which RenderTuner offers to do. One of Extreme's settings needs the game restarted, and it says so.

## New in 0.8.0

- Goggles of your own. Change the settings until the picture suits the occasion, then choose More... > Save the changes as goggles... and name them. The pair joins the snow goggles in the ring around the icon: one click puts it on, one click takes it off. Up to six, shared by your characters.

## New in 0.7.1

- A change in how RenderTuner is delivered, not in what it does. On CurseForge, Keel is no longer inside RenderTuner's download: it is a project of its own, and the app installs it alongside. On Wago and GitHub the download still carries Keel.
- RenderTuner says so at login if the Keel it finds is older than it needs.

## New in 0.7.0

- Goggles: a few settings changed together for a while and put back with one click. Snow goggles are the first pair, for a blizzard or a white-out.
- An icon on the screen. Click it and the goggles spiral out around it; click a pair to put it on or take it off, and click the icon again to put them away.

Made by Malexis. Source and full documentation: https://github.com/terin678/wow-forever-addons
