<p align="center">
  <img src="Docs/Images/app-icon.png" alt="Sigma HDR 应用图标" width="128" height="128">
</p>

<h1 align="center">Sigma HDR</h1>

<p align="center">为适马 BF 和 FP2 设计的 macOS HDR 照片转换工具</p>

<p align="center">
  <strong><a href="https://github.com/dlqblue/SIGMA_HDR/releases/download/v4.8.4/Sigma-HDR-4.8.4-macOS-arm64.zip">下载 4.8.4（Apple 芯片）</a></strong> ·
  <a href="#下载与安装">安装说明</a> ·
  <a href="#导出示例">导出示例</a> ·
  <a href="https://github.com/dlqblue/SIGMA_HDR/releases/tag/v4.8.4">版本说明</a> ·
  <a href="Docs/DEVELOPMENT.md">开发文档</a> ·
  <a href="Docs/ASSETS.txt">素材声明</a>
</p>

![Sigma HDR 主界面。左侧选择照片，中央预览，右侧为站台这张照片单独设置镜头柔化 25 和曝光 −0.3 EV。](Docs/Images/workspace.jpg)

Sigma HDR 将相机直出的 sRGB HDR JPEG 转成带 ISO 增益图的 JPEG。普通屏幕显示 SDR 底图，支持增益图的 HDR 设备可以呈现更多高光细节。照片只在本机处理，不会上传。

## 照片调整

设置面板可以放在右侧，也可以移到底部。先给整批照片设好默认值，再挑出几张单独调整。

<table>
  <tr>
    <td width="50%" valign="top"><a href="Docs/Images/bottom.jpg"><img src="Docs/Images/bottom.jpg" width="100%" alt="底部设置面板，左侧选中了两张照片"></a><br><strong>多选调整</strong> · 给选中的两张照片应用「单色 · 柔和」。</td>
    <td width="50%" valign="top"><a href="Docs/Images/crop.jpg"><img src="Docs/Images/crop.jpg" width="100%" alt="站台照片的宽幅裁剪框、参考线及透视校正控件"></a><br><strong>逐张构图</strong> · 用 2.35∶1 宽幅裁剪站台，保留向远处延伸的轨道。</td>
  </tr>
</table>

## 导出示例

「相机回放」会随构图改变排版。横片上下排，竖片左右排。也可以用「左右分栏」把相机、镜头和拍摄参数放在照片下方。四款水印提供九种配色，回放机身可选 FP2、黑色 BF 或银色 BF。

<table>
  <tr>
    <td width="54%" valign="top"><a href="Docs/Images/station.jpg"><img src="Docs/Images/station.jpg" width="100%" alt="暮色站台横片，冷银背景，FP2 机背在上，照片在下"></a><br><strong>相机回放</strong> · 横片，BF 冷银</td>
    <td width="46%" valign="top"><a href="Docs/Images/autumn.jpg"><img src="Docs/Images/autumn.jpg" width="100%" alt="红叶下的行人竖片，浅沙背景，FP2 机背在左，照片在右"></a><br><strong>相机回放</strong> · 竖片，浅沙<br><br><a href="Docs/Images/eaves.jpg"><img src="Docs/Images/eaves.jpg" width="100%" alt="屋檐照片，底部暖白边框左侧标注相机和镜头，右侧列出拍摄参数"></a><br><strong>左右分栏</strong> · 暖白</td>
  </tr>
</table>

以上三张是实际导出成片的 **SDR 缩略图**，点击可以放大查看排版。导出的 JPEG 带有 ISO 增益图，在支持的显示器和看图软件中，主照片呈现 HDR，机身和机背屏幕保持 SDR。

## 下载与安装

1. 在 Releases 的 Assets 中下载 `Sigma-HDR-4.8.4-macOS-arm64.zip`。标为 Source code 的压缩包供开发者使用。
2. 解压后将 `Sigma HDR 4.8.4.app` 拖入「应用程序」。请保留同目录的素材说明和第三方声明。
3. 本版只有本地临时签名，未经 Apple 公证。首次打开若被 macOS 拦截，请先核实来源和校验值。仅在确认信任后，按 [Apple 的说明](https://support.apple.com/zh-cn/102445) 在「系统设置 → 隐私与安全性」中选择「仍要打开」。

运行 `shasum -a 256 ~/Downloads/Sigma-HDR-4.8.4-macOS-arm64.zip` 可核对压缩包的 SHA-256。

```text
c7be50fed28eb9c7bb14b737938905d9f023237deede1909ea6cf886bf373779
```

## 运行环境

| 项目 | 要求 |
| --- | --- |
| 电脑 | Apple 芯片 Mac，macOS 13 或更新版本 |
| HDR 预览 | macOS 15 起可用，推荐 HDR 显示器。macOS 13 和 14 仍可导出 HDR |
| 输入 | BF 或 FP2 直出的 sRGB HDR JPEG，包含原厂 RGB 增益图与三图 MPF 索引 |
| 暂不支持 | Intel Mac、RAW、普通 SDR JPEG、截图、经相册二次编辑或带独立 ICC 配置的文件 |

## 第一张照片

1. 拖入一张照片或一个文件夹。文件夹只读取第一层。
2. 选择增益图模式。按住空格看原片，按住 **S** 对比 SDR 和 HDR，松开恢复。
3. 选择「导出全部」或「导出所选」，指定文件夹。原片不会被覆盖，相同成片会跳过，同名不同内容会另加编号。

| 模式 | 适合的画面 |
| --- | --- |
| 彩色 | 保持接近原厂的 HDR 亮度，减轻高光偏色 |
| 单色 · 柔和 | 适合人像或光比大的场景，压低高光并轻提中间调 |
| 单色 · 保留高光 | 保留大部分原厂亮度，只柔化最亮的区域 |

单色指增益图的通道数，照片仍保留颜色。

- 用「全局默认」设置整批照片。按 ⌘ 点选或 ⇧ 连选后，单独修改模式、镜头柔化、曝光或水印。
- 按 **C** 逐张裁剪、旋转和校正透视。构图只应用到当前照片。
- 未裁剪或校正、关闭水印且柔化和曝光均为零时，沿用相机主图的 JPEG 压缩数据。实际调整会重编码成片底图。
- 导出保留拍摄参数，可能含有 GPS 信息。公开分享照片前请检查 EXIF。

更多操作和快捷键见[使用说明](Docs/使用说明.txt)。

## 从源码构建

仓库提供 Swift 和 C++ 实现、命令行工具、测试、构建脚本和编解码依赖。三张机身照片和标识轮廓随应用提供，Git 仓库不另存这些素材。使用 Apple 芯片 Mac 和 Xcode 命令行工具，在源码目录执行下列命令即可从解压后的原版应用读取素材并重新编译。此过程无需启动下载的 App。

```sh
bash build.sh "$HOME/Developer/SigmaHDR-build" --app "/Applications/Sigma HDR 4.8.4.app"
bash smoke.sh "$HOME/Developer/SigmaHDR-build/Sigma HDR 4.8.4.app"
```

另有自备素材和实拍照片测试方式，见[开发说明](Docs/DEVELOPMENT.md)。

## 素材版权和使用范围

**未经权利人许可，不得将水印中的机身照片、字标和图形标识用于商业用途。** 三张产品照来自网络检索到的 Gentec International 产品页，字标与图形轮廓来自 SIGMA 官网。相关权利归各自权利人。项目尚未确认这些素材的公开再分发许可或商业授权，注明来源不能代替授权。商业交付前请关闭水印并确认所需权利。

详见[素材清单与原始链接](Docs/ASSETS.txt)。如您是权利人，可通过[本仓库的 Issues](https://github.com/dlqblue/SIGMA_HDR/issues) 联系处理。请勿在公开反馈中附上私人资料或带位置的原片。

本工具由第三方独立开发，与适马公司无隶属、赞助或代言关系。项目公开源码，未另行授予开源许可。上述素材限制不改变用户对自己照片享有的权利。libjpeg-turbo 等组件遵循[各自的许可条款](ThirdParty/libjpeg-turbo/ThirdPartyNotices.txt)。

This software is based in part on the work of the Independent JPEG Group.
