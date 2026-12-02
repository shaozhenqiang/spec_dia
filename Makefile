.RECIPEPREFIX := >

SHELL := /bin/bash
GO ?= go
LINTER ?= golangci-lint
MODULES := ./pkg/diameter ./services/api ./services/fuzzer
LIB_MODULES := ./pkg/diameter
APP_MODULES := ./services/api ./services/fuzzer

.PHONY: help
help:
> @echo "spec_dia - targets"
> @echo "  build       编译所有模块"
> @echo "  check-env   检查本机开发环境（Go / golangci-lint / Docker / Python / Node）"
> @echo "  test        运行所有测试"
> @echo "  test-race   竞态检测"
> @echo "  lint        golangci-lint"
> @echo "  fmt         gofmt"
> @echo "  vet         go vet"
> @echo "  run-api     启动控制面"
> @echo "  run-fuzzer  启动 fuzzer"
> @echo "  docker-up   启动基础设施（需要 Docker）"
> @echo "  docker-down 停止基础设施"

.PHONY: check-env build test test-race fmt vet lint
check-env:
> @./scripts/check-env.sh $(ARGS)

build:
> @for m in $(LIB_MODULES); do echo "== $$m"; (cd $$m && $(GO) build ./...) || exit 1; done
> @for m in $(APP_MODULES); do echo "== $$m"; (cd $$m && $(GO) build -o bin/ ./...) || exit 1; done

test:
> @for m in $(MODULES); do echo "== $$m"; (cd $$m && $(GO) test ./...) || exit 1; done

test-race:
> @for m in $(MODULES); do echo "== $$m"; (cd $$m && $(GO) test -race ./...) || exit 1; done

fmt:
> @for m in $(MODULES); do (cd $$m && $(GO) fmt ./...) || exit 1; done

vet:
> @for m in $(MODULES); do (cd $$m && $(GO) vet ./...) || exit 1; done

lint:
> @for m in $(MODULES); do echo "== $$m"; (cd $$m && $(LINTER) run ./...) || exit 1; done

.PHONY: run-api run-fuzzer
run-api:
> cd services/api && $(GO) run ./cmd/api

run-fuzzer:
> cd services/fuzzer && $(GO) run ./cmd/fuzzer

.PHONY: docker-up docker-down
docker-up:
> docker compose -f deploy/docker/docker-compose.yml --env-file deploy/docker/.env up -d

docker-down:
> docker compose -f deploy/docker/docker-compose.yml --env-file deploy/docker/.env down
