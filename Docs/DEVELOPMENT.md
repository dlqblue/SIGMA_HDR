# Sigma HDR 4.8.4

Apple 芯片 Mac 的本地 JPEG 增益图转换器。操作说明见「使用说明.txt」。工具按选择的模式处理整批照片，保留 EXIF。三种模式都支持全画面镜头柔化与曝光微调。可逐张裁剪、旋转和校正透视。未修改构图、关闭水印且柔化和曝光均为零时保留相机主图压缩数据。修改后在输出前重编码成片主图。没有联网或上传环节。

## 目录

| 路径 | 职责 |
| --- | --- |
| `Sources/App` | 应用入口、会话与全局及逐张设置 |
| `Sources/UI` | 窗口、构图编辑器、预览视图、缩略图和水印面板 |
| `Sources/Core` | 导出、色彩配置、EXIF、构图计算和水印图层 |
| `Sources/Preview` | 渲染调度、HDR 显示和原片缓存 |
| `Sources/Native` | Swift 与 C++ 桥接、JPEG 容器和像素处理 |
| `Resources` | Info.plist 和图标 |
| `ThirdParty/libjpeg-turbo` | JPEG 头文件、arm64 静态库及原始许可 |
| `Tests` | 自动化回归测试 |
| `Scripts` | 版本对照测试和本地打包 |
| `Docs` | 开发、使用和素材说明 |

## 构建和验证

在 Apple 芯片 Mac 上安装 Xcode 命令行工具。仓库包含应用逻辑、测试和编解码依赖。水印素材单独存放，构建前请阅读[素材说明](ASSETS.txt)。请在仓库根目录运行以下命令，构建脚本不会覆盖已有应用。

请将构建输出放在本机非同步目录，例如下方的 `$HOME/Developer/SigmaHDR-build`。iCloud 云盘等同步服务有时会给 .app 追加 Finder 信息，导致严格签名验证失败。如果遇到 `resource fork, Finder information, or similar detritus not allowed`，请改用一个新的非同步输出目录重新构建。

### 使用 4.8.4 应用中的素材

从 Releases 下载并解压 4.8.4 或 4.8.3 的 macOS 压缩包，按实际位置修改应用路径。脚本只读取三张机身照片和由标识生成的 `Source/SigmaPaths.swift`，校验四个文件的 SHA-256 后在临时目录中构建。无需运行原版应用，脚本不会下载文件。

```sh
bash build.sh "$HOME/Developer/SigmaHDR-build" --app "/Applications/Sigma HDR 4.8.4.app"
```

### 使用自备素材

也可在本地准备具有使用权的素材。目录下放置 `SigmaPaths.swift` 和 `Assets/`，后者包含 `FP2.jpg`、`BF-Black.jpg`、`BF-Silver.jpg` 与记录来源的 `Source.txt`。标识轮廓需提供 `SigmaPaths.type` 和 `SigmaPaths.sign` 两个 CGPath。替换机身图时需在 Watermark.swift 中核对机身裁切与屏幕坐标。若素材目录就在仓库根目录且名为 `LocalArt`，可省略 `--local` 和它的参数。

```sh
bash build.sh "$HOME/Developer/SigmaHDR-build" --local "/path/to/LocalArt"
```

### 运行测试

不带照片时，ContainerTests.cpp 在临时目录生成一张合成测试图。它带有最小化的测试 EXIF、MPF 和 RGB 增益图，完全离线。测试覆盖损坏输入、重复和重名导出、取消、缓存、预览、三种增益模式、四款水印、构图、柔化与曝光。传入相机直出 HDR JPEG 可以在真实照片上复测。请只在本机使用测试照片，避免把 EXIF 中的身份或位置信息提交到仓库。

```sh
bash smoke.sh "$HOME/Developer/SigmaHDR-build/Sigma HDR 4.8.4.app"
bash smoke.sh "$HOME/Developer/SigmaHDR-build/Sigma HDR 4.8.4.app" "/path/to/original.JPG"
```

原生 C++ 测试另支持 `SANITIZE=1 bash smoke.sh "$HOME/Developer/SigmaHDR-build/Sigma HDR 4.8.4.app"`，可启用 AddressSanitizer 和 UndefinedBehaviorSanitizer。

单张导出在图内并行处理。批量导出按文件并行，避免两层任务同时占用 CPU。8 GB 及以下机器最多并行处理两张，启用相机回放时最多一张。主图和增益图的数据只在通过 JPEG 帧尺寸和比例检查后解码。

### 性能对照

在 Apple M5 Max 上交替执行两个版本的 `sigma-export`，每次使用独立的空缓存和输出目录。首轮预热后取五轮中位数。时间包含命令行程序启动、读写与编码，内存为进程峰值常驻内存。单张均使用同一张 6016 × 4012 相机直出 JPEG。批量测试使用四张不同的照片。

| 导出设置 | 4.8.3 秒 | 4.8.4 秒 | 4.8.3 MiB | 4.8.4 MiB |
| --- | ---: | ---: | ---: | ---: |
| 彩色 | 0.20 | 0.13 | 165.6 | 158.9 |
| 单色 · 柔和 | 0.16 | 0.11 | 96.3 | 74.2 |
| 单色 · 保留高光 | 0.14 | 0.10 | 111.7 | 111.6 |
| 保留高光，+0.4 EV | 0.53 | 0.40 | 344.7 | 334.2 |
| 保留高光，柔化 40，−0.3 EV | 0.73 | 0.42 | 357.5 | 363.1 |
| 保留高光，FP2 相机回放 | 0.77 | 0.66 | 741.7 | 724.1 |
| 保留高光，四张批量 | 0.16 | 0.16 | 407.2 | 380.4 |

本次单张导出耗时下降，柔化场景的峰值内存略有增加，四张批量耗时持平。数据只反映上述机器和样片，界面预览延迟需另行测量。另用 20 张实拍照片对照三种增益图与部分曝光、柔化和水印组合，共 75 份成片，两个版本的输出逐字节一致。

用 Python 3 复测时，第一张照片用于全部单张项目。传入多张时附加批量测试。脚本同时核对文件名和 SHA-256，任一成片不同会停止并报告对应项目。

```sh
python3 Scripts/benchmark.py "/Applications/Sigma HDR 4.8.3.app" \
  "$HOME/Developer/SigmaHDR-build/Sigma HDR 4.8.4.app" /path/to/photos/*.JPG
```

### 打包

先运行上面的测试，再将通过验证的应用打包到新目录。脚本校验代码签名、命令行入口和解压后文件，生成应用压缩包及配套的 `.sha256` 文件。脚本只在本机运行，不会上传文件或向 Apple 提交公证。

```sh
bash Scripts/package.sh "$HOME/Developer/SigmaHDR-build/Sigma HDR 4.8.4.app" "$HOME/Developer/SigmaHDR-build/release"
```

提交前用 `git diff --check` 检查变动，用 `git diff --cached --stat` 确认提交范围。原片、未处理的机身照片和本机构建目录应留在本地。README 示例图仅使用去除定位和设备序列号等信息的预览图。

## 实现说明

本次构建使用 Swift 6.4.2（Swift 5 语言模式）、macOS 27.2 SDK、arm64，部署目标为 macOS 13。预览在 macOS 15 起用 Core Image 展开 ISO 增益图，在 macOS 26 起使用 CALayer 的 preferredDynamicRange。测试时请使用相机直出的原始文件。自动测试只在临时目录生成成片。

- Engine.swift 负责输入列表、并发、取消、SHA-256 校验、临时文件、无覆盖发布和命令行。
- codec.cpp 保留 3.4 彩色和柔和算法，负责 JPEG、MPF、ISO 21496-1 与 XMP 的解析及组装。
- Highlight.inc 在增益图尺寸上计算线性亮度，结合全图 99.99 百分位和 2×2 连续亮点选择柔化起点。全图曲线在 3.5 倍参考白以下不压缩高光，镜头柔化在后续步骤单独计算。近黑处抑制除法噪声，输出零偏移单通道增益。
- Engine.swift 的 Recipe 标识单张照片的渲染参数。Session.swift 的全局默认值与按 URL 保存的 Overrides 逐项合并。缩略图的多选范围和当前预览索引独立。Batch 在导出开始前获取整组设置的不可变快照，按每张照片的实际模式选择后缀、处理同名冲突和缓存校验。
- Composition.swift 的 CropPlan 将 EXIF 方向、旋转、俯仰、扭转与裁剪组合成逆映射矩阵。使用焦距为长边 1.1 倍的虚拟针孔投影。按目标框尺寸内缩四条边，二分搜索最大可用裁剪框，并将中心限制在可行范围内。固定比例按整数倍输出。CropEditor.swift 在转正的原片 SDR 上使用同一组投影顶点显示构图预览，确认前只修改草稿。
- Projection.inc 在模式、柔化与曝光处理后，将输出坐标分别映射到原始底图、增益图和预览变化图。对齐的像素直接取值，其余位置使用双三次插值。增益图宽、高分别为成片的一半并向上取整。修改构图后将 EXIF 方向设为 1，更新尺寸，断开并清除旧的 IFD1 JPEG 缩略图，保留拍摄参数。Tests/Geometry.swift 覆盖八种 EXIF 方向、四个直角方向、两种画幅方向、裁剪与透视边界，使用实图对比预览和导出的文件字节。
- Optics.inc 在原始分辨率和线性光下卷积 SDR 的 RGB 与重建的 HDR 亮度或 RGB，模拟较低的镜头调制传递函数（MTF）。点扩散函数由两个归一化高斯核混合。令 t 为强度除以 100，主核标准差为 0.36 + 0.94t 像素，t 小于 0.12 时从单位脉冲线性过渡。宽核标准差为主核的 2.55 倍，权重为 0.16 × t^0.72。分离卷积使用行环形缓冲，边界复制最外像素。没有局部对比度阈值或锐化。该模型近似已成像 JPEG 上的额外光学扩散，未针对具体镜头标定。
- 曝光以 0.1 EV 整数步长存储。在线性空间将两种动态范围同步乘以 g = 2^EV，提亮且峰值超过 0.65 时，设 d = g × max(R,G,B) − 0.65，b = (g − 1) / (0.35 × (g − 0.65))，将峰值映射至 0.65 + d / (1 + b × d)。该曲线接点一阶连续，白点保持为 1。其余通道使用同一个倍率。曝光只改变成片像素，不修改 EXIF 与模式的 HDR 余量。
- 按每个 2×2 原图像素的 HDR 与 SDR 亮度之和重算单通道增益。彩色模式对 RGB 逐通道计算，重建和反算时都保留 1/64 偏移。实际修改后以 JPEG 质量 98、4:4:4 重编码主图，单通道增益图质量 96。Tests/Optics.cpp 覆盖水平和垂直正弦条纹、平场、奇数尺寸、图像边界、曝光曲线以及彩色和单通道增益。
- Preview.swift 负责预览任务与帧生成，模式、强度、EV 与逐张构图参数参与预览及导出缓存键。未构图且水印关闭时沿用 4.5 的缓存和编码路径。PhotoView.swift 分开显示 SDR 和 HDR 图层。macOS 26 起用实测与标注余量中较大者估计源峰值，在 Core Image 中映射到当前屏幕余量，并向系统单独请求源图所需余量。缩放停止后按原始分辨率重绘可见部分。
- Live.swift 和 Live.inc 管理交互预览。一个 LiveSource 对应一个原片，在同一条串行队列缓存解码结果，按需保存三种增益图。优先生成当前模式的画面，其余模式在当前任务结束后按需预热。原片的三种未编辑模式只解码一次半尺寸底图和 RGB 增益图。三种模式就绪或开始编辑时释放这份输入。彩色预览分块计算每个像素的 RGB 增益，汇总全图极值后统一量化，确保整张照片采用相同的增益范围。柔化分块按两行对齐，预览从不可变原图读取相邻像素。单张导出就地更新底图，在工作线程启动前只复制卷积核可能跨区读取的边界行。透视映射按行并行。切换原片、清空列表或开始导出时取消旧任务，按照片与参数核验返回帧。当前照片最多保留三组近期的已调整精确帧。
- 适合窗口时，全分辨率柔化和构图后先把底图、增益图缩小并编码临时预览。底图在线性空间取均值，增益图在编码空间取均值。缩小可能改变细节和亮部，因此临时帧只在更新中显示。精确帧沿用原来的编码参数，和导出逐字节对照，放大时只请求精确帧。批量导出直接调用独立的原始处理路径，完全不读取临时帧。
- PhotoInfo.swift 读取 EXIF。Filmstrip.swift 只异步请求可见行缩略图，内存缓存限制为 32 MiB。
- Bridge.h / Bridge.cpp 在 Swift 和 C++ 间传递内存数据，捕获转换错误。实际调整时，从成片 MPF 中提取主图单独生成 SDR 预览，原片 SDR 仍读取相机主图。
- Session.swift、Views.swift、main.swift 负责预览缓存、窗口、交互与系统打开事件。调整柔化或曝光后，按 P 显示重编码前的变化。每个增益像素取对应主图各通道最大码值差的 20 倍与增益码值差的 24 倍中的较大值，限制在 0 至 255。仅在预览时传回差值，导出和缓存均不保存该蒙版。

## 水印与相框

WatermarkControls.swift 将四种样式、九种颜色和机身选择应用于全局或所选照片。Watermark.swift 使用 Core Text 实测镜头名，左侧起点在 3.8%，文字右端超过画面 50% 时才分行。SigmaPaths.swift 保存字标与图形轮廓。Watermark.inc 在构图之后、编码之前合成。相机回放的屏幕缩小自调整后的 SDR 主图，完整保留构图。按最终构图自动排版。竖片的机身在左、照片在右，横片和方片的机身在上、照片在下。机身区使用平滑光照、接触阴影、投影及机身反光。机身区宽或高对齐到 16 像素，原尺寸照片、增益图和预览变化图按相同位置拼接。增益图对新增画布填充最接近 0 EV 的编码值。图内文字按 2×2 覆盖范围的线性亮度或通道值重新计算增益。预览与导出都使用同一逻辑，关闭水印时不使用水印缓存键。含相机回放的批次最多并行两张。

产品图和标识的出处见 [ASSETS.txt](ASSETS.txt)。未经权利人许可，不得将这些素材用于商业用途。三张产品图来自 Gentec International，均为 4000×4000。去除周围大面积白底后，FP2 和 BF 的机身图层分别为 3824×2120 和 2710×1500。FP2 按白底连通性分离外缘，保留机身高光。通过 vImage 高质量滤波一次缩放至目标尺寸，同机型同尺寸复用缓存。竖片按整数像素转向，屏幕按素材实测区域定位。配色为本工具的设计选项。

## 命令行

```sh
"$HOME/Developer/SigmaHDR-build/Sigma HDR 4.8.4.app/Contents/MacOS/sigma-export" --help
"$HOME/Developer/SigmaHDR-build/Sigma HDR 4.8.4.app/Contents/MacOS/SigmaHDR" --batch --mode highlight --strength 50 --ev -0.3 --output "/path/to/output" --jobs 4 -- "/path/to/input"
```

水印选项可与三种增益模式组合。--watermark 支持 off（默认）、bar、corner、print、studio，依次对应关闭、左右分栏、左下双行、画册留白、相机回放。--paper 支持 white、sand（默认）、pale、silver、carbon、powder、blue、yellow、forest。--body 支持 auto（默认）、fp2、silver、black。--border 取 0 到 8 的百分比，用于左下双行和画册留白。

```sh
"$HOME/Developer/SigmaHDR-build/Sigma HDR 4.8.4.app/Contents/MacOS/sigma-export" --watermark studio --body auto --paper silver --mode color --output "/path/to/output" -- "/path/to/input"
```

模式为 color、mono、highlight。三种模式的 --strength 均接受 0 至 100 的整数，--ev 接受 −2.0 至 +2.0，步长 0.1。两项默认值均为 0。兼容旧参数 --scope global 和 --no-portrait，后者强制关闭柔化。图形界面支持单张和多选覆盖，构图只作用于当前照片。界面导出默认弹出目录选择器，也可选择原片旁的 Sigma HDR 目录。命令行每次调用使用同一组参数，无逐张构图选项，可用 --output 指定输出目录。命令行未指定输出目录时保存到原片旁的 Sigma HDR 文件夹。返回值 0 表示有成片或无需重复导出，1 表示发生处理失败，2 表示无可用输入，130 表示被取消。修改算法或编码设置后应同步调整 Engine.swift 中的 revision，防止旧缓存命中。

## 编解码器

附带未修改的 libjpeg-turbo 3.2.0 的 turbojpeg.h 和 arm64 静态库，应用本身无需 Homebrew。第三方声明见 ThirdPartyNotices.txt。静态库来自上游发行包 libjpeg-turbo-3.2.0.tar.gz，SHA-256 为 6f30092cef9fb839779646608f4ee14ae3cbac989c47fa05e841b0841f09878e。如需重编，在上游源代码目录执行下列命令，再用 build/libturbojpeg.a 和 src/turbojpeg.h 替换 `ThirdParty/libjpeg-turbo/` 中的同名文件。

```sh
cmake -S . -B build -DCMAKE_OSX_DEPLOYMENT_TARGET=13.0 -DCMAKE_BUILD_TYPE=Release -DWITH_JPEG8=1 -DENABLE_SHARED=OFF -DWITH_TOOLS=OFF
cmake --build build --target turbojpeg-static --parallel 6
```

This software is based in part on the work of the Independent JPEG Group.
