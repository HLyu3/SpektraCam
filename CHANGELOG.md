# 更新记录 / Changelog

每个版本更新了什么。安装和下载见 [README](README.md) 与 [Releases](../../releases)。
What changed in each version. See the [README](README.en.md) and [Releases](../../releases) to install.

## 2.2.7（Build 28）· 2027-01-01

现在 iOS 17 也能装了，还修好了 iPhone XS、XR 上部分照片冲洗不出来的问题；相机的胶卷和参数面板重新做过，页面切换更顺滑。
- **iOS 17**：最低系统从 iOS 18 降到 iOS 17。胶片相机、暗房和 HDR 仍然要 iOS 18，在 iOS 17 上不会显示；音量键当快门要 iOS 17.2。iOS 17 还没有在真机上试过，遇到问题欢迎提 Issue。
- **相机面板**：挑胶卷和调参数时，快门和焦段移到取景画面里，下面整块留给面板；在面板上任何地方往下拉都能收起。
- **更顺滑**：打开相机、展开面板、进出编辑页和切换页面时，卡顿和掉帧少了很多；从编辑页返回时，照片会缩回它在底片页的位置。
- **色彩平衡**：按住一个色轮，它会原地放大，方便细调色相、强度和明度。
- 修复：iPhone XS、XS Max、XR 上，用 CineStill 800T 或打开「移除防光晕层」时，照片冲洗不出来（2.2.6 的问题）；编辑页点一下照片进不了全屏；用 A10 芯片的老 iPad 冲洗不了照片（还没有在真机上确认）。

Runs on iOS 17 now, and fixes photos that could not be developed on iPhone XS and XR; the camera's roll and settings panels are redone, and moving between pages is smoother.
- **iOS 17**: the minimum drops from iOS 18 to iOS 17. The film camera, the darkroom and HDR still need iOS 18 and are not shown on iOS 17; the volume buttons as a shutter need iOS 17.2. iOS 17 has not been tried on a real device yet, so please open an issue if something is off.
- **Camera panels**: while you pick a roll or change a setting, the shutter and the lenses move into the picture and the panel has all the room below; pull down anywhere on it to put it away.
- **Smoother**: far fewer stutters and dropped frames when the camera opens, a panel rises, or you move between pages; leaving the editor, the photo shrinks back into its place in the library.
- **Colour balance**: hold a wheel and it grows in place, for finer changes to hue, strength and lightness.
- Fixes: on iPhone XS, XS Max and XR, photos on CineStill 800T, or with Remove anti-halation layer on, could not be developed (a 2.2.6 bug); a tap on the picture in the editor did not go full screen; older iPads with an A10 chip could not develop photos (not yet confirmed on a real device).

## 2.2.6（Build 27）· 2027-01-01

这一版多了一台要自己动手的胶片相机，拍完可以在暗房里冲胶卷、印照片；引擎换成上游正式版 2.5.1，胶片增加到 41 款；拍照、编辑和图库也改了很多。
- **胶片相机**（底片页的快门按钮 › 胶片相机）：装胶卷、过片、对焦，光圈快门自己调，没有自动曝光，拍下的也不能当场删掉。一卷 12 / 24 / 36 张，第一卷只有 3 张，用来熟悉步骤。
- **暗房**（底片页右上角 ⋯）：自己冲胶卷、印照片，冲的时间不对，底片就会偏浓或偏淡；不想动手可以送冲印店，一次全做完；暂时不冲的放在胶卷架上。印好的照片和其他照片一样放在底片页。
- **引擎和胶片**：换上上游 SpektraLab 2.5.1；12 款有名的胶片不用再打开实验性功能就能用（Velvia 50、Kodachrome 25 / 200、Delta 3200、T-Max 400 等）；每款胶片和相纸都有一句特点说明。
- **拍照**：快速连按时，只在相机真能曝光时才拍，不会再过几秒才补拍；新增 3 秒 / 10 秒定时；可以把拍摄地点写进照片（默认关闭）；水平仪更准。
- **编辑**：下面的面板可以往上拉高；开着片边也能直接修复，片边会先收起，离开后自己回来；「原图」点一下就能看，不用一直按着；⋯ 里可以粘贴配方、全部还原。
- **底片页**：顶部变矮，暗房、观片台、设置收进 ⋯；查看照片时可以直接删除。
- **各家相机的 RAW**：索尼 RAW 按相机记录的镜头数据校正畸变，在相机里打的星级会带进来；索尼、尼康、宾得、三星、柯达 RAW 能读出拍摄信息；从文件或存储卡导入索尼 RAW，出缩略图快很多。
- **不丢照片**：在系统相册里隐藏或删除的照片，冲洗设置会先在「最近删除」里留 30 天，原图回来就自动恢复；自动清理的照片也先进「最近删除」。
- **导出**：「发给别人 / 上网」不带拍摄地点；拍摄地点有自己的开关。
- **检查更新**：在 设置 › 通用 里查到新版本时，可以直接打开 SideStore 或 GitHub 去更新。
- **实验性功能**：视频和更多胶片分成两个开关。视频可以先拍下来，再按胶片逐帧冲洗；这一项还没在手机上完整测过，可能不稳定。
- 修复：开闪光灯连拍 HEIF 会失败；面板上的小字在亮的取景画面上看不清；从修复直接点导出，显示的尺寸不对；第一次打开相机时，顶上的读数位置不同步；还有很多小问题。

This release adds a film camera you work by hand, with a darkroom to develop the roll and print the photos; moves to upstream's 2.5.1 engine, with 41 films; and improves shooting, editing and the library.
- **Film Camera** (the shutter button in the library › Film Camera): load the roll, wind on, focus, and set aperture and shutter yourself. There is no auto exposure, and a shot can't be deleted on the spot. Rolls of 12 / 24 / 36; the first has 3, to learn the steps.
- **Darkroom** (⋯ at the top right of the library): develop the roll and print the photos yourself; get the times wrong and the negative comes out too dense or too thin. Or send it to the lab to have it all done, or leave it on the film shelf for later. Prints join your other photos in the library.
- **Engine and films**: upstream SpektraLab 2.5.1; 12 well-known films no longer need Experimental features (Velvia 50, Kodachrome 25 / 200, Delta 3200, T-Max 400 and others); every film and paper has a line on how it looks.
- **Shooting**: when you press fast, a shot is taken only when the camera can expose at once, never seconds later; a 3 or 10 second self-timer; the place can be written into your photos (off by default); a more accurate level.
- **Editor**: the panel pulls up taller; repair works with the film edge on, which is put aside and comes back by itself; tap Original to see it, no need to hold; paste a recipe or revert everything from ⋯.
- **Library**: a slimmer header, with the darkroom, light table and settings under ⋯; delete a photo while viewing it.
- **Camera makers' RAW**: Sony files are straightened with the lens data the camera recorded, and stars given in the camera come along; Sony, Nikon, Pentax, Samsung and Kodak files show their shooting data; thumbnails of Sony files imported from Files or a card appear much faster.
- **Nothing lost**: for a photo hidden or deleted in Photos, its look is kept in Recently Deleted for 30 days and comes back with the original; photos removed by automatic cleaning go there first too.
- **Export**: Share / Web leaves the place out; the place has a switch of its own.
- **Updates**: when Check for Updates in Settings › General finds a new version, SideStore or GitHub is one tap away.
- **Experimental features**: video and more films are two switches now. A video can be recorded first and developed frame by frame afterwards; this has not been fully tested on a phone and may be unstable.
- Fixes: HEIF shots in quick succession with the flash could fail; small words on the panels were hard to read over a bright viewfinder; the size shown was wrong when exporting straight from Repair; the readouts at the top were out of step the first time the camera opened; and many smaller ones.

## 2.2.5（Build 25）· 2026-12-28

这一版换上了上游正式版 2.5.0 的胶片引擎，底片页的缩放重做，开着片边也能全尺寸导出，还修了很多问题。
- **引擎**：和上游 SpektraLab 2.5.0 同一套胶片计算，冲洗更快。
- **底片页**：缩放重做，像系统相册一样跟着手指走，一排 1 / 3 / 5 / 15 张；点开的照片从它的格子里放大出来，往下拉或捏小就回去；长按弹出的预览图，再点一下直接打开。
- **星级**：给照片打 1–5 星（查看页、长按菜单、多选栏），可以按星级筛选；挑片时可以只留几星以上的。
- **编辑**：放大照片时，屏幕上的部分按完整清晰度重新冲洗；拖滑杆时画面实时变化；局部调整、水印、修复放大后也能操作。
- **修复**（取景 › 修复）：可以自动查找灰尘和划痕，新增仿制和涂抹，取样的位置可以自己选。自动查找有时会把电线、树枝也当成划痕，不要的点掉就行。
- **日期后背**：印的是拍摄那天的日期和这张照片自己的拍摄数据（以前是导入那天）；日期的顺序、大小、亮度可以调，也可以手写。片边上印的是每款胶片真实的边字。
- **导出**：开着片边也能全尺寸导出（iPhone 17 Pro Max 上 4800 万像素，以前约 3100 万）；预计大小更准，片边和 HDR 都算进去了；导出时切出 App，回来会接着导。
- **各家相机的 RAW**：松下、奥林巴斯、富士、哈苏、宾得等 RAW 的尺寸不再认错；没有记录白平衡的 RAW（如 Mamiya ZD）又能打开了。
- **更省存储和内存**：编辑时写入存储的数据减少到几乎没有；照片多的图库占用的内存少了很多。
- 修复：没开「实验性功能」时，用隐藏胶片冲的照片一打开就变成 Portra 400；刚打开 App 就点开照片，画面可能是一张色卡；半格双拼没用上原图的裁剪和白平衡；来电、手机过热打断相机时没有提示；备份会盖掉另一个图库的备份；还有很多小问题。

This release moves to the film engine of upstream's 2.5.0, rebuilds zooming in the library, exports at full size with the film edge on, and fixes a long list of problems.
- **Engine**: the same film computation as upstream SpektraLab 2.5.0, developing faster.
- **Library**: zooming rebuilt to follow the fingers as in Photos, 1 / 3 / 5 / 15 a row; a tapped photo grows out of its tile, and goes back when pulled down or pinched small; tap the picture a long press lifts and it opens at once.
- **Stars**: rate photos 1–5 (viewer, long-press menu, selection bar) and filter by them; culling can keep only those with so many stars or more.
- **Editor**: zoomed in, the part on screen is developed at full detail; the picture follows a slider live; local adjustments, watermarks and repair work while zoomed in.
- **Repair** (Frame › Repair): finds dust and scratches by itself, and adds clone, strokes and a source of your choice. The search sometimes takes wires or twigs for scratches; tap those away.
- **Date back**: prints the day the photo was taken and its own shooting data (it was the day of import); the date's order, size and brightness can be set, or write your own. The film edge carries each film's real edge print.
- **Export**: full size with the film edge on (48 MP on an iPhone 17 Pro Max, about 31 MP before); a closer size estimate that counts the film edge and HDR; leave the app during an export and it goes on when you return.
- **Camera makers' RAW**: Panasonic, Olympus, Fujifilm, Hasselblad, Pentax and other files are no longer taken for the wrong size; files without a recorded white balance (Mamiya ZD) open again.
- **Lighter on storage and memory**: editing writes next to nothing to storage, and large libraries take far less memory.
- Fixes: with Experimental features off, a photo on a hidden film turned into Portra 400 when opened; a photo opened right after launch could show a colour chart; half-frame pairs ignored the originals' crop and white balance; no notice when a call or heat interrupted the camera; a backup could overwrite another library's; and many smaller ones.

## 2.2.4（Build 24）· 2026-12-21

这一版换上了上游最新的开发版引擎，加了一批后期工具，还有一个默认关闭的「实验性功能」开关。
- **引擎更新**：用上游 SpektraLab 最新开发版引擎（2.5.0 开发线，上游还没正式发布）。新增「颗粒柔化」（调整 › 效果），导出全尺寸时看得出来。
- **LUT**（后期 › LUT）：导入 .cube 文件，可以调强度、选输入编码。
- **后期预设**（后期 › 预设）：把光线、曲线、色彩、LUT 存成预设，套到别的照片时只换这几组。
- **修复**（取景 › 修复）：点照片上的灰尘、污点，从旁边相似的地方补上，再过胶片；修复点跟着原图，改裁剪也不会跑；复制配方不带修复。开着片边或无胶片时不能用。
- **局部调整**：新增「天空」选区；每个局部可以选作用在「底片」（曝光前，只调曝光，颗粒照常由胶片冲出来）。
- **水印**：新增「冲印：底片」，水印在曝光前印进画面，带上颗粒、光晕和胶片的颜色。
- **导出**：可以写入打印分辨率（150 / 240 / 300 / 360 ppi）；HDR 增益图改成原图一半大小，更细。
- **实验性功能**（设置 › 通用，默认关闭）：打开后相机多出「照片 · 视频」切换，可选 4K / 1080p、24–60 fps、防抖、HEVC / H.264，录像带胶卷的颜色和曝光（没有颗粒），第一次录像会要麦克风权限；并显示新引擎新加的 92 款胶片。还没做完，可能不稳定。
- **和 Mac 版对齐**：新选胶片时的默认相纸改成和 Mac 版一样（Gold 200、Ektar 100 → Supra Endura，UltraMax 400 → Ultra Endura，富士电影卷 → Kodak 2383；原来的相纸仍在推荐里）；「颗粒 1」按每款胶片自己的颗粒强度（黑白片最明显：Tri-X 更粗，Acros 更细）。
- 修复：编辑页点照片放大再收回后照片被拉扁；挑胶片时卡顿；相机的胶卷架每次打开都从收起开始；单帧 RAW 切焦段时不再闪出错位的画面。

This release moves to upstream's newest development engine, adds a set of finishing tools, and an Experimental features switch that is off by default.
- **Engine**: upstream SpektraLab's newest development engine (the 2.5.0 line, not released upstream yet). New **Grain softness** (Develop › Effects), visible at full export size.
- **LUTs** (Finish › LUT): import .cube files, with intensity and input encoding.
- **Finish presets** (Finish › Presets): save light, curves, colour and LUT as a preset; applying one changes only those groups.
- **Repair** (Frame › Repair): tap dust and specks to heal them from nearby before the film; the spots stay with the original through crops and are left out of copied recipes. Not with the film edge or No film.
- **Local adjustments**: a new **Sky** mask; any layer can act on the **negative** (before the exposure: exposure only, the film still makes the grain).
- **Watermarks**: new **Print: negative** — the mark is exposed into the picture, so it takes the grain, halation and the film's colour.
- **Export**: a print resolution tag (150 / 240 / 300 / 360 ppi); the HDR gain map at half the picture's size, finer than before.
- **Experimental features** (Settings › General, off by default): adds a Photo · Video switch to the camera (4K / 1080p, 24–60 fps, stabilisation, HEVC / H.264; video takes the roll's colours and exposure, no grain; asks for the microphone the first time) and shows the 92 films the new engine added. Unfinished and may be unstable.
- **Matched to the Mac app**: a newly picked film's default paper is the Mac's (Gold 200 and Ektar 100 on Supra Endura, UltraMax 400 on Ultra Endura, Fuji cine films on Kodak 2383; the old paper stays among the recommended); Grain 1 is each film's own grain strength (most visible on B&W: Tri-X coarser, Acros finer).
- Fixes: the picture squeezed after tapping to enlarge it in the editor; the film picker stuttering; the camera's roll shelf now starts closed on each visit; single-frame RAW no longer flashes a misplaced frame when changing stops.

## 2.2.3（Build 22）· 2026-12-11

这一版是全面检查后的修复，重点是不丢照片、不闪退。
- **底片清理**：按「导出到“照片”的日期」算保留期（以前按拍摄日期算，导出一张旧照片后，回到 App 时底片可能马上被删掉）；导出后又改过配方的照片不再清理。
- **编辑不再丢失**：编辑中切到别的 App 时先保存当前配方，系统在后台关掉 App 也不会丢；关编辑器前最后一下改动也会记进「编辑历史」。
- **图库文件更安全**：图库、最近删除、配方库的文件读不出来时先另存一份，不再被空列表覆盖；缩略图丢了的照片用占位图显示，不再从图库消失。
- **拍照**：相机被打断（来电、切出 App）时按快门不再闪退；不装胶卷拍照、存不进“照片”时，照片留在底片里，不再丢掉；连拍或删过照片后编号不再重复。
- **备份**：在“文件”里删掉或清空备份文件夹后，下次备份会把缺的文件补回来。
- **双拼、多重曝光**：重新编辑后，它的虚拟副本一起更新；编号不再重复。
- 其他：已在「最近删除」的照片不会重复导入或重复关联；损坏的图片导入时直接提示，不再留下打不开的格子；带点的照片名导出时不再被截断；分享进来的照片保留原文件名；删掉装在相机里的配方后，相机换回它的胶卷；大小统一按“照片”的算法显示。
- **拍摄页按系统相机重做**：顶栏改回闪光灯、格式、快门和 ISO 读数（背后是实时直方图）、张数、⋯；每个焦段可以拖动或双指捏合放大到它自身的 5 倍（1× 到 5×、2× 到 10×……），拖动时不换镜头、不卡顿，点焦段才换镜头；变焦时出现系统相机那样的刻度轮盘；单帧 RAW 也能变焦（拍下来按倍数裁切）；「调节」和胶卷架从底部升起，快门和焦段一起上移；手动快门、ISO、色温换镜头后保留；前后镜头翻转有动画；胶片 / 实景预览切换在快门左边。
- 安装说明：LocalDevVPN 已从 App Store 下架，README 加了下载不到它时的备用方式（WireGuard + SideStore 的 EMProxy）；已经装了 LocalDevVPN 的照常使用。

This release fixes what a full review found, above all lost photos and crashes.
- **Negatives cleanup** counts the keep period from the export to Photos (it counted from the shot, so exporting an old photo could delete its negative on your return); a photo whose look changed since its export is kept.
- **Edits are not lost**: the open photo's look is saved when you switch apps, so iOS ending the app in the background loses nothing; the last change before closing the editor reaches Edit History.
- **Safer library files**: an unreadable library, trash or recipe file is kept aside instead of being overwritten by an empty list; a photo whose thumbnail is missing shows a placeholder instead of vanishing.
- **Camera**: no crash when shooting while the camera is interrupted (a call, leaving the app); a no-film shot that Photos refuses is kept in Negatives; numbers no longer repeat after bursts or deletes.
- **Backup** recopies files missing from a backup folder emptied or deleted in Files.
- **Pairs and double exposures**: re-editing one updates its virtual copies; numbers no longer repeat.
- Also: photos in Recently Deleted are not imported or linked twice; damaged pictures are refused at import instead of leaving a tile that never opens; names with dots stay whole in export names; shared photos keep their file names; deleting the recipe loaded in the camera puts its film back; sizes are shown as Photos counts them.
- **Camera redone like the system Camera**: the top bar is back (flash, format, shutter and ISO over a live histogram, the frame number, ⋯); each focal stop zooms by drag or pinch to 5× itself (1× to 5×, 2× to 10× …) without changing lenses or stalling, tapping a stop changes lens; a Camera-style zoom dial while zooming; single-frame RAW zooms too (the shot is cropped to it); Adjust and the roll shelf rise from the bottom with the shutter and stops moving up; manual shutter, ISO and white balance stay across lens changes; the front / back flip is animated; the film / real preview switch sits left of the shutter.
- Install guide: LocalDevVPN left the App Store; the README adds a fallback for those who can't get it (WireGuard with SideStore's EMProxy). If you already have LocalDevVPN, keep using it.

## 2.2.2（Build 21）· 2026-12-10

- 局部调整：新增**画笔**（画 / 擦、大小、软硬、流量、撤销一笔）和**亮度范围**；一个局部的选区可以**相加、相减、取交集**（最多 4 部分）。比如「亮度 ∩ 渐变」就是天空选区。
- 导出：预估大小更准；导出页、导出后的提示和设置里的大小都按“照片”/“文件”的算法（1 MB = 1,000,000 字节）显示。
- 引擎更新到 SpektraLab 2.4.3：Portra 400 印在 Portra Endura 上暗部不再发灰。
- 全部代码重写。

- Local adjustments: a **brush** (paint / erase, size, hardness, flow, undo stroke) and a **luminance range**; a selection's parts combine by **add, subtract and intersect** (up to 4). Luminance ∩ gradient makes a sky selection.
- Export: closer size estimates; sizes everywhere are counted as Photos and Files count them (1 MB = 1,000,000 bytes).
- Engine updated to SpektraLab 2.4.3: Portra 400 printed on Portra Endura keeps its shadows.
- All code rewritten.

## 2.2.1（Build 20）· 2026-12-08

**拍照 / Camera**
- 拍照页按系统相机重做：取景框位置和大小固定，胶卷架和手动参数（曝光补偿、快门、ISO、色温）从取景框底部升起，再点一次收起。
- 焦段按钮直接浮在画面上，选中的焦段滑到中间。
- iPad 和合上的折叠屏：取景画面铺满屏幕，按钮直接画在画面上；展开的折叠屏横拿时，取景框居中，设置和快门在两侧。
- 宽屏（iPad、展开的折叠屏）上，取景画面跟着屏幕旋转；胶卷、相纸、格式等菜单从按钮旁弹出，不再从屏幕底部升起。
- The camera page is redone like the system Camera: the viewfinder never moves; the roll shelf and the manual dials (exposure, shutter, ISO, white balance) rise inside it and tap again to put them away.
- Focal-length stops float on the picture; the chosen one slides to the middle.
- iPad and folded foldables: full-screen viewfinder with controls drawn on the picture; an open foldable held sideways gets a centred viewfinder with settings and shutter at the sides.
- On wide screens the preview turns with the screen, and roll / paper / format menus pop over beside their buttons.

**界面 / Interface**
- 所有页面改为纯黑背景；浮动按钮用 Liquid Glass（iOS 26 起）。
- 查看照片时底部有缩略图条，点一下直接跳到那张。
- 编辑页的「导出」、裁切页在宽屏上放到画面旁边。
- Pure black pages; floating controls use Liquid Glass (iOS 26 and later).
- A filmstrip at the bottom of the photo viewer: tap to jump to a photo.
- On wide screens, Export and the crop tools sit beside the picture.

## 2.2.0（Build 19）· 2026-12-07

**底片 / Library**
- **最近删除**：删掉的照片先进「最近删除」，30 天内可以恢复，到期自动清除。
- **虚拟副本**：长按照片 → 建立副本，同一张原片可以有几种不同的冲洗，不多占原片的空间。
- **导出原片**：长按照片或在查看页 ⋯ 里，把没动过的原始文件（包括 RAW）分享出去。
- **选择性粘贴**：复制配方后，可以只粘贴其中几部分（胶片、曝光、白平衡、曲线、效果、后期等），默认不带片边和水印。
- **Recently Deleted**: deleted photos wait 30 days and can be restored.
- **Virtual copies**: long-press → Make a copy to keep several developments of one original without duplicating the file.
- **Export original**: share the untouched original file (RAW included) from the long-press menu or the viewer's ⋯.
- **Paste only some parts** of a copied recipe (film, exposure, white balance, curves, effects, finish…); film edge and watermark are left out by default.

**编辑 / Editor**
- **编辑历史**（⋯ → 编辑历史）：每一步都记下来，点任意一步就回到那里；后面的步骤先变灰保留，做新修改时才被替换，和 Photoshop 的历史记录一样。
- 水印拖到画面中线附近会吸附，并显示参考线。
- 双拼可以上下排列，每一格可以单独调冷暖和色调。
- **Edit history** (⋯ → Edit History): every step is kept; tap one to go back there. Later steps grey out and stay until a new edit replaces them, as in Photoshop.
- Watermarks snap to the picture's centre lines, with guides.
- Half-frame pairs can be stacked vertically, and each frame has its own warmth and tint.

**iPad 与宽屏 / iPad and wide windows**
- 可以装在 iPad 上了。窗口变宽时：编辑工具放到画面右侧，相机横向排布，设置分成几个分类页。
- Installs on iPad. On a wide window the editor's tools sit beside the picture, the camera lays out in landscape, and Settings is split into category pages.

**其他 / Other**
- 文字跟随系统字号，读屏标签更完整，按钮点按区域更大；打开「减弱动态效果」时页面改为淡入淡出。
- 苹果系统打不开的 RAW 生成缩略图和预览更快（半尺寸解码）。
- Text follows the system text size, VoiceOver labels are more complete, and buttons have larger tap areas; with Reduce Motion pages cross-fade.
- Faster thumbnails and previews for RAWs that iOS can't read (half-size decode).

## 2.1.10（Build 18）· 2026-12-03

**相机 / Camera**
- **胶片预览更准**：取景器以前把胶片效果叠在 iPhone 已经调浓的视频画面上，看起来比成片浓、亮。现在先去掉 iPhone 额外加的饱和度和对比，再按冲洗时的测光（保高光、均衡等）实时调整亮度，取景器和成片的颜色、明暗基本一致。
- **Truer film preview**: the viewfinder used to lay the film over iPhone's already-punchy video, so it looked richer and brighter than the print. It now removes iPhone's extra saturation and contrast first and meters live the way the develop will (Protect Highlights, Balanced …), so the viewfinder and the print agree in colour and brightness.

**编辑 / Editor**
- 从查看页点「编辑」打开更快（大约快一倍），打开时不再先闪一下旧的冲洗图，也修好了偶尔显示成上一张照片的问题。
- Opening a photo in the editor is about twice as fast, no longer flashes the old develop first, and no longer sometimes shows the previous photo.

**底片 / Library**
- 查看页点导出后，页面上会显示「正在导出…」和「已存到“照片”」（以前提示在下面的底片墙上，被挡住了）；后台正在自动冲洗时，导出会等它完成再开始。
- 删除从相册导入的照片时，新增「同时删除导出的成片，保留原片」，相册里的原图不会被一起删掉。
- Exporting from the viewer now shows "Exporting…" and "Saved to Photos" right there (the messages used to sit under it on the library); an export waits for a running develop instead of doing nothing.
- Deleting a photo imported from Photos can now remove only its exported print and keep the original.

**RAW 导入 / RAW import**
- 苹果系统打不开的相机 RAW 改用 Mac 版 SpektraLab 2.4.2 的解码方式：按相机记录的有效画面裁边，亮度和 Mac 版一致；没有白平衡记录的文件按日光白平衡冲洗。iPhone RAW 照旧走系统解码。
- Camera RAWs that iOS can't read now decode the way SpektraLab 2.4.2 on the Mac does: cropped to the camera's own picture area, with the Mac's brightness; files without a recorded white balance develop at daylight. iPhone RAWs still use Apple's decoder.

## 2.1.9（Build 17）· 2026-11-28

**编辑 / Editor**
- **局部调整**：后期 › 局部，最多 4 个遮罩，每个有自己的曝光、对比度、高光、阴影、色温、色调、饱和度。遮罩可以是渐变、径向，也可以用**主体**、**人物**自动识别（打开「反向」就只调背景）。识别出的范围会用红色短暂标出，点「显示范围」再看一次。
- **Local adjustments**: Finish › Local, up to 4 masks each with its own exposure, contrast, highlights, shadows, temperature, tint and saturation. Linear, radial, or found automatically: **Subject** and **People** (Invert adjusts the background). The found area flashes red; Show Area shows it again.

**底片 / Library**
- **多重曝光**：选两张照片 › 多重曝光。两张按光线相加（和胶片上两次曝光一样），可调比例和各自曝光；上层可以拖动、缩放、旋转、翻转，预览就是最终效果。生成一张新照片，之后长按还能再编辑。
- **照片信息**：长按照片或在查看页点 ⓘ，看拍摄参数、冲洗设置、位置和导出记录。
- **自动备份**：设置 › 备份，选一个文件夹（比如 iCloud 云盘），App 进入后台时自动增量备份底片库；可以从备份恢复。
- **新照片默认胶片**：设置里可以选新照片用无胶片、上次用的、某款胶片加相纸，或一个配方。
- **Double exposure**: pick two photos › Double Exposure. They add as light, like two exposures on one frame; set the balance and each one's exposure; move, zoom, turn or flip the top one — the preview is the result. Saved as a new photo, editable again with a long press.
- **Photo info**: long-press a photo or tap ⓘ in the viewer for capture details, develop settings, place and exports.
- **Auto backup**: Settings › Backup, pick a folder (iCloud Drive, say); the library is mirrored incrementally whenever the app goes to the background, and can be restored.
- **Default look for new photos**: No Film, the last one used, a film with its paper, or a saved recipe.

**导出 / Export**
- 导出尺寸可选：原尺寸、1200 万像素，或指定长边 / 短边像素。
- 自定义文件名：原文件名、胶片、相纸、日期自由组合，实时显示导出后的名字。
- 预计大小更准（以前加了局部调整后会估大很多）。
- Pick the export size: full, 12 MP, or a long / short edge in pixels.
- Name files your way: original name, film, paper and date in any order, the result shown live.
- A closer size estimate (it used to read far too high with local adjustments).

**观片台 / Light Table**
- 导出新增三种样式：只要照片、带毫米尺子的**版面**、带标题和胶片名的**海报**。
- Three more export styles: photos only, a **sheet** with a millimetre ruler, and a **poster** with a title and the films' names.

**相机 / Camera**
- 焦段按机型显示：两倍档只出现在传感器能原生裁切的镜头上（12 MP 长焦不再有数码放大的 2× 档）；iPhone 15 / 16 / 17 标准版、16e、Air 的主摄正确标为 26 mm。
- Focal lengths per model: the 2× stop only where the sensor crops natively (no digital 2× on a 12 MP telephoto); the main camera of the iPhone 15 / 16 / 17, 16e and Air is labelled 26 mm.

**更新提醒 / Update reminder**
- 有新版本时，底片页顶部会出现提示，可以直接去 SideStore 更新或到 GitHub 下载，也可以跳过这个版本。App 每 12 小时最多读一次公开的软件源文件，不发送任何个人信息；设置 › 关于里可以关掉，或手动「检查更新」。
- When a new version is out, a banner at the top of the library offers SideStore or the GitHub download, or skipping that version. The app reads the public source file at most every 12 hours and sends nothing about you; turn it off or check by hand in Settings › About.

## 2.1.8（Build 16）· 2026-11-27

**编辑 / Editor**
- **透视校正**：裁剪页「拉直」下面多了「垂直透视」「水平透视」，仰拍建筑往上收的竖线可以拉直，侧拍的墙可以摆正；裁剪框自动收到不露空白的范围。
- **自动**：裁剪页的「自动」在画面里找直的边线，一键算出拉直角度和两个透视值，之后还能手动微调。画面没有直线时会提示，不做改动。
- **水印直接在照片上操作**：打开「水印」工具后，可以在照片上拖动、双指缩放、转动水印。
- **无胶片时只留用得上的工具**：选「无胶片」后，只留裁剪、胶片选择和后期，镜头、曝光、相纸暂时藏起来。
- 反转片不再显示相纸选项（反转片直接扫描）。
- **Perspective correction**: Vertical and Horizontal sliders under Straighten in the crop page — converging verticals of a building made upright, a wall seen from the side squared; the crop box stays on the picture.
- **Auto**: finds the picture's straight lines and sets the straighten and both perspective values in one tap; still adjustable by hand. With no straight lines it says so and changes nothing.
- **Watermarks on the photo**: with the Watermark tool open, drag, pinch and turn each mark right on the picture.
- **No Film shows only what applies**: crop, the film picker and the finish tools; Lens, Exposure and Paper step aside.
- Slides no longer offer a paper (they are scanned).

**双拼 / Half-frame pairs**
- 长按双拼可以「编辑双拼」：重新调两张的位置、缩放、曝光或互换，更新后替换原来那张，配方和裁剪保留。
- 片边新增「半格双拼」：两张 18×24 的半格印在同一条 135 胶片上。
- Long-press a pair for **Edit Pair**: re-place, re-zoom, re-expose or swap the two halves; the update replaces that photo and keeps its look and crop.
- A **Half-frame Pair** film edge prints both halves on one 135 strip.

**观片台 / Light Table**
- ⋯ 菜单里的「导出观片台…」把整张灯箱存成一张 4096 像素的图片，可以存进「照片」或分享。
- **Export Light Table…** in the ⋯ menu saves the whole light box as one 4096 px picture to Photos or to share.

**其他 / Other**
- 导出完成后弹出提示（以前导出窗口直接消失，像闪退）。
- 开着片边时导出更大：4800 万像素的照片从约 2300 万提高到约 3100 万（实测内存后放宽）。
- 相机和相册的权限说明有了英文。
- 编辑页按住「原图」能显示系统读不出的 RAW。
- An export-done notice (the export window used to just vanish, like a crash).
- Larger film-edge exports: a 48 MP photo now exports at about 31 MP instead of about 23 MP (the limit measured on the phone).
- Camera and Photos permission prompts in English.
- Holding Original now shows RAWs the system can't develop.

## 2.1.7（Build 15）· 2026-11-18

- 中英双语：整个 App 跟着手机语言显示中文或英文。
- Chinese and English: the whole app follows your iPhone's language.

## 2.1.6（Build 14）· 2026-11-18

- 前置相机用方形传感器（ProRAW、横竖拍、0.6×）；片边照片能导出；反转片直接扫描；胶片按类型排。
- Front camera on its square sensor (ProRAW, portrait / landscape, 0.6×); film-edge exports fixed; slides scanned; films grouped by type.

## 2.1.5（Build 13）· 2026-11-17

- 颜色和 Mac 版一致；拍完后台冲洗；进编辑更快；去掉底部导航栏。
- Colour matches the Mac app; shots develop in the background; faster editor; no tab bar.

## 2.1.4（Build 12）· 2026-11-17

- 照片查看器和双张对比；批量导出和导出预设；相机打开更快（光圈动画），按钮加大，窄屏手机布局；观片台长按 8× 放大镜、绘制的放大镜、更清晰的胶片。
- Photo viewer and side-by-side compare; batch export with presets; faster camera opening with an aperture animation, larger controls, a narrow-phone layout; an 8× loupe on a hold on the light table, a drawn loupe and sharper films.

## 2.1.3（Build 11）· 2026-11-17

- 最低系统 iOS 18；引擎资源换成 2.4.1 的（2.1.1 和 2.1.2 打包了 2.4.0 的，Portra NC/VC 印出来偏青）；默认拍 RAW，并说明 HEIF 的缺点；拍完自动冲洗默认关闭。
- iOS 18 and later; the engine 2.4.1 resources (2.1.1 and 2.1.2 packed 2.4.0's, so Portra NC/VC printed cyan); RAW by default, with HEIF's drawbacks spelled out; auto-develop off by default.

## 2.1.2（Build 10）· 2026-11-17

- 点按对焦（和系统相机一样的对焦框）；内置「Portra 400 · Professional Portra」组合；白平衡吸管；胶片对比网格。
- Tap to focus with a Camera-like focus box; a built-in Portra 400 combination; the white-balance eyedropper; the film grid.

## 2.1.1（Build 9）· 2026-11-17

- 引擎 2.4.1（Portra NC/VC、漏光边缘烧灼、电影画幅）；裁切页可拖动缩放、旋转翻转；色轮、通道混合、水印、直方图；拍摄格式说明；粘贴配方更方便。
- Engine 2.4.1 (Portra NC/VC, light-leak edge burn, cine gauges); a crop page with pan / zoom and rotate / flip; colour wheels, channel mixer, watermarks, histogram; capture formats explained; easier recipe paste.

## 2.1.0（Build 8）· 2026-11-16

- 相纸跟着胶片走（推荐相纸、保存组合）；Display P3 预览；曝光和系统相机一样；支持各家相机的 RAW；从“照片”分享导入；无胶片照片；幻灯 HDR。
- 观片台：按冲印尺寸摆放、双指缩放选中的胶片、胶片托盘、长按沉浸式放大镜、放大时按需冲洗 2048 px；相机：倍数或焦距标签、横拿时按钮转正、显示相纸名；图库：挑片按钮。
- Papers follow the film (recommended paper, saved combinations); Display P3 preview; exposure like the system Camera; RAW from every maker; import from the Photos share sheet; no-film photos; slide HDR.
- Light table: films at print size, pinch the chosen film, a film tray, an immersive loupe on long press, 2048 px develops on demand; camera: zoom-factor or focal-length labels, controls turn upright sideways, the paper's name; library: a cull button.

## 2.0.0 · 2026-11-16

- 第一个版本，名字是 Spektra Cam，用 SpektraLab 2.4.0 引擎。暗房风格界面；图库（筛选、按天分组、双指缩放、直接冲洗系统相册、从文件夹 / 存储卡 / 其他 App 导入、挑片、配方）；编辑按光路排序（裁切、撤销、解码曲线、黑白胶片、漏光、柔光镜、镜头特性、后期、HDR 增益图导出、半格双拼）；相机（ProRAW / RAW / HEIF、13–200 mm、实时胶片取景、手动控制、自动冲洗）；观片台（EDR 背光、放大镜、幻灯）。
- The first release, named Spektra Cam, on the SpektraLab 2.4.0 engine. A darkroom look; the library (filters, day sections, pinch zoom, Photos in place, folder / card / other-app import, culling, recipes); the editor in the light's order (crop, undo, decode curve, black-and-white films, light leaks, diffusion, lens character, finishing, HDR with gain maps, half-frame pairs); the camera (ProRAW / RAW / HEIF, 13–200 mm, live film viewfinder, manual controls, auto develop); the light table (EDR backlight, loupe, slide show).
