# 变更日志

本文件记录 Agent 员工手册的重要变化。版本号采用语义化版本：员工规则发生不兼容变化时提升主版本，新增兼容内容时提升次版本，仅修正文案或缺陷时提升修订版本。

## [Unreleased] - feishu-log-relay-handbook 分支

### 新增

- 增加 `manual/projects/FEISHU_LOG_RELAY.md`：飞书日志分析机器人项目经验手册，含 14 条真实踩坑档案（现象/根因/修复/防再犯，覆盖长连接竞争消费、平台下载限额与 Range 绕行实测、spawn E2BIG 字节预算等）、12 条关键设计决策、与 GameMaster 手册交叉验证的通用经验及 8 条新条目、接手流程与交接清单，服务后续 Agent 应用研发与本项目交接。

## [0.1.0] - 2026-08-12

### 新增

- 建立以根目录 `AGENTS.md` 为唯一规范性来源的手册结构。
- 增加老板画像与通用 Agent 入职入口。
- 增加执行手册与 10 个规则场景测试，覆盖指令层级、授权边界、现场保护、验证和真实状态。
- 增加 Codex 项目级、全局级以及其他 Agent 的接入说明。
- 增加 UTF-8、LF 行尾和基础编辑格式约定。
- 增加 `scripts/install-codex.ps1`，支持路径/provider 校验、override 防遮蔽、预演、原子替换、哈希备份和失败回滚。
- 增加 `scripts/validate.ps1`、`scripts/smoke-test.ps1` 与 GitHub Actions 校验入口。
- 在 Windows PowerShell 5.1 与 Linux PowerShell 7 上回归验证规则结构和安装流程。
