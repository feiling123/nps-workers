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

verify: check worker-check snapshot-check deploy-tests
	sh macos/test-store.sh
	node --test scripts/account-test.mjs
	grep -Fq '云端中继尚未验收' docs/release-readiness.md
	grep -Fq '云端中继尚未验收' README.md
	python3 -B scripts/test-macos-config.py
	sh macos/build.sh
	python3 -B scripts/release-check.py > build/preview.sha256
	python3 -B scripts/release-check.py --verify < build/preview.sha256

.PHONY: snapshot-check local-inventory
snapshot-check:
	mkdir -p build/swift-cache
	xcrun swiftc -parse-as-library -module-cache-path "$(CURDIR)/build/swift-cache" macos/StatusSnapshot.swift macos/tests/SnapshotTests.swift -o build/snapshot-tests
	build/snapshot-tests

local-inventory: snapshot-check
	go run ./npc/report > build/observation.json
	node cloud/local/check.mjs
	build/snapshot-tests build/status-report.json

.PHONY: deploy-check deploy-tests
deploy-tests:
	node --test cloud/deploy/*.test.mjs
	python3 -B scripts/test-relay-deploy.py

deploy-check:
	./Cloudflare\ 管理端.command check

.PHONY: local-batch
local-batch:
	mkdir -p build/swift-cache
	go build -o build/offline-report ./npc/report
	python3 -B scripts/batch-input.py build/offline-report > build/batch-input.json.tmp
	mv build/batch-input.json.tmp build/batch-input.json
	node cloud/local/check.mjs --batch
	xcrun swiftc -parse-as-library -module-cache-path "$(CURDIR)/build/swift-cache" macos/StatusSnapshot.swift macos/tests/BatchTests.swift -o build/batch-tests
	build/batch-tests build/batch-input.json build/batch-output.json
	python3 -B scripts/check-batch-errors.py

.PHONY: local-acceptance
local-acceptance:
	$(MAKE) verify
	$(MAKE) admin-check
	$(MAKE) proxy-check
	node cloud/relay/admin-client-check.mjs --window-test
	$(MAKE) local-inventory
	$(MAKE) local-batch
	$(MAKE) capture-tests
	$(MAKE) presence-tests
	$(MAKE) inventory-tests
	python3 -B scripts/test-batch-input.py
	"build/NPS Management.app/Contents/MacOS/NPSManagement" --smoke-test --check-local-report --check-batch-pair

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

.PHONY: capture-build local-capture capture-check
capture-build: macos-preview
	go build -o build/offline-report ./npc/report

local-capture: capture-build
	node cloud/local/check.mjs --capture

capture-check: capture-build
	$(MAKE) capture-tests

.PHONY: capture-tests
capture-tests:
	python3 -B scripts/test-local-sample.py build/offline-report
	xcrun swiftc -parse-as-library -module-cache-path "$(CURDIR)/build/swift-cache" macos/StatusSnapshot.swift macos/LocalCapture.swift macos/tests/CaptureTests.swift -o build/capture-tests
	build/capture-tests
	node cloud/local/check.mjs --capture-errors
	python3 -B scripts/check-capture-ui.py
	node cloud/local/check.mjs --capture-test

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

.PHONY: presence-build presence-tests presence-check local-presence
presence-build:
	mkdir -p build/swift-cache
	go build -o build/monitor ./npc/monitor

presence-tests: presence-build
	node --test cloud/local/presence-worker.test.mjs cloud/local/monitor-server.test.mjs
	xcrun swiftc -parse-as-library -module-cache-path "$(CURDIR)/build/swift-cache" macos/Presence.swift macos/tests/PresenceTests.swift -o build/presence-tests
	build/presence-tests
	xcrun swiftc -parse-as-library -module-cache-path "$(CURDIR)/build/swift-cache" macos/Presence.swift macos/PresenceFilter.swift macos/tests/PresenceFilterTests.swift -o build/presence-filter-tests
	build/presence-filter-tests
	node cloud/local/presence-demo.mjs --test

presence-check: macos-preview
	$(MAKE) presence-tests

local-presence: macos-preview presence-build
	node cloud/local/presence-demo.mjs

.PHONY: inventory-check inventory-tests
inventory-check: macos-preview
	$(MAKE) inventory-tests

inventory-tests:
	go test -count=1 ./npc/inventory
	sh scripts/test-inventory.sh
	xcrun swiftc -parse-as-library -module-cache-path "$(CURDIR)/build/swift-cache" macos/Asset.swift macos/NotesStore.swift macos/Recovery.swift macos/tests/RecoveryTests.swift -o build/recovery-tests
	build/recovery-tests
	python3 -B scripts/release-inventory.py > build/dependency-inventory.md
