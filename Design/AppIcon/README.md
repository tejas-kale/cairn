# App icon

- `fullbleed-1024.png`: the chosen artwork (a cairn of four off-white stones on slate blue-grey), square and
  full-bleed, no tile shape. Made with `generate.sh` (OpenRouter, `openai/gpt-5.4-image-2`).
- `generate.sh`: asks an OpenRouter image model for new artwork as `candidate-<n>.png`. Needs `OPENROUTER_API_KEY`;
  run it from your own terminal.
- `make-mac-icon.swift` (from Deepwell): masks the artwork to the macOS squircle on Apple's grid (824 px tile in
  1024, soft shadow, faint edge highlight), which is what `Apps/Cairn/Assets.xcassets/AppIcon.appiconset` holds:

```sh
swift Design/AppIcon/make-mac-icon.swift Design/AppIcon/fullbleed-1024.png "$TMPDIR/mac_1024.png"
for n in 16 32 64 128 256 512 1024; do sips -z $n $n "$TMPDIR/mac_1024.png" --out Apps/Cairn/Assets.xcassets/AppIcon.appiconset/icon_$n.png; done
```
