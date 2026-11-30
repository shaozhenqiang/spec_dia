# spec_dia 架构设计

> 状态：草案 v0.1 ｜ 最后更新：2026-12-01

## 1. 系统定位

spec_dia 是一个面向 **Diameter 协议**的智能模糊测试系统：

- **协议级**：对消息头、AVP 结构、数据类型做结构感知变异
- **状态机级**：对 CER/CEA、DWR/DWA、DPR/DPA 的连接与会话状态机做序列变异
- **智能增强**：LLM 负责规范解析、种子生成、崩溃归因；ML 负责用例打分、异常检测、语料最小化
- **工程化**：Go 高性能引擎 + Python AI 服务 + Vue 前端 + Docker/K8s 部署

## 2. 设计目标

| 目标 | 说明 |
|---|---|
| 可发现 | 能发现内存安全、状态机、解析器逻辑等缺陷 |
| 可度量 | 覆盖率、吞吐、time-to-first-crash 可量化，支撑论文实验 |
| 可扩展 | 变异器、AI 能力、目标类型均插件化 |
| 低延迟 | 热路径（fuzzer ↔ target）无 AI 参与 |
| 高可用 | 控制面无状态、任务持久化、可水平扩展 |
| 可复现 | 随机种子、配置、原始报文、提示词版本全部留痕 |

## 3. 非目标

- 不做通用协议 fuzzer
- 不做漏洞利用（exploit）
- 不追求覆盖所有 Diameter 应用（先 Base + S6a/Gx）
- 不做商业级多租户

## 4. 总体架构

```
                        ┌──────────────────────────────┐
                        │   Web UI (Vue 3 + TS)        │
                        │ 仪表盘 / 任务编排 / 崩溃分析    │
                        └──────────────┬───────────────┘
                                       │ HTTPS / WebSocket
                        ┌──────────────▼───────────────┐
                        │  Control Plane API (Go)       │
                        │  REST · JWT · 任务编排 · 查询   │
                        └──────┬───────────────┬────────┘
                               │               │
                   ┌───────────▼───┐     ┌─────▼─────────────┐
                   │ NATS JetStream │     │ PostgreSQL         │
                   │ 任务队列 / 事件 │     │ 元数据 / 任务 / 崩溃 │
                   └───────┬───────┘     └───────────────────┘
                           │
       ┌───────────────────┼─────────────────────┐
       │                   │                     │
┌──────▼─────────┐ ┌───────▼──────────┐ ┌────────▼─────────┐
│ Fuzzer Workers │ │ AI Service       │ │ Target Monitor   │
│ (Go × N 副本)   │ │ (Python FastAPI) │ │ (DaemonSet/边车)  │
│ 编解码/变异/收发 │ │ LLM + ML         │ │ 崩溃/日志/覆盖率   │
└──────┬─────────┘ └──────────────────┘ └────────┬─────────┘
       │ Diameter (TCP/TLS)                      │ Docker/K8s API
┌──────▼─────────────────────────────────────────▼──────────┐
│ Target Pool: freeDiameter / Open5GS / DUT（隔离命名空间）      │
└────────────────────────────────────────────────────────────┘
        ┌────────────────────────────────────────────┐
        │ 可观测性: Prometheus + Grafana + ClickHouse │
        └────────────────────────────────────────────┘
```

## 5. 组件职责

| 组件 | 技术 | 职责 |
|---|---|---|
| Control Plane API | Go + Gin | REST/WebSocket、Campaign 编排、Target/Corpus/Finding 管理、JWT 鉴权 |
| Fuzzer Worker | Go | Diameter 编解码、变异器、连接池、收发、结果分类、事件上报 |
| Target Monitor | Go DaemonSet/边车 | 容器/Pod 退出、日志、core dump、资源指标、可选覆盖率采集 |
| AI Service | Python FastAPI | LLM：规范→语法、种子生成、变异建议、崩溃归因；ML：打分、异常检测、语料最小化 |
| Web | Vue 3 + TS + Element Plus + ECharts | 任务向导、实时监控、崩溃三审、语料浏览、覆盖率热力图 |
| NATS JetStream | 事件/任务总线 | 任务解耦、事件持久化、削峰 |
| PostgreSQL | 元数据库 | Campaign、Target、Corpus、Finding、用户 |
| ClickHouse | 事件分析 | 高基数测试事件、时序统计（MVP 可先用 PostgreSQL/Parquet） |
| Prometheus + Grafana | 监控 | 吞吐、延迟、错误率、资源 |

## 6. 核心数据流

### 6.1 启动 Campaign

```
Web  -> API : POST /api/v1/campaigns/{id}/start
API  -> DB  : campaign.status = starting
API  -> NATS: jobs.campaign.start {campaign_id}
Worker <- NATS : 消费任务，抢占租约
Worker -> DB : campaign.status = running
Worker -> Target: 建连 + CER/CEA
Worker -> NATS: events.campaign.status
API <- NATS : 聚合 -> WebSocket -> Web 实时刷新
```

### 6.2 模糊测试循环（热路径）

```
loop until stopped:
  seed   = corpus.Next()
  msg    = mutator.Mutate(seed)          // 结构感知 / 字节 / 状态机
  raw    = diameter.Encode(msg)
  resp   = client.RoundTrip(raw, timeout)
  result = classify(resp, err)
  reporter.Emit(result)                  // 批量异步上报
  if result.Crash { emit finding }
```

### 6.3 崩溃处理（异步）

```
Finding 入库 -> NATS events.finding -> AI Service triage（LLM）
-> 更新 finding（分类/去重键/根因假设/严重级别）-> Web 展示
```

## 7. 技术选型

| 领域 | 选型 | 备选 | 理由 |
|---|---|---|---|
| 控制面 | Go + Gin | Echo / go-zero | 生态成熟、轻量、团队熟悉 |
| 编解码 | 手写 pkg/diameter | go-diameter | 模糊测试需要构造非法报文，库会替你“修正” |
| 任务/事件 | NATS JetStream | Kafka / Redis Streams | 低延迟、轻量、支持持久化与租约 |
| 元数据 | PostgreSQL + sqlc | MySQL / ent | 类型安全 SQL、迁移简单 |
| 事件分析 | ClickHouse | TimescaleDB | 高基数写入与聚合（后期） |
| AI 服务 | Python FastAPI | Go 调用 API | LLM/ML 生态在 Python |
| LLM | OpenAI 兼容 API / vLLM / Ollama | - | 先 API 起步，接口抽象可切换 |
| ML | LightGBM / scikit-learn | XGBoost | 训练快、可解释、部署轻 |
| 前端 | Vue 3 + TS + Vite | React | 上手快、组件库成熟 |
| UI | Element Plus + ECharts | Ant Design Vue | 后台与图表场景成熟 |
| 部署 | Docker Compose（dev）+ Helm（prod） | - | 开发轻量、生产可扩展 |
| 监控 | Prometheus + Grafana + Loki | - | 标准云原生栈 |

## 8. 数据模型（草案）

```
users(id, username, password_hash, role, created_at)

targets(id, name, host, port, transport, tls, auth_config, version, labels, created_at)

campaigns(id, name, status, target_id, strategy, config_jsonb,
          seed, started_at, finished_at, created_by)

corpora(id, campaign_id, name, raw_bytes, avp_tree_jsonb, source,
        score, created_at)

test_cases(id, campaign_id, corpus_id, mutator, raw_bytes, hash,
           outcome, latency_ms, created_at)

findings(id, campaign_id, test_case_id, type, severity,
         response_bytes, target_logs, stacktrace,
         dedupe_key, llm_analysis_jsonb, status, created_at)

events(id, campaign_id, type, ts, payload_jsonb)   -- 高频，后期进 ClickHouse

coverage(id, campaign_id, ts, avp_codes, command_codes, flags, state_transitions)
```

## 9. API 与消息契约

### 9.1 REST

```
POST   /api/v1/auth/login
GET    /api/v1/targets
POST   /api/v1/targets
GET    /api/v1/campaigns
POST   /api/v1/campaigns
POST   /api/v1/campaigns/{id}/start
POST   /api/v1/campaigns/{id}/stop
GET    /api/v1/campaigns/{id}/stats
WS     /api/v1/campaigns/{id}/ws
GET    /api/v1/corpus?campaign_id=
POST   /api/v1/corpus/import
GET    /api/v1/findings?campaign_id=&status=
POST   /api/v1/findings/{id}/triage
```

### 9.2 内部 AI 接口

```
POST /internal/v1/ai/generate-seeds
POST /internal/v1/ai/suggest-mutations
POST /internal/v1/ai/triage
POST /internal/v1/ai/score
```

### 9.3 NATS Subjects

```
jobs.campaign.start
jobs.campaign.stop
events.testcase          # 高频，批量
events.finding
events.target.health
events.campaign.status
```

## 10. 非功能设计

### 10.1 低延迟

- 热路径全 Go：goroutine-per-connection、连接池、sync.Pool 缓冲区、批量事件上报
- Diameter 为请求/响应型，吞吐受目标 RTT 限制 -> 用并发连接数换吞吐，目标单 worker >= 3k msg/s
- NATS JetStream 毫秒级投递；AI 调用全部异步，绝不阻塞收发循环
- SLO：API p99 < 200ms；事件端到端 p99 < 100ms；控制面操作不阻塞 fuzzer

### 10.2 高可用

- 控制面无状态 -> 多副本 + HPA
- JetStream 持久化 + 消费租约：worker 崩溃后任务可恢复（at-least-once + 幂等键）
- PostgreSQL 主从 + 定期备份；NATS 3 节点集群
- K8s：fuzzer 与 target 分命名空间 + NetworkPolicy；PDB；Target Monitor 用 DaemonSet
- 个人项目可先单节点 k3s，但架构上不留单点

### 10.3 可观测性

- Metrics：fuzzer_messages_total、fuzzer_latency_seconds、findings_total、
  campaign_active、worker_goroutines、nats_pending
- Tracing：OpenTelemetry（API -> NATS -> Worker）
- Logs：结构化 JSON -> Loki
- Dashboards：吞吐/延迟/错误率/覆盖率/崩溃趋势

### 10.4 安全与隔离

- 目标只允许白名单地址，禁止对公网地址模糊测试
- Target 独立命名空间/网络，崩溃不影响控制面
- 密钥放 K8s Secret / .env，不入库
- JWT + 简单 RBAC（admin/viewer）

## 11. ADR 索引

| 编号 | 决策 | 状态 |
|---|---|---|
| ADR-001 | 手写 Diameter 编解码，而非直接使用第三方库 | 采纳 |
| ADR-002 | NATS JetStream 作为任务/事件总线 | 采纳 |
| ADR-003 | LLM/ML 不进入热路径 | 采纳 |
| ADR-004 | 先 TCP/TLS，SCTP 延后 | 采纳 |
| ADR-005 | 先黑盒反馈，覆盖率插桩作为增强项 | 采纳 |
| ADR-006 | 前端 Vue 3 + Element Plus | 采纳 |
| ADR-007 | 单体仓库（monorepo） | 采纳 |

## 12. 待确认

- [ ] 主要目标：freeDiameter 是否可白盒插桩？
- [ ] LLM：API 优先还是本地 GPU 优先？
- [ ] 部署：现成 K8s 集群还是单机 k3s？
- [ ] 论文实验的目标数量与运行时长预算
