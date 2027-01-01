<p align="center"><img src="docs/icon.png" width="128" alt="Spektra Cam 图标"></p>

<h1 align="center">Spektra Cam</h1>

<p align="center">在 iPhone 上拍照，用 SpektraLab 的胶片物理引擎冲洗。</p>

<p align="center"><b>简体中文</b> · <a href="README.en.md">English</a></p>

<p align="center"><b>当前版本：</b>2.2.7（Build 28） · <b>系统要求：</b>iOS 17+</p>

<p align="center"><img src="https://img.shields.io/badge/iOS-17%2B-1f6feb?style=flat-square" alt="iOS 17+"> <img src="https://img.shields.io/badge/UI-SwiftUI-f05138?style=flat-square" alt="UI SwiftUI"> <img src="https://img.shields.io/badge/%E5%BC%95%E6%93%8E-SpektraLab%202.5.1-8e44ad?style=flat-square" alt="引擎 SpektraLab 2.5.1"> <img src="https://img.shields.io/badge/Version-2.2.7-555555?style=flat-square" alt="Version 2.2.7"> <img src="https://img.shields.io/badge/%E8%AE%B8%E5%8F%AF-GPL--3.0-2e7d32?style=flat-square" alt="许可 GPL-3.0"></p>

<p align="center"><a href="../../releases/latest">下载最新版</a> · <a href="#支持的设备">支持的设备</a> · <a href="#安装步骤">安装教程</a> · <a href="#5-添加-spektra-cam-软件源">软件源</a> · <a href="#从源码编译">从源码编译</a></p>


如果这个项目帮到了你，欢迎点一个 **Star**；发现问题或有改进建议，欢迎提交 [Issue](../../issues)。

## 当前进展

- 当前版本 **2.2.7（Build 28）**，以 GitHub Release 中的未签名 IPA 分发，用 SideStore 等自签方式安装；也可以添加[软件源](#5-添加-spektra-cam-软件源)，以后在 SideStore 里直接更新。
- 每个版本更新了什么，见 [更新记录](CHANGELOG.md)。
- 胶片引擎是上游 SpektraLab **2.5.1**（正式版，提交 `a65c0ad`）。2.4.3 时逐张对比过，同一张 RAW 在 Mac 版和 Spektra Cam 里冲出来的颜色一致；2.5.1 还没有重新和 Mac 版逐张对比，只在 Mac 上和上一版引擎对比过：同样的照片用 41 款胶片、各种相纸和效果冲出来，看不出差别。
- 已完成：相机、胶片相机与暗房、按光路排的暗房编辑、41 款胶片与 7 种相纸、片边与日期、局部调整、修复、HDR、图库与星级、观片台、配方库、批量导出，中英双语界面。每一项见[主要功能](#主要功能)。
- 已在 iPhone 17 Pro Max（iOS 27）和 iPhone 14 Pro（iOS 26.5）上实测；其他机型能装，但镜头焦段、拍摄尺寸、导出大小和 HDR 亮度没有验证过。

## 界面预览

| 底片 | 查看与星级 | 拍摄 |
|:---:|:---:|:---:|
| <img src="docs/screenshots/library.png" width="240"> | <img src="docs/screenshots/viewer.png" width="240"> | <img src="docs/screenshots/camera.png" width="240"> |
| **编辑** | **胶片对比** | **片边与日期** |
| <img src="docs/screenshots/editor.png" width="240"> | <img src="docs/screenshots/films.png" width="240"> | <img src="docs/screenshots/edge.png" width="240"> |
| **后期** | **观片台** | **导出** |
| <img src="docs/screenshots/finish.png" width="240"> | <img src="docs/screenshots/lighttable.png" width="240"> | <img src="docs/screenshots/export.png" width="240"> |

截图是 2.2.5 在 iPhone 17 Pro Max 上的界面（2026-12-28；拍摄页在真机上截，其余在模拟器里截）。拍摄页取景框里的画面用一张照片代替，快门和 ISO 读数是示意。

## 主要功能

### 拍摄

- **格式**：ProRAW、单帧 RAW（不做多帧合成与降噪）、HEIF。
- **取景器**：实时显示胶卷冲出来的颜色和曝光，也可以切回实景。
- **焦段**：按手机实际的镜头列出，iPhone 17 Pro Max 上是 0.5× / 1× / 2× / 4× / 8×（13–200 mm）；每个焦段都能拖动或双指捏合，放大到它自己的 5 倍。
- **手动控制**：快门、ISO、曝光补偿、色温；点按对焦、上下拖动调曝光、长按锁定；水平仪、网格、直方图；3 秒 / 10 秒定时拍摄；可以把拍摄地点写进照片（默认关闭）；音量键和相机控制键当快门。
- **胶卷**：装一卷胶片、一个配方，或「无胶卷」（原始文件直接进「照片」）；相纸跟着胶卷走，你选过的推荐相纸会记住；拍完在后台冲洗，不挡操作。
- **前置相机**：iPhone 17 的方形前置传感器，不转手机也能竖拍或横拍，0.6× 和 1× 两档，支持 ProRAW。

### 胶片相机与暗房

- **胶片相机**：一台三维的胶片相机，装胶卷、过片、对焦、倒片都用手指操作；光圈和快门自己按测光表调，没有自动曝光。一卷 12 / 24 / 36 张，拍下的不能当场删掉。
- **冲胶卷、印照片**：在暗房里把胶卷装进显影罐、倒药水、翻转，再放大到相纸上显影；冲的时间会影响底片的浓淡。也可以送冲印店，一次全做完。
- **胶卷架**：拍完先放着，想冲的时候再冲。印好的照片和其他照片一样放在底片页，可以继续编辑。

### 胶片与相纸

- **41 款胶片，7 种相纸和 2 种电影拷贝片**（Kodak 2383 / 2393）：胶片有彩色负片、反转片、电影负片、黑白负片，按类型或品牌排列，每款带一句特点说明；黑白胶片配 Multigrade 相纸 00–5 号，反转片直接扫描。
- **胶片对比**：同一张照片用所有胶片各冲一遍，一页看完再选。
- **片边**：印每款胶片真实的边字和齿孔，文字可以自己改；画幅从 135、120 到电影画幅（Super 8 / 16、35 mm、65 mm、IMAX）。
- **日期后背**：印拍摄那天的日期，顺序、大小、亮度可调，也可以手写。
- **效果**：颗粒、光晕、漏光与边缘烧灼、柔光镜、镜头风格（漩涡、Petzval、老镜头、玩具镜头）、去防光晕层。

### 编辑

- **按光路排的工具**：取景 · 镜头 · 曝光 · 胶片 · 相纸 · 后期；选「无胶片」时只留用得上的。拖滑杆时画面实时变化，放大后屏幕上的部分按完整清晰度冲洗。
- **取景**：裁剪、拉直、旋转、翻转；垂直、水平透视校正，「自动」按画面里的直线一键扶正。
- **修复**：自动查找灰尘和划痕，也可以点、涂抹或仿制，取样位置自己选。
- **曝光**：测光方式、白平衡吸管、解码曲线。
- **后期**：光线、色彩、HSL、曲线、四个色轮的色彩平衡（按住色轮可以放大细调）、通道混合；LUT（导入 .cube）和后期预设；水印（直接在照片上拖动、缩放、旋转）。
- **局部调整**：渐变、径向、画笔、亮度范围，以及自动识别的主体、人物、天空；选区可以相加、相减、取交集；也可以作用在底片上，曝光前生效。
- **HDR**：在 HDR 屏幕上亮过白色，导出附增益图。
- **不怕改错**：全局撤销 / 重做，每张照片都有编辑历史，也能一步全部还原，点一下或按住看原图；原图从不改动。

### 底片（图库）

- **来源**：直接冲洗系统相册里的照片（不复制），或从文件、存储卡整个 DCIM 文件夹导入，也可以从「照片」分享过来；支持各家相机的 RAW，索尼 RAW 会按相机记录的镜头数据校正畸变。
- **浏览**：像系统相册一样双指缩放（一排 1 / 3 / 5 / 15 张）；1–5 星、收藏、筛选与排序；两张并排对比；照片信息页。
- **配方**：存成自己的配方库；复制粘贴时可以只选几项；批量套用；新照片默认用哪款胶片可以设；一张照片可以做多个虚拟副本，各调各的。
- **半格双拼与多重曝光**：两张拼在同一条 135 胶片上，或按光线相加成一张；做好后都能再编辑。
- **整理**：挑片、批量导出、最近删除（保留 30 天）、导出原片；自动备份到你选的文件夹（如 iCloud 云盘）。

### 观片台

- 照片按底片的真实毫米尺寸摆在灯箱上，有 EDR 背光、开关灯、放大镜（按住凑近 8×）和全屏幻灯。
- 整张观片台可以导出成一张图，也可以导出带尺子的版面或海报。

### 导出

- JPEG / 10 位 HEIF / 16 位 TIFF / PNG，sRGB / Display P3 / Adobe RGB / ProPhoto，三组推荐设置。
- 可选尺寸（像素数、长边或短边）、打印分辨率和自定义文件名；导出前显示预计大小。
- 4800 万像素可以全尺寸导出，开着片边也一样；内存不够的机型会自动缩小。

### 实验性功能（默认关闭）

- 在 设置 › 通用 打开：带胶片颜色的录像（4K / 1080p，没有颗粒），以及另外 80 款胶片。还没做完，可能不稳定。

## 支持的设备

Spektra Cam 需要 **iOS 17 或更高版本**（iPad 为 iPadOS 17 或更高）。能升级到 iOS 17 的设备都能安装：

| 设备 | 支持的机型 | 说明 |
|---|---|---|
| iPhone | iPhone XS、XS Max、XR 及以后，iPhone SE（第 2 代）及以后 | 主力平台，界面按 iPhone 竖屏设计 |
| 折叠屏 iPhone | 合上和展开都支持 | 合上时全屏取景，按钮浮在画面上；展开后可以横竖旋转，编辑页的工具移到画面旁边 |
| iPad | 能装 iPadOS 17 的 iPad、iPad mini、iPad Air、iPad Pro | 全屏取景，横竖都能用；分屏、台前调度时按窗口大小自动排版 |

不同机型能用的功能不一样，App 会按手机实际的硬件自动调整：

- **拍摄格式**：有 ProRAW 的机型（iPhone 12 Pro 及以后的 Pro 机型）默认拍 ProRAW；没有 ProRAW 的机型默认用单帧 RAW；iPad 没有 ProRAW，会自动换成设备支持的格式。HEIF 所有机型都能拍。
- **镜头与像素**：焦段按手机实际有的镜头列出（超广角、主摄、长焦，以及主摄的 2× 裁切）；4800 万像素只在主摄是 4800 万像素的机型上出现。
- **前置相机**：iPhone 17 系列的方形前置传感器可以不转手机就横拍或竖拍；其他机型是普通前置相机。
- **快门键**：音量键在所有机型上都能当快门；有相机控制键的机型（iPhone 16 及以后）也能用它拍照。
- **HDR**：编辑和导出都能用；只有支持 HDR 显示的屏幕才能看到亮过白色的效果。
- **导出尺寸**：按设备当时的可用内存自动限制，内存较小的老机型导出的最大尺寸会小一些。
- **界面**：iOS 26 及以后用 Liquid Glass 玻璃质感；更早的系统用磨砂背景。
- **iOS 17 上没有的功能**：胶片相机与暗房、HDR 编辑和导出（都要 iOS 18）；音量键当快门要 iOS 17.2。其余功能相同。

实测过的设备：iPhone 17 Pro Max（iOS 27）、iPhone 14 Pro（iOS 26.5）。iOS 17 和 18 还没有在真机上跑过。iPad 和折叠屏的布局只在模拟器里检查过，还没有真机实拍；其他机型能装，但焦段、拍摄尺寸、导出大小和 HDR 亮度没有逐一验证。用的机型有问题，欢迎提交 [Issue](../../issues)，写上机型和系统版本。

## 实现原理

Spektra Cam 不是滤镜 App。每张照片都交给 SpektraLab 引擎（C++ / Metal，跑在 iPhone 的 GPU 上）从头冲洗一遍：

1. **解码**：RAW 用 Core Image 解成场景线性的 ProPhoto 数据，解码参数和 Mac 版完全一样；Core Image 读不了的 RAW 改用 LibRaw。
2. **胶片曝光**：按胶片的光谱感光度把场景光换成三层乳剂的曝光，再按特性曲线显影出染料密度；颗粒、光晕、成色剂的层间抑制都在这一步按物理尺寸（微米）算。
3. **印放**：放大机的光穿过底片照到相纸上，相纸再显影一次，得到最终的颜色和影调；反转片跳过这一步，直接扫描。
4. **后期**：亮度、色彩、曲线等调整（Layer 2）在冲洗好的成片上用 GPU 再算一遍，调这些不用重新冲洗。

胶片和相纸的特性数据来自 [spektrafilm](https://github.com/andreavolpato/spektrafilm) 的实测描述档。

## 与 Mac 版 SpektraLab 的区别

| | Spektra Cam | SpektraLab（Mac） |
|---|---|---|
| 设备 | iPhone | Mac |
| 冲洗引擎 | 同一个引擎（上游 2.5.1） | 原版 |
| 拍摄 | 内置胶片相机，取景器实时显示胶片色彩 | 只冲洗已有照片 |
| 观片台 | 有，带 EDR 背光和放大镜 | 有 |
| 片边全尺寸导出 | 全尺寸（内存小的机型会自动缩小） | 全尺寸 |
| 发布方式 | 非官方，GitHub 发布，需要自签安装 | 官方 |

### 怎么选

- 用 iPhone 拍照、想直接出胶片效果的，用 Spektra Cam。
- 在电脑上批量处理大量照片的，用 Mac 版。
- 两边冲洗结果一致，可以在 iPhone 上先拍先看，回到电脑再精修。

## 优点与已知限制

Spektra Cam 的主要优点：

- 和 Mac 版同一个物理引擎，不是 LUT，换胶片、换相纸、调曝光的反应和真胶片一致。
- 相机、编辑、观片台都在手机上完成，不需要电脑。
- 照片、配方和缩略图都留在 iPhone 本地，不上传；联网只用来检查更新（读一个公开的版本文件，不发送任何个人信息，可以在设置里关掉）。
- 可以直接冲洗系统相册里的照片，不复制原图，不改动原图。

当前限制：

- 最低系统 iOS 17.0，其中胶片相机、暗房和 HDR 要 iOS 18；iPad 和折叠屏的布局还没在真机上测过，详见[支持的设备](#支持的设备)。
- 录像还是默认关闭的实验性功能（设置 › 通用），没有做完。
- 不支持 Sigma Foveon（X3F）和 GoPro GPR 两种 RAW，导入时会提示。
- 从分享菜单传来的照片要等打开 App 时才导入（分享扩展不能直接打开 App）。
- 不能用相机控制键在锁屏直接启动（需要一个 SideStore 签不了的锁屏扩展；代码保留，以后再上）。
- SideStore 免费签名受 Apple 的七天刷新、App 数量和 App ID 数量限制；Spektra Cam 占 2 个 App ID（主程序 + 分享扩展）。

## 安装前准备

下面是免费路线：**iLoader + SideStore（正式版）+ LocalDevVPN + Spektra Cam**。

你需要：

- 一台运行 iOS 17 或更高版本的 iPhone，并已设置锁屏密码。
- 一台 Mac、Windows 或 Linux 电脑，只在第一次安装 SideStore 时用。
- 一根可以传输数据的 USB 线。
- 一个 Apple 账号，免费账号即可。
- Wi-Fi。SideStore 安装或刷新 App 时需要同时连接 Wi-Fi 和 LocalDevVPN。

各工具请从官方入口下载：

| 工具 | 安装位置 | 入口 |
|---|---|---|
| iLoader | 电脑 | [iloader.app](https://iloader.app) |
| SideStore | iPhone，由 iLoader 安装 | [SideStore 安装文档](https://docs.sidestore.io)（请阅读英文版） |
| LocalDevVPN | iPhone | App Store |
| Spektra Cam | iPhone，由 SideStore 安装 | 本仓库的软件源或 [Releases](../../releases/latest) |

Spektra Cam 暂未通过 App Store 或 TestFlight 分发。不要使用来源不明的网盘或镜像，安装包可能被重新打包。

## 安装步骤

### 1. 在 iPhone 上安装 LocalDevVPN

1. 从 App Store 安装 LocalDevVPN。国区商店搜不到，请使用美区等其他地区的账号。
2. 打开后轻点 **Connect**，允许它添加 VPN 配置，并输入锁屏密码。
3. 确认它显示已连接。

名称里虽然有 VPN，但它不会改变公网 IP，也不能代理上网，只是让 SideStore 访问 iPhone 本机的服务。开启它会断开手机上正在运行的其他代理或 VPN；装完、刷新完 App 后可以关掉。

**下载不到 LocalDevVPN**（它已从 App Store 下架，以前下载过的可以照常使用）：改用 [WireGuard](https://apps.apple.com/app/wireguard/id1441195209) 配合 SideStore 自带的 EMProxy。装好 SideStore（第 2–3 步）后：

1. 在 SideStore 的 **Settings → User Customizations** 轻点 **Export WireGuard Config**，把配置导入 WireGuard。
2. 同一页打开 **EMProxy (WireGuard) Server**。
3. 完全关闭 SideStore 再打开，在 **Settings → Developer Options** 轻点 **Start EMProxy**。
4. 在 WireGuard 里打开这条隧道。下文所有“打开 LocalDevVPN”的地方，都换成打开这条隧道。

### 2. 用 iLoader 安装 SideStore

1. 在电脑上安装 iLoader。
2. 用数据线连接并解锁 iPhone；如果出现「要信任此电脑吗」，选择「信任」并输入锁屏密码。
3. 打开 iLoader，确认设备列表里出现了这台 iPhone。找不到时先换一根数据线，再确认 Finder、iTunes 或 Apple Devices 能看到这台 iPhone。
4. 在 iLoader 中登录 Apple 账号，按提示输入双重认证验证码。
5. 选择这台 iPhone，点击 **Install SideStore (Stable)**——用正式版，不用其他版本。
6. 等待签名和安装完成，中途不要拔线。

如果 iLoader 询问是否撤销已有证书，先确认这个 Apple 账号有没有给其他侧载工具使用；撤销证书可能让此前用它签名的 App 失效。

### 3. 信任开发者并开启开发者模式

1. 打开「设置 → 通用 → VPN 与设备管理」，在「开发者 App」下选择你的 Apple 账号，轻点「信任」。
2. 打开「设置 → 隐私与安全性 → 开发者模式」并开启。
3. 按提示重启 iPhone，重启并解锁后再次确认开启。

开启开发者模式不需要付费加入 Apple Developer Program。用 SideStore 装的 App 都需要它。如果 Apple 提示账号没有可用的开发团队，登录 [developer.apple.com/register](https://developer.apple.com/register) 接受协议即可，这一步免费。

### 4. 第一次刷新 SideStore

1. 连接 Wi-Fi，并打开 LocalDevVPN。
2. 打开 SideStore，用在 iLoader 中使用的同一个 Apple 账号登录。
3. 进入 **My Apps**，轻点 SideStore 右侧的 **7 DAYS** 刷新一次。
4. 如果弹出创建新证书的提示，按页面说明继续。

这次刷新成功后，SideStore 才算安装完整，以后不再需要电脑。

### 5. 添加 Spektra Cam 软件源

1. 在 SideStore 里进入 **Sources**，轻点右上角 **＋**。
2. 粘贴下面的地址，确认添加：

```
https://raw.githubusercontent.com/HLyu3/SpektraCam/main/source.json
```

添加软件源以后，新版本发布时 SideStore 会在 **My Apps** 里显示「更新」，点一下就能更新，不用再下载安装包。

### 6. 安装 Spektra Cam

1. 确认 Wi-Fi 和 LocalDevVPN 都已连接。
2. 在 SideStore 的 **Sources** 里打开 Spektra Cam 源，轻点 Spektra Cam 旁边的 **FREE / 获取**。
3. 等待 SideStore 完成签名和安装。期间保持 SideStore 打开，不要断开 Wi-Fi 或 LocalDevVPN。
4. 回到桌面确认 Spektra Cam 图标已经出现。

**不想用软件源**：到 [Releases](../../releases/latest) 下载 `SpektraCam-2.2.7-unsigned.ipa`，先保存到 iPhone 的「文件」App，再在 SideStore 的 **My Apps** 里轻点 **＋** 从「文件」选择它。不要直接粘贴 IPA 的下载链接安装，部分 SideStore 版本会因此报 Bundle ID 不匹配。

## 第一次打开

- 允许访问相机和「照片」：拍照需要相机；保存成片、冲洗系统相册里的照片需要「照片」。只给了「部分照片」时，可以在 设置 › 相册权限 里随时改。麦克风只在打开「实验性功能」后录视频时才会问；定位只在你打开 设置 › 相机 › 记录拍摄地点 时才会问。
- 第一次启动会准备引擎资源，几秒后就能用，不需要联网。
- 底部中间的快门按钮打开相机，右上角 ⋯ 里有暗房、观片台和设置；点照片查看，「编辑」进暗房。
- 语言跟着手机系统显示中文或英文；只想换这个 App 的语言，到「设置 › Spektra Cam › 首选语言」里选。

## 更新 Spektra Cam

有新版本时，底片页顶部会出现提示，点「去更新」打开 SideStore 或 GitHub；也可以在 设置 › 通用 › 检查更新 里自己查。安装要在 SideStore 里完成：

- **用软件源**：SideStore 的 **My Apps** 里出现「更新」时，连接 Wi-Fi 和 LocalDevVPN 后轻点它。
- **用 IPA**：下载新版 IPA，用 SideStore 覆盖安装。

不要先删除旧版再装新版：删除 App 会清掉底片库里的照片、配方和设置。

## SideStore 日常刷新

免费 Apple 账号签名的 App 七天后过期。只要 SideStore 自己还没过期，就可以直接在 iPhone 上续签，不需要电脑：

1. 连接 Wi-Fi，并打开 LocalDevVPN。
2. 打开 SideStore，进入 **My Apps**。
3. 轻点 **Refresh All**，或轻点各 App 右侧的剩余天数。
4. 等待 SideStore 和 Spektra Cam 都刷新成功。

刷新只是延长签名有效期，不会删除 Spektra Cam 的照片和配方。如果 SideStore 自己已经过期，它无法打开，也无法给自己续期：这时重新连接电脑，用 iLoader 覆盖安装 SideStore，再回到手机刷新各 App。

七天期限以及 App 和 App ID 的数量限制是 Apple 对免费账号的规定，不是 Spektra Cam 的限制。

## 常见问题

- **SideStore 提示没有 Wi-Fi 或 LocalDevVPN**：确认两者都已连接，关闭其他 DNS、代理或 VPN 工具，再重启 LocalDevVPN 和 SideStore。
- **SideStore 安装卡在中途**：重新打开 SideStore、清理缓存、切换 Anisette Server 或重启 iPhone；仍然失败时，用 iLoader 重新放置配对文件或重装 SideStore。
- **提示 App ID 数量不够**：免费账号七天内最多注册 10 个 App ID，Spektra Cam 要用 2 个。等旧的过期，或在 SideStore 的 App IDs 页面查看。
- **SideStore 的配对文件失效**：系统升级或还原设备都可能导致失效。连接电脑，在 iLoader 中删除旧配对并重新信任，再把新的配对文件放入 SideStore。
- **打开后一直显示「引擎还在准备」**：安装包不完整。删除后从软件源或 Releases 重新安装（会清掉底片库，先导出要留的照片）。
- **导出的照片比原图小**：手机内存放不下全尺寸冲洗时会自动缩小。导出页会显示实际尺寸。

## 从源码编译

需要 Apple silicon Mac、Xcode 27.2+、iOS 27 SDK、Python 3.10+。

```bash
git clone https://github.com/HLyu3/SpektraCam.git
cd SpektraCam

# 引擎：上游 SpektraLab 2.5.1（提交 a65c0ad）
git clone https://github.com/JamesQiu2005/SpektraLab.git /tmp/SpektraLab
git -C /tmp/SpektraLab checkout a65c0ad03e0f280d0e7fdf813c13107545ee3afc
cp -R /tmp/SpektraLab/engine .
python3 tools/apply-ios-patch.py engine      # 只能在刚取下的引擎上跑一次

bash engine/setup-libraw.sh                  # LibRaw 0.22.2
ios/Tools/build-engine.sh bundle device      # 必须在生成工程之前

SPEKTRAFILM_BUNDLE_ID=<你的 bundle id> SPEKTRAFILM_SIGNING_STYLE=Automatic \
SPEKTRAFILM_SIGN_IDENTITY="Apple Development" SPEKTRAFILM_TEAM_ID=<你的 Team ID> \
  python3 ios/Tools/gen-project.py
open ios/SpektraLab.xcodeproj
```

`ios/Tools/build-engine.sh bundle device` 要在 `gen-project.py` 之前运行，否则工程里没有 `engine-assets.bin`，App 会一直显示“引擎还在准备”。

想要“相机控制键启动”（锁屏时按相机控制键 → 解锁 → 进入拍摄页），生成工程时加 `SPEKTRAFILM_CAMERA_CONTROL=1`，会多编两个扩展；只能用 Xcode 自己签名安装。

免费账号也能用 `com.apple.developer.kernel.increased-memory-limit`（已写在 entitlements 里），48 MP 全尺寸导出需要它。

## 隐私与许可证

照片、配方、缩略图和冲洗缓存都保存在 iPhone 本地。Spektra Cam 不收集使用数据，不上传任何东西；记录拍摄地点默认关闭，打开后只在相机打开时定位，地点只写进照片文件，导出的成片也会带上；只有当原图在 iCloud 里时，系统「照片」会替它下载原图。冲洗缓存可以在 设置 › 冲洗 里查看占用和清除。

Spektra Cam 站在这些开源项目上：


| 项目 | 用在哪里 | 许可 |
|---|---|---|
| [SpektraLab](https://github.com/JamesQiu2005/SpektraLab)（JamesQiu2005） | 胶片冲洗引擎（C++ / Metal）、黑白胶片与 Multigrade 相纸描述档、观片台与 HDR 等部分代码 | GPL-3.0-or-later |
| [spektrafilm](https://github.com/andreavolpato/spektrafilm)（Andrea Volpato） | SpektraLab 引擎所依据的胶片过程模型；28 种胶片与相纸实测描述档、放大 LUT | 模型 GPL-3.0-or-later；描述档与 LUT CC BY-SA 4.0 |
| [LibRaw](https://github.com/LibRaw/LibRaw) 0.22.2 | Core Image 读不了的 RAW 的回退解码 | LGPL-2.1 / CDDL-1.0 |
| [metal-cpp](https://developer.apple.com/metal/cpp/)（Apple） | 引擎调用 Metal 的 C++ 接口 | Apache-2.0 |

Spektra Cam 的代码按 **GPL-3.0-or-later** 分发（见 `LICENSE`）；胶片与相纸描述档按 **CC BY-SA 4.0** 分发。

## 商标

SpektraLab™ 及其图标归其权利人所有。Spektra Cam 是独立的非官方项目，与 SpektraLab 官方、spektrafilm 项目都没有关联，也未获其认可；它有自己的名字和图标，只说明“基于 SpektraLab 引擎”。胶片、相纸的名称是各自厂商的商标，只用来说明描述档依据的是哪份公开数据。

## 反馈与贡献

普通问题和可复现的故障请使用本仓库的 [GitHub Issues](../../issues)，说明机型、系统版本、Spektra Cam 版本和复现步骤；附截图时注意去掉不想公开的照片。
