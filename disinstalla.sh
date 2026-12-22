#!/bin/zsh
# Ferma Tempo Batteria, toglie l'avvio automatico e sposta tutto nel Cestino.
launchctl bootout "gui/$(id -u)/com.tempobatteria.app" 2>/dev/null
mv "$HOME/Library/LaunchAgents/com.tempobatteria.app.plist" "$HOME/Applications/Tempo Batteria.app" "$HOME/.Trash/" 2>/dev/null
echo "✓ Tolto (i file sono nel Cestino)."
