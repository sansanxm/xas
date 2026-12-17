#!/bin/zsh
# ==============================================================================
# Xiao Audio Stage — Phát hành phiên bản mới lên GitHub (sansanxm/xas)
# Cách dùng:
#   zsh release.sh <phien_ban> "<ghi_chu_cap_nhat>"
# Ví dụ:
#   zsh release.sh 2.0.1 "Sửa lỗi & tối ưu tốc độ tách Vocal AI"
# ==============================================================================
set -euo pipefail

ROOT_DIR="${0:A:h}"
VERSION="${1:-}"
NOTES="${2:-Phiên bản ${VERSION} — Cải tiến hiệu năng và trải nghiệm sân khấu.}"
TODAY="$(date +%Y-%m-%d)"

if [[ -z "$VERSION" ]]; then
    echo "Cách dùng: zsh release.sh <phien_ban> \"<ghi_chu>\""
    echo "Ví dụ:    zsh release.sh 2.0.1 \"Cải tiến hiệu năng\""
    exit 1
fi

cd "$ROOT_DIR"

echo "================================================================"
echo "  Xiao Audio Stage Publisher — v${VERSION}"
echo "  GitHub Repo: https://github.com/sansanxm/xas"
echo "================================================================"

python3 - "$ROOT_DIR" "$VERSION" "$TODAY" "$NOTES" << 'PY'
import sys, pathlib, json, re

root = pathlib.Path(sys.argv[1])
ver = sys.argv[2]
today = sys.argv[3]
notes = sys.argv[4].replace("\\n", "\n")

pkg_path = root / "package.json"
pkg = json.loads(pkg_path.read_text(encoding="utf-8"))
pkg["version"] = ver
pkg_path.write_text(json.dumps(pkg, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")

tauri_path = root / "src-tauri/tauri.conf.json"
tauri = json.loads(tauri_path.read_text(encoding="utf-8"))
tauri["version"] = ver
tauri_path.write_text(json.dumps(tauri, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")

build_sh = root / "macos-native/build_macos.sh"
btxt = build_sh.read_text(encoding="utf-8")
btxt = re.sub(r'VERSION="\$\{1:-[^"]*\}"', f'VERSION="${{1:-{ver}}}"', btxt)
build_sh.write_text(btxt, encoding="utf-8")

ver_json = root / "version.json"
vdata = json.loads(ver_json.read_text(encoding="utf-8"))
vdata["notes"] = notes
ver_json.write_text(json.dumps(vdata, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")

main_js = root / "src/main.js"
mjs = main_js.read_text(encoding="utf-8")
mjs = re.sub(r"const APP_VERSION = '[^']*';", f"const APP_VERSION = '{ver}';", mjs)
main_js.write_text(mjs, encoding="utf-8")

idx_html = root / "index.html"
htxt = idx_html.read_text(encoding="utf-8")
htxt = re.sub(r'© 2026 Xiao System • v[0-9]+\.[0-9]+\.[0-9]+', f'© 2026 Xiao System • v{ver}', htxt)
idx_html.write_text(htxt, encoding="utf-8")
PY

echo "-> Đang build bản macOS Universal (arm64 + x86_64) v${VERSION}..."
zsh "$ROOT_DIR/macos-native/build_macos.sh" "$VERSION" universal

mkdir -p "$ROOT_DIR/macos-native/release_prebuilt"
cp -f "$ROOT_DIR/macos-native/dist/XiaoAudioStage_Mac.zip" "$ROOT_DIR/macos-native/release_prebuilt/XiaoAudioStage_Mac.zip"
cp -f "$ROOT_DIR/macos-native/dist/XiaoAudioStage_Mac.dmg" "$ROOT_DIR/macos-native/release_prebuilt/XiaoAudioStage_Mac.dmg"

echo "-> Đang commit và đẩy tag v${VERSION} lên GitHub..."
git add -A
git commit -m "release: v${VERSION} — ${NOTES}" || true
git tag -f "v${VERSION}"
git push origin main
git push -f origin "v${VERSION}"

echo ""
echo "✅ ĐÃ ĐẨY TAG v${VERSION} LÊN GITHUB!"
echo "🔗 Theo dõi GitHub Actions build Mac + Win & tự động phát hành tại:"
echo "   https://github.com/sansanxm/xas/actions"
