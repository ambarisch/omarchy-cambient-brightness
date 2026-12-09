# Cambient Brightness

Press a key and every screen's brightness is set from the room light your webcam
sees. For machines without an ambient light sensor.

Works with the laptop panel and with external monitors that accept DDC/CI.

## Install

While the plugin is local only:

```bash
ln -s ~/Work/omarchy-cambient-brightness ~/.config/omarchy/plugins/io.github.ambarisch.cambient-brightness
omarchy plugin enable io.github.ambarisch.cambient-brightness
```

Add the keys to `~/.config/hypr/bindings.lua`:

```lua
o.bind("SUPER + XF86MonBrightnessUp", "Brightness from room light", "omarchy-shell cambient-brightness adjust")
o.bind("SUPER + SHIFT + XF86MonBrightnessUp", "Remember brightness for this light", "omarchy-shell cambient-brightness remember")
```

## Use

- **Adjust**: reads the room (a few seconds) and sets every screen.
- **Remember**: set the screens how you like them, then press this. The levels
  are saved for the current light, separately for each monitor.

If the camera can't see, nothing changes. The camera gives the same picture for
a closed privacy slider and an unlit room, so a notification asks, with **Use
dark level** and **Cancel** buttons.

Remembering when the camera can't see asks too, with **Save as dark level**,
since saving a bright screen as the dark level by mistake is easy with the
slider closed.

If you change a screen's brightness while a reading is being taken, that screen
keeps your choice.

If another program has the camera, nothing changes. If a reading is already
running, a notification says so. The bar card runs its own actions and shows every result, question and
notice inside the card, because notifications are drawn under it; keys still
use notifications.

### What remembering does

Light is divided into checkpoints that double: 1, 2, 4, 8 and so on up to 1024
(the meter's relative level, not lux). Each screen has a built-in brightness for
every checkpoint.

Remember snaps the current light to the nearest checkpoint, adjusting your
brightness by as much as the built-in curve changes over that gap. Your
correction applies fully there and one checkpoint either side, half at two, and
not at all from three, unless another remembered checkpoint is nearer, in which
case the two blend. A new point removes older ones that contradict it, so the
curve never falls as the room gets brighter.

Saved levels are in `~/.config/cambient-brightness/points.json`. Resetting from
the bar card keeps the old file as `points.json.bak`.

## Bar icon

```bash
omarchy bar put io.github.ambarisch.cambient-brightness --section right
```

Screens are named as Omarchy's Display panel names them: "Built-in Display" for
the laptop panel, otherwise the monitor's model (with the connector added when
two monitors share a model). Commands still take connector names such as `DP-1`.

Click the camera icon to see the last light reading, with a button beside it
(**Read and adjust**) that takes a new one and sets every screen. Each screen
then has:

- a brightness slider;
- **Remember** (disk icon), which saves that screen's brightness for the current
  light;
- **Reset** (bin icon), which forgets that screen's levels, after asking;
- a chart: the built-in curve dashed, yours solid, a dot on each remembered
  checkpoint, and an upright line at the last reading.

The last reading is kept in
`~/.local/state/cambient-brightness/last.json`.

## Camera privacy

The camera is on only while a reading is taken, after you press a key. Frames
are reduced to an average brightness in memory. Nothing is saved or sent.

The reading locks the camera's exposure and gain, then restores your settings.

## The light meter on its own

`bin/cambient-lightmeter` prints one JSON line:

| Output | Meaning |
|---|---|
| `{"status": "ok", "level": 8.4, ...}` | `level` is relative to this camera, not lux |
| `{"status": "cant-see"}` | lens covered, or too dark |
| `{"status": "busy"}` | another program has the camera |
| `{"status": "error", "message": "..."}` | something failed |

Set `CAMBIENT_DEVICE` to choose a camera.

## Dependencies

`v4l-utils`, `ffmpeg`, `python`, and for the screens `brightnessctl` and
`ddcutil`. A standard Omarchy install has them all.

## Tested on

One ASUS ExpertBook webcam, indoors. The exposure range and the handling of dark
frames may need tuning for other cameras. Daylight and a window in view have not
been tested.

## Remove

```bash
omarchy plugin disable io.github.ambarisch.cambient-brightness
rm ~/.config/omarchy/plugins/io.github.ambarisch.cambient-brightness
rm -r ~/.config/cambient-brightness ~/.local/state/cambient-brightness
```

Then delete the two lines from `~/.config/hypr/bindings.lua`.

## Development

`bash tests/run.sh` runs offline against a stubbed camera and screens.

After changing any QML or `i18n/` file, run `omarchy restart shell`. A plugin
rescan does not pick up changes while the plugin folder is a symlink.

## License

MIT
