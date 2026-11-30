# DSH 整机配置快照

> 把**这台机器的 DeepSeek Harness 配置**存进 git：重装系统或换机后，一条命令恢复
> 模型、思考强度、权限预设、界面、主题、插件集合与版本。

**边界**：这里存的是**配置与清单**，不含凭据、会话、日志、`node_modules`，也不 vendor 第三方插件代码。
所有文件在导出时经过密钥特征扫描，命中即拒绝写入。

## 一条命令恢复

前置：装好 DSH 桌面版并**启动过一次**（让它生成 `%USERPROFILE%\.dsh\profiles\desktop`），机器上有 Node.js。

```powershell
# 预览会改什么（不落盘）
pwsh -File dsh-config/scripts/apply.ps1 -WhatIf

# 实际应用：备份 → 写入 → pnpm install → 逐项校验
pwsh -File dsh-config/scripts/apply.ps1
```

`apply.ps1` 做四件事，每步都可核对：

| 步骤 | 行为 | 失败时的退出码 |
|---|---|---|
| 1. 备份 | 把将被覆盖的文件复制到 `%USERPROFILE%\.dsh\.config-backup\<时间戳>\`，逐文件 SHA256 校验 | `4` |
| 2. 写入 | 复制 5 个配置文件，复制后回读哈希比对 | `4` |
| 3. 装依赖 | 依次尝试 **DSH 自带 pnpm** → PATH 上的 pnpm → `corepack pnpm` → `npx pnpm@11`，执行 `pnpm install --frozen-lockfile` | `5` |
| 4. 校验 | 逐个检查 `package.json` 声明的依赖是否真的装到 `node_modules`，打印版本 | `6` |

装完**重启 DSH**，再跑 `check.ps1` 确认与快照一致。

离线机器可以只铺配置：`apply.ps1 -SkipInstall`，之后在 DSH 插件管理里按 `package.json` 的 bundle 列表安装。

## 快照里有什么

| 文件 | 内容 | 为什么需要 |
|---|---|---|
| `profile/package.json` | 依赖版本范围 + `dsh.profile.bundles`（**14 个 bundle，顺序即补丁层顺序**） | 决定装什么、按什么顺序加载 |
| `profile/cordis.patch.yml` | 所有 GUI 改过的设置：默认模型 `deepseek-flash`（思考强度 `max`）、权限预设（默认 `danger-full-access`）、聊天与设置页选项、插件市场索引、`dsh-claude-style` 主题参数、模型上下文窗口定义、agent 预设 `ops-ptc` | 这是"配置"的主体，不恢复它等于换了台默认设置的 DSH |
| `profile/cordis.yml` | profile 根（空数组，真正配置在补丁层） | 保证结构一致 |
| `profile/pnpm-lock.yaml` | 解析后的精确版本 | 复现同一套插件版本 |
| `profile/pnpm-workspace.yaml` | `nodeLinker: hoisted` 等包管理器选项 | 与锁文件配套，缺了会换一种依赖布局 |

当前第三方插件（均为 MIT，仓库只记录版本与配置）：

| 插件 | 版本 | 上游 | 作用 |
|---|---|---|---|
| `dsh-ops` | 0.5.5 | [T-Auto/dsh-ops](https://github.com/T-Auto/dsh-ops) | 原生文件与 PTC 工具、Bash 载荷、PowerShell 集成（`ops_*` 工具来自它） |
| `dsh-claude-style` | 0.13.3 | [Nwflower/dsh-claude-style](https://github.com/Nwflower/dsh-claude-style) | Web GUI 主题与布局 |
| `dsh-purge-archived` | ^1.0.1 | [trimine/dsh-purge-archived](https://github.com/trimine/dsh-purge-archived) | 彻底清理已归档会话 |

## 明确不备的、以及为什么

| 不备的东西 | 位置 | 原因 | 重装后怎么办 |
|---|---|---|---|
| 账号与凭据 | `~/.dsh/.credentials.yaml` | 明文密钥，公开仓库绝不收录 | 在 DSH 里登录一次 |
| 会话与消息 | `~/.dsh/sessions/` | 私有数据、体积大 | 需要就单独用私密备份 |
| 日志 / 缓存 / 附件 | `~/.dsh/logs/`、`cache/`、`attachments/` | 运行时产物 | 自动重建 |
| 文件索引 | `~/.dsh/llm-deepseek/files-v3.json` | 索引缓存，含本机路径 | 自动重建 |
| 工作区列表 | `~/.dsh/storages/workspace.json` | 含真实本机路径与会话 ID | 重装后在 GUI 里重新添加目录 |
| 装好的依赖 | `profiles/desktop/node_modules/` | 构建产物，几十 MB | `apply.ps1` 按锁文件重装 |

> 换句话说：**能一键恢复的是"DSH 怎么配"，不能恢复的是"DSH 里有什么"和"你是谁"。**

## 更新快照（改了设置或插件之后）

```powershell
pwsh -File dsh-config/scripts/export.ps1 -WhatIf   # 先看会改哪些
pwsh -File dsh-config/scripts/export.ps1           # 真写：密钥扫描 + 逐文件哈希校验
git diff -- dsh-config/profile                     # 只提交有意为之的变化
```

`export.ps1` 在复制前扫描 `sk-…`、`ghp_…`、`github_pat_…`、`xoxb-…`、`AKIA…`、私钥块、
以及 `api_key = …` 之类的键值形态；命中就**拒绝导出并退出码 3**，避免把密钥提交进公开仓库。

## 核对（本机现状 vs 快照）

```powershell
pwsh -File dsh-config/scripts/check.ps1
```

只读比对：5 个文件的哈希、依赖名与版本范围、bundle 顺序、以及每个依赖在 `node_modules` 里的实际版本。
一致退出 `0`；有漂移退出 `1` 并逐条列出；profile 或快照缺失退出 `2`。

## 目录结构

```
dsh-config/
├── README.md
├── profile/                 ← 5 个配置文件，即"一键应用"的全部输入
│   ├── package.json
│   ├── cordis.yml
│   ├── cordis.patch.yml
│   ├── pnpm-lock.yaml
│   └── pnpm-workspace.yaml
└── scripts/
    ├── apply.ps1            ← 现场应用：备份 → 写入 → 安装 → 校验
    ├── export.ps1           ← 从现场刷新快照：密钥扫描 + 哈希校验
    └── check.ps1            ← 只读漂移检查
```

脚本全部 **ASCII-only**，Windows PowerShell 5.1 与 PowerShell 7 双宿主解析通过；
`apply.ps1` / `export.ps1` 支持 `-WhatIf`。

## 维护约定

- 改过设置或装/删/升级插件后，跑一次 `export.ps1` 并提交；不跑的话 `check.ps1` 会以退出码 1 提醒漂移。
- 版本以 `package.json` 为准，`pnpm-lock.yaml` 只用于复现，不要手改。
- 换机恢复后先跑 `check.ps1`，再在 GUI 里核对模型与权限预设——这两项影响最大。
- 凭据永远只走 DSH 自己的登录流程，不进入本目录。

---

<p align="right"><sub><a href="../README.md">← 笔记本目录</a> · <a href="./profile/package.json">package.json</a> · <a href="./scripts/apply.ps1">apply.ps1</a></sub></p>
