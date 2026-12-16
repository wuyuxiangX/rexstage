#!/bin/bash
# Deterministically downloads and extracts pinned offline frontend libraries
# for RexStage's Markdown viewer into Resources/vendor/ using npm tarballs.
set -euo pipefail

command -v npm >/dev/null 2>&1 || { echo "Error: npm is required to refresh vendored Markdown assets." >&2; exit 1; }

here="$(cd "$(dirname "$0")/.." && pwd -P)"
out="$here/Resources/vendor"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

MARKED_VER="15.0.7"
HLJS_VER="11.11.1"
KATEX_VER="0.16.21"
MERMAID_VER="11.6.0"

cd "$tmp"
echo "Fetching pinned npm packages..."
marked_tgz="$(npm pack --silent "marked@$MARKED_VER" | tail -n 1)"
hljs_tgz="$(npm pack --silent "@highlightjs/cdn-assets@$HLJS_VER" | tail -n 1)"
katex_tgz="$(npm pack --silent "katex@$KATEX_VER" | tail -n 1)"
mermaid_tgz="$(npm pack --silent "mermaid@$MERMAID_VER" | tail -n 1)"

mkdir -p marked hljs katex mermaid stage/fonts
tar -xzf "$marked_tgz" -C marked --strip-components=1
tar -xzf "$hljs_tgz" -C hljs --strip-components=1
tar -xzf "$katex_tgz" -C katex --strip-components=1
tar -xzf "$mermaid_tgz" -C mermaid --strip-components=1

cp marked/marked.min.js stage/marked.min.js
cp hljs/highlight.min.js stage/highlight.min.js
cp katex/dist/katex.min.js stage/katex.min.js
cp katex/dist/katex.min.css stage/katex.min.css
# Only keep modern .woff2 fonts for WebKit (keeps app bundle lightweight).
cp katex/dist/fonts/*.woff2 stage/fonts/
cp mermaid/dist/mermaid.min.js stage/mermaid.min.js

# Generate THIRD_PARTY_NOTICES.md atomically with verbatim upstream licenses.
cat > "$tmp/THIRD_PARTY_NOTICES.md" <<EOF
# Third-Party Notices

RexStage bundles the following open-source libraries offline inside
\`RexStage.app/Contents/Resources/vendor/\` (reproducible via
\`scripts/vendor-md.sh\`) so Markdown rendering works with zero external CDN
requests.

---

## marked ($MARKED_VER) — MIT License

\`\`\`text
$(cat marked/LICENSE.md)
\`\`\`

---

## highlight.js (@highlightjs/cdn-assets $HLJS_VER) — BSD 3-Clause License

\`\`\`text
$(cat hljs/LICENSE)
\`\`\`

---

## KaTeX ($KATEX_VER) — MIT License

\`\`\`text
$(cat katex/LICENSE)
\`\`\`

---

## Mermaid ($MERMAID_VER) — MIT License

\`\`\`text
$(cat mermaid/LICENSE)
\`\`\`
EOF

mkdir -p "$(dirname "$out")"
rm -rf "${out}.staging" "${out}.old"
cp -R stage "${out}.staging"
if [ -d "$out" ]; then mv "$out" "${out}.old"; fi
mv "${out}.staging" "$out"
rm -rf "${out}.old"
mv "$tmp/THIRD_PARTY_NOTICES.md" "$here/THIRD_PARTY_NOTICES.md"

echo "Vendored assets ready in $out:"
du -sh "$out" "$out"/*
