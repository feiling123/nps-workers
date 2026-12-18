export GOCACHE ?= $(CURDIR)/build/go-cache
.PHONY: check preview
check:
	test -z "$$(gofmt -l cmd internal npc)"
	go vet ./...
	go test -count=1 -cover ./...
	python3 -B -m unittest discover -s cloud/tests -v
	mkdir -p build
	go build -o build/agent-preview ./cmd/agent
	python3 -B -m cloud.demo > build/demo.json
	build/agent-preview -devices 30 -demo-audit < build/demo.json > build/dashboard.html
	grep -q "版本冲突" build/dashboard.html
	node --check scripts/filter-test.mjs
	node scripts/filter-test.mjs build/dashboard.html

preview:
	mkdir -p build
	python3 -B -m cloud.demo > build/demo.json
	go run ./cmd/agent -devices 5 -demo-audit < build/demo.json > build/dashboard.html

.PHONY: worker-check macos-preview verify
worker-check:
	python3 -B scripts/release-check.py --worker-metadata
	cd cloud/worker && node_modules/.bin/tsc && npm test

macos-preview: preview
	sh macos/build.sh

# R12K：离线功能（笔记、状态报告、采集、监测、离线清单）全删；verify 不再执行其
# 检查链。保留 release-check、account-test、文档断言与 App 构建（代理/管理/钥匙串）。
verify: check worker-check deploy-tests settings-check
	node --test scripts/account-test.mjs
	grep -Fq '云端中继尚未验收' docs/release-readiness.md
	grep -Fq '云端中继尚未验收' README.md
	sh macos/build.sh
	python3 -B scripts/release-check.py > build/preview.sha256
	python3 -B scripts/release-check.py --verify < build/preview.sha256

.PHONY: deploy-check deploy-tests
deploy-tests:
	node --test cloud/deploy/*.test.mjs
	python3 -B scripts/test-relay-deploy.py

deploy-check:
	./Cloudflare\ 管理端.command check

.PHONY: local-acceptance cloud-e2e-build
# R12K：验收链缩为 verify + admin-check + window/proxy 检查 + cloud-e2e 构建段。
local-acceptance:
	$(MAKE) verify
	$(MAKE) admin-check
	$(MAKE) proxy-check
	node cloud/relay/admin-client-check.mjs --window-test
	$(MAKE) cloud-e2e-build

# scripts/cloud-e2e.sh 的构建段：产出真实云端验收用的本机测试件，不发起任何请求。
cloud-e2e-build:
	mkdir -p build/cloud-e2e build/swift-cache
	GOPROXY=off go build -trimpath -o build/cloud-e2e/npc-relay-demo ./npc/relaydemo
	xcrun swiftc -parse-as-library -O -module-cache-path "$(CURDIR)/build/swift-cache" \
		macos/ProxyHandshake.swift macos/ProxySession.swift macos/ProxyLoopback.swift \
		macos/RelayClient.swift macos/RelaySocket.swift macos/tests/RelayEndToEndTests.swift \
		-o build/cloud-e2e/relay-e2e-tests

.PHONY: proxy-check multi-proxy-build relay-guard-check
PROXY_SWIFTC = xcrun swiftc -parse-as-library -module-cache-path "$(CURDIR)/build/swift-cache"
PROXY_SOURCES = macos/ProxyHandshake.swift macos/ProxySession.swift macos/ProxyLoopback.swift
RELAY_SOURCES = $(PROXY_SOURCES) macos/RelayClient.swift macos/RelaySocket.swift
PROXY_UI_SOURCES = $(RELAY_SOURCES) macos/ProxyList.swift macos/ProxyWindow.swift macos/tests/ProxyTestConfig.swift
multi-proxy-build:
	mkdir -p build/swift-cache
	go build -o build/proxy-npc ./npc/relaydemo
	$(PROXY_SWIFTC) $(PROXY_UI_SOURCES) macos/tests/ProxyListTests.swift -o build/proxy-list-tests
	$(PROXY_SWIFTC) $(PROXY_UI_SOURCES) macos/tests/MultiProxyTests.swift -o build/multi-proxy-tests

relay-guard-check:
	mkdir -p build/swift-cache
	$(PROXY_SWIFTC) macos/RelaySocket.swift macos/tests/RelaySocketLimitTests.swift -o build/relay-socket-limit-tests
	build/relay-socket-limit-tests
	$(PROXY_SWIFTC) $(RELAY_SOURCES) macos/tests/RelayGuardTests.swift -o build/relay-guard-tests
	build/relay-guard-tests

proxy-check: multi-proxy-build relay-guard-check
	mkdir -p build/swift-cache
	$(PROXY_SWIFTC) macos/ProxyHandshake.swift macos/tests/ProxyHandshakeTests.swift -o build/proxy-handshake
	build/proxy-handshake
	$(PROXY_SWIFTC) $(PROXY_SOURCES) macos/tests/ProxySessionTests.swift -o build/proxy-session
	build/proxy-session
	$(PROXY_SWIFTC) $(PROXY_SOURCES) macos/tests/ProxyLoopbackTests.swift -o build/proxy-loopback
	build/proxy-loopback
	$(PROXY_SWIFTC) $(RELAY_SOURCES) macos/tests/RelayEndToEndTests.swift -o build/proxy-e2e
	$(PROXY_SWIFTC) $(PROXY_UI_SOURCES) macos/tests/ProxyLifecycleTests.swift -o build/proxy-lifecycle
	build/proxy-list-tests
	node cloud/relay/proxy-check.mjs
	node cloud/relay/multi-proxy-check.mjs
	node cloud/relay/multi-mac-check.mjs

.PHONY: settings-check
settings-check:
	python3 -B scripts/test-macos-config.py
	mkdir -p build/swift-cache
	xcrun swiftc -parse-as-library -module-cache-path "$(CURDIR)/build/swift-cache" macos/AppSettings.swift macos/KeychainStore.swift macos/tests/AppSettingsTests.swift -o build/settings-tests
	build/settings-tests

.PHONY: local-admin admin-check
local-admin: macos-preview
	node cloud/relay/admin-client-check.mjs --demo

admin-check:
	mkdir -p build/swift-cache
	xcrun swiftc -parse-as-library -module-cache-path "$(CURDIR)/build/swift-cache" macos/AdminSnapshot.swift macos/tests/AdminSnapshotTests.swift -o build/admin-snapshot-tests
	build/admin-snapshot-tests
	xcrun swiftc -parse-as-library -module-cache-path "$(CURDIR)/build/swift-cache" macos/AdminAudit.swift macos/tests/AdminAuditTests.swift -o build/admin-audit-tests
	build/admin-audit-tests
	xcrun swiftc -parse-as-library -module-cache-path "$(CURDIR)/build/swift-cache" macos/AdminAudit.swift macos/AdminSnapshot.swift macos/AdminClient.swift macos/tests/AdminClientTests.swift -o build/admin-client-tests
	node cloud/relay/admin-client-check.mjs
	node cloud/relay/admin-client-check.mjs --admin-path /test/owner
	node --test cloud/relay/admin-input.test.mjs cloud/relay/audit.test.mjs cloud/relay/relay.test.mjs
