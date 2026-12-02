# spec_dia

面向 Diameter 协议的智能模糊测试系统（Spec-driven Diameter Fuzzing）。

Go 高性能协议引擎 + Python AI 服务（LLM/ML）+ Vue 3 前端 + Docker/K8s 部署。
个人项目，同时作为毕业设计。

## 文档

- [架构设计](docs/01-architecture.md)
- [开发指南](docs/02-development-guide.md)
- [学习周期与过关标准](docs/03-learning-plan.md)

## 技术栈

| 层 | 技术 |
|---|---|
| 协议引擎 / 控制面 | Go、Gin、PostgreSQL、NATS JetStream |
| AI 服务 | Python、FastAPI、LLM（OpenAI 兼容 API / vLLM / Ollama）、LightGBM |
| 前端 | Vue 3、TypeScript、Vite、Element Plus、ECharts |
| 部署 | Docker Compose（开发）、Kubernetes + Helm（生产） |
| 可观测性 | Prometheus、Grafana、Loki |

## 快速开始

```bash
# 检查本机环境（Go / golangci-lint / Docker / Python / Node，可选依赖缺失只告警）
make check-env            # 传参：make check-env ARGS="--quick --no-network"

# 构建 / 测试 / lint
make build
make test
make lint

# 启动控制面（M0 只有健康检查）
make run-api
curl http://localhost:8080/healthz

# fuzzer（M0 仅 usage）
make run-fuzzer
```

基础设施（需要 Docker，M3 前解决）：

```bash
cp deploy/docker/.env.example deploy/docker/.env
make docker-up
```

## License

MIT
