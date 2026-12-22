# Landing page

Static page published to https://glint.bignose.xyz/ from this directory by
`scripts/deploy-docs.sh` (`make deploy-docs`). The same script stages
`docs/architecture/index.html` next to it as `/architecture.html`, so the
interactive architecture diagram ships with the landing page. This README is
not published.

## Fonts

`assets/fonts/*.woff2` are subsets of the `.ttf` sources beside them: Latin-1,
general punctuation, arrows, and the technical/geometric/dingbat symbols the
page uses. The page never requests the `.ttf` files; they remain as the source
for regeneration.

Rebuild (needs `uv`):

```sh
cd landing
for f in inter-400 inter-500 inter-600 geist-mono-400; do
  uvx --from "fonttools[woff]" pyftsubset "assets/fonts/$f.ttf" \
    --flavor=woff2 --output-file="assets/fonts/$f.woff2" \
    --unicodes="U+0000-00FF,U+2000-206F,U+20AC,U+2122,U+2190-21FF,U+2300-23FF,U+25A0-25FF,U+2700-27BF" \
    --layout-features='kern,liga,clig,calt,ccmp,locl,mark,mkmk' --name-IDs='*'
done
```

`Inter Fallback` in `index.html` is a metrics-matched local Arial face, so a
late font load cannot reflow the page (no FOUT layout shift). `size-adjust` is
Inter 500's average advance width over Arial's for the page's English copy;
the ascent/descent/line-gap overrides are Inter's hhea metrics divided by that
ratio.
