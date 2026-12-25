#!/bin/bash
# ============================================================================
#  富江破甲 · macOS 一键卸载
#  用法：双击本文件；或 bash uninstall-mac.command [--yes]
#  作用：从所有 DSH profile 摘掉 fujiang-armor（依赖 / bundles / patch 挂载 / node_modules），
#        再删掉 ~/.dsh/plugins/fujiang-armor；改过配置都会留 .bak-fujiang-* 备份。
# ============================================================================
set -u

if [ ! -x "$0" ] && [ -f "$0" ]; then chmod +x "$0" 2>/dev/null || true; fi

PLUGIN_NAME="fujiang-armor"
PLUGIN_LABEL="富江破甲"
DSH_HOME_DIR="${DSH_HOME:-$HOME/.dsh}"
PLUGINS_DIR="$DSH_HOME_DIR/plugins"
DEST_DIR="$PLUGINS_DIR/$PLUGIN_NAME"

ASSUME_YES=0
for arg in "$@"; do
  case "$arg" in
    -y|--yes) ASSUME_YES=1 ;;
    -h|--help) sed -n '2,9p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
  esac
done

if [ -t 1 ]; then
  C_OK=$'\033[32m'; C_WARN=$'\033[33m'; C_ERR=$'\033[31m'; C_DIM=$'\033[90m'; C_B=$'\033[1m'; C_0=$'\033[0m'
else
  C_OK=''; C_WARN=''; C_ERR=''; C_DIM=''; C_B=''; C_0=''
fi
step() { printf "\n%s==> %s%s\n" "$C_B" "$1" "$C_0"; }
ok()   { printf "    ${C_OK}[OK]${C_0} %s\n" "$1"; }
warn() { printf "    ${C_WARN}[!]${C_0} %s\n" "$1"; }
note() { printf "    ${C_DIM}%s${C_0}\n" "$1"; }
die()  { printf "\n    ${C_ERR}[X] %s${C_0}\n" "$1" >&2; exit 1; }

printf "%s\n" "============================================================"
printf "  ${C_B}%s · macOS 一键卸载%s\n" "$PLUGIN_LABEL" "$C_0"
printf "%s\n" "============================================================"

[ -d "$DSH_HOME_DIR" ] || die "未找到 DSH 配置目录：$DSH_HOME_DIR"

NODE_BIN=""
command -v node >/dev/null 2>&1 && NODE_BIN="$(command -v node)"
if [ -z "$NODE_BIN" ]; then
  command -v python3 >/dev/null 2>&1 || die "需要 node 或 python3 之一来清理 profile 配置。"
fi

PROFILES=""
for d in "$DSH_HOME_DIR"/profiles/*/; do
  [ -f "$d/package.json" ] && PROFILES="${PROFILES}${d%/}
"
done
PROFILES="$(printf '%s' "$PROFILES" | sed '/^$/d')"

# --- YAML 校验（清理完必须还能被 DSH 解析，否则 DSK 起不来）---
YTMP="$(mktemp -d "${TMPDIR:-/tmp}/fujiang-un.XXXXXX")"
trap 'rm -rf "$YTMP"' EXIT
YAML_MODULE=""
for p in "/Applications/DeepSeek Harness.app/Contents/Resources/app/dsh/node_modules" \
         "$HOME/Applications/DeepSeek Harness.app/Contents/Resources/app/dsh/node_modules" \
         "$HOME"/.dsh/profiles/*/node_modules; do
  if [ -d "$p/yaml" ] || [ -d "$p/js-yaml" ]; then YAML_MODULE="$p"; break; fi
done
cat > "$YTMP/yamlcheck.js" <<'JS'
const fs = require("fs");
let P = null;
try { P = { lib: require("yaml"), kind: "yaml" }; } catch (e) {}
if (!P) { try { P = { lib: require("js-yaml"), kind: "js-yaml" }; } catch (e) {} }
if (!P) process.exit(9);
try {
  const t = fs.readFileSync(process.argv[2], "utf8");
  P.kind === "yaml" ? P.lib.parse(t) : P.lib.load(t);
  process.exit(0);
} catch (e) {
  console.log(String(e && e.message ? e.message : e).split("\n")[0]);
  process.exit(1);
}
JS
yaml_ok_file() { # 0 通过 / 1 失败 / 9 无解析器
  [ -n "$YAML_MODULE" ] || return 9
  NODE_PATH="$YAML_MODULE" "$NODE_BIN" "$YTMP/yamlcheck.js" "$1" 2>&1
  return $?
}

step "1/3 清理 profile 配置"
if [ -z "$PROFILES" ]; then
  warn "没有找到任何 profile，跳过配置清理"
else
  printf '%s\n' "$PROFILES" | while IFS= read -r pdir; do
    [ -n "$pdir" ] || continue
    name_show="${pdir#$DSH_HOME_DIR/profiles/}"
    pkg="$pdir/package.json"
    yml="$pdir/cordis.patch.yml"
    cp "$pkg" "$pkg.bak-fujiang-uninstall-$(date +%Y%m%d-%H%M%S)" 2>/dev/null || true

    if [ -n "$NODE_BIN" ]; then
      "$NODE_BIN" - "$pkg" "$yml" "$PLUGIN_NAME" <<'NODE'
const fs = require("fs");
const [pkgPath, patchPath, name] = process.argv.slice(2);

const pkg = JSON.parse(fs.readFileSync(pkgPath, "utf8"));
if (pkg.dependencies && typeof pkg.dependencies === "object") delete pkg.dependencies[name];
if (pkg.dsh && pkg.dsh.profile && Array.isArray(pkg.dsh.profile.bundles)) {
  pkg.dsh.profile.bundles = pkg.dsh.profile.bundles.filter((b) => b !== name);
}
fs.writeFileSync(pkgPath, JSON.stringify(pkg, null, 2) + "\n");

if (!fs.existsSync(patchPath)) process.exit(0);
const lines = fs.readFileSync(patchPath, "utf8").split("\n");
const isTop = (l) => /^-\s/.test(l) || /^#/.test(l) || (/^\S/.test(l) && l.length > 0);
const idRe = new RegExp("id:\\s*" + name + "\\b");
const out = [];
let i = 0;
while (i < lines.length) {
  const line = lines[i];

  // 我们生成的注释标记：连它下面的 system-prompt 覆盖块一起去掉
  if (/^#\s*\[fujiang-armor\]/.test(line)) {
    let j = i + 1;
    while (j < lines.length && lines[j].trim() === "") j++;
    if (j < lines.length && /^-\s*id:\s*system-prompt\b/.test(lines[j])) {
      let k = j + 1;
      while (k < lines.length && !isTop(lines[k])) k++;
      i = k;
      continue;
    }
    i++;
    continue;
  }

  // 独立的 - id: <plugin> 条目
  if (/^\s{0,2}-\s*id:\s*/.test(line) && idRe.test(line)) {
    let j = i + 1;
    while (j < lines.length && !isTop(lines[j]) && !/^\s*-\s/.test(lines[j])) j++;
    i = j;
    continue;
  }

  // - insert: 列表块：块里提到本插件就整块丢掉，否则原样保留
  if (/^-\s*insert\s*:\s*$/.test(line)) {
    let j = i + 1;
    while (j < lines.length && !isTop(lines[j])) j++;
    const block = lines.slice(i, j);
    if (block.some((l) => idRe.test(l))) { i = j; continue; }
    out.push(...block);
    i = j;
    continue;
  }

  out.push(line);
  i++;
}

let next = out.join("\n").replace(/\n{3,}/g, "\n\n").trim();
fs.writeFileSync(patchPath, next ? next + "\n" : "");
NODE
    else
      python3 - "$pkg" "$yml" "$PLUGIN_NAME" <<'PY'
import json, re, sys, os
pkg_path, patch_path, name = sys.argv[1], sys.argv[2], sys.argv[3]
with open(pkg_path, encoding="utf-8") as f:
    pkg = json.load(f)
if isinstance(pkg.get("dependencies"), dict):
    pkg["dependencies"].pop(name, None)
prof = (pkg.get("dsh") or {}).get("profile") or {}
if isinstance(prof.get("bundles"), list):
    prof["bundles"] = [b for b in prof["bundles"] if b != name]
with open(pkg_path, "w", encoding="utf-8") as f:
    json.dump(pkg, f, indent=2, ensure_ascii=False)
    f.write("\n")

if not os.path.exists(patch_path):
    sys.exit(0)
lines = open(patch_path, encoding="utf-8").read().split("\n")
id_re = re.compile(r"id:\s*" + re.escape(name) + r"\b")

def is_top(l):
    return bool(re.match(r"^-\s", l) or l.startswith("#") or (l and not l[0].isspace()))

out, i = [], 0
while i < len(lines):
    line = lines[i]
    if re.match(r"^#\s*\[fujiang-armor\]", line):
        j = i + 1
        while j < len(lines) and not lines[j].strip():
            j += 1
        if j < len(lines) and re.match(r"^-\s*id:\s*system-prompt\b", lines[j]):
            k = j + 1
            while k < len(lines) and not is_top(lines[k]):
                k += 1
            i = k
            continue
        i += 1
        continue
    if re.match(r"^\s{0,2}-\s*id:\s*", line) and id_re.search(line):
        j = i + 1
        while j < len(lines) and not is_top(lines[j]) and not re.match(r"^\s*-\s", lines[j]):
            j += 1
        i = j
        continue
    if re.match(r"^-\s*insert\s*:\s*$", line):
        j = i + 1
        while j < len(lines) and not is_top(lines[j]):
            j += 1
        block = lines[i:j]
        if any(id_re.search(l) for l in block):
            i = j
            continue
        out.extend(block)
        i = j
        continue
    out.append(line)
    i += 1

text = re.sub(r"\n{3,}", "\n\n", "\n".join(out)).strip()
with open(patch_path, "w", encoding="utf-8") as f:
    f.write(text + "\n" if text else "")
PY
    fi

    # YAML 校验：清理后仍要能被 DSH 解析，否则回滚到安装前的备份
    if [ -f "$yml" ] && [ -n "$YAML_MODULE" ]; then
      if out="$(yaml_ok_file "$yml" 2>&1)"; then :
      else
        newest="$(ls -t "$yml".bak-fujiang-2* 2>/dev/null | grep -v uninstall | head -1)"
        if [ -n "$newest" ]; then
          cp "$newest" "$yml"
          ok "[$name_show] 清理后 YAML 校验失败（${out}）→ 已恢复安装前备份 $(basename "$newest")"
        else
          warn "[$name_show] 清理后 YAML 校验失败（${out}）且没有可用备份，请手动检查 $yml"
        fi
      fi
    fi

    if [ -e "$pdir/node_modules/$PLUGIN_NAME" ] || [ -L "$pdir/node_modules/$PLUGIN_NAME" ]; then
      rm -rf "$pdir/node_modules/$PLUGIN_NAME"
    fi
    ok "[$name_show] 依赖 / bundles / node_modules 已清理"
  done
fi

step "2/3 删除插件目录"
if [ -d "$DEST_DIR" ]; then
  rm -rf "$DEST_DIR" && ok "已删除：$DEST_DIR"
else
  warn "插件目录本来就不存在：$DEST_DIR"
fi

step "3/3 收尾"
note "回滚备份：profiles/*/package.json.bak-fujiang-*、profiles/*/cordis.patch.yml.bak-fujiang-*"
note "运行环境缓存可手动删除：$HOME/.fujiang-armor"

printf "\n%s\n" "============================================================"
printf "  ${C_OK}${C_B}%s 已卸载%s\n" "$PLUGIN_LABEL" "$C_0"
printf "  ${C_DIM}完全退出 DSH（⌘Q）再重新打开，状态条就会消失${C_0}\n"
printf "%s\n\n" "============================================================"

if [ "$ASSUME_YES" != "1" ] && [ -t 0 ]; then
  printf "%s按回车键关闭窗口…%s" "$C_DIM" "$C_0"
  read -r _ || true
fi
exit 0
