批次 R12E / report
状态 DONE
改动 新增 scripts/device-selfcheck.sh、docs/github-push-checklist.md；docs/npc-build.md 追加「首次试运行」（Pi 交付）；协调者修复脚本两处全角标点变量名 bug（$ADDR（/$status））
结果 设备端自检：参数校验+ready 观察窗口+退出码 0/1/2；发布清单 6 项（两处 Deploy Button 链接同步、RELAY_HOST 重编、ADMIN_KEY 纪律、示例占位符说明、LICENSE 决策）
测试 修复后实测：缺参数 exit 2、不可达地址 FAIL exit 1（输出含 npc stderr 尾行）；语法 sh -n 通过
边界 仅回环/合成数据验证；真实设备与真实中继连通自检待部署后执行
阻塞 无
日志 build/pi/report/、/tmp/dsc.log
