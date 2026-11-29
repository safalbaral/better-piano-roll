# Promo video

Source for the ~1 minute promo video. The animation is one canvas in `promo.html`, rendered frame by frame with Playwright; the soundtrack is synthesized by `music.py`. Output goes to `promo/out/` (git-ignored).

```bash
node promo/render.js stills 4.6,13,32   # preview frames at these times (seconds)
node promo/render.js full               # all frames -> out/video.mp4 (needs ffmpeg)
python3 promo/music.py                  # -> out/music.wav (needs numpy)
ffmpeg -i promo/out/video.mp4 -i promo/out/music.wav -c:v copy \
  -af loudnorm=I=-14:TP=-1.5 -c:a aac -b:a 192k -shortest -movflags +faststart promo/out/promo.mp4
```

Fonts: Fraunces and Caveat (SIL Open Font License), from Google Fonts.

## Style rules

These keep the video from looking generic. Follow them when editing.

- **Show the product, don't describe it.** Scenes are a Logic-style screen seen through a moving camera, not mock-ups beside captions. The product is on screen in the first second.
- **Use only real strings.** Menu titles, status lines and install output are copied from the app's source and `scripts/install.sh`. Don't invent labels or features.
- **Cut on the beat.** 100 BPM, one beat = 0.6 s. Scene boundaries in `SCENES` are in beats, and `music.py` uses the same grid.
- **Vary the pace.** Fast montages (mode and style cuts, one per beat or two) alternate with slow holds (paper title cards).
- **Keep motion plain.** Words rise in with a quick ease-out. No bounce on everything, no sparkles, no emoji, no linear easing. Each scene moves the camera differently.
- **Whimsy comes from sound and character,** not decoration: notes plink their own pitch as they're drawn, the stray F♯ sounds sour, and the cursor does real actions.
- **Texture is subtle.** Grain is around 0.1 overlay, plus a warm vignette and paper cards. That's it.
