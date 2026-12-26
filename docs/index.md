---
layout: default
title: Home
nav_order: 1
---

<div class="hero">
  <p class="hero-title">Your Personal AI Agent,<br>Native to Neovim.</p>
  <p class="hero-subtitle">
    An extensible AI agent runtime built around Neovim. Connect AI models,
    persistent memory, local tools, MCP servers, and messaging platforms —
    all within one unified environment.
  </p>
  <div class="hero-actions">
    <a href="./getting-started/installation/" class="btn fs-5">Get Started</a>
    <a href="https://github.com/wsdjeg/chat.nvim" class="btn fs-5">View on GitHub</a>
    <a href="https://github.com/wsdjeg/chat.nvim/releases" class="btn fs-5">Releases</a>
  </div>
  <p class="hero-stats">
    28 AI providers · 52 built-in tools · three-tier memory · MCP · 7 IM integrations · built-in HTTP API
  </p>
</div>

<img class="hero-image" src="https://github.com/user-attachments/assets/d8098b56-053d-442b-b0c0-a97728ab799a" alt="chat.nvim">

---

## 🤔 Why chat.nvim?

<div class="feature-grid">
  <div class="feature-card">
    <h3>🤖 An agent, not just a chat box</h3>
    <p>Reads and writes files, runs Git, greps your codebase, searches the web, and drives build targets — 52 local tools plus any MCP server you plug in.</p>
  </div>

  <div class="feature-card">
    <h3>🧠 It remembers you</h3>
    <p>Working, daily, and long-term memory are extracted from conversations and recalled by priority, so context survives across sessions and restarts.</p>
  </div>

  <div class="feature-card">
    <h3>📍 Stays where you work</h3>
    <p>Lives in your editor with parallel sessions per working directory — and reaches you over Discord, Lark, Slack, Telegram, or a plain HTTP API.</p>
  </div>
</div>

---

## ✨ Key Features

<div class="feature-grid">
  <div class="feature-card">
    <h3>🧠 Three-Tier Memory</h3>
    <p>Working, daily, and long-term memory system with automatic extraction and priority-based retrieval.</p>
  </div>

  <div class="feature-card">
    <h3>🔥 28 AI Providers</h3>
    <p>DeepSeek, OpenAI, Anthropic, GitHub Models, Gemini, Ollama, Qwen, Volcengine, Moonshot, and more — with multi-key rotation and automatic failover.</p>
  </div>

  <div class="feature-card">
    <h3>🛠️ 52 Built-in Tools</h3>
    <p>File operations, Git integration, web search and fetch, email, scheduling, user profiles, plans, plus your own custom tools.</p>
  </div>

  <div class="feature-card">
    <h3>🔍 Lazy Tool Discovery</h3>
    <p>Only essential tools are sent with each request; the rest are activated on demand through a built-in catalog, keeping prompts small.</p>
  </div>

  <div class="feature-card">
    <h3>🔄 Parallel Sessions</h3>
    <p>Run multiple conversations with different AI models and working directories, each maintaining separate context and settings.</p>
  </div>

  <div class="feature-card">
    <h3>🔌 MCP Protocol</h3>
    <p>Native Model Context Protocol support for extended tool capabilities via stdio and HTTP transports.</p>
  </div>

  <div class="feature-card">
    <h3>💬 IM Integration</h3>
    <p>Connect Discord, Telegram, Slack, Lark, DingTalk, WeCom, and WeChat for remote AI interaction.</p>
  </div>

  <div class="feature-card">
    <h3>🌐 HTTP API</h3>
    <p>Built-in HTTP server for receiving external messages with API key authentication.</p>
  </div>

  <div class="feature-card">
    <h3>👤 User Profiles</h3>
    <p>Manage user profiles (人物画像) for personalized, context-aware AI assistance with per-user preferences and skills.</p>
  </div>

  <div class="feature-card">
    <h3>⏰ Scheduled Tasks</h3>
    <p>Create one-time or recurring scheduled tasks that trigger LLM actions, stored on disk so periodic ones keep running across Neovim restarts.</p>
  </div>

  <div class="feature-card">
    <h3>📝 Zettelkasten</h3>
    <p>Note-taking support via zettelkasten.nvim integration for knowledge management.</p>
  </div>

  <div class="feature-card">
    <h3>⚡ Streaming Responses</h3>
    <p>Real-time AI responses with cancellation support, RenderMarkdown rendering, auto-continuation, and token usage tracking.</p>
  </div>

  <div class="feature-card">
    <h3>🖼️ Multimodal Image Input</h3>
    <p>Attach local pictures with <code>/image</code> or the <code>images</code> field of <code>POST /</code>; the model sees them through OpenAI, Anthropic and Gemini protocols while the history keeps only the reference.</p>
  </div>

  <div class="feature-card">
    <h3>🎙️ Speech Recognition</h3>
    <p>Transcribe recorded audio with <code>POST /asr</code>: a client only records, chat.nvim hands the WAV to an ASR engine (DeepSeek by default, or local whisper.cpp, Alibaba Bailian, Baidu Qianfan, Tencent Cloud) and answers the text with its language and duration. <code>GET /asr</code> lists the engines and <code>?engine=</code> or a per-session <code>asr_engine</code> picks one.</p>
  </div>
</div>

---

## 🚀 Quick Start

### Installation

Using [lazy.nvim](https://github.com/folke/lazy.nvim):

```lua
{
  'wsdjeg/chat.nvim',
  dependencies = {
    'wsdjeg/job.nvim', -- Required
    'wsdjeg/picker.nvim', -- Optional but recommended
  },
}
```

Using [nvim-plug](https://github.com/wsdjeg/nvim-plug):

```lua
require('plug').add({
  {
    'wsdjeg/chat.nvim',
    depends = {
      'wsdjeg/job.nvim', -- Required
      'wsdjeg/picker.nvim', -- Optional but recommended
    },
  },
})
```

> **Requires** Neovim 0.9+ and [job.nvim](https://github.com/wsdjeg/job.nvim).
> See the [Installation Guide](./getting-started/installation/) for detailed setup instructions.

### Configure and run

```lua
require('chat').setup({
  provider = 'deepseek',
  model = 'deepseek-v4-flash',
  api_key = {
    deepseek = 'your-deepseek-api-key',
  },
})
```

Then run `:Chat`, type your prompt, and press `<CR>`.

---

## 📚 Documentation

- [Getting Started](./getting-started/) - Setup and prerequisites
- [Configuration](./configuration/) - Customize chat.nvim settings
- [Usage](./usage/) - Commands, keybindings, and workflows
- [Providers](./providers/) - Configure AI providers
- [Tools](./tools/) - Explore available tools
- [Memory System](./memory/) - Three-tier memory architecture
- [API](./api/) - External integration via HTTP
- [MCP](./mcp/) - Model Context Protocol integration
- [IM Integration](./integrations/) - Messaging platform integrations

---

## 💬 Community

- **GitHub**: [wsdjeg/chat.nvim](https://github.com/wsdjeg/chat.nvim)
- **Issues**: [Report bugs or request features](https://github.com/wsdjeg/chat.nvim/issues)
- **Author**: [wsdjeg](https://wsdjeg.net/)

---

## 📄 License

chat.nvim is released under the [GPL-3.0 License](https://github.com/wsdjeg/chat.nvim/blob/master/LICENSE).

