# spec_dia 开发指南

> 目标读者：项目开发者（本人）｜ 状态：v0.1 ｜ 最后更新：2026-12-01
>
> 配套文档：[架构设计](01-architecture.md)

## 0. 总策略：Walking Skeleton + 垂直切片

不要先把所有基础设施搭完再写业务。正确顺序是：

1. **先打通一条最短的端到端链路**：能建任务 -> 能发一条畸形报文 -> 能判定目标是否崩溃 -> 能在网页上看到结果。
2. **再沿三个维度增强**：变异能力（字节 -> 结构 -> 状态机）、观察能力（响应 -> 日志 -> 覆盖率）、智能能力（规则 -> LLM -> ML）。
3. **每个阶段必须可演示、可验收**，避免“写了三个月还跑不起来”。

三个“先”原则：

- **先 TCP/TLS，后 SCTP**（Go 的 SCTP 生态弱，别一开始就陷进去）
- **先黑盒反馈，后插桩覆盖率**（freeDiameter 插桩作为增强项）
- **先 API 调用，后本地模型**（LLM Provider 抽象，随时可切换）

一条铁律：**LLM/ML 永远不进入 fuzzer ↔ target 的同步链路**，只做离线种子生成、批量变异建议、崩溃归因。

## 1. 前置知识与学习路径

| 领域 | 最低要求 | 推荐资源 |
|---|---|---|
| Diameter 协议 | 消息头、AVP、CER/CEA、DWR/DWA、Result-Code | RFC 6733（重点 §3、§4、§5、§6）；Wireshark Diameter 解析器 |
| Go | goroutine/channel、net、testing、context | Effective Go、Go 官方博客、`go test -fuzz` |
| 模糊测试 | 变异、语料、覆盖反馈、状态机 | AFLNet 论文（S&P 2020）、boofuzz 文档、ChatAFL 论文 |
| Python | FastAPI、pydantic、异步 | FastAPI 官方文档 |
| LLM | Prompt、结构化输出、JSON Schema | OpenAI/DeepSeek 文档、vLLM/Ollama 文档 |
| ML | 特征工程、GBDT、异常检测 | scikit-learn、LightGBM 文档 |
| 前端 | Vue 3 组合式 API、TypeScript、ECharts | Vue 3 官方文档、Element Plus |
| 部署 | Docker 多阶段构建、K8s 基本对象、Helm | k3s 文档、Helm 官方指南 |

## 2. 路线图总览

| 阶段 | 周期 | 目标 | 验收标准 |
|---|---|---|---|
| M0 | 第 1 周 | 工程骨架、CI、本地环境 | `make test` 通过，`docker compose up` 起基础组件 |
| M1 | 第 2-4 周 | Diameter 编解码 + 握手 | 与 freeDiameter 完成 CER/CEA，golden tests 通过 |
| M2 | 第 5-7 周 | 模糊测试引擎 v1 + 崩溃检测 | 能稳定打崩 `target/vulnd`，产物可复现 |
| M3 | 第 8-10 周 | 控制面 API + Web v1 | 网页建任务、看实时统计、停止任务 |
| M4 | 第 11-13 周 | 语料管理 + 状态机序列 + 去重 | 三类变异齐全，findings 自动去重 |
| M5 | 第 14-17 周 | LLM：规范->语法/种子 + 崩溃归因 | LLM 种子通过编解码校验，triage 可用 |
| M6 | 第 18-20 周 | ML：打分 + 异常检测 + 语料最小化 | 调度收益可量化 |
| M7 | 第 21-23 周 | K8s/Helm + 高可用 | 杀 worker 不丢任务，监控齐全 |
| M8 | 第 24-28 周 | 对比实验 + 论文 | 实验脚本一键复现，数据/图表齐全 |

业余节奏（每周 10-15 小时）大约 6 个月；全职可压缩到 3-4 个月。

## 3. M0 工程骨架（第 1 周）

### 3.1 任务

- 安装：Go 1.23+、Python 3.11+、Node 20+、Docker、Make、golangci-lint
- 环境自检：`make check-env`（`scripts/check-env.sh`，检查 Go 版本/workspace/编译测试、golangci-lint、Docker、Python、Node、端口与网络）
- 建立目录结构与 `go.work`
- `Makefile`：`check-env / dev / test / lint / build / docker-up / docker-down`
- `docker-compose.yml`：postgres、nats（先只起基础设施）
- GitHub Actions：lint + test + build（仓库是 public，Actions 可用）
- ADR 模板 `docs/adr/0000-template.md`

本机安装速查（Ubuntu 22.04；装完用 `make check-env` 复核，每条告警都带修复提示）：

```bash
# golangci-lint（与 CI 同版本）；$(go env GOPATH)/bin 必须在 PATH 中
go install github.com/golangci/golangci-lint/v2/cmd/golangci-lint@v2.15.0

# Docker + Compose v2（需要 sudo）；加入 docker 组后要重新登录
sudo apt install -y docker.io docker-compose-v2
sudo usermod -aG docker $USER
# Docker Hub 直连不通时配置镜像加速
sudo tee /etc/docker/daemon.json >/dev/null <<'EOF'
{ "registry-mirrors": ["https://docker.m.daocloud.io", "https://docker.1ms.run", "https://docker.xuanyuan.me"] }
EOF
sudo systemctl restart docker && docker run --rm hello-world

# Python：本机已有 miniconda，给项目建独立环境（AI 服务 M5 才用到）
conda create -n spec_dia python=3.12 && conda activate spec_dia

# Node：仓库根目录有 .nvmrc，nvm 会按它选择版本
nvm install   # 首次；之后进入仓库执行 nvm use
```

### 3.2 目录结构

```
spec_dia/
├── docs/                 # 需求、架构、ADR、实验报告
│   └── adr/
├── services/
│   ├── api/              # Go 控制面
│   ├── fuzzer/           # Go 模糊测试引擎
│   └── ai/               # Python FastAPI（LLM/ML）
├── pkg/diameter/         # 共享 Diameter 编解码库
├── target/vulnd/         # 故意写错的 Diameter 服务器（CI/演示用）
├── web/                  # Vue 3 前端
├── deploy/
│   ├── docker/
│   └── k8s/
├── scripts/
├── go.work
├── Makefile
└── README.md
```

`go.work`：

```
go 1.23

use (
    ./pkg/diameter
    ./services/api
    ./services/fuzzer
)
```

### 3.3 验收

- `make test` 全绿
- `docker compose up -d postgres nats` 后 `pg_isready` / `nats server check` 正常
- CI 在 GitHub 上跑通

### 3.4 坑

- 不要在 M0 就接前端和 AI 服务，先把 Go 模块和 CI 跑顺。
- `go.work` 不要提交 `go.work.sum` 以外的本地路径泄漏；模块用 `replace` 或 workspace 引用。

## 4. M1 Diameter 编解码（第 2-4 周）

这是整个系统最核心、最值得手写的部分。**不要直接用现成库做编码器**——库会替你“修正”非法字段，而模糊测试恰恰需要构造非法报文。可以用 `go-diameter` 做参考和交叉验证。

### 4.1 必读规范

- RFC 6733 §3（消息头）、§4（AVP）、§5（CER/CEA/DWR/DWA/DPR/DPA）、§6（错误处理）
- RFC 6733 附录中的示例报文（可直接做成 golden test）
- 3GPP TS 29.272（S6a）——后期扩展时再读

### 4.2 报文格式

消息头（20 字节）：

```
 0                   1                   2                   3
 0 1 2 3 4 5 6 7 8 9 0 1 2 3 4 5 6 7 8 9 0 1 2 3 4 5 6 7 8 9 0 1
+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+
|    Version    |               Message Length                    |
+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+
|R P E T|       |               Command Code                      |
+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+
|                          Application-ID                        |
+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+
|                     Hop-by-Hop Identifier                      |
+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+
|                     End-to-End Identifier                      |
+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+
|                          AVPs ...                               |
+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+
```

- `R=0x80`（请求）、`P=0x40`（可代理）、`E=0x20`（错误）、`T=0x10`（可能重传）
- `Message Length` 为 24 位，包含 20 字节头
- 常用命令码：CER/CEA = 257，DWR/DWA = 280，DPR/DPA = 282

AVP 头：

```
 0                   1                   2                   3
 0 1 2 3 4 5 6 7 8 9 0 1 2 3 4 5 6 7 8 9 0 1 2 3 4 5 6 7 8 9 0 1
+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+
|                           AVP Code                             |
+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+
|V M P r r r r r|                 AVP Length                     |
+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+
|                      Vendor-ID (仅 V=1 时存在)                  |
+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+
|                         AVP Data ...                           |
+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+
```

- `V=0x80`、`M=0x40`（必填）、`P=0x20`（保护）
- `AVP Length` 为 24 位，含 8 字节 AVP 头 + 可选 4 字节 Vendor-ID + Data，**不含填充**
- 填充按 4 字节对齐：`pad = (4 - length%4) % 4`

数据类型（RFC 6733 §4.2）：OctetString、UTF8String、Unsigned32/64、Integer32/64、Enumerated、Address、Time、Grouped。

### 4.3 数据结构

```go
package diameter

type Header struct {
    Version       uint8
    Flags         uint8 // R=0x80, P=0x40, E=0x20, T=0x10
    Code          uint32
    ApplicationID uint32
    HopByHopID    uint32
    EndToEndID    uint32
}

type AVP struct {
    Code     uint32
    Flags    uint8 // V=0x80, M=0x40, P=0x20
    VendorID uint32
    Data     []byte
}

type Message struct {
    Header Header
    AVPs   []AVP
}
```

建议再提供 `Message.Raw()` 和 `Message.AVPath()`（用于去重与日志）。

### 4.4 编码规则

1. 先写 AVP，再回填 Message Length。
2. AVP 长度 = 8 + (V ? 4 : 0) + len(data)。
3. 数据按 4 字节补齐，但长度字段不含填充。
4. `Encode` 必须允许“故意非法”：例如 `AVP.Data` 长度与声明类型不符、`Header.Length` 由调用方覆盖。

```go
func Encode(m *Message) ([]byte, error) {
    buf := make([]byte, 0, 512)
    for _, a := range m.AVPs {
        buf = appendAVP(buf, a)
    }
    total := 20 + len(buf)
    // 写 20 字节头，length = total
    ...
}
```

### 4.5 解码规则（双模式）

```go
func Decode(b []byte, strict bool) (*Message, error) {
    if len(b) < 20 {
        return nil, ErrShortHeader
    }
    h := parseHeader(b[:20])
    if h.Length < 20 || int(h.Length) > len(b) {
        if strict { return nil, ErrBadLength }
        // 宽松模式：截断继续解析，记录错误
    }
    body := b[20:h.Length]
    for len(body) > 0 {
        if len(body) < 8 {
            if strict { return nil, ErrShortAVP }
            break
        }
        avp, n, err := decodeAVP(body, strict)
        if err != nil && strict { return nil, err }
        if n <= 0 { break }
        // 记录错误，继续
        body = body[n:]
    }
    return &Message{Header: h, AVPs: avps}, nil
}

func decodeAVP(b []byte, strict bool) (AVP, int, error) {
    avpLen := uint32(b[5])<<16 | uint32(b[6])<<8 | uint32(b[7])
    if avpLen < 8 || int(avpLen) > len(b) {
        return AVP{}, 0, ErrBadAVPLength
    }
    off := 8
    var vendor uint32
    if b[4]&0x80 != 0 {
        if avpLen < 12 { return AVP{}, 0, ErrBadAVPLength }
        vendor = binary.BigEndian.Uint32(b[8:12])
        off = 12
    }
    data := b[off:avpLen]
    pad := int((4 - avpLen%4) % 4)
    return AVP{Code: binary.BigEndian.Uint32(b[:4]), Flags: b[4],
               VendorID: vendor, Data: append([]byte(nil), data...)},
           int(avpLen) + pad, nil
}
```

**重点：解码器自身绝不能 panic。** 这是模糊测试工具的常见 bug——工具先崩了。用 Go 原生 fuzz 测试专门轰它：

```go
func FuzzDecode(f *testing.F) {
    f.Add([]byte{1, 0, 0, 20, 128, 0, 1, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0})
    f.Fuzz(func(t *testing.T, b []byte) {
        _, _ = Decode(b, false)
    })
}
```

### 4.6 AVP 字典

用 YAML 维护，启动时加载，避免硬编码：

```yaml
avps:
  - code: 1
    name: Session-Id
    type: UTF8String
    flags: M
  - code: 258
    name: Auth-Application-Id
    type: Unsigned32
    flags: M
  - code: 264
    name: Origin-Host
    type: UTF8String
    flags: M
  - code: 268
    name: Result-Code
    type: Unsigned32
    flags: M
commands:
  - code: 257
    name: CER
  - code: 280
    name: DWR
  - code: 282
    name: DPR
```

字典的作用：结构感知变异知道“这个 AVP 是什么类型”，才能做类型混淆、边界值、枚举替换。

### 4.7 测试策略

- **Golden tests**：RFC 示例 / Wireshark 抓包的十六进制，断言解码出的 AVP 树。
- **Round-trip**：`Decode(Encode(m))` 与 `m` 等价。
- **Go 原生 fuzz**：`go test -fuzz=FuzzDecode -fuzztime=60s ./pkg/diameter`。
- **跨实现验证**：用 `go-diameter` 或 Wireshark 解析你编码的报文，确保合法报文确实合法。

### 4.8 freeDiameter 联调

目标：本地 Docker 起一个 freeDiameter peer，Go 客户端完成一次 CER/CEA。

步骤：

1. 源码编译 freeDiameter（官方镜像可用性不稳定，建议自己写 Dockerfile）。
2. 写最小 `freeDiameter.conf`：`Identity`、`Realm`、`Port`、`ListenOn`、`No_TLS`（先明文 TCP）。
3. Go 客户端发 CER，必须带：
   - Origin-Host (264)、Origin-Realm (296)
   - Host-IP-Address (257)
   - Vendor-Id (266)
   - Product-Name (269)
   - Auth-Application-Id (258) = 0（Base 协议）
4. 断言收到 CEA，且 Result-Code = 2001（SUCCESS）或 2002？
   —— 实际以 freeDiameter 返回为准，把真实值写进测试。
5. 抓包用 Wireshark 确认报文结构。

### 4.9 验收

- `pkg/diameter` 单测 + fuzz 全绿
- 与 freeDiameter 完成 CER/CEA，日志能看到完整 AVP 树
- `go test -race ./...` 无数据竞争

### 4.10 坑

- Message Length / AVP Length 都是 **24 位**，别用 `uint16`。
- AVP 填充不计入长度字段。
- Vendor-ID 只有 V=1 时才存在。
- UTF8String 与 OctetString 的校验程度不同，模糊测试时要区分。
- Hop-by-Hop ID 与 End-to-End ID 的匹配规则：响应必须回显请求的 E2E ID。
- 不要用 `encoding/binary` 的 `Uint24`（不存在），自己拼或用 `binary.BigEndian.Uint32(b[5:8]) & 0xFFFFFF`。

## 5. M2 模糊测试引擎 v1（第 5-7 周）

### 5.1 传输层

- 先 TCP（明文），TLS 放到 M2 后期或 M4。
- 读消息：先读 20 字节头 -> 解析 Message Length -> 读剩余。
- 写消息：整包写出；注意部分写（`net.Conn.Write` 可能短写，循环直到写完）。
- 超时：连接超时、读写超时、单请求超时分开配置。

### 5.2 连接生命周期与响应关联

Diameter 要求一条连接上先完成 CER/CEA，才能发应用消息。设计一个 `Conn`：

```go
type Conn struct {
    c       net.Conn
    nextE2E uint32
    pending map[uint32]chan *Message
}

func (c *Conn) RoundTrip(ctx context.Context, req *Message) (*Message, error) {
    id := atomic.AddUint32(&c.nextE2E, 1)
    req.Header.EndToEndID = id
    ch := make(chan *Message, 1)
    c.pending[id] = ch
    defer delete(c.pending, id)

    raw, _ := Encode(req)
    if _, err := c.c.Write(raw); err != nil {
        return nil, err
    }
    select {
    case resp := <-ch:
        return resp, nil
    case <-ctx.Done():
        return nil, ctx.Err()
    }
}
```

- 启动一个 reader goroutine：循环 `Decode`，按 E2E ID 投递到 `pending`。
- `nextE2E` 用原子自增，避免竞争。
- 连接断开时关闭所有 pending channel，让调用方拿到错误。
- 先做“单连接串行”，跑通后再做连接池 + 并发。

### 5.3 变异器

统一接口，便于组合与注册：

```go
type Mutator interface {
    Name() string
    Mutate(m *diameter.Message, rnd *rand.Rand) *diameter.Message
}
```

M2 先实现 6 个：

| 变异器 | 作用 |
|---|---|
| `BitFlip` | 随机翻转 1~8 位 |
| `ByteReplace` | 随机字节替换为边界值（0x00/0x01/0x7f/0x80/0xff） |
| `LengthCorrupt` | 篡改 Message/AVP Length（±1、设为 0、设为最大） |
| `AVPDrop` | 删除随机 AVP（含必填 AVP） |
| `AVPDuplicate` | 复制/重排 AVP |
| `DictionaryValue` | 用字典中的枚举/边界值替换 AVP Data |

每个变异器都要**可单独测试**：给定固定 seed，输出确定。

### 5.4 运行循环

```go
func (r *Runner) Run(ctx context.Context) error {
    for ctx.Err() == nil {
        seed := r.corpus.Next()
        msg := r.mutator.Mutate(seed, r.rnd)
        raw, err := diameter.Encode(msg)
        if err != nil {
            continue // 故意非法导致编码失败，记录即可
        }
        start := time.Now()
        resp, err := r.client.RoundTrip(ctx, raw)
        outcome := classify(resp, err)
        r.reporter.Emit(Result{
            Mutator: r.mutator.Name(),
            Raw:     raw,
            Outcome: outcome,
            Latency: time.Since(start),
            Err:     errString(err),
        })
        if outcome == OutcomeCrash {
            r.reporter.EmitFinding(...)
        }
    }
    return nil
}
```

- 限速：`time.Ticker` 或令牌桶，支持 `--rate`。
- 并发：先单 goroutine，再按连接数扩展。
- 随机性：`rand.New(rand.NewSource(seed))`，seed 写进 campaign 配置，保证可复现。

### 5.5 结果分类

```go
type Outcome int

const (
    OutcomeOK Outcome = iota
    OutcomeDiameterError // Result-Code 3xxx/4xxx/5xxx
    OutcomeTimeout
    OutcomeConnReset
    OutcomeMalformed
    OutcomeCrash
)
```

- Diameter 错误码本身不是 bug，但**异常分布**（突然大量 5012）值得记录。
- 超时/连接重置需要区分“目标崩了”和“网络抖动”，靠 Target Monitor 交叉验证。
- 所有结果都落 JSONL，哪怕是无 outcome，也要能复现。

### 5.6 崩溃检测与目标生命周期

MVP 阶段最简单可靠的方式：**把目标作为子进程跑**（本地开发）或 **Docker 容器**（CI/生产）。

```go
type TargetMonitor interface {
    Healthy(ctx context.Context) bool
    Events(ctx context.Context) <-chan TargetEvent
}

type TargetEvent struct {
    Type     string // "exit", "restart", "oom", "log"
    ExitCode int
    Log      string
    TS       time.Time
}
```

- 子进程：`cmd.Wait()` 拿退出码，`stderr` 实时读。
- Docker：`docker inspect` 看状态/重启次数，`docker logs` 看日志。
- **目标崩溃后必须重启并等待健康**，否则后续全是噪声。这是长跑稳定性的关键。
- 判定崩溃需要“证据链”：请求报文 + 响应/错误 + 目标退出码 + 日志片段。

### 5.7 产物落盘

M2 不用数据库，直接写文件，结构清晰即可：

```
artifacts/<campaign_id>/
├── manifest.json       # 配置、seed、目标版本、开始/结束时间
├── results.jsonl       # 每条测试的结果
├── findings/
│   ├── <hash>.json     # 崩溃详情
│   └── <hash>.bin      # 原始请求
└── target.log
```

M3 再把元数据迁到 PostgreSQL；JSONL 保留，方便论文复现。

### 5.8 验收

- `target/vulnd`（故意写错的 Diameter 服务器）被稳定打崩
- 同一 seed 重跑，结果一致（可复现）
- 连续跑 1 小时不崩、不泄漏（goroutine/内存平稳）

`target/vulnd` 示例：读取消息头后直接 `buf[20:msgLen]` 切片，不校验 `msgLen`，超长即 panic。它同时是 CI 的确定性测试目标。

### 5.9 坑

- 不要把“超时”直接当崩溃；先用 Monitor 交叉验证。
- 连接池里的连接状态要标记（是否完成 CER/CEA）。
- 目标重启期间要暂停发送，否则全是连接错误。
- 限速器别用 `time.Sleep` 粗暴实现，用令牌桶。
- 结果上报要批量 + 异步，别在收发循环里写数据库。

## 6. M3 控制面 + 前端（第 8-10 周）

### 6.1 API

按架构文档的 REST 契约实现，优先级：

1. `POST /campaigns`、`POST /campaigns/{id}/start|stop`
2. `GET /campaigns`、`GET /campaigns/{id}/stats`
3. `GET /findings`
4. `GET/POST /targets`

鉴权先用 JWT（登录 -> token -> 中间件校验），单用户即可，别过度设计 RBAC。

### 6.2 数据库

- PostgreSQL + `sqlc`（类型安全）或 `pgx` 手写。
- 迁移用 `goose` 或 `golang-migrate`。
- 表结构见架构文档 §8；MVP 可以把 `events` 留在 JSONL，不落库。

### 6.3 NATS

- `jobs.campaign.start`：API 发布，Worker 消费。
- `events.testcase`：Worker 批量发布，API 聚合。
- `events.finding`：触发 AI triage（M5 接入）。
- 用 JetStream 的 durable consumer，保证 worker 重启后继续消费。

### 6.4 前端页面

| 页面 | 内容 |
|---|---|
| Dashboard | 活动任务数、总消息数、发现数、吞吐曲线 |
| Campaign 列表 | 状态、目标、开始时间、操作（启动/停止） |
| Campaign 详情 | 配置、实时统计（WebSocket）、worker 列表 |
| Findings | 表格 + 详情抽屉（请求 hex、AVP 树、目标日志、triage 结果） |
| Corpus | 语料列表、解析后的 AVP 树、导入 pcap |
| Targets | 增删改查、健康状态 |

技术要点：

- Vite + Vue 3 + TypeScript + Pinia + Vue Router。
- Element Plus 做布局/表格/表单，ECharts 做实时曲线。
- WebSocket 用原生 API 或 `reconnecting-websocket`。
- 先做静态页面 + mock 数据，再接真实 API。

### 6.5 验收

- 网页上创建 campaign -> worker 启动 -> 实时曲线刷新 -> 停止 -> 状态正确。
- 刷新页面后状态不丢（数据在 PG）。
- `docker compose up` 一键起全栈（api + fuzzer + web + postgres + nats + vulnd）。

### 6.6 坑

- 前端不要一开始就做权限/主题/国际化，先跑通业务。
- WebSocket 断线重连要处理，否则页面假死。
- API 和 Worker 的时间统一用 UTC，展示时再转本地时区。

## 7. M4 语料 / 状态机 / 去重（第 11-13 周）

### 7.1 语料格式与导入

语料同时保留“原始字节 + 解析后的树”：

```json
{
  "id": "seed-001",
  "name": "valid-cer",
  "source": "handwritten",
  "raw_hex": "010000...",
  "avp_tree": [
    {"code": 264, "name": "Origin-Host", "type": "UTF8String", "value": "client.example"}
  ],
  "tags": ["cer", "base"]
}
```

导入来源：

- 手写（最可控）
- RFC 示例
- Wireshark 抓包（用 `gopacket` 或 `tshark -T json` 导出 Diameter 消息）
- LLM 生成（M5）

### 7.2 状态机模型

Diameter 连接状态机（简化）：

```
Idle --CER--> CER-Sent --CEA--> Open
Open --DWR--> (DWA)--> Open
Open --DPR--> DPR-Sent --DPA--> Closed
```

```go
type PeerState int

const (
    StateIdle PeerState = iota
    StateCERSent
    StateOpen
    StateDPRSent
    StateClosed
)
```

状态机变异器：

- 在非法状态发命令（Idle 直接发 DWR、Open 后重发 CER）
- 重放旧消息（E2E ID / Hop-by-Hop ID 复用）
- 并发会话竞争（同一 Session-Id 多连接）
- 乱序 DPR/DPA

这一层往往能发现纯报文变异发现不了的逻辑漏洞，是论文的重要差异点。

### 7.3 去重

多级指纹，避免过粗/过细：

```
fingerprint = sha256(
    target_version + "|" +
    crash_type + "|" +
    stack_top_3_frames + "|" +
    avp_path + "|" +
    mutator
)
```

- 先按 `crash_type + stack_top` 粗去重，再按 `avp_path` 细分。
- 去重结果存 `findings.dedupe_key`，列表默认折叠重复项。
- LLM 可以辅助归类，但**最终判定用确定性指纹**，避免幻觉。

### 7.4 覆盖率

MVP 用黑盒特征覆盖：

- 命中的 AVP code 集合
- 命中的 command code 集合
- 命中的 flag 组合
- 状态机转移边

可选增强（M4 后期/M8）：

- freeDiameter 用 AFLnet 风格插桩，采集边覆盖。
- 或用 eBPF/uprobes 采集关键函数命中（成本较高）。

### 7.5 验收

- 语料能导入/导出/版本化。
- 状态机序列能触发 `vulnd` 的另一类 bug（与纯字节变异不同的路径）。
- 同一崩溃重复触发只算 1 条 finding。

### 7.6 坑

- 状态机变异需要“连接上下文”，不能无状态地随机发。
- 覆盖率采集不要影响热路径太多（<5% 开销）。
- 去重键里不要放时间戳、campaign_id 这类不稳定字段。

## 8. M5 LLM 集成（第 14-17 周）

### 8.1 服务结构

```
services/ai/
├── app/
│   ├── main.py          # FastAPI 入口
│   ├── providers.py     # OpenAI 兼容 / Ollama / vLLM 抽象
│   ├── schemas.py       # pydantic 模型
│   ├── prompts.py       # 模板
│   ├── validators.py    # 调用 Go 编解码服务校验
│   └── routers/
│       ├── seeds.py
│       ├── mutations.py
│       └── triage.py
├── tests/
└── pyproject.toml
```

### 8.2 Provider 抽象

```python
class LLMProvider(Protocol):
    def complete(self, system: str, user: str, *, json_schema: dict) -> dict: ...
```

- 先接 OpenAI 兼容 API（DeepSeek/Qwen/OpenAI 都兼容），配置 `base_url` + `api_key`。
- 本地用 vLLM 或 Ollama 时，只换 `base_url`，业务代码不动。
- 统一记录：模型名、temperature、prompt 版本、耗时、token 数。

### 8.3 三个核心能力

**a) 规范 -> 语法**

输入 RFC 6733 相关章节，输出结构化 AVP/命令定义（JSON Schema 约束）。人工抽检后再入字典。

**b) 种子生成**

Prompt 示例：

```
你是 Diameter 协议专家。请基于给定的 AVP 字典，为命令 CER 生成 20 个种子。
只输出 JSON，符合以下 schema：
{
  "seeds": [
    {
      "name": "string",
      "command": "CER",
      "avps": [{"code": 264, "name": "Origin-Host", "type": "UTF8String", "value": "string"}],
      "intent": "string"
    }
  ]
}
```

**c) 崩溃归因**

输入：请求 hex + 解析后的 AVP 树 + 响应 + 目标日志 + 栈。
输出：`{crash_type, suspected_component, root_cause_hypothesis, dedupe_key, severity, next_steps}`。

### 8.4 结构化输出与校验

- 用 JSON Schema / `response_format` 约束输出。
- **LLM 生成的种子必须经过 Go 编解码器校验**：能编码 + 能解码 + 关键字段合法，否则丢弃或重试。
- 设置最大重试次数（如 3 次），避免死循环。
- temperature 0~0.3，保证可复现；记录 seed（如果 provider 支持）。

### 8.5 缓存与成本

- 缓存键：`hash(model + prompt_version + prompt)`，命中直接返回。
- 统计每次实验的 token 成本，论文里要报告。
- 批量请求（一次生成 20 个种子），减少调用次数。

### 8.6 验收

- LLM 种子通过率 >= 80%（能被编解码器接受）。
- 相比手写种子，AVP/command 覆盖率有可测量提升。
- triage 结果人工抽检准确率可接受，且不阻塞主流程。

### 8.7 坑

- LLM 会编造不存在的 AVP code / 类型，必须校验。
- 不要让 LLM 直接输出原始字节，输出结构化 JSON 再由 Go 编码。
- 不要在每次请求前调用 LLM——离线/批量。
- 记录 prompt 版本，否则实验不可复现。

## 9. M6 ML 集成（第 18-20 周）

### 9.1 特征工程

从消息树提取特征：

```python
features = [
    msg_len, avp_count, max_depth,
    unknown_avp_ratio, vendor_avp_ratio,
    flag_v, flag_m, flag_p,
    data_entropy, mutator_id,
]
```

标签：该测试用例是否触发 crash（1/0）。冷启动阶段用随机/启发式，积累数据后再训练。

### 9.2 打分模型

- LightGBM 二分类，输出崩溃概率。
- 用历史 campaign 数据训练；按时间切分 train/validation，避免泄漏。
- 线上服务：`POST /internal/v1/ai/score`，批量打分，返回排序。
- 调度：按分数排序取 top-k 变异，剩余配额随机，保证探索。

### 9.3 异常检测

- 每个 target 维护基线：响应延迟分布、Result-Code 直方图。
- Isolation Forest / 自动编码器，输入 `[latency, msg_len, avp_count, flags]`。
- 告警只作为“疑似”，最终由 crash 证据链确认。

### 9.4 语料最小化

- 特征聚类（KMeans/HDBSCAN）+ 覆盖率保留。
- 目标：语料减少 50% 以上，覆盖率下降 <5%。

### 9.5 评估

- 离线：AUC、Precision@K。
- 在线：time-to-first-crash、单位时间 unique crashes。
- 消融：去掉打分/异常检测/最小化，对比指标。

### 9.6 坑

- 训练数据分布和线上不一致（campaign 配置变了）。
- 别用未来信息做特征（数据泄漏）。
- 模型要版本化，实验记录模型版本。

## 10. M7 部署与高可用（第 21-23 周）

### 10.1 镜像

- Go：多阶段构建，`golang:1.23-alpine` -> `gcr.io/distroless/static`。
- Python：`python:3.11-slim` + uv/poetry，非 root 运行。
- Web：`node:20` 构建 -> `nginx:alpine` 托管。

### 10.2 Compose（开发）

- postgres、nats、api、fuzzer、ai、web、vulnd。
- 健康检查 + `depends_on: condition: service_healthy`。
- 数据卷持久化 PG/NATS。

### 10.3 Helm（生产）

- Deployment/Service/Ingress/ConfigMap/Secret。
- HPA（API）、PDB（API/Worker）、NetworkPolicy（隔离 target）。
- ServiceMonitor（Prometheus Operator）。
- 用 `k3s` 或 `k3d` 做单节点演示。

### 10.4 高可用验证

- 杀 worker Pod -> 任务被其他 worker 接管，不丢数据。
- 杀 API Pod -> 前端自动重连，campaign 继续跑。
- 重启 Postgres -> 任务状态可恢复。

### 10.5 验收

- `docker compose up` 一键起全栈。
- `helm install` 到 k3s 成功，dashboard 能看监控。
- 混沌测试通过（至少杀 worker/API 两种场景）。

### 10.6 坑

- 别把 target 和控制面放同一网络，崩溃/资源耗尽会影响控制面。
- Secret 不要写进 values.yaml，用 `--set` 或外部 secret。
- 镜像仓库选择国内可访问的（GHCR/Docker Hub 可能不稳定）。

## 11. M8 实验与论文（第 24-28 周）

### 11.1 实验矩阵

| 维度 | 取值 |
|---|---|
| 目标 | freeDiameter 已知漏洞版本（可加 `vulnd` 做补充） |
| 策略 | 随机变异 / 结构感知 / 结构感知 + 状态机 / LLM 辅助（本文） |
| 重复 | 每组 5 个随机种子 |
| 时长 | 每组 4 小时（可调整） |
| 指标 | unique crashes、time-to-first-crash、AVP/command/flag 覆盖率、吞吐、LLM 成本 |

规模控制：4 策略 x 5 种子 x 4 小时 = 80 小时，单机可承受。

### 11.2 指标定义

- **Unique crash**：按去重键统计。
- **Time-to-first-crash**：campaign 开始到首个 crash 的时间。
- **覆盖率**：黑盒特征覆盖（AVP code、command、flag、状态转移），有条件再加插桩边覆盖。
- **吞吐**：msg/s，排除目标重启时间。
- **AI 开销**：LLM 调用次数、token、成本、端到端延迟。

### 11.3 统计

- 每组报告 mean ± std。
- 组间比较用 Mann-Whitney U（非正态）或 t 检验（正态）。
- 画累积崩溃曲线（time vs unique crashes）。

### 11.4 论文结构

1. 引言（问题、贡献）
2. 背景（Diameter、模糊测试、LLM/ML）
3. 相关工作（AFLNet、boofuzz、ChatAFL 等）
4. 系统设计（架构、三层变异、AI 增强）
5. 实现（Go/Python、关键工程）
6. 实验（设置、结果、消融）
7. 讨论与有效性威胁
8. 总结与未来工作

贡献点建议：

- 面向 Diameter 的三层变异框架（字节/结构/状态机）
- LLM 辅助的规范->语法与种子生成
- ML 驱动的用例优先级与异常检测
- 可复现的实验框架与对比评估

### 11.5 复现包

- `make experiment` 一键跑完。
- 固定随机种子、模型版本、prompt 版本。
- 原始数据（JSONL）、配置、图表脚本全部入库。

## 12. 开发流程与习惯

### 12.1 Issue 驱动

- 每个任务一个 GitHub Issue，写清**验收标准**。
- 分支：`feat/<issue>-<short-name>`，短生命周期。
- PR 必须 CI 全绿 + 自测通过。
- 合并后关闭 Issue。

### 12.2 提交规范

- Conventional Commits：`feat:`、`fix:`、`docs:`、`test:`、`chore:`。
- 一次提交只做一件事，方便回溯。

### 12.3 测试策略

- 单元测试：table-driven，覆盖边界。
- Golden tests：codec 的十六进制向量。
- 集成测试：`testcontainers-go` 起 PG/NATS，compose 起 freeDiameter。
- 端到端：起 campaign -> 断言 `vulnd` 被打崩。
- `go test -race` 常态化。

### 12.4 Definition of Done

- 代码 + 测试 + lint 通过
- 文档/ADR 更新
- 本地可演示
- PR 合并、CI 绿

### 12.5 每周记录

每周写 200 字左右的开发日志（`docs/devlog/YYYY-MM-DD.md`）：

- 本周完成
- 遇到的坑
- 下周计划
- 关键指标/截图

这些日志是论文“实现过程”和“有效性讨论”的素材。

### 12.6 AI 辅助编程的边界

- 可以用 AI 写样板代码、测试、文档、脚本。
- 协议编解码、状态机、崩溃判定等核心逻辑必须自己理解并逐行 review。
- AI 生成的代码必须过测试；不要把不理解的安全相关代码直接合并。
- 记录哪些模块用了 AI 辅助，论文中可如实说明。

## 13. 常见坑清单

1. 一开始就搭全套微服务 -> 先 walking skeleton。
2. 过早做 SCTP/覆盖率 -> 先 TCP + 黑盒。
3. LLM 进热路径 -> 只做离线/批量。
4. 不存原始报文 -> 无法复现，论文站不住。
5. 连接状态没管好（CER 未完成就发应用消息）-> 误报。
6. 超时当崩溃 -> 用 Target Monitor 交叉验证。
7. 目标崩溃后不重启 -> 后续全是噪声。
8. 去重粒度不对 -> 过粗漏报、过细重复。
9. 随机种子不固定 -> 实验不可复现。
10. 解码器自身 panic -> 工具先崩，用 `go test -fuzz` 轰它。
11. 目标地址没白名单 -> 误打公网。
12. 实验配置不记录 -> 无法写论文。
13. 范围过大 -> 砍到 M1-M5 + 最小实验也能毕业。
14. 只写代码不写文档 -> 答辩讲不清。
15. 过早优化性能 -> 先跑通，再压测。

## 14. 学习资源

**协议**

- RFC 6733（Diameter Base Protocol）
- 3GPP TS 29.272（S6a/S13）、TS 29.212（Gx）、TS 32.299（Gy）
- Wireshark Diameter 解析器（抓包学习最佳）

**模糊测试**

- AFLNet: A Greybox Fuzzer for Network Protocols（IEEE S&P 2020）
- ChatAFL: Large Language Model for Protocol Fuzzing
- boofuzz 文档（baseline 工具）
- AFL / libFuzzer 文档（理解覆盖反馈）

**工程**

- Go: Effective Go、`go test -fuzz`、testcontainers-go
- Python: FastAPI、pydantic、LightGBM
- 前端: Vue 3 官方文档、Element Plus、ECharts
- 部署: k3s、Helm、Prometheus Operator

## 15. 第一周行动清单（M0）

| 天 | 任务 | 产出 |
|---|---|---|
| Day 1 | 安装 Go/Python/Node/Docker/Make/golangci-lint | 工具链可用 |
| Day 2 | 建目录结构、`go.work`、三个 Go 模块 `go mod init` | `go build ./...` 通过 |
| Day 3 | 写 `Makefile`、`.golangci.yml`、`.gitignore` 补充 | `make lint` 可用 |
| Day 4 | `docker-compose.yml` 起 postgres + nats，健康检查 | `make docker-up` 正常 |
| Day 5 | GitHub Actions：lint + test + build | CI 绿 |
| Day 6 | ADR 模板 + 第一篇 ADR（手写编解码） | `docs/adr/0001-*.md` |
| Day 7 | 写 `docs/devlog/` 第一篇，整理本周 | 可提交的 M0 |

M0 结束后，直接进入 M1：先写 `pkg/diameter` 的 Header/AVP 结构和编码器，再写解码器和 golden tests，最后联调 freeDiameter。

---

> 一句话总结：**先让一条畸形报文打崩一个目标，再让系统稳定地跑一万条，最后让 AI 告诉你下一条该发什么。**
