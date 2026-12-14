# Everon icon artwork

The owner selected **Awake Sun**, concept 1, on 2026-12-09. The golden sun/power symbol expresses keeping the computer awake.

- `Everon.png`: canonical 303 × 303 RGBA raster extracted from the selected tile of the concept board, removing only the presentation background outside the existing rounded-square silhouette. Do not redraw, vectorize, optimize in place or replace without owner direction.
- `../src/Everon.ico`: Windows 32-bit icon, sizes 16, 20, 24, 32, 40, 48, 64, 96, 128 and 256 px. Small frames are DIB with alpha and AND mask; 128 and 256 are PNG. The resource compiler embeds group 101 for the EXE and dialogs. `../src/Everon-tray.ico` (group 106) and `../src/Everon-tray-off.ico` (group 107) are the same sun/power raster silhouette without the navy tile, extracted from the source ICO's 16–96 px raster frames by warm-color coverage and recolored gold or neutral gray. Both use explicit alpha and AND masks; do not redraw. Shell extraction and native icon loading are verified on the final executable.
- `Everon.icns`: macOS raster derivative with high-DPI sizes resampled from the same original; embedded in the native macOS Universal 2 application bundle.

SHA-256:
- PNG: `a7497df02384db763afdb944f52b9c74282df9c0fbf792603367e353dd9d2592`
- ICO: `84c00cd3857f2cc271c9521c037e4781a3fcfa56679723b84d9b3bf62811cc73`
- ICNS: `a2ac762f9db035a73951761b6ad0043677683e25ba6b63855985b28a354fa98d`

Derived sizes are raster resamples, not independent designs or higher-resolution originals. The canonical PNG is immutable unless the owner explicitly selects replacement artwork.
