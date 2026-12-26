# 这个 fork 改了什么

基于 [deepseek-ai/deepseek-harness](https://github.com/deepseek-ai/deepseek-harness) 的个人 fork，**不合并回上游**。改动是 `master` 上叠加的几个提交，上游更新由 `.github/workflows/sync-upstream.yml` 自动 rebase 后 force-push。

当前基线是上游 `master` 的 `dsh-v0.4.1-alpha.2`（2027-01-02）。仓库里是四处代码改动、一处同步工作流、三个构建脚本和本文档；Windows 桌面端的 Git Bash 配置全部落在 `$DSH_HOME`，不在仓库里，也不受 rebase 影响。除了 `test:docs` 强制校验的 `docs/subsystems/web-server` 配置类型镜像，上游 Markdown 文档和生成的目录保持上游版本，不在 fork 补丁里修改，避免同步时反复冲突；fork 只维护这份 `patch.md`。

查看当前差异：

```sh
git fetch upstream
git diff upstream/master..master --stat
```

本机手工同步按这个顺序，一次跑完：

```sh
git fetch upstream --tags
git rebase dsh-vX.Y.Z          # 冲突在这里解
pnpm install --frozen-lockfile
pnpm run clean                 # 必须在第一个闸门前
pnpm exec vitest run packages/client/ui-theme packages/host/webserver packages/bundle/web-app packages/shell/bash-local apps/desktop-host
pnpm run build                 # 含 build:check
pnpm run test:docs             # 只有改了 docs/ 或 Config/CLI 的 JSDoc 才跑
```

刻意跳过的步骤：

| 步骤 | 跳过原因 |
| :-- | :-- |
| `pnpm run typecheck` | `pnpm run build` 已含 host/client 的 aggregate check，单独跑只是重复。推到 fork 时 lefthook 的 `pre-push` 仍会跑一次；刚 build 过约 20 秒，不想跑用 `git push --no-verify` |
| `pnpm run doc-sync` | 只校验文档，不产出构建产物也不参与运行时；`pnpm run test:docs` 覆盖链接、双语、预算和 README，不校验生成目录、文档类型和站点构建。需要发布文档时再跑完整版 |
| `pnpm run test` / `test:coverage` | 全量覆盖由 CI 负责，本地只跑补丁涉及的包 |
| 浏览器 e2e | 需要 Playwright 和真实浏览器，补丁行为由单测覆盖 |
| Windows 上的 `bash-local` 测试 | `vitest.config.ts` 按平台排除，由 CI 的 Linux 任务覆盖 |

`pnpm run clean` 放在闸门前：上游重命名包留下的空目录（例如 `packages/experimental/tool-environment`）会被 tool catalog 当成新工具包并让闸门失败，清掉即恢复。如果旧包目录里还留有被 gitignore 的 `native/` 二进制，`clean` 会拒绝删除没有 `package.json` 的目录并报错；确认这些目录已不是当前 workspace 包后手动删掉旧目录，再重跑 `clean`。

fork 不维护 `docs/config-catalog.*`、`docs/cli-help.*` 等生成文档，它们保持上游版本；`pnpm run doc-sync` 的生成目录校验因此可能报 stale，这是为了减少反复合并冲突的有意取舍。补丁涉及包的行为由聚焦测试、`pnpm run build` 和 `pnpm run test:docs` 覆盖。

CUA helper 的二进制不入库（`native/bin/` 被 gitignore）；打包入口在 win32 目标下自己编译，`build-desktop.ps1` 只检查 .NET 10 SDK。

## 1. 外观按浏览器本地持久化

**问题**：主题、字号、字体存在 `$DSH_HOME/settings.yaml` 的 `ui-theme` 段，所有浏览器共享一份，桌面和手机没法用不同字号。

**做法**：`ui-theme` 的实际值改存浏览器 `localStorage`（key `dsh.theme`）；Host 的 `ui-theme` 段降级为“新浏览器的默认值”。启动脚本改为**先读 localStorage、再回退到服务端注入值**——脚本在 `<body>` 开头同步执行，所以首屏不会闪烁。

持久化的字段覆盖 `preference`、三个角色的字号（`fontSize` / `codeFontSize` / `terminalFontSize`）与三个 FontFamily 字段；字段级合并，localStorage 里只写用户改过的键，Host 的新默认值仍能落到未覆盖的字段。写失败（隐私模式、配额满）只丢持久化，当前页面继续用内存值。

涉及 `packages/client/ui-theme/`、`apps/web/tests/settings-chrome.e2e.ts`。

`localStorage` 按 origin 隔离：同一台设备用 LAN IP 和 ZeroTier IP 访问算两个站点，各存一份。想让一台设备只有一个字号，就固定用同一个域名访问。

## 2. 部署方指定 bash 的可执行文件

**问题**：Windows 上 shipped profile 的 shell 工具靠 PATH 解析 `bash`，而本机装的是 Git Bash，其 `bin` 不一定在宿主 PATH 里。

**做法**：`bash-local` 的 `shellExecutable()` 先读 `DSH_BASH`，设了且非空就用它，否则回退 PATH 上的 `bash`。判据是环境变量而不是平台；不设变量时行为与上游逐字一致。

配套的 PATH 插件在 `$DSH_HOME`（见 §6），两条路指向同一个 Git Bash 可执行文件。

新增测试：`packages/shell/bash-local/tests/executor.spec.ts` 两条（`DSH_BASH` 指向替身脚本、`DSH_BASH=''` 视同没配）。bash-local 的测试在 Windows 上被 `vitest.config.ts` 排除，只在 Linux / macOS 跑。

## 3. 全接口监听改成显式开关

**问题**：`--host 0.0.0.0` 被硬拒。部署方需要把 Web GUI 暴露给同一网络里的另一台设备，而绑具体网卡 IP 会随 DHCP 变化；同时 `connection` 的 Host/Origin 栅栏只接受 loopback、绑定 IP 字面量和 `--trusted-host`，通配绑定下远端浏览器用 LAN IP 访问仍然会被 403。

**做法**：把“一律拒绝”改成“要第二个旗标才放行”，并让这个旗标顺手接管 LAN authority：

| 旗标 | 语义 |
| :-- | :-- |
| `--host 0.0.0.0` | 单独用仍然报错，错误信息说明会暴露远程代码执行 |
| `--host 0.0.0.0 --allow-lan` | 放行；启动时枚举本机非 loopback IPv4 地址，加入 `webStartup.trustedHosts`（即 `/api` 的 browser-trust 栅栏），并在就绪行旁为每个地址打印一条带 token 的 `dsh web (LAN): …` URL |

`webserver` 的 `Config` 新增 `allowWildcard`（默认 `false`），schema 仍按解析后的地址值识别所有通配写法；`web-app` 的 `webserver` 行把 `allowWildcard` 接到 `ctx.webStartup.allowLan`。安全默认没变：不显式接管的部署仍然拿不到全接口绑定。

LAN 行挂在 `web-app` 的 `webserver/entry-url` 收集结果上：对每条 entry 用同一 URL 换 host 后打印 `${label} (LAN)`，因此带 token 的查询串由 `authentication-token` 原样提供，`web-app` 不再依赖 `connection` 服务。

涉及 `packages/bundle/web-app/src/startup.ts`、`src/index.ts`、`cordis.patch.yml`、`packages/host/webserver` 及其测试。

## 4. 桌面端宿主可绑定全部网卡

**问题**：桌面端是「Electron 外壳 + 一个 host 进程」，窗口只是这个 host 的一个前端，托盘驻留也属于外壳。但 `apps/desktop-host/src/index.ts` 把绑定写死成 `--host 127.0.0.1 --port 0`，于是同一个实例无法从别的设备（家庭 LAN / ZeroTier）接入，端口还每次随机。

**做法**：三处改动，默认行为逐字不变。

| 位置 | 改动 |
| :-- | :-- |
| 启动参数 | `--host` / `--port` 改读 `DSH_DESKTOP_HOST` / `DSH_DESKTOP_PORT`，缺省仍是 `127.0.0.1` / `0` |
| 通配绑定 | `DSH_DESKTOP_HOST` 是通配地址时自动追加 `--allow-lan`，一个监听器同时覆盖回环、LAN 与 VPN |
| 地址校验 | 绑定地址按 `webserver` 的 `isLoopbackHost` / `isWildcardHost` 分类：回环与通配放行，具体网卡地址在启动时直接报错退出 |

窗口 URL 由上游固定在回环（`apps/desktop-host/src/index.ts` 拼 `127.0.0.1:<port>`），启动凭证由上游的 `DesktopAuthentication` 插件签发。

用法（回环给桌面窗口，LAN 与 ZeroTier 用浏览器打开）。**持久化写在 `%USERPROFILE%\.dsh\desktop.yml`**，不用每次开终端：

```yaml
# %USERPROFILE%\.dsh\desktop.yml
bind: 0.0.0.0
port: 3080
```

```powershell
& 'B:\Git\deepseek-harness\apps\desktop\.desktop-build\targets\win-x64\unsigned-artifacts\win-unpacked\DeepSeek Harness.exe'
```

读取顺序是环境变量 → `desktop.yml` → 默认值（`127.0.0.1` / 随机端口），所以临时覆盖仍然可以 `$env:DSH_DESKTOP_HOST=…` 再启动。文件里出现未知键、或 `port` 不是 0–65535 的整数，会在启动时直接报错，不会静默回退。

**为什么需要单独一个文件**：`.env` 这条路走不通——harness 把 `DSH_` 前缀列为引导保留名，任何 `.env` 里出现 `DSH_*` 都会被拒绝（防止克隆来的项目劫持启动环境）。而这两个值要在 profile 组合之前就读到，所以放在 home 目录下的 `desktop.yml`。

宿主启动时打印 `dsh web: …`（回环）和每个网卡一条 `dsh web (LAN): http://<ip>:3080/?token=…`；首次访问换 cookie，之后干净 URL 可长期收藏（secret 持久化在 credentials 里）。

**为什么不绑具体网卡地址**：窗口是 `dsh-app://app` 文档，它的 API 请求打到非回环地址就成了跨源请求，browser-trust 栅栏对 `Origin: dsh-app://app` 一律 403。实测同一请求：带浏览器源 → 401（通过栅栏，仅缺凭证），带桌面源 → 403。表现就是网页端正常、桌面端一直「正在加载设置」。通配绑定保留回环路由，两端才都成立，所以具体地址现在直接启动报错，而不是静默进入半可用状态。

**代价**：`--allow-lan` 会把本机每个非回环 IPv4 纳入 browser-trust 并打印；容器网桥（`docker*`、`veth*`、`virbr*`、`br-<12 位十六进制>`）按接口名排除，VMware 的 `VMnet1` / `VMnet8` 这类宿主专用网卡还会进列表。这台机器上是 `192.168.1.100`、`192.168.168.100`（ZeroTier）以及两个 VMware 地址 `192.168.101.1` / `192.168.108.1`。想只暴露 ZeroTier，需在防火墙上把端口限制到该网卡。

**实测**（2026-10-25，rc.3 构建）：无 token → 401；带 token → 303 换 cookie；带 cookie → 200（40 KB index）；伪造 `Host` → 拒绝；桌面源 → 403。按上面的方式启动后，桌面窗口与 `192.168.1.100` / `192.168.168.100` 两个浏览器前端**同时可用**，会话与后台任务共享同一个实例。

**注意**：只对源码构建生效，打包版要重新 `pnpm run package:desktop:win:x64:unsigned`，或直接跑 `build-desktop.ps1`（见“构建脚本”一节）。不要用 Git Bash 直接跑：它的 GNU tar 会把 `B:\` 当远程主机。打包前必须清掉 `DSH_DESKTOP_HOST` / `DSH_DESKTOP_PORT`：`prepare:dsh` 会真的启动一次桌面宿主做冒烟测试，残留的变量会让它撞上上面那条守卫而失败。桌面端有 single-instance lock，测试前先退出已安装的实例。

`prepare:runtime` 要从 github.com、nodejs.org 下载 Electron、Node 与 Python 运行时，而 Node 的 `fetch` 不读 Windows 系统代理：先设 `HTTPS_PROXY` / `HTTP_PROXY` 和 `NODE_USE_ENV_PROXY=1`，Electron 下载还要 `ELECTRON_GET_USE_PROXY=true`（`@electron/get` 走 `global-agent`，另需 `GLOBAL_AGENT_HTTPS_PROXY` / `GLOBAL_AGENT_HTTP_PROXY`）。缺这些变量时报 `TypeError: fetch failed`、`ECONNRESET` 或 `ConnectTimeoutError`，与代码无关。

## 5. 上游同步工作流

`.github/workflows/sync-upstream.yml`：每天 06:00（CST）检查上游，有新提交就 rebase → host 侧构建 → 重建 `ui-theme` 客户端产物 → 跑本 fork 改过的包测试（`ui-theme`、`webserver`、`web-app`、`bash-local`、`desktop-host`）→ `--force-with-lease` 推送。冲突或闸门失败时整个 job 失败，不会推送半成品。工作流只跑与本地相同的闸门，不跑 `doc-sync`、全量 `test` 或 `typecheck`。

闸门第一条构建命令不能省：全新 checkout 里没有任何 `lib/`，客户端 tsc 要 `lib/typert.*.d.ts`，bundle 要 `lib/types/`。所以顺序是 `pnpm run build:lib:host` → `tsc -b` → `bundle` → 跑测试。

推送用 secret `SYNC_TOKEN`，不用默认的 `GITHUB_TOKEN`：上游经常改 `.github/workflows/*`，而 GitHub 拒绝 App token 创建或更新 workflow 文件。**一次性配置**：仓库 Settings → Secrets and variables → Actions 新建 `SYNC_TOKEN`，值取一个能写本 fork 的 PAT——细粒度要 `Contents: write` + `Workflows: write`，经典要 `repo` + `workflow`。没配这个 secret 时 job 在第一步就明确报错。

上游自带的其它 workflow 在本 fork 全部是 `disabled_manually`（**仓库状态，不是代码**，不受 rebase 影响）。要临时跑某个：`gh workflow enable <id> -R Miuzarte/deepseek-harness`。

上游新增的 workflow 文件会跟着 sync 落到 fork 并以 active 状态出现，而它们调用上游组织私有的 action（`plugin-compat-publish` 报 `Unable to resolve action deepseek-harness/deepseek-harness-check`）。job 结束前因此固定跑一步 Disable upstream workflows：把除 `sync-upstream` 以外所有 active 的 workflow 关掉，推完先等 15 秒让 GitHub 索引新文件。这一步用 job 自带的 `GITHUB_TOKEN` 加 `actions: write`，因为 `SYNC_TOKEN` 是 PAT、没有 administration 权限，禁 workflow 会 403。人工核对用 `gh workflow list --all -R Miuzarte/deepseek-harness`。

## 6. Windows 桌面端改用 Git Bash（纯配置，不在仓库里）

**问题**：Windows 上 shipped profile 挂的是 `pwsh-sandbox` + `tool-pwsh`。Git Bash 的 MSYS 运行时在受限令牌沙箱里起不来（`couldn't create signal pipe` → `0xC0000142`），所以 bash 只在 `danger-full-access` 下可用——切到 `workspace-write` / `read-only` 时 shell 工具和持久终端会一起失效。

**做法**：全部落在 `$DSH_HOME`，不进仓库，因此不受上面的 rebase / 同步流程影响。

| 文件 | 改动 |
| :-- | :-- |
| `profiles/desktop/cordis.patch.yml` | `bash-sandbox` 开、`pwsh-sandbox` 关；`preset-standard` 整段覆盖（`tool-bash` 开、`tool-pwsh` 关）；`preset-ptc` / `preset-cordis` 停用；`optional-terminal-bash` 的 `shellPath` 指向 Git Bash |
| `cordis.patch.yml` + `plugins/dsh-shell-executable/` | 插件把 Git 的 `bin` 插到宿主 `PATH` 最前，并导出 `DSH_BASH` |

**为什么是 PATH 而不是只靠 `DSH_BASH`**：从上游 release 装的桌面端，其 `dsh-bash-local` 不含 §2 的补丁（`grep -c DSH_BASH app.asar` → 0），变量没人读。而 `scrubbedParentEnv()` 每次 spawn 重新读 `process.env`、且只剥 `DSH_*` 与凭据形状的变量，`PATH` 保留——所以改“`bash` 这个名字解析到谁”对任何构建都成立。改用源码构建后 §2 生效，两条路指向同一文件，PATH 插件可以留着也可以删。

**代价**：`preset-standard` 那份拷贝和 app 版本强绑定。

这份拷贝和应用版本强绑定，换版本时用当前构建的 `app.asar` 重新抽一次，或者直接以仓库 `packages/bundle/web-app/presets/standard.patch.yml` 的 `config.plugins` 为底稿。rc.4 移除了 `workflow-ptc` 和 `tool-workflow`，新增 `progress-updates`，并给 `skill-filesystem` 加了 `customSkillDirs`；沿用旧拷贝时 agent preset 会在新会话里导入失败，界面显示「会话不可用」、设置一直转圈，而旧会话照常可用，很容易误判成启动器坏了。

## 构建脚本

仓库根目录放了三个入口脚本，参数和前置检查都写在各自的文件头部；`-DryRun` / `--dry-run` 只打印解析后的配置与命令，不动磁盘。

| 脚本 | 平台 | 作用 |
| :-- | :-- | :-- |
| `build-desktop.ps1` | Windows | 默认只出 `win-unpacked`，跳过 NSIS；`-All` 再跑 `package:desktop:win:x64:unsigned` 生成安装包。自动选代理、清掉 `DSH_DESKTOP_*`、把 `System32` 的 bsdtar 放到 PATH 最前、检查 .NET 10 SDK；构建输出里还有进程在跑（外壳、CUA helper、runtime）时直接报错退出——否则 electron-builder 会在 `native\bin\win-x64` 上报 EBUSY |
| `build-desktop.sh` | Windows（Git Bash） | `build-desktop.ps1` 的 bash 入口，转成同名选项后交给 `pwsh`；默认只出 `win-unpacked`，支持 `--all`、`--skip-install`、`--proxy`、`--no-proxy`、`--dry-run` |
| `build-server.sh` | Linux | `pnpm install --frozen-lockfile` + `pnpm run build`；可选 `--sync`（fetch + `reset --hard`）和 `--restart <unit>` |

```powershell
pwsh -File .\build-desktop.ps1            # 只出 win-unpacked，跳过 NSIS
pwsh -File .\build-desktop.ps1 -All       # 同时生成 NSIS 安装包
pwsh -File .\build-desktop.ps1 -DryRun    # 只看它会跑什么

./build-desktop.sh                        # 只出 win-unpacked，从 Git Bash 调用
./build-desktop.sh --all                  # 同时生成 NSIS 安装包
./build-desktop.sh --dry-run              # 只看它会跑什么
```

```sh
./build-server.sh --sync                    # 同步 + 安装 + 全量构建
./build-server.sh --sync --restart dsh-web  # 再把 systemd 单元重启
./build-server.sh --dry-run                 # 只看它会跑什么
```

CUA helper 由打包入口自己编译：`apps/desktop/scripts/package-target.ts` 在 win32 目标下跑 `pnpm --dir packages/computer-use/cua-windows run build:native:<arch>`，把 `native/bin/win-<arch>/dsh-cua-windows.exe` 放进打包运行时，随后 `prepare:dsh` 的 `verifyWindowsCuaHelper` 检查它。helper 是 .NET Framework 4.8（`net48`）程序，引用程序集来自 `Microsoft.NETFramework.ReferenceAssemblies`；`build-desktop.ps1` 在下载运行时之前要求 `dotnet --list-sdks` 的主版本不低于 10（与上游 CI 一致），所以本机要装 .NET 10 SDK。产物缺 helper 时 `cua-windows` 插件激活会报 `ENOENT … native\bin\win-x64\dsh-cua-windows.exe`。

`build-desktop.ps1` 的代理取值顺序是 `-Proxy` → `DSH_BUILD_PROXY` → `HTTPS_PROXY` → 本机 7890 在监听时用 `http://127.0.0.1:7890`；`-NoProxy` 强制直连。设好代理后脚本一并导出 `NODE_USE_ENV_PROXY`、`ELECTRON_GET_USE_PROXY` 和 `GLOBAL_AGENT_*`，这几类变量是 Electron / Node / Python 运行时下载能走代理的前提（见 §4 最后一段）。

## 服务器 / 新机器上同步

```sh
cd ~/git/deepseek-harness
./build-server.sh --sync       # fetch + reset --hard + install + build
# 重启 dsh
```

**跨上游版本同步必须全量构建**。host 侧是源码启动（tsx 直接读 `src/`），改源码不用编译；但浏览器侧全是构建产物——每个 client 包的 `lib/client.js`，以及 `dsh web` 直接提供的 `@deepseek-ai/dsh-web-frontend/dist`。上游一次发布可能动几十个 client 包，只重建自己改过的包会留下旧 UI。`pnpm run build` 还会重写 `.dsh-build/client-build-environment.json`；漏掉它，`test:web` 会报产物与记录不一致。

**上游没动、只有 fork 自己的提交变了时**，可以只重建改过的包：

```sh
pnpm --filter @deepseek-ai/dsh-client-ui-theme bundle   # 漏掉 → 字号/主题不跟随浏览器
```

## Ubuntu 服务器远程使用

以源码方式部署（host 走 tsx，浏览器产物走 `pnpm run build`）：

```sh
sudo apt-get update
sudo apt-get install -y git curl build-essential python3
# Node 24 >= 24.22.3 或 26 >= 26.13.1；示例用 NodeSource 24.x
curl -fsSL https://deb.nodesource.com/setup_24.x | sudo -E bash -
sudo apt-get install -y nodejs
sudo npm install -g pnpm@11.28.5

git clone https://github.com/Miuzarte/deepseek-harness.git ~/git/deepseek-harness
cd ~/git/deepseek-harness
./build-server.sh

# 只监听局域网 + 自动接纳本机 LAN 地址
pnpm dsh web --host 0.0.0.0 --allow-lan --port 3080 --no-open
```

启动行会打印 `dsh web: …` 和若干 `dsh web (LAN): …`；用后者在手机/另一台电脑打开。容器网桥（`docker0`、`br-<id>`）不会进入 LAN trust 或打印列表。

**更安全的做法**：如果服务器在 ZeroTier 上，直接绑 ZeroTier 地址（例如 `192.168.168.10`），只对该虚拟网络开放，也不需要 `--allow-lan`：

```sh
pnpm dsh web --host 192.168.168.10 --port 3080 --no-open
```

需要长期运行就套 systemd 或 tmux，并把 `DEEPSEEK_API_KEY` 放进 `~/.dsh/.credentials.yaml` 或环境变量。

**注意**：`--allow-lan` 把 GUI 暴露给整个可达网络；只应在家用/ZeroTier 等可信网络使用，或在前面加 TLS 反向代理并只用 `--trusted-host` 声明 authority。
