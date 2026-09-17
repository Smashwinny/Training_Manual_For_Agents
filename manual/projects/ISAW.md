# ISAW 项目经验手册：手机应用开发与交接

> 本手册沉淀 ISAW（时空照片分享 App）从零到上线的全部实战经验，服务两类读者：
>
> 1. **接手 ISAW 的开发者或 Agent**——按"接手流程"一节执行，可在一天内跑通全链路；
> 2. **开发其他手机应用的团队**——"通用经验"一节是从真实故障中抽象出的可复用原则，与具体业务无关。
>
> 内容来源：ISAW 仓库的 `CLAUDE.md` 踩坑记录（13 条已修复故障）、`README.md`、`docs/` 与部署脚本。每条经验都有线上事故佐证，不是理论推演。

---

## 一、项目速览

### 定位

ISAW = "我在这里，看到了这一刻"。用户拍照后，照片携带 GPS 与时间戳上传到云端地图；其他用户在指定时空范围内浏览，后端用视觉 AI 抽取语义标签支撑关键词搜索。典型场景：寻物（"附近 2 小时内谁拍到了一只柯基"）、地点叙事。

### 技术栈

| 层 | 选型 |
|---|---|
| Mobile | React Native 0.75 (bare) + TypeScript，react-native-amap3d（高德地图）、vision-camera、MMKV |
| Server | NestJS 10 + tsx，Drizzle ORM 0.36，Zod |
| DB | PostgreSQL 16 + PostGIS + pgvector |
| Storage | MinIO（开发）/ 阿里云 OSS（生产） |
| Queue | Redis 7 + BullMQ |
| AI | DashScope Qwen-VL-Max（标签+描述）、text-embedding-v3 |
| Auth | 阿里云短信 + JWT(1h) + Refresh Token(30d) |

### 仓库结构（pnpm monorepo）

```
Isaw/
├── mobile/                # React Native (bare) app —— 用 npm 装依赖，不用 pnpm
├── server/                # NestJS 后端 + BullMQ worker
├── packages/shared-types/ # 前后端共用 zod 模式 / DTO
├── infra/docker/          # docker-compose（PG / Redis / MinIO）+ volumes（数据目录）
├── docs/                  # architecture.md / api.md / RUNBOOK.md / decisions/(ADR)
├── start-dev.sh           # 本地开发环境一键启动
├── deploy.sh              # 阿里云部署脚本（本机执行）
└── cloud-setup.sh         # 服务器端安装脚本
```

### 文档地图（按阅读顺序）

| 顺序 | 文件 | 作用 |
|---|---|---|
| 1 | `README.md` | 项目全貌、技术栈、部署说明 |
| 2 | `docs/RUNBOOK.md` | 从裸机到真机跑通的操作手册 |
| 3 | `docs/architecture.md` | 拓扑、核心数据流、坐标系约定、状态机 |
| 4 | `CLAUDE.md` | 踩坑记录原文（本手册第三节的源头） |
| 5 | `CONTRIBUTING.md` | Git 协作约定、哪些文件两端各自生成 |
| 6 | `docs/api.md` + `docs/keys-checklist.md` | 接口细节、云服务密钥进度 |

---

## 二、接手 ISAW：第一天流程

### 1. 环境准备

Node ≥ 24、pnpm ≥ 9、Docker、JDK 17、Android SDK（platform-34）。Node/pnpm 版本以仓库 `.nvmrc` 和根 `package.json` 为准：

```bash
corepack enable && corepack prepare pnpm@9.12.0 --activate
pnpm install --frozen-lockfile
```

### 2. 跑通后端

```bash
./start-dev.sh    # 自动起 docker-compose、等 MinIO/PG 就绪、建 bucket、起 tsx watch、健康检查
curl http://localhost:3000/v1/healthz
# 期望: {"code":0,"msg":"ok","data":{"db":"ok","redis":"ok"}}
```

开发环境默认 `USE_MOCKS=true`，短信 / OSS / 视觉 AI 全部走 mock，**不需要任何阿里云密钥**即可开发；登录验证码固定为 `123456`。

### 3. 跑通移动端

```bash
cd mobile && npm install   # 必须用 npm：Metro 与 pnpm symlink 不兼容
cd android && ./gradlew assembleRelease
# 产物: mobile/android/app/build/outputs/apk/release/app-release.apk
```

- **真机内测装 release APK**：自包含 JS bundle，不依赖 Metro。
- debug APK 需要 Metro 在线，真机断网即白屏，只用于联机调试。
- release 默认用 debug.keystore 签名，**商店发布前必须换自签 keystore**，且 keystore 不入 Git（放密码库或 CI Secret）。

### 4. 冒烟验证清单

- [ ] `healthz` 返回 db/redis 均 ok
- [ ] 手机号 + `123456` 登录成功
- [ ] 拍照 → 填描述 → 发布，MinIO 控制台能看到对象
- [ ] 地图页能看到刚发布的照片（若看不到，先怀疑第三节第 13 条的缓存刷新问题）

### 5. 协作红线（来自 CONTRIBUTING.md）

- GitHub 是唯一源码基线；Windows / Ubuntu / 服务器**各自独立 clone**，不用共享目录或压缩包同步。
- 日常修改直接提交 `main`（要求 `main` 始终可构建），**禁止 force push**；只有高风险长周期改动才开分支。
- `node_modules/`、`dist/`、`.env`、`.env.production`、Docker volumes、签名文件**不入库、不跨机拷贝**；数据库跨机迁移用 `pg_dump`/`pg_restore`。

---

## 三、踩坑档案（13 条线上故障，按主题分组）

每条均按"现象 → 根因 → 修复 → 防再犯"记录。这些是 ISAW 用真实事故换来的，接手者应先通读，再动代码。

### 主题 A：移动端异步 API 必须设超时兜底

#### #1a 上传按钮无限 loading / network error

- **现象**：点"发布悬赏"后按钮永远转圈，最终 `upload failed: network error`。
- **根因**：`mobile/src/services/api/photos.ts` 用 `XMLHttpRequest` 直传 MinIO 预签名 URL，但**没设 `xhr.timeout`**。网络层一卡，XHR 不触发任何回调，Promise 永不 resolve，React Query 的 `isPending` 永远为 true。
- **修复**：`xhr.timeout = 30000`（后延长到 60s）+ 监听 `ontimeout` 主动 reject。
- **防再犯**：**任何把原生回调包装成 Promise 的代码，都必须有总超时**。没有超时机制的 Promise 是移动端"无限转圈"类 bug 的第一来源。

#### #4 寻宠页定位无限转圈

- **现象**：点"寻宠"Tab 永远显示"定位中..."。
- **根因**：`@react-native-community/geolocation` 在**缺少 Google Play Services 的国产手机**上，success/error 回调可能都不触发，外层 Promise 永不 resolve。
- **修复**：`Promise.race` 加 20 秒总超时，超时 resolve(null)，UI 降级为"定位失败"+ 重新定位按钮。
- **防再犯**：国产手机碎片化严重，系统 API 不回调是常态而非特例。定位、权限、推送等依赖 ROM 实现的功能，一律"超时 + 降级 UI + 手动重试入口"三件套。

### 主题 B：对象存储预签名直传

预签名 URL 直传是移动端上传的标准方案，但有四个对齐点，错一个就是 403/503/network error，且报错信息毫无指向性。

#### #1b ContentLength 与真实文件大小不一致

- **根因**：服务端 `signUploadUrl` 在 `PutObjectCommand` 传了 `ContentLength: opts.sizeBytes`，而移动端 `sizeBytes` 是**硬编码的 5MB 估算值**，与真实照片不符，MinIO 校验签名不匹配。
- **修复**：移除 `ContentLength`，让 MinIO 按实际 body 处理。
- **防再犯**：**不要把客户端估算值放进签名**。签名字段越少，可错点越少。

#### #1c AWS SDK v3 自动注入 checksum 参数

- **根因**：SDK v3 默认给预签名 URL 追加 `x-amz-checksum-*` 参数，而 RN 的 XHR 不会计算发送对应 header，MinIO 直接断连，RN 侧只显示 `network error`。
- **修复**：S3Client 配置 `requestChecksumCalculation: 'WHEN_REQUIRED'`。
- **防再犯**：SDK 升级可能悄悄改变签名行为。上传链路故障先 `curl -v` 对比签名参数与实际发送的 header。

#### #7 生产签名 URL 用了 LAN IP

- **根因**：NestJS `ConfigModule.forRoot()` 默认只读 `server/.env`，生产环境 fallback 到开发机配置，`S3_ENDPOINT`/`S3_PUBLIC_BASE_URL` 全是内网地址。
- **修复**：按 `NODE_ENV` 显式选择 `envFilePath`（生产强制 `.env.production`）。
- **防再犯**：**配置加载必须显式区分环境**，不能依赖"默认值恰好正确"。签发 URL 类的配置，上线后第一件事是从外网设备实测可达性。

#### #12 多张照片并发上传部分失败

- **根因**：MinIO 并发 PUT 时短时返回 `RequestTimeout`/`SlowDown`（临时锁竞争），旧重试只认 `503`/`SlowDown` 字符串，重试仅 2 次、延迟 1s/2s。
- **修复**：抽象 `UploadError` 类承载 status/responseText/retryAfterSec；可重试集合扩到 `network error`/`timeout`/`503`/`SlowDown`/`RequestTimeout`；重试 4 次、退避 `min(2s*2^n, 15s)`、优先用响应的 `Retry-After`。
- **防再犯**：**临时错误集合要按完整清单识别**（408、429、503、RequestTimeout、SlowDown、network error、timeout），判错用结构化字段而非字符串包含；PUT 超时给到 60s。

### 主题 C：部署与数据安全

ISAW 的部署事故曾导致**全部用户数据丢失**。以下 6 条共同构成部署脚本安全守则。

#### #2 每次部署后用户、照片全部丢失

- **根因**：`deploy.sh` 更新代码时 `rm -rf infra`，而 `infra/docker/volumes/` 正是 PG 和 MinIO 的 bind mount 数据目录。
- **修复**：删除前 `cp -a` 备份 volumes，解压新代码后恢复。
- **防再犯**：**部署脚本里任何 `rm -rf` 都要先回答"这一刀下去会丢什么数据"**。数据目录与代码目录混放时尤其危险。

#### #10 容器还在写盘就删 volumes，数据损坏

- **根因**：`systemctl stop` 只停了后端，docker compose 容器仍在写 volumes，一边删一边写，WAL/页文件损坏。
- **修复**：动 volumes **之前**先 `docker compose stop` 并等待。
- **防再犯**：备份/删除 bind mount 数据目录的完整顺序：**停容器 → 备份 → 操作 → 恢复 → 起容器**。

#### #11 迁移报 ECONNREFUSED

- **根因**：旧顺序是"迁移 → 起 docker compose"，PG 还没监听 5432。
- **修复**：先 `docker compose up -d` + 等待就绪，再 `drizzle-kit migrate`。
- **防再犯**：启动顺序必须匹配依赖：**infra（DB/Redis/MinIO）→ migrate → app**。依赖未就绪就执行后续步骤，报错的永远是下游，排查时容易误判。

#### #8 tar 打包失败：archive 写在打包目录内

- **根因**：`tar czf isaw-deploy.tar.gz .` 把自己正在写入的 archive 也读了进去，形成自引用。
- **修复**：archive 先生成到打包目录之外，再 scp 上传。
- **防再犯**：打包输出路径永远放在被打包目录之外。

#### #9 生产 .env 被本地 dev 配置覆盖

- **根因**：tar 把 `server/.env`（开发机配置）打进包，远端解压覆盖线上配置。
- **修复**：tar 显式 `--exclude='server/.env*'`；解压前备份远端 `.env`、解压后恢复；`.env.production` 不受版本控制。
- **防再犯**：**源码与运行时秘密严格分离**——仓库只存 `.env.example`，真实配置在服务器上独立备份、恢复、核验。双保险（打包排除 + 部署恢复）比单点可靠。

#### #3 部署脚本误杀 SSH 会话

- **根因**：`pkill -f 'tsx watch'` 的 `-f` 匹配整条命令行，正在执行 deploy 的 bash/ssh 进程命令行里恰好含这个字符串（脚本里写着这条命令），被误杀。
- **修复**：`ps aux | grep '[t]sx watch' | grep -v -E 'grep|bash|ssh' | ... | xargs -r kill`。
- **防再犯**：脚本里杀进程**不用 `pkill -f`**；用 `[x]` trick 排除 grep 自身，再排除 shell/ssh 进程。这条对任何含自引用字符串的自动化脚本都适用。

### 主题 D：移动端交互与前端状态同步

#### #5 点加号直接拉起相机，跳过选择

- **根因**：`CameraScreen.tsx` 在 `useEffect(..., [])` 里直接 `openCamera()`，页面一挂载就拉起系统相机。
- **修复**：移除自动调用，页面显示"拍照 / 从相册选取"两个按钮由用户选择。
- **防再犯**：**副作用（相机、定位、权限弹窗）不放在 mount effect 里**，必须由用户手势触发——这既是体验问题，也是应用商店权限合规要求。

#### #13 发布后地图/我的照片列表不刷新

- **根因**（多点叠加）：
  1. DTO 不一致：服务端返回 `nextCursor`，前端 `getNextPageParam` 读 `last.cursor`，永远 undefined，infinite query 只有第一页；
  2. 地图页没有 `useFocusEffect`，从发布页返回不重拉；
  3. 发布成功只 invalidate `['nearby']`，漏了 `['myPhotos']`；
  4. 列表页没设 `refetchOnMount: 'always'`。
- **修复**：四处全部对齐。
- **防再犯**：React Query 状态同步三件套——**写操作 invalidate 所有相关 query；导航返回的页面用 `useFocusEffect` 主动 refetch；列表页加 `refetchOnMount: 'always'` 兜底**。前后端 DTO 字段名（尤其分页字段）必须严格对齐，这类 bug "看似工作"但数据永远是旧的。

---

## 四、手机应用研发通用经验（与 ISAW 业务无关，可直接复用）

从 13 条事故抽象出的原则，适用于任何"RN/移动端 + 对象存储 + 云端部署"形态的项目：

1. **异步回调必设总超时**。原生 API（定位、相机、权限、XHR）在国产 ROM 上可能永不回调；包装成 Promise 时一律 `Promise.race` + 超时降级，UI 永远要有"失败 + 重试"出口。
2. **预签名直传四对齐**：签名参数与实际 header 对齐、不签名客户端估算值（如 ContentLength）、关闭 SDK 自动 checksum 注入、签发端点必须公网可达。排障先 `curl -v` 复现，再对比签名串。
3. **部署脚本四守则**：archive 输出在打包目录外；动 bind mount 前先停容器；启动顺序 infra → migrate → app；杀进程不用 `pkill -f`。
4. **配置按环境显式加载，秘密永不入库**。`NODE_ENV` 决定读哪个 env 文件；仓库只有 `.env.example`；打包排除 + 部署恢复双保险。
5. **React Query 三件套**（invalidate 全部相关 query / `useFocusEffect` refetch / `refetchOnMount: 'always'`）+ 前后端分页 DTO 字段严格对齐。
6. **副作用由用户手势触发**，不进 mount effect。
7. **坐标系显式约定**：ISAW 是 DB 存 WGS-84、高德渲染 GCJ-02，转换集中在 `mobile/src/utils/coords.ts`。任何用到国内地图 SDK 的项目都要先写下这条约定，否则偏移 bug 会散落在各处。
8. **Monorepo 里 RN 是特例**：Metro 与 pnpm symlink 不兼容，`mobile/` 用 npm 单独装依赖，其余包用 pnpm——两种 lockfile 都要提交。

---

## 五、交接清单（换人或换 Agent 时逐项核对）

### 代码与文档
- [ ] 能 clone 并按 RUNBOOK 跑通本地全链路（第二节清单全绿）
- [ ] 已通读踩坑档案 13 条
- [ ] 知晓 Git 红线：直接提交 main、禁 force push、各自独立 clone

### 服务器与云服务
- [ ] 阿里云 ECS SSH 免密登录已配置；知晓安全组只开 22/443，PG/Redis/MinIO 只绑 127.0.0.1
- [ ] `.env.production` 在服务器上的位置与备份方式已交接（该文件不入 Git）
- [ ] 云服务密钥进度见 `docs/keys-checklist.md`：短信、OSS、DashScope、JWT 密钥
- [ ] 知晓 systemd 服务管理：`systemctl status isaw-backend`、`tail -f /var/log/isaw.log`

### 数据
- [ ] 知晓 `infra/docker/volumes/` 是全部持久化数据（PG + MinIO），任何部署/迁移操作前必须停容器备份
- [ ] 跨机迁移：PG 用 `pg_dump`/`pg_restore`，对象存储用导出/导入工具，**不直接拷贝 volumes 目录**

### 发布
- [ ] 内测：release APK（debug.keystore 签名）可直接分发
- [ ] 商店上架前：自签 release keystore（入密码库/CI Secret，不入 Git）、ICP 备案、推送通道（见 README 阶段 3 路线图）

---

## 六、本手册的维护约定

1. ISAW 再发生新故障并修复后，按"**现象 → 根因 → 修复 → 防再犯**"四段式追加到第三节对应主题，并同步更新 ISAW 仓库的 `CLAUDE.md`（两处保持一致，以仓库内 CLAUDE.md 为实时源头）。
2. 通用经验（第四节）只在某条原则被**第二个独立项目**验证后才新增，避免把单点偶然当成普适规律。
3. 本手册是背景与经验文档，不定义员工规则；规则以仓库根目录 `AGENTS.md` 为唯一规范性来源。
