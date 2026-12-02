# Agent 员工手册

这是一套可复用的 Agent 入职资料，用于把老板的长期偏好、协作方式和员工规则稳定地带到新的 Agent 与项目中。

根目录的 `AGENTS.md` 是本仓库唯一的规范性来源。其他文档只负责接入、解释和背景补充；发现表述冲突时，以 `AGENTS.md` 为准，不在其他文件另建一套规则。

## 文件入口

| 路径 | 用途 |
| --- | --- |
| [`AGENTS.md`](AGENTS.md) | Agent 员工规则的唯一规范性来源 |
| [`manual/BOSS_PROFILE.md`](manual/BOSS_PROFILE.md) | 老板画像与协作背景，不新增规则 |
| [`manual/ONBOARDING.md`](manual/ONBOARDING.md) | 不同 Agent 的通用接入流程 |
| [`manual/OPERATING_PLAYBOOK.md`](manual/OPERATING_PLAYBOOK.md) | 与规则编号对应的执行示例 |
| [`manual/SCENARIO_TESTS.md`](manual/SCENARIO_TESTS.md) | 规则行为的场景回归检查 |
| [`CHANGELOG.md`](CHANGELOG.md) | 手册版本与变更记录 |
| [`scripts/install-codex.ps1`](scripts/install-codex.ps1) | Codex 全局安装入口 |
| [`scripts/validate.ps1`](scripts/validate.ps1) | 本地结构与内容校验入口 |
| [`scripts/smoke-test.ps1`](scripts/smoke-test.ps1) | 在临时目录回归测试安装、备份与覆盖保护 |

## 接入 Codex

### 项目级

把本仓库的 `AGENTS.md` 放在目标项目根目录，并把所需背景文档一并保留。Codex 从项目根目录启动时会自动发现该文件；项目自身已有 `AGENTS.md` 时，先人工合并并消除冲突，不直接覆盖。

### 全局级

若希望所有 Codex 项目继承同一套默认约定，可将审阅后的内容安装到 Codex 主目录的 `AGENTS.md`：默认位置是 `~/.codex/AGENTS.md`，Windows 通常对应 `$env:USERPROFILE\.codex\AGENTS.md`；设置过 `CODEX_HOME` 时以该目录为准。

全局安装是一个独立、经审阅的最小基线：脚本只复制根目录 `AGENTS.md`，不会复制或自动加载 `manual/BOSS_PROFILE.md`。详细老板画像是可审计、可修正的协作参考，只在具体项目确有需要时显式提供，不应作为所有任务的隐式全局指令。

安装脚本执行整体替换，不自动合并。已有全局文件时先查看差异并保留原有有效配置；可先预演，再执行安装。脚本会在目标目录内暂存并校验新文件，然后原子替换；默认为已有文件创建唯一、持久且经哈希校验的备份。`-SkipBackup` 可关闭持久备份，但安装期间仍会保留临时回滚副本。

需要恢复旧规则时，先从脚本输出确认备份路径，再将对应的 `AGENTS.md.backup-*` 复制回 Codex 主目录的 `AGENTS.md`；恢复后新开一个 Codex 任务或会话使其重新加载。

如果 Codex 主目录已有非空 `AGENTS.override.md`，它可能使新安装的 `AGENTS.md` 不生效，因此脚本默认中止。应先人工审阅、合并或移除 override；若确实要在保留它的情况下安装，显式传入 `-AllowNonEmptyOverride`。该开关只表示已知情，不会修改 override。

Windows PowerShell 5.1：

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\install-codex.ps1 -WhatIf
```

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\install-codex.ps1
```

PowerShell 7（Windows、Linux 或 macOS）：

```powershell
pwsh -NoProfile -File ./scripts/install-codex.ps1 -WhatIf
pwsh -NoProfile -File ./scripts/install-codex.ps1
```

需要安装到自定义位置时传入 `-CodexHome <目录>`。脚本使用 PowerShell 的 FileSystem provider 解析路径，支持 `~`、相对于当前 PowerShell 位置的路径、空格和中文，并会拒绝 Registry 等非文件系统 provider。Codex 的发现顺序、覆盖规则和验证方式见[官方 AGENTS.md 文档](https://learn.chatgpt.com/docs/agent-configuration/agents-md)。

## 接入其他 Agent

让目标 Agent 完整读取 `AGENTS.md`，再读取 `manual/BOSS_PROFILE.md` 和 `manual/ONBOARDING.md`。若平台不能访问仓库文件，直接提供原文或上传文件，不手写规则摘要，以免版本漂移。

可使用下面的中性启动提示：

```text
请先完整读取 AGENTS.md，并将它作为本手册唯一的规范性来源；再读取
manual/BOSS_PROFILE.md 与 manual/ONBOARDING.md 获取协作背景和接入说明。
读取后只报告已加载的文件、你理解的当前目标和仍缺少的信息，不要改写规则。
```

## 更新与校验

规则变更只写入 `AGENTS.md`，背景变化只写入对应手册文件，并在 `CHANGELOG.md` 记录版本和理由。校验与安装回归命令为：

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\validate.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\smoke-test.ps1
```

```powershell
pwsh -NoProfile -File ./scripts/validate.ps1
pwsh -NoProfile -File ./scripts/smoke-test.ps1
```

第一组命令用于 Windows PowerShell 5.1，第二组用于 PowerShell 7。`-ExecutionPolicy Bypass` 只作用于本次启动的 Windows PowerShell 进程；非 Windows 平台不使用该开关。首次运行前仍应先审阅脚本内容。回归脚本只在系统临时目录中安装并在结束时清理，不会改动真实 `CODEX_HOME`。

提交前至少确认 Markdown 链接有效、中文编码正常、行尾一致，并让一个全新会话复述其实际加载的指令来源。

## 岗位经验入口

- [硬件与 Linux 运维同事](manual/roles/HARDWARE_LINUX.md)：整机性能基线、功耗/频率与换页优先核查，以及2026-12-02卡顿恢复案例。通过[入职入口](manual/ONBOARDING.md)显式加载。
