# Sigma HDR 4.8.3

把适马 BF 和 FP2 直出的 sRGB HDR JPEG 转成带 ISO 增益图的 JPEG。普通屏幕显示 SDR 底图，在支持增益图的 HDR 设备上可以看到更多高光细节。整个过程在 Mac 上完成，照片不会上传。

**[下载 Mac 版 · Apple 芯片](https://github.com/dlqblue/SIGMA_HDR/releases/download/v4.8.3/Sigma-HDR-4.8.3-macOS-arm64.zip)** · [版本说明与校验文件](https://github.com/dlqblue/SIGMA_HDR/releases/tag/v4.8.3) · [详细用法](Docs/使用说明.txt) · [编译与测试](Docs/DEVELOPMENT.md) · [素材来源和使用限制](Docs/ASSETS.txt)

## 下载与安装

1. 在 Releases 的 Assets 中下载 `Sigma-HDR-4.8.3-macOS-arm64.zip`。标为 Source code 的压缩包供开发者使用。
2. 解压后将 `Sigma HDR 4.8.3.app` 拖入「应用程序」。请保留同目录的素材说明和第三方声明。
3. 本版只有本地临时签名，未经 Apple 公证。首次打开若被 macOS 拦截，请先核实来源和校验值。仅在确认信任后，按 [Apple 的说明](https://support.apple.com/zh-cn/102445) 在「系统设置 → 隐私与安全性」中选择「仍要打开」。

运行 `shasum -a 256 ~/Downloads/Sigma-HDR-4.8.3-macOS-arm64.zip` 可核对压缩包的 SHA-256。

```text
bf0853821ff2f64402fd9bc161a189215a3ca2f1b617e704bb505f4bf144d582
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
- 按 **C** 逐张裁剪、旋转和校正透视。四款水印支持九种颜色。相机回放使用 FP2 或黑、银两款 BF 的机身照片，机身和屏幕保持 SDR，主照片保留 HDR。
- 未裁剪或校正、关闭水印且柔化和曝光均为零时，沿用相机主图的 JPEG 压缩数据。实际调整会重编码成片底图。
- 导出保留拍摄参数，可能含有 GPS 信息。公开分享照片前请检查 EXIF。

## 从源码构建

仓库提供 Swift 和 C++ 实现、命令行工具、测试、构建脚本和编解码依赖。三张机身照片和标识轮廓随应用提供，Git 仓库不另存这些素材。使用 Apple 芯片 Mac 和 Xcode 命令行工具，在源码目录执行下列命令即可从解压后的原版应用读取素材并重新编译。此过程无需启动下载的 App。

```sh
bash build.sh "$HOME/Developer/SigmaHDR-build" --app "/Applications/Sigma HDR 4.8.3.app"
bash smoke.sh "$HOME/Developer/SigmaHDR-build/Sigma HDR 4.8.3.app"
```

另有自备素材和实拍照片测试方式，见[开发说明](Docs/DEVELOPMENT.md)。

## 素材版权和使用范围

**未经权利人许可，不得将水印中的机身照片、字标和图形标识用于商业用途。** 三张产品照来自网络检索到的 Gentec International 产品页，字标与图形轮廓来自 SIGMA 官网。相关权利归各自权利人。项目尚未确认这些素材的公开再分发许可或商业授权，注明来源不能代替授权。商业交付前请关闭水印并确认所需权利。

详见[素材清单与原始链接](Docs/ASSETS.txt)。如您是权利人，可通过[本仓库的 Issues](https://github.com/dlqblue/SIGMA_HDR/issues) 联系处理。请勿在公开反馈中附上私人资料或带位置的原片。

本工具由第三方独立开发，与适马公司无隶属、赞助或代言关系。项目公开源码，未另行授予开源许可。上述素材限制不改变用户对自己照片享有的权利。libjpeg-turbo 等组件遵循[各自的许可条款](ThirdParty/libjpeg-turbo/ThirdPartyNotices.txt)。

This software is based in part on the work of the Independent JPEG Group.
