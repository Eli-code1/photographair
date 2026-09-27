# App icon

The Indoor Air Mapper icon is drawn in code by `RenderAppIcon.swift` (CoreGraphics only, no
text, no downloaded images). It shows an InBio Apollo air sampler standing on a LiDAR style
floor plan of a room (walls, a door with its swing, a window, a faint grid), with a teal
location ring under it.

## Re-render

From the repository root:

```sh
swift Design/AppIcon/RenderAppIcon.swift IndoorAirMapper/Resources/Assets.xcassets/AppIcon.appiconset
```

This overwrites the three 1024 x 1024 PNGs in the asset catalog:

| File | Appearance |
|---|---|
| `AppIcon-Default.png` | Default (light) |
| `AppIcon-Dark.png` | Dark |
| `AppIcon-Tinted.png` | Tinted (grayscale, the system applies the tint) |

`Contents.json` in the same folder maps each file to its appearance. The images are full bleed
and opaque; the system applies the rounded corner mask. Colors live in the three palettes near
the top of the script, and the layout (sampler size, room size, projection angle) in
`Projection`, `drawFloorPlan`, and `drawApollo`.
