#!/bin/sh
# Installs scripts/pre-commit as the repo's git pre-commit hook.
cd "$(dirname "$0")/.." || exit 1
cp scripts/pre-commit .git/hooks/pre-commit
chmod +x .git/hooks/pre-commit
echo "installed .git/hooks/pre-commit"
