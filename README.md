# ChatX

ChatX 是一款原生 macOS AI 聊天客户端。你可以接入自己的模型服务，在同一个窗口管理对话、阅读流式回复、发送附件和查看搜索来源。应用采用 SwiftUI、AppKit 和 WebKit，渲染库和字体随应用打包。

![ChatX 浅色界面：侧边栏显示历史对话，输入框可选择搜索方式、思考深度和模型](docs/images/chatx-ui.jpg)

## 快速开始

需要 macOS 14 或更高版本、Swift 5.9 或更高版本，以及带 macOS SDK 的 Xcode 或命令行工具。使用模型需要自行配置兼容的 API 服务和密钥。

在项目根目录运行以下命令，只构建应用：

```sh
./scripts/build-app.sh --build-only
open dist/ChatX.app
```

如需安装到 `~/Applications/ChatX.app`，请先退出正在运行的 ChatX，再执行 `./scripts/build-app.sh`。安装会替换该目录中的同名应用。脚本使用本地临时签名，产物未经 Apple 公证。构建和运行应用无需 Node.js 或 npm。

## 配置渠道

1. 点击左下角的渠道名称，进入 **模型与渠道 → 添加渠道**。
2. 填写名称、API Key 和基础地址，例如 `https://api.example.com/v1`。也可以填服务根地址，应用会补上 `/v1`。请勿附加具体接口名、查询参数或片段。
3. 选择 **Chat Completions** 或 **Responses API**。点击 **获取模型列表**，勾选要使用的模型。如果服务商不提供模型列表，直接输入模型 ID，点击 **添加** 并保存。
4. 选择启用的渠道和模型，发送第一条消息。**测活** 会发起一次真实模型请求，可能产生费用。

支持导入包含顶层 `providers` 数组的 Cherry Studio 兼容 JSON。导入成功会替换现有渠道及其密钥，建议先导出备份。空列表、重复 ID 或任一无效条目会取消整次导入。首次启动时也可以通过环境变量 `CHATX_PROVIDER_CONFIG` 指定配置路径，仅在本地渠道列表为空时生效。

渠道类型 `openai` 使用 `/v1/chat/completions`，`openai-response` 使用 `/v1/responses`。标为 `gemini` 的渠道需要提供 OpenAI 兼容接口，当前未实现 Gemini 原生协议。流式服务需要返回单行 JSON 事件，并以 `[DONE]`、`response.completed` 或有效的 `finish_reason` 结束。

## 日常使用

- **对话**：按回车发送，Shift + 回车换行。可停止生成、重新生成、编辑、搜索、置顶、重命名和导出 Markdown。编辑或重试早期消息会替换该位置之后的对话。
- **临时聊天**：在新对话发送第一条消息前开启。对话只保留在本次运行中；如需保留，可在右上角菜单选择 **保存到历史记录**。已有对话转为临时聊天后会从本地历史移除。旧版本已写入磁盘的临时聊天会作为普通记录保留并提示，可手动转为临时聊天或删除。
- **附件**：支持粘贴图片、添加图片文件、可提取文字的 PDF 和 UTF-8 文本。图片和 PDF 每个上限为 20 MB。PDF 最多提取前 12 万个字符，文本最多读取前 70 万字节。扫描件需先识别文字。
- **阅读与预览**：支持 Markdown、表格、代码高亮、数学公式、Mermaid、HTML 和 SVG 预览。远程 Markdown 图片以链接展示。长对话会先展示最近的消息。
- **搜索与生图**：Responses 支持 `web_search`，Chat Completions 尝试使用服务商兼容参数。第三方搜索需要在 **设置 → 搜索** 填写 Exa API Key，由模型决定是否查询。生图使用 `/v1/images/generations`。搜索、推理、视觉和生图能力取决于服务商与模型。

## 数据与隐私

聊天记录、附件内容、提示词和渠道配置位于 `~/Library/Application Support/ChatX/`。部分偏好保存在 macOS 用户默认设置中。迁移前请退出应用并备份数据目录，迁移后重新核对所选渠道和模型。

**渠道和 Exa 的 API Key 分别以明文保存在 `providers.json` 和 `settings.json` 中。导出的渠道 JSON 也包含密钥。** 请妥善保管这些文件，避免提交到公开仓库。若文件读取或解码失败，应用会提示并停止覆盖对应文件。请先备份原文件，修复或恢复备份后重启；期间的更改可能无法保存。

发送消息时，模型服务会收到相关上下文及附件内容。自动生成标题时，首条消息的文字会发送给标题模型，可在 **设置 → 通用** 核对标题渠道。启用 Exa 时，搜索词会发送给 Exa，结果再交给模型。临时聊天只控制 ChatX 的本地历史，服务商的数据保留规则仍然适用。

## 开发与测试

在有图形登录会话的 macOS 上，完成构建后使用 Python 3 运行离线回归：

```sh
python3 scripts/test-offline.py
```

测试使用临时目录、独立偏好设置和本机回环地址上的模拟服务，覆盖数据恢复、导入、临时聊天、流式异常、转录渲染、搜索状态和剪贴板。无需真实 API Key。

可选联网测试会调用真实服务。`scripts/test-reasoning-stream.swift` 和 `scripts/test-web-search-stream.swift` 使用 `CHATX_TEST_API_HOST`、`CHATX_TEST_API_KEY`、`CHATX_TEST_MODEL`，可选 `CHATX_TEST_API_STYLE`（默认 `openai-response`）。搜索测试还需要 `CHATX_EXA_API_KEY`。图片测试 `scripts/test-image-endpoint.mjs` 需要支持 `fetch` 的 Node.js，以及 `CHATX_IMAGE_ENDPOINT`、`CHATX_IMAGE_MODEL`、`CHATX_IMAGE_API_KEY`。

第三方渲染资源及许可文件位于 [Transcript/vendor](Sources/ChatX/Transcript/vendor/)。
