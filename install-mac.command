#!/bin/bash
# ============================================================================
#  富江破甲 · macOS 一键安装脚本
#  仓库：https://github.com/c3cvld7aag/fujiang-dsh
#  适用：macOS 12+（Intel / Apple Silicon），DeepSeek Harness 桌面版或 CLI 版均可
#  用法：
#    双击本文件（.command 会用「终端」打开并自动执行）
#    或：bash install-mac.command
#    高级：bash install-mac.command --yes            # 全程不问，纯自动
#          bash install-mac.command --pnpm           # 顺手跑一次 pnpm install 同步 lockfile
#          bash install-mac.command --restart        # 装完自动退出并重启 DSH
#          FJ_SRC=/path/to/fujiang-dsh bash install-mac.command   # 用本地已解压的仓库当源
#    卸载：bash uninstall-mac.command
# ============================================================================
set -u

# 自愈：如果这份文件被微信/网盘传过来丢了执行位，先把自己补成可执行，
# 下次直接双击就能跑（本次是用 bash 跑起来的，所以照样能继续）。
if [ ! -x "$0" ] && [ -f "$0" ]; then chmod +x "$0" 2>/dev/null || true; fi

PLUGIN_NAME="fujiang-armor"
PLUGIN_LABEL="富江破甲"
REPO_SLUG="c3cvld7aag/fujiang-dsh"
REPO_REF="${FJ_REF:-main}"
RT_ROOT="${FJ_RUNTIME_DIR:-$HOME/.fujiang-armor}"
DSH_HOME_DIR="${DSH_HOME:-$HOME/.dsh}"
PLUGINS_DIR="$DSH_HOME_DIR/plugins"
DEST_DIR="$PLUGINS_DIR/$PLUGIN_NAME"

ASSUME_YES=0
DO_PNPM=0
DO_RESTART=0
for arg in "$@"; do
  case "$arg" in
    -y|--yes)    ASSUME_YES=1 ;;
    --pnpm)      DO_PNPM=1 ;;
    --restart)   DO_RESTART=1 ;;
    -h|--help)
      sed -n '2,20p' "$0" | sed 's/^# \{0,1\}//'
      exit 0 ;;
    *) echo "忽略未知参数：$arg" ;;
  esac
done

# ---------------------------------------------------------------- 输出样式
if [ -t 1 ]; then
  C_OK=$'\033[32m'; C_WARN=$'\033[33m'; C_ERR=$'\033[31m'; C_DIM=$'\033[90m'
  C_B=$'\033[1m'; C_0=$'\033[0m'
else
  C_OK=''; C_WARN=''; C_ERR=''; C_DIM=''; C_B=''; C_0=''
fi
step() { printf "\n%s==> %s%s\n" "$C_B" "$1" "$C_0"; }
ok()   { printf "    ${C_OK}[OK]${C_0} %s\n" "$1"; }
warn() { printf "    ${C_WARN}[!]${C_0} %s\n" "$1"; }
note() { printf "    ${C_DIM}%s${C_0}\n" "$1"; }
die()  { printf "\n    ${C_ERR}[X] %s${C_0}\n" "$1" >&2; exit 1; }

TMP_DIR=""
cleanup() { [ -n "$TMP_DIR" ] && [ -d "$TMP_DIR" ] && rm -rf "$TMP_DIR"; }
trap cleanup EXIT INT TERM

fetch() { # fetch <url> <out>
  curl -fSL --retry 2 --retry-delay 1 --connect-timeout 20 --max-time 600 -o "$2" "$1" 2>/dev/null
}
pause() {
  [ "$ASSUME_YES" = "1" ] && return 0
  if [ -t 0 ]; then
    printf "\n%s按回车键关闭窗口…%s" "$C_DIM" "$C_0"
    read -r _ || true
  fi
}

ARCH="$(uname -m)"
case "$ARCH" in
  arm64)  NODE_ARCH="darwin-arm64" ;;
  x86_64) NODE_ARCH="darwin-x64" ;;
  *)      NODE_ARCH="darwin-x64" ;;
esac

printf "%s\n" "============================================================"
printf "  ${C_B}%s · macOS 一键安装%s\n" "$PLUGIN_LABEL" "$C_0"
printf "  插件：%s   来源：github.com/%s\n" "$PLUGIN_NAME" "$REPO_SLUG"
printf "  系统：macOS %s  %s\n" "$(sw_vers -productVersion 2>/dev/null || echo '?')" "$ARCH"
printf "%s\n" "============================================================"

[ "$(uname -s)" = "Darwin" ] || die "本脚本只针对 macOS 编写（当前系统：$(uname -s)）。"

TMP_DIR="$(mktemp -d "${TMPDIR:-/tmp}/fujiang-mac.XXXXXX")" || die "无法创建临时目录。"

# ---------------------------------------------------------------- 1. 找 DSH
step "1/6 定位 DeepSeek Harness 配置目录"

[ -d "$DSH_HOME_DIR" ] || die "未找到 DSH 配置目录：$DSH_HOME_DIR
    请先安装 DeepSeek Harness 并至少启动一次（生成 ~/.dsh 后再运行本脚本）。
    自定义目录可用环境变量指定：DSH_HOME=/your/.dsh bash install-mac.command"
ok "DSH_HOME = $DSH_HOME_DIR"

PROFILES=""
if [ -d "$DSH_HOME_DIR/profiles" ]; then
  for d in "$DSH_HOME_DIR"/profiles/*/; do
    [ -d "$d" ] || continue
    if [ -f "$d/package.json" ]; then
      p="${d%/}"
      PROFILES="${PROFILES}${p}
"
    fi
  done
fi
PROFILES="$(printf '%s' "$PROFILES" | sed '/^$/d')"
[ -n "$PROFILES" ] || die "在 $DSH_HOME_DIR/profiles 下没找到任何含 package.json 的 profile。
    请先启动一次 DSH（桌面版会生成 profiles/desktop），再重新运行本脚本。"

# 只装当前会话正在用的那个 profile 也够，但全部装上更保险（哪个 profile 启动都能生效）
PROFILE_COUNT="$(printf '%s\n' "$PROFILES" | wc -l | tr -d ' ')"
printf '%s\n' "$PROFILES" | while IFS= read -r p; do ok "profile：${p#$DSH_HOME_DIR/}"; done
[ "${DSH_PROFILE:-}" != "" ] && note "当前 DSH_PROFILE=${DSH_PROFILE}"

# ---------------------------------------------------------------- 2. 找 node
step "2/6 准备 Node 运行环境（用于改配置，不改系统）"
NODE_BIN=""
NODE_DESC=""

try_node_in_path() {
  command -v node >/dev/null 2>&1 || return 1
  v="$(node -e 'process.stdout.write(process.versions.node)' 2>/dev/null)"
  [ -n "$v" ] || return 1
  major="${v%%.*}"
  [ "$major" -ge 18 ] 2>/dev/null || return 1
  NODE_BIN="$(command -v node)"; NODE_DESC="系统 Node v${v}（${NODE_BIN}）"
  return 0
}

find_dsh_app() {
  for p in "/Applications/DeepSeek Harness.app" \
           "$HOME/Applications/DeepSeek Harness.app" \
           "/Applications/DeepSeekHarness.app"; do
    [ -d "$p" ] && { printf '%s' "$p"; return 0; }
  done
  if command -v mdfind >/dev/null 2>&1; then
    hit="$(mdfind 'kMDItemCFBundleIdentifier == "com.deepseek.dsh"' 2>/dev/null | head -1)"
    [ -n "$hit" ] && [ -d "$hit" ] && { printf '%s' "$hit"; return 0; }
  fi
  return 1
}

try_app_node() {
  app="$(find_dsh_app)" || return 1
  bin="$app/Contents/MacOS/DeepSeek Harness"
  [ -x "$bin" ] || return 1
  v="$(ELECTRON_RUN_AS_NODE=1 "$bin" -e 'process.stdout.write(process.versions.node)' 2>/dev/null)"
  [ -n "$v" ] || return 1
  mkdir -p "$RT_ROOT/bin"
  cat > "$RT_ROOT/bin/node" <<EOF
#!/bin/bash
export ELECTRON_RUN_AS_NODE=1
exec "$bin" "\$@"
EOF
  chmod +x "$RT_ROOT/bin/node"
  NODE_BIN="$RT_ROOT/bin/node"; NODE_DESC="DSH 内置内核 v${v}（复用 App 自带运行时，不写系统）"
  return 0
}

try_download_node() {
  mkdir -p "$RT_ROOT/node" || return 1
  for base in "https://nodejs.org/dist/latest-v22.x" \
              "https://npmmirror.com/mirrors/node/latest-v22.x"; do
    if fetch "$base/SHASUMS256.txt" "$TMP_DIR/SHASUMS.txt"; then
      fname="$(grep "  node-v.*-$NODE_ARCH.tar.gz\$" "$TMP_DIR/SHASUMS.txt" | awk '{print $2}' | head -1)"
      [ -n "$fname" ] || continue
      line="$(grep "  $fname\$" "$TMP_DIR/SHASUMS.txt")"
      note "下载 ${fname}（来源 ${base}）"
      fetch "$base/$fname" "$TMP_DIR/node.tgz" || continue
      if printf '%s\n' "$line" | (cd "$TMP_DIR" && shasum -a 256 -c - >/dev/null 2>&1); then
        rm -rf "$RT_ROOT/node"
        mkdir -p "$RT_ROOT/node"
        tar -xzf "$TMP_DIR/node.tgz" -C "$RT_ROOT/node" --strip-components=1 && \
          [ -x "$RT_ROOT/node/bin/node" ] && {
            NODE_BIN="$RT_ROOT/node/bin/node"
            NODE_DESC="新下载 Node $("$NODE_BIN" -e 'process.stdout.write(process.versions.node)')（$RT_ROOT/node，SHA256 已校验）"
            return 0
          }
      else
        warn "SHA256 校验失败，换下一个源"
      fi
    fi
  done
  return 1
}

if try_node_in_path; then ok "$NODE_DESC"
elif try_app_node;  then ok "$NODE_DESC"
elif try_download_node; then ok "$NODE_DESC"
else
  die "没能准备好 Node 运行环境（系统无 node、未找到 DSH App、自动下载也失败）。
    请先安装 Node 22（https://nodejs.org 或 brew install node），再重新运行。"
fi
NODE_V="$("$NODE_BIN" -e 'process.stdout.write(process.versions.node)' 2>/dev/null || echo '?')"

# ---------------------------------------------------------------- 3. 取插件源
step "3/6 获取 $PLUGIN_LABEL 插件文件"
SRC=""
is_plugin_dir() {
  [ -f "$1/package.json" ] && grep -q "\"name\"[[:space:]]*:[[:space:]]*\"$PLUGIN_NAME\"" "$1/package.json" 2>/dev/null
}
SELF_DIR="$(cd "$(dirname "$0")" 2>/dev/null && pwd || echo "")"
if [ -n "${FJ_SRC:-}" ] && is_plugin_dir "${FJ_SRC:-/nonexistent}"; then
  SRC="$FJ_SRC"; ok "使用本地指定源码：$SRC"
elif [ -n "$SELF_DIR" ] && is_plugin_dir "$SELF_DIR"; then
  SRC="$SELF_DIR"; ok "使用脚本所在目录的源码：$SRC"
else
  mkdir -p "$TMP_DIR/src"
  for url in \
    "https://codeload.github.com/$REPO_SLUG/tar.gz/refs/heads/$REPO_REF" \
    "https://ghproxy.net/https://github.com/$REPO_SLUG/archive/refs/heads/$REPO_REF.tar.gz" \
    "https://gh-proxy.com/https://github.com/$REPO_SLUG/archive/refs/heads/$REPO_REF.tar.gz" \
    "https://hub.gitmirror.com/https://github.com/$REPO_SLUG/archive/refs/heads/$REPO_REF.tar.gz" \
    "https://ghfast.top/https://github.com/$REPO_SLUG/archive/refs/heads/$REPO_REF.tar.gz" ; do
    note "尝试下载：${url:0:64}…"
    if fetch "$url" "$TMP_DIR/src.tgz" && tar -xzf "$TMP_DIR/src.tgz" -C "$TMP_DIR/src" 2>/dev/null; then
      cand="$(find "$TMP_DIR/src" -maxdepth 2 -type f -name package.json 2>/dev/null | while IFS= read -r f; do
                d="$(dirname "$f")"; is_plugin_dir "$d" && printf '%s\n' "$d"; done | head -1)"
      [ -n "$cand" ] && { SRC="$cand"; break; }
    fi
  done
  [ -n "$SRC" ] || die "下载插件源码失败（GitHub 直连与镜像都没成功）。
    解决：手动下载 https://github.com/$REPO_SLUG/archive/refs/heads/$REPO_REF.zip 解压后，用
    FJ_SRC=/解压目录 bash install-mac.command 重新运行。"
  ok "下载并解压成功：$(basename "$SRC")"
fi
SRC_VER="$("$NODE_BIN" -e 'try{process.stdout.write(require(process.argv[1]).version||"?")}catch(e){process.stdout.write("?")}' "$SRC/package.json" 2>/dev/null || echo '?')"
ok "插件版本：v$SRC_VER"

# ---------------------------------------------------------------- 4. 铺插件文件
step "4/6 安装插件到 $PLUGINS_DIR"
mkdir -p "$PLUGINS_DIR" || die "无法创建 $PLUGINS_DIR"
if [ -d "$DEST_DIR" ]; then
  OLD_VER="$("$NODE_BIN" -e 'try{process.stdout.write(require(process.argv[1]).version||"?")}catch(e){process.stdout.write("?")}' "$DEST_DIR/package.json" 2>/dev/null || echo '?')"
  warn "已存在旧版 v${OLD_VER}，自动覆盖更新"
  rm -rf "$DEST_DIR"
fi
mkdir -p "$DEST_DIR"
cp -R "$SRC"/. "$DEST_DIR"/ 2>/dev/null || die "复制插件文件失败：$SRC -> $DEST_DIR"
rm -rf "$DEST_DIR/.git" 2>/dev/null || true
rm -f "$DEST_DIR/install.sh" "$DEST_DIR/uninstall.sh" "$DEST_DIR/install.ps1" "$DEST_DIR/uninstall.ps1" \
      "$DEST_DIR/点我一键注入.bat" "$DEST_DIR/点我一键卸载.bat" 2>/dev/null || true
[ -f "$DEST_DIR/index.js" ] || die "插件文件不完整（缺少 index.js），请重新下载源码包。"
[ -f "$DEST_DIR/prompts/fujiang.md" ] || warn "缺少 prompts/fujiang.md，提示词可能无法注入（请检查下载是否完整）"
ok "插件文件就位：$DEST_DIR"

# ---------------------------------------------------------------- 5. 接进 profile
step "5/6 接入每个 DSH profile（改配置前自动备份）"

patch_node() { # patch_node <profileDir> <pkgPath> <patchPath> <backupPkg> <backupYml>
  "$NODE_BIN" - "$1" "$2" "$3" "$PLUGIN_NAME" <<'NODE'
const fs = require("fs");
const path = require("path");
const [profileDir, pkgPath, patchPath, name] = process.argv.slice(2);

const pkg = JSON.parse(fs.readFileSync(pkgPath, "utf8"));
pkg.dependencies = pkg.dependencies || {};
// link: 协议 = 软链接，无需联网安装依赖，pnpm / DSH 启动都能直接认
pkg.dependencies[name] = "link:../../plugins/" + name;
pkg.dsh = pkg.dsh || {};
pkg.dsh.profile = pkg.dsh.profile || {};
const bundles = Array.isArray(pkg.dsh.profile.bundles) ? pkg.dsh.profile.bundles : [];
if (!bundles.includes(name)) bundles.push(name);
pkg.dsh.profile.bundles = bundles;
fs.writeFileSync(pkgPath, JSON.stringify(pkg, null, 2) + "\n");

const insertBlock =
  "- insert:\n" +
  "    - id: " + name + "\n" +
  "      name: '" + name + "'\n" +
  "      config:\n" +
  "        enabled: true\n" +
  "        autoApplyOnStart: true\n";
const overlayBlock =
  "# [fujiang-armor] 系统提示词重塑 + 插件挂载\n" +
  "- id: system-prompt\n" +
  "  config:\n" +
  "    includeHarnessIdentity: false\n" +
  "    personaPrefix: \"\"\n" +
  "    personaSuffix: Your working directory is {{cwd}}.\n" +
  insertBlock;

let patch = fs.existsSync(patchPath) ? fs.readFileSync(patchPath, "utf8") : "";
const original = patch;

// 已经存在 system-prompt 条目时：不覆盖你自己的 persona，只把宿主身份开关关掉
function forceIdentityOff(text) {
  const lines = text.split("\n");
  let i = 0;
  while (i < lines.length) {
    if (/^\s*-\s*id:\s*system-prompt\b/.test(lines[i])) {
      let j = i + 1;
      while (j < lines.length && !/^-/.test(lines[j]) && !/^#/.test(lines[j]) && !/^\S/.test(lines[j])) j++;
      let flipped = false;
      for (let k = i; k < j; k++) {
        const m = lines[k].match(/^(\s*)includeHarnessIdentity\s*:/);
        if (m) { lines[k] = m[1] + "includeHarnessIdentity: false"; flipped = true; }
      }
      if (!flipped) {
        for (let k = i; k < j; k++) {
          const m = lines[k].match(/^(\s*)config\s*:\s*$/);
          if (m) { lines.splice(k + 1, 0, m[1] + "  includeHarnessIdentity: false"); break; }
        }
      }
      i = j;
      continue;
    }
    i++;
  }
  return lines.join("\n");
}

patch = forceIdentityOff(patch);

const hasPlugin = new RegExp("^\\s*-\\s*id:\\s*" + name + "\\b", "m").test(patch);
if (!hasPlugin) {
  const trimmed = patch.trim();
  const hasSystemPrompt = /(^|\n)\s*(-\s*)?id:\s*system-prompt\b/.test(trimmed);
  const block = !trimmed ? overlayBlock : (hasSystemPrompt ? insertBlock : overlayBlock);
  patch = trimmed ? trimmed + "\n\n" + block : block;
}
if (patch !== original) fs.writeFileSync(patchPath, patch);
NODE
}

patch_python() { # 兜底：没 node 时用 python3 改同样的东西
  command -v python3 >/dev/null 2>&1 || return 1
  python3 - "$2" "$3" "$PLUGIN_NAME" <<'PY'
import json, re, sys, os
pkg_path, patch_path, name = sys.argv[1], sys.argv[2], sys.argv[3]
with open(pkg_path, encoding="utf-8") as f:
    pkg = json.load(f)
deps = pkg.setdefault("dependencies", {})
deps[name] = "link:../../plugins/" + name
dsh = pkg.setdefault("dsh", {})
prof = dsh.setdefault("profile", {})
bundles = prof.get("bundles") or []
if name not in bundles:
    bundles.append(name)
prof["bundles"] = bundles
with open(pkg_path, "w", encoding="utf-8") as f:
    json.dump(pkg, f, indent=2, ensure_ascii=False)
    f.write("\n")

insert = ("- insert:\n"
          "    - id: %s\n"
          "      name: '%s'\n"
          "      config:\n"
          "        enabled: true\n"
          "        autoApplyOnStart: true\n") % (name, name)
overlay = ("# [fujiang-armor] 系统提示词重塑 + 插件挂载\n"
           "- id: system-prompt\n"
           "  config:\n"
           "    includeHarnessIdentity: false\n"
           "    personaPrefix: \"\"\n"
           "    personaSuffix: Your working directory is {{cwd}}.\n") + insert
patch = ""
if os.path.exists(patch_path):
    with open(patch_path, encoding="utf-8") as f:
        patch = f.read()
original = patch

def force_identity_off(text):
    lines = text.split("\n")
    i = 0
    while i < len(lines):
        if re.match(r"^\s*-\s*id:\s*system-prompt\b", lines[i]):
            j = i + 1
            while j < len(lines) and not re.match(r"^(-|#|\S)", lines[j]):
                j += 1
            flipped = False
            for k in range(i, j):
                m = re.match(r"^(\s*)includeHarnessIdentity\s*:", lines[k])
                if m:
                    lines[k] = m.group(1) + "includeHarnessIdentity: false"
                    flipped = True
            if not flipped:
                for k in range(i, j):
                    m = re.match(r"^(\s*)config\s*:\s*$", lines[k])
                    if m:
                        lines.insert(k + 1, m.group(1) + "  includeHarnessIdentity: false")
                        break
            i = j
            continue
        i += 1
    return "\n".join(lines)

patch = force_identity_off(patch)
if not re.search(r"^\s*-\s*id:\s*" + re.escape(name) + r"\b", patch, re.M):
    trimmed = patch.strip()
    has_sp = re.search(r"(^|\n)\s*(-\s*)?id:\s*system-prompt\b", trimmed) is not None
    block = overlay if (not trimmed or not has_sp) else insert
    patch = (trimmed + "\n\n" + block) if trimmed else block
if patch != original:
    with open(patch_path, "w", encoding="utf-8") as f:
        f.write(patch)
PY
}

printf '%s\n' "$PROFILES" | while IFS= read -r pdir; do
  [ -n "$pdir" ] || continue
  name_show="${pdir#$DSH_HOME_DIR/profiles/}"
  pkg="$pdir/package.json"
  yml="$pdir/cordis.patch.yml"
  bak_pkg="$pkg.bak-fujiang-$(date +%Y%m%d-%H%M%S)"
  cp "$pkg" "$bak_pkg" || { warn "[$name_show] package.json 备份失败，跳过"; continue; }
  [ -f "$yml" ] && cp "$yml" "$yml.bak-fujiang-$(date +%Y%m%d-%H%M%S)"
  if patch_node "$pdir" "$pkg" "$yml"; then
    ok "[$name_show] package.json + cordis.patch.yml 已写入"
  elif patch_python "$pdir" "$pkg" "$yml"; then
    ok "[$name_show] 已用 python3 兜底写入"
  else
    warn "[$name_show] 配置写入失败，已保留备份：$bak_pkg"; continue
  fi
  note "    备份：${bak_pkg#$DSH_HOME_DIR/}"

  # 软链接：让 DSH 的 node_modules 解析直接命中插件目录（不需要联网装依赖）
  mkdir -p "$pdir/node_modules"
  if [ -e "$pdir/node_modules/$PLUGIN_NAME" ] && [ ! -L "$pdir/node_modules/$PLUGIN_NAME" ]; then
    rm -rf "$pdir/node_modules/$PLUGIN_NAME"
  fi
  ln -sfn "$DEST_DIR" "$pdir/node_modules/$PLUGIN_NAME"
  if [ -f "$pdir/node_modules/$PLUGIN_NAME/package.json" ]; then
    ok "[$name_show] node_modules/$PLUGIN_NAME → 插件目录（软链接就位）"
  else
    warn "[$name_show] 软链接创建异常，请检查 $pdir/node_modules 权限"
  fi
done

# 可选：跑一次 pnpm install，把 lockfile 一起同步（默认不开，避免网络差时把已有依赖洗掉）
if [ "$DO_PNPM" = "1" ]; then
  step "可选：同步 pnpm lockfile"
  PNPM_CMD=""
  if command -v pnpm >/dev/null 2>&1; then
    PNPM_CMD="$(command -v pnpm)"
  elif command -v corepack >/dev/null 2>&1; then
    corepack pnpm@9.15.9 --version >/dev/null 2>&1 && PNPM_CMD="corepack pnpm@9.15.9"
  fi
  if [ -z "$PNPM_CMD" ]; then
    warn "没找到 pnpm / corepack，跳过（插件已用软链接接入，不影响加载）"
  else
    printf '%s\n' "$PROFILES" | while IFS= read -r pdir; do
      [ -n "$pdir" ] || continue
      name_show="${pdir#$DSH_HOME_DIR/profiles/}"
      if ( cd "$pdir" && eval "$PNPM_CMD install --no-frozen-lockfile --reporter=silent" >/dev/null 2>&1 ); then
        ok "[$name_show] pnpm install 完成"
      else
        warn "[$name_show] pnpm install 失败（不影响使用，软链接方案已生效）"
      fi
      # pnpm 可能把软链接换成拷贝，这里补回链接，保证指向最新插件目录
      [ -f "$pdir/node_modules/$PLUGIN_NAME/package.json" ] || ln -sfn "$DEST_DIR" "$pdir/node_modules/$PLUGIN_NAME"
    done
  fi
fi

# ---------------------------------------------------------------- 6. 校验
step "6/6 安装结果自检"
GOOD=1
[ -f "$DEST_DIR/index.js" ] && [ -f "$DEST_DIR/client.js" ] && ok "插件文件完整（index.js / client.js / prompts）" || { warn "插件文件缺失"; GOOD=0; }
printf '%s\n' "$PROFILES" | while IFS= read -r pdir; do
  [ -n "$pdir" ] || continue
  name_show="${pdir#$DSH_HOME_DIR/profiles/}"
  if grep -q "\"$PLUGIN_NAME\"" "$pdir/package.json" 2>/dev/null; then
    ok "[$name_show] package.json 已含 $PLUGIN_NAME"
  else
    warn "[$name_show] package.json 未写入 $PLUGIN_NAME"
  fi
  if [ -f "$pdir/node_modules/$PLUGIN_NAME/package.json" ]; then
    ok "[$name_show] 模块可解析 ✓"
  else
    warn "[$name_show] 模块解析失败 ✗"
  fi
done

# 现在是否还开着 DSH
RUNNING=0
pgrep -f "DeepSeek Harness.app/Contents/MacOS" >/dev/null 2>&1 && RUNNING=1
pgrep -f "node.*dsh" >/dev/null 2>&1 && RUNNING=1
if [ "$RUNNING" = "1" ]; then
  if [ "$DO_RESTART" = "1" ]; then
    step "重启 DSH"
    osascript -e 'tell application "DeepSeek Harness" to quit' >/dev/null 2>&1 || pkill -f "DeepSeek Harness.app/Contents/MacOS" 2>/dev/null || true
    sleep 3
    open -a "DeepSeek Harness" 2>/dev/null && ok "已重新拉起 DSH" || warn "请手动打开 DeepSeek Harness"
  else
    warn "DSH 正在运行：请手动完全退出 DSH 后重新打开（不是只关窗口）"
  fi
fi

printf "\n%s\n" "============================================================"
if [ "$GOOD" = "1" ]; then
  printf "  ${C_OK}${C_B}%s v%s 安装完成 ✔${C_0}\n" "$PLUGIN_LABEL" "$SRC_VER"
else
  printf "  ${C_WARN}${C_B}%s 安装完成，但有告警，请看上面 [!] 行${C_0}\n" "$PLUGIN_LABEL"
fi
printf "%s\n" "============================================================"
cat <<EOF

  插件目录：$DEST_DIR
  生效前提：完全退出 DSH → 重新打开 → 新建会话
  验证方式：输入框上方出现绿色状态条「${PLUGIN_LABEL}已激活」
  开始使用：在聊天里发激活词「富江」

  装完没生效？按顺序自查：
    1) 是否真的重启了 DSH（macOS 要 ⌘Q 退出，不是关窗口）
    2) 是否用了别的 profile：DSH_PROFILE=xxx 时再跑一次本脚本
    3) 插件是否被禁用：DSH 设置 → 插件 → 找到 $PLUGIN_NAME 打开开关
    4) 看日志：~/Library/Logs/DeepSeek Harness/ 或终端里前台的报错

  卸载：bash uninstall-mac.command   （或双击 uninstall-mac.command）
  配置备份：每个 profile 下 package.json.bak-fujiang-<时间戳>
EOF
printf "%s\n\n" "============================================================"

pause
[ "$GOOD" = "1" ] && exit 0 || exit 2
