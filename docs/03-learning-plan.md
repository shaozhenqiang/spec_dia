# 学习周期与过关标准

> 原则：**可以慢，但不跳过。** 每个里程碑必须走完完整学习周期、达到过关标准，才进入下一阶段。
>
> 配套：[开发指南](02-development-guide.md)｜[架构设计](01-architecture.md)

## 1. 总原则

1. **六步学习周期**：每个里程碑都完整走一遍「学 → 练 → 设计 → 实现 → 验证 → 复盘」。
2. **过关制**：每个里程碑有明确的 exit criteria，全部满足才进入下一阶段。
3. **问题不积压**：没弄懂的问题写进 `docs/notes/questions.md`，下一次学习先解决。
4. **代码要能讲清**：每个模块都要能在 5 分钟内向别人解释设计、取舍和风险。
5. **AI 辅助要留痕**：AI 生成的样板/测试要标注，核心逻辑自己 review。
6. **每周复盘**：`docs/devlog/YYYY-MM-DD.md`，记录完成、坑、指标、下周计划。

## 2. 六步学习周期

| 步骤 | 做什么 | 产出 |
|---|---|---|
| **学** | 读规范/论文/官方文档，做笔记 | `docs/notes/YYYY-MM-DD-<topic>.md` |
| **练** | 手算/手解/抓包/最小 demo，不写业务代码 | 练习记录 + 可运行的小例子 |
| **设计** | 写设计笔记 + ADR，明确接口与验收 | `docs/adr/XXXX-*.md` |
| **实现** | TDD，小步提交，每个 PR 只做一件事 | 代码 + 测试 |
| **验证** | 跑验收测试、做演示、长跑/压测 | 验收记录 + 截图/指标 |
| **复盘** | devlog：完成、坑、指标、下周计划 | `docs/devlog/YYYY-MM-DD.md` |

**练习的要求**：必须动手，不能只看。例如 M1 要手工解析一个真实 CER 的十六进制，M2 要手工构造 5 种畸形报文并观察目标行为。

## 3. 里程碑学习目标与过关标准

### M0 工程骨架（第 1 周）

**学习目标**

- 理解 Go workspace（`go.work`）与多模块仓库
- 会写 Makefile 管理多模块
- 理解 CI 的 lint/test/build 三件套
- 理解 `.golangci.yml` 常用 linter 的作用

**必读**

- `go help work`
- Makefile 基础（目标、变量、`.RECIPEPREFIX`）
- golangci-lint 文档的 linter 列表

**练习**

- 手写一个临时 module，加入 `go.work`，验证 workspace 生效
- 故意写一个未使用变量 / 未处理错误，跑 `make lint` 看报什么
- 解释 `go.work` 删掉后 `go build ./...` 会发生什么

**产出**

- 仓库骨架、Makefile、CI、lint 配置、ADR 模板

**过关标准**

- [ ] `make build` 通过
- [ ] `make test` 通过（含 `-race`）
- [ ] `make lint` 零告警
- [ ] `make vet` 通过
- [ ] CI 在 GitHub 上全绿
- [ ] 能解释 `go.work`、Makefile、CI 每个文件的作用
- [ ] 写了第一篇 devlog

**环境说明**

- 本机暂无 Docker，`docker-compose.yml` 先写好，M3 前解决 Docker 依赖（安装 Docker 或改用用户态 PostgreSQL/NATS）。
- 这不影响 M0-M2：M2 只需要 Go + 一个本地目标进程。

### M1 Diameter 编解码（第 2-4 周）

**学习目标**

- 掌握 RFC 6733 消息头、AVP、数据类型
- 理解 24 位长度、4 字节对齐、Vendor-ID、M/V/P 标志位
- 理解 CER/CEA 握手流程
- 会用 Wireshark 解析 Diameter

**必读**

- RFC 6733 §3（消息头）、§4（AVP）、§5（命令）、§6（错误处理）
- RFC 6733 附录示例报文
- Wireshark Diameter 解析器使用

**练习**

- 从 Wireshark 抓一个 CER，**手工逐字节标出**所有字段和 AVP
- 手写一个 AVP（如 Origin-Host）的十六进制，用 Wireshark 验证
- 手算一条消息的 Message Length 和 AVP 填充

**产出**

- `pkg/diameter`：Header/AVP/Message、Encode、Decode（严格/宽松）、字典
- golden tests、round-trip tests、Go 原生 fuzz
- freeDiameter 联调程序（完成 CER/CEA）

**过关标准**

- [ ] 单测 + fuzz 全绿，`go test -fuzz=FuzzDecode -fuzztime=60s` 不 panic
- [ ] 与 freeDiameter 完成 CER/CEA，拿到合法 CEA
- [ ] 能画出消息头/AVP 布局，解释每个字段
- [ ] 能解释：为什么 AVP 填充不计入长度？V=0 时 Vendor-ID 是否存在？
- [ ] 写了 M1 学习笔记 + devlog

### M2 模糊测试引擎 v1（第 5-7 周）

**学习目标**

- 理解变异、语料、结果分类、崩溃证据链
- 掌握 Diameter 连接生命周期（CER/CEA 前置）
- 会做最基本的模糊测试判定（超时/RST/退出码/日志）

**必读**

- AFLNet 论文（重点：状态机、覆盖反馈思想）
- boofuzz 文档（看它如何组织 target/monitor）
- `target/vulnd` 的代码（故意写错的服务器）

**练习**

- 手工构造 5 种畸形报文（长度越界、非法 flag、未知 AVP、Grouped 嵌套、截断），观察 `vulnd` 行为
- 用 `strace`/`dmesg` 观察一次崩溃（如果是本地进程）
- 手写一个最小 TCP 客户端，完成 CER/CEA

**产出**

- `services/fuzzer`：transport、连接管理、变异器接口 + 6 个变异器、runner、结果分类、target monitor
- `target/vulnd`
- artifacts（JSONL + 原始报文）

**过关标准**

- [ ] 稳定打崩 `vulnd`，崩溃证据链完整
- [ ] 同一 seed 重跑结果一致
- [ ] 连续跑 1 小时，goroutine/内存平稳
- [ ] 限速、并发可配置
- [ ] 写了 M2 学习笔记 + devlog

### M3 控制面 + 前端（第 8-10 周）

**学习目标**

- REST API 设计、JWT、WebSocket
- Vue 3 组合式 API、组件化、ECharts
- 前后端联调、错误处理、状态管理

**必读**

- Vue 3 官方文档（重点：Composition API、Pinia、Router）
- Element Plus / ECharts 快速上手
- JWT 基础

**练习**

- 用 curl 走通所有 API
- 手写一个 Vue 页面，用 WebSocket 显示实时计数
- 手写一个登录 + token 存储

**产出**

- `services/api`：Campaign/Target/Finding API、JWT、WebSocket
- `web`：Dashboard、Campaign 列表/详情、Findings、Corpus、Targets
- 全栈 docker-compose（或本地进程编排）

**过关标准**

- [ ] 网页创建 campaign → worker 启动 → 实时统计刷新 → 停止
- [ ] 刷新页面状态不丢
- [ ] 前端能展示一条 finding 的请求 hex + AVP 树 + 目标日志
- [ ] 写了 M3 学习笔记 + devlog

### M4 语料 / 状态机 / 去重（第 11-13 周）

**学习目标**

- 语料格式与版本化、pcap 导入
- Diameter 对端状态机、非法状态转移
- 崩溃去重指纹设计
- 黑盒覆盖率特征

**必读**

- RFC 6733 §5（CER/CEA/DWR/DWA/DPR/DPA）
- AFLNet 状态机建模部分
- Wireshark/tshark 导出 Diameter 消息

**练习**

- 从 pcap 中提取 10 条 Diameter 消息并转成项目语料格式
- 手推 3 种非法状态转移（Idle 发 DWR、Open 后重发 CER、重放 E2E-ID）
- 手工设计一个去重指纹，验证同一 bug 不同触发只算 1 条

**产出**

- 语料管理 + pcap 导入
- 状态机变异器
- findings 去重
- 黑盒覆盖率统计

**过关标准**

- [ ] 三类变异（字节/结构/状态机）齐全
- [ ] 状态机能触发 `vulnd` 的不同 bug 路径
- [ ] 重复崩溃只算 1 条 finding
- [ ] 覆盖率统计可在前端查看
- [ ] 写了 M4 学习笔记 + devlog

### M5 LLM 集成（第 14-17 周）

**学习目标**

- Prompt 设计、JSON Schema 结构化输出
- LLM Provider 抽象、缓存、成本控制
- 用 Go 编解码器校验 LLM 输出

**必读**

- OpenAI 兼容 API 文档（chat completions / structured output）
- vLLM 或 Ollama 文档
- ChatAFL 论文（LLM 用于协议模糊测试）

**练习**

- 手写 prompt 生成 5 个 CER 种子，用 codec 校验，统计通过率
- 手写 prompt 对一条 finding 做归因，人工评估准确性
- 记录一次调用的 token/耗时

**产出**

- `services/ai`：FastAPI + Provider 抽象
- 规范→语法、种子生成、变异建议、崩溃归因
- 缓存 + 成本统计 + prompt 版本管理

**过关标准**

- [ ] LLM 种子通过 codec 校验率 ≥ 80%
- [ ] 相比手写种子，AVP/command 覆盖率有可测量提升
- [ ] triage 结果人工抽检可用，且不阻塞主流程
- [ ] 记录了模型/prompt 版本、token 成本
- [ ] 写了 M5 学习笔记 + devlog

### M6 ML 集成（第 18-20 周）

**学习目标**

- 特征工程、GBDT 二分类、异常检测
- 训练/验证切分、数据泄漏
- 模型版本化与离线/在线评估

**必读**

- scikit-learn / LightGBM 文档
- 异常检测基础（Isolation Forest）
- 评估指标：AUC、Precision@K

**练习**

- 从历史 campaign 提取特征，训练一个 baseline
- 故意制造数据泄漏，观察指标虚高
- 用 Isolation Forest 检测一条异常响应

**产出**

- 特征提取、打分模型、异常检测、语料最小化
- 离线评估 + 在线调度

**过关标准**

- [ ] 打分模型 AUC / Precision@K 达到可解释水平
- [ ] 调度后 time-to-first-crash 有改善（或如实报告无改善）
- [ ] 模型版本化，实验可复现
- [ ] 写了 M6 学习笔记 + devlog

### M7 部署与高可用（第 21-23 周）

**学习目标**

- Docker 多阶段构建、镜像瘦身
- K8s 基本对象、Helm chart
- 高可用模式：多副本、PDB、持久化、故障恢复

**必读**

- k3s 文档
- Helm 官方指南
- Prometheus Operator / ServiceMonitor

**练习**

- 手写一个多阶段 Dockerfile，比较镜像大小
- 手写一个最小 Helm chart
- 杀 worker/API Pod，观察任务恢复

**产出**

- 全部服务的 Dockerfile + Helm chart
- 监控面板 + 告警
- 混沌测试脚本

**过关标准**

- [ ] `docker compose up` 一键起全栈
- [ ] `helm install` 到 k3s 成功
- [ ] 杀 worker 不丢任务；杀 API 前端自动重连
- [ ] dashboard 能看到吞吐/延迟/错误率
- [ ] 写了 M7 学习笔记 + devlog

### M8 实验与论文（第 24-28 周）

**学习目标**

- 实验设计、变量控制、统计检验
- 学术写作：问题、贡献、评估、有效性威胁

**必读**

- 目标期刊/会议的论文结构
- 实验方法学基础（mean±std、显著性检验）

**练习**

- 复现一组 baseline 实验
- 手画累积崩溃曲线
- 写 1 页论文提纲并找导师/同学评审

**产出**

- 实验脚本 `make experiment`
- 原始数据、配置、图表
- 论文初稿

**过关标准**

- [ ] 实验一键复现（固定 seed/模型/prompt 版本）
- [ ] 对比 + 消融齐全，指标定义清晰
- [ ] 论文初稿完成并通过导师评审
- [ ] 答辩能讲清设计、实现、实验和局限

## 4. 学习记录模板

### 4.1 学习笔记 `docs/notes/YYYY-MM-DD-<topic>.md`

```markdown
# 主题

## 我学了什么

- ...

## 我的理解（用自己的话）

- ...

## 动手练习

- 练习内容：
- 结果：
- 截图/数据：

## 疑问

- ...

## 下一步

- ...
```

### 4.2 问题清单 `docs/notes/questions.md`

```markdown
# 未解决问题

| 编号 | 问题 | 状态 | 备注 |
|---|---|---|---|
| Q001 | ... | 待解决 | ... |
```

规则：每次学习开始前先扫一遍问题清单；解决了就标记并写一句结论。

## 5. 每周节奏建议（10-15 小时）

| 时间 | 内容 |
|---|---|
| 2h | 学：读规范/论文/文档，做笔记 |
| 2h | 练：手算/抓包/最小 demo |
| 6h | 实现：TDD，小步提交 |
| 2h | 验证 + 复盘：跑验收、写 devlog |
| 每周日 | 复盘 + 下周计划（30 分钟） |

不要把时间全花在写代码上。**练习和复盘是学习周期的一部分，不能省。**

## 6. 当前状态

- [x] M0 骨架已搭建（2026-12-01）
- [ ] M0 过关检查
- [ ] M1 开始前：确认 Docker 方案（M3 前解决即可）

## 7. 过关检查表用法

每个里程碑结束时，逐条勾选第 3 节的过关标准：

1. 全部勾选 -> 写 devlog，进入下一阶段。
2. 有未勾选项 -> 不进入下一阶段，先补齐。
3. 遇到环境/外部阻塞 -> 记录到问题清单，调整计划，但不跳过学习内容。
