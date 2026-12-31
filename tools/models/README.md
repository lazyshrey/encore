# Enco Air5 Pro assets

Run from the repository root on Apple Silicon with Xcode command line tools. The build uses CPython 3.13, NumPy, SciPy and scikit-image for geometry, OpenUSD for packaging and Blender for optional Cycles renders.

```sh
B="$(mktemp -d)"
python3 -m venv "$B/bootstrap"
"$B/bootstrap/bin/pip" install uv==0.14.0
UV_CACHE_DIR="$B/cache" "$B/bootstrap/bin/uv" python install 3.13.18 --install-dir "$B/python" --no-bin
"$B/python/cpython-3.13.18-macos-aarch64-none/bin/python3" -m venv "$B/env"
"$B/env/bin/pip" install bpy==5.3.1 numpy==2.6.0 scikit-image==0.26.0 scipy==1.18.1 usd-core==26.11
"$B/env/bin/python" tools/models/build_models.py "$B"
```

Omit the final `"$B"` argument to skip the six renders. The script writes to `Resources/Models`, reopens each package, prints metre bounds and triangle counts, and runs Apple’s USD checker with `--arkit`.

## Placement in RealityKit

Y is up, +Z is forward. Apply the following local transforms relative to the case root, with unit scale. Rotate each centred bud around its own Y axis, then translate in metres.

| Asset | Y rotation | Position (x, y, z) |
| --- | ---: | --- |
| BudLeft | −59° | (−0.01392727, 0.00550731, 0.00072008) |
| BudRight | +59° | (+0.01392727, 0.00550731, 0.00072008) |

Keep the Lid translation (0, 0.007, −0.01185) and set its local X rotation to −105° for the open pose. Identity rotation closes it. The rear pivot is estimated from front views. The origin of each bud uses a uniform-density volume estimate. The bare head is 17.06 mm wide. The angled silicone tip extends the overall front projection to 19.58 mm as in reference 06. Overall height and depth are 30.91 and 19.93 mm.
