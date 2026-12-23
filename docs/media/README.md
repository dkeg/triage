# Media

Made with `scripts/demo/render.sh`, which redoes everything here in a minute or two. Run it after UI changes.

These are not screen recordings. The app's real card and pill views play a scripted story, with made-up sessions,
in a window outside the screen. The mouse pointer, the hardware island, the Live Activity (no real music or album
art), the other menu bar icons and the card's background blur are stand-ins. `scripts/demo/record.sh` records the
real screen instead.

| File | Use | Size |
|---|---|---|
| `triage-demo[-wallpaper].mp4` / `.webm` / `.gif` | Hero: a request opens, one click approves it, the card lists sessions and terminals, one row is opened (16.8s) | 1440x940 (GIF 720x470) |
| `triage-pill[-wallpaper].mp4` / `.webm` / `.gif` | Features: the pill alone (the triage mark and a number), including the red pending alert (9.8s) | 1440x220 (GIF 720x110) |
| `triage-music[-wallpaper].mp4` / `.webm` / `.gif` | Features: the pill slides aside when a Live Activity opens in the island (7.8s) | 1440x220 (GIF 720x110) |
| `*-poster.png` | Video placeholder frames | 1440 wide |
| `menubar/*.png` | The menu bar placement: pill, request, card with terminals, question | 2x |
| `one-pager/*.png`, `one-pager.png` | Crops for `docs/one-pager.html`, and the page itself | |
| `social.png` | Social/link preview image | 1200x630 |

The `*-wallpaper.*` files are copies of the ones without the suffix. The README and older links use those names.

For a site, use the MP4 with the WebM as a fallback, and a poster:

```html
<video autoplay loop muted playsinline poster="triage-demo-wallpaper-poster.png">
  <source src="triage-demo-wallpaper.webm" type="video/webm">
  <source src="triage-demo-wallpaper.mp4" type="video/mp4">
</video>
```

The GIFs are for places that can't play video (the README). Set the social image with
`<meta property="og:image" content="https://…/social.png">` and `twitter:card` `summary_large_image`.
