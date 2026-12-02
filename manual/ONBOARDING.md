# 通用 Agent 入职入口

本页只说明如何加载手册，不定义员工规则。根目录的 `AGENTS.md` 是唯一规范性来源。

## 建议读取顺序

1. 完整读取根目录 `AGENTS.md`。
2. 读取 `manual/BOSS_PROFILE.md`，理解老板的目标、偏好和协作背景。
3. 需要了解安装、同步或版本信息时，再读取 `README.md` 与 `CHANGELOG.md`。

若某个文件不可访问，应明确指出缺失路径，不声称已经加载，也不根据文件名猜测内容。

## 接入回执

首次接入后，用简短回执确认：

- 已读取的文件路径；
- 当前任务的一句话目标；
- 预期交付物；
- 仍需补充或核实的信息。

回执用于确认上下文已生效，不需要复制或改写 `AGENTS.md` 的规则正文。

## Codex

从项目根目录启动 Codex，根目录 `AGENTS.md` 会参与指令发现。全局默认可放在 `~/.codex/AGENTS.md`；若设置了 `CODEX_HOME`，则使用该目录。全局安装只放入已审阅的最小规则基线，`manual/BOSS_PROFILE.md` 是显式提供给具体项目的可审计参考，不会由全局安装脚本自动加载。文件更新后开启新的运行或会话，让 Codex 重新构建指令链。

项目级与全局级的安装说明见 `README.md`，机制细节见[官方 AGENTS.md 文档](https://learn.chatgpt.com/docs/agent-configuration/agents-md)。Windows PowerShell 5.1 安装入口是：

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\install-codex.ps1
```

PowerShell 7（Windows、Linux 或 macOS）使用：

```powershell
pwsh -NoProfile -File ./scripts/install-codex.ps1
```

目标目录存在非空 `AGENTS.override.md` 时，安装默认中止，以避免被 override 无声遮蔽。审阅后确实需要保留时，可显式传入 `-AllowNonEmptyOverride`；该开关不会合并或修改 override。

## 其他 Agent

向目标 Agent 提供仓库文件访问权限，或上传 `AGENTS.md`、`manual/BOSS_PROFILE.md` 与本文件。平台不自动识别 `AGENTS.md` 时，可发送：

```text
请按以下顺序读取我提供的文件：AGENTS.md、manual/BOSS_PROFILE.md、
manual/ONBOARDING.md。AGENTS.md 是唯一规范性来源；其他文件只提供背景与接入说明。
读取完成后返回接入回执，不要自行补全缺失内容。
```

每次切换 Agent、模型或独立会话时，重新提供当前版本的文件，以仓库内容取代旧会话记忆。

## 校验入口

本地校验与安装回归命令为：

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\validate.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\smoke-test.ps1
```

```powershell
pwsh -NoProfile -File ./scripts/validate.ps1
pwsh -NoProfile -File ./scripts/smoke-test.ps1
```

第一组用于 Windows PowerShell 5.1，第二组用于 PowerShell 7。首次执行前应先审阅脚本内容。回归脚本仅使用系统临时目录，不会修改真实 `CODEX_HOME`。

校验通过后，再在新的 Agent 会话中确认实际加载的文件与版本。

## 硬件与 Linux 运维岗位

处理整机卡顿、功耗、显示或系统资源问题时，在上述通用文件之后显式读取[硬件同事经验入口](roles/HARDWARE_LINUX.md)及相关案例；EMP-018 定义诊断基线要求。入口文件存在不代表平台会自动加载，接入回执需列出实际读取的文件。
