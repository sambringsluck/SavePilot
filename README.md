# SavePilot

[![macOS app](https://github.com/sambringsluck/SavePilot/actions/workflows/macos-app.yml/badge.svg)](https://github.com/sambringsluck/SavePilot/actions/workflows/macos-app.yml)
[![Cross-platform core](https://github.com/sambringsluck/SavePilot/actions/workflows/cross-platform.yml/badge.svg)](https://github.com/sambringsluck/SavePilot/actions/workflows/cross-platform.yml)
[![Desktop app](https://github.com/sambringsluck/SavePilot/actions/workflows/desktop-app.yml/badge.svg)](https://github.com/sambringsluck/SavePilot/actions/workflows/desktop-app.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)

SavePilot 是一个本地优先的智能保存与文件归类工具：它监测新文件写入，理解文件内容和你已有的目录结构，给出存放与命名建议；只有你确认后才会创建目录、移动或重命名。macOS 提供原生 SwiftUI 应用；Windows、Linux 和 macOS 的新跨平台桌面 App 位于 `CrossPlatform/Desktop/`，另保留 Python GUI/CLI 供开发与自动化使用。

> 当前是开发者预览版。核心整理流程、权限检测、安全移动与回归测试已可用；面向普通消费者的 macOS 免警告安装包仍需要 Apple Developer ID 签名与公证。

## 下载安装包

| 版本 | GitHub Release（全部平台） | Mac 原生应用（Apple 芯片） | Windows x64 安装程序 |
|---|---|---|---|
| **100x better · 后台扫描与审核记录** | [v1.2.0-preview.13](https://github.com/sambringsluck/SavePilot/releases/tag/v1.2.0-preview.13) | [下载 ZIP](https://github.com/sambringsluck/SavePilot/releases/download/v1.2.0-preview.13/SavePilot-macOS.zip) | [下载 EXE](https://github.com/sambringsluck/SavePilot/releases/download/v1.2.0-preview.13/SavePilot_1.2.13_x64-setup.exe) |
| **100x better · 学科识别优化** | [v1.2.0-preview.12](https://github.com/sambringsluck/SavePilot/releases/tag/v1.2.0-preview.12) | [下载 ZIP](https://github.com/sambringsluck/SavePilot/releases/download/v1.2.0-preview.12/SavePilot-macOS.zip) | [下载 EXE](https://github.com/sambringsluck/SavePilot/releases/download/v1.2.0-preview.12/SavePilot_1.2.12_x64-setup.exe) |
| **100x better · 首版** | [v1.2.0-preview.11](https://github.com/sambringsluck/SavePilot/releases/tag/v1.2.0-preview.11) | [下载 ZIP](https://github.com/sambringsluck/SavePilot/releases/download/v1.2.0-preview.11/SavePilot-macOS.zip) | [下载 EXE](https://github.com/sambringsluck/SavePilot/releases/download/v1.2.0-preview.11/SavePilot_1.2.11_x64-setup.exe) |
| **优化前 · 回滚版** | [v1.2.0-preview.10](https://github.com/sambringsluck/SavePilot/releases/tag/v1.2.0-preview.10) | [下载 ZIP](https://github.com/sambringsluck/SavePilot/releases/download/v1.2.0-preview.10/SavePilot-macOS.zip) | [下载 EXE](https://github.com/sambringsluck/SavePilot/releases/download/v1.2.0-preview.10/SavePilot_1.2.10_x64-setup.exe) |

Linux x86-64 可在对应版本的 **Assets** 中选择 AppImage、DEB 或 RPM。那里也提供 Windows MSI 和跨平台 macOS 桌面版 DMG。`Source code` 是 GitHub 自动生成的源码压缩包。优化前的 `main` 保存在 `before-100x-better` 分支，对应提交 `beb8234`。

Mac 用户如果看到“Apple 无法验证”弹窗，可按[首次打开被拦截](#首次打开被拦截)中的步骤操作。

### 版本历史与回滚

- 想按**推送**查，在[仓库活动记录](https://github.com/sambringsluck/SavePilot/activity)中选择全部分支或指定分支，再按推送类型筛选。一次推送可能包含多个提交。
- 想按**提交**查，打开 [main 的提交历史](https://github.com/sambringsluck/SavePilot/commits/main/)。点短提交编号看差异，点 **Browse files** 看当时的完整源码。其他开发线可从[分支列表](https://github.com/sambringsluck/SavePilot/branches)进入。
- 想找某次构建的安装包，在 [macOS 原生构建](https://github.com/sambringsluck/SavePilot/actions/workflows/macos-app.yml)或[跨平台桌面构建](https://github.com/sambringsluck/SavePilot/actions/workflows/desktop-app.yml)按分支和提交编号找到成功的运行。登录 GitHub 后可在 **Artifacts** 下载仍在保留期内的产物。[Releases](https://github.com/sambringsluck/SavePilot/releases) 集中了正式对外提供下载的预览版。
- 想退回某个版本，先退出 SavePilot，再从上表下载同一平台和应用类型的旧安装包。Mac 原生版解压后用旧版 `SavePilot.app` 替换「应用程序」中的同名 App。Windows 若提示已安装较高版本，先卸载应用再运行旧安装包。Linux AppImage 可直接运行旧文件，DEB 或 RPM 使用系统包管理器降级。更换应用版本只影响之后的使用，已经确认移动的文件仍在原目标目录。
- 开发者可用 `git switch --detach v1.2.0-preview.10` 查看优化前的源码，或在网页上打开[优化前的提交](https://github.com/sambringsluck/SavePilot/commit/beb8234b6f470ea874ff36ab38ec262f713925c4)。回到主线用 `git switch main`。

## 优化前后实测

### preview.12 · 学科识别优化

课程资料的归档同时考虑文档用途、学科内容和已有课程目录。比如练习与答案都可能属于地理，而含有水文词汇的泵站验收记录应按工程用途处理。审核界面也区分保留原位、同目录改名和移动。

下面直接比较优化前的发布标签 `preview.10` 和 `preview.12`。准确率按首选目录判定，应该归档却留在原位也算错。耗时来自同一台 Apple M5 的配对测试，取各版本中位数。

| 测量对象 | preview.10 | preview.12 |
|---|---:|---:|
| 原生离线归档，35 个固定困难案例 | 16/35 | **35/35** |
| 其中应归入九门具体学科的案例 | 4/18 | **18/18** |
| 跨平台归档，32 个固定诊断案例 | 19/32 | **30/32** |
| 两章练习与答案，4 份真实地理 PDF，原生与跨平台分别测试 | 各 0/4 | **各 4/4** |
| 原生暖机后，稳定单文件进入队列至请求显示审核窗口 | **361.0 ms** | 380.5 ms |
| 原生冷启动，4 份混合文件全部可审核 | 1.377 s | **1.106 s** |
| 跨平台扫描 10 份文件、60 个已索引目录 | 696.6 ms | **21.9 ms** |
| 原生关系图加入第 24 份文件，仅计算图更新 | 256.7 ms | **0.97 ms** |
| 原生关系图加入第 200 份文件，比较文件对 | 19,900 次 | **199 次** |

原生 35 例和跨平台 32 例在 `preview.11` 已达到 35/35 和 30/32。`preview.12` 新解决的一个实例是这 4 份地理 PDF，两端此前都误分 1 份、保留原位 3 份。暖机单文件这次未观察到稳定加速。真实 PDF 来自同两章，准确率的适用范围限于这些样本。[逐项结果、未命中案例与复现方法](Docs/100x-better.md#preview10-与-preview12-直接对比)

<details>
<summary>历史测量 · preview.10 与 preview.11</summary>

在同一台 Apple M5（16 GB，macOS 26.5.1）上，对比原版 `preview.10` 和优化版 `preview.11`。耗时取配对测试的中位数。

| 测量对象 | 原版 → 优化版 | 实际改善 |
|---|---:|---|
| 暖机后，稳定文件进入队列到应用请求显示审核窗口 | 954 → 582 ms | **1.64×**，少等 372 ms |
| 冷启动时，从开始分析 4 份混合文件到全部可审核 | 2.03 → 1.57 s | **1.29×**，少等约 0.46 s |
| 跨平台引擎批量扫描 10 份文件，归档范围含 60 个已索引目录 | 699.1 → 21.8 ms | **32.1×** |
| 原生关系图加入第 24 份文件时，更新图的耗时 | 902.1 → 2.25 ms | **约 401×** |
| 原生关系图加入第 200 份文件时，比较文件对的次数 | 19,900 → 199 次 | **降至原来的 1%** |
| 原生离线归档，35 个预先固定的合成困难案例 | 16/35 → 35/35 | 多判对 **19 例** |
| 跨平台归档，32 个定向诊断案例 | 19/32 → 30/32 | 多判对 **11 例** |

前两项各运行了 7 对应用队列回放。批量扫描的计时从引擎解析命令到输出结果。第 200 份文件的比较次数来自一次配对测试。归档判定把错选目录和应归档却保留原位都算错。两版在最模糊的 6 份扫描样本上均为 0/6，真实用户文件的总体准确率仍待验证。[测试条件、失败案例与复现命令](Docs/100x-better.md)

</details>

## 快速体验 macOS

在运行 macOS 14 或更高版本的 Apple 芯片 Mac 上，下载上表的原生应用 ZIP，解压后将 `SavePilot.app` 拖到“应用程序”并打开。升级后可能需要重新授予辅助功能权限。

第一次打开会显示三个默认值：监听桌面与下载、归档到文稿、所有移动必须确认。建议先在设置中选择一个专门的测试归档目录，再放入几份无关紧要的测试文件。辅助功能仅用于识别标准“保存/另存为”面板，不影响落盘后的目录监测。

### 首次打开被拦截

SavePilot 原生预览版使用临时签名，尚未经过 Apple 公证。首次打开时，macOS 可能提示“未打开”，并说明“Apple 无法验证”这个 App。确认安装包来自上表对应的 GitHub Release 后，可单独允许这份 App 运行。若要校验下载，在 ZIP 所在目录运行 `shasum -a 256 SavePilot-macOS.zip`，核对结果与同一 Release 中 `SavePilot-macOS.zip.sha256` 的哈希值是否一致。

1. 在弹窗中点 **“完成”**，保留这份 App。
2. 打开 ** → 系统设置 → 隐私与安全性**，向下滚动到 **“安全性”**，找到刚才打开的应用名称（例如 `SavePilot-2`），点 **“仍要打开”**。
3. 按系统提示验证身份，再点 **“打开”**。如果找不到“仍要打开”，重新双击同一份 App，再回到“隐私与安全性”。

如果系统明确提示 App **将损坏你的电脑**，请停止打开。[Apple 官方说明](https://support.apple.com/zh-cn/102445)

## Windows / Linux

上表中的 Tauri 桌面版安装包已包含分类引擎，普通用户无需安装 Python。

桌面版启动后会静默检查 GitHub Release。发现更高版本时会显示“新版本”徽标，经你确认后下载对应平台的安装包。“设置”也提供手动检查入口。开发者可在源码目录中构建桌面版。

```bash
cd CrossPlatform
python -m pip install . pyinstaller
python Desktop/scripts/build_sidecar.py
cd Desktop
npm ci
npm run tauri build
```

旧版 Python GUI/CLI 仍可单独安装，适合脚本和开发调试：

```bash
cd CrossPlatform
# Linux
sh installers/install-linux.sh
# Windows PowerShell
.\installers\install-windows.ps1
```

安装后运行 `savepilot doctor`，然后用 `savepilot-gui --watch <下载目录> --root <归档根目录>` 启动确认队列。详见 [`CrossPlatform/README.md`](CrossPlatform/README.md) 和 [`Docs/PORTABILITY.md`](Docs/PORTABILITY.md)。

## 使用流程

1. 保存面板出现时，SavePilot 可根据文件名和来源应用先给出初步路径；复制路径后可在系统保存面板按 `⌘⇧G` 快速跳转。
2. 文件写完后，递归文件系统监测会等待大小和修改时间稳定，再读取真实内容进行复核。
3. 启动后会主动发现 Desktop 与 Downloads 顶层已有的积压文件，先分析最近的一小批；“扫描全部现有文件”可一次加入更多文件。
4. 它优先检索配置的归档根目录，以及桌面/下载中已有文件夹的名称、文件名与格式画像；通用根目录本身不会伪装成“高匹配目录”。学习文件会进一步识别物理、数学、经济学等可复用学科；证据不足时才回退到“学习”。没有可靠匹配时，只有文件名或正文提供充分证据，或者相似主题已在 3 个不同文件中重复出现，才会建议新建稳定的主题目录；不会使用单个文件标题创建一文件一目录，且仍需用户确认。
5. 对 `hw3.pdf`、`Untitled.docx`、`scan001.pdf` 等低信息量名称，落盘后会结合正文给出可编辑的命名建议，并强制保留扩展名。例如 `hw3.pdf` 的正文是 AP Physics C 力学作业时，可建议 `AP物理C_力学_作业3.pdf`。用户接受或修改后的命名风格会作为本地个人训练数据。
6. 左侧建议队列可任意点选，不必按顺序处理。推荐路径和文件名均可直接修改；不存在的目标目录只会在确认后创建。你也可以使用目录选择器、保留原位或确认建议；移动和重命名支持撤销且绝不覆盖同名文件。

### 后台扫描与已处理文件

可以先让 SavePilot 扫描，再集中处理。完成首次设置后，macOS 原生版启动时驻留菜单栏，并显示待审核数量。点击「打开审核窗口」可查看队列，也可以从 Dock 或 Finder 再次打开运行中的 SavePilot。新发现的文件在后台排队，关闭审核窗口后也可以继续扫描。

从 `preview.13` 开始，确认保留原位、移动或改名成功后，桌面应用会在本机记住该文件的实际路径和版本。重新扫描或重启后，已经处理过的同一版本会被跳过。编辑后的文件、同名替换的新文件可以再次审核。原生版撤销移动后，恢复的文件也可以重新审核。

升级时，原生版会从旧移动历史中导入仍能与现有文件核对上的记录。旧版对「保留原位」缺少可靠的版本记录，这些文件在升级后可能还会出现一次。再次确认后即可记住。

## 文件夹主题审计

选择“检查文件夹归类…”后，SavePilot 会分析所选文件夹顶层最多 160 个普通文件和子文件夹，用本机分词与 TF-IDF 主题向量建立多数主题画像。子文件夹会递归抽取少量、格式多样的代表文件，并独立比较“父目录声明用途”与“子目录实际主题”。只有明显偏离的少数项目才会进入推荐列表，并获得一个排除原文件夹后的新存放路径。至少需要 5 个可分析项目；应用不会自动移动任何审计结果。

如果某个候选子文件夹本身内容匹配、只是上级目录放错，SavePilot 会保留这个候选并先生成一条“迁移整个文件夹”的独立建议，而不是直接拒绝路径。依赖文件会直接显示迁移后的正确目标；在文件夹建议确认或拒绝前，其确认按钮暂时停用。文件夹实际落地后（包括重名后缀），依赖文件路径会自动同步；若拒绝迁移，则回退到候选文件夹当前位置。

## 智能分析能力

- 文本与源码：按内容、文件名、UTType、语言和实体分析；Markdown 会剥离语法、YAML 头部及对话导出中的思考/工具调用记录，避免机器日志淹没正文。
- PDF：优先读取开头、正文中段和结尾的代表页，而不是只看前几页；扫描页使用 Apple Vision OCR。
- 图片：OCR、图像分类、条码/二维码、人脸数量及基础 EXIF 信息。
- DOCX、PPTX、XLSX：直接解析 OpenXML 内容；Pages、其他文档继续使用 Spotlight 与 Quick Look 兜底。
- 音视频：读取时长和 AVFoundation 元数据。
- ZIP/TAR/GZ：读取归档目录清单，不解压到磁盘。
- 其他任意格式：至少使用 UTType、文件魔数、文件名、系统元数据和 Quick Look 预览进行判断。
- 分类：内置双语关键词与 Natural Language 语义向量；自动模式在兼容系统上可使用 Apple Foundation Models；也可连接本机 Ollama。
- 层级学科识别：当前文件有充分证据时，从“学习”下继续区分物理、数学、统计、经济学、计算机、化学、生物、地理、历史和语言；个人画像只可以打破接近平局，不能凭空推断学科。
- 内容感知命名：从学科、课程、单元、文档类型与作业编号组成可检索文件名；仅对低信息量原名主动建议，且需要人工确认。
- 个性化：从已有文件夹按“近期 + 历史跨度 + 格式多样性”抽样读取真实文件内容（不只看文件名）；主题不一致时自动扩展到最多 24 个文件，并以多数文件的主主题簇抑制离群项。每个文件同时形成连接目录、实体、关键词与格式的本地超边。最终通过正文主题、共享实体/关键词、文件名/目录名和格式习惯四路排序融合，并同时检查绝对证据、第一第二名差距和文件夹一致度；证据不足或候选接近时主动保留原位。索引使用对数词频抑制模板、日志及 JSON 重复字段的干扰，并同时覆盖常用大目录和近期建立的小目录。
- 文件关系图：跨 Desktop、Downloads 和归档根目录比较已整理与未整理文件；目录位置只是可纠正标签。启动时先按入口均衡、近期与历史跨度混合预读 96 个文件并开始出建议，再在后台扩充到 160–240 个文件并重新校准当前建议，而不是固定只取最近 80 个。同主题文件可先形成项目簇再共同选目录，词面相似但用途不同的文件形成困难负例并受到用途门控。
- 准确性保护：个人记忆按“目标目录 + 文件格式 + 内容主题”分别聚类，不会把同一目录中互不相关的主题合并成一条规则；明确拒绝会抑制相似建议。低一致度的混合项目目录不能只因为某一个参考文件相似而吸收新文件；带“提交/申报/竞赛”用途的项目目录及子目录必须在当前文件中找到项目锚点。同格式不再构成强证据；`images`、`data`、`output` 等项目内部通用目录必须有项目上下文才能被选中。已有个人记忆或本地 RAG 结论不会被只看到精简提示的大模型覆盖。
- 批次一致性：对名称相同、末尾编号不同的截图、扫描页和导出页，只有至少 4 个文件中出现 3 个以上高质量证据且 70% 指向同一项目时，才会统一项目路径，避免逐页 OCR 波动造成分散归类。

“支持所有格式”指任何普通文件都能被发现、获得元数据级建议并进入人工确认流程。加密文件、损坏文件或没有 Quick Look/Spotlight 支持的私有格式，无法保证提取其内部语义，但仍会基于格式、文件名及目录上下文推荐。

## 安装与首次设置

系统要求：macOS 14 或更高版本。

1. 打开安装好的 `SavePilot.app`，在菜单栏找到 SavePilot 图标。从源码构建时，应用位于 `dist/SavePilot.app`。
2. 在“设置”中选择监听目录与归档根目录。默认监听下载和桌面；也可选择“监听所有个人文件”。该模式永久排除 `~/Library`、隐藏目录、应用包、Photos/Music/TV 等受管理资料库内部文件、废纸篓和开发构建缓存。
3. 若要识别其他应用的系统保存面板，点击“辅助功能 → 授权”。
4. “完全磁盘访问”是可选项，仅在你主动加入受保护目录或 macOS 拒绝已选目录时需要。
5. 可选择登录时自动启动。先用一个无关紧要的测试文件验证你的目录设置。

macOS 的权限必须由用户在系统设置中明确批准，应用不会也不能绕过该机制。应用使用本地临时签名；如果重新构建，系统可能把它视为新版本并要求重新授权。

隐私说明见 [`PRIVACY.md`](PRIVACY.md)，安全报告方式见 [`SECURITY.md`](SECURITY.md)。

## 智能引擎模式

- **自动**：优先尝试 Apple Foundation Models；不可用时使用内置语义引擎。若本机已有 Ollama embedding 模型，也会在稀疏检索证据不足时用它召回候选，再交给目录主题、关系图、层级冲突和置信度门控复核。
- **Apple 本机模型**：显式使用兼容系统上的 Apple Foundation Models，失败后安全回退。
- **Ollama**：只连接 `127.0.0.1:11434`。高准确率配置使用 `qwen3-embedding:4b` 做批量语义召回、`qwen3:4b` 只重排最接近的少量候选；embedding 不会单独批准移动。两者各约 2.5 GB，建议预留约 6 GB 模型空间；未安装或服务离线时自动安全降级，不阻断保存流程。
- **DeepSeek API**：可选云端增强，默认模型 `deepseek-flash`。密钥在设置的隐藏输入框中启用，仅在本次运行中使用，退出后自动清除。默认仅发送文件名、类型、实体、目录末级名称和裁剪后的摘要，不上传原文件。
- **内置本地引擎**：完全离线、无额外依赖。

Apple、Vision、Natural Language、Spotlight 与 Quick Look 在本机处理文件，Ollama 连接本机回环地址。主动选择 DeepSeek API 后，用户可以选择是否发送最多 4,000 字符的详细内容。应用另会连接 GitHub 检查软件更新。

推荐的本地高准确率配置：

```bash
ollama pull qwen3-embedding:4b
ollama pull qwen3:4b
```

## 为什么不能真正改写每个应用的保存窗口

保存面板属于发起保存的应用，macOS 没有受支持的系统扩展点允许第三方安全地向所有应用的保存面板注入自定义控件。某些应用还使用自绘窗口、沙盒容器或自己的云端保存流程。

SavePilot 使用两层方案：辅助功能只读识别保存窗口并提供落盘前提示；FSEvents 在落盘后读取真实文件并给出最终建议。这覆盖通用“保存/另存为/下载”流程，同时不替其他应用点击按钮，也不读取密码框。

## 从源码构建与测试

需要 Swift 6 / Xcode Command Line Tools：

```bash
chmod +x Scripts/build-app.sh Scripts/run-self-test.sh Scripts/run-oracle-eval.sh
zsh Scripts/run-oracle-eval.sh
zsh Scripts/run-oracle-v2-eval.sh
PYTHONPATH=CrossPlatform/src python3 Training/hard_case_corpus.py
PYTHONPATH=CrossPlatform/src python3 Training/evaluate_hard_cases.py Training/generated/savepilot-hard-cases-v2.jsonl
PYTHONPATH=CrossPlatform/src python3 Training/train_embedding_relation.py Training/generated/savepilot-hard-cases-v2.jsonl
./Scripts/run-self-test.sh
./Scripts/build-app.sh
open dist/SavePilot.app
```

## 安全原则

- 默认只读分析；只有人工确认才创建目录或移动文件。
- 永不覆盖同名文件，冲突时自动添加序号。
- 撤销时若原位置出现同名文件，会停止而不是覆盖。
- 忽略系统缓存、浏览器/开发工具 profile、`~/Documents/Codex` 工作区、废纸篓、应用容器和常见临时文件，避免用噪声污染个人训练记忆。
- AI 返回的目录选择和新文件夹名会经过边界检查；不能把文件移出用户配置的归档根目录。
- 移动历史和学习规则保存在本机 UserDefaults 中。
- 确认、路径纠正和拒绝会形成结构化的本地个人训练样本（最多保留最近 2,000 条）；内容不会因学习功能上传云端，清除学习规则会一并删除样本。

## 项目结构

- `ContentExtractor.swift` / `AdvancedExtractors.swift`：多格式内容理解、OCR 与系统兜底。
- `FolderMonitor.swift`：递归 FSEvents 监测与写入稳定性判断。
- `SystemIntegration.swift`：保存面板只读识别与权限入口。
- `SuggestionEngine.swift` / `AppleFoundationRecommender.swift` / `OllamaRecommender.swift`：多级推荐引擎。
- `DeepSeekRecommender.swift`：可选云端分类，使用本次会话提供的密钥。
- `LearningStore.swift`：本机 RAG 式个人记忆、按主题分簇的正负反馈学习与新主题聚类门槛。
- `AcademicSubjectClassifier.swift` / `UserProfileStore.swift` / `FileNameSuggester.swift`：学科层级、渐进式个人画像与内容感知命名。
- `FolderKnowledgeIndex.swift` / `EvidenceRanker.swift`：自适应抽样真实内容，构建可增量更新的本地混合 RAG、知识图谱/超图主题索引，并执行多路排序融合与低置信度拒绝。
- `SeriesConsensus.swift`：对编号批次文件执行保守的项目级一致性校准。
- `DocumentRelationshipEngine.swift`：建立跨目录文件关系、识别可复用项目簇，并阻断困难混淆对。
- `FileMover.swift`：确认移动、冲突保护和撤销。

产品边界、评估方法和路线图见 [`Docs/PRD.md`](Docs/PRD.md)；困难样本、文件关系图与模型/API 取舍见 [`Docs/ACCURACY.md`](Docs/ACCURACY.md)。基础合成 Oracle 回归可用 `zsh Scripts/run-oracle-eval.sh`；全新且独立的对抗测试集可用 `zsh Scripts/run-oracle-v2-eval.sh`，它另外覆盖错文件名、OCR 噪声、发布顺序、关系硬负例和父子目录图。两者用于防止规则回退，不等同于真实个人文件的准确率。
