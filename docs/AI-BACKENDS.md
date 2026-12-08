# 把 MiniMax 接入 Craft Anything(可复现步骤)

> 背景: 本项目用 [Craft Anything](https://github.com/) 做二进制取证与 AI 分析。
> Craft Anything 本身**只是个工具**, 任何 AI 都能接进去 —— 不必绑定某一家。
> 这份文档记录的是"把 MiniMax 接进去"这条路怎么走通, 以及踩过的坑。

---

## 1. 一句话结论

Craft Anything 支持 5 种后端类型:

| kind | 协议 | 说明 |
|---|---|---|
| `anthropic` | Anthropic Messages API | Claude 官方, 也接受自定义 base_url |
| `openai` | OpenAI Chat Completions | |
| `openrouter` | OpenAI 兼容 | 走 OpenRouter |
| `openai_compatible` | OpenAI 兼容 | **任意 OpenAI 兼容端点**(Ollama / LM Studio / 任意 API) |
| `agent_cli` | 本地 agent CLI | Claude Code / Codex / Gemini CLI 等 |

**MiniMax 这边有个协议限制**, 见下。

---

## 2. 踩到的坑: MiniMax 的 Anthropic 端点只认 Bearer

MiniMax 的 Anthropic 兼容端点是:

    POST https://agent.minimax.cn/mavis/api/v1/llm/v1/messages
    认证: Authorization: Bearer <token>

但 Craft Anything 的 `--kind anthropic` 走标准 Anthropic SDK, 发的是:

    x-api-key: <key>
    anthropic-version: 2023-06-01

直接对接的结果:

| 方案 | 结果 |
|---|---|
| `--kind anthropic` 直连 | **401** `{"code":401,"message":"token is required"}` |
| `--kind openai_compatible` 直连 | **503** `direct_route_not_configured` |

第二条 503 很关键: 它说明 **这个 token 只开通了 Anthropic 路由**, OpenAI 路由没配。
所以不是"换个 kind"能解决的, 得做**协议头转换**。

实测各端点的认证方式:

    Authorization: Bearer  -> 200 ✅
    x-api-key              -> 401
    api-key                -> 401

---

## 3. 解法: 本地 Anthropic 协议代理

仓库里的 `scripts/minimax-anthropic-proxy.py` 就是干这个的:
监听 127.0.0.1, 收到 Anthropic 请求后**只替换认证头**, 原样转发给 MiniMax。

    请求:  x-api-key: <任意>        (Craft Anything 发的)
    转发:  Authorization: Bearer <token>   (MiniMax 认的)
    响应:  原样返回 (两边都是 Anthropic 格式, 不需要转换 body)

**为什么放仓库而不是放临时目录**: 这条路是**可复现**的,
下一个 AI / 贡献者照着做就能用上 MiniMax 做分析, 不用重新踩一遍。

### 用法

```bash
# 1. 起代理(只听本机)
python3 scripts/minimax-anthropic-proxy.py --port 18765 &

# 2. 注册后端(key 从环境变量读, 永远不进命令行)
export MINIMAX_CA_TOKEN="local-proxy"
craft-anything-cli ai add MiniMax --kind anthropic \
  --base-url "http://127.0.0.1:18765" \
  --model "MiniMax-M3.1-Flash" \
  --key-env MINIMAX_CA_TOKEN

# 3. 验证(应该看到 reply 而不是报错)
craft-anything-cli ai test MiniMax
#   -> {"backend":"MiniMax","latency_ms":1258,"reply":"ready","version_only":false}

# 4. 用它分析
craft-anything-cli chat --backend MiniMax --format text "你的问题"
```

### 安全设计

- 只监听 `127.0.0.1`, 不对外暴露
- token 从本地凭据文件**现读**, 不落盘、不进命令行、不打日志
- 代理**只读**凭据文件; 刷新后的 token 只缓存在内存
  (凭据文件属于运行中的 MCode 自己的状态, 其它进程无权修改)
- 请求体原样透传, 不记录内容

---

## 4. 换成别的 AI 怎么办

这个方案**不限于 MiniMax**。如果你的 AI 服务是 OpenAI 兼容的(本地 Ollama / LM Studio / 云端):

```bash
craft-anything-cli ai add "你的AI" --kind openai_compatible \
  --base-url "http://127.0.0.1:11434/v1" \
  --model "你的模型名" \
  --key-env YOUR_API_KEY_ENV
```

如果它是 Anthropic 兼容但认证头不是 `x-api-key`, 用本仓库的代理做同样的头转换即可。

本地 agent CLI(Claude Code / Codex / Gemini CLI)则用 `--kind agent_cli`,
Craft Anything 会以 `<program> exec --json ...` 的形式调用它。

---

## 5. 本机现状(2026-12-08 实测)

| 后端 | 类型 | 状态 |
|---|---|---|
| Codex | agent_cli | 已配置, 但 `codex exec` 因 OAuth 403 失败 |
| **MiniMax** | anthropic (经本地代理) | **可用**, 实测 reply 正常, 延迟 ~1.3 s |
| Antigravity | agent_cli | 已检测到, 本轮未接入 |
| DeepSeek Harness | agent_cli | 已检测到, 本轮未接入 |
| Kimi K3.1 Pro (OpenRouter) | openrouter | 缺 OpenRouter key |

`craft-anything-cli doctor` 里 `ai:Codex` 报 "ok" 是**误导性**的 ——
它只跑了 `codex --version`, 没发真实请求。**判断后端是否可用要看 `ai test` 的
`version_only` 字段**: `false` 才是真的通了。

---

## 6. Craft Anything 能给本项目带来什么

它不是"又一个 AI", 它是一个**证据链工具**: 每个结论都带 evidence id,
可以复核。这解决了本项目早期的一个问题 —— 结论没有出处。

本仓库 `docs/CA-REPORT.md` 就是它生成的(6 条发现 / 8 条证据),
其中一条是**上轮靠人工 grep 得出的结论的权威版本**:

> 两份 IL2CPP 元数据都被加密:
> `global-metadata.dat` 熵值 **7.997**, magic `0x57caecdb` / `0x57f6faeb`,
> 而不是 Unity 的 `0xfab11baf`。

人工 grep "0 命中"只能说明"没搜到", 熵值+magic 才是**为什么搜不到**的答案。

### 常用命令

```bash
# 看这个安装能干什么
craft-anything-cli capabilities

# 体检(含 AI 后端)
craft-anything-cli doctor

# 对目标做初步分析
craft-anything-cli --deep triage "<游戏目录>"

# 读 Unity IL2CPP 里的类/方法/字段名
craft-anything-cli --deep game-unity-code-names-show \
  --path "<global-metadata.dat>" --view types

# 二进制里找字符串(utf8 + utf16le)
craft-anything-cli --deep native-bytes-find --text "Effect" --path "<文件>"

# 记录发现 -> 生成带证据账本的报告
craft-anything-cli --project proj.cany core-finding-record \
  --statement "..." --confidence observed --evidence-ids '[...]'
craft-anything-cli --project proj.cany report --output-format md
```

> 注意: `--deep` 是必须的。Clean room 模式**不读**目标内部内容,
> 读二进制/源码类工具会直接报 `feature_missing`。
