# Original flat test-pad materials
All eight 512×512 PNGs are generated specifically for Snowline Rally by
`tools/generate_surface_textures.py`. The source is deterministic periodic
multi-scale random noise, authored colour palettes and seeded algorithmic
gravel granules. There are no downloaded textures, photos, scans, or
third-party artwork in this set. NumPy, SciPy and Pillow are used only at
authoring time; the game has no Python dependency.

The four `*_diff.png` maps store sRGB colour. The matching `*_detail.png`
maps contain linear tangent-space normal X/Y in red/green and roughness in
blue. Their import settings request lossless, full-channel data with mipmaps.
The shared surface shader fetches two textures per fragment, reconstructs the
tangent normal, and applies a low-frequency world-space tone variation.

The apparent grain and wetness are material-level cues only. The test pad
remains flat y=0 with one exact continuous static collision box; visual
geometry does not pretend to be deformed ruts or snow banks. Contact type
is determined from the four exact zone boundaries by `track.gd`.
