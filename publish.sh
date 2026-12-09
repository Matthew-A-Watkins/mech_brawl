#!/usr/bin/env bash
# Publishes the Lobby and Match places to Roblox with Rojo + Open Cloud.
#
#   ./publish.sh          both places
#   ./publish.sh lobby    just the lobby
#   ./publish.sh match    just the match
#
# The API key comes from $ROBLOX_API_KEY, or else from the file .roblox_api_key
# in this folder (gitignored - never commit it). Place ids are read from
# src/ReplicatedStorage/Lobby/LobbyConfig.luau so there's one source of truth.
#
# Each upload builds the place purely from its project file and publishes it
# live. Running servers keep the old version until they close (Creator Hub ->
# "Restart Servers for Updates" moves everyone over).
set -euo pipefail
cd "$(dirname "$0")"

UNIVERSE_ID=10782214398
CONFIG=src/ReplicatedStorage/Lobby/LobbyConfig.luau

if [[ -z "${ROBLOX_API_KEY:-}" && -f .roblox_api_key ]]; then
	ROBLOX_API_KEY="$(tr -d '[:space:]' < .roblox_api_key)"
fi
if [[ -z "${ROBLOX_API_KEY:-}" ]]; then
	echo "No API key: set ROBLOX_API_KEY or put the key in .roblox_api_key" >&2
	exit 1
fi

placeId() {
	sed -nE "s/^LobbyConfig\.$1 = ([0-9]+).*/\1/p" "$CONFIG"
}
LOBBY_ID="$(placeId LobbyPlaceId)"
MATCH_ID="$(placeId MatchPlaceId)"
if [[ -z "$LOBBY_ID" || "$LOBBY_ID" == 0 || -z "$MATCH_ID" || "$MATCH_ID" == 0 ]]; then
	echo "Set LobbyPlaceId and MatchPlaceId in $CONFIG first" >&2
	exit 1
fi

upload() { # name project placeId
	echo "Publishing $1 (place $3)..."
	rojo upload "$2" --api_key "$ROBLOX_API_KEY" --universe_id "$UNIVERSE_ID" --asset_id "$3"
	echo "  $1 published."
}

which="${1:-both}"
case "$which" in
	lobby) upload Lobby lobby.project.json "$LOBBY_ID" ;;
	match) upload Match default.project.json "$MATCH_ID" ;;
	both)
		upload Lobby lobby.project.json "$LOBBY_ID"
		upload Match default.project.json "$MATCH_ID"
		;;
	*) echo "Usage: ./publish.sh [lobby|match]" >&2; exit 1 ;;
esac
