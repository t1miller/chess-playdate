#!/bin/sh
# Static type check of the project with LuaLS (config: .luarc.json).
# Uses the lua-language-server bundled with the newest sumneko.lua VS Code extension.
LUALS=$(ls -d "$HOME"/.vscode/extensions/sumneko.lua-*/server/bin/lua-language-server 2>/dev/null | sort -V | tail -1)
[ -x "$LUALS" ] || { echo "lua-language-server not found (install the sumneko.lua VS Code extension)"; exit 1; }
cd "$(dirname "$0")/.." || exit 1
exec "$LUALS" --check="$PWD" --configpath="$PWD/.luarc.json" --checklevel="${CHECKLEVEL:-Warning}" --trust_all_plugins=true "$@"
