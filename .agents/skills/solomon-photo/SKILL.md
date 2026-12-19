---
name: solomon-photo
description: Batch edit of a folder of Canon RAW photos (CR3) with the Hudson Yards (color) and Monochrome (black and white) presets, light and white balance suggested by looking at the photos, a local page for fine tuning, and full resolution JPEG export. Use when the user wants to edit, develop, review or export CR3 photos, or change these presets.
compatibility: Requires uv, a desktop with a browser, about 4 GB of RAM per photo exported at the same time, and an agent that can open images.
---

# Photo

The CR3 files never change. Everything is written to `<folder>/photo-edit/`. Run from the folder
of this skill:

```bash
uv run scripts/photo.py prepare <folder> --sample 10  # random sample, to try before the whole batch
uv run scripts/photo.py prepare <folder>              # decodes, previews, contact sheets
uv run scripts/photo.py apply <folder> sheet-01 -     # records your suggestions (JSON on stdin)
uv run scripts/photo.py review <folder>               # local page; runs until Ctrl+C
uv run scripts/photo.py export <folder>               # JPEG 95%, full resolution
uv run scripts/photo.py export <folder> --quality 90 --only IMG_0429 IMG_0431
```

## Steps

1. **prepare** prints the path of each contact sheet (up to 9 numbered photos). It continues from
   where it stopped; `--redo` starts over and asks for all suggestions again.
2. **Suggest.** Read [references/adjust.md](references/adjust.md). Open one sheet at a time, look at
   it, and send the answer with `apply`. You only suggest slider values, never pixels. If you
   cannot open images, skip this step and say so: the presets work alone.
3. **review** is where the user decides: sliders, rotate, skip, color, black and white or both.
   Start it in the background, give the user the address, and stop it when they finish. "Apagar"
   sends the CR3 to the system trash: never do it for them.
4. **export** only when the user says the review is done. About 20 s per version.

Exit 3: done, but some photo failed or got no answer; the reason is in stderr.

## Files in `photo-edit/`

| Path | What |
| --- | --- |
| `edits/<photo>.json` | The edit: suggestion, manual sliders, versions, skip, rotation. Keep it |
| `cor/`, `pb/` | Final JPEGs |
| `cache/`, `previews/`, `sheets/` | Made again by `prepare`; `cache/` is about 10 MB per photo |

## Presets

`assets/presets/*.json`, with the slider names and scale of Lightroom and curves from 0 to 255.
Change a value there, run `prepare --redo` on a sample and compare before a whole batch. A new
preset also needs an entry in `PRESETS` in `scripts/photo.py`. The engine (`scripts/engine.py`)
approximates Camera Raw, so the result is close to Lightroom, not identical.
