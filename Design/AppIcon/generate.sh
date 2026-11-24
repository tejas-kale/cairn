#!/bin/sh
# Usage: Design/AppIcon/generate.sh [model]
# Asks an OpenRouter image model for Cairn's full-bleed 1024 artwork and writes candidate-<n>.png here.
# Needs OPENROUTER_API_KEY. Run it from your own terminal.
set -eu
model="${1:-openai/gpt-5.4-image-2}"
dir="$(cd "$(dirname "$0")" && pwd)"
prompt='A sober, minimal macOS app icon artwork, square and full-bleed with no rounded tile, no border and no text. A smooth vertical gradient background from soft slate blue-grey at the top to deeper slate at the bottom. Centred: a cairn of four smooth, rounded, flat stones balanced on top of each other, getting smaller towards the top, in soft off-white with very subtle warm-grey shading between them. Flat vector style with gentle gradients, like a modern Apple app icon. Generous empty space around the glyph, which fills about half the canvas. Calm, quiet, no shadows on the background, no scenery, no grass, no water.'
body=$(python3 -c 'import json,sys; print(json.dumps({"model":sys.argv[1],"modalities":["image","text"],"messages":[{"role":"user","content":sys.argv[2]}]}))' "$model" "$prompt")
resp=$(curl -sS https://openrouter.ai/api/v1/chat/completions \
  -H "Authorization: Bearer $OPENROUTER_API_KEY" -H "Content-Type: application/json" -d "$body")
printf '%s' "$resp" | python3 -c '
import json,sys,base64,os
d=json.load(sys.stdin); out=sys.argv[1]
if "error" in d: sys.exit("OpenRouter error: " + json.dumps(d["error"]))
imgs=d["choices"][0]["message"].get("images") or []
if not imgs: sys.exit("No image in the reply: " + json.dumps(d["choices"][0]["message"])[:500])
n=1
while os.path.exists(f"{out}/candidate-{n}.png"): n+=1
for im in imgs:
    url=im["image_url"]["url"]; data=base64.b64decode(url.split(",",1)[1])
    p=f"{out}/candidate-{n}.png"; open(p,"wb").write(data); print("Wrote", p); n+=1
' "$dir"
