# my_configs

个人开发环境配置集合。

## 文件组织

```text
.
├── btop/               # btop 监控工具配置
├── carapace/           # Carapace 补全桥接与命令规格
├── clangd/             # clangd 语言服务器配置
├── claude/             # Claude Code 的代理、命令与技能配置
├── codex/              # Codex 的代理规则与本地技能
│   ├── AGENTS.md       # 全局开发约定
│   └── skills/         # PR、部署等可复用工作流
├── fish/
│   ├── config.fish     # Fish 启动入口与交互环境初始化
│   ├── functions/      # Fish 自动加载的独立命令函数
│   └── tests/          # Fish 命令的独立行为测试
├── fonts/              # 终端与编辑器使用的字体文件
├── nushell/
│   ├── config.nu       # Nushell 启动入口与交互环境初始化
│   └── functions/      # Nushell 自定义命令
├── nvim/               # Neovim 配置（支持 NVIM_MINIMAL 极简模式）
│   ├── lua/            # 运行时配置与自定义命令
│   └── tests/          # Headless 行为测试
└── starship.toml       # Starship 跨 Shell 提示符配置
```
