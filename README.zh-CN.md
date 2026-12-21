<div align="center">

<img src="docs/icon.png" width="88" height="88" alt="RexStage 图标" />

# RexStage

**在 [Rex](https://www.superlogical.com/rex) 终端旁，直接看懂 Coding Agent 产出的一切。**

[English](README.md) · [路线图](ROADMAP.md) · [架构图](docs/how-it-works.svg) · [Agent CLI 指南](AGENTS.md)

</div>

<br />

<img src="docs/hero.png" alt="Rex 终端与 RexStage 实机界面。">

## 核心价值

用 Coding Agent 写代码时，它会源源不断地产出网页、HTML 报告、Markdown 方案、Mermaid 图、界面截图、录屏和 PDF——来回切浏览器、Finder 和播放器非常打断心流。RexStage 把它们全部收进 Rex 终端旁边的一块原生预览工作区：

- **Agent 产出的所有格式，一处直看** — 本地开发服务、HTML 报告、离线 Markdown（含 Mermaid 流程图与 KaTeX 公式）、图片、音视频与 PDF 全支持，文件改动自动热更，不用装三四个碎片预览插件。
- **改图即时 Diff & 视频逐帧审片** — Agent 重新生成界面图或效果图时，直接拖滑杆（`D`）或按住 `B` 对比改前改后；录屏支持 `,`/`.` 逐帧步进和一键 `S` 截帧存 PNG。
- **看到哪里，一键回传给 Agent** — 按 `Shift+Cmd+C`（或 `rexstage context --screenshot`），把当前路径、Markdown 所在章节、选中文本、视频时间码和截图一次性贴回给左侧 Agent，闭环极快。
- **离开电脑，手机也能看 Mac 上的预览** — 复用 Rex 内置 Tailscale 隧道（`rexstage remote` 或在远程端按回车），iPhone / iPad / 远程 Mac 零配置浏览 Mac 上打开的全部报告与媒体，不暴露控制面权限。
- **不改默认浏览器，不打扰日常操作** — 本地文件和 `localhost` 直开右侧工作区，公网链接继续走你习惯的浏览器；随时按 `Cmd+O` 交回外部软件。

## 一键安装

需要 macOS 14+、[Rex](https://www.superlogical.com/rex/docs/installation) 以及 `jq`（`brew install jq`）。

```sh
curl -fsSL https://raw.githubusercontent.com/wuyuxiangX/rexstage/main/install.sh | sh
```

*（优先直接下载 GitHub Release 预编译包，无需装 Xcode 工具链；若无预编译包则自动源码编译。后续直接运行 `rexstage update` 即可升级，或 `rexstage update --check` 检查更新。）*

## 常用命令

```sh
rexstage open localhost:3000                 # 在终端旁预览本地开发服务
rexstage open ./README.md                    # 离线 Markdown + Mermaid + KaTeX
rexstage diff ./before.png ./after.png       # 图片改前/改后滑杆 Diff
rexstage open ./demo.mp4                     # 审片播放器（逐帧步进 + 截帧 PNG）
rexstage remote                              # 在 iPhone / 远程 Mac 打开远程预览
rexstage context --screenshot                # 一键把当前画面上下文回传给 Agent
```

## 高频快捷键

| 快捷键 | 功能 |
| --- | --- |
| `Shift+Cmd+B` / `Shift+Cmd+O` | 打开工作区 · 从当前终端快速挑选链接/文件 |
| `Shift+Cmd+C` | 复制当前画面上下文（含截图）发给 Agent |
| `Cmd+O` / `Shift+Cmd+I` | 交给外部默认软件打开 · 隐藏顶栏禅模式 |
| `D` / `B` · `S` / `,` `.` · `T` | 图片对比 · 视频截帧/逐帧 · Markdown 大纲（视图内按 `?` 看全部） |
| `Enter`（远程 Rex 分屏内） | 在手机 / 远程 Mac 上打开 Remote Stage Hub |

完整 CLI 与 Agent 自动化文档见 [AGENTS.md](AGENTS.md)（或运行 `rexstage skill`）。

## Rex 插件三件套

- **[rex-worktree](https://github.com/wuyuxiangX/rex-worktree)** — 原生 Git Worktree 工作流（1 项目 = 1 Session，1 Worktree = 1 Tab）
- **[rex-agent-resume](https://github.com/wuyuxiangX/rex-agent-resume)** — Rex 重启后 AI Coding Agent 会话原样恢复

## 协议

MIT License，详见 [LICENSE](LICENSE) 与 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。底层 macOS 窗口贴合思路最初源自 [`acoyfellow/rexweb`](https://github.com/acoyfellow/rexweb)（MIT）。
