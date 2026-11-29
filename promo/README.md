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
