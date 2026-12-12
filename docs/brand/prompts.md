# 最终生成提示词

使用内置 `image_gen.imagegen`，未使用API/CLI或外部付费服务配置。下列仅记录正式选用的两个生成结果；未采用有杂边的透明试稿。

## App图标母图

模式：新建；`transparent_background=false`；无参考图。

```text
Use case: logo-brand. Create the final app icon artwork for Pocket Lab, a native iPhone creative hardware laboratory for beginners: small reusable hardware capabilities become building blocks for making useful things. This is the production image, not a mockup or presentation sheet.
Design one memorable, premium, exceptionally simple geometric symbol: an ivory open-top pocket, formed by a thick continuous U-shaped pocket outline with a slightly tapered body and softly squared bottom corners; one substantial rounded-square lime module is being tucked diagonally into the upper-right opening. The pocket must read as a pocket holding a modular building block, with an elegant open negative-space interior. Asymmetric composition, optical balance, very few bold shapes. No handles, no eyes, no flask, no literal hardware or phone, no circuit board details, no Bluetooth rune.
A vivid saturated cobalt-blue background fills the ENTIRE square canvas edge to edge. Ivory-white pocket mark and a fresh electric-lime rounded-square block. Flat crisp vector-like shapes, extremely subtle surface refinement only, no dimensional extrusion, no texture, no complex gradient, no glow, no drop shadow. Centered mark occupying approximately 64% of the canvas width with generous safe margins. White body with a thick sturdy silhouette that remains recognizable at 40px. Beautiful negative space and precise smooth edges. Single square 1024 by 1024 asset. Full-bleed background, straight canvas corners; do not pre-round the app icon. No text, no letters, no numbers, no watermark, no extra symbols, no borders, no surrounding whitespace, no device mockup. Deliver only the single final icon.
```

工具实际输出1254×1254；随后只用 `sips -z 1024 1024` 做App资源所需尺寸导出，没有用代码重画或修改图形。

## 横版Logo

模式：参考母图生成；`transparent_background=false`；参考为同目录 `pocketlab-icon-master.png`。

```text
Use case: logo-brand. Reference image: the established Pocket Lab app icon. Create one finished horizontal BRAND LOGO LOCKUP for Pocket Lab on a solid saturated cobalt-blue background, edge to edge. Reuse the exact reference motif at the left: ivory open pocket outline with softly squared rounded bottom, horizontal top lip and a tilted lime rounded-square block emerging from its upper-right side. Preserve the motif's silhouette, colors and balance; simplify away any texture. At the right set the exact text "Pocket Lab" in a beautifully proportioned, bold, friendly geometric sans serif, ivory-white, on ONE horizontal line. Capital P and L, a real space between the words. The icon and typography should be optically balanced and share the same visual weight. Comfortable space between mark and type. Wide horizontal canvas, approximately 3:1 aspect ratio. Generous blue padding on all four sides. Crisp flat vector-like brand identity, smooth clean edges, immaculate alignment. No transparency, no shadows, no glow, no gradients, no tagline, no other text, no device mockup, no frame, no showcase layout. Output only the actual horizontal Pocket Lab logo artwork.
```
