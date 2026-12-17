# Chrome 语音回归测试

先把 Chrome 切到前台。每次只说一句，等上一步页面可用后再继续。建议用无痕窗口。

|场景|可试的说法|
|---|---|
|搜索|搜索三星、帮我搜一下蓝鲸、用谷歌浏览器搜索机器学习、Search Google for Python documentation|
|结果|点击第一个搜索结果、打开第二个网站、点一下第三个链接|
|页面|向下滑动、往下滑一下、向上滑动、滑到最底部、回到顶部、刷新页面|
|历史|返回、返回上一页、退回上一页、前进、前进一页、Go forward|
|标签|新建标签页、切换到最左边的标签页、点击最右边的标签页、切换到第二个标签页、下一个标签页、上一个标签页、关闭当前页|
|会议|打开 OpenReview → 点击 CVPR → 返回 → Click ICCV → 返回 → 前进|
|按名称点链接|Click About OpenReview、点击手机、点击三星电子，需有对应页面链接|

未指定搜索引擎时默认 Google。搜索结果序号取 Google 结果中的标题链接，版式变化时可能与肉眼计数不同。同名链接指向不同地址时交给视觉模型。OpenReview 的 CVPR 和 ICCV 优先选 thecvf.com 的会议入口。本地关闭会等待完整句尾，复核前台窗口和选中标签。仅剩一个标签时，需同时匹配 Chrome 新标签标题和空地址栏，关闭后会收起该窗口。中文合成语音的“点击 ICCV”容易丢失缩写，建议先测英文。

## 复测

在仓库根目录执行，每轮换一个新的文件名，避免覆盖历史记录。

```sh
.venv/bin/python scripts/perf/chrome_voice.py replay01
.venv/bin/python scripts/perf/chrome_live.py live01 --voice
```

第一条对 chrome_cases.json 中的 38 条合成语音按实时音频包回放，用模拟浏览器对象检查本地路由。第二条在独立临时 Chrome 无痕配置执行真实操作，期间会切换焦点。两条均禁用在线模型，结果写入 results/chrome。测试不含真实麦克风、Swift 音频传输和云端回退。不要把路由命中率当成网页任务成功率。

计时起点是最后一个超过 −42 dBFS 的 10 毫秒音频窗结束。离线 dispatch_ms 截止到执行器入口。真实浏览器 first_ms 截止到执行器入口，dispatch_ms 截止到系统动作发出，observed_ms 截止到脚本核验地址、位置或标签状态，包含轮询和网络等待。未执行的依赖步骤也计入计划总数。

## 常规 Chrome 滑动回归

执行 `.venv/bin/python scripts/perf/chrome_scroll.py slide01`。此测试不加 --force-renderer-accessibility。使用临时本地长页面，读取滚动后写入窗口标题的位置验证移动。后四次模拟 macOS 全局焦点查询返回空值，仍需核验前台进程、窗口和浏览器身份。测试期间请勿切换窗口。

## 关闭标签回归

执行 `.venv/bin/python scripts/perf/chrome_close.py close01`。使用独立的 Chrome 无痕窗口和本地测试页，验证保留测试页、关闭选中的新标签，以及关闭最后一个空白新标签。关闭最后一个标签后，测试窗口应消失。脚本仅对测试窗口发送操作。

## 新建标签回归

执行 `.venv/bin/python scripts/perf/chrome_new.py new01`。前台浏览器中，“新建页面”“新建网页”“打开一个新页面”“开个新标签页”和 “Open a new tab” 都表示新建一个标签页。测试使用隔离的 Chrome 无痕窗口，每句执行后检查原标签保留、只新增一个标签且新标签被选中。
