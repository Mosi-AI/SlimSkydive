# 语音与浏览器回归测试

从仓库根目录运行。每轮使用新名称，JSONL 以排他方式创建，原始数据不会被覆盖。语音来自 macOS Tingting 和 Samantha，缓存到 runs/perf。测试进程替换了远端模型，不调用 DMXAPI。

```sh
.venv/bin/python scripts/perf/voice.py candidate
.venv/bin/python scripts/perf/control.py candidate-control
.venv/bin/python scripts/perf/browser.py webvoice-candidate safari chrome --voice
.venv/bin/python scripts/perf/report.py
.venv/bin/python scripts/perf/check.py candidate webvoice-candidate bilingual
```

最后一个参数是上一版 34 条回放的记录名。新工作区没有历史记录时，先用未修改的后端运行一次 voice.py bilingual。check.py 会在缺少样本、转写率下降、误触发否定句或动作响应未达标时以非零状态退出。它只检查数据，不会改动 Git 或重启应用。对照实验另用 control.py 检查三种语速的 Press up 和 Press off，检查快慢两组是否存在漏听或误触发。padding.py --aligned 用于检查统一采样后的补静音组合。

## 测量边界

- voice.py 在应用会话的音频入口按实时时钟输入 PCM，动作在回调中截获。简单动作验证类型、参数、次数与派发时间。否定句不得触发动作。复合句可以按要求预先打开浏览器，不能由此认定后续搜索完成。
- browser.py 使用已运行的 Safari 的新无痕窗口和单独临时目录的 Chrome。会短暂切到前台，需要网络与辅助功能权限，两种浏览器串行测试。使用目标窗口检查和限定进程的按键，不向其他窗口重试。页面检查会读取无痕窗口的辅助功能树。派发计时含窗口校验。观察计时额外包含网站加载、轮询和读取页面的时间。
- 浏览器每组 12 步，按结果验证每步。2048 需要看到棋盘总和增加。对无法移动的随机初始局面也按未验证处理。第三方站点状态、加载速度和浏览器焦点会影响复测。
- 每轮记录在 results/perf 下。selected.txt 指定报告中展开的浏览器轮次。比较超时与失败时一起查看原始 JSONL，避免将跳过的步骤当作成功或只看成功步骤的均值。
- 测试后使用 scripts/iterate.py test 检查全量回归和签名。仅保留验证通过的改动。scripts/iterate.py reload 先跑全量回归，在应用空闲时重新启动同一个签名客户端并检查原生采集状态。
