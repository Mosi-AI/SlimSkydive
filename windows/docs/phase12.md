# Windows Phase 1+2 · 应用与搜索

## 启动

双击`windows/` 目录的 `Start-Voice-Studio.cmd`，核对窗口标题含有 **Phase 1+2**。首次打开默认选中 **Preview**。预览会显示拟执行的操作，实际操作需要选择 Live 并确认。按 Esc 可以停止。请避免让两个版本同时监听麦克风和控制前台窗口。

首次运行请按[安装说明](../README.md)创建虚拟环境和 `windows/.env`。进程中已有的环境变量优先。如果没有本地 `.env`，可显式设置 `OPENSKIDIVE_ENV_FILE` 指定启动器加载的配置文件。运行记录保存在 `windows/runs/`。

开始在线会话可能产生 API 费用。预览仅限制桌面执行，语音、截图和任务内容仍可能交给所选服务。只想测试本机目录时，在`windows/` 目录运行以下离线预览。

```powershell
& .\.venv\Scripts\python.exe -B -X utf8 -m openskidive apps "打开计算器"
```

## 第一阶段　应用发现与工具选择

| 可以试的指令 | 如何处理 |
| --- | --- |
| 打开记事本、启动计算器 | 唯一名称命中时本地决定激活、恢复或启动，省去模型选择动作的时间 |
| 帮我打开一个能算数的工具 | 模型从用途推断应用关键词。本机查询，模型在返回的候选中选择编号 |
| 在 2048 里说“向上”“向下” | 保留已有的方向键快速处理。浏览器标签页、网页控件仍沿用原有定位和校验流程 |

启动时读取 Windows 开始菜单中的打包应用和指向本机程序的快捷方式，结合已有别名和安装路径。没有开始菜单入口、依赖启动参数或属于安装卸载工具的程序可能无法使用。安装新程序后重启会话更新索引。

`tool_registry.py` 集中声明模型可提议的工具及参数类型。`find_app` 只返回最多 8 个可唯一定位的名称，`launch_app` 只接受本次查询的候选编号。执行前由调度器重新解析。模型无法指定应用路径、命令行参数或包标识。重名无法消歧时停止。

`winapps.py` 通过 [Windows 应用激活接口](https://learn.microsoft.com/en-us/windows/win32/api/shobjidl_core/nf-shobjidl_core-iapplicationactivationmanager-activateapplication) 启动打包应用，并通过[进程的应用标识](https://learn.microsoft.com/en-us/windows/win32/api/appmodel/nf-appmodel-getapplicationusermodelid)检查窗口归属。普通桌面程序沿用本机路径检查。

## 第二阶段　会话与搜索

| 可以试的指令 | 预期行为 |
| --- | --- |
| 打开浏览器，用谷歌搜索港股 | 直接访问 Google 搜索结果，覆盖前台页面和默认引擎 |
| 打开谷歌。等页面打开后再说“搜索港股” | 读取当前页面。仍在 Google 时使用 Google，已切到百度时使用百度 |
| 搜索谷歌的股票 | 保留完整的“谷歌的股票”作为搜索词 |
| 在知乎搜索大语言模型 | 访问知乎站内结果 |
| 在当前网站搜索 Qwen | 已知站点使用搜索地址。其他站点需要页面提供唯一、可见、空白的语义搜索框 |
| 在当前页面搜索 Transformer | 打开浏览器页内查找，确认焦点位于浏览器查找框后输入 |

`session.py` 保存本次运行中最近的操作，以及经过验证的前台窗口、域名与时间。最近页面记录有效期为 90 秒。切换窗口、切换标签页、点击、前进后退或进入其他应用会清理记录。跨轮搜索会重新读取前台页面。依赖页面的动作在执行前再次核对地址，目标变化或无法可靠定位时停止。

`search.py` 优先处理明确指定的位置，然后参考前台页面、刚完成的步骤和搜索框焦点。已适配 Google、Bing、百度、DuckDuckGo、知乎和哔哩哔哩的搜索地址。没有可用搜索上下文时，默认使用 Bing。可通过环境变量 `OPENSKIDIVE_SEARCH_ENGINE` 选择 `google`、`bing`、`baidu` 或 `duckduckgo`。直接打开搜索地址时浏览器可能新建标签页。

通用站内搜索需要浏览器通过 Windows UI Automation 暴露对应控件。找不到可靠搜索框时会停止。若站点提交后不更新网址，或网址中无法验证搜索词，可能显示 `page_unverified`。请先核对页面再重复指令。

结构化页面摘要只包含应用名、浏览器标记、域名、已知搜索服务与焦点控件类型。完整地址留在本地做校验。日志的 `search_route` 事件记录搜索位置和选择依据，不保存查询词。

## 回归测试

```powershell
& .\.venv\Scripts\python.exe -B -X utf8 -m pytest -p no:cacheprovider -q --tb=short -W error
```

`tests/test_phase12.py` 使用录制动作的模拟桌面、模拟 UI Automation 控件和离线模型连接，覆盖转写后的指令路由、候选编号校验、输入前焦点核对和搜索结果地址匹配。离线预览耗时只衡量本机收到文本到返回预览的时间。真实语音延迟还要计入断句、转写、必要的模型调用和应用就绪时间。
