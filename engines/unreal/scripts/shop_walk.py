"""The settings a visitor walks the level with, from full quality down to the lightest. Plain Python, no engine:
shop.sh reads a preset's console commands from here (python3 shop_walk.py <name>).

Every preset sets every setting below (explicit values, never "one step down from the last"), so presets can be
switched in any order: setting r.Shadow.Virtual.Enable after a low shadow quality turned virtual shadows back on
and cost 130 ms a frame on an integrated GPU.

  stills    full size, Lumen light and reflections, lamp shadows (for pictures)
  good      75% size scaled up by TSR and sharpened, Lumen light and reflections, plain shadow maps
  balanced  75% size sharpened, finer Lumen light, no mirror reflections, no lamp shadows   (the default)
  fast      60% size, coarse Lumen light, no lamp shadows
  plain     fast without any bounce light: only what the lamps reach is lit
"""
import sys

KEYS = ("r.ScreenPercentage", "r.DynamicGlobalIlluminationMethod", "r.ReflectionMethod", "r.Lumen.Reflections.Allow",
        "sg.GlobalIlluminationQuality", "sg.ReflectionQuality", "sg.ShadowQuality", "sg.PostProcessQuality",
        "sg.EffectsQuality", "sg.TextureQuality", "r.Tonemapper.Sharpen", "r.Shadow.Virtual.Enable")

PRESETS_TABLE = {
    #            size  GI refl lumenRefl  gi  rq  sh  pp  fx  tex sharpen  virtual shadows
    "stills":   (100,  1,  1,   1,        3,  3,  3,  3,  3,  3,  0.0,     1),
    "good":     (75,   1,  1,   1,        2,  2,  1,  3,  2,  3,  0.6,     0),
    "balanced": (75,   1,  1,   0,        2,  1,  0,  3,  2,  3,  0.6,     0),
    "fast":     (60,   1,  1,   0,        1,  1,  0,  1,  1,  3,  0.5,     0),
    "plain":    (60,   0,  0,   0,        1,  1,  0,  1,  1,  3,  0.5,     0),
}
PRESETS = tuple((name, tuple("%s %s" % (k, v) for k, v in zip(KEYS, values))) for name, values in PRESETS_TABLE.items())
DEFAULT = "balanced"


def commands(name):
    for preset, own in PRESETS:
        if preset == name:
            return list(own)
    raise SystemExit("no preset %r (have: %s)" % (name, ", ".join(p for p, _ in PRESETS)))


if __name__ == "__main__":
    print(",".join(commands(sys.argv[1] if len(sys.argv) > 1 else DEFAULT)))
