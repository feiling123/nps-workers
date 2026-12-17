// Command inventory 独立生成设备离线签名资料，供用户手工导入核对。
// 无网络、无常驻。inventory init KEYFILE 本地生成
// Ed25519 密钥并只写入新建文件（0600，不可覆盖），stdout 仅打印完整
// 指纹一行；inventory export KEYFILE 读取本地私钥，stdout 仅输出一行
// 签名清单 JSON。签名只证明资料来自持有该密钥者，指纹由用户独立核对，
// 不构成网络授权。
package main

import (
	"crypto/ed25519"
	"crypto/rand"
	"crypto/sha256"
	"crypto/subtle"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"io/fs"
	"os"
	"runtime"
	"time"
)

// domainSeparator 是签名内容的固定前缀，后接一个 0x00 字节再接 payload。
var domainSeparator = []byte("nps-inventory-v1")

// rawReport 是 payload 的四字段原始报告。
type rawReport struct {
	ID   string `json:"device_id"`
	OS   string `json:"platform"`
	Arch string `json:"architecture"`
	Time int64  `json:"reported_ms"`
}

// signedInventory 是外层签名清单，恰好四字段。
type signedInventory struct {
	Version   int    `json:"version"`
	PublicKey string `json:"public_key"`
	Payload   string `json:"payload"`
	Signature string `json:"signature"`
}

// deviceID 取 SHA256(公钥) 前 16 字节的小写十六进制（32 个字符）。
func deviceID(publicKey ed25519.PublicKey) string {
	sum := sha256.Sum256(publicKey)
	return hex.EncodeToString(sum[:16])
}

// fingerprint 取 SHA256(公钥) 全部 32 字节的小写十六进制（64 个字符）。
func fingerprint(publicKey ed25519.PublicKey) string {
	sum := sha256.Sum256(publicKey)
	return hex.EncodeToString(sum[:])
}

// signedMessage 组装被签内容：domainSeparator + 0x00 + payload。
func signedMessage(payload []byte) []byte {
	message := make([]byte, 0, len(domainSeparator)+1+len(payload))
	message = append(message, domainSeparator...)
	message = append(message, 0)
	return append(message, payload...)
}

// createKeyfile 生成新密钥，私钥只写入尚不存在的新文件（0600），
// 返回完整指纹。任何失败都不回显密钥内容。
func createKeyfile(path string) (string, error) {
	publicKey, privateKey, err := ed25519.GenerateKey(rand.Reader)
	if err != nil {
		return "", fmt.Errorf("无法生成密钥")
	}
	file, err := os.OpenFile(path, os.O_WRONLY|os.O_CREATE|os.O_EXCL, 0o600)
	if err != nil {
		if errors.Is(err, fs.ErrExist) {
			return "", fmt.Errorf("密钥文件已存在，不可覆盖")
		}
		return "", fmt.Errorf("无法创建密钥文件")
	}
	_, writeErr := file.Write(privateKey)
	chmodErr := file.Chmod(0o600)
	closeErr := file.Close()
	if writeErr != nil || chmodErr != nil || closeErr != nil {
		return "", fmt.Errorf("无法写入密钥文件")
	}
	info, err := os.Lstat(path)
	if err != nil || !info.Mode().IsRegular() || info.Mode()&0o077 != 0 {
		return "", fmt.Errorf("密钥文件状态不安全")
	}
	return fingerprint(publicKey), nil
}

// loadKeyfile 读取并校验本地私钥：普通文件、拒绝符号链接、
// 拒绝组或其他用户可访问的权限、长度恰为 64 字节。
func loadKeyfile(path string) (ed25519.PrivateKey, error) {
	info, err := os.Lstat(path)
	if err != nil {
		return nil, fmt.Errorf("无法读取密钥文件")
	}
	if info.Mode()&os.ModeSymlink != 0 || !info.Mode().IsRegular() {
		return nil, fmt.Errorf("密钥文件必须是普通文件，拒绝链接")
	}
	if info.Mode().Perm()&0o077 != 0 {
		return nil, fmt.Errorf("密钥文件权限不安全")
	}
	file, err := os.Open(path)
	if err != nil {
		return nil, fmt.Errorf("无法读取密钥文件")
	}
	defer file.Close()
	opened, err := file.Stat()
	if err != nil || !os.SameFile(info, opened) || opened.Mode().Perm()&0o077 != 0 || opened.Size() != ed25519.PrivateKeySize {
		return nil, fmt.Errorf("密钥文件发生变化或长度错误")
	}
	raw, err := io.ReadAll(io.LimitReader(file, ed25519.PrivateKeySize+1))
	if err != nil || len(raw) != ed25519.PrivateKeySize {
		return nil, fmt.Errorf("密钥文件内容非法")
	}
	derived := ed25519.NewKeyFromSeed(raw[:ed25519.SeedSize])
	if subtle.ConstantTimeCompare(derived, raw) != 1 {
		return nil, fmt.Errorf("密钥文件已损坏")
	}
	return derived, nil
}

// exportInventory 生成一行签名清单 JSON 并写入 out。
func exportInventory(path string, out io.Writer, now time.Time) error {
	privateKey, err := loadKeyfile(path)
	if err != nil {
		return err
	}
	publicKey := privateKey.Public().(ed25519.PublicKey)
	payload, err := json.Marshal(rawReport{deviceID(publicKey), runtime.GOOS, runtime.GOARCH, now.UnixMilli()})
	if err != nil {
		return fmt.Errorf("无法生成清单")
	}
	signature := ed25519.Sign(privateKey, signedMessage(payload))
	document := signedInventory{
		Version:   1,
		PublicKey: base64.StdEncoding.EncodeToString(publicKey),
		Payload:   base64.StdEncoding.EncodeToString(payload),
		Signature: base64.StdEncoding.EncodeToString(signature),
	}
	return json.NewEncoder(out).Encode(document)
}

// run 解析命令行并返回退出码：0 成功，1 失败。
// 成功仅向 stdout 写一行内容；错误写入 stderr，且不泄露密钥。
// now 由调用方注入，便于测试。
func run(args []string, stdout, stderr io.Writer, now func() time.Time) int {
	if runtime.GOOS == "windows" {
		fmt.Fprintln(stderr, "Windows 无法验证密钥文件权限，拒绝执行")
		return 1
	}
	if len(args) != 2 || (args[0] != "init" && args[0] != "export") {
		fmt.Fprintln(stderr, "用法 inventory init KEYFILE 或 inventory export KEYFILE")
		return 1
	}
	var err error
	switch args[0] {
	case "init":
		var mark string
		mark, err = createKeyfile(args[1])
		if err == nil {
			fmt.Fprintln(stdout, mark)
		}
	case "export":
		err = exportInventory(args[1], stdout, now())
	}
	if err != nil {
		fmt.Fprintln(stderr, err)
		return 1
	}
	return 0
}

func main() {
	os.Exit(run(os.Args[1:], os.Stdout, os.Stderr, time.Now))
}
