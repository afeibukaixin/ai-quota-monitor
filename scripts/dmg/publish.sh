#!/usr/bin/env bash
# 只在发布任务中运行。该任务不构建或运行标签的任何程序。
set -euo pipefail

tag="${1:?缺少标签}"
[[ "$tag" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]]
cd dist
dmg="AI-Quota-Monitor-$tag.dmg"
test -s "$dmg"
test "$(sha256sum "$dmg")" = "$(cat "$dmg.sha256")"
if [[ "$(gh api "repos/$GH_REPO/commits/refs/tags/$tag" --jq .sha)" != "$SOURCE_COMMIT" ]]; then
    echo "::error::构建期间标签发生变化，未发布"
    exit 1
fi

base="https://github.com/$GH_REPO/releases/download/$tag"
notes="### 安装 macOS 应用

[下载 $dmg]($base/$dmg) · [SHA256 校验文件]($base/$dmg.sha256)

适用于 macOS 14 及以上的 Apple 芯片和 Intel Mac，无需自行编译。打开 DMG，把「AI 额度监控」拖入 Applications，弹出安装盘，再从「应用程序」打开。应用运行在菜单栏。

此安装包使用临时签名，未经 Apple 公证。如果系统无法验证开发者，请先确认下载来源和校验和，再参考 [Apple 官方说明](https://support.apple.com/zh-cn/102445)。"

if ! gh release view "$tag" --json body,assets > existing.json; then
    # 仅发布现有标签，附件上传完毕后才公开新版本。
    gh release create "$tag" "$dmg" "$dmg.sha256" --verify-tag --generate-notes \
        --title "AI Quota Monitor $tag" --notes "$notes"
    exit 0
fi

# 之前的 DMG 可能已被下载。重试只补缺失的附件，绝不替换已发布文件。
has_asset() {
    jq -e --arg file "$1" 'any(.assets[]; .name == $file)' existing.json >/dev/null
}
if has_asset "$dmg"; then
    mkdir -p published
    gh release download "$tag" --pattern "$dmg" --dir published
    (cd published && sha256sum "$dmg") > "$dmg.sha256"
else
    if has_asset "$dmg.sha256"; then
        echo "::error::已有校验文件但没有对应 DMG，无法自动替换"
        exit 1
    fi
    gh release upload "$tag" "$dmg"
fi
if has_asset "$dmg.sha256"; then
    gh release download "$tag" --pattern "$dmg.sha256" --dir published
    cmp "$dmg.sha256" "published/$dmg.sha256"
else
    gh release upload "$tag" "$dmg.sha256"
fi

if ! jq -e --arg url "$base/$dmg" '(.body // "") | contains($url)' existing.json >/dev/null; then
    { printf '%s\n\n' "$notes"; jq -r '.body // ""' existing.json; } > notes.md
    gh release edit "$tag" --notes-file notes.md
fi
