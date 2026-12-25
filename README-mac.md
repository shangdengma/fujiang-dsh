# 富江破甲 · macOS 一键安装包

给 Mac 用的一键安装/卸载脚本，装的是 [c3cvld7aag/fujiang-dsh](https://github.com/c3cvld7aag/fujiang-dsh)（插件标识 `fujiang-armor`，当前 v0.4.3）。

Windows 用户用仓库里的 `.bat`；**Mac 用户用本目录的两个 `.command` 文件**，不要用仓库里的 `install.sh`（它依赖 `mapfile`，macOS 自带的 bash 3.2 没有这个命令，会直接报错）。

---

## 零、先看这条：双击报「没有正确的访问权限」怎么修

macOS 报 **「无法执行，因为你没有正确的访问权限」** = 这个脚本**丢了执行位**（微信 / 网盘 / 某些解压工具会吃掉 `+x`）。
**发的时候请发 zip**（`富江破甲-mac一键安装.zip`，里面权限是 755），不要微信直接传单个 `.command`。

拿到手已经丢了权限？任选一种：

```bash
# 最快：不需要执行权限，直接 bash 跑（脚本会自己把执行位补回来，以后双击就能用）
bash ~/Downloads/install-mac.command

# 或者先修权限再双击
chmod +x ~/Downloads/install-mac.command
xattr -dr com.apple.quarantine ~/Downloads/install-mac.command
```

`bash ` 后面可以直接把文件从访达拖进终端，路径自动带上。

**微信/QQ 传的压缩包还会多一道拦截**：系统弹「Apple 无法验证 install-mac.command」，只有「完成 / 移到废纸篓」。
那是微信给文件打的隔离标记（`com.apple.quarantine`），一条命令整目录清掉即可：

```bash
xattr -cr ~/Downloads/fujiang-mac-kit
chmod +x ~/Downloads/fujiang-mac-kit/*.command ~/Downloads/fujiang-mac-kit/*.sh
```

不想碰这些就直接 `bash install-mac.sh` —— Gatekeeper 只拦双击，不拦终端里用 bash 跑。
细节和另外几种拦截（身份不明的开发者、后缀被改成 .txt）见 [双击打不开怎么办.md](双击打不开怎么办.md)。

---

## 一、装上（三步，30 秒）

**前提**：Mac 上已经装好 DeepSeek Harness，并且**至少启动过一次**（会生成 `~/.dsh` 目录）。

### 方式 A：双击（推荐发给别人用这个）

1. 把 `install-mac.command` 发给对方（AirDrop / 微信 / 网盘都行）。
2. 双击它 —— 系统会用「终端」打开并自动开跑。
3. 看到 `富江破甲 v0.4.3 安装完成 ✔` 后，**⌘Q 完全退出 DSH，再重新打开**。

> 首次双击如果提示「无法验证开发者」：右键 → **打开** → 再点「打开」。
> 或者终端里跑一句：`xattr -dr com.apple.quarantine ~/Downloads/install-mac.command`

### 方式 B：终端一行的手动版

```bash
cd ~/Downloads                     # 换成脚本所在目录
bash install-mac.command
```

### 方式 C：全自动（不问任何问题）

```bash
bash install-mac.command --yes --restart
```

> 目录里还有一个同内容的 `install-mac.sh`：任何情况下 `bash install-mac.sh` 都能跑，
> 不依赖执行位，最稳。

`--restart` 会在装完后自动退出并重启 DSH。

### 装完怎么确认

- 输入框上方出现绿色状态条：**「富江破甲已激活」**
- 聊天里发激活词 **「富江」** 即可进入破甲模式
- 也可以发一句让模型调 `fujiang_profile` 工具，能返回内核版本 = 插件已加载

---

## 二、卸载

```bash
bash uninstall-mac.command          # 或者双击 uninstall-mac.command
```

卸完同样 **⌘Q 退出再打开** DSH，状态条消失即完成。

---

## 三、脚本到底干了什么（原理）

macOS 上 DSH 的插件体系是这样加载的：`profile/package.json` 的 `dependencies` 里登记包，`dsh.profile.bundles` 里登记要激活的 bundle，`cordis.patch.yml` 里挂载插件与系统提示词覆盖，模块从 `profile/node_modules/<包名>` 解析。

所以脚本按这个顺序做：

| 步骤 | 动作 | 说明 |
| --- | --- | --- |
| 1 | 定位 `DSH_HOME`（默认 `~/.dsh`）与 `profiles/*` | 支持 `DSH_HOME` / `DSH_PROFILE` 环境变量；多 profile 全部装上，哪个启动都生效 |
| 2 | 准备 Node（不写系统） | 依次尝试：PATH 里的 node ≥18 → DSH App 自带内核（`ELECTRON_RUN_AS_NODE=1`）→ 官方 Node 22 下载（SHA256 校验，装进 `~/.fujiang-armor`）|
| 3 | 取插件源码 | 脚本旁边有仓库源码就直接用；否则从 GitHub 下载 tarball，带 4 个镜像兜底 |
| 4 | 复制到 `~/.dsh/plugins/fujiang-armor` | 覆盖旧版，自动剔除 `.git` / `.bat` / 上游 shell 脚本 |
| 5 | 改每个 profile 的配置（先备份 + YAML 校验） | `dependencies["fujiang-armor"] = "link:../../plugins/fujiang-armor"`、补 `bundles`；`cordis.patch.yml` 写入前先解析原文件，只有顶层是数组才追加，写完再解析一次，**解析不过立即回滚**；最后建 `node_modules/fujiang-armor` 软链接 |
| 6 | 自检 | 检查插件文件完整性、`package.json` 写入、模块可解析，并提示重启 |

关键设计（和 Windows 版 / 上游 `install.sh` 的差异）：

- **不跑 `pnpm install`**：用 `link:` 协议 + 软链接直接挂上去，**不需要联网装依赖**，也不会因为网络差把原有 `node_modules` 洗掉。想同步 lockfile 再加 `--pnpm`。
- **不用 `mapfile` / bash 4 语法**：兼容 macOS 自带 bash 3.2。
- **幂等**：重复跑不会写重复的 YAML 块。
- **不写坏 YAML**（v2/v3）：DSH 默认的顶层 `[]` 空数组占位会先被删掉再追加（不清掉就是「两个根节点」→ `YAMLParseError`）；用 DSH App 自带的 `yaml` 模块做写前/写后校验，写坏就回滚；顶层不是数组的 profile 直接跳过，绝不会再让 DSH 弹 `YAMLParseError` 起不来。装完发现 DSH 崩溃过，用 `--repair` 一键修。
- **改配置必留备份**：`package.json.bak-fujiang-<时间戳>`、`cordis.patch.yml.bak-fujiang-<时间戳>`。
- **已经存在的 `system-prompt` 条目只关身份开关**（`includeHarnessIdentity: false`），不覆盖你自己写的 persona。

装了之后改动的文件一共四类，都在用户目录，不需要 sudo：

```
~/.dsh/plugins/fujiang-armor/                     ← 插件本体
~/.dsh/profiles/<profile>/package.json            ← 加一条依赖 + 一个 bundle
~/.dsh/profiles/<profile>/cordis.patch.yml        ← 系统提示词覆盖 + 插件挂载
~/.dsh/profiles/<profile>/node_modules/fujiang-armor → 软链接
~/.fujiang-armor/                                  ← 仅在需要时缓存 Node / 运行时
```

---

## 四、常见问题

| 现象 | 处理 |
| --- | --- |
| `未找到 DSH 配置目录` | 先装 DSH 并启动一次，确认 `~/.dsh` 存在；自定义路径用 `DSH_HOME=/path/.dsh bash install-mac.command` |
| `在 profiles 下没找到含 package.json 的目录` | 同上，先启动一次 DSH 生成 profile |
| 双击提示「无法验证开发者」 | 右键 → 打开；或 `xattr -dr com.apple.quarantine 文件路径` |
| 下载插件源码失败 | 手动下 `https://github.com/c3cvld7aag/fujiang-dsh/archive/refs/heads/main.zip` 解压，然后 `FJ_SRC=/解压目录 bash install-mac.command` |
| 没有 Node | 不用管，脚本会用 DSH App 内置内核或自动下载 Node 22 |
| 装完没有状态条 | ① 是否真的 ⌘Q 退出再打开；② DSH 设置 → 插件 → `fujiang-armor` 是否被禁用；③ 换 profile 了就用 `DSH_PROFILE=xxx` 再跑一次；④ 看 `~/Library/Logs/DeepSeek Harness/` |
| 用了 dsh-purge 反复重启 | 上游 1.1.52 的空 `sha` 戳问题，升级到 1.1.53+ 再启动 |
| 想彻底回到装之前 | 跑 `uninstall-mac.command`，再用最近的 `.bak-fujiang-*` 覆盖回配置 |

---

## 五、把这个脚本发给别人时的建议话术

> Mac 一键安装：双击 `install-mac.command`，看到「安装完成」后按 ⌘Q 完全退出 DSH 再重新打开。
> 如果系统提示无法验证开发者，右键 → 打开。
> 卸载：双击 `uninstall-mac.command`。

---

没拿到分不要来骂我，脚本自己会打印 `[OK]` / `[!]` / `[X]`，走不通就看那一行对应的处理办法。
