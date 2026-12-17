// Command report prints a single local inventory observation and exits.
// It never contacts a network, reads host identifiers or starts a background job.
// With --local-sample it stays in the foreground and emits four observations,
// one per second starting immediately, sharing one run-local random ID.
package main

import (
	"crypto/rand"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"io"
	"os"
	"runtime"
	"strings"
	"time"
)

type observation struct {
	ID   string `json:"device_id"`
	OS   string `json:"platform"`
	Arch string `json:"architecture"`
	Time int64  `json:"reported_ms"`
}

// newID 随机生成本地记录 ID：32 位小写十六进制。
func newID() (string, error) {
	var raw [16]byte
	if _, err := rand.Read(raw[:]); err != nil {
		return "", err
	}
	return hex.EncodeToString(raw[:]), nil
}

func report(out io.Writer, id string, now time.Time) error {
	if id == "" {
		generated, err := newID()
		if err != nil {
			return err
		}
		id = generated
	}
	raw, err := hex.DecodeString(id)
	if err != nil || len(raw) != 16 || hex.EncodeToString(raw) != id {
		return fmt.Errorf("请使用 32 位小写十六进制本地记录 ID")
	}
	return json.NewEncoder(out).Encode(observation{id, runtime.GOOS, runtime.GOARCH, now.UnixMilli()})
}

const (
	sampleCount    = 4
	sampleInterval = time.Second
)

// localSample 前台固定采样：随机生成本次运行的 ID 一次并全程复用，
// 立即输出首条，之后每个 interval 输出一条，共 sampleCount 条。
// 任何一次写失败立即停止并返回错误，不读取命令、不联网、不持久化。
func localSample(out io.Writer, now func() time.Time, sleep func(time.Duration)) error {
	id, err := newID()
	if err != nil {
		return err
	}
	for i := 0; i < sampleCount; i++ {
		if i > 0 {
			sleep(sampleInterval)
		}
		if err := report(out, id, now()); err != nil {
			return err
		}
	}
	return nil
}

// parseArgs 解析离线命令行：只接受可选的 -id/--id（空格或 = 赋值，最多一次）
// 与布尔参数 --local-sample（最多一次，不能与 -id 同时使用）。
// 返回空串且无错误表示未给出 -id，由 report 随机生成。
// 错误信息不回显任何用户输入值。
func parseArgs(args []string) (id string, sample bool, err error) {
	id, specified := "", false
	for i := 0; i < len(args); i++ {
		switch arg := args[i]; {
		case arg == "-id" || arg == "--id":
			if sample {
				return "", false, fmt.Errorf("--local-sample 不能与 -id 同时使用")
			}
			if specified {
				return "", false, fmt.Errorf("参数 -id 重复指定")
			}
			if i+1 == len(args) {
				return "", false, fmt.Errorf("参数 -id 缺少取值")
			}
			i, id, specified = i+1, args[i+1], true
		case strings.HasPrefix(arg, "-id=") || strings.HasPrefix(arg, "--id="):
			if sample {
				return "", false, fmt.Errorf("--local-sample 不能与 -id 同时使用")
			}
			if specified {
				return "", false, fmt.Errorf("参数 -id 重复指定")
			}
			_, id, specified = strings.Cut(arg, "=") // 只切一次，取值可含 =
		case arg == "--local-sample":
			if sample {
				return "", false, fmt.Errorf("参数 --local-sample 重复指定")
			}
			if specified {
				return "", false, fmt.Errorf("--local-sample 不能与 -id 同时使用")
			}
			sample = true
		case strings.HasPrefix(arg, "-"):
			return "", false, fmt.Errorf("未知参数，仅支持 -id 与 --local-sample")
		default:
			return "", false, fmt.Errorf("不接受位置参数，仅支持 -id 与 --local-sample")
		}
	}
	if specified && id == "" {
		return "", false, fmt.Errorf("参数 -id 不接受空值，省略该参数则随机生成")
	}
	return id, sample, nil
}

const usage = "用法 report [-id 32位小写十六进制记录ID] [--local-sample]，省略 -id 时随机生成；--local-sample 前台采集 4 条，每秒一次。"

// run 执行一次离线导出并返回进程退出码：0 成功，1 失败。
// 成功仅向 stdout 写 JSON（单次一行，--local-sample 为四行）；
// 失败时错误信息写入 stderr；单独 -h/-help/--help 时帮助写入
// stderr 并以 0 退出。now 与 sleep 由调用方注入，便于快速单测。
func run(args []string, stdout, stderr io.Writer, now func() time.Time, sleep func(time.Duration)) int {
	if len(args) == 1 && (args[0] == "-h" || args[0] == "-help" || args[0] == "--help") {
		fmt.Fprintln(stderr, usage)
		return 0
	}
	id, sample, err := parseArgs(args)
	if err == nil {
		if sample {
			err = localSample(stdout, now, sleep)
		} else {
			err = report(stdout, id, now())
		}
	}
	if err != nil {
		fmt.Fprintln(stderr, err)
		return 1
	}
	return 0
}

func main() {
	os.Exit(run(os.Args[1:], os.Stdout, os.Stderr, time.Now, time.Sleep))
}
