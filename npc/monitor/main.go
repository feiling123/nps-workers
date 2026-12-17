// Command monitor 是独立于原代理项目的前台资产监测客户端。
// 用户手动运行 monitor DIR，从 DIR 读取 server-ca.pem、device.pem、
// device.key 与 address.txt（仅回环或 RFC1918 私有 IPv4:端口），
// 以 TLS 1.3 双向证书验证、禁代理、禁重定向，固定每 5 秒向
// https://地址/presence POST 仅含 platform 与 architecture 的两字段
// JSON，只接受 204 无正文，不读取服务端内容。不配置、不控制、
// 不持久化、不后台、不安装，Ctrl+C 停止，每次请求超时 3 秒。
package main

import (
	"bytes"
	"context"
	"crypto/tls"
	"crypto/x509"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net"
	"net/http"
	"os"
	"os/signal"
	"path/filepath"
	"runtime"
	"strconv"
	"strings"
	"time"
)

const (
	sampleInterval = 5 * time.Second
	requestTimeout = 3 * time.Second
	presencePath   = "/presence"
)

// settings 汇总 DIR 下的连接材料，地址为规范化后的 host:port。
type settings struct {
	address    string
	caPool     *x509.CertPool
	clientCert tls.Certificate
}

// parseArgs 只接受单一目录参数，拒绝其他命令与选项。
func parseArgs(args []string) (string, error) {
	if len(args) != 1 || args[0] == "" || strings.HasPrefix(args[0], "-") {
		return "", fmt.Errorf("用法 monitor DIR")
	}
	return args[0], nil
}

// parseAddress 校验 address.txt：仅回环或 RFC1918 私有 IPv4 加端口，
// 拒绝公网地址、DNS 名称、URL、IPv6 与非法端口，返回规范化地址。
func parseAddress(text string) (string, error) {
	host, port, err := net.SplitHostPort(text)
	if err != nil {
		return "", fmt.Errorf("地址必须是 IPv4:端口")
	}
	ip := net.ParseIP(host)
	if ip == nil || ip.To4() == nil || (!ip.IsLoopback() && !ip.IsPrivate()) {
		return "", fmt.Errorf("地址仅允许回环或 RFC1918 私有 IPv4")
	}
	number, err := strconv.Atoi(port)
	if err != nil || number < 1 || number > 65535 {
		return "", fmt.Errorf("端口非法")
	}
	return ip.String() + ":" + strconv.Itoa(number), nil
}

// loadSettings 读取并校验 DIR 下的四份材料，失败均不涉及网络。
func loadSettings(dir string) (*settings, error) {
	caPEM, err := os.ReadFile(filepath.Join(dir, "server-ca.pem"))
	if err != nil {
		return nil, fmt.Errorf("无法读取 server-ca.pem")
	}
	certPEM, err := os.ReadFile(filepath.Join(dir, "device.pem"))
	if err != nil {
		return nil, fmt.Errorf("无法读取 device.pem")
	}
	keyPEM, err := os.ReadFile(filepath.Join(dir, "device.key"))
	if err != nil {
		return nil, fmt.Errorf("无法读取 device.key")
	}
	raw, err := os.ReadFile(filepath.Join(dir, "address.txt"))
	if err != nil {
		return nil, fmt.Errorf("无法读取 address.txt")
	}
	address, err := parseAddress(strings.TrimSpace(string(raw)))
	if err != nil {
		return nil, err
	}
	pool := x509.NewCertPool()
	if !pool.AppendCertsFromPEM(caPEM) {
		return nil, fmt.Errorf("server-ca.pem 无法解析")
	}
	clientCert, err := tls.X509KeyPair(certPEM, keyPEM)
	if err != nil {
		return nil, fmt.Errorf("device.pem 或 device.key 无法解析")
	}
	return &settings{address: address, caPool: pool, clientCert: clientCert}, nil
}

// presenceBody 是上报体，仅 platform 与 architecture 两个字段。
type presenceBody struct {
	Platform     string `json:"platform"`
	Architecture string `json:"architecture"`
}

func payload() ([]byte, error) {
	return json.Marshal(presenceBody{Platform: runtime.GOOS, Architecture: runtime.GOARCH})
}

func presenceURL(address string) string {
	return "https://" + address + presencePath
}

// checkStatus 仅接受 204 无正文。
func checkStatus(code int) error {
	if code != http.StatusNoContent {
		return fmt.Errorf("响应状态 %d，要求 204", code)
	}
	return nil
}

// buildClient 构造 TLS 1.3 双向验证客户端：禁用一切代理，拒绝重定向。
func buildClient(s *settings) *http.Client {
	return &http.Client{
		Transport: &http.Transport{
			Proxy: nil,
			TLSClientConfig: &tls.Config{
				MinVersion:   tls.VersionTLS13,
				MaxVersion:   tls.VersionTLS13,
				RootCAs:      s.caPool,
				Certificates: []tls.Certificate{s.clientCert},
			},
		},
		CheckRedirect: func(req *http.Request, via []*http.Request) error {
			return errors.New("禁止重定向")
		},
	}
}

// sendOnce 执行一次上报，超时 3 秒，不读取响应正文。
func sendOnce(ctx context.Context, client *http.Client, url string, body []byte) error {
	attempt, cancel := context.WithTimeout(ctx, requestTimeout)
	defer cancel()
	req, err := http.NewRequestWithContext(attempt, http.MethodPost, url, bytes.NewReader(body))
	if err != nil {
		return err
	}
	req.Header.Set("Content-Type", "application/json")
	resp, err := client.Do(req)
	if err != nil {
		return err
	}
	defer resp.Body.Close()
	return checkStatus(resp.StatusCode)
}

// monitor 前台循环：首条立即上报，此后每 5 秒一次，清晰显示成功与失败。
func monitor(ctx context.Context, s *settings, client *http.Client, stdout, stderr io.Writer) error {
	url := presenceURL(s.address)
	body, err := payload()
	if err != nil {
		return err
	}
	ticker := time.NewTicker(sampleInterval)
	defer ticker.Stop()
	for sample := 1; ; sample++ {
		if err := sendOnce(ctx, client, url, body); err != nil {
			if ctx.Err() != nil {
				return nil // Ctrl+C 中断在途请求，视为正常停止
			}
			fmt.Fprintf(stderr, "第 %d 次上报失败：%v\n", sample, err)
		} else {
			fmt.Fprintf(stdout, "第 %d 次上报成功（204）\n", sample)
		}
		select {
		case <-ctx.Done():
			return nil
		case <-ticker.C:
		}
	}
}

// run 解析参数并前台运行，返回退出码：0 成功或 Ctrl+C 停止，1 失败。
func run(args []string, stdout, stderr io.Writer) int {
	dir, err := parseArgs(args)
	if err != nil {
		fmt.Fprintln(stderr, err)
		return 1
	}
	s, err := loadSettings(dir)
	if err != nil {
		fmt.Fprintln(stderr, err)
		return 1
	}
	fmt.Fprintf(stdout, "monitor 运行中：每 5 秒 POST %s（超时 3 秒），Ctrl+C 停止\n", presenceURL(s.address))
	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt)
	defer stop()
	if err := monitor(ctx, s, buildClient(s), stdout, stderr); err != nil {
		fmt.Fprintln(stderr, err)
		return 1
	}
	fmt.Fprintln(stdout, "monitor 已停止")
	return 0
}

func main() {
	os.Exit(run(os.Args[1:], os.Stdout, os.Stderr))
}
