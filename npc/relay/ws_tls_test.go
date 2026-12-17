package relay

import (
	"context"
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/tls"
	"crypto/x509"
	"crypto/x509/pkix"
	"math/big"
	"net"
	"strings"
	"testing"
	"time"
)

// generateTestCertificate 用 crypto/x509 + ECDSA P-256 生成一对独立的
// 测试 CA 与服务器证书（IP SAN 127.0.0.1），返回服务器证书与 CA 池。
func generateTestCertificate(t *testing.T) (tls.Certificate, *x509.CertPool) {
	t.Helper()
	caKey, err := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	if err != nil {
		t.Fatal(err)
	}
	caTemplate := &x509.Certificate{
		SerialNumber:          big.NewInt(1),
		Subject:               pkix.Name{CommonName: "relay-test-ca"},
		NotBefore:             time.Now().Add(-time.Hour),
		NotAfter:              time.Now().Add(time.Hour),
		IsCA:                  true,
		KeyUsage:              x509.KeyUsageCertSign | x509.KeyUsageDigitalSignature,
		BasicConstraintsValid: true,
	}
	caDER, err := x509.CreateCertificate(rand.Reader, caTemplate, caTemplate, &caKey.PublicKey, caKey)
	if err != nil {
		t.Fatal(err)
	}
	caCertificate, err := x509.ParseCertificate(caDER)
	if err != nil {
		t.Fatal(err)
	}
	pool := x509.NewCertPool()
	pool.AddCert(caCertificate)

	serverKey, err := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	if err != nil {
		t.Fatal(err)
	}
	serverTemplate := &x509.Certificate{
		SerialNumber: big.NewInt(2),
		Subject:      pkix.Name{CommonName: "localhost"},
		NotBefore:    time.Now().Add(-time.Hour),
		NotAfter:     time.Now().Add(time.Hour),
		KeyUsage:     x509.KeyUsageDigitalSignature,
		ExtKeyUsage:  []x509.ExtKeyUsage{x509.ExtKeyUsageServerAuth},
		IPAddresses:  []net.IP{net.ParseIP("127.0.0.1")},
		DNSNames:     []string{"localhost"},
	}
	serverDER, err := x509.CreateCertificate(rand.Reader, serverTemplate, caCertificate, &serverKey.PublicKey, caKey)
	if err != nil {
		t.Fatal(err)
	}
	return tls.Certificate{Certificate: [][]byte{serverDER}, PrivateKey: serverKey}, pool
}

// startTLSServer 在 TLS 监听器上启动与明文版逻辑一致的测试中继。
func startTLSServer(t *testing.T, key []byte, certificate tls.Certificate) *testServer {
	t.Helper()
	raw, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	listener := tls.NewListener(raw, &tls.Config{Certificates: []tls.Certificate{certificate}})
	return newRelayServer(t, key, listener)
}

func testContext(t *testing.T) (context.Context, context.CancelFunc) {
	t.Helper()
	return context.WithTimeout(context.Background(), 5*time.Second)
}

// TestResolveAddress 地址前缀解析：wss 默认 443、ws 默认 80、裸地址原样。
func TestResolveAddress(t *testing.T) {
	cases := map[string]struct {
		want   string
		secure bool
	}{
		"127.0.0.1:8443":             {"127.0.0.1:8443", false},
		"ws://127.0.0.1:8443":        {"127.0.0.1:8443", false},
		"ws://example.com":           {"example.com:80", false},
		"wss://example.com":          {"example.com:443", true},
		"wss://127.0.0.1:8443":       {"127.0.0.1:8443", true},
		"wss://edge.example.com:443": {"edge.example.com:443", true},
	}
	for input, want := range cases {
		got, secure := resolveAddress(input)
		if got != want.want || secure != want.secure {
			t.Fatalf("resolveAddress(%q) = (%q, %v)，要求 (%q, %v)", input, got, secure, want.want, want.secure)
		}
	}
}

// TestClientWSSFullFlow wss://：TLS 升级 + JSON 挑战应答 + 流帧收发。
func TestClientWSSFullFlow(t *testing.T) {
	key := []byte("tls-device-key")
	certificate, pool := generateTestCertificate(t)
	server := startTLSServer(t, key, certificate)
	ctx, cancel := testContext(t)
	defer cancel()
	client, err := DialWithTLS(ctx, "wss://"+server.address(), "", key,
		Config{Heartbeat: 40 * time.Millisecond, IdleTimeout: 2 * time.Second},
		&tls.Config{RootCAs: pool, MinVersion: tls.VersionTLS12})
	if err != nil {
		t.Fatalf("wss Dial: %v", err)
	}
	defer client.Close()

	id, err := client.Open()
	if err != nil {
		t.Fatal(err)
	}
	if open := server.nextFrame(t, 500*time.Millisecond, FlagOpen); open.StreamID != id {
		t.Fatalf("应收到 OPEN: %+v", open)
	}
	server.send(Frame{StreamID: id, Flags: FlagAck})
	if event := expectEvent(t, client, 500*time.Millisecond, EventAck); event.StreamID != id {
		t.Fatalf("应收到 ACK: %+v", event)
	}
	if err := client.Send(id, []byte("over tls")); err != nil {
		t.Fatal(err)
	}
	if data := server.nextFrame(t, 500*time.Millisecond, FlagData); data.StreamID != id || string(data.Payload) != "over tls" {
		t.Fatalf("应收到 DATA: %+v", data)
	}
	server.send(Frame{StreamID: id, Flags: FlagData, Payload: []byte("secure reply")})
	if event := expectEvent(t, client, 500*time.Millisecond, EventData); string(event.Data) != "secure reply" {
		t.Fatalf("应收到对端 DATA: %+v", event)
	}
}

// TestClientWSSUntrustedCA RootCAs 不含服务器 CA 时 TLS 握手失败。
func TestClientWSSUntrustedCA(t *testing.T) {
	key := []byte("tls-reject-key")
	certificate, _ := generateTestCertificate(t)
	_, otherPool := generateTestCertificate(t) // 另一套独立 CA
	server := startTLSServer(t, key, certificate)
	ctx, cancel := testContext(t)
	defer cancel()
	_, err := DialWithTLS(ctx, "wss://"+server.address(), "", key,
		Config{Heartbeat: 40 * time.Millisecond, IdleTimeout: time.Second},
		&tls.Config{RootCAs: otherPool})
	if err == nil || !strings.Contains(err.Error(), "TLS") {
		t.Fatalf("未知 CA 应在 TLS 握手失败: %v", err)
	}
}

// TestClientWSSDefaultStrict 生产入口 Dial 不注入配置，自签证书
// 不在系统根内，应严格拒绝。
func TestClientWSSDefaultStrict(t *testing.T) {
	key := []byte("tls-strict-key")
	certificate, _ := generateTestCertificate(t)
	server := startTLSServer(t, key, certificate)
	ctx, cancel := testContext(t)
	defer cancel()
	_, err := Dial(ctx, "wss://"+server.address(), "", key,
		Config{Heartbeat: 40 * time.Millisecond, IdleTimeout: time.Second})
	if err == nil || !strings.Contains(err.Error(), "TLS") {
		t.Fatalf("默认严格校验应拒绝自签证书: %v", err)
	}
}

// TestClientWSSchemePlain ws:// 前缀仍走明文（既有路径不受影响）。
func TestClientWSSchemePlain(t *testing.T) {
	key := []byte("plain-scheme-key")
	server := startRelayServer(t, key)
	ctx, cancel := testContext(t)
	defer cancel()
	client, err := Dial(ctx, "ws://"+server.address(), "", key,
		Config{Heartbeat: 40 * time.Millisecond, IdleTimeout: time.Second})
	if err != nil {
		t.Fatalf("ws:// 前缀应走明文: %v", err)
	}
	client.Close()
}
