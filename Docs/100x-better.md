# 100x better

## preview.17 的三版本对照

**五项任务各做一次，合计中位耗时从优化前的 3014 ms、上一版的 1517 ms 降至 807 ms。** 按各项中位数之和计算，分别提速 **3.73 倍**（95% 配对重抽样区间 3.39–4.49）和 **1.88 倍**（1.71–2.62）。给每项倍率同等权重，几何平均分别为 11.86 倍和 2.99 倍。这组任务中首次处理四份混合文件占新版合计时间约 95%。整体尚未达到 100 倍。

| 离线任务，单位 ms | 优化前 preview.10 | 上一版 preview.16 | preview.17 | 相对上一版 |
|---|---:|---:|---:|---:|
| Mac 暖机短文本，入队至可审核 | 558.53 | 417.86 | 8.90 | 46.94× |
| Mac 首次分析，TXT、PDF、扫描 PDF、DOCX 全部可审核 | 1226.39 | 1046.93 | 766.92 | 1.37× |
| 跨平台普通文本 | 7.56 | 8.58 | 6.56 | 1.31× |
| 跨平台 10 份文件、60 个已索引目录 | 845.79 | 26.92 | 12.22 | 2.20× |
| 跨平台 400 MB 合成日志 | 375.63 | 16.71 | 12.84 | 1.30× |

实验先选定这五项，再用同一台 Apple M5、macOS 26.5.1、Swift 6.3.3、Python 3.13.14 交替执行三版。原生每项 9 轮，跨平台每项 12 轮。162 次正式计时全部保留。另有 9 次跨平台预热用于记录读取量和提取次数。每项在轮次内成对重抽样 5000 次。区间描述同机波动。跨平台普通文本相对优化前的区间为 0.98–1.59 倍，尚不能确认普遍提速。[逐项结果、每轮耗时、样本顺序和源码校验值](benchmarks/preview10-vs-preview16-vs-preview17.json)

Mac 从文件进入稳定队列或首次分析开始计时，到审核建议生成并记录诊断为止。暖机前已建立索引并处理一份预热文件。跨平台使用三个版本都有的桌面引擎命令，计至输出 JSON。两者均不计进程启动、文件写入等待、绘制界面、联网或人工操作。日志为重复文本，新版最多读取开头 4 MB 后抽样，未遍历全文。三个跨平台场景的进程峰值内存中位数比上一版增加约 1.9–2.1 MiB，日志场景依次为 427.07、43.52、45.38 MiB。

### 目录数量和重扫

以下扩展实验单独统计。每种场景 11 轮，另有 1 轮预热，每次启动新进程。引擎和整个 Python 进程各有独立计时。校验实际载入目录数和每次返回的全部字段。上一版与新版一致。对优化前版本，仅允许已知的英文作业改名差异。[各轮数据](benchmarks/preview17-portable-scale.json)

| 任务 | 比较版本 | 引擎耗时 | 含 Python 启动、导入、输出、退出 |
|---|---|---:|---:|
| 10 份文件、120 个目录 | .10 → .17 | 3093 → 16.9 ms（183×） | 3198 → 94.0 ms（34.0×） |
| 同一批文件和目录 | .16 → .17 | 45.4 → 16.9 ms（2.69×） | 163 → 94.0 ms（1.74×） |
| 审核扫描 10 份文件、60 个目录 | .16 → .17 | 27.7 → 15.2 ms | 130 → 84.2 ms |
| 审核扫描 100 份文件、500 个目录 | .16 → .17 | 1269 → 70.2 ms（18.1×） | 1362 → 140 ms（9.75×） |
| 10 份已处理文件、60 个目录，无落盘索引 | .16 → .17 | 31.9 → 3.37 ms | 138 → 68.4 ms |

已有索引、10 份已处理文件的重扫，首批 11 轮引擎中位数从 5.59 降至 3.84 ms，P95 从 8.47 增至 33.65 ms。该样本量下 P95 就是最大值。另做 [101 轮复测](benchmarks/preview17-rescan.json)，中位数从 5.34 降至 3.60 ms，P95 从 6.43 降至 4.75 ms。两次都未将已处理的原版本重新列入待确认队列。

### 归档质量与风险

- 固定回归集的 Mac 首选目录判对数依次为 16、35、35（共 35 例），跨平台为 19、30、32（共 32 例）。正序和倒序结果相同。开发时已知这两个跨平台漏判。新版在普通证据不足时，用已填写的出行字段识别登机牌，用具体实现细节识别代码评审。
- 另在规则冻结前留出 [20 个中英文易混淆样本](../CrossPlatform/tests/fixtures/travel-code-boundaries.json)，在空归档根目录首次评估后未据此调参。相对上一版，判对数从 10 升至 18，漏归从 9 减至 1，误归仍有 1 例。提到辅助方法和导入语句的代码评审被留在原位，包含 class 和 function 的消防规范评审被误归代码。已有目录里若有大量近似模板，历史相似度仍可能改变结果。[全部预测](benchmarks/preview16-vs-preview17-boundaries.json)
- Mac 研究项目与讲义回放两版均为 40/40，手动纠正记忆 12/12，新版迁移 12/12。这些条件重复使用相同 PDF。另测 16 份混合格式文件，两版均为 16/16。将 6 张图片各做 3 种清晰度，两版均为 10/18。极低清的 6 张均归入图片，另有 2 张应保留原位的图片误归。两版的目的地、建议名称、词汇恢复率在这两组格式测试中逐例一致。[分项记录](benchmarks/preview16-vs-preview17-replays.json)
- 以上均为合成数据和内置离线引擎。实际使用中，扫描件质量、项目目录结构、手动纠正记录和模型选择都会影响结果。每次移动或改名仍需用户确认。

### 实现与复测

单独测量 Mac 文件关系检索，在 128 份预提取的文档中发起 32 次查询，含第一次构建缓存的费用。7 轮交替回放中，主题与关联文件数量均匹配，耗时中位数从上一版 14.27 秒降至 0.55 秒（25.9 倍）。这项测试不计文件读取和界面，未并入前五项。[逐轮结果](benchmarks/preview16-vs-preview17-replays.json)

Mac 直接读取可用文本，扫描 PDF 仍走高精度 OCR，省去未使用的图片分类、人脸与条码检测。相同文件的分类、命名和新建目录判断共享证据。文件夹索引刷新会使预计算的向量失效。关系图在确认一项后保留其他连接，文档内容变化时重新计算相关特征。跨平台版只对可能影响结果的候选做目录校验，同时保留次选的分差判断。重扫时首次发现待审核文件才加载索引。

以下命令在 preview.17 仓库根目录运行，按一个基线与当前工作树复测。换用 `v1.2.0-preview.10` 可对照优化前版本。原始三方实验使用交替顺序，单独复测时耗时会波动。Mac 需要 Swift、PyMuPDF、Pillow 和 python-docx，另需本地 Git 历史包含两版基线。

```bash
zsh Scripts/run-self-test.sh
zsh Scripts/run-cross-platform-tests.sh
zsh Scripts/run-destination-eval.sh test
python3 Scripts/benchmark-native-review.py --baseline v1.2.0-preview.16 --pairs 9
python3 Scripts/benchmark-portable.py --baseline v1.2.0-preview.16 --rounds 12 --large-mb 400
python3 Scripts/benchmark-portable-scale.py --rounds 11
python3 Scripts/benchmark-portable-scale.py --rounds 101 --cases handled_60
python3 Scripts/evaluate-portable-destinations.py --baseline v1.2.0-preview.16
python3 Scripts/evaluate-portable-destinations.py --baseline v1.2.0-preview.16 --fixtures CrossPlatform/tests/fixtures/travel-code-boundaries.json
python3 Scripts/benchmark-research-routing.py --baseline v1.2.0-preview.16
python3 Scripts/evaluate-file-formats.py --baseline v1.2.0-preview.16
python3 Scripts/evaluate-file-formats.py --baseline v1.2.0-preview.16 --ocr-stress
python3 Scripts/benchmark-relationship-graph.py --baseline v1.2.0-preview.16 --peer-queries --count 128 --repeats 7
```

## preview.10 与 preview.15 的桌面对照

以优化前标签 `v1.2.0-preview.10` 为基线，分别运行同一组离线样本和配对计时。原生审核从文件进入稳定队列计到最后一条决定可读。跨平台批量扫描含 10 份文件和 60 个已建索引的目录。400 MB 合成日志使用重复文本构造，内存按进程峰值 RSS 计算。原生计时取 7 对中位数，跨平台取 11 对中位数。完整数据包含个案、每轮耗时和平台信息。[本轮原始结果](benchmarks/preview10-vs-preview15.json)

在 `v1.2.0-preview.15` 的源码目录运行以下命令可复测。

```bash
zsh Scripts/run-destination-eval.sh test v1.2.0-preview.10
zsh Scripts/run-destination-eval.sh test
python3 Scripts/evaluate-portable-destinations.py --baseline v1.2.0-preview.10
python3 Scripts/benchmark-native-review.py --baseline v1.2.0-preview.10 --pairs 7
python3 Scripts/benchmark-portable.py --baseline v1.2.0-preview.10 --rounds 11 --large-mb 400
```


基线为 `beb8234b6f470ea874ff36ab38ec262f713925c4`。本实验版同时评价目录首选决策、首条可操作建议的等待、批处理耗时、内存和错误归档带来的修正次数。“100x better”是版本名。各项倍率均有独立的计时范围和样本。

## preview.10 与 preview.12 直接对比

本轮分别运行了发布标签 `v1.2.0-preview.10`（`beb8234`）与 `v1.2.0-preview.12`（`96a2c2e`）的代码。两版使用同一台 Apple M5、macOS 26.5.1 和内置离线引擎。原生审核队列使用隔离目录与内存偏好设置，跨平台 PDF 提取使用相同的 pypdf 环境。下面的准确数按文件或案例计，重复计时不增加样本量。[逐例预测、每对计时与图比较次数](benchmarks/preview10-vs-preview12.json)

| 归档测试 | preview.10 | preview.12 | 判定条件 |
|---|---:|---:|---|
| 原生离线，35 个固定测试案例 | 16/35 | 35/35 | 两版可选的学科与通用目录完全相同。首选目录或保留原位须与标签一致。 |
| 上述案例中的九门学科 | 4/18 | 18/18 | 物理、数学、统计、经济学、计算机、化学、生物、历史、语言。每科只有 1–3 例。 |
| 上述案例中应保留原位 | 8/8 | 8/8 | 例如含学科关键词但用途不明确的材料。 |
| 跨平台，32 个固定诊断案例 | 19/32 | 30/32 | 多判对 11 例，未出现由对变错的案例。两版都漏归一份代码材料和一份登机材料。 |
| 真实地理 PDF，2 份练习及各自答案 | 原生 0/4，跨平台 0/4 | 原生 4/4，跨平台 4/4 | 空归档根目录。旧版两端都误归生物 1 份、保留原位 3 份。仅生成建议，样本来自同两章。 |

两个固定测试集用于跟踪已知边界。原生 35/35 与跨平台 30/32 在 `preview.11` 已经实现。真实 PDF 是触发 `preview.12` 修正的案例，这些结果无法估计任意新文档或各科用户文件的总体准确率。

| 计时或工作量 | preview.10 | preview.12 | 本轮观察 |
|---|---:|---:|---|
| 暖机后，稳定单文件进入原生队列至请求显示审核窗口 | 361.0 ms | 380.5 ms | 中位数增加约 19.5 ms。7 对中新版有 4 对较快。 |
| 原生冷启动，4 个混合文件至全部可审核 | 1,376.9 ms | 1,106.5 ms | 快约 1.24×。同批首选目录从 3/4 提升至 4/4。 |
| 跨平台引擎批量扫描 10 个文件 | 696.6 ms | 21.9 ms | 快约 31.8×。扫描范围含 60 个已索引目录。 |
| 跨平台引擎分析 400 MB 文本日志 | 305.7 ms | 13.9 ms | 进程峰值内存中位数从 424.4 降至 42.2 MiB。 |
| 原生关系图加入第 24 份文件，仅计算图更新 | 256.7 ms | 0.97 ms | 快约 265×，逐文件输出一致。 |
| 原生关系图加入第 200 份文件，比较文件对 | 19,900 次 | 199 次 | 一次配对回放。旧版按其全量循环的文件对数计算，新版读缓存计数器。 |

原生队列交替运行 7 对，暖机计时从稳定文件交付队列开始，到应用请求显示窗口为止。跨平台命令预热一轮，随后每项 11 对，以固定随机顺序运行两个版本，输出指纹一致。24 文件图更新测 7 对。图更新、批量处理和用户等待各有独立的计时范围。

以下命令使用本次文档提交中的测试工具。该提交的应用代码与 `v1.2.0-preview.12` 一致。先用第一行检查待测工作区，再运行对比。公开样本可复现，用户的 4 份原始 PDF 未随仓库发布。

```sh
git diff --exit-code v1.2.0-preview.12 -- Sources/SavePilot CrossPlatform/src
zsh Scripts/run-destination-eval.sh test v1.2.0-preview.10
zsh Scripts/run-destination-eval.sh test v1.2.0-preview.12
python3 Scripts/evaluate-portable-destinations.py --baseline v1.2.0-preview.10
python3 Scripts/benchmark-native-review.py --baseline v1.2.0-preview.10 --pairs 7
python3 Scripts/benchmark-portable.py --baseline v1.2.0-preview.10 --rounds 11 --large-mb 400
python3 Scripts/benchmark-relationship-graph.py --baseline v1.2.0-preview.10 --count 24 --repeats 7 --append-only
python3 Scripts/benchmark-relationship-graph.py --baseline v1.2.0-preview.10 --count 200 --repeats 1 --append-only
```

## preview.10 与 preview.11 的历史测量

## 归档决策

每个案例预先给出可接受目录或“保留原位”。弃答在应该归档时算错，选错目录也算错。以下测试覆盖不同组件和不同案例，同一案例会在消融或顺序测试中重复使用。

| 测试条件 | 基线正确数 | 新版正确数 | 观察 |
|---|---:|---:|---|
| 原生离线回退，35 个预先固定的合成困难案例 | 16/35 | 35/35 | 19 个旧错得到修正，0 个新增错误。涉及中英混排、英文技术词复数、法律或医疗文档提到学科内容。 |
| Python 归档，32 个定向诊断案例 | 19/32 | 30/32 | 11 个修正、0 个退步。可操作建议中的正确数从 14/25 升至 23/23。两个版本都漏掉一份代码审查笔记和一张登机牌。 |
| 原生实际文件提取至离线归档和命名，16 份独立生成的文件 | 16/16 | 16/16 | 涵盖文本 PDF、纯图片 PDF、PNG、DOCX 和 TXT。3 份扫描 PDF 均触发扫描件 OCR，3 张 PNG 均触发 Vision。建议文件名逐例一致。 |
| 本地文件夹索引，26 个保留查询，带超边 | 22/26 | 26/26 | 基线 4 次把模板误判为项目，置信度均为 0.94。新版均正确保留原位。 |

原生 35 例在开发前固定，属于针对性构造的题目。跨平台 32 例在规则设计后、首次运行对照前固定，属于诊断集。在各自样本内，重抽案例的配对 bootstrap 给出的准确率差值 95% 区间分别约为 +37.1 至 +71.4 和 +18.8 至 +50.0 个百分点。同一错误类型的样本彼此相关，不能由此推出个人档案总体准确率。按每个错误首选需要一次纠正来计算，跨平台诊断集由 13 次降至 2 次。尚无人工操作计时或独立真实用户标签。

## 哪些证据支持归档

| 决策条件 | 实验与产品行为 |
|---|---|
| 不同项目有近似词汇，但词语的共现关系不同 | 控制两个目录的词频完全相同。保留“同一份参考文件里出现了哪些词”后答对 6/6，去掉超边为 2/6，交换目录顺序后结果相同。 |
| 几乎每个目录都使用同一份表头 | 常见词即使出现在同一条超边上也容易误导。新版在多个目录共享所有已命中的词时，要求一个主题一致的目录包含唯一的文件内共现支持，否则弃答。 |
| 文档明确表达用途，但正文提及另一个学科 | 先保护合同、医疗等有直接证据的用途。后来的批量归组要重新核验被改动的每一份文件，包括已进入队列的文件。 |
| 图像或扫描文件有可读正文 | 清晰印刷体进入 Vision 后，可采用与文本相同的证据规则。本次真实格式回放使用清晰的合成页面，手写、多栏和严重损坏扫描仍需独立测试。 |
| 编号、同名作者、同词异义、无内容模板 | 文件名和共享词可能仅说明格式或来源。保留原位是有标签的决策。对通过 OCR 才能识别的专有名词，还需同时关注错误弃答。 |

在上述 26 个图检索案例中，原版去掉超边也答对 26 个。新版去掉超边答对 24 个，两个有价值的词语组合失去了依据。分别控制词频、共现和模板干扰，才能看出超图的增益和代价。

## 耗时和资源

测试机为 Apple M5、16 GB 内存、macOS 26.5.1。Swift 测量使用优化编译。绝对时间受本机负载、文件系统缓存和语言模型驻留状态影响。

| 任务和测量边界 | 基线 | 新版 | 结果 |
|---|---:|---:|---:|
| 普通文本，Python 桌面引擎命令解析到完整 JSON，中位数 | 7.05 ms | 5.87 ms | 1.20× |
| 含 10 份文件、60 个已索引目录的桌面扫描，中位数 | 699.06 ms | 21.77 ms | 32.11× |
| 同一条桌面路径，400 MB 日志，中位数 | 252.19 ms | 14.22 ms | 17.73× |
| 400 MB 日志，应用层文本读取量 | 800 MB | 4 MB | 200× |
| 400 MB 日志，进程峰值内存中位数 | 424.66 MiB | 42.05 MiB | 10.1× |
| 原生文件关系图，第 24 个文件到达时更新图，中位数 | 902.10 ms | 2.25 ms | 401× |
| 原生文件关系图，第 200 个文件到达时更新图，仅 1 次配对 | 19,900 次比较 | 199 次比较 | 100× |

桌面引擎每个场景有 21 对随机先后次序的进程，文件系统已预热。计时从引擎命令解析到输出 JSON，未包含 Python 进程启动和前端渲染。三个场景的完整输出哈希均逐次一致。p95 依次从 7.92、711.68、669.26 ms 变为 7.16、23.41、22.79 ms。按配对次序重抽样的中位数倍率区间依次为 [1.14, 1.26]、[30.84, 32.51]、[17.16, 20.45]。此前另一轮测试同一 400 MB 场景为 33.87×，与其他本机任务有重叠。表中采用最终源码的复测值。

24 文件图测试交替运行 7 对进程，检查初次建图、追加、不变、编辑、删除和重排后的目录、置信度、建目录标志及建议文件名。图缓存复用之前算过的文件特征与文件对关系。200 文件单次压力测试的图更新时间从 61.14 秒降至 24.96 ms。该耗时只覆盖图更新，比较次数可从队列长度直接复核。

## 试错记录

- 第一版跨平台目录范围核验在普通文本场景慢了约 1.3 ms。改为对入围目录和最终建议路径核验后，普通文本中位数也得到改善。
- 单纯按英文复数扩展证据曾把含有 military bases 的文本判为化学。收窄歧义词处理后重新核验了困难词形和已有 Oracle。
- 原生目录索引保存样本版本。未变化的目录可复用画像。相同路径、大小和修改时间下仍检查文件身份和纳秒级状态变化时间，测试包含原地改写、旧缓存升级和删除目录。用户主动重建时仍会全量提取。

## 本地模型与低质量扫描

用本机 `qwen3:4b` 和原生候选复核代码测试了 16 份有标签的合成文件。每份颠倒候选顺序再跑一次，共 32 项决策。旧模型复核答对 11/32，发出的 32 个具体目录中有 21 个错误。最初 6 份文件的两种顺序中，旧模型 12 次都自报 0.90 置信度，即使把国际象棋的 time bank 判为商业银行也是如此。

新版让模型返回可核对的目录名，并用本地检索独立支持该目的地。32 项中答对 24 项，给出的 8 个具体目录都正确，16 个应弃答案例全部弃答。代价是另外 8 个应归档案例也被保留原位，其中包括用同义表达描述银行业务的文件。最后加入的 4 个迁移案例、两种顺序，在冻结策略后评估，结果是 3/8 → 6/8。该实验向模型提供固定候选，仅评估复核决策。模型自报置信度不应被解释为正确概率。

另将 6 份印刷体文档各渲染为原尺寸、28% 和 10% 尺寸，再放大到相同画布。原尺寸和 28% 各有 5/6 首选正确，两个版本在最小尺寸下均为 0/6。以原文中至少四个字母的不同英文词计算，平均识别覆盖率从约 100% 降至 0%。观察到的失效方式是回退到“图片”这个格式目录，包括本应保留原位的空泛通知。可读扫描件的分数不能外推到这种不可读扫描件。

## 索引与集成回放

13 对交替运行，12 个目录共 96 份文本。进程内从持久化格式解码上一批画像后刷新，未变化场景中位数由 345.6 ms 降至 24.1 ms（14.3×）。修改一个目录后由 401.4 ms 降至 92.0 ms（4.36×）。冷建索引为 515.8 ms → 505.4 ms，本次没有观察到与热刷新相当的冷启动增益。初版额外检查文件版本后冷建略慢，第二版在挑选候选目录时提前结束计数，入围后才排序和抽样。

完整队列的回放揭示了单文件回退测试覆盖不到的误判：普通微观经济学习题因为包含“经济学、供需、题集”而进入具名竞赛目录。新版对单文件要求具名竞赛身份。跨文件关联允许没有赛名的竞赛练习由具名同伴佐证，同时要求前者有具体的竞赛用途信号。两端都增加回归检查。收紧条件一度使便携版已有的四项 OCR 换行测试退步，统一空白符后原有判断恢复。这些案例已用于修正，属于回归证据。

用隔离的临时目录、内存偏好设置和内置引擎做 7 对交替的 AppModel 回放。暖机后从稳定文件交付队列到请求显示审核窗口，中位数 954 → 582 ms（1.64×）。冷启动进入分析时开始计时，四文件混合批次的第一条建议为 1254 → 1074 ms，全部就绪为 2027 → 1570 ms（1.29×）。四份文件的正确目录由 3/4 升到 4/4，建议文件名逐例相同。样本是同一批文件重复七次，未测磁盘写入稳定等待、窗口绘制和人工确认。此集成场景用于发现和修正上述竞赛误判，不能充当独立准确率留出集。

## 隐私与回滚

原生 DeepSeek 的隐藏输入框仅为当前运行启用密钥。连接测试和云端分类使用同一份内存密钥，退出或点“清除本次密钥”后需重新输入。请求使用临时网络会话并关闭凭据存储和缓存。离线引擎和本机 Ollama 可以直接使用。

`before-100x-better` 是 GitHub 上的优化前分支，源提交为 `beb8234`。`100x-better` 为优化分支。可从任一工作区用以下命令在新目录检出基线，保留当前分支上的改动。

```sh
git worktree add --detach ../SavePilot-original beb8234b6f470ea874ff36ab38ec262f713925c4
```

## 复现

运行原生测试需要 macOS 和 Swift 工具链。格式及原生队列回放生成合成文件，Python 环境需要 PyMuPDF、python-docx 和 Pillow。可选本地模型复核需要 Ollama 和本机 qwen3:4b 模型。跨平台决定性测试直接使用标准 Python。

```sh
zsh Scripts/build-app.sh release
zsh Scripts/run-self-test.sh
zsh Scripts/run-oracle-eval.sh
zsh Scripts/run-oracle-v2-eval.sh
zsh Scripts/run-cross-platform-tests.sh
zsh Scripts/run-destination-eval.sh test beb8234
zsh Scripts/run-destination-eval.sh test
python3 Scripts/evaluate-portable-destinations.py
python3 Scripts/evaluate-file-formats.py
python3 Scripts/evaluate-file-formats.py --ocr-stress
zsh Scripts/run-hypergraph-ablation.sh test beb8234
zsh Scripts/run-hypergraph-ablation.sh test
zsh Scripts/run-hypergraph-ablation.sh mechanism
python3 Scripts/benchmark-native-review.py --pairs 7
python3 Scripts/benchmark-native-review.py --credentials-only
python3 Scripts/benchmark-portable.py --rounds 21
python3 Scripts/benchmark-index-refresh.py --pairs 13
python3 Scripts/benchmark-relationship-graph.py
python3 Scripts/benchmark-relationship-graph.py --count 200 --repeats 1 --append-only
zsh Scripts/run-model-rerank-cases.sh
```


## 研究资料和课程目录的混淆

在旧版中，一份正文包含 distribution 和 probability 的研究答辩稿可能被归入统计课程。第三条学科证据“抽样”来自 PDF 读取器记录的代表页选取方式。隔离读取记录解决了这一条假证据。只有进一步区分项目用途、已有目录的项目名和用户曾确认的同项目样本，才避免投到另一个竞赛目录，或把后续真正的统计讲义拉进研究项目。

下面的命令在 macOS 上生成匿名 PDF，运行两个版本的离线原生引擎。需要 Swift、Python、PyMuPDF，以及旧版 Git 标签。回放依次覆盖首次使用、一次或三次纠正、没有目录索引的自定义项目名，以及升级后重新载入旧版学习记录。不同场景复用了相同文件，各组分母应分别解读。

```sh
python3 Scripts/benchmark-research-routing.py --output /tmp/savepilot-research-routing.json
```

[研究资料专项逐例结果](benchmarks/preview15-vs-preview16-research.json) · [完整版本对照](benchmarks/preview10-vs-preview16.json)

跨平台桌面引擎另外回放了 19 种文件与目录组合。两版各答对 12 项和 19 项。测试包括两份课程笔记都反复讨论概率分布的目录、没有对应项目的答辩稿和竞赛训练题。这组案例在诊断过程中使用过。[跨平台逐项结果](benchmarks/preview15-vs-preview16-portable-research.json)
